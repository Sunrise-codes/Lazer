// Negotiate with a real null PCM. Script the queue and delay independently so
// the shared mixer can stay writable even when its last period stops advancing.
#include "output_alsa.h"

#include <alsa/asoundlib.h>
#include <algorithm>
#include <cerrno>
#include <chrono>
#include <cstdlib>
#include <deque>
#include <iostream>
#include <string>
#include <utility>
#include <vector>

using namespace lazer::audio;

namespace {
std::deque<std::pair<std::string, int>> opens;
snd_pcm_sframes_t available = 0, delay = 0;
int delayError = 0;
int frameBytes = 0;
bool blocked = false;
size_t padding = 0;

void check(bool condition, const std::string &message) {
    if (condition) return;
    std::cerr << message << '\n';
    std::exit(1);
}
} // namespace

extern "C" int __real_snd_pcm_open(snd_pcm_t **, const char *, snd_pcm_stream_t, int);
extern "C" int __wrap_snd_pcm_open(snd_pcm_t **pcm, const char *name,
    snd_pcm_stream_t stream, int mode) {
    check(!opens.empty() && opens.front().first == name, std::string("unexpected open: ") + name);
    const int result = opens.front().second;
    opens.pop_front();
    if (result < 0) return result;
    return __real_snd_pcm_open(pcm, "null", stream, mode);
}

extern "C" snd_pcm_sframes_t __wrap_snd_pcm_avail_update(snd_pcm_t *) {
    return available;
}

extern "C" int __wrap_snd_pcm_delay(snd_pcm_t *, snd_pcm_sframes_t *frames) {
    *frames = delay;
    return delayError;
}

extern "C" snd_pcm_sframes_t __wrap_snd_pcm_writei(snd_pcm_t *, const void *data,
    snd_pcm_uframes_t frames) {
    if (blocked) return -EAGAIN;
    const auto *bytes = static_cast<const uint8_t *>(data);
    if (*bytes == 0) {
        check(std::all_of(bytes, bytes + frames * frameBytes, [](uint8_t b) { return b == 0; }),
            "drain padding must be silent");
        padding += frames;
    }
    available -= frames;
    return frames;
}

static void checkDrain(AlsaOutput &output, const AudioOutputSession &session, std::string &error) {
    using namespace std::chrono;
    const int buffer = session.bufferFrames;
    const int period = session.periodFrames;
    frameBytes = session.target.frameBytes();
    available = buffer;
    std::vector<uint8_t> audio(period * frameBytes, 42);
    const auto pending = [&] {
        check(output.drain(error) == OutputDrainResult::Pending, "lost the audio tail: " + error);
    };
    const auto wait = [&] {
        check(output.waitForReady(10, error) != OutputWaitResult::Error, error);
    };
    check(output.start(error) == LazerAudioOk, error);
    check(output.drain(error) == OutputDrainResult::Drained, "empty output must not start playback");
    blocked = true;
    check(output.write(audio.data(), period, error) == period, error);
    pending();
    wait();
    pending();
    check(padding == 0, "padding overtook staged audio");
    blocked = false;
    wait();
    pending();
    const auto before = steady_clock::now();
    wait();
    check(steady_clock::now() - before >= milliseconds(1), "busy polling a writable PCM");
    check(padding == static_cast<size_t>(period), "missing silent tail at EOF");

    // The hardware still holds audio, even though downstream reports zero delay.
    available = buffer - period - 1;
    pending();
    wait();
    check(padding == static_cast<size_t>(2 * period), "did not advance past a large mixer quantum");
    // Conversely, the mixer may still be playing real audio after retiring PCM.
    available = buffer - period - 1;
    delay = 2 * period + 1;
    pending();
    wait();
    available = buffer;
    pending();
    // The final mixer quantum can be larger than an ALSA period.
    available = buffer - period - 1;
    delay = period / 8;
    check(output.drain(error) == OutputDrainResult::Drained, "stuck on a residual shared period");
    check(padding == static_cast<size_t>(2 * period), "continued padding past the source");

    check(output.reset(error) == LazerAudioOk && output.start(error) == LazerAudioOk, error);
    available = buffer;
    check(output.write(audio.data(), 1, error) == 1, error);
    pending();
    wait();
    check(padding == static_cast<size_t>(3 * period), "reset reused the previous drain");
    check(output.stop(error) == LazerAudioOk, error);
    pending();
    check(output.start(error) == LazerAudioOk, error);
    available = buffer - 1;
    delayError = -EAGAIN;
    pending();
    delayError = -EIO;
    check(output.drain(error) == OutputDrainResult::Error, "lost a device error during drain");
    delayError = 0;
    delay = 0;
    available = buffer;
    check(output.drain(error) == OutputDrainResult::Drained, "normal drain failed");

    // A device that has stopped consuming real audio must fail, never advance
    // the playlist or poll forever. The null PCM remains writable throughout.
    check(output.reset(error) == LazerAudioOk && output.start(error) == LazerAudioOk, error);
    check(output.write(audio.data(), period, error) == period, error);
    available = 0;
    const auto limit = steady_clock::now() + seconds(4);
    while (output.drain(error) == OutputDrainResult::Pending) {
        check(steady_clock::now() < limit, "unbounded drain");
        wait();
    }
    check(error.find("failed to drain") != std::string::npos, "stalled PCM reported completion");
}

