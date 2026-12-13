`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Company: 
// Engineer: 
// 
// Create Date: 09.09.2026 17:11:47
// Design Name: 
// Module Name: AXI4_LITE_SLAVE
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


module AXI4_LITE_SLAVE #(
         parameter ADDR_WIDTH = 8,
         parameter DATA_WIDTH = 32

    )(
        input wire      ACLK,
        input wire      ARESETN,
        
        //---- write address channel-----------------
        
        input wire[ADDR_WIDTH-1:0]      AWADDR,
        input wire                      AWVALID,
        output reg                      AWREADY,
        
        //-----write data channel--------------------
        
         input wire [DATA_WIDTH-1:0]        WDATA,
         input wire [DATA_WIDTH/8:0]        WSTRB,
         input wire                         WVALID,
         output reg                         WREADY,
        //-----  write response channel-------------- 
        
          output reg [1:0]                  BRESP,
          output reg                        BVALID,
          input  wire                       BREADY,
          
       //------- read address channel----------------
       
          input wire [ADDR_WIDTH-1:0]       ARADDR,
          input wire                        ARVALID,
          output reg                        ARREADY,
          
       //---------read data channel------------------
          output reg [DATA_WIDTH-1:0]       RDATA,
          output reg [1:0]                  RRESP,
          output reg                        RVALID,
          input wire                        RREADY,
          
       //---------bit level signal to/from the rest of the bridge----
       //---DRIVEN OUT (decoded from CTRL, written by software)   
          
          output wire                       enable_bit, // ctrl bit 0
          output wire                       reset_bit, //ctrl bit 1
          output wire                       link_train_bit, //ctrl bit2
          output wire[DATA_WIDTH-1:0]       tx_data_out, //value handed to packatizer
          
       //-----DRIVEN IN--------------------------------
          input wire                        link_up_in, // from m3 link fsm
          input wire                        fifo_full_in, //from m2 FIFO
          input wire                        fifo_empty_in, //m2 fifo
          input wire                        error_in,     //from anywhere in the bridge
          input wire [DATA_WIDTH-1:0]       rx_data_in   // from de-packetizer m2
          
     );
     
     
     //---------internal registors-----------------------
     
        reg [ADDR_WIDTH-1:0] awaddr_latched;
        reg [ADDR_WIDTH-1:0] araddr_latched;
        reg [ADDR_WIDTH-1:0] ctrl_reg;
        reg [DATA_WIDTH-1:0] tx_data_reg;
        
//WRITE ADDRESS CHANNEL
       always @(posedge ACLK or negedge ARESETN) begin
            if(!ARESETN)
                AWREADY <= 1'b0;
            else
                AWREADY <= (~AWREADY && AWVALID && WVALID);
            end
            
            
        always @(posedge ACLK or negedge ARESETN) begin 
            if(!ARESETN)
                awaddr_latched <= {ADDR_WIDTH{1'b0}};
            else if(AWVALID && AWREADY)
                    awaddr_latched <= AWADDR;
        end
           
           
 // WRITE DATA CHANNEL + REGISTER DECODE -------------------------
 
        always @(posedge ACLK or negedge ARESETN) begin
         if(!ARESETN) begin
             WREADY        <= 1'B0;
             ctrl_reg      <= {DATA_WIDTH{1'b0}};
             tx_data_reg   <= {DATA_WIDTH{1'b0}}; 
                
        end else begin
             WREADY   <=(~WREADY && WVALID && AWVALID);
             
             if(WVALID && WREADY)begin
                case(AWADDR)
                     8'h00: ctrl_reg    <= WDATA;//CTRL (0X00)
                     8'h08: tx_data_reg <= WDATA;//TX_DATA(0X08)
                     default: ;
                 endcase  
            end
            else if(ctrl_reg[1]) begin
                ctrl_reg[1] <= 1'b0;
              end
        end 
    end 
    
   //WRITE RESPONSE CHANNEL---------------------------------
         always @(posedge ACLK or negedge ARESETN) begin
            if(!ARESETN)begin
               BVALID <= 1'b0;
               BRESP  <= 2'b00;
            end else if(WVALID && WREADY) begin
               BVALID  <= 1'b1;
               BRESP   <= 2'b00;//OKAY
            end else if(BVALID && BREADY) begin
               BVALID <= 1'b0;
                    
            
            end
        end    
 // READ ADDRESS CHANNEL-----------------------------------------
            always @(posedge ACLK or negedge ARESETN) begin
                    if(!ARESETN)
                        ARREADY <= 1'b0;
                    else
                        ARREADY <= (~ARREADY && ARVALID);
                end
                
                always @(posedge ACLK or negedge ARESETN) begin
                    if(!ARESETN)
                       araddr_latched  <= {ADDR_WIDTH{1'b0}};
                    else if (ARVALID && ARREADY)
                        araddr_latched <= ARADDR;
                   end
    // READ DATA CHANNEL-------------------------------------------
         wire [DATA_WIDTH-1:0] status_reg = {
              {(DATA_WIDTH-4){1'b0}},// bits 31:4 reserved
              error_in,              // bit 3 ERROR
              fifo_empty_in,         //bit 2 FIFO_EMPTY
              fifo_full_in,          //bit 1 FIFO_FULL
              link_up_in             //bit 0 LINK_UP
    };
    
    
            always @(posedge ACLK or negedge ARESETN) begin
                if(!ARESETN)begin
                   RVALID <= 1'b0;
                   RDATA  <= {DATA_WIDTH{1'b0}};
                   RRESP  <= 2'b00;
               end else if (ARVALID && ARREADY) begin
                   RVALID  <= 1'b1;
                   RRESP   <= 2'b00;
                   case(ARADDR)
                        8'h00: RDATA <= ctrl_reg;
                        8'h04: RDATA <= status_reg;
                        8'h08: RDATA <= tx_data_reg;
                        8'h0c: RDATA <= rx_data_in;
                        default: RDATA <= {DATA_WIDTH{1'b0}};
                   endcase
               end  else if (RVALID && RREADY) begin
                    RVALID <= 1'b0;
             end     
         end  
         
         
       // BIT-LEVEL OUTPUT TO THE REST OF THE BRIDGE------------------------------------------
       assign enable_bit  =  ctrl_reg[0];
       assign reset_bit =    ctrl_reg[1];
       assign link_train_bit =  ctrl_reg[2];
       assign tx_data_out       = tx_data_reg;  
         
         
endmodule
