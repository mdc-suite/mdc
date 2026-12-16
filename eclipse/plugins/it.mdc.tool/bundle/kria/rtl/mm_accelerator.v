module mm_accelerator#
(
    // Parameters of Axi Slave Bus Interface S01_AXI
    parameter integer C_S01_AXI_ID_WIDTH    = 1,
    parameter integer C_S01_AXI_DATA_WIDTH  = 64,
    parameter integer C_S01_AXI_ADDR_WIDTH  = 19,
    parameter integer C_S01_AXI_AWUSER_WIDTH    = 0,
    parameter integer C_S01_AXI_ARUSER_WIDTH    = 0,
    parameter integer C_S01_AXI_WUSER_WIDTH = 0,
    parameter integer C_S01_AXI_RUSER_WIDTH = 0,
    parameter integer C_S01_AXI_BUSER_WIDTH = 0,

    // Parameters of Axi Slave Bus Interface S00_AXI
    parameter integer C_S00_AXI_DATA_WIDTH  = 32,
    parameter integer C_S00_AXI_ADDR_WIDTH  = 16
)
(
    // Ports of Axi Slave Bus Interface S01_AXI
    input wire  s01_axi_aclk,
    input wire  s01_axi_aresetn,
    input wire [C_S01_AXI_ID_WIDTH-1 : 0] s01_axi_awid,
    input wire [C_S01_AXI_ADDR_WIDTH-1 : 0] s01_axi_awaddr,
    input wire [7 : 0] s01_axi_awlen,
    input wire [2 : 0] s01_axi_awsize,
    input wire [1 : 0] s01_axi_awburst,
    input wire  s01_axi_awlock,
    input wire [3 : 0] s01_axi_awcache,
    input wire [2 : 0] s01_axi_awprot,
    input wire [3 : 0] s01_axi_awqos,
    input wire [3 : 0] s01_axi_awregion,
    input wire [C_S01_AXI_AWUSER_WIDTH-1 : 0] s01_axi_awuser,
    input wire  s01_axi_awvalid,
    output wire  s01_axi_awready,
    input wire [C_S01_AXI_DATA_WIDTH-1 : 0] s01_axi_wdata,
    input wire [(C_S01_AXI_DATA_WIDTH/8)-1 : 0] s01_axi_wstrb,
    input wire  s01_axi_wlast,
    input wire [C_S01_AXI_WUSER_WIDTH-1 : 0] s01_axi_wuser,
    input wire  s01_axi_wvalid,
    output wire  s01_axi_wready,
    output wire [C_S01_AXI_ID_WIDTH-1 : 0] s01_axi_bid,
    output wire [1 : 0] s01_axi_bresp,
    output wire [C_S01_AXI_BUSER_WIDTH-1 : 0] s01_axi_buser,
    output wire  s01_axi_bvalid,
    input wire  s01_axi_bready,
    input wire [C_S01_AXI_ID_WIDTH-1 : 0] s01_axi_arid,
    input wire [C_S01_AXI_ADDR_WIDTH-1 : 0] s01_axi_araddr,
    input wire [7 : 0] s01_axi_arlen,
    input wire [2 : 0] s01_axi_arsize,
    input wire [1 : 0] s01_axi_arburst,
    input wire  s01_axi_arlock,
    input wire [3 : 0] s01_axi_arcache,
    input wire [2 : 0] s01_axi_arprot,
    input wire [3 : 0] s01_axi_arqos,
    input wire [3 : 0] s01_axi_arregion,
    input wire [C_S01_AXI_ARUSER_WIDTH-1 : 0] s01_axi_aruser,
    input wire  s01_axi_arvalid,
    output wire  s01_axi_arready,
    output wire [C_S01_AXI_ID_WIDTH-1 : 0] s01_axi_rid,
    output wire [C_S01_AXI_DATA_WIDTH-1 : 0] s01_axi_rdata,
    output wire [1 : 0] s01_axi_rresp,
    output wire  s01_axi_rlast,
    output wire [C_S01_AXI_RUSER_WIDTH-1 : 0] s01_axi_ruser,
    output wire  s01_axi_rvalid,
    input wire  s01_axi_rready,

    // Monitoring

    // Ports of Axi Slave Bus Interface S00_AXI
    input wire  s00_axi_aclk,
    input wire  s00_axi_aresetn,
    input wire [C_S00_AXI_ADDR_WIDTH-1 : 0] s00_axi_awaddr,
    input wire [2 : 0] s00_axi_awprot,
    input wire  s00_axi_awvalid,
    output wire  s00_axi_awready,
    input wire [C_S00_AXI_DATA_WIDTH-1 : 0] s00_axi_wdata,
    input wire [(C_S00_AXI_DATA_WIDTH/8)-1 : 0] s00_axi_wstrb,
    input wire  s00_axi_wvalid,
    output wire  s00_axi_wready,
    output wire [1 : 0] s00_axi_bresp,
    output wire  s00_axi_bvalid,
    input wire  s00_axi_bready,
    input wire [C_S00_AXI_ADDR_WIDTH-1 : 0] s00_axi_araddr,
    input wire [2 : 0] s00_axi_arprot,
    input wire  s00_axi_arvalid,
    output wire  s00_axi_arready,
    output wire [C_S00_AXI_DATA_WIDTH-1 : 0] s00_axi_rdata,
    output wire [1 : 0] s00_axi_rresp,
    output wire  s00_axi_rvalid,
    input wire  s00_axi_rready
);

