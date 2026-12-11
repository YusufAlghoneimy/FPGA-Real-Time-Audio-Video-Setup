`timescale 1ns/1ps
// Link test: spi_master on FPGA-1's clock drives spi_slave on FPGA-2's clock,
// through wires with 3 ns of delay. FPGA-2's clock is 1000 ppm slow.
// 30 random packets of 1..100 bytes; every byte and packet boundary is checked.
module tb_spi_link;
    reg clk1  = 0;          // FPGA-1 board clock
    reg clk2  = 0;          // FPGA-2 board clock
    reg rst_n = 0;
    always #10    clk1 = ~clk1;   // 50 MHz
    always #10.01 clk2 = ~clk2;   // 1000 ppm slower

    localparam NPKT = 30;

    // ---------------- test data ----------------
    reg [7:0] bytes [0:4095];
    integer   plen  [0:NPKT-1];
    integer   i, k, seed;

    initial begin
        seed = 77;
        for (k = 0; k < NPKT; k = k + 1)
            plen[k] = 1 + (($random(seed) & 32'h7FFFFFFF) % 100);
        for (i = 0; i < 4096; i = i + 1)
            bytes[i] = $random(seed);
    end

    // ---------------- byte source on FPGA-1 ----------------
    integer src_pkt = 0, src_pos = 0, src_base = 0, idle = 5;
    reg     src_on  = 1'b0;
    wire [7:0] in_data  = bytes[src_base + src_pos];
    wire       in_valid = src_on;
    wire       in_last  = (src_pos == plen[src_pkt] - 1);
    wire       in_ready, sclk, mosi, cs_n, underrun;

    always @(posedge clk1) begin
        if (rst_n) begin
            if (src_on) begin
                if (in_valid && in_ready) begin
                    if (in_last) begin
                        src_on   <= 1'b0;
                        src_base <= src_base + plen[src_pkt];
                        src_pkt  <= src_pkt + 1;
                        src_pos  <= 0;
                        idle     <= ($random(seed) & 255);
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

    spi_master #(.HALF(8), .GAP(8)) u_master (
        .clk(clk1), .rst_n(rst_n),
        .in_data(in_data), .in_valid(in_valid), .in_last(in_last), .in_ready(in_ready),
        .sclk(sclk), .mosi(mosi), .cs_n(cs_n), .underrun(underrun)
    );

    // ---------------- the jumper wires ----------------
    wire w_sclk, w_mosi, w_cs_n;
    assign #3 w_sclk = sclk;
    assign #3 w_mosi = mosi;
    assign #3 w_cs_n = cs_n;

    // ---------------- FPGA-2 ----------------
    wire [7:0] out_data;
    wire       out_valid, out_sof, out_eof;

    spi_slave u_slave (
        .clk(clk2), .rst_n(rst_n),
        .sclk(w_sclk), .mosi(w_mosi), .cs_n(w_cs_n),
        .out_data(out_data), .out_valid(out_valid),
        .out_sof(out_sof), .out_eof(out_eof)
    );

    // ---------------- checker on FPGA-2's side ----------------
    integer pkt = 0, pos = 0, chk_base = 0, errors = 0;

    always @(posedge clk2) begin
        if (out_valid) begin
            if (out_sof !== (pos == 0)) begin
                $display("ERROR: packet %0d byte %0d has the wrong start flag", pkt, pos);
                errors = errors + 1;
            end
            if (out_data !== bytes[chk_base + pos]) begin
                if (errors < 10)
                    $display("ERROR: packet %0d byte %0d got %h, expected %h",
                             pkt, pos, out_data, bytes[chk_base + pos]);
                errors = errors + 1;
            end
            pos = pos + 1;
        end
        if (out_eof) begin
            if (pos != plen[pkt]) begin
                $display("ERROR: packet %0d had %0d bytes, expected %0d", pkt, pos, plen[pkt]);
                errors = errors + 1;
            end else if (pkt % 5 == 4) begin
                $display("  %0d / %0d packets received", pkt + 1, NPKT);
            end
            chk_base = chk_base + plen[pkt];
            pkt      = pkt + 1;
            pos      = 0;
        end
    end

    // ---------------- run ----------------
    initial begin
        #100 rst_n = 1;
        wait (pkt == NPKT);
        #1000;
        if (underrun) begin
            $display("ERROR: master underrun");
            errors = errors + 1;
        end
        $display("bytes delivered: %0d", chk_base);
        if (errors == 0) $display("PASS: spi link, %0d packets across two clocks, every byte correct", NPKT);
        else             $display("FAIL: spi link, %0d errors", errors);
        $finish;
    end

    initial begin
        #20000000;
        $display("ERROR: timeout");
        $finish;
    end
endmodule