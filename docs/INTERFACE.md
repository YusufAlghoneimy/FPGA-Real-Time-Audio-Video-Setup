# Audio on the video link: interface for the merge

This is what the audio part (Yusuf) gives and needs, so the video part
(Ayad) can carry audio on the same Ethernet/UDP link. Audio is ready and
tested against the video repository's real link modules
(`sim/tb_audio_link.v`, both scenarios pass, see the README).

## The idea

Audio uses the same frames as video, so every size and length check stays
as it is. Only the UDP port and the meaning of the 8 byte header change.

| Field | Video line | Audio packet |
|---|---|---|
| UDP port (source and destination) | 5000 | **5001** |
| frame_id (2 bytes) | frame number | audio sequence number |
| line_num (2 bytes) | 0 to 119 | 0 |
| timestamp (4 bytes) | send time | send time |
| 240 data bytes | 160 pixels of 12 bits | 80 samples of 24 bits, read as 160 halves of 12 bits |

Sample k of a packet is half 2k (`sample[23:12]`) followed by half 2k+1
(`sample[11:0]`). With udp_ip_tx's existing packing this puts the sample on
the wire MSB first, and udp_ip_rx's existing unpacking gives the halves back
unchanged.

Rates: one audio packet every 1.64 ms (80 samples at 48.83 kHz), 25 us on the
wire. A video line goes out every 278 us, so audio always fits in the gap
between two lines. Link load goes from about 9.0% to about 10.6%.

## The two audio blocks

Both run on `clk_sys` (50 MHz from the pin) and take `rst_sys` (active high,
from your `reset_sync`). Neither uses a PLL clock.

### `audio_tx` (Board A, sending)

| Port | Dir | Meaning |
|---|---|---|
| `clk`, `rst` | in | `clk_sys`, `rst_sys` |
| `mic_sck`, `mic_ws` | out | to the mic, `GPIO[26]`, `GPIO[28]` |
| `mic_sd` | in | from the mic, `GPIO[30]` |
| `aud_ready` | out | a packet is waiting |
| `aud_seq[15:0]` | out | its sequence number: put it in frame_id |
| `aud_taken` | in | one clock pulse: udp_ip_tx took the audio packet |
| `aud_rd_addr[7:0]` | in | half index 0 to 159: `rd_addr[7:0]` while sending audio |
| `aud_rd_half[11:0]` | out | that half, one clock later: goes to `rd_pixel` |
| `fifo_overflow` | out | sticky, mic samples lost (must stay 0) |
| `cnt_sent[15:0]` | out | audio packets sent |

`aud_rd_half` is already correct during the `aud_taken` clock, so reads may
start on the same clock as the taken pulse or any time later.

### `audio_rx` (Board B, receiving)

| Port | Dir | Meaning |
|---|---|---|
| `clk`, `rst` | in | `clk_sys`, `rst_sys` |
| `aud_wr_en` | in | a verified audio half is being written |
| `aud_wr_idx[7:0]` | in | its index 0 to 159: `wr_addr[7:0]` with line 0 |
| `aud_wr_half[11:0]` | in | the half: `wr_pixel` |
| `aud_seq[15:0]` | in | frame_id of the packet being written, held during its writes |
| `dac_bck`, `dac_lck`, `dac_din` | out | to the DAC, `GPIO[27]`, `GPIO[29]`, `GPIO[31]` |
| `playing` | out | LED: audio is playing |
| `error` | out | LED, sticky: lost packet, buffer ran dry or overflowed |
| `cnt_good`, `cnt_lost`, `cnt_filled`, `underruns` | out | counters for the HEX or the PC dashboard |
| `level[10:0]` | out | samples in the jitter buffer (holds near 300) |

The halves must arrive in order 0 to 159 (pauses are fine). Packets must be
at least a few hundred clocks apart; on the link they are at least 1,250.

## Changes on the video side

1. **`project_params.vh`**: add `UDP_PORT_AUDIO = 16'd5001`.
2. **`udp_ip_tx`**: one new input, for example `is_audio`, latched with the
   line on `line_taken`. When it is 1, both UDP ports in the header are
   `UDP_PORT_AUDIO`. Nothing else changes (the UDP checksum is 0, and the
   IP checksum does not cover the ports).
