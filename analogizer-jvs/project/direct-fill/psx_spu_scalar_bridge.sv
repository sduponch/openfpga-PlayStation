// SPDX-License-Identifier: MIT
module psx_spu_scalar_bridge (
    input wire clk,rst,req_valid,req_write,
    output wire req_ready,input wire [24:0] req_addr,
    input wire [3:0] req_halfwords,input wire [127:0] req_wdata,
    input wire [15:0] req_byte_en,
    output wire rsp_valid,input wire rsp_ready,
    output wire [127:0] rsp_rdata,output reg rsp_error,
    output wire mem_valid,input wire mem_ready,output wire mem_write,
    output wire [23:0] mem_addr,output wire [31:0] mem_wdata,
    output wire [3:0] mem_byte_en,input wire mem_rvalid,
    input wire [31:0] mem_rdata,
    output wire fill_valid,output wire [1:0] fill_word,
    output wire [31:0] fill_data
);
    localparam IDLE=0,READ=1,WRITE=2,RESPONSE=3;
    reg [1:0] state;
    reg [23:0] base;
    reg offset;
    reg [15:0] data;
    reg [1:0] mask;
    reg [2:0] issued,received;
    wire invalid=req_write ? req_halfwords!=1 : req_halfwords!=8 || req_addr[2:0]!=0;
    assign req_ready=!rst && state==IDLE;
    assign rsp_valid=!rst && state==RESPONSE;
    assign rsp_rdata=0;
    assign mem_valid=!rst && (state==WRITE || state==READ && issued<4);
    assign mem_write=state==WRITE;
    // Packet addresses count halfwords; native addresses count 32-bit words.
    assign mem_addr=base+(state==READ ? {21'b0,issued}:24'b0);
    assign mem_wdata=offset ? {data,16'b0}:{16'b0,data};
    assign mem_byte_en=offset ? {mask,2'b0}:{2'b0,mask};
    assign fill_valid=!rst && state==READ && mem_rvalid;
    assign fill_word=received[1:0];
    assign fill_data=mem_rdata;
    always @(posedge clk) begin
        if(rst) begin
            state<=IDLE;base<=0;offset<=0;data<=0;mask<=0;
            issued<=0;received<=0;rsp_error<=0;
        end else case(state)
            IDLE:if(req_valid) begin
                base<=req_addr[24:1];offset<=req_addr[0];
                data<=req_wdata[15:0];mask<=req_byte_en[1:0];
                issued<=0;received<=0;rsp_error<=invalid;
                state<=invalid ? RESPONSE:req_write ? WRITE:READ;
            end
            READ:begin
                if(mem_valid && mem_ready) issued<=issued+1'b1;
                if(mem_rvalid) begin
                    received<=received+1'b1;
                    if(received==3) state<=RESPONSE;
                end
            end
            WRITE:if(mem_ready) state<=RESPONSE;
            RESPONSE:if(rsp_ready) state<=IDLE;
        endcase
    end
    // synthesis translate_off
    always @(posedge clk) if(!rst && mem_rvalid &&
        (state!=READ || received>=4 || received>=issued+{2'b0,mem_valid && mem_ready}))
        $fatal(1,"Scalar stream unexpected native read return");
    // synthesis translate_on
endmodule
