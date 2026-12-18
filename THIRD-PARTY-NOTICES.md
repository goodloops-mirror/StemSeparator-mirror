# Third-party notices

Stem Separator is Copyright © 2026 Stem Separator contributors and is licensed under the
GNU Affero General Public License, version 3 or later (see `LICENSE`).
Its source code is at <https://github.com/goodloops-mirror/StemSeparator-mirror>.

## Shipped inside the app

### FFmpeg 9.1
- <https://ffmpeg.org> — GNU Lesser General Public License 2.1 or later (`ffmpeg/COPYING.LGPLv2.1`, `ffmpeg/LICENSE.md`)
- Built without GPL or nonfree parts, unmodified, as a separate program. The exact configuration is in `ffmpeg.buildinfo`.

### LAME 4.1
- <https://lame.sourceforge.io> — GNU Library General Public License 2 or later (`lame/COPYING`, `lame/LICENSE`)
- Unmodified, statically linked into the bundled `ffmpeg`.

The exact source archives of FFmpeg and LAME are published next to every release of the app, and
`scripts/build-ffmpeg.sh` in the source repository rebuilds the bundled `ffmpeg` from them, so it can be
modified, relinked and replaced.

### uv 0.13.17
- <https://github.com/astral-sh/uv> — MIT or Apache License 2.0, at your choice (`uv/LICENSE-MIT`, `uv/LICENSE-APACHE`)
- Unmodified official binary.

## Downloaded by the app on your Mac (not shipped with it)

After asking first, the app downloads Python, the Python libraries (including PyTorch and demucs-infer)
and the separation models. Each comes from its publisher under its own license; the libraries' license
files are installed alongside them. The models are published by Meta for use with Demucs; see
<https://github.com/facebookresearch/demucs> for their terms.
