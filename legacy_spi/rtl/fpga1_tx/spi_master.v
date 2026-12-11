`timescale 1ns/1ps
// SPI master, mode 0, for the board-to-board audio link (runs on FPGA-1).
// Sends each packet with CS low for the whole packet, bytes MSB first.
// SCLK idles low; MOSI changes after a falling edge and is read by the
// slave on the next rising edge.
// SCLK = clk / (2 * HALF): HALF = 8 gives 3.125 MHz from 50 MHz.
// Byte handshake: a byte moves when in_valid and in_ready are both 1.
module spi_master #(
    parameter HALF = 8,     // clk cycles per half SCLK period
    parameter GAP  = 8      // SCLK periods with CS high between packets
)(
    input  wire       clk,
    input  wire       rst_n,
    // byte stream in
    input  wire [7:0] in_data,
    input  wire       in_valid,
    input  wire       in_last,
    output wire       in_ready,
    // SPI pins
    output reg        sclk,
    output reg        mosi,
    output reg        cs_n,
    // status
    output reg        underrun   // sticky: a byte was missing mid-packet
);
    localparam [2:0] S_IDLE  = 3'd0,
                     S_LEAD  = 3'd1,
                     S_SHIFT = 3'd2,
                     S_TRAIL = 3'd3,
                     S_GAP   = 3'd4;

    reg  [2:0] state;
    reg  [7:0] div;         // counts clk cycles within a half SCLK period
    reg  [7:0] sh;          // byte being sent, MSB at the top
    reg  [2:0] bitcnt;      // bits already sent from sh
    reg        lastb;       // current byte is the last of the packet
    reg  [8:0] gapcnt;
    localparam [8:0] GAP_LOAD = 2 * GAP - 1;   // half periods in the gap, minus one
    wire       tick = (div == HALF - 1);   // end of a half period

    // Ready for a byte when idle, or right as the current byte finishes
    assign in_ready = (state == S_IDLE) ||
                      (state == S_SHIFT && tick && sclk && bitcnt == 3'd7 && !lastb);

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state    <= S_IDLE;
            div      <= 8'd0;
            sh       <= 8'd0;
            bitcnt   <= 3'd0;
            lastb    <= 1'b0;
            gapcnt   <= 9'd0;
            sclk     <= 1'b0;
            mosi     <= 1'b0;
            cs_n     <= 1'b1;
            underrun <= 1'b0;
        end else begin
            // half-period timer, held at zero while idle
            if (state == S_IDLE || tick) div <= 8'd0;
            else                         div <= div + 8'd1;

            case (state)
                S_IDLE: begin
                    sclk <= 1'b0;
                    cs_n <= 1'b1;
                    if (in_valid) begin                  // first byte of a packet
                        sh     <= in_data;
                        mosi   <= in_data[7];
                        lastb  <= in_last;
                        bitcnt <= 3'd0;
                        cs_n   <= 1'b0;
                        state  <= S_LEAD;
                    end
                end

                S_LEAD: begin                            // let the first bit settle
                    if (tick) begin
                        sclk  <= 1'b1;
                        state <= S_SHIFT;
                    end
                end

                S_SHIFT: begin
                    if (tick) begin
                        if (!sclk) begin
                            sclk <= 1'b1;                // rising edge: slave reads MOSI
                        end else begin
                            sclk <= 1'b0;                // falling edge: next bit
                            if (bitcnt != 3'd7) begin
                                bitcnt <= bitcnt + 3'd1;
                                mosi   <= sh[6];
                                sh     <= {sh[6:0], 1'b0};
                            end else if (lastb) begin
                                state <= S_TRAIL;        // packet finished
                            end else if (in_valid) begin
                                sh     <= in_data;       // next byte
                                mosi   <= in_data[7];
                                lastb  <= in_last;
                                bitcnt <= 3'd0;
                            end else begin
                                underrun <= 1'b1;        // byte missing: end the packet
                                state    <= S_TRAIL;
                            end
                        end
                    end
                end

                S_TRAIL: begin                           // half period, then CS high
                    if (tick) begin
                        cs_n   <= 1'b1;
                        mosi   <= 1'b0;
                        gapcnt <= GAP_LOAD;
                        state  <= S_GAP;
                    end
                end

                default: begin                           // S_GAP
                    if (tick) begin
                        if (gapcnt == 9'd0) state  <= S_IDLE;
                        else                gapcnt <= gapcnt - 9'd1;
                    end
                end
            endcase
        end
    end
endmodule