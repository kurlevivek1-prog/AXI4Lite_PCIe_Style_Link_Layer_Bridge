`timescale 1ns/1ps
// Directed + random testbench for async_fifo (two unrelated clocks)
module async_fifo_tb;
    parameter DW = 32, AW = 4, DEPTH = 16;

    reg  wr_clk = 0, rd_clk = 0, wr_rst_n = 0, rd_rst_n = 0;
    reg  wr_en = 0, rd_en = 0;
    reg  [DW-1:0] wr_data = 0;
    wire [DW-1:0] rd_data;
    wire fifo_full, fifo_empty;

    integer errors = 0, i, guard;

    async_fifo #(.DATA_WIDTH(DW), .ADDR_WIDTH(AW)) dut (
        .wr_clk(wr_clk), .wr_rst_n(wr_rst_n), .wr_en(wr_en), .wr_data(wr_data), .fifo_full(fifo_full),
        .rd_clk(rd_clk), .rd_rst_n(rd_rst_n), .rd_en(rd_en), .rd_data(rd_data), .fifo_empty(fifo_empty)
    );

    always #5 wr_clk = ~wr_clk;     // 100 MHz
    always #7 rd_clk = ~rd_clk;     // ~71 MHz, unrelated to wr_clk

    // ---- read checker: rd_data is registered, so it is valid one edge after the read ----
    reg rd_fire = 0;
    integer rd_cnt = 0;
    reg [DW-1:0] expected_base = 0;
    always @(posedge rd_clk) begin
        rd_fire <= rd_en && !fifo_empty && rd_rst_n;
        if (rd_fire) begin
            if (rd_data !== expected_base + rd_cnt) begin
                errors = errors + 1;
                $display("FAIL: read #%0d got=%0d expected=%0d", rd_cnt, rd_data, expected_base + rd_cnt);
            end
            rd_cnt = rd_cnt + 1;
        end
    end

    // ---- random writer / reader for phase 3 ----
    reg run_wr = 0, run_rd = 0;
    integer wr_cnt = 0;
    localparam N_CONC = 64;
    always @(posedge wr_clk) if (run_wr) begin
        if (wr_en && !fifo_full) wr_cnt = wr_cnt + 1;      // previous offer was accepted
        if (wr_cnt < N_CONC) begin
            wr_en   <= (($random & 3) != 0);
            wr_data <= 1000 + wr_cnt;
        end else wr_en <= 0;
    end
    always @(posedge rd_clk) if (run_rd) rd_en <= ($random & 1);

    initial begin
        // FIX: scope must be this testbench module (async_fifo_tb), not "tb_async_fifo"
        $dumpfile("async_fifo_tb.vcd");
        $dumpvars(0, async_fifo_tb);

        repeat (4) @(posedge wr_clk);
        wr_rst_n = 1; rd_rst_n = 1;
        repeat (4) @(posedge wr_clk);

        if (fifo_empty !== 1'b1) begin errors = errors + 1; $display("FAIL: not empty after reset"); end
        if (fifo_full  !== 1'b0) begin errors = errors + 1; $display("FAIL: full after reset"); end

        // ---- Phase 1: fill with no reads, expect full after DEPTH writes ----
        expected_base = 100;
        for (i = 0; i < DEPTH; i = i + 1) begin
            wr_en <= 1; wr_data <= 100 + i;
            @(posedge wr_clk);
        end
        wr_en <= 0;
        repeat (4) @(posedge wr_clk);
        if (fifo_full !== 1'b1) begin errors = errors + 1; $display("FAIL: fifo_full not set after %0d writes", DEPTH); end
        else $display("PASS: fifo_full asserted after %0d writes", DEPTH);

        // ---- overflow attempt: must be ignored ----
        wr_en <= 1; wr_data <= 999;
        repeat (3) @(posedge wr_clk);
        wr_en <= 0;
        repeat (6) @(posedge rd_clk);

        // ---- Phase 2: drain, expect the 16 words in order, then empty ----
        rd_en <= 1; guard = 0;
        while (rd_cnt < DEPTH && guard < 200) begin @(posedge rd_clk); guard = guard + 1; end
        rd_en <= 0;
        repeat (8) @(posedge rd_clk);
        if (rd_cnt !== DEPTH) begin errors = errors + 1; $display("FAIL: read %0d words, expected %0d", rd_cnt, DEPTH); end
        else $display("PASS: drained %0d words in order (overflow word was not stored)", rd_cnt);
        if (fifo_empty !== 1'b1) begin errors = errors + 1; $display("FAIL: fifo_empty not set after drain"); end
        else $display("PASS: fifo_empty asserted after drain");

        // ---- Phase 3: concurrent random traffic, both clocks running ----
        expected_base = 1000; rd_cnt = 0; wr_cnt = 0;
        repeat (4) @(posedge rd_clk);
        run_wr = 1; run_rd = 1; guard = 0;
        while (rd_cnt < N_CONC && guard < 5000) begin @(posedge rd_clk); guard = guard + 1; end
        run_wr = 0; run_rd = 0; rd_en <= 0; wr_en <= 0;
        repeat (8) @(posedge rd_clk);
        if (rd_cnt !== N_CONC) begin errors = errors + 1; $display("FAIL: concurrent phase read %0d of %0d", rd_cnt, N_CONC); end
        else $display("PASS: %0d words streamed across clock domains in order", rd_cnt);

        if (errors == 0) $display("\n=== ALL FIFO TESTS PASSED ===");
        else             $display("\n=== %0d FIFO TEST(S) FAILED ===", errors);
        $finish;
    end

    initial begin #2000000 $display("TIMEOUT"); $finish; end
endmodule