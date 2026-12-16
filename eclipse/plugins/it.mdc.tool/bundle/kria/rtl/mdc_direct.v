`timescale 1ns/1ps
// Fixed-frame DDR shell around the unmodified MDC network.
// AXI addresses are byte addresses. One outstanding INCR burst per master.
module mdc_direct (
    input wire ap_clk, input wire ap_rst_n,
    input wire [15:0] s_axi_control_awaddr, input wire [2:0] s_axi_control_awprot,
    input wire s_axi_control_awvalid, output wire s_axi_control_awready,
    input wire [31:0] s_axi_control_wdata, input wire [3:0] s_axi_control_wstrb,
    input wire s_axi_control_wvalid, output wire s_axi_control_wready,
    output wire [1:0] s_axi_control_bresp, output reg s_axi_control_bvalid, input wire s_axi_control_bready,
    input wire [15:0] s_axi_control_araddr, input wire [2:0] s_axi_control_arprot,
    input wire s_axi_control_arvalid, output wire s_axi_control_arready,
    output reg [31:0] s_axi_control_rdata, output wire [1:0] s_axi_control_rresp,
    output reg s_axi_control_rvalid, input wire s_axi_control_rready,

    output wire [39:0] m_axi_gmem_arg0_araddr, output wire [7:0] m_axi_gmem_arg0_arlen,
    output wire [2:0] m_axi_gmem_arg0_arsize, output wire [1:0] m_axi_gmem_arg0_arburst,
    output wire [3:0] m_axi_gmem_arg0_arcache, output wire [2:0] m_axi_gmem_arg0_arprot,
    output wire m_axi_gmem_arg0_arlock, output wire [3:0] m_axi_gmem_arg0_arqos,
    output wire m_axi_gmem_arg0_arvalid, input wire m_axi_gmem_arg0_arready,
    input wire [63:0] m_axi_gmem_arg0_rdata, input wire [1:0] m_axi_gmem_arg0_rresp,
    input wire m_axi_gmem_arg0_rlast, input wire m_axi_gmem_arg0_rvalid, output wire m_axi_gmem_arg0_rready,

    output wire [39:0] m_axi_gmem_arg1_awaddr, output wire [7:0] m_axi_gmem_arg1_awlen,
    output wire [2:0] m_axi_gmem_arg1_awsize, output wire [1:0] m_axi_gmem_arg1_awburst,
    output wire [3:0] m_axi_gmem_arg1_awcache, output wire [2:0] m_axi_gmem_arg1_awprot,
    output wire m_axi_gmem_arg1_awlock, output wire [3:0] m_axi_gmem_arg1_awqos,
    output wire m_axi_gmem_arg1_awvalid, input wire m_axi_gmem_arg1_awready,
    output wire [63:0] m_axi_gmem_arg1_wdata, output wire [7:0] m_axi_gmem_arg1_wstrb,
    output wire m_axi_gmem_arg1_wlast, output wire m_axi_gmem_arg1_wvalid, input wire m_axi_gmem_arg1_wready,
    input wire [1:0] m_axi_gmem_arg1_bresp, input wire m_axi_gmem_arg1_bvalid, output wire m_axi_gmem_arg1_bready
);
    localparam [20:0] IN_WORDS = @IN_WORDS@, OUT_WORDS = @OUT_WORDS@;
    localparam [2:0] R_IDLE=0, R_PLAN=1, R_ADDR=2, R_DATA=3, R_FIN=4;
    localparam [2:0] W_IDLE=0, W_PLAN=1, W_FILL=2, W_SEND=3, W_RESP=4, W_FIN=5;
    reg [2:0] rs, ws;
    reg busy, done, fault;
    reg [7:0] mode;
    reg [63:0] src_ptr, dst_ptr;
    reg [15:0] ctl_aw;
    reg [31:0] ctl_data;
    reg [3:0] ctl_strb;
    reg have_aw, have_w;
    assign s_axi_control_awready = ap_rst_n && !have_aw && !s_axi_control_bvalid;
    assign s_axi_control_wready  = ap_rst_n && !have_w  && !s_axi_control_bvalid;
    assign s_axi_control_arready = ap_rst_n && !s_axi_control_rvalid;
    assign s_axi_control_bresp = 2'b00;
    assign s_axi_control_rresp = 2'b00;
    wire wr = have_aw && have_w && !s_axi_control_bvalid;
    wire rd = s_axi_control_arvalid && s_axi_control_arready;
    wire start = wr && ctl_aw[15:2]==0 && ctl_strb[0] && ctl_data[0] && !busy && !fault;
    // Both spans must fit in the 40-bit master aperture. The driver supplies distinct
    // allocations; software must not pass overlapping buffers.
    localparam [63:0] APERTURE_BYTES = (64'd1 << 40);
    localparam [63:0] LAST_IN_BASE = APERTURE_BYTES - (64'd8 * IN_WORDS);
    localparam [63:0] LAST_OUT_BASE = APERTURE_BYTES - (64'd8 * OUT_WORDS);
    wire bad_ptr = (src_ptr[2:0] != 0) || (dst_ptr[2:0] != 0)
                   || (src_ptr > LAST_IN_BASE)
                   || (dst_ptr > LAST_OUT_BASE);
    integer j;
    always @(posedge ap_clk) begin
        if (!ap_rst_n) begin
            have_aw<=0; have_w<=0; s_axi_control_bvalid<=0; s_axi_control_rvalid<=0;
            s_axi_control_rdata<=0; src_ptr<=0; dst_ptr<=0;
        end else begin
            if (s_axi_control_awvalid && s_axi_control_awready) begin ctl_aw<=s_axi_control_awaddr; have_aw<=1; end
            if (s_axi_control_wvalid && s_axi_control_wready) begin ctl_data<=s_axi_control_wdata; ctl_strb<=s_axi_control_wstrb; have_w<=1; end
            if (s_axi_control_bvalid && s_axi_control_bready) s_axi_control_bvalid<=0;
            if (wr) begin
                have_aw<=0; have_w<=0; s_axi_control_bvalid<=1;
                for (j=0; j<4; j=j+1) if (ctl_strb[j]) begin
                    case (ctl_aw[15:2])
                    4: src_ptr[j*8+:8]    <= ctl_data[j*8+:8]; // 0x10
                    5: src_ptr[32+j*8+:8] <= ctl_data[j*8+:8]; // 0x14
                    7: dst_ptr[j*8+:8]    <= ctl_data[j*8+:8]; // 0x1c
                    8: dst_ptr[32+j*8+:8] <= ctl_data[j*8+:8]; // 0x20
                    default: ;
                    endcase
                end
            end
            if (s_axi_control_rvalid && s_axi_control_rready) s_axi_control_rvalid<=0;
            if (rd) begin
                s_axi_control_rvalid<=1;
                case (s_axi_control_araddr[15:2])
                0: s_axi_control_rdata<={27'd0, fault, !busy && !fault, !busy, done, 1'b0};
                4: s_axi_control_rdata<=src_ptr[31:0];
                5: s_axi_control_rdata<=src_ptr[63:32];
                7: s_axi_control_rdata<=dst_ptr[31:0];
                8: s_axi_control_rdata<=dst_ptr[63:32];
                12: s_axi_control_rdata<=32'h@SIGNATURE@; // Frame signature, 0x30
                default: s_axi_control_rdata<=0;
                endcase
            end
        end
    end

    // For 8-byte beats: room in the current 4 KiB page is 1..512 words.
    function [4:0] burst_words(input [39:0] a, input [20:0] left);
        reg [9:0] room;
        reg [4:0] capped;
        begin
            room = 10'd512 - {1'b0,a[11:3]};
            capped = (left < 15'd16) ? left[4:0] : 5'd16;
            burst_words = (room < {5'd0,capped}) ? room[4:0] : capped;
        end
    endfunction
    reg [39:0] ra, wa;
    reg [20:0] rleft, wleft;
    reg [4:0] rn, wn, ri, fill, wi;
    reg aw_sent, w_sent;
    reg [63:0] ibuf;
    reg ivalid;
    wire core_can_take, core_put, input_empty;
    wire [63:0] core_out;
    wire in_accept = ivalid && core_can_take;
    wire core_can_put = ws==W_FILL;
    wire out_accept = core_can_put && core_put;
    mdc_frame datapath(.mode(mode),.clk(ap_clk),.rst(!ap_rst_n || start),
      .din(ibuf),.vin(ivalid),.rin(core_can_take),.input_empty(input_empty),
      .dout(core_out),.vout(core_put),.rout(core_can_put));
    assign m_axi_gmem_arg0_araddr = ra;
    assign m_axi_gmem_arg0_arlen = {3'd0,rn} - 8'd1;
    assign m_axi_gmem_arg0_arsize=3'd3; assign m_axi_gmem_arg0_arburst=2'b01;
    assign m_axi_gmem_arg0_arcache=4'b0011; assign m_axi_gmem_arg0_arprot=3'd0;
    assign m_axi_gmem_arg0_arlock=1'b0; assign m_axi_gmem_arg0_arqos=4'd0;
    assign m_axi_gmem_arg0_arvalid = rs==R_ADDR;
    assign m_axi_gmem_arg0_rready = rs==R_DATA && (!ivalid || in_accept);
    wire rbeat = m_axi_gmem_arg0_rvalid && m_axi_gmem_arg0_rready;
    wire last_r = ri+5'd1 == rn;

    // Fill one complete output burst before issuing it. AW and W are
    // independent: a slave may wait for WVALID before asserting AWREADY.
    reg [63:0] obuf[0:15];
    always @(posedge ap_clk) if (out_accept)
        obuf[fill[3:0]] <= core_out;
    assign m_axi_gmem_arg1_awaddr=wa;
    assign m_axi_gmem_arg1_awlen={3'd0,wn}-8'd1;
    assign m_axi_gmem_arg1_awsize=3'd3; assign m_axi_gmem_arg1_awburst=2'b01;
    assign m_axi_gmem_arg1_awcache=4'b0011; assign m_axi_gmem_arg1_awprot=3'd0;
    assign m_axi_gmem_arg1_awlock=1'b0; assign m_axi_gmem_arg1_awqos=4'd0;
    assign m_axi_gmem_arg1_awvalid = ws==W_SEND && !aw_sent;
    assign m_axi_gmem_arg1_wvalid = ws==W_SEND && !w_sent;
    assign m_axi_gmem_arg1_wdata = obuf[wi[3:0]];
    assign m_axi_gmem_arg1_wstrb = 8'hff;
    assign m_axi_gmem_arg1_wlast = wi+5'd1 == wn;
    assign m_axi_gmem_arg1_bready = ws==W_RESP;
    wire awbeat = m_axi_gmem_arg1_awvalid && m_axi_gmem_arg1_awready;
    wire wbeat = m_axi_gmem_arg1_wvalid && m_axi_gmem_arg1_wready;
    wire bbeat = m_axi_gmem_arg1_bvalid && m_axi_gmem_arg1_bready;

    always @(posedge ap_clk) begin
        if (!ap_rst_n) begin
            mode<=8'h@MODE_HEX@; rs<=R_IDLE; ws<=W_IDLE; busy<=0; done<=0; fault<=0;
            ivalid<=0;   ra<=0; wa<=0; rn<=1; wn<=1; rleft<=0; wleft<=0;
            ri<=0; fill<=0; wi<=0; aw_sent<=0; w_sent<=0;
        end else begin
            if (rd && s_axi_control_araddr[15:2]==0) done<=0; // clear on AP_CTRL read
            if (in_accept) ivalid<=0;
            if (start) begin
                mode<=ctl_data[31:24];
                done<=0;
                if (bad_ptr) fault<=1;
                else begin
                    busy<=1; ra<=src_ptr[39:0]; wa<=dst_ptr[39:0];
                      rleft<=IN_WORDS; wleft<=OUT_WORDS; rs<=R_PLAN; ws<=W_PLAN;
                end
            end
            case (rs)
            R_PLAN: begin rn<=burst_words(ra,rleft); ri<=0; rs<=R_ADDR; end
            R_ADDR: if (m_axi_gmem_arg0_arready) rs<=R_DATA;
            R_DATA: if (rbeat) begin
                ibuf<=m_axi_gmem_arg0_rdata; ivalid<=1;
                if (m_axi_gmem_arg0_rresp!=2'b00 || m_axi_gmem_arg0_rlast!=last_r) fault<=1;
                if (last_r) begin
                    ra<=ra+{32'd0,rn,3'b000}; rleft<=rleft-{16'd0,rn};
                    rs<=(rleft=={16'd0,rn}) ? R_FIN : R_PLAN;
                end else ri<=ri+1'b1;
            end
            default: ;
            endcase
            case (ws)
            W_PLAN: begin wn<=burst_words(wa,wleft); fill<=0;  wi<=0; aw_sent<=0; w_sent<=0; ws<=W_FILL; end
            W_FILL: if (out_accept) begin
                if (fill+5'd1==wn) ws<=W_SEND;
                else fill<=fill+1'b1;
            end
            W_SEND: begin
                if (awbeat) aw_sent<=1;
                if (wbeat) begin
                    if (m_axi_gmem_arg1_wlast) w_sent<=1;
                    else wi<=wi+1'b1;
                end
                if ((aw_sent || awbeat) && (w_sent || (wbeat && m_axi_gmem_arg1_wlast))) ws<=W_RESP;
            end
            W_RESP: if (bbeat) begin
                if (m_axi_gmem_arg1_bresp!=2'b00) fault<=1;
                wa<=wa+{32'd0,wn,3'b000}; wleft<=wleft-{16'd0,wn};
                ws<=(wleft=={16'd0,wn}) ? W_FIN : W_PLAN;
            end
            default: ;
            endcase
            if (busy && rs==R_FIN && !ivalid && input_empty && ws==W_FIN) begin
                busy<=0; done<=!fault; rs<=R_IDLE; ws<=W_IDLE;
            end
        end
    end
endmodule
