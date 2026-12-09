// SPDX-License-Identifier: MIT
//
// JVS on the Analogizer SNAC port (sduponch/jvs: soft/ jvs_host + jvs_host_seq) for the PlayStation core:
// the arcade cabinet's two players become PlayStation pads 1 and 2.
//
// Selected with "Analogizer SNAC" = JVS (0x5000007C value 4). The JVS SNAC adapter
// uses the Analogizer's configuration A pins (adapter switch on A):
//   TX  bank1[6] (where PSX ATT1 is)   DIR bank1[7] (ATT2), out
//   RX  bank0[7] (PSX DAT)             SENSE bank0[5] (PSX IRQ10), in
// psx_analogizer drives bank1[7:6] from tx / dir while jvs_on.
//
// Buttons come out in the Pocket key layout (cont_key[15:0]), ORed with the Pocket's
// own controllers in core_top, so every pad setting of the core still applies:
//   D-pad = D-pad, Start = Start, Service = Select
//   top row    push 1 Square, push 2 Triangle, push 3 R1, push 7 L1
//   bottom row push 4 Cross,  push 5 Circle,   push 6 R2, push 8 L2
// (the PlayStation arcade layout: Square Triangle R1 over Cross Circle R2).
//
// No profile, no analog, no coin, no output: jvs_ctrl (~1,500 ALMs) does not fit next to the PSX (98 % of the ALMs).
`default_nettype none
module psx_jvs #(
    parameter MASTER_CLK_FREQ = 33_868_800   // clk1x
) (
    input  wire        clk,         // clk1x
    input  wire        jvs_on,      // level in clk
    input  wire        rx,          // cartridge pins, asynchronous
    input  wire        sense,
    output wire        tx,
    output wire        dir,
    output wire [15:0] p1_keys,   // Pocket key layout, clk (jvs_host_seq's registers, rewired)
    output wire [15:0] p2_keys
);
    // jvs_host frames the bytes, jvs_host_seq runs the init and the polls (no CPU here for jvs_soft): the
    // two players' switches only. The host resynchronizes RX and SENSE itself.
    wire        sel_wr, sel_rd, ans_stb, ans_good, ms_tick;
    wire [3:0]  a;
    wire [31:0] wd, rd;
    wire [6:0]  ans_k;
    wire [7:0]  ans_d;
    wire [15:0] sw1, sw2;
    wire        host_tx, host_dir;
    jvs_host #(.CLK_HZ(MASTER_CLK_FREQ), .ERRORS(0)) host (.clk(clk), .rst(!jvs_on), .sel_wr(sel_wr), .sel_rd(sel_rd),
        .a(a), .wd(wd), .rd(rd), .own(jvs_on), .en(), .tx(host_tx), .dir(host_dir), .rx(rx), .sense(sense), .div(11'd0),
        .ans_stb(ans_stb), .ans_k(ans_k), .ans_d(ans_d), .ans_good(ans_good), .ms_tick(ms_tick));
    jvs_host_seq #(.CLK_HZ(MASTER_CLK_FREQ)) seq (.clk(clk), .rst(1'b0), .enable(jvs_on),
        .sel_wr(sel_wr), .sel_rd(sel_rd), .a(a), .wd(wd), .rd(rd),
        .ans_stb(ans_stb), .ans_k(ans_k), .ans_d(ans_d), .ans_good(ans_good), .ms_tick(ms_tick), .p1(sw1), .p2(sw2), .online());
    // Idle: TX high (UART idle), DIR low (receive)
    assign tx  = jvs_on ? host_tx : 1'b1;
    assign dir = jvs_on & host_dir;

    // JVS switches (Pocket layout from jvs_ctrl): [3:0] up down left right, [4..11] push 1..8,
    // [14] service, [15] start. Pocket keys: [4] Circle, [5] Cross, [6] Triangle, [7] Square,
    // [8] L1, [9] R1, [10] L2, [11] R2, [14] Select, [15] Start.
    function automatic [15:0] pocket_keys(input [15:0] s);
        pocket_keys = 16'd0;
        pocket_keys[3:0] = s[3:0];
        pocket_keys[7]  = s[4];    // push 1 Square
        pocket_keys[6]  = s[5];    // push 2 Triangle
        pocket_keys[9]  = s[6];    // push 3 R1
        pocket_keys[5]  = s[7];    // push 4 Cross
        pocket_keys[4]  = s[8];    // push 5 Circle
        pocket_keys[11] = s[9];    // push 6 R2
        pocket_keys[8]  = s[10];   // push 7 L1
        pocket_keys[10] = s[11];   // push 8 L2
        pocket_keys[14] = s[14];   // service Select
        pocket_keys[15] = s[15];   // start
    endfunction
    // (jvs_host_seq clears its switches while jvs_on is low)
    assign p1_keys = pocket_keys(sw1);
    assign p2_keys = pocket_keys(sw2);
endmodule
`default_nettype wire
