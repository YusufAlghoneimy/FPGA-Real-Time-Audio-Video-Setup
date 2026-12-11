"""Draws docs/wiring.png and docs/wiring.pdf: pins and connections only."""
import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt
from matplotlib.patches import Rectangle, Circle

plt.rcParams["font.family"] = "Liberation Sans"
fig, ax = plt.subplots(figsize=(13.2, 13.6))
ax.set_xlim(0, 134); ax.set_ylim(0, 136); ax.axis("off"); ax.invert_yaxis()
LW = 1.2

def box(x, y, w, h, title, ty=None):
    ax.add_patch(Rectangle((x, y), w, h, fill=False, lw=LW))
    ax.text(x + w / 2, ty if ty else y + 3, title, ha="center", va="center", fontsize=12)

def hwire(x0, x1, y, pin_l, num, pin_r):
    ax.plot([x0, x1], [y, y], "k", lw=LW)
    ax.text(x0 - 0.8, y, pin_l, ha="right", va="center", fontsize=9)
    ax.text(x0 + 0.7, y - 0.9, num, ha="left", va="bottom", fontsize=9)
    ax.text(x1 + 0.8, y, pin_r, ha="left", va="center", fontsize=9)

def ground(x, y):
    ax.plot([x - 1.6, x + 1.6], [y, y], "k", lw=LW)
    ax.plot([x - 1.0, x + 1.0], [y + 0.7, y + 0.7], "k", lw=LW)
    ax.plot([x - 0.4, x + 0.4], [y + 1.4, y + 1.4], "k", lw=LW)

# ---------------- FPGA 1 and the mic ----------------
box(6, 4, 32, 44, "FPGA 1  DE10-Lite", 8)
box(80, 4, 20, 31, "INMP441", 8)
for y, gp, n, p in [(12, "GPIO_26", "31", "SCK"), (17.5, "GPIO_28", "33", "WS"),
                    (23, "GPIO_30", "35", "SD"), (28.5, "3.3 V", "29", "VDD"),
                    (34, "GND", "30", "GND")]:
    hwire(38, 80, y, gp, n, p)
ax.text(99.2, 23, "L/R", ha="right", va="center", fontsize=9)
ax.plot([100, 106], [23, 23], "k", lw=LW); ax.plot([106, 106], [23, 25], "k", lw=LW); ground(106, 25)

# ---------------- link wires: FPGA 1 header 1..6, 12 -> FPGA 2 header 23..28, 12 ----------------
box(6, 70, 32, 56, "FPGA 2  DE10-Lite", 86)
link = [("GPIO_0", "1", "GPIO_20", "23", "CLK"), ("GPIO_1", "2", "GPIO_21", "24", "TX_EN"),
        ("GPIO_2", "3", "GPIO_22", "25", "TXD0"), ("GPIO_3", "4", "GPIO_23", "26", "TXD1"),
        ("GPIO_4", "5", "GPIO_24", "27", "TXD2"), ("GPIO_5", "6", "GPIO_25", "28", "TXD3"),
        ("GND", "12", "GND", "12", "GND")]
for i, (ga, na, gb, nb, sig) in enumerate(link):
    x = 9.5 + i * 4.1
    ax.plot([x, x], [48, 70], "k", lw=LW)
    ax.text(x, 46.8, ga, rotation=90, ha="center", va="bottom", fontsize=8)
    ax.text(x + 0.4, 49.2, na, ha="left", va="top", fontsize=8)
    ax.text(x + 0.4, 69.2, nb, ha="left", va="bottom", fontsize=8)
    ax.text(x, 71.2, gb, rotation=90, ha="center", va="top", fontsize=8)
    ax.text(x + 0.4, 59, sig, rotation=90, ha="left", va="center", fontsize=8)

# ---------------- FPGA 2, the DAC, the speaker and the monitor ----------------
box(80, 84, 22, 42, "PCM5102A", 88)
for y, gp, n, p in [(94, "GPIO_27", "32", "BCK"), (99, "GPIO_29", "34", "LCK"),
                    (104, "GPIO_31", "36", "DIN"), (109, "5 V", "11", "VIN"),
                    (114, "GND", "30", "GND"), (119, "3.3 V", "29", "XSMT")]:
    hwire(38, 80, y, gp, n, p)
# SCK FLT DEMP FMT to ground
for i, p in enumerate(["SCK", "FLT", "DEMP", "FMT"]):
    x = 82.5 + i * 5.5
    ax.text(x, 125, p, ha="center", va="bottom", fontsize=8)
    ax.plot([x, x], [126, 130], "k", lw=LW)
ax.plot([82.5, 99], [130, 130], "k", lw=LW)
for x in (88, 93.5):
    ax.add_patch(Circle((x, 130), 0.45, color="k"))
ax.plot([91, 91], [130, 132], "k", lw=LW); ground(91, 132)
# speaker
ax.text(101.2, 104, "3.5 mm\njack", ha="right", va="center", fontsize=8)
ax.plot([102, 110], [104, 104], "k", lw=LW)
ax.add_patch(Circle((110.6, 104), 0.6, fill=False, lw=LW))
ax.plot([111.2, 113], [104, 104], "k", lw=LW)
box(113, 99, 19, 10, "Speaker (AUX in)", 104)
# monitor
ax.text(37.2, 80, "VGA", ha="right", va="center", fontsize=9)
ax.plot([38, 52], [80, 80], "k", lw=LW)
box(52, 76, 18, 8, "VGA monitor", 80)

fig.savefig("docs/wiring.png", dpi=110, bbox_inches="tight", pad_inches=0.15)
fig.savefig("docs/wiring.pdf", bbox_inches="tight", pad_inches=0.15)
print("saved docs/wiring.png and docs/wiring.pdf")
