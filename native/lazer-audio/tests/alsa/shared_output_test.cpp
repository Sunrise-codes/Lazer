// Intercept only device selection. Successful opens configure a real ALSA null
// PCM, so the test cannot play audio or depend on a running desktop session.
#include "output_alsa.h"

#include <alsa/asoundlib.h>
#include <cerrno>
#include <cstdlib>
#include <deque>
#include <iostream>
#include <string>
#include <utility>

using namespace lazer::audio;

namespace {
std::deque<std::pair<std::string, int>> opens;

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
    std::cout << "ALSA shared fallback and strict device selection passed\n";
}
