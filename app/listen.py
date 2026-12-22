"""Follow a piano recording while it is being made (macOS).

Usage: listen.py RATE

Reads mono 32-bit float samples at RATE from stdin until it ends. Again and again it
converts the last seconds with Transkun and prints one tab separated line:
  READY
  NOTES <from> <until> [<pitch>:<start>:<end>:<velocity> ...]
Pitch -64 is the sustain pedal. The notes replace all earlier ones that start at or after <from>. Times are seconds of the
input; <until> is how much had been heard. The final MIDI file is made by convert.py.
"""
import sys
import threading
from math import gcd
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

import numpy as np
import torch
from scipy.signal import resample_poly

from convert import DEVICE, load_model, say

WINDOW = 8.0  # seconds converted at a time
SETTLED = 2.0  # notes at the start of the window lack what came before, so older ones stay
PAUSE = 0.4  # seconds of new sound before the next look


def look(model, samples, rate, first):
    """Notes in samples (the window) that starts `first` seconds into the recording."""
    common = gcd(rate, model.fs)
    if rate != model.fs:
        samples = resample_poly(samples, model.fs // common, rate // common).astype(np.float32)
    # The model was trained on segments of this length and misses notes in shorter ones.
    segment = model.segmentSizeInSecond
    whole = np.zeros(int(segment * model.fs), np.float32)
    whole[:len(samples)] = samples[:len(whole)]
    sound = torch.from_numpy(whole)[:, None].repeat(1, 2).to(DEVICE)
    notes = model.transcribe(sound, stepInSecond=segment, segmentSizeInSecond=segment)
    since = first + SETTLED if first > 0 else 0.0
    until = first + len(samples) / model.fs
    return since, until, [(n.pitch, first + n.start, min(first + n.end, until), n.velocity)
                          for n in notes if (n.pitch > 0 or n.pitch == -64) and since <= first + n.start < until]


def main():
    rate = int(float(sys.argv[1]))
    torch.set_grad_enabled(False)
    keep = int(WINDOW * rate)
    recent, heard, ended = np.zeros(0, np.float32), 0, False
    fresh = threading.Condition()

    def read():
        nonlocal recent, heard, ended
        rest = b""
        while data := sys.stdin.buffer.read1(1 << 16):
            data = rest + data
            whole = len(data) // 4 * 4
            rest = data[whole:]
            samples = np.frombuffer(data[:whole], np.float32)
            with fresh:
                recent = np.concatenate([recent, samples])[-keep:]
                heard += len(samples)
                fresh.notify()
        with fresh:
            ended = True
            fresh.notify()

    threading.Thread(target=read, daemon=True).start()
    model = load_model()
    look(model, np.zeros(keep, np.float32), rate, 0.0)
    say("READY")
    done = 0
    while True:
        with fresh:
            fresh.wait_for(lambda: ended or heard - done >= PAUSE * rate)
            if ended:
                return
            samples, done = recent, heard
        since, until, notes = look(model, samples, rate, (done - len(samples)) / rate)
        say("NOTES", round(since, 3), round(until, 3), *(f"{p}:{a:.3f}:{b:.3f}:{v}" for p, a, b, v in notes))


if __name__ == "__main__":
    main()
