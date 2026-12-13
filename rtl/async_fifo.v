`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Company: 
// Engineer: 
// 
// Create Date: 13.09.2026 16:52:35
// Design Name: 
// Module Name: async_fifo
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


module async_fifo #(
        parameter DATA_WIDTH = 32,
        parameter ADDR_WIDTH = 4
    
    )(  //write side (axi clock domain)
        input wire                      wr_clk,
        input wire                      wr_rst_n,
        input wire                      wr_en,
        input wire [DATA_WIDTH-1:0]     wr_data,
        output reg                      fifo_full,
        
       // read side (link layer clock domain)
         input wire                     rd_clk,
         input wire                     rd_rst_n,
         input wire                     rd_en,
         output reg [DATA_WIDTH-1:0]    rd_data,
         output reg                    fifo_empty
);

     localparam  DEPTH = 1 << ADDR_WIDTH;
     
     //MEMORY
         reg [DATA_WIDTH-1:0] mem [0:DEPTH-1];
     
    // binary and grey pointers (one extra bit full/empty distinction)
//         reg [ADDR_WIDTH-1:0] mem [0:DEPTH-1];
        reg [ADDR_WIDTH:0] wr_ptr_bin, wr_ptr_gray;
        reg [ADDR_WIDTH:0] rd_ptr_bin, rd_ptr_gray;
 
 
 // carrying the OTHER domain's gray pointer" means.  
 // opposite side pointer 
 
        reg [ADDR_WIDTH:0] wr_ptr_gray_sync1, wr_ptr_gray_sync2; // lives in rd_clk domain
        reg [ADDR_WIDTH:0] rd_ptr_gray_sync1, rd_ptr_gray_sync2; //lives in wr_clk domain
        
 //--------------------------------------------------------------------------------
 // WRITE SIDE (wr_clk domain) 
 //--------------------------------------------------------------------------------
        wire [ADDR_WIDTH:0] wr_ptr_bin_next = wr_ptr_bin + (wr_en && !fifo_full);
        wire [ADDR_WIDTH:0] wr_ptr_gray_next = (wr_ptr_bin_next >> 1) ^ wr_ptr_bin_next; // binary to gray conversion
        
        
        
//would the FIFO be full after this write? (compared against the synced read pointer)
        wire full_val = (wr_ptr_gray_next == {~rd_ptr_gray_sync2[ADDR_WIDTH:ADDR_WIDTH-1],
                                               rd_ptr_gray_sync2[ADDR_WIDTH-2:0]});          // BOTH READ AND WRITE POINTER SAME THEN FIFO IS FULL IF NOT THEN FIFO IS NOT FULL
                                               
        always @(posedge wr_clk or negedge wr_rst_n) begin
            if(!wr_rst_n) begin
               wr_ptr_bin <= 0;
               wr_ptr_gray <= 0;
               fifo_full   <= 1'b0;
            end else begin
                wr_ptr_bin  <= wr_ptr_bin_next;
                wr_ptr_gray <= wr_ptr_gray_next;
                fifo_full   <= full_val;
             end
          end
                                                  
        always @(posedge wr_clk) begin
            if(wr_en && !fifo_full)
              mem[wr_ptr_bin[ADDR_WIDTH-1:0]] <= wr_data;
           end
           
         always @(posedge wr_clk or negedge wr_rst_n) begin
            if(!wr_rst_n) begin
                rd_ptr_gray_sync1 <= 0;
                rd_ptr_gray_sync2 <= 0;
            end else begin
                rd_ptr_gray_sync1 <= rd_ptr_gray;
                rd_ptr_gray_sync2 <= rd_ptr_gray_sync1;
            end
         end
            
//-----------------------------------------------------------------------
//    READ SIDE
//-----------------------------------------------------------------------                                                
 
         
        
        wire [ADDR_WIDTH :0] rd_ptr_bin_next = rd_ptr_bin + (rd_en && !fifo_empty);
        wire [ADDR_WIDTH:0]  rd_ptr_gray_next = (rd_ptr_bin_next >>1) ^ rd_ptr_bin_next;
        
        wire empty_val = (rd_ptr_gray_next == wr_ptr_gray_sync2);
        
        
        always @(posedge rd_clk or negedge rd_rst_n) begin
                if (!rd_rst_n) begin
                rd_ptr_bin <= 0;
                rd_ptr_gray <= 0;
                rd_data     <= 0;
                fifo_empty  <= 1'b1;
              end else begin
              rd_ptr_bin  <= rd_ptr_bin_next;
              rd_ptr_gray <= rd_ptr_gray_next;
              fifo_empty  <= empty_val;
              if(rd_en && !fifo_empty)
                 rd_data <= mem[rd_ptr_bin[ADDR_WIDTH-1:0]];
                 
               end
        
        
        end
     
     
     
            always @(posedge rd_clk or negedge rd_rst_n)begin
                if(!rd_rst_n)begin
                   wr_ptr_gray_sync1 <= 0;
                   wr_ptr_gray_sync2 <=0;
                   end else begin
                    wr_ptr_gray_sync1  <= wr_ptr_gray;
                    wr_ptr_gray_sync2  <= wr_ptr_gray_sync1;
                  end
                end
                
     
   


endmodule
