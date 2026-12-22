<div align="center">

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/logo-dark.png">
  <img src="docs/logo-light.png" width="440" alt="Piano Drop">
</picture>

**Turn piano recordings into MIDI files on your Mac.**<br>
Drop in a WAV, MP3 or M4A of your playing, or record it live, and get a `.mid` with every note, its timing, its velocity and the sustain pedal. Nothing leaves your Mac.

[![License](https://img.shields.io/github/license/deisterpixel/piano-drop?color=1f7ed0)](LICENSE)
[![Last commit](https://img.shields.io/github/last-commit/deisterpixel/piano-drop?color=3fa34d)](https://github.com/deisterpixel/piano-drop/commits/main)
![Status: prototype](https://img.shields.io/badge/status-prototype-e58e0a)
![macOS 14 or later on Apple Silicon](https://img.shields.io/badge/macOS-14%2B_Apple_Silicon-24292f?logo=apple&logoColor=white)<br>
![App: Swift](https://img.shields.io/badge/app-Swift-f05138?logo=swift&logoColor=white)
![Transcription: Python](https://img.shields.io/badge/transcription-Python-3776ab?logo=python&logoColor=white)
![Model: Transkun](https://img.shields.io/badge/model-Transkun-8a5cd6)
![PyTorch](https://img.shields.io/badge/PyTorch-ee4c2c?logo=pytorch&logoColor=white)

<img src="docs/hero.jpg" width="100%" alt="The Piano Drop window converting a recording: a waveform, the pitches in it, and notes falling onto a keyboard, with an earlier MIDI file listed below">

<sub>Rendered from the app with sample files.</sub>

[Features](#features) · [Install](#install) · [Usage](#usage) · [How it works](#how-it-works) · [Accuracy](#accuracy) · [Uninstall](#uninstall)

</div>

> [!NOTE]
> This is a working prototype. Converting WAV, MP3 and M4A files has been tested on one Mac with an M3 Max. Recording from a live input has been tested without a real input device so far. Dragging files in and out of the window with the mouse has not been tested yet, and there is no ready-made download.

## Features

- **See the sound turn into notes:** the window shows the waveform, the pitches found in it and the notes falling onto their keys.
- **Drag and drop:** drop one or several recordings on the window, or click **Choose File**. Files are converted one after the other.
- **Record live:** click **Record Live** and pick an audio input: a microphone, an audio interface or a virtual device from a routing app such as [OSX Patchbay](https://github.com/deisterpixel/OSX-Patchbay). Click **Stop & Convert** when you are done and the MIDI file is made from the whole recording.
- **The MIDI file lands next to the recording,** with the same name. An existing file is never overwritten; the new one gets a number instead.
- **Notes, velocities and sustain pedal** from the [Transkun](https://github.com/Yujia-Yan/Transkun) piano transcription model.
- **Runs on your Mac:** on the graphics chip when it can, otherwise on the processor. Nothing is uploaded.
- **Every format macOS can read:** WAV, MP3, M4A, AIFF, FLAC and more.
- **One window, no settings.** Open the MIDI file in any music software, for example Logic Pro or GarageBand.

## Requirements

- A Mac with Apple Silicon and macOS 14 or later
- The Xcode command line tools: `xcode-select --install`
- [uv](https://docs.astral.sh/uv/): `brew install uv`
- About 2 GB of free disk space while building

## Install

```bash
git clone https://github.com/deisterpixel/piano-drop.git
cd piano-drop
app/build.sh
```

This creates `build/Piano Drop.app`, about 900 MB with its own Python and the model inside. Move it to your Applications folder.

The app is signed ad hoc and not notarized by Apple, so it only opens on the Mac that built it without a warning.

## Usage

Open Piano Drop and drop a recording on the window. A 3½ minute recording took about 15 to 40 seconds on an M3 Max.

<img src="docs/done.jpg" width="420" alt="Piano Drop after a conversion: 54 notes found, with buttons to show the MIDI file in Finder or convert another">

### Record live

1. Click **Record Live** and choose an input. The first time, macOS asks whether Piano Drop may use audio inputs.
2. Play. The window shows the waveform and the pitches it hears while you play.
3. Click **Stop & Convert**, or **Discard** to throw the take away.

The recording is saved as a WAV file in `Music/Piano Drop`, and the MIDI file is written next to it. The notes are made after you stop, from the whole take, so they are as accurate as with a file. For a 3 minute take this takes about 15 to 30 seconds.

To record what another app plays, route its sound to a virtual input first, for example with [OSX Patchbay](https://github.com/deisterpixel/OSX-Patchbay): add Piano Drop as a target and choose **Patchbay 1** or **Patchbay 2** in the **Record Live** menu. Only use recordings you are allowed to copy.

From the terminal:

```bash
open -a "Piano Drop" recording.m4a
```

Good to know:

- **Solo piano only.** Other instruments, vocals or drums give wrong notes, from a file and from a live input alike.
- **The notes keep the timing you played.** They are not aligned to a beat grid, and both hands share one track.
- **The very lowest and highest keys can be missed** (see [Accuracy](#accuracy)).

## How it works

1. macOS decodes the recording with its own `afconvert` to 44.1 kHz.
2. [`app/convert.py`](app/convert.py) runs Transkun on it with PyTorch, in overlapping 16 second pieces. Transkun scores note intervals with a transformer and a semi-Markov model, described in *Scoring intervals using non-hierarchical transformer for automatic piano transcription* (Yan and Duan, ISMIR 2024).
3. The notes and pedal events are written as a standard MIDI file.

The app is written in SwiftUI. [`app/PianoDrop.swift`](app/PianoDrop.swift) starts the converter, reads its progress and draws the waveform, pitches and falling notes. [`app/LiveRecorder.swift`](app/LiveRecorder.swift) lists the audio inputs, records the chosen one to a WAV file and measures the pitches for the live view. [`app/build.sh`](app/build.sh) puts a private copy of Python 3.10, the packages from [`app/requirements.txt`](app/requirements.txt) and the model into the app bundle, so the app keeps working wherever it is moved.

The Transkun code in [`transkun/`](transkun) is unchanged from the original. Its own README is in [`docs/transkun.md`](docs/transkun.md).

The pictures in this README are drawn by the app:

```bash
"build/Piano Drop.app/Contents/MacOS/PianoDrop" --readme-art docs
```

## Privacy

The app makes no network connections. Your recordings and MIDI files stay where they are. Live recordings are only saved in `Music/Piano Drop` on your Mac, and audio inputs are only used while **Recording** is shown. Only `app/build.sh` downloads something: Python from the [python-build-standalone](https://github.com/astral-sh/python-build-standalone) project and the packages from PyPI.

## Accuracy

Two tests with recordings of a real acoustic piano:

| Test | Result |
| --- | --- |
| 30 single notes, every third key from A0 to C8 | 26 right; C1, F♯7, A7 and C8 missed; 1 extra note |
| A 16-beat jazz piece in G with chords in both hands, put together from the same recordings, as WAV, MP3 and M4A | 54 of 54 notes right in all three formats |

The second test is easier than a real performance, because it has no room sound and no pedal. A test with a played recording is still to come.

## Uninstall

Delete `Piano Drop.app`. macOS keeps the window position in one small file, which you can remove too:

```bash
defaults delete io.github.deisterpixel.piano-drop
```

To remove the build files, delete the `piano-drop` folder.

## License

MIT, see [LICENSE](LICENSE). Transkun and its trained model are by Yujia Yan.

Apple, Mac, macOS, Apple Silicon, Logic Pro and GarageBand are trademarks of Apple Inc. Piano Drop is not affiliated with Apple.
