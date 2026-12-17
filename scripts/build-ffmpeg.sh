#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-or-later
#
# Builds the ffmpeg that ships inside the app, into vendor/ffmpeg.
#
# It is a deliberately small build: LGPL (no GPL or nonfree parts), static, Apple Silicon only,
# with networking compiled out entirely. It can decode what people feed the app and encode only
# the formats the app writes: WAV, AIFF, FLAC, MP3 (LAME) and AAC.
#
# Needs the Xcode command line tools. Downloads the two source archives listed in
# ffmpeg-sources.sh and refuses to build unless they match the pinned SHA-256.
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=ffmpeg-sources.sh
source "$root/scripts/ffmpeg-sources.sh"

cache="$root/vendor/sources"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
mkdir -p "$cache"
export MACOSX_DEPLOYMENT_TARGET=14.0

fetch() {  # url sha256 -> prints the path of the verified archive
  local url="$1" sha="$2" file="$cache/$(basename "$1")"
  if [[ ! -f "$file" ]] || [[ "$(shasum -a 256 "$file" | awk '{print $1}')" != "$sha" ]]; then
    echo "Downloading $url" >&2
    curl -fL --retry 3 -o "$file.part" "$url" >&2
    mv "$file.part" "$file"
  fi
  local actual
  actual="$(shasum -a 256 "$file" | awk '{print $1}')"
  if [[ "$actual" != "$sha" ]]; then
    echo "error: $(basename "$file") has SHA-256 $actual, expected $sha" >&2
    rm -f "$file"
    exit 1
  fi
  echo "$file"
}

lame_archive="$(fetch "$LAME_URL" "$LAME_SHA256")"
ffmpeg_archive="$(fetch "$FFMPEG_URL" "$FFMPEG_SHA256")"
jobs="$(sysctl -n hw.ncpu)"
prefix="$work/prefix"

echo "== LAME $LAME_VERSION"
mkdir "$work/lame" && tar -xzf "$lame_archive" -C "$work/lame" --strip-components 1
(
  cd "$work/lame"
  CFLAGS="-O2 -arch arm64" ./configure --prefix="$prefix" --disable-shared --enable-static \
    --disable-frontend --disable-decoder
  make -j"$jobs"
  make install
)

echo "== ffmpeg $FFMPEG_VERSION"
mkdir "$work/ffmpeg" && tar -xJf "$ffmpeg_archive" -C "$work/ffmpeg" --strip-components 1
(
  cd "$work/ffmpeg"
  ./configure \
    --cc=clang --arch=arm64 --target-os=darwin \
    --enable-static --disable-shared \
    --disable-autodetect --disable-network --disable-debug --disable-doc \
    --disable-ffplay --disable-ffprobe \
    --enable-zlib --enable-bzlib --enable-libmp3lame \
    --disable-encoders \
    --enable-encoder=pcm_s16le,pcm_s24le,pcm_f32le,pcm_s24be,flac,aac,libmp3lame \
    --disable-muxers --enable-muxer=wav,aiff,flac,ipod,mp3,null \
    --disable-protocols --enable-protocol=file,pipe \
    --extra-cflags="-I$prefix/include -mmacosx-version-min=14.0" \
    --extra-ldflags="-L$prefix/lib -mmacosx-version-min=14.0"
  make -j"$jobs" ffmpeg
  mkdir -p "$root/vendor"
  install -m 755 ffmpeg "$root/vendor/ffmpeg"
)
strip -x "$root/vendor/ffmpeg"

"$root/vendor/ffmpeg" -hide_banner -buildconf > "$root/vendor/ffmpeg.buildinfo"
echo "Built vendor/ffmpeg ($(du -h "$root/vendor/ffmpeg" | awk '{print $1}')), ffmpeg $FFMPEG_VERSION + LAME $LAME_VERSION"
