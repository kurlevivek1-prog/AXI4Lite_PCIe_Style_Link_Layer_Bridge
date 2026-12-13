`timescale 1ns/1ps

// FIX: counts problems that the scoreboard cannot see (assertion failures, driver timeouts)
// so that they also decide PASS / FAIL at the end.
int unsigned tb_extra_errors = 0;

interface axi_lite_if (input logic ACLK, input logic ARESETN);

    logic [7:0]  AWADDR  = '0;
    logic        AWVALID = 1'b0;
    logic [31:0] WDATA   = '0;
    logic [3:0]  WSTRB   = '0;
    logic        WVALID  = 1'b0;
    logic        BREADY  = 1'b0;
    logic [7:0]  ARADDR  = '0;
    logic        ARVALID = 1'b0;
    logic        RREADY  = 1'b0;

    logic        AWREADY;
    logic        WREADY;
    logic [1:0]  BRESP;
    logic        BVALID;
    logic        ARREADY;
    logic [31:0] RDATA;
    logic [1:0]  RRESP;
    logic        RVALID;

`ifndef NO_SVA
    a_aw_hold: assert property (@(posedge ACLK) disable iff (!ARESETN)
                   AWVALID && !AWREADY |=> AWVALID && $stable(AWADDR))
               else begin tb_extra_errors++; $error("[SVA] AW channel: AWVALID dropped or AWADDR changed before AWREADY"); end

    a_w_hold:  assert property (@(posedge ACLK) disable iff (!ARESETN)
                   WVALID && !WREADY |=> WVALID && $stable(WDATA))
               else begin tb_extra_errors++; $error("[SVA] W channel: WVALID dropped or WDATA changed before WREADY"); end

    a_ar_hold: assert property (@(posedge ACLK) disable iff (!ARESETN)
                   ARVALID && !ARREADY |=> ARVALID && $stable(ARADDR))
               else begin tb_extra_errors++; $error("[SVA] AR channel: ARVALID dropped or ARADDR changed before ARREADY"); end

    a_b_hold:  assert property (@(posedge ACLK) disable iff (!ARESETN)
                   BVALID && !BREADY |=> BVALID && $stable(BRESP))
               else begin tb_extra_errors++; $error("[SVA] B channel: BVALID dropped or BRESP changed before BREADY"); end

    a_r_hold:  assert property (@(posedge ACLK) disable iff (!ARESETN)
                   RVALID && !RREADY |=> RVALID && $stable(RDATA))
               else begin tb_extra_errors++; $error("[SVA] R channel: RVALID dropped or RDATA changed before RREADY"); end

    a_b_resp:  assert property (@(posedge ACLK) disable iff (!ARESETN)
                   (AWVALID && AWREADY && WVALID && WREADY) |-> ##[1:3] BVALID)
               else begin tb_extra_errors++; $error("[SVA] no write response within 3 cycles of the write handshake"); end

    a_r_resp:  assert property (@(posedge ACLK) disable iff (!ARESETN)
                   (ARVALID && ARREADY) |-> ##[1:3] RVALID)
               else begin tb_extra_errors++; $error("[SVA] no read data within 3 cycles of the read-address handshake"); end

    a_no_x:    assert property (@(posedge ACLK) disable iff (!ARESETN)
                   !$isunknown({AWREADY, WREADY, BVALID, BRESP, ARREADY, RVALID, RRESP}))
               else begin tb_extra_errors++; $error("[SVA] X/Z seen on a slave output"); end
`endif
endinterface

typedef enum {K_WR_TX, K_RD_STATUS, K_RD_RX} kind_e;
typedef enum {BUS_WR, BUS_RD}                bus_op_e;

class axi_item;
    rand kind_e       kind;
    rand bit [31:0]   data;
    rand int unsigned gap;

    constraint c_kind { kind dist { K_WR_TX := 5, K_RD_RX := 3, K_RD_STATUS := 2 }; }
    constraint c_gap  { gap inside {[0:6]}; }

    function string sprint();
        return $sformatf("kind=%-11s data=0x%08h gap=%0d", kind.name(), data, gap);
    endfunction
endclass

class bus_txn;
    bus_op_e     op;
    logic [7:0]  addr;
    logic [31:0] data;
    logic [1:0]  resp;
endclass

class axi_driver;
    virtual axi_lite_if vif;
    mailbox #(axi_item) gen2drv;

    int completed   = 0;
    int outstanding = 0;
    int converted   = 0;
    localparam int MAX_OUTSTANDING = 12;

    function new(virtual axi_lite_if vif, mailbox #(axi_item) gen2drv);
        this.vif     = vif;
        this.gen2drv = gen2drv;
    endfunction

    task write(input logic [7:0] addr, input logic [31:0] data);
        @(posedge vif.ACLK);
        vif.AWADDR  <= addr;   vif.AWVALID <= 1'b1;
        vif.WDATA   <= data;   vif.WSTRB   <= 4'hF;   vif.WVALID <= 1'b1;
        vif.BREADY  <= 1'b1;
        @(posedge vif.ACLK);
        while (!(vif.AWREADY && vif.WREADY)) @(posedge vif.ACLK);
        vif.AWVALID <= 1'b0;   vif.WVALID <= 1'b0;
        vif.AWADDR  <= '0;     vif.WDATA  <= '0;
        while (!vif.BVALID) @(posedge vif.ACLK);
        @(posedge vif.ACLK);
        vif.BREADY  <= 1'b0;
        @(posedge vif.ACLK);
    endtask

    task read(input logic [7:0] addr, output logic [31:0] data);
        @(posedge vif.ACLK);
        vif.ARADDR  <= addr;   vif.ARVALID <= 1'b1;   vif.RREADY <= 1'b1;
        @(posedge vif.ACLK);
        while (!vif.ARREADY) @(posedge vif.ACLK);
        vif.ARVALID <= 1'b0;   vif.ARADDR  <= '0;
        while (!vif.RVALID) @(posedge vif.ACLK);
        data = vif.RDATA;
        @(posedge vif.ACLK);
        vif.RREADY  <= 1'b0;
        @(posedge vif.ACLK);
    endtask

    task wait_rx_word(output bit ok);
        logic [31:0] s;
        int n;
        ok = 1'b0;
        n  = 0;
        while (!ok && n < 100) begin
            read(8'h04, s);
            if (s[2] === 1'b0) ok = 1'b1;
            else               n++;
        end
        if (!ok) begin tb_extra_errors++; $error("[DRV] timeout: no received word appeared after %0d STATUS polls", n); end
    endtask

    task bring_up();
        logic [31:0] s;
        int n;
        bit up;
        n  = 0;
        up = 1'b0;
        write(8'h00, 32'h0000_0005);
        while (!up && n < 200) begin
            read(8'h04, s);
            if (s[0] === 1'b1) up = 1'b1;
            else               n++;
        end
        if (up) $display("[DRV] %0t ns: link is up after %0d STATUS polls", $time, n);
        else    begin tb_extra_errors++; $error("[DRV] link never came up"); end
    endtask

    task run();
        axi_item     it;
        kind_e       k;
        logic [31:0] d;
        bit          ok;
        forever begin
            gen2drv.get(it);
            repeat (it.gap) @(posedge vif.ACLK);

            k = it.kind;
            if (k == K_WR_TX && outstanding >= MAX_OUTSTANDING) begin k = K_RD_RX;     converted++; end
            if (k == K_RD_RX && outstanding == 0)               begin k = K_RD_STATUS; converted++; end

            case (k)
                K_WR_TX: begin
                    write(8'h08, it.data);
                    outstanding++;
                end
                K_RD_STATUS: read(8'h04, d);
                K_RD_RX: begin
                    wait_rx_word(ok);
                    if (ok) begin
                        read(8'h0C, d);
                        outstanding--;
                    end
                end
            endcase
            completed++;
        end
    endtask

    task drain();
        logic [31:0] d;
        bit          ok;
        while (outstanding > 0) begin
            wait_rx_word(ok);
            if (!ok) break;
            read(8'h0C, d);
            outstanding--;
        end
    endtask
endclass

class axi_monitor;
    virtual axi_lite_if vif;
    mailbox #(bus_txn)  mon2sb;

    function new(virtual axi_lite_if vif, mailbox #(bus_txn) mon2sb);
        this.vif    = vif;
        this.mon2sb = mon2sb;
    endfunction

    task run();
        logic [7:0]  aw_q[$];
        logic [31:0] w_q[$];
        logic [7:0]  ar_q[$];
        bus_txn      wr_pend[$];
        bus_txn      t;
        forever begin
            @(posedge vif.ACLK);
            if (vif.ARESETN === 1'b1) begin
                if (vif.AWVALID && vif.AWREADY) aw_q.push_back(vif.AWADDR);
                if (vif.WVALID  && vif.WREADY)  w_q.push_back(vif.WDATA);
                while (aw_q.size() > 0 && w_q.size() > 0) begin
                    t = new();
                    t.op   = BUS_WR;
                    t.addr = aw_q.pop_front();
                    t.data = w_q.pop_front();
                    wr_pend.push_back(t);
                end
                if (vif.BVALID && vif.BREADY && wr_pend.size() > 0) begin
                    t = wr_pend.pop_front();
                    t.resp = vif.BRESP;
                    mon2sb.put(t);
                end

                if (vif.ARVALID && vif.ARREADY) ar_q.push_back(vif.ARADDR);
                if (vif.RVALID && vif.RREADY && ar_q.size() > 0) begin
                    t = new();
                    t.op   = BUS_RD;
                    t.addr = ar_q.pop_front();
                    t.data = vif.RDATA;
                    t.resp = vif.RRESP;
                    mon2sb.put(t);
                end
            end
        end
    endtask
endclass

class axi_scoreboard;
    mailbox #(bus_txn) mon2sb;
    logic [31:0] exp_q[$];
    int  tx_writes    = 0;
    int  rx_reads     = 0;
    int  status_reads = 0;
    int  errors       = 0;
    bit  link_seen_up = 1'b0;

`ifdef WITH_COVERAGE
    bus_op_e    cov_op;
    logic [7:0] cov_addr;
    int         cov_depth;
    covergroup cg_bus;
        cp_op    : coverpoint cov_op;
        cp_addr  : coverpoint cov_addr {
                       bins ctrl   = {8'h00};
                       bins status = {8'h04};
                       bins tx     = {8'h08};
                       bins rx     = {8'h0C};
                   }
        cp_depth : coverpoint cov_depth {
                       bins empty = {0};
                       bins low   = {[1:3]};
                       bins mid   = {[4:8]};
                       bins high  = {[9:20]};
                   }
    endgroup
`endif

    function new(mailbox #(bus_txn) mon2sb);
        this.mon2sb = mon2sb;
`ifdef WITH_COVERAGE
        cg_bus = new();
`endif
    endfunction

    task run();
        bus_txn      t;
        logic [31:0] exp_word;
        forever begin
            mon2sb.get(t);

`ifdef WITH_COVERAGE
            cov_op = t.op;  cov_addr = t.addr;  cov_depth = exp_q.size();
            cg_bus.sample();
`endif
            if (t.resp !== 2'b00) begin
                errors++;
                $error("[SB] non-OKAY response 0x%0h on %s of address 0x%02h", t.resp, t.op.name(), t.addr);
            end

            if (t.op == BUS_WR) begin
                if (t.addr == 8'h08) begin
                    exp_q.push_back(t.data);
                    tx_writes++;
                end
            end else begin
                case (t.addr)
                    8'h0C: begin
                        rx_reads++;
                        if (exp_q.size() == 0) begin
                            errors++;
                            $error("[SB] RX_DATA returned 0x%08h but nothing was expected", t.data);
                        end else begin
                            exp_word = exp_q.pop_front();
                            if (t.data !== exp_word) begin
                                errors++;
                                $error("[SB] RX_DATA mismatch: got 0x%08h expected 0x%08h", t.data, exp_word);
                            end
                        end
                    end
                    8'h04: begin
                        status_reads++;
                        if (t.data[31:4] !== '0) begin errors++; $error("[SB] STATUS reserved bits not zero: 0x%08h", t.data); end
                        if (t.data[3]    !== 1'b0) begin errors++; $error("[SB] STATUS.ERROR set unexpectedly: 0x%08h", t.data); end
                        if (t.data[1]    !== 1'b0) begin errors++; $error("[SB] STATUS.FIFO_FULL set unexpectedly: 0x%08h", t.data); end
                        if (t.data[0] === 1'b1)      link_seen_up = 1'b1;
                        else if (link_seen_up) begin errors++; $error("[SB] LINK_UP dropped after it was up"); end
                    end
                    default: ;
                endcase
            end
        end
    endtask

    function void report();
        if (exp_q.size() != 0) begin
            errors++;
            $error("[SB] %0d expected word(s) were never read back", exp_q.size());
        end
        $display("------------------------------------------------");
        $display(" TX_DATA writes checked : %0d", tx_writes);
        $display(" RX_DATA reads  checked : %0d", rx_reads);
        $display(" STATUS reads   checked : %0d", status_reads);
`ifdef WITH_COVERAGE
        $display(" functional coverage    : %0.1f %%", cg_bus.get_inst_coverage());
`endif
        $display(" scoreboard errors      : %0d", errors);
        $display(" assertion/driver errors: %0d", tb_extra_errors);
        if (errors == 0 && tb_extra_errors == 0) $display(" *** TEST PASSED ***");
        else $display(" *** TEST FAILED: %0d error(s) ***", errors + tb_extra_errors);
        $display("------------------------------------------------");
    endfunction
endclass

class axi_generator;
    mailbox #(axi_item) gen2drv;
    int n_items;

    function new(mailbox #(axi_item) gen2drv, int n_items);
        this.gen2drv = gen2drv;
        this.n_items = n_items;
    endfunction

    task run();
        axi_item it;
        for (int i = 0; i < n_items; i++) begin
            it = new();
            if (!it.randomize()) $fatal(1, "[GEN] randomize() failed");
            if (i < 10) $display("[GEN] item %0d: %s", i, it.sprint());
            gen2drv.put(it);
        end
    endtask
endclass

class axi_env;
    virtual axi_lite_if vif;
    axi_generator  gen;
    axi_driver     drv;
    axi_monitor    mon;
    axi_scoreboard sb;
    mailbox #(axi_item) gen2drv;
    mailbox #(bus_txn)  mon2sb;

    function new(virtual axi_lite_if vif, int n_items);
        this.vif = vif;
        gen2drv  = new();
        mon2sb   = new();
        gen = new(gen2drv, n_items);
        drv = new(vif, gen2drv);
        mon = new(vif, mon2sb);
        sb  = new(mon2sb);
    endfunction

    task run();
        fork
            mon.run();
            sb.run();
            drv.run();
        join_none

        drv.bring_up();
        gen.run();
        wait (drv.completed == gen.n_items);
        drv.drain();
        repeat (30) @(posedge vif.ACLK);
        $display("[ENV] requests converted to keep traffic legal: %0d", drv.converted);
        sb.report();
    endtask
endclass

module tb_sv_top;
    logic ACLK     = 1'b0;
    logic link_clk = 1'b0;
    logic ARESETN  = 1'b0;

    always #5 ACLK     = ~ACLK;
    always #7 link_clk = ~link_clk;

    axi_lite_if axi (.ACLK(ACLK), .ARESETN(ARESETN));

    logic        link_tx_valid;
    logic [39:0] link_tx_pkt;
    logic        link_up_dbg;

    bridge_top #(.LOOPBACK(1)) dut (
        .ACLK(ACLK), .ARESETN(ARESETN),
        .AWADDR(axi.AWADDR),   .AWVALID(axi.AWVALID), .AWREADY(axi.AWREADY),
        .WDATA(axi.WDATA),     .WSTRB(axi.WSTRB),     .WVALID(axi.WVALID),  .WREADY(axi.WREADY),
        .BRESP(axi.BRESP),     .BVALID(axi.BVALID),   .BREADY(axi.BREADY),
        .ARADDR(axi.ARADDR),   .ARVALID(axi.ARVALID), .ARREADY(axi.ARREADY),
        .RDATA(axi.RDATA),     .RRESP(axi.RRESP),     .RVALID(axi.RVALID),  .RREADY(axi.RREADY),
        .link_clk(link_clk),
        .link_tx_valid(link_tx_valid), .link_tx_pkt(link_tx_pkt),
        .link_rx_valid(1'b0),  .link_rx_pkt(40'd0),
        .link_up_dbg(link_up_dbg)
    );

    axi_env env;

    initial begin
        env = new(axi, 200);
        repeat (5)  @(posedge ACLK);
        ARESETN = 1'b1;
        repeat (10) @(posedge ACLK);
        env.run();
        $display("[TB] finished at %0t ns", $time);
        $finish;
    end

    initial begin
        #20_000_000;
        $display("[TB] TIMEOUT");
        $finish;
    end
endmodule