// AXI64 banks, one 256 KiB aperture per direction.
// The two AXI slave interfaces MUST share a physical clock and reset.
localparam INPUT_WORDS = @IN_WORDS@;
localparam OUTPUT_WORDS = @OUT_WORDS@;
localparam OUTPUT_BASE_WORD = 32768; // Byte offset 0x40000
localparam MEM_INDEX_BITS = 15;
wire [31:0] slv_reg0, slv_reg1, slv_reg2;
wire start, done, busy;
wire s01_axi_rden, s01_axi_wren;
wire [C_S01_AXI_ADDR_WIDTH-4:0] s01_axi_address;
wire [63:0] s01_axi_data_in, s01_axi_data_out;
wire input_sel = s01_axi_address < INPUT_WORDS;
wire output_sel = s01_axi_address >= OUTPUT_BASE_WORD &&
                  s01_axi_address < OUTPUT_BASE_WORD + OUTPUT_WORDS;
wire read_ok = !busy && (input_sel || output_sel);
wire write_ok = !busy && input_sel;
wire [MEM_INDEX_BITS-1:0] host_index = s01_axi_address[MEM_INDEX_BITS-1:0];
wire [63:0] in_word, out_host, packed_output;
assign s01_axi_data_out = input_sel ? in_word : output_sel ? out_host : 64'b0;

reg [14:0] input_index, output_index;
reg fetching, input_valid, input_done, output_done;
wire input_ready, output_valid, input_empty;
wire advance = input_valid && input_ready;
wire input_read = fetching || (advance && input_index != INPUT_WORDS-1);
wire [14:0] next_read = fetching ? 15'b0 : input_index+1'b1;
wire output_store = busy && !start && !output_done && output_valid;
assign done = input_done && input_empty && output_done;

always @(posedge s00_axi_aclk) begin
 if (!s00_axi_aresetn || start) begin
   input_index<=0; output_index<=0; fetching<=start && s00_axi_aresetn;
   input_valid<=0; input_done<=0; output_done<=0;
 end else begin
   fetching<=0;
   if (input_read) begin input_valid<=1; input_index<=next_read; end
   else if (advance) begin input_done<=1; input_valid<=0; end
   if (output_store) begin
     if (output_index==OUTPUT_WORDS-1) output_done<=1;
     else output_index<=output_index+1'b1;
   end
 end
end

