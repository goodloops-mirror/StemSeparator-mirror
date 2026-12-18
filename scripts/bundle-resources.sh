#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-or-later
# Xcode build phase: copies the worker, its lockfile and manifest, uv and (if present) ffmpeg
# into the app's Resources.
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
dest="$TARGET_BUILD_DIR/$UNLOCALIZED_RESOURCES_FOLDER_PATH"

if [[ ! -x "$root/vendor/uv" ]]; then
  echo "error: vendor/uv is missing. Run scripts/fetch-uv.sh first." >&2
  exit 1
fi
for file in requirements.lock models.json stem_worker.py; do
  if [[ ! -f "$root/worker/$file" ]]; then
    echo "error: worker/$file is missing." >&2
    exit 1
  fi
done

mkdir -p "$dest/worker"
install -m 644 "$root/worker/stem_worker.py" "$root/worker/models.json" "$root/worker/requirements.lock" "$dest/worker/"
install -m 755 "$root/vendor/uv" "$dest/uv"

# License texts for the app and for what it ships.
rm -rf "$dest/licenses"
mkdir -p "$dest/licenses"
cp -R "$root/licenses/" "$dest/licenses/"
install -m 644 "$root/LICENSE" "$root/THIRD-PARTY-NOTICES.md" "$dest/licenses/"
if [[ -f "$root/vendor/ffmpeg.buildinfo" ]]; then
  install -m 644 "$root/vendor/ffmpeg.buildinfo" "$dest/licenses/"
fi
if [[ -x "$root/vendor/ffmpeg" ]]; then
  install -m 755 "$root/vendor/ffmpeg" "$dest/ffmpeg"
elif [[ "${CONFIGURATION:-}" == "Release" ]]; then
  echo "error: vendor/ffmpeg is missing. Run scripts/build-ffmpeg.sh first." >&2
  exit 1
else
  echo "warning: vendor/ffmpeg is missing, this debug build will use Homebrew's ffmpeg. Run scripts/build-ffmpeg.sh." >&2
fi
