`timescale 1ns/1ps
// =============================================================
// System testbench for bridge_top (LOOPBACK = 1)
// Two unrelated clocks: ACLK = 100 MHz, link_clk = ~71 MHz.
// Software view only: everything is done with AXI4-Lite reads and writes.
// In Vivado run with:  run all
// =============================================================
module tb_bridge_top;
    parameter AW = 8, DW = 32;

    reg ACLK = 0, link_clk = 0, ARESETN = 0;
    reg  [AW-1:0]   AWADDR = 0;  reg AWVALID = 0;  wire AWREADY;
    reg  [DW-1:0]   WDATA  = 0;  reg [DW/8-1:0] WSTRB = 0;  reg WVALID = 0;  wire WREADY;
    wire [1:0]      BRESP;       wire BVALID;      reg BREADY = 0;
    reg  [AW-1:0]   ARADDR = 0;  reg ARVALID = 0;  wire ARREADY;
    wire [DW-1:0]   RDATA;       wire [1:0] RRESP; wire RVALID;  reg RREADY = 0;
    wire            link_tx_valid;
    wire [39:0]     link_tx_pkt;
    wire            link_up_dbg;

    integer errors = 0, i;
    reg [DW-1:0] rd;

    bridge_top #(.LOOPBACK(1)) dut (
        .ACLK(ACLK), .ARESETN(ARESETN),
        .AWADDR(AWADDR), .AWVALID(AWVALID), .AWREADY(AWREADY),
        .WDATA(WDATA), .WSTRB(WSTRB), .WVALID(WVALID), .WREADY(WREADY),
        .BRESP(BRESP), .BVALID(BVALID), .BREADY(BREADY),
        .ARADDR(ARADDR), .ARVALID(ARVALID), .ARREADY(ARREADY),
        .RDATA(RDATA), .RRESP(RRESP), .RVALID(RVALID), .RREADY(RREADY),
        .link_clk(link_clk),
        .link_tx_valid(link_tx_valid), .link_tx_pkt(link_tx_pkt),
        .link_rx_valid(1'b0), .link_rx_pkt(40'd0),
        .link_up_dbg(link_up_dbg)
    );

    always #5 ACLK = ~ACLK;
    always #7 link_clk = ~link_clk;

    // ---- watch the link side ----
    reg [39:0] last_pkt = 0;
    integer tx_pkts = 0;
    always @(posedge link_clk) if (link_tx_valid) begin
        last_pkt <= link_tx_pkt;
        tx_pkts   = tx_pkts + 1;
    end

    // ---- AXI master tasks (VALID dropped right after the handshake) ----
    task axi_write(input [AW-1:0] addr, input [DW-1:0] data);
        begin
            @(posedge ACLK);
            AWADDR <= addr; AWVALID <= 1'b1;
            WDATA  <= data; WSTRB <= {(DW/8){1'b1}}; WVALID <= 1'b1;
            BREADY <= 1'b1;
            @(posedge ACLK);
            while (!(AWREADY && WREADY)) @(posedge ACLK);
            AWVALID <= 1'b0; WVALID <= 1'b0; AWADDR <= {AW{1'b0}}; WDATA <= {DW{1'b0}};
            while (!BVALID) @(posedge ACLK);
            @(posedge ACLK);
            BREADY <= 1'b0;
            @(posedge ACLK);
        end
    endtask

    task axi_read(input [AW-1:0] addr, output [DW-1:0] data);
        begin
            @(posedge ACLK);
            ARADDR <= addr; ARVALID <= 1'b1; RREADY <= 1'b1;
            @(posedge ACLK);
            while (!ARREADY) @(posedge ACLK);
            ARVALID <= 1'b0; ARADDR <= {AW{1'b0}};
            while (!RVALID) @(posedge ACLK);
            data = RDATA;
            @(posedge ACLK);
            RREADY <= 1'b0;
            @(posedge ACLK);
        end
    endtask

    task check(input [8*48-1:0] name, input [DW-1:0] got, input [DW-1:0] expected);
        begin
            if (got !== expected) begin
                errors = errors + 1;
                $display("FAIL: %0s  got=0x%0h expected=0x%0h", name, got, expected);
            end else
                $display("PASS: %0s  got=0x%0h", name, got);
        end
    endtask

    // poll STATUS until (STATUS & mask) == value
    task wait_status(input [DW-1:0] mask, input [DW-1:0] value, input [8*40-1:0] what);
        integer n;
        reg [DW-1:0] s;
        reg done;
        begin
            n = 0; done = 0; s = 0;
            while (!done && n < 200) begin
                axi_read(8'h04, s);
                if ((s & mask) === value) done = 1; else n = n + 1;
            end
            if (!done) begin
                errors = errors + 1;
                $display("FAIL: timeout waiting for %0s (STATUS=0x%0h)", what, s);
            end
        end
    endtask

    initial begin
        repeat (5) @(posedge ACLK);
        ARESETN = 1;
        repeat (10) @(posedge ACLK);

        // 1. after reset: only FIFO_EMPTY (bit 2, "nothing received") is set
        axi_read(8'h04, rd);
        check("STATUS after reset (FIFO_EMPTY only)", rd, 32'h4);

        // 2. enable + start training, wait for LINK_UP (bit 0)
        axi_write(8'h00, 32'h5);
        wait_status(32'h1, 32'h1, "LINK_UP");

        // 3. one word through the whole bridge
        axi_write(8'h08, 32'hCAFE_0001);
        wait_status(32'h4, 32'h0, "received word");
        axi_read(8'h0C, rd);
        check("single word, TX_DATA to RX_DATA", rd, 32'hCAFE_0001);
        if (last_pkt !== {2'b00, 6'h08, 32'hCAFE_0001}) begin
            errors = errors + 1;
            $display("FAIL: link packet format, got 0x%0h", last_pkt);
        end else
            $display("PASS: link packet = {type 00, addr 08, data CAFE0001}");
        axi_read(8'h04, rd);
        check("ERROR clear, RX empty again after read", rd & 32'hC, 32'h4);

        // 4. six words back to back, read out in order
        for (i = 0; i < 6; i = i + 1) axi_write(8'h08, 32'h1000 + i);
        for (i = 0; i < 6; i = i + 1) begin
            wait_status(32'h4, 32'h0, "received word (burst)");
            axi_read(8'h0C, rd);
            check("burst word in order", rd, 32'h1000 + i);
        end

        // 5. disable the bridge: link drops, TX_DATA write is dropped and flagged
        axi_write(8'h00, 32'h0);
        wait_status(32'h1, 32'h0, "LINK_UP to drop");
        axi_write(8'h08, 32'hDEAD_0001);
        repeat (4) @(posedge ACLK);
        axi_read(8'h04, rd);
        check("ERROR set after dropped write", rd & 32'h8, 32'h8);
        axi_write(8'h00, 32'h2);                      // CTRL.RESET pulse clears ERROR
        repeat (4) @(posedge ACLK);
        axi_read(8'h04, rd);
        check("ERROR cleared by CTRL.RESET", rd & 32'h8, 32'h0);

        // 6. enabled but link idle: queue fills, 17th word is dropped; then link up drains in order
        axi_write(8'h00, 32'h1);
        for (i = 0; i < 17; i = i + 1) axi_write(8'h08, 32'h2000 + i);
        axi_read(8'h04, rd);
        check("FIFO_FULL + ERROR set (RX empty)", rd & 32'hE, 32'hE);
        axi_write(8'h00, 32'h5);
        for (i = 0; i < 16; i = i + 1) begin
            wait_status(32'h4, 32'h0, "received word (drain)");
            axi_read(8'h0C, rd);
            check("queued word in order", rd, 32'h2000 + i);
        end
        repeat (40) @(posedge ACLK);
        axi_read(8'h04, rd);
        check("nothing left: 17th word never arrived", rd & 32'h4, 32'h4);
        check("link packets sent in total (1+6+16)", tx_pkts, 23);

        if (errors == 0) $display("\n=== ALL SYSTEM TESTS PASSED ===");
        else             $display("\n=== %0d SYSTEM TEST(S) FAILED ===", errors);
        $finish;
    end

    initial begin #5000000 $display("TIMEOUT"); $finish; end
endmodule