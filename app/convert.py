"""Convert piano recordings to MIDI files with Transkun (macOS).

Usage: convert.py [--trim] [--no-pedal] [--min-velocity N] AUDIO [AUDIO ...]

  --trim             start the MIDI file just before the first note
  --no-pedal         leave out the sustain pedal
  --min-velocity N   leave out notes softer than N (1 to 127)

Writes a .mid next to every recording and never overwrites an existing file.
Reads everything macOS can decode (WAV, MP3, M4A, AIFF, FLAC, ...).
Status lines on stdout, tab separated, are read by the Mac app:
  START <audio> | PROGRESS <0..1> | ERROR <audio> <reason>
  DONE <midi> <notes> <from> <to>
From and to are the seconds of the recording that the MIDI file covers.
Known reasons: unreadable, empty, no-notes, not-writable. Others are plain text.
"""
import argparse
import math
import os
import struct
import subprocess
import sys
import tempfile
import types
import warnings
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

warnings.filterwarnings("ignore")

# Transkun imports mir_eval to measure its accuracy, which the app never does. Without it
# SciPy and its Fortran libraries can stay out of the app.
sys.modules.setdefault("mir_eval", types.ModuleType("mir_eval"))

import moduleconf
import numpy as np
import torch

from transkun.Data import writeMidi

DEVICE = "mps" if torch.backends.mps.is_available() else "cpu"
PRETRAINED = Path(__file__).resolve().parent.parent / "transkun" / "pretrained"


def say(*parts):
    print("\t".join(str(p) for p in parts), flush=True)


def load_model():
    conf = moduleconf.parseFromFile(str(PRETRAINED / "2.0.conf"))["Model"]
    model = conf.module.TransKun(conf=conf.config)
    checkpoint = torch.load(PRETRAINED / "2.0.pt", map_location="cpu")
    state = checkpoint.get("best_state_dict", checkpoint.get("state_dict"))
    model.load_state_dict(state, strict=False)
    return model.to(DEVICE).eval()


def read_wav(path):
    """The samples of a 32-bit float WAV file as written by afconvert, one column per channel."""
    data, at, channels = Path(path).read_bytes(), 12, 1
    while at + 8 <= len(data):
        name, size = struct.unpack_from("<4sI", data, at)
        if name == b"fmt ":
            channels = struct.unpack_from("<H", data, at + 10)[0]
        elif name == b"data":
            samples = np.frombuffer(data[at + 8:at + 8 + size], "<f4")
            return samples[:len(samples) // channels * channels].reshape(-1, channels)
        at += 8 + size + size % 2
    raise ValueError("unreadable")


def read_audio(path, rate):
    """Decode with macOS' own afconvert to float samples at the model's rate."""
    with tempfile.TemporaryDirectory() as tmp:
        wav = os.path.join(tmp, "audio.wav")
        run = subprocess.run(
            ["/usr/bin/afconvert", "-f", "WAVE", "-d", f"LEF32@{rate}", str(path), wav],
            capture_output=True, text=True)
        if run.returncode != 0:
            raise ValueError("unreadable")
        samples = read_wav(wav)
    if len(samples) == 0:
        raise ValueError("empty")
    return torch.from_numpy(samples.copy())


def free_path(audio):
    target = audio.with_suffix(".mid")
    n = 2
    while target.exists():
        target = audio.with_name(f"{audio.stem} {n}.mid")
        n += 1
    return target


def report_progress(model, n_samples):
    """Transkun works in overlapping segments; count them as they finish."""
    pad = model.segmentSizeInSecond - model.segmentHopSizeInSecond
    step = math.ceil(model.segmentHopSizeInSecond * model.fs / model.hopSize) * model.hopSize
    total = math.ceil((n_samples + 2 * math.ceil(pad * model.fs)) / step)
    original = type(model).transcribeFrames
    done = 0

    def counted(*args, **kwargs):
        nonlocal done
        result = original(model, *args, **kwargs)
        done += 1
        say("PROGRESS", round(min(done / total, 1), 3))
        return result

    model.transcribeFrames = counted


def convert(model, audio, options):
    samples = read_audio(audio, model.fs)
    report_progress(model, len(samples))
    notes = model.transcribe(samples.to(DEVICE))
    # Negative pitches are pedals.
    pedals = [] if options.no_pedal else [n for n in notes if n.pitch <= 0]
    played = [n for n in notes if n.pitch > 0]
    notes = [n for n in played if n.velocity >= options.min_velocity]
    if not notes:
        raise ValueError("no-notes")
    start, end = 0.0, len(samples) / model.fs
    if options.trim:
        # Leave a short lead-in, and let the last note ring. Notes left out for
        # being too soft still count, since recordings are cut to this length.
        start = max(min(n.start for n in played) - 0.3, 0.0)
        end = min(max(n.end for n in played) + 2.5, end)
        pedals = [n for n in pedals if n.end > start and n.start < end]
        for n in notes + pedals:
            n.start, n.end = max(n.start - start, 0.0), min(n.end, end) - start
    target = free_path(audio)
    writeMidi(notes + pedals).write(str(target))
    return target, len(notes), round(start, 3), round(end, 3)


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--trim", action="store_true")
    parser.add_argument("--no-pedal", action="store_true")
    parser.add_argument("--min-velocity", type=int, default=0)
    parser.add_argument("audio", nargs="+", type=Path)
    options = parser.parse_args()
    torch.set_grad_enabled(False)
    model = load_model()
    failed = False
    for path in options.audio:
        say("START", path)
        try:
            say("DONE", *convert(model, path, options))
        except PermissionError:
            failed = True
            say("ERROR", path, "not-writable")
        except Exception as error:
            failed = True
            say("ERROR", path, " ".join(str(error).split()) or type(error).__name__)
    return int(failed)


if __name__ == "__main__":
    sys.exit(main())