3. **Arbiter in `top.v`** between `line_scheduler`, `audio_tx` and
   `udp_ip_tx`. Video first, audio in the gaps. A working model is in
   `sim/tb_audio_link.v` (search for "link arbiter model"):
   - when idle: if a video line is ready, offer it; otherwise, if
     `aud_ready`, offer audio. Hold the choice (`off_aud`) until `line_taken`.
   - to udp_ip_tx: `line_ready = offering`,
     `line_num = off_aud ? 0 : line_num`, `frame_id = off_aud ? aud_seq : frame_id`,
     `is_audio = off_aud`.
   - `aud_taken = line_taken & off_aud`, video's `line_taken = line_taken & ~off_aud`.
   - remember which kind is being sent (`cur_aud <= off_aud` on `line_taken`),
     and choose `rd_pixel = cur_aud ? aud_rd_half : video pixel`, with the
     choice delayed one clock like the data. The model also uses `off_aud`
     during the taken clock itself.
   - a video line waits at most 25 us behind an audio packet, far inside its
     278 us slot, so `late` never fires because of audio.
4. **`udp_ip_rx`**:
   - accept destination port 5001 as well as 5000 (today 5001 is a
     `udp_drop`), and remember which one the frame had;
   - for audio, skip the line number check;
   - on commit of an audio frame, send the 160 halves to the audio outputs
     instead of the frame buffer: `aud_wr_en`, `aud_wr_idx` (= x),
     `aud_wr_half`, and `aud_seq` = the frame's frame_id (`cur_frame`);
   - audio frames must not pulse `frame_ok`, `frame_commit`, `line_missing`
     or `latency_valid`, and must not change `cur_frame`/`exp_line` used by
     video.
5. **Pins in `top.v` and the .qsf**: today `GPIO[35:26]` are all `z`. With
   audio: `GPIO[26]`, `GPIO[28]` out (mic clocks), `GPIO[30]` in (mic data,
   weak pull-up on), `GPIO[27]`, `GPIO[29]`, `GPIO[31]` out (DAC). Mic and DAC
   use different pins, so no pin changes direction with SW9: both boards
   carry both blocks, and each board simply has the mic or the DAC plugged in.
6. **LEDs**: `LEDR8 = audio playing`, `LEDR9 = audio error`
   (`audio_rx.error | audio_tx.fifo_overflow`). Today LEDR9-8 repeat SW3-2.
7. **Optional, PC dashboard**: a 16th probe word with the audio counters.

## Instantiation in top.v

```verilog
wire        aud_ready, aud_tx_ovf;
wire [15:0] aud_seq, aud_sent;
wire [11:0] aud_rd_half;
audio_tx u_audio_tx (
    .clk(clk_sys), .rst(rst_sys),
    .mic_sck(GPIO[26]), .mic_ws(GPIO[28]), .mic_sd(GPIO[30]),
    .aud_ready(aud_ready), .aud_seq(aud_seq), .aud_taken(aud_taken),
    .aud_rd_addr(rd_addr[7:0]), .aud_rd_half(aud_rd_half),
    .fifo_overflow(aud_tx_ovf), .cnt_sent(aud_sent));

wire        aud_playing, aud_error;
wire [15:0] aud_good, aud_lost, aud_filled, aud_underruns;
wire [10:0] aud_level;
audio_rx u_audio_rx (
    .clk(clk_sys), .rst(rst_sys),
    .aud_wr_en(aud_wr_en), .aud_wr_idx(aud_wr_idx),
    .aud_wr_half(aud_wr_half), .aud_seq(aud_rx_seq),
    .dac_bck(GPIO[27]), .dac_lck(GPIO[29]), .dac_din(GPIO[31]),
    .playing(aud_playing), .error(aud_error),
    .cnt_good(aud_good), .cnt_lost(aud_lost), .cnt_filled(aud_filled),
    .underruns(aud_underruns), .level(aud_level));
```

Files to add to the Quartus project: everything in `rtl/common` except
`reset_sync_n.v` (only the board tests use it), `rtl/audio_tx` and
`rtl/audio_rx`. No module name clashes with the video repository.

## Tests on the video side

- `tb_udp_ip_tx`: one audio line, check both ports are 5001.
- `tb_udp_ip_rx`: an audio frame goes to the audio outputs and nowhere else;
  a 5001 frame with a bad checksum is dropped; video still passes.
- `tb_top_loopback`: add the mic model and DAC checker from
  `sim/tb_audio_link.v`; video and audio must both pass.
- All 30 existing checks must still pass.
