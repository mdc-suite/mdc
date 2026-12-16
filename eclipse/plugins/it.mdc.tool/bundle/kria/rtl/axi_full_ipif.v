
`timescale 1 ns / 1 ps

module S01_AXI_ipif #
    (
        // Users to add parameters here

        // User parameters ends
        // Do not modify the parameters beyond this line

        // Width of ID for for write address, write data, read address and read data
        parameter integer C_S_AXI_ID_WIDTH  = 1,
        // Width of S_AXI data bus
        parameter integer C_S_AXI_DATA_WIDTH    = 64,
        // Width of S_AXI address bus
        parameter integer C_S_AXI_ADDR_WIDTH    = 19,
        // Width of optional user defined signal in write address channel
        parameter integer C_S_AXI_AWUSER_WIDTH  = 0,
        // Width of optional user defined signal in read address channel
        parameter integer C_S_AXI_ARUSER_WIDTH  = 0,
        // Width of optional user defined signal in write data channel
        parameter integer C_S_AXI_WUSER_WIDTH   = 0,
        // Width of optional user defined signal in read data channel
        parameter integer C_S_AXI_RUSER_WIDTH   = 0,
        // Width of optional user defined signal in write response channel
        parameter integer C_S_AXI_BUSER_WIDTH   = 0
    )
    (
        // Users to add ports here
        output wire rden,
        output wire wren,
        output wire [C_S_AXI_ADDR_WIDTH-4:0] address,
        output wire [C_S_AXI_DATA_WIDTH-1:0] data_in,
        input wire [C_S_AXI_DATA_WIDTH-1:0] data_out,
        input wire read_ok, write_ok,
        // User ports ends
        // Do not modify the ports beyond this line

        // Global Clock Signal
        input wire  S_AXI_ACLK,
        // Global Reset Signal. This Signal is Active LOW
        input wire  S_AXI_ARESETN,
        // Write Address ID
        input wire [C_S_AXI_ID_WIDTH-1 : 0] S_AXI_AWID,
        // Write address
        input wire [C_S_AXI_ADDR_WIDTH-1 : 0] S_AXI_AWADDR,
        // Burst length. The burst length gives the exact number of transfers in a burst
        input wire [7 : 0] S_AXI_AWLEN,
        // Burst size. This signal indicates the size of each transfer in the burst
        input wire [2 : 0] S_AXI_AWSIZE,
        // Burst type. The burst type and the size information,
    // determine how the address for each transfer within the burst is calculated.
        input wire [1 : 0] S_AXI_AWBURST,
        // Lock type. Provides additional information about the
    // atomic characteristics of the transfer.
        input wire  S_AXI_AWLOCK,
        // Memory type. This signal indicates how transactions
    // are required to progress through a system.
        input wire [3 : 0] S_AXI_AWCACHE,
        // Protection type. This signal indicates the privilege
    // and security level of the transaction, and whether
    // the transaction is a data access or an instruction access.
        input wire [2 : 0] S_AXI_AWPROT,
        // Quality of Service, QoS identifier sent for each
    // write transaction.
        input wire [3 : 0] S_AXI_AWQOS,
        // Region identifier. Permits a single physical interface
    // on a slave to be used for multiple logical interfaces.
        input wire [3 : 0] S_AXI_AWREGION,
        // Optional User-defined signal in the write address channel.
        input wire [C_S_AXI_AWUSER_WIDTH-1 : 0] S_AXI_AWUSER,
        // Write address valid. This signal indicates that
    // the channel is signaling valid write address and
    // control information.
        input wire  S_AXI_AWVALID,
        // Write address ready. This signal indicates that
    // the slave is ready to accept an address and associated
    // control signals.
        output wire  S_AXI_AWREADY,
        // Write Data
        input wire [C_S_AXI_DATA_WIDTH-1 : 0] S_AXI_WDATA,
        // Write strobes. This signal indicates which byte
    // lanes hold valid data. There is one write strobe
    // bit for each eight bits of the write data bus.
        input wire [(C_S_AXI_DATA_WIDTH/8)-1 : 0] S_AXI_WSTRB,
        // Write last. This signal indicates the last transfer
    // in a write burst.
        input wire  S_AXI_WLAST,
        // Optional User-defined signal in the write data channel.
        input wire [C_S_AXI_WUSER_WIDTH-1 : 0] S_AXI_WUSER,
        // Write valid. This signal indicates that valid write
    // data and strobes are available.
        input wire  S_AXI_WVALID,
        // Write ready. This signal indicates that the slave
    // can accept the write data.
        output wire  S_AXI_WREADY,
        // Response ID tag. This signal is the ID tag of the
    // write response.
        output wire [C_S_AXI_ID_WIDTH-1 : 0] S_AXI_BID,
        // Write response. This signal indicates the status
    // of the write transaction.
        output wire [1 : 0] S_AXI_BRESP,
        // Optional User-defined signal in the write response channel.
        output wire [C_S_AXI_BUSER_WIDTH-1 : 0] S_AXI_BUSER,
        // Write response valid. This signal indicates that the
    // channel is signaling a valid write response.
        output wire  S_AXI_BVALID,
        // Response ready. This signal indicates that the master
    // can accept a write response.
        input wire  S_AXI_BREADY,
        // Read address ID. This signal is the identification
    // tag for the read address group of signals.
        input wire [C_S_AXI_ID_WIDTH-1 : 0] S_AXI_ARID,
        // Read address. This signal indicates the initial
    // address of a read burst transaction.
        input wire [C_S_AXI_ADDR_WIDTH-1 : 0] S_AXI_ARADDR,
        // Burst length. The burst length gives the exact number of transfers in a burst
        input wire [7 : 0] S_AXI_ARLEN,
        // Burst size. This signal indicates the size of each transfer in the burst
        input wire [2 : 0] S_AXI_ARSIZE,
        // Burst type. The burst type and the size information,
    // determine how the address for each transfer within the burst is calculated.
        input wire [1 : 0] S_AXI_ARBURST,
        // Lock type. Provides additional information about the
    // atomic characteristics of the transfer.
        input wire  S_AXI_ARLOCK,
        // Memory type. This signal indicates how transactions
    // are required to progress through a system.
        input wire [3 : 0] S_AXI_ARCACHE,
        // Protection type. This signal indicates the privilege
    // and security level of the transaction, and whether
    // the transaction is a data access or an instruction access.
        input wire [2 : 0] S_AXI_ARPROT,
        // Quality of Service, QoS identifier sent for each
    // read transaction.
        input wire [3 : 0] S_AXI_ARQOS,
        // Region identifier. Permits a single physical interface
    // on a slave to be used for multiple logical interfaces.
        input wire [3 : 0] S_AXI_ARREGION,
        // Optional User-defined signal in the read address channel.
        input wire [C_S_AXI_ARUSER_WIDTH-1 : 0] S_AXI_ARUSER,
        // Write address valid. This signal indicates that
    // the channel is signaling valid read address and
    // control information.
        input wire  S_AXI_ARVALID,
        // Read address ready. This signal indicates that
    // the slave is ready to accept an address and associated
    // control signals.
        output wire  S_AXI_ARREADY,
        // Read ID tag. This signal is the identification tag
    // for the read data group of signals generated by the slave.
        output wire [C_S_AXI_ID_WIDTH-1 : 0] S_AXI_RID,
        // Read Data
        output wire [C_S_AXI_DATA_WIDTH-1 : 0] S_AXI_RDATA,
        // Read response. This signal indicates the status of
    // the read transfer.
        output wire [1 : 0] S_AXI_RRESP,
        // Read last. This signal indicates the last transfer
    // in a read burst.
        output wire  S_AXI_RLAST,
        // Optional User-defined signal in the read address channel.
        output wire [C_S_AXI_RUSER_WIDTH-1 : 0] S_AXI_RUSER,
        // Read valid. This signal indicates that the channel
    // is signaling the required read data.
        output wire  S_AXI_RVALID,
        // Read ready. This signal indicates that the master can
    // accept the read data and response information.
        input wire  S_AXI_RREADY
    );
// CPU-accessed 64-bit memory slave. One outstanding transaction in either direction.
// Aligned FIXED/INCR bursts; unsupported transfers return SLVERR.
localparam IDLE=3'd0, WRITE=3'd1, BRESP=3'd2, ISSUE=3'd3, CAPTURE=3'd4, READ=3'd5;
reg [2:0] state;
reg [C_S_AXI_ADDR_WIDTH:0] addr;
reg [C_S_AXI_ID_WIDTH-1:0] id;
reg [7:0] left;
reg increment, invalid, write_error;
reg [C_S_AXI_DATA_WIDTH-1:0] rdata;
reg [1:0] rresp;
wire write_fire = state==WRITE && S_AXI_WVALID;
assign S_AXI_AWREADY = state==IDLE;
assign S_AXI_ARREADY = state==IDLE && !S_AXI_AWVALID;
assign S_AXI_WREADY = state==WRITE;
assign S_AXI_BVALID = state==BRESP;
assign S_AXI_BID = id;
assign S_AXI_BRESP = write_error ? 2'b10 : 2'b00;
assign S_AXI_BUSER = 0;
assign S_AXI_RVALID = state==READ;
assign S_AXI_RID = id;
assign S_AXI_RDATA = rdata;
assign S_AXI_RRESP = rresp;
assign S_AXI_RLAST = left==0;
assign S_AXI_RUSER = 0;
assign address = addr[C_S_AXI_ADDR_WIDTH-1:3];
assign data_in = S_AXI_WDATA;
assign wren = write_fire && !invalid && !addr[C_S_AXI_ADDR_WIDTH] && write_ok && S_AXI_WSTRB==8'hff;
assign rden = state==ISSUE && !invalid && !addr[C_S_AXI_ADDR_WIDTH] && read_ok;
always @(posedge S_AXI_ACLK) begin
 if(!S_AXI_ARESETN) begin state<=IDLE; addr<=0; id<=0; left<=0; increment<=0;
  invalid<=0; write_error<=0; rdata<=0; rresp<=0;
 end else case(state)
 IDLE: if(S_AXI_AWVALID) begin
  addr<=S_AXI_AWADDR; id<=S_AXI_AWID; left<=S_AXI_AWLEN;
  increment<=S_AXI_AWBURST==2'b01;
  invalid<=S_AXI_AWSIZE!=3'd3 || S_AXI_AWADDR[2:0]!=0 || S_AXI_AWBURST[1] || S_AXI_AWLOCK;
  write_error<=0; state<=WRITE;
 end else if(S_AXI_ARVALID) begin
  addr<=S_AXI_ARADDR; id<=S_AXI_ARID; left<=S_AXI_ARLEN;
  increment<=S_AXI_ARBURST==2'b01;
  invalid<=S_AXI_ARSIZE!=3'd3 || S_AXI_ARADDR[2:0]!=0 || S_AXI_ARBURST[1] || S_AXI_ARLOCK;
  state<=ISSUE;
 end
 WRITE: if(write_fire) begin
  if(invalid || addr[C_S_AXI_ADDR_WIDTH] || !write_ok || S_AXI_WSTRB!=8'hff || (S_AXI_WLAST!=(left==0))) write_error<=1;
  if(S_AXI_WLAST || left==0) state<=BRESP;
  else begin left<=left-1'b1; if(increment) addr<=addr+8; end
 end
 BRESP: if(S_AXI_BREADY) state<=IDLE;
 ISSUE: begin rresp<=(!invalid && !addr[C_S_AXI_ADDR_WIDTH] && read_ok)?2'b00:2'b10; state<=CAPTURE; end
 CAPTURE: begin rdata<=rresp==0 ? data_out : {C_S_AXI_DATA_WIDTH{1'b0}}; state<=READ; end
 READ: if(S_AXI_RREADY) begin
  if(left==0) state<=IDLE;
  else begin left<=left-1'b1; if(increment) addr<=addr+8; state<=ISSUE; end
 end
 default: state<=IDLE;
 endcase
end
endmodule
