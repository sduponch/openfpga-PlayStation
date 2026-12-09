// SPDX-License-Identifier: MIT
// MiSTer spu_ram uses a 16-bit datum at an even byte address and BE=0011;
// only returned bits15:0 are consumed. The packet mailbox drains outside CE.
module psx_spu_sdram_adapter #(
    parameter [24:0] BASE_HALFWORD=25'h800000
) (
    input wire clk1x,mem_clk,reset_async,core_ce,discard_returns,
    input wire request,rnw,input wire [18:0] addr,
    input wire [31:0] data,input wire [3:0] byte_en,
    output wire done,output reg [31:0] read_data=0,
    output wire source_idle,output reg fault=0,
    output wire p_valid,p_write,input wire p_ready,
    output wire [24:0] p_addr,output wire [3:0] p_halfwords,
    output wire [127:0] p_wdata,output wire [15:0] p_byte_en,
    input wire p_rsp_valid,p_rsp_error,input wire [127:0] p_rsp_rdata,
    output wire p_rsp_ready,
    input wire fill_valid,input wire [1:0] fill_word,input wire [31:0] fill_data
);

    localparam WAYS=2;
    localparam IDLE=0,ISSUE=1,WAIT=2,RETURN=3,HIT_WAIT=4;
    reg [2:0] state=IDLE;
    reg write=0;reg [17:0] halfword=0;reg [15:0] word=0;reg [1:0] mask=0;
    reg [2:0] lane=0;reg [4:0] fill_index=0;reg [14:0] fill_tag=0;
    (* ramstyle="MLAB, no_rw_check" *) reg [14:0] tags[0:31];
    reg [31:0] valid=0;
    (* ramstyle="MLAB, no_rw_check" *) reg [14:0] tags1[0:31];
    reg [31:0] valid1=0,victim=0;
    reg fill_way=0,fill_cancel=0;
    (* ramstyle="M10K, no_rw_check" *) reg [31:0] line_words[0:255];
    reg [31:0] cache_q;
    wire cdc_response_ready;
    wire [7:0] cache_read_address=state==IDLE ?
        {hit1 && !hit,lookup,addr[3:2]}:{fill_way,fill_index,lane[2:1]};
    assign p_rsp_ready=cdc_response_ready;
    always @(posedge mem_clk) begin
        if(!dst_reset && fill_valid)
            line_words[{p_wdata[21:16],fill_word}]<=fill_data;
    end
    always @(posedge clk1x) cache_q<=line_words[cache_read_address];
    wire [4:0] lookup=addr[8:4]^addr[13:9]^addr[18:14];
    wire hit=valid[lookup] && tags[lookup]==addr[18:4] && !discard_returns;
    wire hit1=WAYS==2 && valid1[lookup] && tags1[lookup]==addr[18:4] && !discard_returns;
    wire ready,rvalid,rerror,src_reset,dst_reset;
    wire [127:0] rdata;
    assign source_idle=!src_reset && state==IDLE && ready;
    assign done=state==RETURN && core_ce && !discard_returns && !fill_cancel && !src_reset;
    psx_mem_cdc crossing (
        .src_clk(clk1x),.dst_clk(mem_clk),.reset_async(reset_async),.src_reset(src_reset),.dst_reset(dst_reset),
        .s_valid(state==ISSUE),.s_ready(ready),.s_write(write),.s_addr(BASE_HALFWORD+{7'b0,halfword}),
        .s_halfwords(write ? 4'd1:4'd8),.s_wdata({106'b0,(write ? 6'b0:{fill_way,fill_index}),word}),.s_byte_en({14'b0,mask}),
        .s_rsp_valid(rvalid),.s_rsp_ready(state==WAIT),.s_rsp_rdata(rdata),.s_rsp_error(rerror),
        .d_valid(p_valid),.d_ready(p_ready),.d_write(p_write),.d_addr(p_addr),.d_halfwords(p_halfwords),
        .d_wdata(p_wdata),.d_byte_en(p_byte_en),.d_rsp_valid(p_rsp_valid),.d_rsp_ready(cdc_response_ready),
        .d_rsp_rdata(128'b0),.d_rsp_error(p_rsp_error));
    always @(posedge clk1x) begin
        if(src_reset) begin
            state<=IDLE;write<=0;halfword<=0;word<=0;mask<=0;read_data<=0;fault<=0;
            valid<=0;valid1<=0;victim<=0;fill_way<=0;fill_cancel<=0;lane<=0;fill_index<=0;fill_tag<=0;
        end else begin
            if(core_ce && request && state!=IDLE) fault<=1;
            case(state)
                IDLE:if(core_ce && request) begin
                    write<=!rnw;word<=data[15:0];mask<=byte_en[1:0];fill_cancel<=discard_returns;
                    lane<=addr[3:1];fill_index<=lookup;fill_tag<=addr[18:4];
                    fill_way<=WAYS==2 && valid[lookup] && (!valid1[lookup] || victim[lookup]);
                    if(addr[0] || byte_en[3:2]!=0) fault<=1;
                    if(rnw && (hit || hit1)) begin
                        state<=HIT_WAIT;
                        victim[lookup]<=hit;
                    end else begin
                        halfword<=rnw ? {addr[18:4],3'b0}:addr[18:1];state<=ISSUE;
                    end
                    if(!rnw) begin valid<=0;valid1<=0;end
                end
                ISSUE:if(ready) state<=WAIT;
                WAIT:if(rvalid) begin
                    read_data<=write ? 32'b0:{16'b0,(lane[0] ? cache_q[31:16]:cache_q[15:0])};state<=RETURN;
                    if(rerror) fault<=1;
                    if(!write && !rerror && !discard_returns && !fill_cancel) begin
                        if(fill_way) begin tags1[fill_index]<=fill_tag;valid1[fill_index]<=1;end
                        else begin tags[fill_index]<=fill_tag;valid[fill_index]<=1;end
                        victim[fill_index]<=!fill_way;
                    end
                end
                HIT_WAIT:begin read_data<={16'b0,(lane[0] ? cache_q[31:16]:cache_q[15:0])};state<=RETURN;end
                RETURN:if(core_ce || discard_returns || fill_cancel) state<=IDLE;
                default:state<=IDLE;
            endcase
            // Guest reset/reload invalidation wins even over a returning fill.
            if(discard_returns) begin valid<=0;valid1<=0;end
            if(discard_returns && state!=IDLE) fill_cancel<=1;
        end
    end
endmodule
