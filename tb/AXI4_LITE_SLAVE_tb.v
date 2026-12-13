`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Company: 
// Engineer: 
// 
// Create Date: 13.09.2026 11:04:36
// Design Name: 
// Module Name: AXI4_LITE_SLAVE_tb
// Project Name: 
// Target Devices: 
// Tool Versions: 
// Description: 
// 
// Dependencies: 
// 
// Revision:
// Revision 0.01 - File Created
// Additional Comments:
// 
//////////////////////////////////////////////////////////////////////////////////


// =============================================================
// Directed testbench for axi4lite_slave
// Quick sanity-check style (not UVM) - basic write/read checks
// =============================================================
`timescale 1ns/1ps

module AXI4_LITE_SLAVE_tb;

    parameter ADDR_WIDTH = 8;
    parameter DATA_WIDTH = 32;

    reg                     ACLK;
    reg                     ARESETN;

    reg  [ADDR_WIDTH-1:0]   AWADDR;
    reg                     AWVALID;
    wire                    AWREADY;

    reg  [DATA_WIDTH-1:0]   WDATA;
    reg  [DATA_WIDTH/8-1:0] WSTRB;
    reg                     WVALID;
    wire                    WREADY;

    wire [1:0]              BRESP;
    wire                    BVALID;
    reg                     BREADY;

    reg  [ADDR_WIDTH-1:0]   ARADDR;
    reg                     ARVALID;
    wire                    ARREADY;

    wire [DATA_WIDTH-1:0]   RDATA;
    wire [1:0]              RRESP;
    wire                    RVALID;
    reg                     RREADY;

    wire                    enable_bit;
    wire                    reset_bit;
    wire                    link_train_bit;
    wire [DATA_WIDTH-1:0]   tx_data_out;

    reg                     link_up_in;
    reg                     fifo_full_in;
    reg                     fifo_empty_in;
    reg                     error_in;
    reg  [DATA_WIDTH-1:0]   rx_data_in;

    integer errors = 0;

    // ---- DUT ----
    AXI4_LITE_SLAVE #(
        .ADDR_WIDTH(ADDR_WIDTH),
        .DATA_WIDTH(DATA_WIDTH)
    ) dut (
        .ACLK(ACLK), .ARESETN(ARESETN),
        .AWADDR(AWADDR), .AWVALID(AWVALID), .AWREADY(AWREADY),
        .WDATA(WDATA), .WSTRB(WSTRB), .WVALID(WVALID), .WREADY(WREADY),
        .BRESP(BRESP), .BVALID(BVALID), .BREADY(BREADY),
        .ARADDR(ARADDR), .ARVALID(ARVALID), .ARREADY(ARREADY),
        .RDATA(RDATA), .RRESP(RRESP), .RVALID(RVALID), .RREADY(RREADY),
        .enable_bit(enable_bit), .reset_bit(reset_bit), .link_train_bit(link_train_bit),
        .tx_data_out(tx_data_out),
        .link_up_in(link_up_in), .fifo_full_in(fifo_full_in),
        .fifo_empty_in(fifo_empty_in), .error_in(error_in), .rx_data_in(rx_data_in)
    );

    // ---- Clock ----
    initial ACLK = 0;
    always #5 ACLK = ~ACLK; // 100MHz

    // ---- AXI write task ----
    task axi_write(input [ADDR_WIDTH-1:0] addr, input [DATA_WIDTH-1:0] data);
        begin
            @(posedge ACLK);
            AWADDR  <= addr;
            AWVALID <= 1'b1;
            WDATA   <= data;
            WSTRB   <= {(DATA_WIDTH/8){1'b1}};
            WVALID  <= 1'b1;
            BREADY  <= 1'b1;
            @(posedge ACLK);
            while (!(AWREADY && WREADY)) @(posedge ACLK);
            // Handshake confirmed THIS edge - deassert immediately (takes
            // effect starting next edge), do not hold VALID an extra cycle.
            AWVALID <= 1'b0;
            WVALID  <= 1'b0;
            AWADDR  <= {ADDR_WIDTH{1'b0}};
            WDATA   <= {DATA_WIDTH{1'b0}};
            // wait for response
            while (!BVALID) @(posedge ACLK);
            @(posedge ACLK);
            BREADY <= 1'b0;
            @(posedge ACLK); // idle settle cycle between transactions
        end
    endtask

    // ---- AXI read task ----
    task axi_read(input [ADDR_WIDTH-1:0] addr, output [DATA_WIDTH-1:0] data);
        begin
            @(posedge ACLK);
            ARADDR  <= addr;
            ARVALID <= 1'b1;
            RREADY  <= 1'b1;
            @(posedge ACLK);
            while (!ARREADY) @(posedge ACLK);
            // Handshake confirmed THIS edge - deassert immediately.
            ARVALID <= 1'b0;
            ARADDR  <= {ADDR_WIDTH{1'b0}};
            while (!RVALID) @(posedge ACLK);
            data = RDATA;
            @(posedge ACLK);
            RREADY <= 1'b0;
            @(posedge ACLK); // idle settle cycle between transactions
        end
    endtask

    task check(input [255:0] name, input [DATA_WIDTH-1:0] got, input [DATA_WIDTH-1:0] expected);
        begin
            if (got !== expected) begin
                $display("FAIL: %s  got=0x%0h expected=0x%0h", name, got, expected);
                errors = errors + 1;
            end else begin
                $display("PASS: %s  got=0x%0h", name, got);
            end
        end
    endtask

    reg [DATA_WIDTH-1:0] rdata_capture;

    initial begin
        // init
        ARESETN = 0; AWADDR=0; AWVALID=0; WDATA=0; WSTRB=0; WVALID=0; BREADY=0;
        ARADDR=0; ARVALID=0; RREADY=0;
        link_up_in=0; fifo_full_in=0; fifo_empty_in=0; error_in=0; rx_data_in=0;
        repeat (3) @(posedge ACLK);
        ARESETN = 1;
        repeat (2) @(posedge ACLK);

        // Test 1: write CTRL = 0x05 (ENABLE + LINK_TRAIN), read back
        axi_write(8'h00, 32'h0000_0005);
        axi_read(8'h00, rdata_capture);
        check("CTRL write/read", rdata_capture, 32'h0000_0005);
        check("enable_bit reflects CTRL[0]", {31'b0, enable_bit}, 32'h1);
        check("link_train_bit reflects CTRL[2]", {31'b0, link_train_bit}, 32'h1);

        // Test 2: RESET self-clear -- write CTRL = 0x03 (ENABLE + RESET), then re-read
        axi_write(8'h00, 32'h0000_0003);
        repeat (2) @(posedge ACLK); // allow self-clear cycle
        axi_read(8'h00, rdata_capture);
        check("RESET bit self-cleared", rdata_capture, 32'h0000_0001);

        // Test 3: write TX_DATA, read back
        axi_write(8'h08, 32'h1234_ABCD);
        axi_read(8'h08, rdata_capture);
        check("TX_DATA write/read", rdata_capture, 32'h1234_ABCD);
        check("tx_data_out reflects TX_DATA", tx_data_out, 32'h1234_ABCD);

        // Test 4: STATUS reflects live bridge inputs
        link_up_in = 1; fifo_full_in = 0; fifo_empty_in = 1; error_in = 0;
        @(posedge ACLK);
        axi_read(8'h04, rdata_capture);
        check("STATUS reflects link_up/fifo_empty", rdata_capture, 32'h0000_0005);

        // Test 5: write to STATUS (read-only) should be silently ignored
        axi_write(8'h04, 32'hFFFF_FFFF);
        axi_read(8'h04, rdata_capture);
        check("STATUS write ignored, still reflects inputs", rdata_capture, 32'h0000_0005);

        // Test 6: RX_DATA reflects rx_data_in, write to it should be ignored
        rx_data_in = 32'hDEAD_BEEF;
        @(posedge ACLK);
        axi_write(8'h0C, 32'h0000_0000);
        axi_read(8'h0C, rdata_capture);
        check("RX_DATA write ignored, reflects rx_data_in", rdata_capture, 32'hDEAD_BEEF);

        if (errors == 0)
            $display("\n=== ALL TESTS PASSED ===");
        else
            $display("\n=== %0d TEST(S) FAILED ===", errors);

        $finish;
    end

    // Optional waveform dump
  //  initial begin
    //    $dumpfile("tb_axi4lite_slave.vcd");
 //       $dumpvars(0, tb_axi4lite_slave);
  //  end

endmodule