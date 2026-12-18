#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-or-later
#
# Builds, signs and (optionally) notarizes a release, into dist/.
#
#   scripts/release.sh                 # signed and notarized
#   scripts/release.sh --no-notarize   # signed only, nothing is sent to Apple
#
# Needs a "Developer ID Application" certificate in the keychain and, for notarization, a keychain
# profile created once with:
#   xcrun notarytool store-credentials stem-separator
# Credentials stay in your keychain; this script only names the profile.
#
# Environment: SIGN_IDENTITY (default: the first Developer ID Application certificate),
#              NOTARY_PROFILE (default: stem-separator)
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"
notarize=yes
[[ "${1:-}" == "--no-notarize" ]] && notarize=no
profile="${NOTARY_PROFILE:-stem-separator}"
identity="${SIGN_IDENTITY:-$(security find-identity -v -p codesigning |
  awk -F'"' '/Developer ID Application/ {print $2; exit}')}"
[[ -n "$identity" ]] || { echo "error: no Developer ID Application certificate found." >&2; exit 1; }

[[ -x vendor/uv ]] || scripts/fetch-uv.sh
[[ -x vendor/ffmpeg ]] || scripts/build-ffmpeg.sh
scripts/test-ffmpeg.sh

dist="$root/dist"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
rm -rf "$dist"
mkdir -p "$dist"

echo "== Building"
xcodebuild -project app/StemSeparator.xcodeproj -scheme StemSeparator -configuration Release \
  -derivedDataPath "$work/dd" ARCHS=arm64 CODE_SIGNING_ALLOWED=NO build >"$work/build.log" 2>&1 ||
  { grep -E "error:" "$work/build.log" >&2; exit 1; }
app="$work/Stem Separator.app"
ditto "$work/dd/Build/Products/Release/StemSeparator.app" "$app"
version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$app/Contents/Info.plist")"
name="StemSeparator-$version"

echo "== Signing $version"
sign() { codesign --force --timestamp --options runtime --sign "$identity" "$@"; }
# Inside out: the bundled tools first, then the app that contains them.
sign "$app/Contents/Resources/ffmpeg"
sign "$app/Contents/Resources/uv"
sign "$app"
codesign --verify --deep --strict "$app"

submit() {  # file
  xcrun notarytool submit "$1" --keychain-profile "$profile" --wait | tee "$work/notary.log"
  grep -q "status: Accepted" "$work/notary.log" || {
    id="$(awk '/ id: / {print $2; exit}' "$work/notary.log")"
    xcrun notarytool log "$id" --keychain-profile "$profile" >&2
    exit 1
  }
}

# The app is notarized and stapled on its own too, so it opens offline once copied out of the image.
if [[ $notarize == yes ]]; then
  echo "== Notarizing the app"
  ditto -c -k --keepParent "$app" "$work/app.zip"
  submit "$work/app.zip"
  xcrun stapler staple "$app"
fi

echo "== Disk image"
mkdir "$work/image"
ditto "$app" "$work/image/Stem Separator.app"
ln -s /Applications "$work/image/Applications"
hdiutil create -quiet -volname "Stem Separator $version" -srcfolder "$work/image" -format UDZO "$dist/$name.dmg"
codesign --force --timestamp --sign "$identity" "$dist/$name.dmg"
if [[ $notarize == yes ]]; then
  echo "== Notarizing the disk image"
  submit "$dist/$name.dmg"
  xcrun stapler staple "$dist/$name.dmg"
fi

# LGPL: the exact sources of what we ship go out together with the release.
cp vendor/sources/ffmpeg-*.tar.xz vendor/sources/lame-*.tar.gz "$dist/"
(cd "$dist" && shasum -a 256 -- * >SHA256SUMS)

echo "== Done"
ls -lh "$dist"
