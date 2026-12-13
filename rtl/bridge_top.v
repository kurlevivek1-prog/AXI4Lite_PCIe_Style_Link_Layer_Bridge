`timescale 1ns/1ps
// =============================================================
// bridge_top : AXI4-Lite to PCIe-style link-layer bridge (TOP LEVEL)
//
// Uses your five existing modules UNCHANGED:
//   AXI4_LITE_SLAVE, async_fifo (x2), packetizer, depacketizer, link_fsm
//
//   AXI master -> [AXI4_LITE_SLAVE] -> TX FIFO -> [packetizer] -> link_tx_*
//                        ^                                          |
//                        |                       (LOOPBACK, or link_rx_* from a PHY)
//                 RX hold register <- RX FIFO <- [depacketizer] <----
//   [link_fsm] is started by CTRL and reports link_up in STATUS.
//
// Clocks: ACLK = AXI side. link_clk = link side. They may be unrelated.
//   data crossing  -> async_fifo
//   1-bit crossing -> bridge_sync_2ff / bridge_pulse_sync / bridge_reset_sync (bottom of this file)
//
// Register use (map unchanged):
//   CTRL.ENABLE=0 : link held idle; a TX_DATA write is dropped and sets ERROR
//   CTRL.RESET    : restarts link training and clears ERROR
//   STATUS.LINK_UP    : link_fsm is ACTIVE
//   STATUS.FIFO_FULL  : TX FIFO full (do not write TX_DATA while set)
//   STATUS.FIFO_EMPTY : RX side empty. When this reads 0, a received word is waiting in RX_DATA
//   STATUS.ERROR      : a TX word was dropped (disabled / full) or an RX word was dropped (RX FIFO full)
//   Reading RX_DATA consumes the word.
// =============================================================

module bridge_top #(
    parameter FIFO_AW  = 4,        // FIFO depth = 2^FIFO_AW words
    parameter LOOPBACK = 1         // 1: link TX packets are fed straight back to the RX side
)(
    // ---------------- AXI4-Lite slave (ACLK domain) ----------------
    input  wire        ACLK,
    input  wire        ARESETN,

    input  wire [7:0]  AWADDR,
    input  wire        AWVALID,
    output wire        AWREADY,

    input  wire [31:0] WDATA,
    input  wire [3:0]  WSTRB,
    input  wire        WVALID,
    output wire        WREADY,

    output wire [1:0]  BRESP,
    output wire        BVALID,
    input  wire        BREADY,

    input  wire [7:0]  ARADDR,
    input  wire        ARVALID,
    output wire        ARREADY,

    output wire [31:0] RDATA,
    output wire [1:0]  RRESP,
    output wire        RVALID,
    input  wire        RREADY,

    // ---------------- link side (link_clk domain) ----------------
    input  wire        link_clk,
    output wire        link_tx_valid,
    output wire [39:0] link_tx_pkt,
    input  wire        link_rx_valid,      // ignored when LOOPBACK = 1
    input  wire [39:0] link_rx_pkt,        // ignored when LOOPBACK = 1
    output wire        link_up_dbg
);

    // ---------------- reset: link side releases in step with link_clk ----------------
    wire link_rst_n;
    bridge_reset_sync u_rst_link (.clk(link_clk), .arst_n(ARESETN), .srst_n(link_rst_n));

    // ---------------- signals ----------------
    wire        enable_bit, reset_bit, link_train_bit;
    wire [31:0] tx_data_out;

    wire        link_up;              // link_clk domain
    wire        link_up_s;            // synchronized to ACLK
    wire        tx_fifo_full;         // ACLK domain
    wire        tx_fifo_empty;        // link_clk domain
    reg         tx_drop_sticky;       // ACLK domain
    wire        rx_ovf_s;             // synchronized to ACLK
    reg  [31:0] rx_hold_data;
    reg         rx_hold_valid;

    // Strobes derived from the AXI bus itself, same decode the slave uses internally
    wire tx_wr_pulse = WVALID & WREADY & (AWADDR == 8'h08);   // write to TX_DATA happening now
    wire rx_rd_pulse = ARVALID & ARREADY & (ARADDR == 8'h0C); // read of RX_DATA happening now

    // ---------------- AXI4-Lite slave ----------------
    AXI4_LITE_SLAVE u_axi (
        .ACLK(ACLK), .ARESETN(ARESETN),
        .AWADDR(AWADDR), .AWVALID(AWVALID), .AWREADY(AWREADY),
        .WDATA(WDATA), .WSTRB(WSTRB), .WVALID(WVALID), .WREADY(WREADY),
        .BRESP(BRESP), .BVALID(BVALID), .BREADY(BREADY),
        .ARADDR(ARADDR), .ARVALID(ARVALID), .ARREADY(ARREADY),
        .RDATA(RDATA), .RRESP(RRESP), .RVALID(RVALID), .RREADY(RREADY),
        .enable_bit(enable_bit), .reset_bit(reset_bit), .link_train_bit(link_train_bit),
        .tx_data_out(tx_data_out),
        .link_up_in(link_up_s),
        .fifo_full_in(tx_fifo_full),
        .fifo_empty_in(~rx_hold_valid),
        .error_in(tx_drop_sticky | rx_ovf_s),
        .rx_data_in(rx_hold_data)
    );

    // ---------------- CTRL bits: ACLK -> link_clk ----------------
    wire link_train_s, enable_s, reset_pulse_l;
    bridge_sync_2ff u_sync_train (.clk(link_clk), .rst_n(link_rst_n), .d(link_train_bit), .q(link_train_s));
    bridge_sync_2ff u_sync_en    (.clk(link_clk), .rst_n(link_rst_n), .d(enable_bit),     .q(enable_s));
    bridge_pulse_sync u_pulse_rst (
        .src_clk(ACLK),     .src_rst_n(ARESETN),
        .pulse_in(reset_bit),
        .dst_clk(link_clk), .dst_rst_n(link_rst_n),
        .pulse_out(reset_pulse_l)
    );

    link_fsm u_link_fsm (
        .clk(link_clk), .rst_n(link_rst_n),
        .link_train_bit(link_train_s & enable_s),
        .reset_bit(reset_pulse_l),
        .link_up(link_up)
    );

    bridge_sync_2ff u_sync_up (.clk(ACLK), .rst_n(ARESETN), .d(link_up), .q(link_up_s));
    assign link_up_dbg = link_up;

    // =========================================================
    // TX path : TX_DATA write -> TX FIFO -> packetizer -> link_tx_*
    // =========================================================
    // tx_data_reg inside the slave updates at the edge where tx_wr_pulse is high,
    // so one cycle later tx_data_out holds the new word and can be pushed.
    reg tx_push_q;
    always @(posedge ACLK or negedge ARESETN) begin
        if (!ARESETN) tx_push_q <= 1'b0;
        else          tx_push_q <= tx_wr_pulse;
    end

    wire tx_fifo_wr_en = tx_push_q & enable_bit;
    wire tx_drop       = tx_push_q & (~enable_bit | tx_fifo_full);

    always @(posedge ACLK or negedge ARESETN) begin
        if (!ARESETN)       tx_drop_sticky <= 1'b0;
        else if (reset_bit) tx_drop_sticky <= 1'b0;     // CTRL.RESET clears the error
        else if (tx_drop)   tx_drop_sticky <= 1'b1;
    end

    wire [31:0] tx_rd_data;
    wire        tx_rd_en = link_up & ~tx_fifo_empty;    // drain only while the link is up

    async_fifo #(.DATA_WIDTH(32), .ADDR_WIDTH(FIFO_AW)) u_tx_fifo (
        .wr_clk(ACLK),     .wr_rst_n(ARESETN),
        .wr_en(tx_fifo_wr_en), .wr_data(tx_data_out), .fifo_full(tx_fifo_full),
        .rd_clk(link_clk), .rd_rst_n(link_rst_n),
        .rd_en(tx_rd_en),  .rd_data(tx_rd_data),      .fifo_empty(tx_fifo_empty)
    );

    // FIFO read data is registered: valid one cycle after rd_en
    reg pkt_valid_r;
    always @(posedge link_clk or negedge link_rst_n) begin
        if (!link_rst_n) pkt_valid_r <= 1'b0;
        else             pkt_valid_r <= tx_rd_en;
    end

    packetizer u_packetizer (
        .clk(link_clk), .rst_n(link_rst_n),
        .pkt_valid_in(pkt_valid_r),
        .pkt_type_in(2'b00),             // write request
        .pkt_addr_in(6'h08),             // TX_DATA
        .pkt_data_in(tx_rd_data),
        .pkt_out_valid(link_tx_valid),
        .pkt_out(link_tx_pkt)
    );

    // =========================================================
    // RX path : link_rx_* (or loopback) -> depacketizer -> RX FIFO -> hold register
    // =========================================================
    wire        rx_in_valid = LOOPBACK ? link_tx_valid : link_rx_valid;
    wire [39:0] rx_in_pkt   = LOOPBACK ? link_tx_pkt   : link_rx_pkt;

    wire        dp_valid;
    wire [1:0]  dp_type;
    wire [5:0]  dp_addr;
    wire [31:0] dp_data;

    depacketizer u_depacketizer (
        .clk(link_clk), .rst_n(link_rst_n),
        .pkt_in_valid(rx_in_valid), .pkt_in(rx_in_pkt),
        .pkt_valid_out(dp_valid), .pkt_type_out(dp_type),
        .pkt_addr_out(dp_addr),   .pkt_data_out(dp_data)
    );

    wire rx_fifo_full;                       // link_clk domain
    wire rx_push = dp_valid & link_up;       // accept received words only while the link is up

    reg rx_ovf;                              // sticky: a received word was dropped (link_clk domain)
    always @(posedge link_clk or negedge link_rst_n) begin
        if (!link_rst_n)                 rx_ovf <= 1'b0;
        else if (reset_pulse_l)          rx_ovf <= 1'b0;
        else if (rx_push & rx_fifo_full) rx_ovf <= 1'b1;
    end
    bridge_sync_2ff u_sync_ovf (.clk(ACLK), .rst_n(ARESETN), .d(rx_ovf), .q(rx_ovf_s));

    wire [31:0] rx_fifo_rd_data;             // ACLK domain, registered
    wire        rx_fifo_empty;               // ACLK domain
    wire        rx_pop;
    reg         rx_rd_fire;

    async_fifo #(.DATA_WIDTH(32), .ADDR_WIDTH(FIFO_AW)) u_rx_fifo (
        .wr_clk(link_clk), .wr_rst_n(link_rst_n),
        .wr_en(rx_push),   .wr_data(dp_data),         .fifo_full(rx_fifo_full),
        .rd_clk(ACLK),     .rd_rst_n(ARESETN),
        .rd_en(rx_pop),    .rd_data(rx_fifo_rd_data), .fifo_empty(rx_fifo_empty)
    );

    // Move one word at a time into the hold register that backs RX_DATA.
    // rx_rd_fire marks a pop already in flight so a slot is never popped twice.
    assign rx_pop = ~rx_fifo_empty & ~rx_hold_valid & ~rx_rd_fire;

    always @(posedge ACLK or negedge ARESETN) begin
        if (!ARESETN) begin
            rx_rd_fire    <= 1'b0;
            rx_hold_valid <= 1'b0;
            rx_hold_data  <= 32'd0;
        end else begin
            rx_rd_fire <= rx_pop;
            if (rx_rd_fire) begin
                rx_hold_data  <= rx_fifo_rd_data;
                rx_hold_valid <= 1'b1;
            end else if (rx_rd_pulse) begin
                rx_hold_valid <= 1'b0;           // software read RX_DATA: consumed
            end
        end
    end

endmodule


// =============================================================
// Clock-crossing helper cells (used only by bridge_top)
// =============================================================

// 2-flop synchronizer for a single-bit level. The first flop may go metastable,
// the second one gives it a full clock to settle. Never use for multi-bit buses.
module bridge_sync_2ff #(
    parameter RESET_VAL = 1'b0
)(
    input  wire clk,        // DESTINATION clock
    input  wire rst_n,
    input  wire d,
    output wire q
);
    reg s1, s2;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin s1 <= RESET_VAL; s2 <= RESET_VAL; end
        else        begin s1 <= d;         s2 <= s1;        end
    end
    assign q = s2;
endmodule

// Carries a one-cycle pulse to another clock: toggle in the source domain,
// synchronize the toggle, detect the edge in the destination domain.
module bridge_pulse_sync (
    input  wire src_clk,
    input  wire src_rst_n,
    input  wire pulse_in,
    input  wire dst_clk,
    input  wire dst_rst_n,
    output wire pulse_out
);
    reg tog;
    always @(posedge src_clk or negedge src_rst_n) begin
        if (!src_rst_n)    tog <= 1'b0;
        else if (pulse_in) tog <= ~tog;
    end
    reg d1, d2, d3;
    always @(posedge dst_clk or negedge dst_rst_n) begin
        if (!dst_rst_n) begin d1 <= 1'b0; d2 <= 1'b0; d3 <= 1'b0; end
        else            begin d1 <= tog;  d2 <= d1;   d3 <= d2;   end
    end
    assign pulse_out = d2 ^ d3;
endmodule

// Reset asserts immediately, releases in step with clk.
module bridge_reset_sync (
    input  wire clk,
    input  wire arst_n,
    output wire srst_n
);
    reg r1, r2;
    always @(posedge clk or negedge arst_n) begin
        if (!arst_n) begin r1 <= 1'b0; r2 <= 1'b0; end
        else         begin r1 <= 1'b1; r2 <= r1;      end
    end
    assign srst_n = r2;
endmodule