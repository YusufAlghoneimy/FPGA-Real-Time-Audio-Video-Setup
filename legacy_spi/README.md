# Legacy: audio only over a 3 wire SPI link

This is the earlier, complete audio design, before the merge with video.
It works on its own (all 15 tests pass) and is kept as a fallback demo.
Everything below refers to the files inside this `legacy_spi` folder.

# Real-Time Audio over an FPGA Network

Networks course project, GIU. Two Terasic DE10-Lite boards (MAX 10, 50 MHz).
FPGA 1 records an INMP441 microphone over I2S and sends the audio over three
jumper wires (SPI) to FPGA 2, which checks every packet and plays it on a
PCM5102A DAC. Mic to speaker delay is about 8.3 ms.

![Wiring](docs/wiring.png)

## Folders

```
rtl/
  common/        reset_sync, sync_fifo, crc32_eth, i2s_clkgen (used by both boards)
  fpga1_tx/      FPGA 1: top level, I2S receiver, packet builder, SPI master
  fpga2_rx/      FPGA 2: top level, SPI slave, packet parser, playback, I2S transmitter
  board_tests/   mic_test_top and dac_test_top, to check each part on its own
sim/             testbenches for every module, plus run_all.do for ModelSim
quartus/
  fpga1_tx/      main design for FPGA 1, pins already assigned
  fpga2_rx/      main design for FPGA 2, pins already assigned
  fpga1_mictest/ mic only test (LEDs show loudness)
  fpga2_dactest/ DAC only test (plays a 763 Hz tone)
bitstreams/      ready .sof files: tx_board, rx_board, mic_test
hmi/             browser model of the whole system (open in Chrome)
docs/            wiring diagram (PNG and PDF) and the audio test result
tools/           scripts to play a WAV file through the real RTL
```

## Build and program

1. Open `quartus/fpga1_tx/tx_board.qpf` in Quartus Prime Lite and press **Compile**.
2. Connect FPGA 1 by USB, open **Tools > Programmer**, choose **USB-Blaster**
   under Hardware Setup, add `output_files/tx_board.sof` and press **Start**.
3. Do the same for FPGA 2 with `quartus/fpga2_rx/rx_board.qpf`.

To skip compiling, program the files in `bitstreams/` directly. A `.sof` is
lost when the board is switched off; to keep the design after a power cycle,
program the `.pof` that Quartus makes in `output_files/`.

Quartus 25.1 Lite results:

| Design | Logic elements | Memory bits | Fmax (clock is 50 MHz) |
|---|---|---|---|
| tx_board | 489 | 6,144 | 83.9 MHz |
| rx_board | 1,001 | 27,456 | 72.0 MHz |
| mic_test | 299 | 6,144 | 121.5 MHz |

dac_test passes in simulation but has not been compiled in Quartus yet.

## Wiring

The full diagram is in [docs/wiring.pdf](docs/wiring.pdf). Pin numbers are the
ones printed next to the 2x20 GPIO header.

**Link between the boards.** Every wire goes straight across.

| Signal | FPGA 1 pin | FPGA 2 pin |
|---|---|---|
| SCLK | 1 | 1 |
| MOSI | 3 | 3 |
| CS | 5 | 5 |
| GND | 12 | 12 |

The ground wire is required. Keep the four wires short (under 20 cm) and
together.

**Mic and DAC.**

| Header pin | FPGA 1: INMP441 | FPGA 2: PCM5102A |
|---|---|---|
| 31 | SCK | BCK |
| 33 | WS | LCK |
| 35 | SD | DIN |
| 29 (3.3 V) | VDD | XSMT |
| 11 (5 V) | | VIN |
| 30 (GND) | GND, and L/R to GND | GND |

On the PCM5102A board, SCK, FLT, DEMP and FMT go to GND. Plug powered or AUX
speakers into its 3.5 mm jack; it is a line output and cannot drive bare
earphones well. Header pin 11 carries 5 V and must never touch a GPIO pin or
the mic.

