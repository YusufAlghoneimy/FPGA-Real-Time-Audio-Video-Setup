# Real-Time Audio and Video Streaming between FPGAs

Networks course project, GIU. Two Terasic DE10-Lite boards (MAX 10, 50 MHz)
joined by one Ethernet style link of six jumper wires. Board A sends live
video and live microphone audio; Board B shows the video on a VGA monitor
and plays the audio on a PCM5102A DAC. Audio and video share the link as
UDP traffic: the same MAC and IP addresses, told apart by their UDP port
(5000 for video, 5001 for audio).

This repository is the **audio part** (Yusuf). The video part, the link and
the shared `top.v` are in the video repository (Ayad):
https://github.com/eoD-141/Video-Stream-Transmission-Between-FPGAs-
How the two join is written down in [docs/INTERFACE.md](docs/INTERFACE.md).

![Wiring](docs/wiring.png)

## How audio travels

1. **Board A.** The INMP441 mic is read over I2S at 48.83 kHz, 24 bits.
   Samples wait in a 256 sample FIFO. `audio_pkt_source` groups 80 samples
   (1.64 ms) into one packet and offers it to the link.
2. **Link.** The packet goes out as a normal 294 byte frame of the video
   link: Ethernet II, IPv4, UDP port 5001, an 8 byte header with the audio
   sequence number, and 240 bytes of audio. The Ethernet CRC and the IP
   checksum protect it. Video lines go first; audio fits in the gaps.
3. **Board B.** The video receiver checks the frame and hands the audio to
   `audio_pkt_sink`, which rebuilds the 80 samples, hides lost packets, and
   fills a 1024 sample jitter buffer. `rx_playback` plays it through the
   DAC, nudging its rate so the two boards' crystals never drift apart.

Mic to speaker delay is about 8.3 ms.

If 1 or 2 packets in a row are lost, the next good packet is played in
their place, so the sound continues without a gap. Playback keeps about 300
samples (6 ms) in reserve.

## Folders

```
rtl/
  common/        sync_fifo, i2s_clkgen, reset_sync_n (board tests only)
  audio_tx/      i2s_rx, audio_pkt_source, audio_tx      (Board A)
  audio_rx/      audio_pkt_sink, rx_playback, i2s_clkgen_nco, i2s_tx, audio_rx   (Board B)
  board_tests/   mic_test_top, dac_test_top, audio_loop_top
sim/             testbenches and run_all.do for ModelSim
  video_link/    copy of the video repository's link modules, for tb_audio_link
quartus/
  fpga1_mictest/   mic only (LEDs show loudness)
  fpga2_dactest/   DAC only (plays a 763 Hz tone)
  audio_loopback/  mic to DAC on one board through the new packet code
docs/            wiring diagram, INTERFACE.md for the merge
tools/wiring/    script that draws the wiring diagram
legacy_spi/      the earlier audio only design over a 3 wire SPI link,
                 complete and working, kept as a fallback demo
```

## Wiring

Full diagram: [docs/wiring.pdf](docs/wiring.pdf). Pin numbers are the ones
printed next to the 2x20 GPIO header.

