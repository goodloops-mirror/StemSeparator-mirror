# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Fixed

- The first-run screens showed a generic symbol instead of the app icon
- Surround sources were mixed down by ffmpeg's implicit rules, which made the result about 2 dB hotter than other tools and could push it past full scale. The downmix is now explicit and tested, so levels are predictable
- Stems were each scaled on their own when one would have clipped, which shifted their levels against each other. All stems now share one scale, so their balance is preserved
- The queue could freeze for good in the middle of a file: after ffmpeg had already finished, `Process.waitUntilExit()` never returned (reproduced about once per hundred runs). The app now learns about process exits from a termination handler instead
- Setup failed when the app was started from Xcode: Xcode's Metal validation variables were passed on to the worker and made PyTorch's GPU code abort. Child processes no longer inherit `DYLD_*`, `MTL_*` or `METAL_*` variables
- The Python installer left a `python3.12` link in `~/.local/bin`; it now writes nothing outside the app's folder
- If the GPU cannot run the model at all, setup now falls back to the CPU instead of failing

### Added

- Release build: `scripts/release.sh` produces a Developer ID signed, notarized and stapled disk image, with the FFmpeg and LAME source archives and checksums beside it
- License texts for the app, FFmpeg, LAME and uv are included in the app (Help → Licenses), with a link to the source code (Help → Source Code)
- The queue is saved and restored when the app is relaunched (`queue.json` in the app's data folder). Files that moved are marked as failed instead of disappearing, and a file that was mid-run starts over
- Hidden `.stemseparator-…` work folders left by a crash or force quit are removed at launch, only in folders the app has saved results to, only if nothing has changed in them for 10 minutes, and only real folders (never links). Every removal is logged to `~/Library/Logs/StemSeparator/cleanup.log`
- Notification (and a Dock bounce) when a queue finishes while the app is in the background; can be turned off in Settings → Defaults
- Settings → Storage: disk space used, shortcuts to the app's data and log folders, and "Reset Environment", which deletes Python and the libraries but keeps models and the queue
- Settings → Models: remove a downloaded model to free space
- Failed files show their error in the inspector with Try Again and Show Logs, and "Clear Finished" removes completed files from the list
- Surround downmix choice for 5.1 and 7.1 sources: a standard stereo downmix (front channels at full level, centre and surrounds 3 dB lower, no LFE) or the centre channel only, which is where most dialogue lives. The picker appears for multichannel tracks
- App icon (`design/AppIcon-1024.png` is the 1024 px master the asset catalog is generated from)
- Early version of the native macOS app (runs from Xcode)
  - Queue for audio and video files, processed in sequence, with progress and Stop
  - Per-file preset, audio track, output format, sample rate and destination
  - Defaults for new files in Settings
- ffmpeg 9.1 with LAME 4.1 bundled in the app: a minimal, static, LGPL, Apple Silicon build with networking compiled out, produced by a reproducible script from checksum-pinned sources (`scripts/build-ffmpeg.sh`, `scripts/test-ffmpeg.sh`)
- First-run setup: the app installs its own Python 3.12 (via a bundled copy of uv) and the pinned, hash-verified libraries into `~/Library/Application Support/StemSeparator`, downloads the default model and runs a short self-test
- Consent screen on first launch that lists every server the app will contact and what it will write to disk, with Allow / Don't Allow; Settings → Network shows the same list with a switch per group; model downloads are refused without consent and from any other host
- Model downloads with resume, SHA-256 verification and progress; models are fetched automatically when a queued file needs one, or from Settings → Models
- `scripts/fetch-uv.sh`, `scripts/lock.sh` and a dependency lockfile
- Python worker for the app
  - GPU acceleration on Apple Silicon (MPS), with CPU fallback
  - Streams audio to and from disk, so memory use stays flat for long files
- `stem-separator.sh`: command line stem separation based on demucs-infer
  - `setup` command that creates a virtual environment and installs demucs-infer
  - Audio extraction from video files (mp4, mkv, mov, avi, m4v, webm) via ffmpeg
  - Pass-through of extra demucs flags, e.g. `--two-stems=vocals`
  - Readable output names, e.g. `Song - Vocals.wav`
- README with usage instructions
- Development plan for the native macOS app (`PLAN.md`)
- AGPL-3.0-or-later as the project license
