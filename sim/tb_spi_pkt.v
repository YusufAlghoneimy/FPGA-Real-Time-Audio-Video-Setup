`timescale 1ns/1ps
// Packet link test: spi_pkt_builder -> spi_master -> wires -> spi_slave ->
// spi_pkt_parser, FPGA-2's clock 1000 ppm slow. 12 packets are sent:
//  - packet 3: the MOSI wire is flipped for 700 ns (noise) -> CRC error.
//    Packet 4 then fills the gap: it is written twice (concealment).
//  - packets 6, 7, 8: CS never reaches FPGA-2 (wire pulled). A gap of 3 is
//    too big to fill, so packet 9 is written only once.
// Expect: good 8, corrupted 1, ignored 0, lost 4, filled 1,
// 1080 samples delivered, every sample equal to what FPGA-1 sent.
module tb_spi_pkt;
    reg clk1  = 0;
    reg clk2  = 0;
    reg rst_n = 0;
    always #10    clk1 = ~clk1;   // FPGA-1, 50 MHz
    always #10.01 clk2 = ~clk2;   // FPGA-2, 1000 ppm slower

    localparam NPKT = 12;
    localparam BAD  = 3;          // packet hit by noise

    // ---------------- sample source (like a FIFO read side) ----------------
    wire        smp_rinc;
    reg  [23:0] smp_rdata  = 24'd0;
    reg         smp_rvalid = 1'b0;
    reg  [31:0] k = 0, prod;

    always @(posedge clk1) begin
        smp_rvalid <= smp_rinc;
        if (smp_rinc) begin
            prod      = k * 32'h9E3779B1;
            smp_rdata <= prod[23:0];
            k         <= k + 1;
        end
    end

    // ---------------- FPGA-1 ----------------
    wire [7:0] b_data;
    wire       b_valid, b_last, b_ready;
    wire       sclk, mosi, cs_n, underrun;

    spi_pkt_builder u_build (
        .clk(clk1), .rst_n(rst_n),
        .smp_avail(9'd200), .smp_rinc(smp_rinc),
        .smp_rdata(smp_rdata), .smp_rvalid(smp_rvalid),
        .out_data(b_data), .out_valid(b_valid), .out_last(b_last), .out_ready(b_ready)
    );

    spi_master #(.HALF(8), .GAP(8)) u_master (
        .clk(clk1), .rst_n(rst_n),
        .in_data(b_data), .in_valid(b_valid), .in_last(b_last), .in_ready(b_ready),
        .sclk(sclk), .mosi(mosi), .cs_n(cs_n), .underrun(underrun)
    );

    // ---------------- wires, with noise and a pulled CS ----------------
    reg     glitch = 1'b0;
    reg     blank  = 1'b0;        // holds CS high at FPGA-2
    integer ncs    = 0;           // packets started
    integer ndone  = 0;           // packets finished

    always @(negedge cs_n) begin
        if (rst_n) begin
            ncs = ncs + 1;
            if (ncs == BAD + 1) begin
                #300000;              // 300 us into the packet
                glitch = 1'b1;
                #700;
                glitch = 1'b0;
            end
        end
    end

    always @(posedge cs_n) begin
        if (rst_n) begin
            ndone = ndone + 1;
            blank = (ndone >= 6 && ndone <= 8);   // packets 6, 7, 8 never arrive
        end
    end

    wire w_sclk, w_mosi, w_cs_n;
    assign #3 w_sclk = sclk;
    assign #3 w_mosi = mosi ^ glitch;
    assign #3 w_cs_n = cs_n | blank;

    // ---------------- FPGA-2 ----------------
    wire [7:0]  r_data;
    wire        r_valid, r_sof, r_eof;
    wire [23:0] smp_wdata;
    wire        smp_winc, pkt_good, overflow;
    wire [31:0] pkt_seq;
    wire [15:0] cnt_good, cnt_crc_err, cnt_ignored, cnt_lost, cnt_filled;

    spi_slave u_slave (
        .clk(clk2), .rst_n(rst_n),
        .sclk(w_sclk), .mosi(w_mosi), .cs_n(w_cs_n),
        .out_data(r_data), .out_valid(r_valid), .out_sof(r_sof), .out_eof(r_eof)
    );

    spi_pkt_parser u_parse (
        .clk(clk2), .rst_n(rst_n),
        .in_data(r_data), .in_valid(r_valid), .in_sof(r_sof), .in_eof(r_eof),
        .smp_wdata(smp_wdata), .smp_winc(smp_winc), .smp_wfull(1'b0),
        .pkt_good(pkt_good), .pkt_seq(pkt_seq),
        .cnt_good(cnt_good), .cnt_crc_err(cnt_crc_err),
        .cnt_ignored(cnt_ignored), .cnt_lost(cnt_lost), .cnt_filled(cnt_filled),
        .overflow(overflow)
    );

    // ---------------- sample checker ----------------
    // After each good packet the parser writes its 120 samples, repeated
    // once per filled gap. Each copy must be the packet's own samples.
    reg  [31:0] cur_seq = 0, eprod;
    integer     widx = 0, got = 0, errors = 0;

    always @(posedge clk2) begin
        if (pkt_good) begin
            $display("  accepted packet, sequence %0d", pkt_seq);
            cur_seq = pkt_seq;
            widx    = 0;
        end
        if (smp_winc) begin
            eprod = (cur_seq * 120 + (widx % 120)) * 32'h9E3779B1;
            if (smp_wdata !== eprod[23:0]) begin
                if (errors < 10)
                    $display("ERROR: packet %0d sample %0d got %h, expected %h",
                             cur_seq, widx, smp_wdata, eprod[23:0]);
                errors = errors + 1;
            end
            widx = widx + 1;
            got  = got + 1;
        end
    end

    // ---------------- run ----------------
    initial begin
        #100 rst_n = 1;
        wait (ndone == NPKT);
        #20000;
        $display("good %0d (8), corrupted %0d (1), ignored %0d (0), lost %0d (4), filled %0d (1)",
                 cnt_good, cnt_crc_err, cnt_ignored, cnt_lost, cnt_filled);
        $display("samples delivered: %0d (expected 1080)", got);
        if (cnt_good != 8 || cnt_crc_err != 1 || cnt_ignored != 0 ||
            cnt_lost != 4 || cnt_filled != 1) begin
            $display("ERROR: counters do not match");
            errors = errors + 1;
        end
        if (got != 1080) begin
            $display("ERROR: wrong number of samples");
            errors = errors + 1;
        end
        if (underrun) begin
            $display("ERROR: master underrun");
            errors = errors + 1;
        end
        if (errors == 0) $display("PASS: spi packet link, noise caught, small gap filled, big gap left alone");
        else             $display("FAIL: spi packet link, %0d errors", errors);
        $finish;
    end

    initial begin
        #30000000;
        $display("ERROR: timeout");
        $finish;
    end
endmodule
