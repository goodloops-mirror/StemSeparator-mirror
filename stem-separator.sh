#!/usr/bin/env zsh
set -euo pipefail

VENV_DIR="$PWD/venv"
OUT_DIR="$PWD/output"
MODEL="htdemucs_6s"

usage() {
  cat <<'EOF'
Usage:
  ./stem-separator.sh setup
  ./stem-separator.sh <model> <audio_or_video_file> [extra demucs flags...]

Common workflows:
  Music (6 stems):  ./stem-separator.sh htdemucs_6s song.flac
  Movie audio:      ./stem-separator.sh htdemucs_ft movie.mkv --two-stems=vocals
EOF
}

setup_venv() {
  python3 -m venv "$VENV_DIR"
  source "$VENV_DIR/bin/activate"
  python -m pip install --upgrade pip
  python -m pip install demucs-infer
}

rename_stems() {
  local track_dir="$1"
  local prefix="$2"
  local stem_file stem_lower label dest

  for stem_file in "$track_dir"/*.wav(N); do
    stem_lower="${stem_file:t:r}"
    case "$stem_lower" in
      bass)       label="Bass" ;;
      drums)      label="Drums" ;;
      guitar)     label="Guitar" ;;
      other)      label="Other" ;;
      piano)      label="Piano" ;;
      vocals)     label="Vocals" ;;
      no_vocals)  label="No Vocals" ;;
      *)          label="${(C)stem_lower}" ;;
    esac

    dest="$track_dir/${prefix} - ${label}.wav"
    mv -f "$stem_file" "$dest"
  done
}

if [[ $# -eq 0 ]]; then
  usage
  exit 1
fi

if [[ "$1" == "setup" ]]; then
  setup_venv
  exit 0
fi

if [[ $# -lt 2 ]]; then
  usage
  exit 1
fi

MODEL="$1"
INPUT_FILE="$2"
shift 2

mkdir -p "$OUT_DIR"

EXT="${INPUT_FILE##*.}"
EXT="${EXT:l}"
SOURCE_AUDIO="$INPUT_FILE"

case "$EXT" in
  mp4|mkv|mov|avi|m4v|webm)
    BASENAME="${INPUT_FILE:t:r}"
    SOURCE_AUDIO="$OUT_DIR/${BASENAME}_extracted.wav"
    ffmpeg -y -i "$INPUT_FILE" -vn -acodec pcm_s16le "$SOURCE_AUDIO"
    ;;
esac

"$VENV_DIR/bin/python" -m demucs_infer -n "$MODEL" -o "$OUT_DIR" "$@" "$SOURCE_AUDIO"

TRACK_NAME="${SOURCE_AUDIO:t:r}"
TRACK_DIR="$OUT_DIR/$MODEL/$TRACK_NAME"

if [[ -d "$TRACK_DIR" ]]; then
  rename_stems "$TRACK_DIR" "$TRACK_NAME"
fi
