# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [0.1.0] - 2026-12-18

First release.

### Added

- Native macOS app for Apple Silicon (macOS 14 or later), signed and notarized
- Queue for audio and video files and folders, processed in sequence, with progress and Stop. The queue is kept across relaunches, and you are notified when it finishes in the background
- Presets for 4 or 6 music stems, karaoke and film voices; per-file audio track, output format (WAV, FLAC, AIFF, MP3, AAC), sample rate and destination
- Surround downmix choice for 5.1 and 7.1 sources: standard stereo, or the centre channel only
- GPU acceleration (MPS) with CPU fallback; long files are streamed, so memory use stays flat
- You choose the output folder during setup. There is no default, nothing is preselected, and a folder that has gone missing is reported instead of being recreated
- First-run setup that installs Python, pinned and hash-verified libraries and the default model, after asking. Every server the app contacts is listed and can be switched off
- Model downloads with resume and SHA-256 verification
- Settings for defaults, models, disk usage, environment reset and network permissions
- Bundled minimal LGPL build of FFmpeg 9.1 with LAME 4.1, and license texts for everything shipped
- `scripts/release.sh` for signed, notarized disk images
- `stem-separator.sh`, the command line tool the app grew out of