int main() {
    StreamDescription source;
    source.sampleRate = 44100;
    source.channels = 2;
    AudioOutputRequest request;
    AlsaOutput output;
    AudioOutputSession session;
    std::string error;
    const auto run = [&](int expected, const std::string &route = {}) {
        const auto result = output.open(request, source, session, error, nullptr);
        check(result == expected && opens.empty(), "wrong result or missing open: " + error);
        check(output.isOpen() == (result == LazerAudioOk), "wrong PCM ownership");
        if (result == LazerAudioOk) {
            check(!session.exclusive && session.formatSelection == LazerAudioFormatSelectionSharedMix,
                "fallback was not shared");
            check(session.description.starts_with("ALSA " + route + " /"), session.description);
        }
    };

    opens = {{"default", 0}};
    run(LazerAudioOk, "default");
    opens = {{"default", -EBUSY}, {"pipewire", 0}};
    run(LazerAudioOk, "pipewire");
    request.deviceId = "default";
    opens = {{"default", -EBUSY}, {"pipewire", -ENOENT}, {"pulse", 0}};
    run(LazerAudioOk, "pulse");
    checkDrain(output, session, error);
    opens = {{"default", -EBUSY}, {"pipewire", -ENOENT}, {"pulse", -ECONNREFUSED}};
    run(LazerAudioErrorDevice);
    check(error.find("default") != std::string::npos && error.find("pipewire") != std::string::npos &&
        error.find("pulse") != std::string::npos, "lost the attempted routes: " + error);

    opens = {{"default", -EACCES}};
    run(LazerAudioErrorDevice);
    for (const auto *device : {"hw:1,0", "pulse", "pipewire"}) {
        request.deviceId = device;
        opens = {{device, -EBUSY}};
        run(LazerAudioErrorDevice);
    }
    request.deviceId.clear();
    request.exclusive = true;
    opens = {{"hw:0,0", 0}};
    check(output.open(request, source, session, error, nullptr) == LazerAudioOk && session.exclusive,
        "expected direct hardware mode");
    check(output.start(error) == LazerAudioOk, error);
    const size_t before = padding;
    available = session.bufferFrames - 1;
    check(output.drain(error) == OutputDrainResult::Pending, "lost the final direct PCM frame");
    check(output.waitForReady(0, error) != OutputWaitResult::Error && padding == before,
        "padded a direct output");
    available = session.bufferFrames;
    check(output.drain(error) == OutputDrainResult::Drained, "direct output did not drain");
    opens = {{"hw:0,0", -EBUSY}};
    run(LazerAudioErrorDevice);
    request.exclusive = false;
    request.bitPerfect = true;
    source.lossless = source.integerPcm = source.canonicalChannelLayout = true;
    source.decoderFormatMatchesStream = true;
    source.bitsPerSample = 16;
    opens = {{"hw:0,0", -EBUSY}};
    run(LazerAudioErrorDevice);

    request.bitPerfect = false;
    request.exclusive = true;
    source.dsd = source.rawDsd = true;
    source.dsdRateMultiplier = 64;
    source.sampleRate = 352800;
    request.requireDoP = true;
    request.desired.sampleRate = 176400;
    request.desired.bitsPerSample = request.desired.containerBitsPerSample = 24;
    opens = {{"hw:0,0", -EBUSY}};
    run(LazerAudioErrorDevice);
    request.requireDoP = false;
    request.requireNativeDsd = request.desired.nativeDsd = true;
    opens = {{"hw:0,0", -EBUSY}};
    run(LazerAudioErrorDevice);
    std::cout << "ALSA shared fallback, end-of-stream drain and strict device selection passed\n";
}
