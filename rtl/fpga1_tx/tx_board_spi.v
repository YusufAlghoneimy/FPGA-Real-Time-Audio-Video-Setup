`timescale 1ns/1ps
// FPGA-1, the transmitting board:
// INMP441 mic -> I2S RX -> sample FIFO -> packet builder -> SPI master -> jumper wires
// Everything runs on the board's 50 MHz clock.
// Pins: see fpga1_tx/tx_board.qsf and README.md.
module tx_board_spi (
    input  wire clk,            // 50 MHz board oscillator (MAX10_CLK1_50)
    input  wire rst_n,          // KEY0, active low
    // I2S mic
    input  wire mic_sd,
    output wire bclk,
    output wire ws,
    // SPI link to FPGA-2
    output wire spi_sclk,
    output wire spi_mosi,
    output wire spi_cs_n,
    // status LEDs
    output reg  fifo_overflow,  // LEDR0, sticky: samples arrived faster than sent
    output wire tx_underrun     // LEDR1, sticky: byte missing mid-packet
);
    wire srst_n;
    reset_sync u_rs (.clk(clk), .arst_n(rst_n), .rst_n(srst_n));

    // ---------------- audio capture ----------------
    wire       bclk_rise, bclk_fall;
    wire [5:0] bit_idx;

    i2s_clkgen u_clk (
        .clk(clk), .rst_n(srst_n), .bclk(bclk), .ws(ws),
        .bclk_rise(bclk_rise), .bclk_fall(bclk_fall), .bit_idx(bit_idx)
    );

    wire [23:0] rx_sample;
    wire        rx_right, rx_valid;

    i2s_rx u_rx (
        .clk(clk), .rst_n(srst_n), .bclk_rise(bclk_rise), .bit_idx(bit_idx),
        .sd(mic_sd), .sample(rx_sample), .sample_right(rx_right),
        .sample_valid(rx_valid)
    );

    // ---------------- sample buffer ----------------
    wire        wr = rx_valid & ~rx_right;       // left channel only (mic L/R pin to GND)
    wire        fifo_full, fifo_empty;
    wire        smp_rinc, smp_rvalid;
    wire [23:0] smp_rdata;
    wire [8:0]  smp_avail;

    sync_fifo #(.DW(24), .AW(8)) u_fifo (
        .clk(clk), .rst_n(srst_n),
        .winc(wr), .wdata(rx_sample), .wfull(fifo_full),
        .rinc(smp_rinc), .rdata(smp_rdata), .rvalid(smp_rvalid),
        .rempty(fifo_empty), .count(smp_avail)
    );

    always @(posedge clk or negedge srst_n) begin
        if (!srst_n)              fifo_overflow <= 1'b0;
        else if (wr && fifo_full) fifo_overflow <= 1'b1;
    end

    // ---------------- packets and SPI ----------------
    wire [7:0] b_data;
    wire       b_valid, b_last, b_ready;

    spi_pkt_builder u_pb (
        .clk(clk), .rst_n(srst_n),
        .smp_avail(smp_avail), .smp_rinc(smp_rinc),
        .smp_rdata(smp_rdata), .smp_rvalid(smp_rvalid),
        .out_data(b_data), .out_valid(b_valid), .out_last(b_last), .out_ready(b_ready)
    );

    spi_master #(.HALF(8), .GAP(8)) u_spi (
        .clk(clk), .rst_n(srst_n),
        .in_data(b_data), .in_valid(b_valid), .in_last(b_last), .in_ready(b_ready),
        .sclk(spi_sclk), .mosi(spi_mosi), .cs_n(spi_cs_n), .underrun(tx_underrun)
    );
endmodule
