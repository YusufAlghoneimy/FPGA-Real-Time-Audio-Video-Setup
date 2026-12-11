`timescale 1ns/1ps
// Full system: FPGA-1 (tx_board_spi) -> 3 jumper wires + ground -> FPGA-2
// (rx_board_spi). FPGA-1's crystal is 100 ppm fast. Self-checking: the mic
// model sends numbered samples, and the DAC model works out which number it
// is hearing, so every played sample is checked without any Python script.
//
// SCENARIO (set with vsim -gSCENARIO=n):
//   0  clean wires
//   1  rough wires: 8 ns spikes on SCLK all the time (ringing), one packet hit
//      by noise (CRC error), one packet lost, then two packets lost in a row.
//      All four missing packets must be concealed with no break in playback.
//   2  FPGA-2 comes out of reset while FPGA-1 is in the middle of a packet.
//      The partial packet must be ignored: no CRC error, clean playback.
module tb_system;
    parameter SCENARIO = 0;
    localparam real SIM_NS = 0.5e9;               // 0.5 s of audio

    reg rst1_n = 0, rst2_n = 0;
    reg clk1   = 0, clk2   = 0;
    always #9.999 clk1 = ~clk1;   // FPGA-1 board crystal, 100 ppm fast
    always #10    clk2 = ~clk2;   // FPGA-2 board crystal

    // ---------------- FPGA-1 ----------------
    wire bclk1, ws1, mic_sd;
    wire sclk, mosi, cs_n, fifo_overflow, tx_underrun;

    tx_board_spi u_tx (
        .clk(clk1), .rst_n(rst1_n),
        .mic_sd(mic_sd), .bclk(bclk1), .ws(ws1),
        .spi_sclk(sclk), .spi_mosi(mosi), .spi_cs_n(cs_n),
        .fifo_overflow(fifo_overflow), .tx_underrun(tx_underrun)
    );

    // ---------------- jumper wires (3 ns), with faults ----------------
    reg spike = 1'b0;   // short spike or dip on SCLK
    reg noise = 1'b0;   // MOSI flipped
    reg blank = 1'b0;   // CS held high at FPGA-2: packet never arrives

    wire w_sclk, w_mosi, w_cs_n;
    assign #3 w_sclk = sclk ^ spike;
    assign #3 w_mosi = mosi ^ noise;
    assign #3 w_cs_n = cs_n | blank;

    // ---------------- FPGA-2 ----------------
    wire bclk2, ws2, dac_sd;
    wire led_playing, led_crc_err, led_lost, led_problem;

    rx_board_spi u_rx (
        .clk(clk2), .rst_n(rst2_n),
        .spi_sclk(w_sclk), .spi_mosi(w_mosi), .spi_cs_n(w_cs_n),
        .bclk(bclk2), .ws(ws2), .dac_sd(dac_sd),
        .led_playing(led_playing), .led_crc_err(led_crc_err),
        .led_lost(led_lost), .led_problem(led_problem)
    );

    // ---------------- mic model (FPGA-1): sample n = (n * 9E3779B1)[23:0] ----------------
    reg        m_ws_last = 1'b1;
    integer    m_pos     = 99;
    reg [31:0] m_n       = 32'd0;
    reg [31:0] m_prod;
    reg [23:0] m_word    = 24'd0;
    reg        m_sd      = 1'b0;
    assign mic_sd = m_sd;

    always @(posedge bclk1) begin
        if (ws1 !== m_ws_last) begin
            m_pos = 0;
            if (ws1 == 1'b0) begin                  // new left sample
                m_n    = m_n + 1;
                m_prod = m_n * 32'h9E3779B1;
                m_word = m_prod[23:0];
            end
        end else begin
            m_pos = m_pos + 1;
        end
        m_ws_last = ws1;
    end

    always @(negedge bclk1) begin : mic_out
        integer k;
        k = m_pos + 1;
        if (m_ws_last == 1'b0 && k >= 1 && k <= 24)
            m_sd <= #30 m_word[24 - k];
        else
            m_sd <= #30 1'b0;
    end

    // ---------------- DAC model and checker (FPGA-2) ----------------
    // Sample number n is recovered as (value * 8B2F51) mod 2^24.
    // Allowed steps from one played sample to the next:
    //   +1    normal
    //   +121  start of a packet that stands in for 1 missing packet
    //   +241  start of a packet that stands in for 2 missing packets
    //   -119  the same packet played again (the real copy after a stand-in)
    reg        d_ws_last = 1'b1;
    integer    d_pos     = 99;
    reg [23:0] d_shreg   = 24'd0;
    reg [47:0] d_prod;
    integer    cur, prev = 0, run_ok = 0;
    integer    locked = 0, played = 0, steps_ok = 0;
    integer    fill_pkts = 0, n_back = 0, n_bad = 0, n_silent = 0;
    real       t_lock = 0.0;

    always @(posedge bclk2) begin
        if (ws2 !== d_ws_last) d_pos = 0;
        else                   d_pos = d_pos + 1;
        if (d_pos >= 1 && d_pos <= 24)
            d_shreg = {d_shreg[22:0], dac_sd};
        if (d_pos == 24 && ws2 == 1'b0) begin
            d_prod = d_shreg * 48'h8B2F51;
            cur    = d_prod[23:0];
            if (!locked) begin                      // wait for two samples in a row
                if (d_shreg != 24'd0 && run_ok == 1 && cur == prev + 1) begin
                    locked = 1;
                    t_lock = $realtime;
                    $display("playback locked onto the mic stream at %0.4f s (sample %0d)",
                             $realtime * 1.0e-9, cur);
                end
                run_ok = (d_shreg != 24'd0) ? 1 : 0;
                prev   = cur;
            end else begin
                played = played + 1;
                if (d_shreg == 24'd0) begin
                    n_silent = n_silent + 1;
                    if (n_silent <= 3)
                        $display("ERROR: silence in the output at %0.4f s", $realtime * 1.0e-9);
                end else begin
                    if (cur == prev + 1)        steps_ok  = steps_ok + 1;
                    else if (cur == prev + 121) fill_pkts = fill_pkts + 1;
                    else if (cur == prev + 241) fill_pkts = fill_pkts + 2;
                    else if (cur == prev - 119) n_back    = n_back + 1;
                    else begin
                        n_bad = n_bad + 1;
                        if (n_bad <= 5)
                            $display("ERROR: played sample %0d right after %0d at %0.4f s",
                                     cur, prev, $realtime * 1.0e-9);
                    end
                    if (cur != prev + 1)
                        $display("  concealment step %0d -> %0d at %0.4f s",
                                 prev, cur, $realtime * 1.0e-9);
                    prev = cur;
                end
            end
        end
        d_ws_last = ws2;
    end

    // ---------------- fault injection ----------------
    initial begin
        if (SCENARIO == 1) begin
            forever begin
                #37300 spike = 1'b1;
                #8     spike = 1'b0;
            end
        end
    end

    initial begin
        if (SCENARIO == 1) begin
            #150000000;                             // 0.15 s: noise on one packet
            @(negedge cs_n);
            #300000;
            noise = 1'b1;
            #700;
            noise = 1'b0;
            $display("fault: noise on a packet at %0.4f s", $realtime * 1.0e-9);

            #100000000;                             // 0.25 s: one packet lost
            @(posedge cs_n) blank = 1'b1;
            @(posedge cs_n) blank = 1'b0;
            $display("fault: one packet lost at %0.4f s", $realtime * 1.0e-9);

            #100000000;                             // 0.35 s: two packets lost
            @(posedge cs_n) blank = 1'b1;
            @(posedge cs_n);
            @(posedge cs_n) blank = 1'b0;
            $display("fault: two packets lost in a row at %0.4f s", $realtime * 1.0e-9);
        end
    end

    // ---------------- resets ----------------
    initial begin
        #100 rst1_n = 1'b1;
        if (SCENARIO == 2) begin
            @(negedge cs_n);                        // FPGA-1's first packet starts
            #200000;                                // 200 us into it
            rst2_n = 1'b1;
            $display("FPGA-2 released from reset in the middle of a packet at %0.4f s",
                     $realtime * 1.0e-9);
        end else begin
            rst2_n = 1'b1;
        end
    end

    // ---------------- progress ----------------
    integer packets_sent = 0;
    always @(posedge cs_n) begin
        if (rst1_n) packets_sent = packets_sent + 1;
    end

    initial begin
        #1000;
        forever begin
            #50000000;
            $display("t = %0.2f s   sent %0d   good %0d   buffer avg %0d   rate %0.0f ppm",
                     $realtime * 1.0e-9, packets_sent, u_rx.u_pp.cnt_good,
                     u_rx.u_play.avg_level, u_rx.u_play.rate_adj / 536.87);
        end
    end

    // ---------------- final checks ----------------
    integer errors = 0;
    integer e_crc, e_lost, e_fill;

    initial begin
        case (SCENARIO)
            1:       begin e_crc = 1; e_lost = 4; e_fill = 4; end
            default: begin e_crc = 0; e_lost = 0; e_fill = 0; end
        endcase
        $display("SCENARIO %0d, simulating %0.2f s", SCENARIO, SIM_NS * 1.0e-9);

        #(SIM_NS);

        $display("------------------------------------------------------------");
        $display("FPGA-1: packets sent %0d, FIFO overflow %0d, SPI underrun %0d",
                 packets_sent, fifo_overflow, tx_underrun);
        $display("FPGA-2: good %0d, corrupted %0d (expect %0d), ignored %0d (expect 0)",
                 u_rx.u_pp.cnt_good, u_rx.u_pp.cnt_crc_err, e_crc, u_rx.u_pp.cnt_ignored);
        $display("FPGA-2: lost %0d (expect %0d), concealed %0d (expect %0d)",
                 u_rx.u_pp.cnt_lost, e_lost, u_rx.u_pp.cnt_filled, e_fill);
        $display("FPGA-2: underruns %0d (expect 0), buffer avg %0d (target 300), rate %0.0f ppm (FPGA-1 is +100)",
                 u_rx.u_play.underruns, u_rx.u_play.avg_level, u_rx.u_play.rate_adj / 536.87);
        $display("Output: %0d samples checked after lock at %0.4f s, %0d in order,",
                 played, t_lock * 1.0e-9, steps_ok);
        $display("        %0d packets of stand-in audio, %0d repeats, %0d silent, %0d wrong",
                 fill_pkts, n_back, n_silent, n_bad);
        $display("LEDs:   playing %0d, crc error %0d, lost %0d, problem %0d",
                 led_playing, led_crc_err, led_lost, led_problem);

        if (!locked) begin
            $display("ERROR: playback never started");
            errors = errors + 1;
        end
        if (played < 20000) begin
            $display("ERROR: too few samples played");
            errors = errors + 1;
        end
        if (fifo_overflow || tx_underrun) begin
            $display("ERROR: FPGA-1 status flags set");
            errors = errors + 1;
        end
        if (u_rx.u_pp.cnt_crc_err != e_crc || u_rx.u_pp.cnt_ignored != 0 ||
            u_rx.u_pp.cnt_lost != e_lost || u_rx.u_pp.cnt_filled != e_fill) begin
            $display("ERROR: FPGA-2 packet counters do not match");
            errors = errors + 1;
        end
        if (u_rx.u_play.underruns != 0 || u_rx.u_pp.overflow) begin
            $display("ERROR: jitter buffer ran dry or overflowed");
            errors = errors + 1;
        end
        if (u_rx.u_play.avg_level < 280 || u_rx.u_play.avg_level > 320) begin
            $display("ERROR: buffer level away from the target");
            errors = errors + 1;
        end
        if (n_silent != 0 || n_bad != 0 || fill_pkts != e_fill || n_back != e_fill) begin
            $display("ERROR: played audio is not the expected sequence");
            errors = errors + 1;
        end
        if (led_playing !== 1'b1 || led_crc_err !== (e_crc != 0) ||
            led_lost !== (e_lost != 0) || led_problem !== 1'b0) begin
            $display("ERROR: LEDs not as expected");
            errors = errors + 1;
        end

        if (errors == 0) $display("PASS: system scenario %0d", SCENARIO);
        else             $display("FAIL: system scenario %0d, %0d errors", SCENARIO, errors);
        $finish;
    end
endmodule
