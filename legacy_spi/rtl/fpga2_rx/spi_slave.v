`timescale 1ns/1ps
// SPI slave, mode 0, for the board-to-board audio link (runs on FPGA-2).
// SCLK, MOSI and CS come from another board, so all three are synchronized
// into this board's clock. SCLK is never used as a clock: the slave watches
// for its rising edge and takes one MOSI bit each time.
//
// Real-wire protection:
//  - Glitch filter: SCLK and CS only change level after two equal samples in
//    a row, so a spike shorter than about 20 ns (ringing on a jumper wire)
//    cannot create a false clock edge or end a packet early.
//  - Clean start: a packet is only accepted after a real CS falling edge.
//    If this board comes out of reset while FPGA-1 is in the middle of a
//    packet, that partial packet is ignored instead of counted as an error.
//
// SCLK must stay high and low for at least 4 clk cycles each
// (up to about 6 MHz with a 50 MHz clock; the link uses 3.125 MHz).
module spi_slave (
    input  wire       clk,
    input  wire       rst_n,
    // SPI pins from the other board
    input  wire       sclk,
    input  wire       mosi,
    input  wire       cs_n,
    // byte stream out
    output reg  [7:0] out_data,
    output reg        out_valid,   // one-cycle pulse per byte
    output reg        out_sof,     // with out_valid: first byte of a packet
    output reg        out_eof      // one-cycle pulse after a packet ends
);
    // ---------------- synchronizers ----------------
    (* altera_attribute = "-name SYNCHRONIZER_IDENTIFICATION FORCED_IF_ASYNCHRONOUS" *)
    reg [1:0] sclk_m;
    (* altera_attribute = "-name SYNCHRONIZER_IDENTIFICATION FORCED_IF_ASYNCHRONOUS" *)
    reg [1:0] cs_m;
    (* altera_attribute = "-name SYNCHRONIZER_IDENTIFICATION FORCED_IF_ASYNCHRONOUS" *)
    reg [1:0] mosi_m;

    // ---------------- glitch filter ----------------
    reg       sclk_d, cs_d;      // previous synchronized sample
    reg       sclk_f, cs_f;      // filtered level
    reg       sclk_fp, cs_fp;    // filtered level one cycle ago
    reg [1:0] mosi_d;            // MOSI delayed to stay lined up with sclk_f

    // CS starts as "low" after reset, so a packet already in progress never
    // produces a falling edge; the slave waits for the next real one.
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            sclk_m  <= 2'b00;
            cs_m    <= 2'b00;
            mosi_m  <= 2'b00;
            sclk_d  <= 1'b0;
            cs_d    <= 1'b0;
            sclk_f  <= 1'b0;
            cs_f    <= 1'b0;
            sclk_fp <= 1'b0;
            cs_fp   <= 1'b0;
            mosi_d  <= 2'b00;
        end else begin
            sclk_m  <= {sclk_m[0], sclk};
            cs_m    <= {cs_m[0], cs_n};
            mosi_m  <= {mosi_m[0], mosi};

            sclk_d  <= sclk_m[1];
            cs_d    <= cs_m[1];
            if (sclk_m[1] == sclk_d) sclk_f <= sclk_m[1];   // two equal samples
            if (cs_m[1]   == cs_d)   cs_f   <= cs_m[1];

            sclk_fp <= sclk_f;
            cs_fp   <= cs_f;
            mosi_d  <= {mosi_d[0], mosi_m[1]};
        end
    end

    wire sclk_rise = sclk_f & ~sclk_fp;
    wire cs_fall   = ~cs_f  &  cs_fp;
    wire cs_rise   =  cs_f  & ~cs_fp;
    wire bit_in    = mosi_d[1];      // MOSI as it was when SCLK rose

    // ---------------- byte assembly ----------------
    reg [7:0] sh;
    reg [2:0] bitcnt;
    reg       first;     // next byte is the first of the packet
    reg       got_any;   // at least one byte in this packet
    reg       in_pkt;    // a packet started with a real CS falling edge

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            sh        <= 8'd0;
            bitcnt    <= 3'd0;
            first     <= 1'b0;
            got_any   <= 1'b0;
            in_pkt    <= 1'b0;
            out_data  <= 8'd0;
            out_valid <= 1'b0;
            out_sof   <= 1'b0;
            out_eof   <= 1'b0;
        end else begin
            out_valid <= 1'b0;
            out_sof   <= 1'b0;
            out_eof   <= 1'b0;

            if (cs_fall) begin                       // packet starts
                bitcnt  <= 3'd0;
                first   <= 1'b1;
                got_any <= 1'b0;
                in_pkt  <= 1'b1;
            end else if (in_pkt && sclk_rise) begin
                sh     <= {sh[6:0], bit_in};
                bitcnt <= bitcnt + 3'd1;
                if (bitcnt == 3'd7) begin            // byte complete
                    out_data  <= {sh[6:0], bit_in};
                    out_valid <= 1'b1;
                    out_sof   <= first;
                    first     <= 1'b0;
                    got_any   <= 1'b1;
                end
            end

            if (cs_rise) begin                       // packet ends
                if (in_pkt && got_any) out_eof <= 1'b1;
                got_any <= 1'b0;
                in_pkt  <= 1'b0;
            end
        end
    end
endmodule
