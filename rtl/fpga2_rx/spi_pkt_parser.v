`timescale 1ns/1ps
// Audio packet parser for the SPI link (runs on FPGA-2).
// Checks "AU", version 2, sample count 120, length 372 and the CRC residue
// 2144DF1C. Samples wait in a holding memory and are copied to the jitter
// buffer only if the whole packet is good. Counts good, corrupted,
// ignored and lost packets (counters stop at 65535 instead of wrapping).
//
// Packet loss concealment: if the sequence number shows that 1 or 2 packets
// went missing (noise, CRC error), the good packet is written that many extra
// times in their place. The jitter buffer keeps its level, playback timing
// stays intact, and the gap is filled with real neighbouring audio instead
// of silence. Bigger gaps (cable pulled) are not filled; playback restarts.
module spi_pkt_parser #(
    parameter [1:0] MAX_FILL = 2'd2     // most missing packets to fill (0..3)
)(
    input  wire        clk,
    input  wire        rst_n,
    // byte stream in (from spi_slave)
    input  wire [7:0]  in_data,
    input  wire        in_valid,
    input  wire        in_sof,
    input  wire        in_eof,
    // samples out (to the jitter buffer FIFO write side)
    output reg  [23:0] smp_wdata,
    output reg         smp_winc,
    input  wire        smp_wfull,
    // status
    output reg         pkt_good,      // pulse: a good packet was accepted
    output reg  [31:0] pkt_seq,       // its sequence number
    output reg  [15:0] cnt_good,
    output reg  [15:0] cnt_crc_err,   // corrupted packets
    output reg  [15:0] cnt_ignored,   // valid CRC but not our audio format
    output reg  [15:0] cnt_lost,      // packets missing from the sequence
    output reg  [15:0] cnt_filled,    // missing packets that were concealed
    output reg         overflow       // sticky: jitter buffer was full
);
    localparam [8:0] PKT_LEN = 9'd372;

    reg  [8:0]  idx;           // bytes received so far
    reg         ok;            // every checked byte matched so far
    reg  [31:0] seq_r;
    reg  [7:0]  b0, b1;        // first two bytes of the sample being assembled
    reg  [1:0]  psub;
    reg  [6:0]  psi;           // sample index within the packet
    reg  [23:0] stage [0:119]; // holding memory for one packet
    reg         copying;
    reg  [6:0]  ci;
    reg  [1:0]  reps;          // extra copies still to write (concealment)
    reg         have_seq;
    reg  [31:0] last_seq;

    wire [8:0] pos = in_sof ? 9'd0 : idx;

    function [15:0] inc_sat;   // add one, stop at 65535
        input [15:0] x;
        begin
            inc_sat = (x == 16'hFFFF) ? x : x + 16'd1;
        end
    endfunction

    // ---------------- header check ----------------
    reg byte_ok;
    always @* begin
        case (pos)
            9'd0:    byte_ok = (in_data == 8'h41);   // 'A'
            9'd1:    byte_ok = (in_data == 8'h55);   // 'U'
            9'd2:    byte_ok = (in_data == 8'h02);   // version 2
            9'd3:    byte_ok = (in_data == 8'd120);  // sample count
            default: byte_ok = 1'b1;
        endcase
    end

    // ---------------- CRC over packet + CRC bytes ----------------
    wire [31:0] crc;
    crc32_eth u_crc (
        .clk(clk), .rst_n(rst_n), .init(in_eof), .en(in_valid),
        .data(in_data), .crc(crc)
    );

    wire pkt_ok  = ok && (idx == PKT_LEN) && (crc == 32'h2144DF1C);
    wire crc_bad = (crc != 32'h2144DF1C);

    // ---------------- sequence gap ----------------
    wire        seq_gap  = have_seq && (seq_r > last_seq + 32'd1);
    wire [31:0] gap      = seq_r - last_seq - 32'd1;           // packets missing
    wire [32:0] lost_sum = {17'd0, cnt_lost} + {1'b0, gap};
    wire        fill_it  = seq_gap && (gap <= {30'd0, MAX_FILL});

    // ---------------- holding memory ----------------
    always @(posedge clk) begin
        if (in_valid && pos >= 9'd8 && pos <= 9'd367 && psub == 2'd2)
            stage[psi] <= {b0, b1, in_data};
    end

    always @(posedge clk) begin
        smp_wdata <= stage[ci];
    end

    // ---------------- control ----------------
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            idx         <= 9'd0;
            ok          <= 1'b0;
            seq_r       <= 32'd0;
            b0          <= 8'd0;
            b1          <= 8'd0;
            psub        <= 2'd0;
            psi         <= 7'd0;
            copying     <= 1'b0;
            ci          <= 7'd0;
            reps        <= 2'd0;
            have_seq    <= 1'b0;
            last_seq    <= 32'd0;
            smp_winc    <= 1'b0;
            pkt_good    <= 1'b0;
            pkt_seq     <= 32'd0;
            cnt_good    <= 16'd0;
            cnt_crc_err <= 16'd0;
            cnt_ignored <= 16'd0;
            cnt_lost    <= 16'd0;
            cnt_filled  <= 16'd0;
            overflow    <= 1'b0;
        end else begin
            smp_winc <= 1'b0;
            pkt_good <= 1'b0;
            if (smp_winc && smp_wfull) overflow <= 1'b1;

            // ---- each received byte ----
            if (in_valid) begin
                ok  <= (in_sof ? 1'b1 : ok) & byte_ok;
                idx <= (pos == 9'd511) ? pos : pos + 9'd1;
                if (in_sof) begin
                    psub <= 2'd0;
                    psi  <= 7'd0;
                end
                if (pos >= 9'd4 && pos <= 9'd7)
                    seq_r <= {seq_r[23:0], in_data};
                if (pos >= 9'd8 && pos <= 9'd367) begin
                    case (psub)
                        2'd0:    begin b0 <= in_data; psub <= 2'd1; end
                        2'd1:    begin b1 <= in_data; psub <= 2'd2; end
                        default: begin psub <= 2'd0;  psi  <= psi + 7'd1; end
                    endcase
                end
            end

            // ---- end of packet: decide ----
            if (in_eof) begin
                if (pkt_ok) begin
                    cnt_good <= inc_sat(cnt_good);
                    pkt_good <= 1'b1;
                    pkt_seq  <= seq_r;
                    if (seq_gap)
                        cnt_lost <= (lost_sum > 33'h0FFFF) ? 16'hFFFF : lost_sum[15:0];
                    if (fill_it) begin
                        reps       <= gap[1:0];
                        cnt_filled <= (cnt_filled > 16'hFFFC) ? 16'hFFFF
                                                              : cnt_filled + {14'd0, gap[1:0]};
                    end else begin
                        reps       <= 2'd0;
                    end
                    have_seq <= 1'b1;
                    last_seq <= seq_r;
                    copying  <= 1'b1;
                    ci       <= 7'd0;
                end else if (crc_bad) begin
                    cnt_crc_err <= inc_sat(cnt_crc_err);
                end else begin
                    cnt_ignored <= inc_sat(cnt_ignored);
                end
                idx <= 9'd0;
                ok  <= 1'b0;
            end

            // ---- copy a good packet into the jitter buffer ----
            // Written 1 + reps times: the extra copies stand in for the
            // missing packets just before it.
            if (copying) begin
                smp_winc <= 1'b1;
                if (ci == 7'd119) begin
                    ci <= 7'd0;
                    if (reps == 2'd0) copying <= 1'b0;
                    else              reps    <= reps - 2'd1;
                end else begin
                    ci <= ci + 7'd1;
                end
            end
        end
    end
endmodule
