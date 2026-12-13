`timescale 1ns/1ps
// =============================================================
// Link-Layer State Machine (simplified, 3-state, for 6-week scope)
// Member 3 deliverable
//
// States: IDLE -> TRAINING -> ACTIVE
// (error/recovery state dropped for the 6-week compressed plan,
//  can be added later as a 4th state if time allows)
// =============================================================

module link_fsm (
    input  wire  clk,
    input  wire  rst_n,

    // Control in, from Member 1's AXI4-Lite slave (CTRL bit 2)
    input  wire  link_train_bit,
    input  wire  reset_bit,        // CTRL bit 1, can also force retraining

    // Status out, back to Member 1's AXI4-Lite slave (STATUS bit 0)
    output reg   link_up
);

    // State encoding
    localparam IDLE     = 2'b00;
    localparam TRAINING = 2'b01;
    localparam ACTIVE   = 2'b10;

    reg [1:0] state, next_state;

    // Simple training timer - how many cycles TRAINING lasts before ACTIVE
    localparam TRAIN_CYCLES = 8;
    reg [3:0] train_counter;

    // ---- State register ----
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n)
            state <= IDLE;
        else
            state <= next_state;
    end

    // ---- Next-state logic ----
    always @(*) begin
        next_state = state; // default: stay
        case (state)
            IDLE: begin
                if (link_train_bit)
                    next_state = TRAINING;
            end

            TRAINING: begin
                if (reset_bit)
                    next_state = IDLE;
                else if (train_counter >= TRAIN_CYCLES-1)
                    next_state = ACTIVE;
            end

            ACTIVE: begin
                if (reset_bit || !link_train_bit)
                    next_state = IDLE;
            end

            default: next_state = IDLE;
        endcase
    end

    // ---- Training counter ----
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n)
            train_counter <= 0;
        else if (state == TRAINING)
            train_counter <= train_counter + 1;
        else
            train_counter <= 0;
    end

    // ---- Output: link_up is high only in ACTIVE ----
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n)
            link_up <= 1'b0;
        else
            link_up <= (next_state == ACTIVE);
    end

endmodule