config_registers # (
    .C_S_AXI_DATA_WIDTH(C_S00_AXI_DATA_WIDTH),
    .C_S_AXI_ADDR_WIDTH(C_S00_AXI_ADDR_WIDTH),
    .FRAME_SAMPLES(@IN_TOKENS@)
) i_config_registers (
    .S_AXI_ACLK(s00_axi_aclk),
    .S_AXI_ARESETN(s00_axi_aresetn),
    .S_AXI_AWADDR(s00_axi_awaddr),
    .S_AXI_AWPROT(s00_axi_awprot),
    .S_AXI_AWVALID(s00_axi_awvalid),
    .S_AXI_AWREADY(s00_axi_awready),
    .S_AXI_WDATA(s00_axi_wdata),
    .S_AXI_WSTRB(s00_axi_wstrb),
    .S_AXI_WVALID(s00_axi_wvalid),
    .S_AXI_WREADY(s00_axi_wready),
    .S_AXI_BRESP(s00_axi_bresp),
    .S_AXI_BVALID(s00_axi_bvalid),
    .S_AXI_BREADY(s00_axi_bready),
    .S_AXI_ARADDR(s00_axi_araddr),
    .S_AXI_ARPROT(s00_axi_arprot),
    .S_AXI_ARVALID(s00_axi_arvalid),
    .S_AXI_ARREADY(s00_axi_arready),
    .S_AXI_RDATA(s00_axi_rdata),
    .S_AXI_RRESP(s00_axi_rresp),
    .S_AXI_RVALID(s00_axi_rvalid),
    .S_AXI_RREADY(s00_axi_rready),
    .done(done),
    .start(start),
    .slv_reg1(slv_reg1),
    .slv_reg2(slv_reg2),
    .busy(busy),
    .slv_reg3(),
    .slv_reg0(slv_reg0)
);
S01_AXI_ipif # (
    .C_S_AXI_ID_WIDTH(C_S01_AXI_ID_WIDTH),
    .C_S_AXI_DATA_WIDTH(C_S01_AXI_DATA_WIDTH),
    .C_S_AXI_ADDR_WIDTH(C_S01_AXI_ADDR_WIDTH),
    .C_S_AXI_AWUSER_WIDTH(C_S01_AXI_AWUSER_WIDTH),
    .C_S_AXI_ARUSER_WIDTH(C_S01_AXI_ARUSER_WIDTH),
    .C_S_AXI_WUSER_WIDTH(C_S01_AXI_WUSER_WIDTH),
    .C_S_AXI_RUSER_WIDTH(C_S01_AXI_RUSER_WIDTH),
    .C_S_AXI_BUSER_WIDTH(C_S01_AXI_BUSER_WIDTH)
) i_axi_full_ipif (
    .S_AXI_ACLK(s01_axi_aclk),
    .S_AXI_ARESETN(s01_axi_aresetn),
    .S_AXI_AWID(s01_axi_awid),
    .S_AXI_AWADDR(s01_axi_awaddr),
    .S_AXI_AWLEN(s01_axi_awlen),
    .S_AXI_AWSIZE(s01_axi_awsize),
    .S_AXI_AWBURST(s01_axi_awburst),
    .S_AXI_AWLOCK(s01_axi_awlock),
    .S_AXI_AWCACHE(s01_axi_awcache),
    .S_AXI_AWPROT(s01_axi_awprot),
    .S_AXI_AWQOS(s01_axi_awqos),
    .S_AXI_AWREGION(s01_axi_awregion),
    .S_AXI_AWUSER(s01_axi_awuser),
    .S_AXI_AWVALID(s01_axi_awvalid),
    .S_AXI_AWREADY(s01_axi_awready),
    .S_AXI_WDATA(s01_axi_wdata),
    .S_AXI_WSTRB(s01_axi_wstrb),
    .S_AXI_WLAST(s01_axi_wlast),
    .S_AXI_WUSER(s01_axi_wuser),
    .S_AXI_WVALID(s01_axi_wvalid),
    .S_AXI_WREADY(s01_axi_wready),
    .S_AXI_BID(s01_axi_bid),
    .S_AXI_BRESP(s01_axi_bresp),
    .S_AXI_BUSER(s01_axi_buser),
    .S_AXI_BVALID(s01_axi_bvalid),
    .S_AXI_BREADY(s01_axi_bready),
    .S_AXI_ARID(s01_axi_arid),
    .S_AXI_ARADDR(s01_axi_araddr),
    .S_AXI_ARLEN(s01_axi_arlen),
    .S_AXI_ARSIZE(s01_axi_arsize),
    .S_AXI_ARBURST(s01_axi_arburst),
    .S_AXI_ARLOCK(s01_axi_arlock),
    .S_AXI_ARCACHE(s01_axi_arcache),
    .S_AXI_ARPROT(s01_axi_arprot),
    .S_AXI_ARQOS(s01_axi_arqos),
    .S_AXI_ARREGION(s01_axi_arregion),
    .S_AXI_ARUSER(s01_axi_aruser),
    .S_AXI_ARVALID(s01_axi_arvalid),
    .S_AXI_ARREADY(s01_axi_arready),
    .S_AXI_RID(s01_axi_rid),
    .S_AXI_RDATA(s01_axi_rdata),
    .S_AXI_RRESP(s01_axi_rresp),
    .S_AXI_RLAST(s01_axi_rlast),
    .S_AXI_RUSER(s01_axi_ruser),
    .S_AXI_RVALID(s01_axi_rvalid),
    .S_AXI_RREADY(s01_axi_rready),
    .rden(s01_axi_rden),
    .wren(s01_axi_wren),
    .address(s01_axi_address),
    .data_in(s01_axi_data_in),
    .data_out(s01_axi_data_out),
    .read_ok(read_ok), .write_ok(write_ok)
);
// Host and accelerator reads of the input bank are mutually exclusive.
mdc_sdp #(.DEPTH(INPUT_WORDS), .ADDR_BITS(MEM_INDEX_BITS)) input_mem (
 .clk(s01_axi_aclk),
 .wen(s01_axi_wren), .waddr(host_index), .wdata(s01_axi_data_in),
 .ren((input_sel && s01_axi_rden) || input_read),
 .raddr(input_read ? next_read : host_index), .rdata(in_word)
);
mdc_sdp #(.DEPTH(OUTPUT_WORDS), .ADDR_BITS(MEM_INDEX_BITS)) output_mem (
 .clk(s01_axi_aclk),
 .wen(output_store), .waddr(output_index), .wdata(packed_output),
 .ren(output_sel && s01_axi_rden), .raddr(host_index), .rdata(out_host)
);

mdc_frame datapath(.mode(slv_reg0[31:24]),.clk(s00_axi_aclk),.rst(!s00_axi_aresetn || start),
 .din(in_word),.vin(input_valid),.rin(input_ready),.input_empty(input_empty),
 .dout(packed_output),.vout(output_valid),.rout(busy && !start && !output_done));
endmodule
