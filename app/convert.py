"""Convert piano recordings to MIDI files with Transkun (macOS).

Usage: convert.py AUDIO [AUDIO ...]

Writes a .mid next to every recording and never overwrites an existing file.
Reads everything macOS can decode (WAV, MP3, M4A, AIFF, FLAC, ...).
Status lines on stdout, tab separated, are read by the Mac app:
  START <audio> | PROGRESS <0..1> | DONE <midi> <notes> | ERROR <audio> <reason>
Known reasons: unreadable, empty, no-notes, not-writable. Others are plain text.
"""
import math
import os
import subprocess
import sys
import tempfile
import warnings
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

warnings.filterwarnings("ignore")

import moduleconf
import torch
from scipy.io import wavfile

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


def read_audio(path, rate):
    """Decode with macOS' own afconvert to float samples at the model's rate."""
    with tempfile.TemporaryDirectory() as tmp:
        wav = os.path.join(tmp, "audio.wav")
        run = subprocess.run(
            ["/usr/bin/afconvert", "-f", "WAVE", "-d", f"LEF32@{rate}", str(path), wav],
            capture_output=True, text=True)
        if run.returncode != 0:
            raise ValueError("unreadable")
        _, samples = wavfile.read(wav)
    if len(samples) == 0:
        raise ValueError("empty")
    if samples.ndim == 1:
        samples = samples[:, None]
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


def convert(model, audio):
    samples = read_audio(audio, model.fs)
    report_progress(model, len(samples))
    notes = model.transcribe(samples.to(DEVICE))
    count = sum(note.pitch > 0 for note in notes)  # negative pitches are pedals
    if count == 0:
        raise ValueError("no-notes")
    target = free_path(audio)
    writeMidi(notes).write(str(target))
    return target, count


def main(paths):
    if not paths:
        print(__doc__)
        return 2
    torch.set_grad_enabled(False)
    model = load_model()
    failed = False
    for path in map(Path, paths):
        say("START", path)
        try:
            say("DONE", *convert(model, path))
        except PermissionError:
            failed = True
            say("ERROR", path, "not-writable")
        except Exception as error:
            failed = True
            say("ERROR", path, " ".join(str(error).split()) or type(error).__name__)
    return int(failed)


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
