# Plan: Stem Separator for macOS

Turn `stem-separator.sh` into a native macOS app that works on a Mac with nothing preinstalled: no Homebrew, no Python, no ffmpeg, no Terminal.

**Status (2026-12-18):** all milestones are done and 0.1.0 is released. It was installed and run on a Mac that had never seen the app.

## 1. Scope

**In v1.0**

- HandBrake-style queue: add audio or video files, configure them, press Start, files are processed one after another
- First-run setup that installs Python, the ML libraries and the models by itself
- ffmpeg shipped inside the app
- GPU acceleration on Apple Silicon
- Signed and notarized DMG
- sample rate choice for the output (user should set their default)

**Not in v1.0** (see "Later")

- Intel Macs (PyTorch no longer publishes x86_64 macOS builds)
- Mac App Store (incompatible with the AGPL and with downloading code at runtime)
- In-app stem player, watch folders, CLI for the app

## 2. Technical choices

| Area | Choice | Why |
|---|---|---|
| UI | Swift 6 + SwiftUI | Native, little code for this kind of UI |
| Minimum OS | macOS 14, arm64 | Required by current PyTorch wheels |
| Python | [uv](https://github.com/astral-sh/uv) binary bundled in the app | uv downloads a standalone CPython *and* creates the venv. The user needs no system Python |
| Packages | Hash-pinned `requirements.lock` in the app bundle | Every user gets the exact versions we tested |
| Inference | `demucs-infer` 4.4.0 in a Python worker process | Already proven by the script. A separate process means a Python crash can't take down the app, and Cancel is reliable |
| Device | MPS (Apple GPU), automatic CPU fallback | See below |
| Decoding / encoding | Bundled ffmpeg, built by us, audio-focused | Homebrew's build is dynamically linked and can't be shipped. Video decoding and encoding are not needed, which keeps it small |
| Distribution | Developer ID + notarization, DMG on GitHub Releases | Opens without Gatekeeper warnings |

### GPU support (verified)

demucs-infer disables `mps`. The cause is a small bug: `spec.ispectro` moves its result to the CPU and never moves it back. With that patched in memory, on an M1 Ultra, `htdemucs_6s`, 60 s of audio, `shifts=0`:

| Device | Time |
|---|---|
| CPU (what the script uses today) | 31.3 s |
| MPS | 3.5 s |

Maximum difference between the two outputs: 5.7e-7, i.e. the same result, about 9x faster. The worker will apply this patch, and we should also send it upstream.

## 3. Architecture

```
StemSeparator.app
├── SwiftUI app
│   ├── Queue + job runner        one job at a time
│   ├── SetupManager              runs uv, downloads models
│   └── WorkerClient              JSON lines over stdin/stdout
└── Resources
    ├── uv
    ├── ffmpeg
    ├── requirements.lock
    └── worker/                   our Python code, ~300 lines

~/Library/Application Support/StemSeparator/
├── python/                       standalone CPython, installed by uv
├── venv/                         torch, demucs-infer, numpy, ...  (~430 MB)
├── models/                       downloaded checkpoints
└── setup.json                    what is installed, and which version
```

Nothing is written into the app bundle (that would break the signature) and nothing is installed globally. Deleting the Application Support folder is a full uninstall.

### Lifecycle of one job

1. **Probe** (Swift → ffmpeg): duration, audio tracks, channels
2. **Decode** (ffmpeg): selected audio track → stereo float WAV in a temp dir
3. **Separate** (worker): run the model on MPS, report progress per chunk
4. **Encode** (ffmpeg): stems → chosen output format and sample rate, named `Song - Vocals.wav` etc., as the script does today
5. **Commit**: move finished files into the destination in one go, delete temp files. A cancelled or failed job leaves nothing half-written behind

### Worker protocol

One JSON object per line. Logs go to stderr so they can't corrupt the stream.

```json
→ {"cmd":"separate","id":"a1","input":"/tmp/in.wav","model":"htdemucs_6s","out":"/tmp/out","shifts":1,"overlap":0.25}
← {"event":"progress","id":"a1","fraction":0.42}
← {"event":"done","id":"a1","stems":{"vocals":"/tmp/out/vocals.wav"}}
← {"event":"error","id":"a1","message":"..."}
```

## 4. User experience

### First run

A single setup window:

1. Explains what will be downloaded, how big it is, and checks free disk space
2. The user chooses the output folder (required, no default), then allows the downloads
3. Progress for each step: Python → libraries → default model → self-test (separates a 2-second clip, which also decides MPS vs. CPU)
4. On failure: a readable message, **Retry** (resumes where it stopped) and **Show Log**

Other models download on demand, the first time a queued job needs them, or ahead of time from Settings → Models.

### Main window

```
┌──────────────────────────────────────────────────────────┐
│  [+ Add]  [▶ Start]  [■ Stop]                        [⚙] │
├──────────────────────────────┬───────────────────────────┤
│ QUEUE                        │ 01 - Land Of Plenty.flac  │
│                              │ 4:12 · FLAC · stereo      │
│ ✓ 01 - Land Of Plenty.flac   │                           │
│   Done · 0:19                │ Preset  [Music, 6 stems▾] │
│ ◐ 02 - Another Song.mp3      │ Audio track  [1: Stereo▾] │
│   Separating ████░░░ 58%     │ Output  [WAV 24-bit    ▾] │
│ ○ Fleabag S01E05.mkv         │ Sample rate [44.1 kHz  ▾] │
│   Waiting · Dialogue split   │ Save to [Your folder…]    │
│                              │ ▸ Advanced                │
│  Drop files or folders here  │   Shifts, overlap         │
├──────────────────────────────┴───────────────────────────┤
│  File 2 of 3                                             │
└──────────────────────────────────────────────────────────┘
```

- Add via button or drag and drop
- Settings are per file, with "Apply to all"
- Queue can be reordered and added to while it is running
- A failed file is marked and the queue continues with the next one
- Queue survives quitting the app
- The Mac doesn't go to sleep while the queue is running; notification when it finishes
- Video files with several audio tracks (languages, commentary) get a track picker

### Presets

Users pick an outcome, not a model name.

| Preset | Model | Output |
|---|---|---|
| Music, 4 stems | `htdemucs` | Vocals, Drums, Bass, Other |
| Music, 4 stems (best) | `htdemucs_ft` | same, roughly 4x slower |
| Music, 6 stems | `htdemucs_6s` | + Guitar, Piano (piano quality is experimental) |
| Karaoke | `htdemucs_ft`, two stems | Vocals, No Vocals |
| Movie / TV: voices | `htdemucs_ft`, two stems | Vocals, No Vocals |

Output formats: WAV (16-bit, 24-bit, 32-bit float), FLAC, AIFF, MP3, AAC.

Sample rate: the user sets a default in Settings and can override it per file. The models work at 44.1 kHz, so any other rate is produced by resampling in the encode step (a higher rate does not add detail).

## 5. Repository layout

```
stem-separator/
├── app/               Xcode project and Swift sources
├── worker/            Python worker, its test, requirements.in / requirements.lock
├── licenses/          license texts shipped in the app
├── design/            icon master
├── scripts/           fetch-uv, build-ffmpeg, release (sign, notarize, DMG)
├── stem-separator.sh  the original CLI, kept as is
├── README.md
├── CHANGELOG.md
├── PLAN.md
└── LICENSE
```

Binaries (uv, ffmpeg) are not committed; the scripts fetch or build them.

## 6. Milestones

Each one ends in something that can be tried.

1. ✅ **Worker.** Python worker with JSON protocol, MPS patch, progress, CPU fallback. *Done when:* it separates a file from the Terminal and matches the script's output.
2. ✅ **Bootstrap.** SetupManager with uv, lockfile, model downloads with checksum verification, resume, self-test. *Done when:* setup succeeds starting from an empty Application Support folder.
3. ✅ **App MVP.** (built before milestone 2, using the dev venv) Queue UI, job runner, presets, WAV output, using a dev ffmpeg. *Done when:* a mixed queue of music and video files runs start to finish.
4. ✅ **Bundle ffmpeg.** Reproducible build script, all output formats, audio track picker. *Done when:* the app works with Homebrew removed from `PATH`.
5. ✅ **Polish.** Persistent queue, errors and logs, notifications, sleep prevention, Settings (default sample rate, models, disk usage, reset environment), app icon.
6. ✅ **Release.** Signing (including the bundled `uv` and `ffmpeg`), notarization, DMG, license notices for bundled components (ffmpeg and LAME are LGPL: ship their notices and a pointer to the exact sources and build script). *Done when:* it installs and runs on a clean Mac or a fresh user account.

## 7. Risks

- **MPS on other chips / macOS versions.** Only tested on an M1 Ultra so far. Mitigation: self-test at setup and CPU fallback.
- **Memory on long files.** A two-hour movie as float audio with several stems is many GB if held in RAM, especially on an 8 GB Mac. Mitigation: the worker processes long inputs in windows and streams stems to disk. Needs to be designed in milestone 1.
- **Model hosting.** Weights come from Meta's CDN and upstream is archived. Mitigation: URLs and checksums live in one manifest so a mirror can be added.
- **License of the weights.** Demucs code is MIT, but the terms for the pretrained weights are less clearly stated (training data includes non-commercial material). We download them and don't redistribute them; the README should say so.
- **PyPI / network failures during setup.** Mitigation: resumable, idempotent setup steps with a readable log.

## 8. Later

- "Open With" in Finder, and a time-remaining estimate
- A manual CPU / GPU switch in Settings
- Send the MPS fix upstream to demucs-infer
- "No vocals" as input minus vocals, so two-stem results add back up to the source exactly

- Dialogue / Music / Effects preset for film audio (demucs-infer's catalog already lists the MVSEP CDX23 cinematic models, which fit the movie use case much better than a vocals split)
- Surround-aware processing for 5.1 sources
- Stem preview player with solo / mute
- Auto-update via Sparkle

## 9. Open decisions

1. **Name.** Working title: "Stem Separator".

Decided:

- **License:** AGPL-3.0-or-later.
- **Signing:** Developer ID, using the existing Apple Developer account. Notarization credentials (app-specific password) live in the Keychain, never in the repository.
