`timescale 1ns/1ps
// Plays a real audio file through the whole system: mic model on FPGA 1,
// tx_board_spi, the jumper wires, rx_board_spi, and a DAC model on FPGA 2.
// in.hex  : 24 bit mic samples, one per line (made from the WAV file)
// out.hex : every 24 bit left sample FPGA 2 sends to the DAC
// SCENARIO 0 = clean wires, 1 = same faults as tb_system (noise, lost packets)
module tb_audio;
    parameter SCENARIO = 0;
    parameter NSAMP    = 158400;
    localparam real SIM_NS = 3.30e9;

    reg rst1_n = 0, rst2_n = 0;
    reg clk1   = 0, clk2   = 0;
    always #9.999 clk1 = ~clk1;   // FPGA 1 crystal, 100 ppm fast
    always #10    clk2 = ~clk2;   // FPGA 2 crystal

    wire bclk1, ws1, mic_sd;
    wire sclk, mosi, cs_n, fifo_overflow, tx_underrun;
    tx_board_spi u_tx (
        .clk(clk1), .rst_n(rst1_n),
        .mic_sd(mic_sd), .bclk(bclk1), .ws(ws1),
        .spi_sclk(sclk), .spi_mosi(mosi), .spi_cs_n(cs_n),
        .fifo_overflow(fifo_overflow), .tx_underrun(tx_underrun));

    reg spike = 1'b0, noise = 1'b0, blank = 1'b0;
    wire w_sclk, w_mosi, w_cs_n;
    assign #3 w_sclk = sclk ^ spike;
    assign #3 w_mosi = mosi ^ noise;
    assign #3 w_cs_n = cs_n | blank;

    wire bclk2, ws2, dac_sd;
    wire led_playing, led_crc_err, led_lost, led_problem;
    rx_board_spi u_rx (
        .clk(clk2), .rst_n(rst2_n),
        .spi_sclk(w_sclk), .spi_mosi(w_mosi), .spi_cs_n(w_cs_n),
        .bclk(bclk2), .ws(ws2), .dac_sd(dac_sd),
        .led_playing(led_playing), .led_crc_err(led_crc_err),
        .led_lost(led_lost), .led_problem(led_problem));

    // Mic model: sends the audio file, then silence
    reg [23:0] audio [0:NSAMP-1];
    initial $readmemh("in.hex", audio);

    reg        m_ws_last = 1'b1;
    integer    m_pos = 99, m_n = 0;
    reg [23:0] m_word = 24'd0;
    reg        m_sd = 1'b0;
    assign mic_sd = m_sd;

    always @(posedge bclk1) begin
        if (ws1 !== m_ws_last) begin
            m_pos = 0;
            if (ws1 == 1'b0) begin
                m_word = (m_n < NSAMP) ? audio[m_n] : 24'd0;
                m_n = m_n + 1;
            end
        end else m_pos = m_pos + 1;
        m_ws_last = ws1;
    end
    always @(negedge bclk1) begin : mic_out
        integer k;
        k = m_pos + 1;
        if (m_ws_last == 1'b0 && k >= 1 && k <= 24) m_sd <= #30 m_word[24 - k];
        else                                        m_sd <= #30 1'b0;
    end

    // DAC model: records every left sample it receives
    integer    fout;
    reg        d_ws_last = 1'b1;
    integer    d_pos = 99, n_out = 0;
    reg [23:0] d_shreg = 24'd0;
    initial fout = $fopen("out.hex", "w");
    always @(posedge bclk2) begin
        if (ws2 !== d_ws_last) d_pos = 0;
        else                   d_pos = d_pos + 1;
        if (d_pos >= 1 && d_pos <= 24) d_shreg = {d_shreg[22:0], dac_sd};
        if (d_pos == 24 && ws2 == 1'b0) begin
            $fwrite(fout, "%06x\n", d_shreg);
            n_out = n_out + 1;
        end
        d_ws_last = ws2;
    end

    // Faults, same as tb_system scenario 1
    initial if (SCENARIO == 1) forever begin #37300 spike = 1'b1; #8 spike = 1'b0; end
    initial if (SCENARIO == 1) begin
        #150000000; @(negedge cs_n); #300000; noise = 1'b1; #700; noise = 1'b0;
        $display("fault: noise on a packet at %0.4f s", $realtime * 1.0e-9);
        #100000000; @(posedge cs_n) blank = 1'b1; @(posedge cs_n) blank = 1'b0;
        $display("fault: one packet lost at %0.4f s", $realtime * 1.0e-9);
        #100000000; @(posedge cs_n) blank = 1'b1; @(posedge cs_n); @(posedge cs_n) blank = 1'b0;
        $display("fault: two packets lost in a row at %0.4f s", $realtime * 1.0e-9);
    end

    initial begin #100 rst1_n = 1'b1; rst2_n = 1'b1; end

    initial begin
        #1000;
        forever begin
            #250000000;
            $display("t = %0.2f s   good packets %0d   buffer avg %0d   rate %0.0f ppm",
                     $realtime * 1.0e-9, u_rx.u_pp.cnt_good,
                     u_rx.u_play.avg_level, u_rx.u_play.rate_adj / 536.87);
            $fflush();
        end
    end

    initial begin
        #(SIM_NS);
        $display("mic samples sent %0d, DAC samples recorded %0d", m_n, n_out);
        $display("FPGA 1: FIFO overflow %0d, SPI underrun %0d", fifo_overflow, tx_underrun);
        $display("FPGA 2: good %0d, corrupted %0d, lost %0d, concealed %0d, underruns %0d",
                 u_rx.u_pp.cnt_good, u_rx.u_pp.cnt_crc_err, u_rx.u_pp.cnt_lost,
                 u_rx.u_pp.cnt_filled, u_rx.u_play.underruns);
        $fclose(fout);
        $finish;
    end
endmodule
