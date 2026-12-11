`timescale 1ns/1ps
// Testbench for spi_master. Sends 12 packets of random length and content;
// the last one is starved after 3 bytes to test the underrun path.
// A behavioral SPI receiver checks every byte and the timing rules:
// SCLK period 320 ns, CS setup 160 ns, no SCLK while CS is high,
// gap between packets, and MOSI never changing while SCLK is high.
module tb_spi_master;
    reg clk   = 0;
    reg rst_n = 0;
    always #10 clk = ~clk;   // 50 MHz

    localparam NPKT = 12;

    // ---------------- test data ----------------
    reg [7:0] bytes [0:1023];
    integer   plen  [0:NPKT-1];
    integer   i, k, seed;

    initial begin
        seed = 21;
        for (k = 0; k < NPKT; k = k + 1)
            plen[k] = 1 + (($random(seed) & 32'h7FFFFFFF) % 64);
        plen[0]      = 1;      // single-byte packet
        plen[NPKT-1] = 10;     // this packet will be starved after 3 bytes
        for (i = 0; i < 1024; i = i + 1)
            bytes[i] = $random(seed);
    end

    // ---------------- byte source ----------------
    integer src_pkt = 0, src_pos = 0, src_base = 0, idle = 5;
    reg     src_on  = 1'b0;
    wire    starve   = (src_pkt == NPKT - 1) && (src_pos == 3);
    wire [7:0] in_data = bytes[src_base + src_pos];
    wire    in_valid = src_on && !starve;
    wire    in_last  = (src_pos == plen[src_pkt] - 1);
    wire    in_ready, sclk, mosi, cs_n, underrun;

    always @(posedge clk) begin
        if (rst_n) begin
            if (src_on) begin
                if (in_valid && in_ready) begin
                    if (in_last) begin                   // packet handed over
                        src_on   <= 1'b0;
                        src_base <= src_base + plen[src_pkt];
                        src_pkt  <= src_pkt + 1;
                        src_pos  <= 0;
                        idle     <= ($random(seed) & 63);
                    end else begin
                        src_pos <= src_pos + 1;
                    end
                end
            end else if (src_pkt < NPKT) begin
                if (idle == 0) src_on <= 1'b1;
                else           idle   <= idle - 1;
            end
        end
    end

    spi_master #(.HALF(8), .GAP(8)) dut (
        .clk(clk), .rst_n(rst_n),
        .in_data(in_data), .in_valid(in_valid), .in_last(in_last), .in_ready(in_ready),
        .sclk(sclk), .mosi(mosi), .cs_n(cs_n), .underrun(underrun)
    );

    // ---------------- SPI receiver model and checks ----------------
    reg  [7:0] acc = 8'd0;
    reg  [7:0] got [0:127];
    integer    nbits = 0, frame = 0, chk_base = 0, errors = 0, exp_len, j, bad;
    reg        first_rise = 1'b1;
    realtime   t_rise = 0, t_csfall = 0, t_csrise = 0;

    always @(negedge cs_n) begin                         // packet starts
        if (rst_n) begin
            if (frame > 0 && ($realtime - t_csrise) < 8 * 320.0) begin
                $display("ERROR: gap before packet %0d only %0.0f ns", frame, $realtime - t_csrise);
                errors = errors + 1;
            end
            nbits      = 0;
            first_rise = 1'b1;
            t_csfall   = $realtime;
        end
    end

    always @(posedge sclk) begin                         // receiver reads MOSI
        if (cs_n) begin
            $display("ERROR: SCLK edge while CS is high at %0.0f ns", $realtime);
            errors = errors + 1;
        end else begin
            if (first_rise) begin
                if ($realtime - t_csfall < 159.0) begin
                    $display("ERROR: first SCLK edge only %0.0f ns after CS", $realtime - t_csfall);
                    errors = errors + 1;
                end
            end else if ($realtime - t_rise != 320.0) begin
                $display("ERROR: SCLK period %0.0f ns at %0.0f ns", $realtime - t_rise, $realtime);
                errors = errors + 1;
            end
            first_rise = 1'b0;
            t_rise     = $realtime;
            acc        = {acc[6:0], mosi};
            nbits      = nbits + 1;
            if (nbits % 8 == 0)
                got[nbits / 8 - 1] = acc;
        end
    end

    always @(posedge cs_n) begin                         // packet ends: check it
        if (rst_n && frame < NPKT) begin
            t_csrise = $realtime;
            exp_len  = (frame == NPKT - 1) ? 3 : plen[frame];
            bad      = 0;
            if (nbits != 8 * exp_len) begin
                $display("ERROR: packet %0d had %0d bits, expected %0d", frame, nbits, 8 * exp_len);
                bad = 1;
            end else begin
                for (j = 0; j < exp_len; j = j + 1)
                    if (got[j] !== bytes[chk_base + j]) begin
                        if (!bad)
                            $display("ERROR: packet %0d byte %0d got %h, expected %h",
                                     frame, j, got[j], bytes[chk_base + j]);
                        bad = 1;
                    end
            end
            if (frame == NPKT - 1 && !underrun) begin
                $display("ERROR: starved packet did not set underrun");
                bad = 1;
            end
            if (frame < NPKT - 1 && underrun) begin
                $display("ERROR: underrun set during packet %0d", frame);
                bad = 1;
            end
            if (!bad)
                $display("ok   : packet %0d, %0d bytes%s", frame, exp_len,
                         (frame == NPKT - 1) ? " (starved, underrun flagged)" : "");
            errors   = errors + bad;
            chk_base = chk_base + plen[frame];
            frame    = frame + 1;
        end
    end

    // Mode 0 rule: MOSI must not change while SCLK is high
    reg sclk_p = 1'b0, mosi_p = 1'b0;
    always @(negedge clk) begin
        if (rst_n && !cs_n && sclk && sclk_p && (mosi !== mosi_p)) begin
            $display("ERROR: MOSI changed while SCLK high at %0.0f ns", $realtime);
            errors = errors + 1;
        end
        sclk_p = sclk;
        mosi_p = mosi;
    end

    // ---------------- run ----------------
    initial begin
        #100 rst_n = 1;
        wait (frame == NPKT);
        #1000;
        if (errors == 0) $display("PASS: spi_master, %0d packets, data and SPI timing correct", NPKT);
        else             $display("FAIL: spi_master, %0d errors", errors);
        $finish;
    end

    initial begin
        #5000000;
        $display("ERROR: timeout");
        $finish;
    end
endmodule