**Link between the boards** (video team's design). Every wire goes from
Board A to Board B.

| Signal | Board A pin | Board B pin |
|---|---|---|
| CLK | 1 | 23 |
| TX_EN | 2 | 24 |
| TXD0 to TXD3 | 3, 4, 5, 6 | 25, 26, 27, 28 |
| GND | 12 | 12 |

**Mic on Board A, DAC on Board B.**

| Header pin | INMP441 (Board A) | Header pin | PCM5102A (Board B) |
|---|---|---|---|
| 31 | SCK | 32 | BCK |
| 33 | WS | 34 | LCK |
| 35 | SD | 36 | DIN |
| 29 (3.3 V) | VDD | 11 (5 V) | VIN |
| 30 (GND) | GND, and L/R to GND | 30 (GND) | GND |
| | | 29 (3.3 V) | XSMT |

On the PCM5102A board, SCK, FLT, DEMP and FMT go to GND. Plug powered or
AUX speakers into its 3.5 mm jack. Header pin 11 carries 5 V and must never
touch a GPIO pin or the mic. The mic and the DAC use different pins, so the
same bitstream can run on both boards without any pin changing direction.

## Board tests (no video part needed)

Open each `.qpf` in Quartus Prime Lite, press **Compile**, then program the
`.sof` from `output_files` with **Tools > Programmer**.

| Project | What to do | What you should see or hear |
|---|---|---|
| `fpga1_mictest` | mic on pins 31/33/35 | LEDR0 to LEDR8 rise and fall with your voice, LEDR9 stays off |
| `fpga2_dactest` | DAC on pins 32/34/36, speaker on the jack | a steady 763 Hz tone, LEDR0 blinks |
| `audio_loopback` | mic and DAC on the same board | you hear yourself, LEDR0 on. With SW0 up every 50th packet is dropped: LEDR1 lights but the sound stays clean |

`audio_loopback` moves every packet exactly the way the link will, so a
clean sound there means the new packet code works on real hardware.

Quartus keeps working with the spaces and `&` in this folder's name; if a
tool ever complains, copy the folder to a path without them.

## Tests

In the ModelSim Transcript (keep the braces):

```
cd {C:/fpga/RealTimeAudio&VideoStreaming FPGA/sim}
do run_all.do
```

| Test | What it checks |
|---|---|
| tb_sync_fifo, tb_i2s_clkgen, tb_i2s_rx, tb_i2s_tx, tb_playback, tb_mic_test, tb_dac_test | the parts kept from the SPI design |
| tb_audio_pkt_source | 40 packets, 3200 samples in order, halves split right, sequence 0, 1, 2 ..., slow and fast readers, a packet never changes while it is read |
| tb_audio_pkt_sink | in order; 1, 2 and 5 packets missing; a broken packet; sequence wrap; sender reset; buffer full |
| tb_audio_loop | the one board loopback with SW0 up: every dropped packet concealed |
| tb_audio_link, scenario 0 | 0.3 s over the video team's real link (udp_ip_tx, mac_tx, mii_tx, wires, mii_rx, mac_rx, udp_ip_rx), with a video line every 278 us and the two boards 100 ppm apart: every sample bit exact |
| tb_audio_link, scenario 1 | same, with 3 audio frames and 13 video frames corrupted on the wire: the Ethernet CRC drops them, all 3 audio packets are concealed, playback never breaks |

Last result (Icarus Verilog 12): all 12 pass.

```
tb_audio_link, scenario 0
audio packets sent 183, received 183, lost 0, concealed 0
video lines received 1079
played 14299 samples after lock: 14299 in order
PASS: audio over the Ethernet/UDP link, scenario 0

tb_audio_link, scenario 1
audio packets sent 183, received 180, lost 3, concealed 3
video lines received 1066, frames hit on the wire: audio 3, video 13, FCS errors 16
played 14298 samples after lock: 14293 in order, 3 concealed packets, 3 repeats
PASS: audio over the Ethernet/UDP link, scenario 1
```

Until the video side adds the UDP port 5001 (docs/INTERFACE.md),
`tb_audio_link` tells audio from video by line number (audio is line 0,
the video stand-in uses lines 1 to 119). Everything else is the real link.

## Things only real hardware can show

- The playback clock is steered by making an occasional BCLK half period one
  system clock longer or shorter. Some DACs may turn this into a faint tone.
  If one is heard, the fix is a faster clock from a MAX 10 PLL.
- The design runs at 48.83 kHz, slightly off the standard 48 kHz. The
  PCM5102A should lock to it; `fpga2_dactest` checks this on its own.
- The INMP441 outputs about 85 ms of silence after power up. That is normal.
