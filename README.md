<div align="center">

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/logo-dark.png">
  <img src="docs/logo-light.png" width="440" alt="Piano Drop">
</picture>

**Turn piano recordings into MIDI files on your Mac.**<br>
Drop in a WAV, MP3 or M4A of your playing, or record it live from an audio input or from any app that is open on your Mac. You get a `.mid` with every note, its timing, its velocity and the sustain pedal, the chords bar by bar, and a lead sheet as a PDF. Nothing leaves your Mac.

[![License](https://img.shields.io/github/license/deisterpixel/piano-drop?color=1f7ed0)](LICENSE)
[![Last commit](https://img.shields.io/github/last-commit/deisterpixel/piano-drop?color=3fa34d)](https://github.com/deisterpixel/piano-drop/commits/main)
![Status: prototype](https://img.shields.io/badge/status-prototype-e58e0a)
![macOS 14 or later on Apple Silicon](https://img.shields.io/badge/macOS-14%2B_Apple_Silicon-24292f?logo=apple&logoColor=white)<br>
![App: Swift](https://img.shields.io/badge/app-Swift-f05138?logo=swift&logoColor=white)
![Transcription: Python](https://img.shields.io/badge/transcription-Python-3776ab?logo=python&logoColor=white)
![Model: Transkun](https://img.shields.io/badge/model-Transkun-8a5cd6)
![PyTorch](https://img.shields.io/badge/PyTorch-ee4c2c?logo=pytorch&logoColor=white)

<img src="docs/hero.jpg" width="100%" alt="The Piano Drop window with an open piece: a chord timeline, buttons for the score, practice, the arrangement and the lead sheet, key, chord and notes of the moment, notes falling onto 88 keys in one colour for each hand, and hand positions for every chord">

<sub>Rendered from the app with a made-up sample piece.</sub>

[Features](#features) · [Install](#install) · [Usage](#usage) · [How it works](#how-it-works) · [Accuracy](#accuracy) · [Uninstall](#uninstall)

<img src="docs/arrangement.jpg" width="100%" alt="The arrangement of the same piece, eight bars with one chord each above the keyboard, and the first page of its lead sheet with chord diagrams and both hands in notation">

<sub>The arrangement and the lead sheet of the same sample piece.</sub>

<img src="docs/chord.jpg" width="100%" alt="The chord of the moment shown large above the falling notes, with a position for both hands and the next chord, and the same chord in a small window of its own">

<sub>The chord of the moment, large in the app or in a window of its own.</sub>

<img src="docs/score.jpg" width="100%" alt="The sample piece as black notes on white staves above the falling notes, with the notes that are playing lit in one colour for each hand">

<sub>The score of the piece. What is playing lights up.</sub>

</div>

> [!NOTE]
> This is a working prototype. Converting WAV, MP3 and M4A files has been tested on one Mac with an M3 Max. Recording from an audio input and from an open app has been tested with a few real takes. The arrangement and the lead sheet have been checked with a handful of pieces; their tempo and bars are estimates. Dragging files in and out of the window with the mouse has not been tested yet, and there is no ready-made download.

## Features

- **Drag and drop:** drop one or several recordings on the window, or click **Choose File**. Files are converted one after the other.
- **Any open app as a source:** under **Live Input** you can pick a microphone, an audio interface, a virtual device or any app that is open on your Mac, such as a music player, a browser or your music software.
- **See it live:** keys light up with the sound at once. Notes, velocity, chords with hand positions and an early guess of the key appear while you play.
- **Record live,** with pause. Click **Stop & Convert** when you are done and the MIDI file is made from the whole recording.
- **Watch and listen:** play the recording or its MIDI file while the notes fall onto all 88 keys. Their colour shows the velocity, from soft teal to loud pink.
- **Hands and keyboard size:** colour the notes by hand instead, with a bar over the keys where each hand lies, or show only the left or the right hand. Make the keyboard as tall as you like: pick one of three sizes or drag its edge. Which hand plays a note is an estimate.
- **Large chord:** show the chord of the moment large above the notes, with a position for both hands, the next chord and the beats until then. **Detach** moves it to a small window of its own that can stay in front of other apps, for example on a second screen at the piano.
- **Key and chords:** the app finds the key, the chord of the moment with its step in the key, and every chord change. **Chords in This Piece** lists each chord with a simple position for both hands. Click one to see it large; while the piece plays, the large view follows the music.
- **Arrangement:** click **Arrangement** to see every bar with its chords, large enough to read at the piano, four bars to a line. The bar that is playing is marked, and a click on a bar plays from there. The keyboard and the chord list stay below.
- **Score:** click **Score** to read along on staves, black on white, with the chord names above. The notes that are playing light up, and a click plays from there. Drag the handle below to make the notes larger or smaller.
- **Practice:** click **Practice** to slow a piece down to half speed and to repeat a few bars. Drag across bars in the score to choose them.
- **Trim:** cut off what you don't need at the start and end. Drag the two handles on the audio track, or let **Find Silence** set them. Zoom in to place them exactly. You are told how many notes would be cut, and the old files go to the Trash.
- **Lead sheet as a PDF:** click **Lead Sheet** to save the piece on paper: both hands in notation, the melody on one staff, or only bars and chords to play along. Chord names stand above the bars, with a small keyboard diagram for each chord if you like.
- **Tempo and bars:** the app estimates the tempo, 3/4 or 4/4 time and where the bars start. **Tempo & Bars** lets you correct all three, and the piece remembers it.
- **Library:** a sidebar, hidden until you need it, keeps the pieces you recorded or imported. They open at once, without converting again. Star your favorites, sort by date, name, length or key, and drag the edge to make the library wider. Right-click a piece to rename it, show it in the Finder or delete it. To select several at once, hold Shift or Command while you click.
- **No silence:** silence before the first and after the last note is removed. You can turn this off.
- **Notes, velocities and sustain pedal** from the [Transkun](https://github.com/Yujia-Yan/Transkun) piano transcription model, with the key and chords as markers for your music software.
- **The MIDI file lands next to the recording,** with the same name. An existing file is never overwritten; the new one gets a number instead.
- **Runs on your Mac:** on the graphics chip when it can, otherwise on the processor. Nothing is uploaded.
- **Every format macOS can read:** WAV, MP3, M4A, AIFF, FLAC and more.

## Requirements

- A Mac with Apple Silicon and macOS 14 or later (14.2 or later to record open apps)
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

The piece opens when it is done. Press the space bar to play it, click the chord timeline to jump, and drag its title into your music software to use the MIDI file.

### Arrangement and lead sheet

1. Open a piece and click **Arrangement**. The falling notes make room for the bars; click **Arrangement** again to go back.
2. If the bars do not sit right, click **Tempo & Bars**: set the tempo, halve or double it, switch between 3/4 and 4/4, or move the first beat earlier or later. **Back to the Estimate** undoes it.
3. Click **Lead Sheet** next to it, or **Export Lead Sheet…** in the ••• menu. Choose what to show, a title and a name, check the preview and click **Save PDF…**.

### Score and practice

1. Click **Score** to show the notes on staves. Drag the handle below them to change their size; double-click it for the usual size.
2. Click **Practice** and set the speed, from 50 to 100 %.
3. Click **Repeat** or press R to play a few bars over and over. Choose them with the arrows, or drag across them in the score.

### Trim

1. Click **Trim** on the audio track, or **Trim…** in the ••• menu.
2. Drag the left and right handle, or click **Find Silence**. To see more detail, click the plus or pinch on the trackpad. Then click **Save**.

A live recording and its MIDI file are cut, and the versions from before are in the Trash. If you imported the recording, only the MIDI file is cut and your recording stays as it is.

### Large chord

1. Click **Large Chord** above the falling notes, or press ⌘L. It works for an open piece and while listening; the next chord is only known for a piece.
2. Click **Detach**, or press ⇧⌘L, to show it in a small window. Drag its edge to make it larger. **On Top** keeps it in front of other apps.

### Listen and record live

1. Click **Live Input** and choose an audio input, such as a microphone, an interface or a virtual device, or an open app. The first time, macOS asks for permission. For apps you can change it in System Settings › Privacy & Security › Screen & System Audio Recording.
2. What it plays is shown at once. Nothing is saved until you click **Record**.
3. The keyboard is at the top: a key lights up when its note is heard, and the note drops out of it into the last four seconds below. **Chords So Far** collects the chords; their names follow about a second behind. This is a preview: when you stop a recording, all of it is analyzed again in more detail.
4. Click **Pause** or press the space bar for a break. The break is left out of the recording.
5. Click **Stop & Convert**, or the trash button to throw the take away.

The recording is saved as a WAV file in `Music/Piano Drop`, and the MIDI file is written next to it. The notes are made after you stop, from the whole take, so they are as accurate as with a file. For a 3 minute take this takes about 15 to 30 seconds.

An app you record keeps playing on your speakers. Only record what you are allowed to copy.

### Settings

Click the gear or press ⌘, to choose:

| Setting | Default |
| --- | --- |
| Remove silence at the start and end. Live recordings are cut to the same length, files you import are never changed | On |
| Include the sustain pedal | On |
| Write key and chords into the MIDI file | On |
| Ignore very soft notes, below a velocity you choose | Off |
| Note names: English (B, B♭) or German (H, B) | English |
| Folder for live recordings | `Music/Piano Drop` |

### From the terminal

```bash
open -a "Piano Drop" recording.m4a
```

Good to know:

- **Solo piano only.** Other instruments, vocals or drums give wrong notes, from a file and from a live input alike.
- **The notes keep the timing you played.** They are not aligned to a beat grid, and both hands share one track.
- **Key and chords are estimates.** They work best when chords are played clearly. Single notes, fast runs and changes of key can be read differently from how you meant them.
- **Tempo and bars are estimates too.** They fit best when the playing keeps a steady beat. Free playing often needs the tempo or the first beat set by hand, and a fast 3/4 can be read as 4/4.
- **The score and the lead sheet are simplified.** Rhythms are rounded to eighth notes, or to sixteenths in fast runs, which you turn on for the lead sheet. Which hand plays a note is estimated from what a hand can reach and where it was before. Chords that last only one beat are left out.
- **The very lowest and highest keys can be missed** (see [Accuracy](#accuracy)).

## How it works

1. macOS decodes the recording with its own `afconvert` to 44.1 kHz.
2. [`app/convert.py`](app/convert.py) runs Transkun on it with PyTorch, in overlapping 16 second pieces. Transkun scores note intervals with a transformer and a semi-Markov model, described in *Scoring intervals using non-hierarchical transformer for automatic piano transcription* (Yan and Duan, ISMIR 2024).
3. The notes and pedal events are written as a standard MIDI file.
4. [`app/Music.swift`](app/Music.swift) reads it back. The key comes from comparing how long each pitch sounds with the Krumhansl-Kessler key profiles, the chords from the most likely sequence of 14 chord types (Viterbi).

5. [`app/Meter.swift`](app/Meter.swift) finds the beat: it follows the note onsets with a tempo between 45 and 180 beats per minute and places the bar lines where chords change and bass notes fall. [`app/Hands.swift`](app/Hands.swift) shares the notes between the hands with a beam search over reach and movement, and [`app/LeadSheet.swift`](app/LeadSheet.swift) sets them in bars and draws the PDF itself, without a notation library.

The app is written in SwiftUI. [`app/PianoDrop.swift`](app/PianoDrop.swift) holds the window and starts the converter, [`app/Stage.swift`](app/Stage.swift) draws the waveform, falling notes and keyboard, [`app/ChordNow.swift`](app/ChordNow.swift) the large chord and its window, [`app/Arrangement.swift`](app/Arrangement.swift) the bars and the export window, [`app/Score.swift`](app/Score.swift) the notes on staves, [`app/Practice.swift`](app/Practice.swift) speed and repeats, [`app/Trim.swift`](app/Trim.swift) the trimming, [`app/MidiSound.swift`](app/MidiSound.swift) plays the MIDI file as loud as the recording, [`app/LiveRecorder.swift`](app/LiveRecorder.swift) records audio inputs, and [`app/AppTap.swift`](app/AppTap.swift) records open apps with a Core Audio process tap. [`app/build.sh`](app/build.sh) puts a private copy of Python 3.10, the packages from [`app/requirements.txt`](app/requirements.txt) and the model into the app bundle, so the app keeps working wherever it is moved.

The Transkun code in [`transkun/`](transkun) is unchanged from the original. Its own README is in [`docs/transkun.md`](docs/transkun.md).

The pictures in this README are drawn by the app:

```bash
"build/Piano Drop.app/Contents/MacOS/PianoDrop" --readme-art docs
```

## Privacy

The app makes no network connections. Your recordings and MIDI files stay where they are. Live recordings are only saved in the folder you choose on your Mac, and audio inputs and apps are only used while **Listening** or **Recording** is shown. Listening saves nothing. The library is a list of file locations in `~/Library/Application Support/Piano Drop`. Only `app/build.sh` downloads something: Python from the [python-build-standalone](https://github.com/astral-sh/python-build-standalone) project and the packages from PyPI.

## Accuracy

Two tests with recordings of a real acoustic piano:

| Test | Result |
| --- | --- |
| 30 single notes, every third key from A0 to C8 | 26 right; C1, F♯7, A7 and C8 missed; 1 extra note |
| A 16-beat jazz piece in G with chords in both hands, put together from the same recordings, as WAV, MP3 and M4A | 54 of 54 notes right in all three formats |

The second test is easier than a real performance, because it has no room sound and no pedal. A test with a played recording is still to come.

## Uninstall

Delete `Piano Drop.app`. The settings and the library list are small files, which you can remove too. Your recordings and MIDI files stay:

```bash
defaults delete io.github.deisterpixel.piano-drop
rm -r ~/Library/Application\ Support/Piano\ Drop
```

To remove the build files, delete the `piano-drop` folder.

## License

MIT, see [LICENSE](LICENSE). Transkun and its trained model are by Yujia Yan.

Apple, Mac, macOS, Apple Silicon, Logic Pro and GarageBand are trademarks of Apple Inc. Piano Drop is not affiliated with Apple.
