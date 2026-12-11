"""Compare the audio FPGA 2 sent to the DAC with the audio fed into the mic.

Reads in.npy (mic samples) and s0/out.hex, s1/out.hex (DAC samples from the
Verilog simulation). Prints the results, writes WAV files you can listen to,
and saves a figure.
"""
import numpy as np
import soundfile as sf
from scipy.signal import resample_poly
import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt

FS = 50_000_000 / 1024                      # 48828.125 Hz, the design's rate
x = np.load("in.npy")                       # what the mic sent


def load(path):
    v = np.array([int(l, 16) for l in open(path) if l.strip()], dtype=np.int64)
    return np.where(v >= 2**23, v - 2**24, v)


def align(y):
    """Find where the mic's first samples appear in the DAC output."""
    first = np.argmax(x != 0)
    key = x[first:first + 64]
    for i in range(len(y) - 64):
        if np.array_equal(y[i:i + 64], key):
            return i - first
    raise RuntimeError("input not found in output")


def to_wav(name, samples):
    a = samples / 2**23
    sf.write(name, resample_poly(a, 14112, 15625), 44100, subtype="PCM_24")


results = {}
for tag, path in (("clean", "s0/out.hex"), ("faults", "s1/out.hex")):
    y = load(path)
    off = align(y)
    n = min(len(x), len(y) - off)
    yy = y[off:off + n]
    xx = x[:n]
    diff = yy - xx
    exact = np.count_nonzero(diff == 0)
    bad = np.flatnonzero(diff != 0)
    results[tag] = (yy, xx, diff)
    print(f"--- {tag} wires ---")
    print(f"delay mic to DAC       : {off} samples = {off / FS * 1000:.2f} ms")
    print(f"samples compared       : {n} ({n / FS:.3f} s)")
    print(f"bit exact samples      : {exact} ({100 * exact / n:.3f} %)")
    if len(bad):
        print(f"samples that differ    : {len(bad)}, from {bad[0] / FS:.4f} s to {bad[-1] / FS:.4f} s")
        print(f"   (packets concealed  : about {len(bad) / 120:.1f} packets of 120 samples)")
    to_wav(f"output_{tag}.wav", yy)

to_wav("input.wav", x)

fig, ax = plt.subplots(3, 1, figsize=(10, 9))
t = np.arange(len(results["clean"][1])) / FS
ax[0].plot(t, results["clean"][1] / 2**23, lw=0.5, label="mic input")
ax[0].plot(t, results["clean"][0] / 2**23, lw=0.5, ls="--", label="DAC output (clean wires)")
ax[0].set_title("Whole file: mic input and DAC output overlap exactly")
ax[0].set_xlabel("time (s)"); ax[0].set_ylabel("amplitude"); ax[0].legend(loc="upper right")

d = results["clean"][2]
ax[1].plot(t, d, lw=0.7, color="tab:green")
ax[1].set_title(f"Clean wires: output minus input (max difference {np.max(np.abs(d))})")
ax[1].set_xlabel("time (s)"); ax[1].set_ylabel("difference (LSB)")

yy, xx, d1 = results["faults"]
t1 = np.arange(len(xx)) / FS
z = (t1 > 0.14) & (t1 < 0.40)
ax[2].plot(t1[z], xx[z] / 2**23, lw=0.6, label="mic input")
ax[2].plot(t1[z], yy[z] / 2**23, lw=0.6, ls="--", label="DAC output (faulty wires)")
ax[2].set_title("Faulty wires, 0.14 s to 0.40 s: 1 corrupted and 3 lost packets concealed")
ax[2].set_xlabel("time (s)"); ax[2].set_ylabel("amplitude"); ax[2].legend(loc="upper right")
fig.tight_layout()
fig.savefig("audio_test.png", dpi=150)
print("saved audio_test.png, input.wav, output_clean.wav, output_faults.wav")
