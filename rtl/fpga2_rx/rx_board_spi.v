`timescale 1ns/1ps
// FPGA-2, the receiving board:
// jumper wires -> SPI slave -> packet parser (with loss concealment) ->
// jitter buffer -> playback with drift control -> I2S DAC.
// Runs on this board's own 50 MHz clock.
// Pins: see fpga2_rx/rx_board.qsf and README.md.
module rx_board_spi (
    input  wire clk,            // 50 MHz board oscillator (MAX10_CLK1_50)
    input  wire rst_n,          // KEY0, active low
    // SPI link from FPGA-1
    input  wire spi_sclk,
    input  wire spi_mosi,
    input  wire spi_cs_n,
    // I2S DAC
    output wire bclk,
    output wire ws,
    output wire dac_sd,
    // status LEDs
    output wire led_playing,    // LEDR0: audio is playing
    output wire led_crc_err,    // LEDR1: a corrupted packet was seen
    output wire led_lost,       // LEDR2: a packet went missing
    output wire led_problem     // LEDR3: buffer overflowed or ran dry
);
    wire srst_n;
    reset_sync u_rs (.clk(clk), .arst_n(rst_n), .rst_n(srst_n));

    // ---------------- link ----------------
    wire [7:0] b_data;
    wire       b_valid, b_sof, b_eof;

    spi_slave u_spi (
        .clk(clk), .rst_n(srst_n),
        .sclk(spi_sclk), .mosi(spi_mosi), .cs_n(spi_cs_n),
        .out_data(b_data), .out_valid(b_valid), .out_sof(b_sof), .out_eof(b_eof)
    );

    wire [23:0] smp_wdata;
    wire        smp_winc, smp_wfull, pkt_good, buf_overflow;
    wire [31:0] pkt_seq;
    wire [15:0] cnt_good, cnt_crc_err, cnt_ignored, cnt_lost, cnt_filled;

    spi_pkt_parser u_pp (
        .clk(clk), .rst_n(srst_n),
        .in_data(b_data), .in_valid(b_valid), .in_sof(b_sof), .in_eof(b_eof),
        .smp_wdata(smp_wdata), .smp_winc(smp_winc), .smp_wfull(smp_wfull),
        .pkt_good(pkt_good), .pkt_seq(pkt_seq),
        .cnt_good(cnt_good), .cnt_crc_err(cnt_crc_err),
        .cnt_ignored(cnt_ignored), .cnt_lost(cnt_lost), .cnt_filled(cnt_filled),
        .overflow(buf_overflow)
    );

    // ---------------- jitter buffer ----------------
    wire        rempty, rvalid, rinc;
    wire [23:0] rdata;
    wire [10:0] level;

    sync_fifo #(.DW(24), .AW(10)) u_jbuf (
        .clk(clk), .rst_n(srst_n),
        .winc(smp_winc), .wdata(smp_wdata), .wfull(smp_wfull),
        .rinc(rinc), .rdata(rdata), .rvalid(rvalid),
        .rempty(rempty), .count(level)
    );

    // ---------------- playback ----------------
    wire               playing;
    wire [15:0]        underruns;
    wire [10:0]        avg_level;
    wire signed [31:0] rate_adj;

    rx_playback u_play (
        .clk(clk), .rst_n(srst_n),
        .level(level), .rempty(rempty), .rinc(rinc), .rdata(rdata), .rvalid(rvalid),
        .bclk(bclk), .ws(ws), .dac_sd(dac_sd),
        .playing(playing), .underruns(underruns),
        .avg_level(avg_level), .rate_adj(rate_adj)
    );

    assign led_playing = playing;
    assign led_crc_err = (cnt_crc_err != 16'd0);
    assign led_lost    = (cnt_lost    != 16'd0);
    assign led_problem = buf_overflow | (underruns != 16'd0);
endmodule
