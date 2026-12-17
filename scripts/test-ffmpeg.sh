#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-or-later
# Checks that vendor/ffmpeg is what the app expects: licence, linkage, no networking, and every
# output format the app offers, using the same arguments as the app (FFmpeg.swift, Job.swift).
# Optional: pass media files to check that they can be probed and decoded.
set -uo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
ff="$root/vendor/ffmpeg"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
failed=0

check() {  # description, then a command that must succeed
  local what="$1"; shift
  if "$@" >/dev/null 2>&1; then echo "ok    $what"; else echo "FAIL  $what"; failed=1; fi
}
# ffmpeg -i without an output file prints the report but exits non-zero, hence "|| true".
info() { "$ff" -hide_banner -i "$1" 2>&1 || true; }
has() { grep -q -- "$1"; }

[[ -x "$ff" ]] || { echo "vendor/ffmpeg is missing: run scripts/build-ffmpeg.sh"; exit 1; }

# Licence and linkage
conf="$("$ff" -hide_banner -buildconf 2>&1)"
check "LGPL build (no --enable-gpl, --enable-nonfree)" bash -c '! grep -qE -- "--enable-(gpl|nonfree)" <<<"$0"' "$conf"
check "only system libraries are linked" bash -c '! otool -L "$0" | tail -n +2 | grep -vE "^\s+(/usr/lib/|/System/Library/)"' "$ff"
check "arm64 only" bash -c 'file "$0" | grep -q "arm64" && ! file "$0" | grep -q x86_64' "$ff"
protocols="$("$ff" -hide_banner -protocols 2>&1 | tr -s ' \n' ' ')"
check "no network protocols (only file, pipe)" bash -c '! grep -qiE "http|tcp|udp|rtmp|rtp|tls" <<<"$0"' "$protocols"
check "no video encoders" bash -c '! "$0" -hide_banner -encoders 2>&1 | grep -qE "^ V[.A-Z]{5} [^ =]"' "$ff"

# Source: 3 s of stereo sine at 44.1 kHz, as the worker produces it
"$ff" -nostdin -v error -f lavfi -i "sine=frequency=440:duration=3,aformat=channel_layouts=stereo:sample_rates=44100" \
  -c:a pcm_f32le "$tmp/src.wav"

enc() {  # name, extension, expected text in ffmpeg's report, rate, then codec arguments
  local name="$1" ext="$2" want="$3" rate="$4"; shift 4
  "$ff" -nostdin -v error -y -i "$tmp/src.wav" -ar "$rate" "$@" "$tmp/$name.$ext"
  info "$tmp/$name.$ext" | has "$want"
}
check "WAV 16-bit @ 44.1 kHz" enc wav16 wav "pcm_s16le.*44100 Hz" 44100 -c:a pcm_s16le -rf64 auto
check "WAV 24-bit @ 96 kHz" enc wav24 wav "pcm_s24le.*96000 Hz" 96000 -c:a pcm_s24le -rf64 auto
check "WAV 32-bit float @ 48 kHz" enc wav32 wav "pcm_f32le.*48000 Hz" 48000 -c:a pcm_f32le -rf64 auto
check "FLAC 24-bit @ 88.2 kHz" enc flac flac "flac.*88200 Hz.*s32 (24 bit)" 88200 -c:a flac -sample_fmt s32 -bits_per_raw_sample 24
check "AIFF 24-bit @ 48 kHz" enc aiff aiff "pcm_s24be.*48000 Hz" 48000 -c:a pcm_s24be
check "MP3 320 kbps @ 44.1 kHz" enc mp3 mp3 "mp3.*44100 Hz.*320 kb/s" 44100 -c:a libmp3lame -b:a 320k
check "AAC 256 kbps @ 48 kHz (m4a)" enc aac m4a "aac (LC).*48000 Hz" 48000 -c:a aac -b:a 256k
check "volume filter" "$ff" -nostdin -v error -y -i "$tmp/src.wav" -af volume=0.5 -c:a pcm_s16le "$tmp/vol.wav"

# The app decodes everything to 44.1 kHz stereo float. Try 5.1 input.
"$ff" -nostdin -v error -f lavfi -i "sine=frequency=330:duration=2,aformat=channel_layouts=5.1:sample_rates=48000" \
  -c:a pcm_s16le "$tmp/surround.wav"
check "5.1 input decodes to stereo 44.1 kHz float" bash -c '
  "$0" -nostdin -v error -y -i "$1/surround.wav" -map 0:a:0 -vn -ac 2 -ar 44100 -c:a pcm_f32le -rf64 auto "$1/dec.wav" &&
  "$0" -hide_banner -i "$1/dec.wav" 2>&1 | grep -q "pcm_f32le.*44100 Hz, stereo"' "$ff" "$tmp"
check "refuses network URLs" bash -c '! "$0" -nostdin -v error -i http://127.0.0.1:9/x.wav -f null - 2>&1 | grep -qiE "connect|refused|timed"' "$ff"

for media in "$@"; do
  check "probe and decode: $(basename "$media")" bash -c '
    "$0" -hide_banner -i "$1" 2>&1 | grep -q "Audio:" &&
    "$0" -nostdin -v error -y -i "$1" -map 0:a:0 -vn -ac 2 -ar 44100 -c:a pcm_f32le -rf64 auto "$2/media.wav"' "$ff" "$media" "$tmp"
done

exit $failed
