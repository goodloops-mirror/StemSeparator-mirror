#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-or-later
# Downloads the pinned uv release for Apple Silicon into vendor/uv, verifying its checksum.
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
version="$(tr -d '[:space:]' < "$root/scripts/uv-version.txt")"
name="uv-aarch64-apple-darwin"
base="https://github.com/astral-sh/uv/releases/download/$version"

if [[ -x "$root/vendor/uv" ]] && [[ "$("$root/vendor/uv" --version)" == "uv $version"* ]]; then
  echo "uv $version already present"
  exit 0
fi

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
curl -fsSL -o "$work/$name.tar.gz" "$base/$name.tar.gz"
curl -fsSL -o "$work/$name.tar.gz.sha256" "$base/$name.tar.gz.sha256"
expected="$(awk '{print $1}' "$work/$name.tar.gz.sha256")"
actual="$(shasum -a 256 "$work/$name.tar.gz" | awk '{print $1}')"
[[ "$expected" == "$actual" ]] || { echo "checksum mismatch for $name.tar.gz" >&2; exit 1; }

tar -xzf "$work/$name.tar.gz" -C "$work"
mkdir -p "$root/vendor"
install -m 755 "$work/$name/uv" "$root/vendor/uv"
echo "installed uv $version"
