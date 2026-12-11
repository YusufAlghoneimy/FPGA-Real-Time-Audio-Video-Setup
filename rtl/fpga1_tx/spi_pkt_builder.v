`timescale 1ns/1ps
// Short audio packet builder for the SPI link (runs on FPGA-1).
// Packet: "AU", version 2, sample count 120, 32-bit sequence number,
// 120 samples x 3 bytes (MSB first), CRC32 (lowest byte first). 372 bytes.
// Starts a packet whenever 120 samples are waiting, and prefetches each
// next sample so it never stalls mid-packet. Same handshake as spi_master.
// The sample source is a sync_fifo: smp_avail is its count output.
module spi_pkt_builder (
    input  wire        clk,
    input  wire        rst_n,
    // sample FIFO read side
    input  wire [8:0]  smp_avail,    // samples waiting (FIFO rcount)
    output reg         smp_rinc,     // read one sample
    input  wire [23:0] smp_rdata,
    input  wire        smp_rvalid,
    // byte stream out (to spi_master)
    output reg  [7:0]  out_data,
    output wire        out_valid,
    output wire        out_last,
    input  wire        out_ready
);
    localparam [8:0] HDR_LAST  = 9'd7;
    localparam [8:0] PAY_FIRST = 9'd8;
    localparam [8:0] PAY_LAST  = 9'd367;
    localparam [8:0] PKT_LAST  = 9'd371;

    reg        busy;
    reg [8:0]  idx;          // byte position in the packet, 0..371
    reg [31:0] seq;          // sequence number
    reg [23:0] cur, nxt;     // sample being sent, and the prefetched next one
    reg [1:0]  sub;          // byte within the current sample, 0..2
    reg [6:0]  scount;       // sample number within the packet, 0..119

    assign out_valid = busy;
    assign out_last  = busy && (idx == PKT_LAST);
    wire   xfer      = busy && out_ready;

    // CRC over bytes 0..367
    wire [31:0] crc;
    crc32_eth u_crc (
        .clk(clk), .rst_n(rst_n), .init(!busy),
        .en(xfer && idx <= PAY_LAST),
        .data(out_data), .crc(crc)
    );

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            busy     <= 1'b0;
            idx      <= 9'd0;
            seq      <= 32'd0;
            cur      <= 24'd0;
            nxt      <= 24'd0;
            sub      <= 2'd0;
            scount   <= 7'd0;
            smp_rinc <= 1'b0;
        end else begin
            smp_rinc <= 1'b0;
            if (smp_rvalid) nxt <= smp_rdata;

            if (!busy) begin
                if (smp_avail >= 9'd120) begin           // a full packet is waiting
                    busy     <= 1'b1;
                    idx      <= 9'd0;
                    smp_rinc <= 1'b1;                    // fetch sample 0
                end
            end else if (xfer) begin
                if (idx == PKT_LAST) begin
                    busy <= 1'b0;
                    idx  <= 9'd0;
                    seq  <= seq + 32'd1;
                end else begin
                    idx <= idx + 9'd1;
                end

                if (idx == HDR_LAST) begin               // samples start next
                    cur      <= nxt;
                    sub      <= 2'd0;
                    scount   <= 7'd0;
                    smp_rinc <= 1'b1;                    // fetch sample 1
                end else if (idx >= PAY_FIRST && idx <= PAY_LAST) begin
                    if (sub == 2'd2) begin               // finished a sample
                        sub <= 2'd0;
                        if (scount != 7'd119) begin
                            cur    <= nxt;
                            scount <= scount + 7'd1;
                            if (scount < 7'd118)
                                smp_rinc <= 1'b1;        // fetch the one after
                        end
                    end else begin
                        sub <= sub + 2'd1;
                    end
                end
            end
        end
    end

    // Byte selector
    always @* begin
        out_data = 8'h00;
        if (idx >= PAY_FIRST && idx <= PAY_LAST) begin
            case (sub)                                   // sample, MSB first
                2'd0:    out_data = cur[23:16];
                2'd1:    out_data = cur[15:8];
                default: out_data = cur[7:0];
            endcase
        end else if (idx > PAY_LAST) begin
            case (idx)                                   // CRC, lowest byte first
                9'd368:  out_data = crc[7:0];
                9'd369:  out_data = crc[15:8];
                9'd370:  out_data = crc[23:16];
                default: out_data = crc[31:24];
            endcase
        end else begin
            case (idx)
                9'd0:    out_data = 8'h41;               // 'A'
                9'd1:    out_data = 8'h55;               // 'U'
                9'd2:    out_data = 8'h02;               // version 2: SPI
                9'd3:    out_data = 8'd120;              // sample count
                9'd4:    out_data = seq[31:24];
                9'd5:    out_data = seq[23:16];
                9'd6:    out_data = seq[15:8];
                default: out_data = seq[7:0];
            endcase
        end
    end
endmodule