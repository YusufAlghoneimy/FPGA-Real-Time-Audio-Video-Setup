`timescale 1ns/1ps
// Testbench for crc32_eth against vectors made by Python's zlib.crc32.
// Also checks the receiver property: CRC over data + FCS = 2144DF1C.
module tb_crc32;
    reg clk   = 0;
    reg rst_n = 0;
    always #10 clk = ~clk;

    reg         init = 0, en = 0;
    reg  [7:0]  data = 0;
    wire [31:0] crc;

    crc32_eth dut (
        .clk(clk), .rst_n(rst_n), .init(init), .en(en), .data(data), .crc(crc)
    );

    reg [31:0] mem [0:65535];
    reg [31:0] expv;
    integer    p, nvec, v, len, j, errors;

    initial begin
        errors = 0;
        $readmemh("crc_vectors.hex", mem);
        #100 rst_n = 1;
        nvec = mem[0];
        p    = 1;

        for (v = 0; v < nvec; v = v + 1) begin
            len = mem[p];
            p   = p + 1;

            @(negedge clk) init = 1;           // restart the CRC
            @(negedge clk) init = 0;

            for (j = 0; j < len; j = j + 1) begin
                en   = 1;
                data = mem[p][7:0];
                p    = p + 1;
                @(negedge clk);
            end
            en   = 0;
            expv = mem[p];
            p    = p + 1;

            if (crc !== expv) begin
                $display("ERROR: vector %0d (%0d bytes): got %h, expected %h",
                         v, len, crc, expv);
                errors = errors + 1;
            end else if (v < 5) begin
                $display("ok   : vector %0d (%0d bytes): %h", v, len, crc);
            end

            // Feed the FCS bytes, lowest byte first, as the receiver will see them
            for (j = 0; j < 4; j = j + 1) begin
                en   = 1;
                data = expv[8*j +: 8];
                @(negedge clk);
            end
            en = 0;
            if (crc !== 32'h2144DF1C) begin
                $display("ERROR: vector %0d: residue %h, expected 2144df1c", v, crc);
                errors = errors + 1;
            end
        end

        if (errors == 0) $display("PASS: crc32_eth, %0d vectors, CRC and residue correct", nvec);
        else             $display("FAIL: crc32_eth, %0d errors", errors);
        $finish;
    end
endmodule