# Stem Separator

Split music and movie audio into separate stems (vocals, drums, bass, ...) locally on your Mac. Nothing is uploaded anywhere.

**[Download the latest release](https://github.com/goodloops-mirror/StemSeparator-mirror/releases/latest)** · Apple Silicon · macOS 14 or later

## Install

1. Open the disk image and drag **Stem Separator** to Applications.
2. Start it. The first screen lists what will be downloaded and from where, asks you to **choose the folder for your results** (there is no default), and waits for your permission.
3. Setup installs Python, the libraries and the default model (about 170 MB of downloads, about 1 GB on disk) and runs a short self-test.

Nothing has to be installed beforehand: no Homebrew, Python or ffmpeg. The app is signed and notarized.

## Using it

Drop audio or video files (or folders) on the window, choose what you want for each, and press **Start**. Files are processed one after another, and the results are saved in the folder you chose, or another one per file.

| Preset | Model | You get |
|---|---|---|
| Music, 4 stems | `htdemucs` | Vocals, Drums, Bass, Other |
| Music, 4 stems (best) | `htdemucs_ft` | The same, better and about 4x slower |
| Music, 6 stems | `htdemucs_6s` | Plus Guitar and Piano (piano quality is limited) |
| Karaoke | `htdemucs_ft` | Vocals, No Vocals |
| Movie / TV: voices | `htdemucs_ft` | Vocals, No Vocals |

- **Output:** WAV (16-bit, 24-bit, 32-bit float), FLAC, AIFF, MP3 or AAC, at the sample rate you choose. The models work at 44.1 kHz, so a higher rate does not add detail.
- **Video:** the audio is read from the file; you can pick the track (language, commentary).
- **5.1 and 7.1:** choose a standard stereo downmix, or the centre channel only, which is where film dialogue mostly lives.
- **GPU:** runs on the Apple GPU, with a CPU fallback.
- **Queue:** it is kept when you quit, and you are notified when it finishes in the background.
- **Settings:** defaults for new files, models (download and remove), disk usage, environment reset and network permissions.

## Privacy and network access

Your audio never leaves your Mac, and the app sends no usage data. On first launch it shows every server it will connect to and asks for permission before downloading anything:

| Purpose | Servers |
|---|---|
| Python interpreter (22 MB) | `releases.astral.sh`, falling back to `github.com` and `release-assets.githubusercontent.com` |
| Machine learning libraries (about 95 MB) | `pypi.org`, `files.pythonhosted.org` |
| Separation models (55 to 340 MB each) | `dl.fbaipublicfiles.com` |

Model downloads are refused unless you allowed them, and only from the server listed above; the choice can be changed in Settings → Network. Everything the app installs is in `~/Library/Application Support/StemSeparator`, logs are in `~/Library/Logs/StemSeparator`, and nothing else on the system is changed. Delete the first folder to uninstall.

## Models

| Model | Stems | Notes |
|---|---|---|
| `htdemucs` | Vocals, Drums, Bass, Other | Good default |
| `htdemucs_ft` | Vocals, Drums, Bass, Other | Fine-tuned, better quality, about 4x slower |
| `htdemucs_6s` | Vocals, Drums, Bass, Guitar, Piano, Other | Experimental, piano quality is limited |

Models are downloaded on first use (55 to 340 MB each) and checked against pinned SHA-256 hashes. They are not part of this repository.

## Building from source

1. Fetch the pinned [uv](https://github.com/astral-sh/uv) binary that the app uses to set up Python: `scripts/fetch-uv.sh`
2. Build the ffmpeg that goes into the app: `scripts/build-ffmpeg.sh` (needs the Xcode command line tools and takes a few minutes; without it a debug build falls back to Homebrew's ffmpeg, a release build fails)
3. Open `app/StemSeparator.xcodeproj` in Xcode and press ⌘R.

On first launch the app downloads Python, the libraries (pinned in `worker/requirements.lock`) and a model into `~/Library/Application Support/StemSeparator`. Delete that folder to start over. Set `STEM_SUPPORT_DIR` in the Xcode scheme to use another folder.

To skip the installer and use this repository's `venv/` and demucs-infer's model cache instead, set `STEM_DEV_ENV=1` in the scheme.

`scripts/test-ffmpeg.sh` checks the built ffmpeg; pass it media files to check that they can be read.

After changing dependencies in `worker/requirements.in`, regenerate the lockfile with `scripts/lock.sh`.

To test the Python worker against stock demucs-infer (needs the `htdemucs_6s` model and a 44.1 kHz stereo file of a minute or so):

```bash
venv/bin/python -B worker/tests/check_worker.py path/to/song.wav
```

## Making a release

You need a Developer ID Application certificate and a notary profile in your keychain
(`xcrun notarytool store-credentials stem-separator`, once). Then:

```bash
scripts/release.sh
```

The result is in `dist/`: the disk image, the FFmpeg and LAME sources, and `SHA256SUMS`. Publish all of
them together. `scripts/release.sh --no-notarize` makes a signed test build without contacting Apple.
For a new version, bump `MARKETING_VERSION` in the Xcode project, date the section in `CHANGELOG.md` and tag the commit `vX.Y.Z`.

## Command line script

Requires Python 3 and ffmpeg (`brew install ffmpeg`).

Set up the virtual environment once:

```bash
./stem-separator.sh setup
```

Split a song into 6 stems:

```bash
./stem-separator.sh htdemucs_6s song.flac
```

Split the audio of a video into vocals and everything else:

```bash
./stem-separator.sh htdemucs_ft movie.mkv --two-stems=vocals
```

Results are written to `output/<model>/<track name>/`. Run the script from the project folder: it looks for `venv/` and `output/` in the current directory.

## Credits

- [Demucs](https://github.com/facebookresearch/demucs) by Alexandre Défossez and others at Meta AI Research: the models and the research behind them
- [demucs-infer](https://github.com/openmirlab/demucs-infer): the maintained inference package used here
- [FFmpeg](https://ffmpeg.org) (LGPL) and [LAME](https://lame.sourceforge.io) (LGPL): audio decoding and encoding. The app ships its own minimal static build, made by `scripts/build-ffmpeg.sh` from the pinned sources in `scripts/ffmpeg-sources.sh`
- [PyTorch](https://pytorch.org): model execution

## License

[GNU Affero General Public License v3.0 or later](LICENSE). If you distribute this app or a modified version of it, or let others use a modified version over a network, you have to publish your source code under the same license.

Third-party components and model weights remain under their own terms.
