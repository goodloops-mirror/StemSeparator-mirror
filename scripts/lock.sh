#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-or-later
# Regenerates worker/requirements.lock (all versions pinned, with hashes) for Python 3.12 on Apple Silicon.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
"$root/vendor/uv" pip compile "$root/worker/requirements.in" \
  --python-version 3.12 --python-platform aarch64-apple-darwin \
  --generate-hashes --no-header --quiet -o "$root/worker/requirements.lock"
