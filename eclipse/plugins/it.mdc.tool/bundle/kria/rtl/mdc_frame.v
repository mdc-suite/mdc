// Fixed-width bus, independently sized HLS FIFO ports, least-significant lane first.
// AXI side uses ready/valid. HLS write is an accepted transfer pulse.
module mdc_frame(
 input wire clk, rst, input wire [7:0] mode,
 input wire [63:0] din, input wire vin, output wire rin,
 output wire [63:0] dout, output wire vout, input wire rout,
 output wire input_empty
);
localparam I=@IN_BITS@, O=@OUT_BITS@;
wire [I-1:0] x;
wire [O-1:0] y;
wire xready, xvalid, yready, ywrite;
multi_dataflow core (
 @ID_PORT@
 .ap_clk(clk), .ap_rst(rst),
 .@IN@_data(x), .@IN@_full_n(xready), .@IN@_write(xvalid && xready),
 .@OUT@_data(y), .@OUT@_full_n(yready), .@OUT@_write(ywrite)
);
generate
 if (I <= 64) begin : unpack
   reg [63:0] data;
   reg [3:0] left;
   assign x=data[I-1:0];
   assign xvalid=left!=0;
   assign input_empty=!xvalid;
   assign rin=!xvalid || (left==1 && xready);
   always @(posedge clk) begin
     if (rst) left<=0;
     else if (rin && vin) begin data<=din; left<=64/I; end
     else if (xready && xvalid) begin data<=data>>I; left<=left-1'b1; end
   end
 end else begin : join_input
   reg [127:0] data;
   reg [1:0] used;
   assign x=data;
   assign xvalid=used==2;
   assign input_empty=used==0;
   assign rin=!xvalid;
   always @(posedge clk) begin
     if (rst || (xready && xvalid)) used<=0;
     else if (vin && rin) begin data[64*used[0]+:64]<=din; used<=used+1'b1; end
   end
 end
 if (O <= 64) begin : pack
   reg [63:0] data;
   reg [3:0] used;
   assign dout=data;
   assign vout=used==64/O;
   assign yready=!vout || rout;
   always @(posedge clk) begin
     if (rst) used<=0;
     else if (yready && ywrite) begin
       data[(vout ? 0 : used)*O+:O]<=y;
       used<=vout ? 1 : used+1'b1;
     end else if (vout && rout) used<=0;
   end
 end else begin : split_output
   reg [127:0] data;
   reg [1:0] left;
   assign dout=data[63:0];
   assign vout=left!=0;
   assign yready=!vout;
   always @(posedge clk) begin
     if (rst) left<=0;
     else if (yready && ywrite) begin data<=y; left<=2; end
     else if (rout && vout) begin data<=data>>64; left<=left-1'b1; end
   end
 end
endgenerate
endmodule