## Power up and reset

Switch both boards on together, or FPGA 2 first. KEY0 on either board is its
reset. Resetting FPGA 2 is harmless at any time. Resetting FPGA 1 while it runs
cuts one packet short, so FPGA 2's error LEDs light; press KEY0 on FPGA 2 to
clear them.

## LEDs

| LED | FPGA 1 | FPGA 2 |
|---|---|---|
| LEDR0 | sample buffer overflow (should stay off) | audio is playing |
| LEDR1 | SPI underrun (should stay off) | a corrupted packet arrived |
| LEDR2 | | a packet went missing |
| LEDR3 | | buffer ran dry or overflowed |

Error LEDs stay on until that board is reset. On a clean link only FPGA 2's
LEDR0 is on.

## How the link works

FPGA 1 groups 120 samples (2.46 ms of audio) into a 372 byte packet: "AU",
version 2, sample count, a 32 bit sequence number, 120 samples of 24 bits and
a CRC32. It sends the packet at 3.125 MHz, so the wire is busy 0.95 ms out of
every 2.46 ms. FPGA 2 checks the CRC, stores good packets in a jitter buffer
and plays them, adjusting its playback rate so the two crystals never drift
apart.

Protection for real wires:

- Spikes shorter than about 20 ns on SCLK or CS are ignored.
- If FPGA 2 starts while FPGA 1 is mid packet, that partial packet is ignored.
- If 1 or 2 packets are lost, the next good packet is played in their place.
- Playback keeps about 300 samples (6 ms) in reserve, so one lost packet never
  empties the buffer.
- With the cable unplugged, CS rests high and FPGA 2 ignores the floating
  wires. An unplugged mic reads as silence.

## Tests

In the ModelSim Transcript:

```
cd <repo folder>/sim
do run_all.do
```

This runs 12 unit tests and 3 full system scenarios (clean wires; rough wires
with spikes, noise and lost packets; FPGA 2 starting mid packet). Each test
ends with one PASS or FAIL line. To run one test:

```
vsim -onfinish stop work.tb_spi_slave
run -all
quit -sim
```

### Audio file test

`tools/audio_test` plays a real WAV file through the actual RTL of both boards
and compares what reaches the DAC with what the mic sent. With clean wires all
158,400 samples came out bit exact. With faulty wires 4 packets were concealed
and everything else matched.

![Audio test](docs/audio_test.png)

To run it (Python with numpy, scipy, soundfile and matplotlib, plus Icarus
Verilog):

```
cd tools/audio_test
python make_input.py your_file.wav
mkdir s0 s1
iverilog -g2012 -o tb_audio.vvp -Ptb_audio.SCENARIO=0 tb_audio.v ../../rtl/*/*.v
vvp tb_audio.vvp
mv out.hex s0/
iverilog -g2012 -o tb_audio.vvp -Ptb_audio.SCENARIO=1 tb_audio.v ../../rtl/*/*.v
vvp tb_audio.vvp
mv out.hex s1/
python analyze.py
```

The simulation checks the digital path only. The mic's analog side, the DAC's
analog output, the speaker and the room are not modelled.

## HMI

Open `hmi/fpga_audio_hmi.html` (or the upgraded version) in Chrome or Edge. It
runs a model of this design in the browser with the same packet format, CRC32,
concealment, buffer sizes and drift control, checked against the ModelSim
system tests. Feed it an audio file, a test signal or the laptop mic, inject
faults, pull wires and watch the packets and the buffer.

## Things only real hardware can show

- The playback clock is steered by making an occasional BCLK half period one
  system clock longer or shorter. Some DACs may turn this into a faint tone.
  If one is heard, the fix is a faster clock from a MAX 10 PLL.
- The design runs at 48.83 kHz, slightly off the standard 48 kHz. The
  PCM5102A should lock to it; `fpga2_dactest` checks this on its own.
- The INMP441 outputs about 85 ms of silence after power up. That is normal.
