"""Turn a WAV file into mic samples for tb_audio.v.

Usage: python make_input.py song.wav
Writes in.hex (one 24 bit sample per line, for the testbench) and in.npy
(the same samples, for analyze.py). Takes the first 3.24 s, mono, resampled
to the design's rate of 48828.125 Hz.
"""
import sys
import numpy as np
import soundfile as sf
from scipy.signal import resample_poly

NSAMP = 158400                     # must match NSAMP in tb_audio.v

a, fs = sf.read(sys.argv[1], always_2d=True)
a = a.mean(axis=1)                 # mono
a = resample_poly(a, 15625, fs * 32 // 100)   # fs x 15625/(0.32 fs) = 48828.125 Hz
a = np.clip(a[:NSAMP], -1, 1 - 2**-23)
a = np.pad(a, (0, NSAMP - len(a)))
x = np.round(a * 2**23).astype(np.int64)
np.save("in.npy", x)
with open("in.hex", "w") as f:
    for v in x:
        f.write(f"{v & 0xFFFFFF:06x}\n")
print(f"wrote {NSAMP} samples to in.hex and in.npy")
