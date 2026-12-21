#!/usr/bin/env bash
# Build the pinned upstream FFmpeg revision that exposes raw DSD through its public API.
# Do not replace this with the host package manager: stable distro/Homebrew packages can lack DSD.
set -euo pipefail

readonly FFmpeg_URL="https://github.com/FFmpeg/FFmpeg.git"
readonly FFmpeg_REVISION="c6e28adabac09745f3406ffbf3833b8ac7f3f46a"

if [[ $# -ne 1 || -z "$1" ]]; then
    echo "Usage: $0 <install-prefix>" >&2
    exit 2
fi

prefix="$(cd "$(dirname "$1")" && pwd)/$(basename "$1")"
platform="$(uname -s)"
runner_temp="${RUNNER_TEMP:-${TMPDIR:-/tmp}}"
case "$platform" in
    MINGW*|MSYS*|CYGWIN*) runner_temp="$(cygpath -u "$runner_temp")" ;;
esac
work_root="$runner_temp/lazer-ffmpeg-${FFmpeg_REVISION:0:12}"
source_dir="$work_root/source"

mkdir -p "$work_root" "$prefix"
if [[ ! -d "$source_dir/.git" ]]; then
    mkdir -p "$source_dir"
    git -C "$source_dir" init
    git -C "$source_dir" remote add origin "$FFmpeg_URL"
fi

git -C "$source_dir" fetch --no-tags --depth=1 origin "$FFmpeg_REVISION"
resolved_revision="$(git -C "$source_dir" rev-parse FETCH_HEAD^{commit})"
if [[ "$resolved_revision" != "$FFmpeg_REVISION" ]]; then
    echo "Fetched FFmpeg revision $resolved_revision, expected $FFmpeg_REVISION" >&2
    exit 1
fi
git -C "$source_dir" checkout --force --detach "$resolved_revision"

cd "$source_dir"
ffmpeg_shlibdir="$prefix/lib"
configure_args=(
    "--prefix=$prefix"
    "--libdir=$prefix/lib"
    "--incdir=$prefix/include"
    --enable-shared
    --disable-static
    --disable-programs
    --disable-doc
    --disable-debug
    --disable-autodetect
    --disable-avdevice
    --disable-avfilter
    --disable-swscale
    # Ship the same minimal decoder set as the Android/iOS SDKs. The full
    # default FFmpeg build carries every encoder, muxer, hwaccel, protocol and
    # codec, which made each desktop package tens of megabytes larger while the
    # engine only decodes the formats the app can open.
    --disable-everything
    --enable-small
    --disable-network
    --disable-protocols
    --enable-protocol=file
    --disable-devices
    --disable-zlib
    --disable-bzlib
    --disable-lzma
    --enable-avformat
    --enable-avcodec
    --enable-avutil
    --enable-swresample
    --enable-demuxer=dsf
    --enable-demuxer=iff
    --enable-decoder=dsd_lsbf_planar,dsd_msbf_planar,dst
    --enable-demuxer=aac,mp3,mov,flac,ogg,wav,matroska,ape,asf,wv
    --enable-decoder=aac,mp3,mp3float,flac,vorbis,opus,alac,ape,wmav1,wmav2,wmalossless,wavpack
    '--enable-decoder=pcm*'
    --enable-parser=aac,aac_latm,mpegaudio,flac,vorbis,opus
)
case "$platform" in
    MINGW*|MSYS*|CYGWIN*)
        # Build FFmpeg with the same MSVC toolchain as the Windows runner. Its
        # import libraries are then linkable by the app's Visual Studio CMake
        # build, and the DLLs land in the directory the Windows bundler collects.
        ffmpeg_shlibdir="$prefix/bin"
        configure_args+=(
            --toolchain=msvc
            --target-os=win32
            --arch=x86_64
            --enable-w32threads
        )
        ;;
    *)
        configure_args+=(--enable-pic)
        ;;
esac
configure_args+=("--shlibdir=$ffmpeg_shlibdir")
# Give FFmpeg dylibs a location-independent install name. The desktop bundle copies these shared
# libraries beside liblazer-audio.dylib, whose @loader_path runpath then resolves @rpath entries.
# Keep Linux's normal SONAME/RPATH behavior unchanged.
if [[ "$platform" == Darwin ]]; then
    configure_args+=("--install-name-dir=@rpath")
fi
printf 'FFmpeg revision: %s\nConfigure options: %s\n' \
    "$FFmpeg_REVISION" "${configure_args[*]}" | tee "$work_root/build-info.txt"
if ! ./configure "${configure_args[@]}" 2>&1 | tee "$work_root/configure.log"; then
    if [[ -f ffbuild/config.log ]]; then
        tail -n 120 ffbuild/config.log >&2
    fi
    exit 1
fi

# DSF has its own demuxer, while DFF (including DST-in-DFF) is handled by IFF.
# Keep this explicit: the minimal profile can configure and build successfully
# while a required demuxer or decoder silently remains disabled.
for component in CONFIG_DSF_DEMUXER CONFIG_IFF_DEMUXER CONFIG_MOV_DEMUXER \
    CONFIG_MP3_DEMUXER CONFIG_FLAC_DEMUXER CONFIG_OGG_DEMUXER CONFIG_WAV_DEMUXER \
    CONFIG_AAC_DECODER CONFIG_MP3FLOAT_DECODER CONFIG_FLAC_DECODER CONFIG_ALAC_DECODER \
    CONFIG_VORBIS_DECODER CONFIG_OPUS_DECODER CONFIG_PCM_S16LE_DECODER CONFIG_FILE_PROTOCOL; do
    if ! grep -qE "^#define ${component} 1$" config_components.h; then
        echo "The desktop FFmpeg configuration is missing required $component." >&2
        exit 1
    fi
done

make -j"${FFMPEG_BUILD_JOBS:-2}"
make install

# The engine and FFmpeg dylibs ship side by side. Preserve their @rpath install IDs while giving
# each FFmpeg image a relative runpath for its own transitive @rpath dependencies.
if [[ "$(uname -s)" == Darwin ]]; then
    shopt -s nullglob
    runtime_dylibs=("$prefix"/lib/libav*.dylib "$prefix"/lib/libswresample*.dylib)
    if ((${#runtime_dylibs[@]} == 0)); then
        echo "The macOS FFmpeg SDK did not install its shared runtime dylibs." >&2
        exit 1
    fi
    for dylib in "${runtime_dylibs[@]}"; do
        if ! otool -l "$dylib" | grep -Fq 'path @loader_path ('; then
            install_name_tool -add_rpath @loader_path "$dylib"
        fi
    done
fi

# Keep the LGPL notice and the precise corresponding source revision beside the installed SDK.
license_dir="$prefix/share/lazer-ffmpeg"
mkdir -p "$license_dir"
install -m 0644 COPYING.LGPLv2.1 "$license_dir/COPYING.LGPLv2.1"
{
    cat "$work_root/build-info.txt"
    printf 'Source: https://github.com/FFmpeg/FFmpeg/tree/%s\n' "$FFmpeg_REVISION"
    printf 'License: LGPL-2.1-or-later (FFmpeg upstream default configure profile)\n'
} > "$license_dir/BUILDINFO.txt"

printf 'Installed FFmpeg %s at %s\n' \
    "$(grep -m1 '^#define FFMPEG_VERSION ' config.h | sed 's/.*"\(.*\)".*/\1/')" \
    "$prefix"
