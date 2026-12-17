# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- Early version of the native macOS app (runs from Xcode)
  - Queue for audio and video files, processed in sequence, with progress and Stop
  - Per-file preset, audio track, output format, sample rate and destination
  - Defaults for new files in Settings
- First-run setup: the app installs its own Python 3.12 (via a bundled copy of uv) and the pinned, hash-verified libraries into `~/Library/Application Support/StemSeparator`, downloads the default model and runs a short self-test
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
