`timescale 1ns/1ps
// Simple dual-port block RAM: one 64-bit write port and one synchronous read port.
module mdc_sdp #(parameter DEPTH=1024, ADDR_BITS=15)(
 input wire clk, wen, input wire [ADDR_BITS-1:0] waddr, input wire [63:0] wdata,
 input wire ren, input wire [ADDR_BITS-1:0] raddr, output reg [63:0] rdata
);
(* ram_style = "block" *) reg [63:0] ram [0:DEPTH-1];
always @(posedge clk) begin
 if(wen) ram[waddr] <= wdata;
 if(ren) rdata <= ram[raddr];
end
endmodule
