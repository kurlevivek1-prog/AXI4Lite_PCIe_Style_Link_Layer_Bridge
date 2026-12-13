`timescale 1ns/1ps
// =============================================================
// Packetizer / De-packetizer
// Member 2 deliverable
//
// Packet format (40 bits total), as locked in the architecture doc:
//   [39:38] TYPE  - 00=write req, 01=read req, 10=write resp, 11=read resp
//   [37:32] ADDR  - which register (6 bits)
//   [31:0]  DATA  - full 32-bit payload, untouched
// =============================================================

module packetizer #(
    parameter ADDR_WIDTH = 6,
    parameter DATA_WIDTH = 32,
    parameter PKT_WIDTH  = 2 + ADDR_WIDTH + DATA_WIDTH   // = 40 bits
)(
    input  wire                     clk,
    input  wire                     rst_n,

    // Inputs from the AXI side (via the async FIFO)
    input  wire                     pkt_valid_in,
    input  wire [1:0]               pkt_type_in,
    input  wire [ADDR_WIDTH-1:0]    pkt_addr_in,
    input  wire [DATA_WIDTH-1:0]    pkt_data_in,

    // Packet out to the link layer
    output reg                      pkt_out_valid,
    output reg  [PKT_WIDTH-1:0]     pkt_out
);

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            pkt_out_valid <= 1'b0;
            pkt_out       <= {PKT_WIDTH{1'b0}};
        end else if (pkt_valid_in) begin
            pkt_out_valid <= 1'b1;
            pkt_out       <= {pkt_type_in, pkt_addr_in, pkt_data_in};
        end else begin
            pkt_out_valid <= 1'b0;
        end
    end

endmodule


module depacketizer #(
    parameter ADDR_WIDTH = 6,
    parameter DATA_WIDTH = 32,
    parameter PKT_WIDTH  = 2 + ADDR_WIDTH + DATA_WIDTH   // = 40 bits
)(
    input  wire                     clk,
    input  wire                     rst_n,

    // Packet in from the link layer
    input  wire                     pkt_in_valid,
    input  wire [PKT_WIDTH-1:0]     pkt_in,

    // Unpacked fields out, toward the AXI side (RX_DATA etc.)
    output reg                      pkt_valid_out,
    output reg  [1:0]               pkt_type_out,
    output reg  [ADDR_WIDTH-1:0]    pkt_addr_out,
    output reg  [DATA_WIDTH-1:0]    pkt_data_out
);

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            pkt_valid_out <= 1'b0;
            pkt_type_out  <= 2'b00;
            pkt_addr_out  <= {ADDR_WIDTH{1'b0}};
            pkt_data_out  <= {DATA_WIDTH{1'b0}};
        end else if (pkt_in_valid) begin
            pkt_valid_out <= 1'b1;
            pkt_type_out  <= pkt_in[PKT_WIDTH-1 -: 2];
            pkt_addr_out  <= pkt_in[DATA_WIDTH +: ADDR_WIDTH];
            pkt_data_out  <= pkt_in[DATA_WIDTH-1:0];
        end else begin
            pkt_valid_out <= 1'b0;
        end
    end

endmodule