`timescale 1ns/1ps
// Testbench for spi_slave. The slave's clock (about 49 MHz) is unrelated to
// the behavioral SPI master.
//  - 20 random packets of 1..200 bytes at 3.1 to 6.25 MHz with up to 7 ns of
//    jitter per half period
//  - 4 packets with 15 ns spikes on SCLK (while low and while high) and on CS,
//    like ringing on a jumper wire: the glitch filter must ignore them
//  - one packet ending in 5 stray bits, and one false start with no clock
//  - the slave comes out of reset in the middle of a packet: that packet must
//    be ignored completely (no bytes, no end pulse), the next one received
// Every byte, the start flag and the packet count are checked.
module tb_spi_slave;
    reg clk   = 0;
    reg rst_n = 0;
    always #10.2 clk = ~clk;   // about 49 MHz: FPGA-2's own crystal

    reg        sclk = 1'b0, mosi = 1'b0, cs_n = 1'b1;
    wire [7:0] out_data;
    wire       out_valid, out_sof, out_eof;

    spi_slave dut (
        .clk(clk), .rst_n(rst_n),
        .sclk(sclk), .mosi(mosi), .cs_n(cs_n),
        .out_data(out_data), .out_valid(out_valid),
        .out_sof(out_sof), .out_eof(out_eof)
    );

    reg [7:0] fm [0:255];      // packet being sent
    integer   flen = 0;
    integer   seed = 9;

    // ---------------- behavioral SPI master (mode 0) ----------------
    // glitchy = 1 adds a 15 ns spike in the middle of every low half period
    // and a 15 ns dip in the middle of every high half period, plus a 15 ns
    // CS spike in the middle of byte 2.
    task send_packet;
        input integer half;    // half SCLK period in ns
        input integer extra;   // stray bits after the last whole byte
        input integer glitchy;
        integer   b, i;
        reg [7:0] t;
        begin
            cs_n = 1'b0;
            for (b = 0; b < flen; b = b + 1) begin
                t = fm[b];
                for (i = 7; i >= 0; i = i - 1) begin
                    mosi = t[i];
                    if (glitchy) begin
                        #(half / 2);
                        sclk = 1'b1; #15; sclk = 1'b0;          // spike while low
                        if (b == 2 && i == 4) begin
                            cs_n = 1'b1; #15; cs_n = 1'b0;      // CS spike
                        end else begin
                            #15;
                        end
                        #(half - half / 2 - 30);
                        sclk = 1'b1;
                        #(half / 2);
                        sclk = 1'b0; #15; sclk = 1'b1;          // dip while high
                        #(half - half / 2 - 15);
                        sclk = 1'b0;
                    end else begin
                        #(half + ($random(seed) & 7));
                        sclk = 1'b1;
                        #(half + ($random(seed) & 7));
                        sclk = 1'b0;
                    end
                end
            end
            for (i = 0; i < extra; i = i + 1) begin
                mosi = $random(seed);
                #(half);
                sclk = 1'b1;
                #(half);
                sclk = 1'b0;
            end
            #(half);
            cs_n = 1'b1;
            mosi = 1'b0;
            #2000;                                     // gap between packets
        end
    endtask

    task random_packet;
        input integer len;
        integer j;
        begin
            flen = len;
            for (j = 0; j < flen; j = j + 1)
                fm[j] = $random(seed);
        end
    endtask

    // ---------------- checker ----------------
    integer rx_idx = 0, errors = 0, frames_ok = 0, n_eof = 0;
    reg     expect_none = 1'b0;     // this packet must be ignored

    always @(posedge clk) begin
        if (expect_none && (out_valid || out_eof)) begin
            $display("ERROR: slave reacted to a packet that started before reset ended");
            errors = errors + 1;
        end else begin
            if (out_valid) begin
                if (out_sof && rx_idx != 0) begin
                    $display("ERROR: start flag in the middle of a packet");
                    errors = errors + 1;
                end
                if (!out_sof && rx_idx == 0) begin
                    $display("ERROR: first byte has no start flag");
                    errors = errors + 1;
                end
                if (rx_idx >= flen || out_data !== fm[rx_idx]) begin
                    if (errors < 10)
                        $display("ERROR: byte %0d got %h, expected %h", rx_idx, out_data, fm[rx_idx]);
                    errors = errors + 1;
                end
                rx_idx = rx_idx + 1;
            end
            if (out_eof) begin
                n_eof = n_eof + 1;
                if (rx_idx != flen) begin
                    $display("ERROR: packet had %0d bytes, expected %0d", rx_idx, flen);
                    errors = errors + 1;
                end else begin
                    frames_ok = frames_ok + 1;
                end
                rx_idx = 0;
            end
        end
    end

    // ---------------- test sequence ----------------
    integer n, half;

    initial begin
        #100 rst_n = 1;
        #500;

        for (n = 0; n < 20; n = n + 1) begin
            random_packet(1 + (($random(seed) & 32'h7FFFFFFF) % 200));
            case (n % 4)
                0:       half = 160;   // 3.125 MHz
                1:       half = 120;   // about 4.2 MHz
                2:       half = 100;   // 5 MHz
                default: half = 80;    // 6.25 MHz
            endcase
            $display("packet %0d: %0d bytes, half period %0d ns", n, flen, half);
            send_packet(half, 0, 0);
        end

        for (n = 0; n < 4; n = n + 1) begin
            random_packet(40);
            half = (n < 2) ? 160 : 120;
            $display("glitch packet %0d: 40 bytes, half period %0d ns, spikes on SCLK and CS", n, half);
            send_packet(half, 0, 1);
        end

        random_packet(16);                             // packet with stray bits
        $display("packet with stray bits: 16 bytes followed by 5 stray bits");
        send_packet(160, 5, 0);

        flen = 0;                                      // false start
        $display("false start: CS low for 1 us with no clock");
        cs_n = 1'b0;
        #1000;
        cs_n = 1'b1;
        #2000;

        // slave is held in reset while a packet starts, released mid-packet
        $display("slave released from reset in the middle of a packet");
        random_packet(30);
        rst_n       = 1'b0;
        expect_none = 1'b1;
        fork
            send_packet(160, 0, 0);
            begin
                #(10 * 8 * 320);                       // after 10 bytes
                rst_n = 1'b1;
            end
        join
        expect_none = 1'b0;
        rx_idx      = 0;

        random_packet(25);
        $display("normal packet after the interrupted one: 25 bytes");
        send_packet(160, 0, 0);

        $display("packets received correctly: %0d of 26, end-of-packet pulses: %0d",
                 frames_ok, n_eof);
        if (frames_ok != 26 || n_eof != 26) begin
            $display("ERROR: wrong number of packets");
            errors = errors + 1;
        end
        if (errors == 0) $display("PASS: spi_slave, every byte correct across speeds, jitter, spikes and a mid-packet start");
        else             $display("FAIL: spi_slave, %0d errors", errors);
        $finish;
    end
endmodule
