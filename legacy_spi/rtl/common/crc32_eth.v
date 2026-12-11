`timescale 1ns/1ps
// Ethernet CRC32 (same as zlib.crc32), one byte per enabled clock.
// init: restart at FFFFFFFF.  en: absorb one byte (LSB first, as on the wire).
// crc: final value, already inverted. Send crc[7:0] first, crc[31:24] last.
// Receiver check: CRC over frame + its 4 FCS bytes gives crc == 32'h2144DF1C.
module crc32_eth (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        init,    // start a new frame
    input  wire        en,      // absorb data this cycle
    input  wire [7:0]  data,
    output wire [31:0] crc
);
    reg [31:0] c;

    function [31:0] crc_byte;
        input [31:0] cin;
        input [7:0]  d;
        integer      i;
        reg   [31:0] t;
        begin
            t = cin ^ {24'd0, d};
            for (i = 0; i < 8; i = i + 1)
                t = t[0] ? ((t >> 1) ^ 32'hEDB88320) : (t >> 1);
            crc_byte = t;
        end
    endfunction

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n)    c <= 32'hFFFFFFFF;
        else if (init) c <= 32'hFFFFFFFF;
        else if (en)   c <= crc_byte(c, data);
    end

    assign crc = ~c;
endmodule