// ram-face: prepare_ram_face.controller_text
// SPDX-License-Identifier: MIT
// Copyright (c) 2026 PSX Pocket contributors
//
// SDRAM controller for the Pocket PSX core, written from a behavioural
// specification of the port contract the MiSTer PSX core expects (same ports
// as MiSTer's sdram.sv, so it is a drop-in for psx_native_memory). The old
// controller is GPL-3.0-or-later and cannot share a bitstream with the
// GPL-2.0-only GTE.
//
// One access at a time on a single 16-bit SDR chip (AS4C32M16 class: 4 banks,
// 8192 rows, 1024 columns), CAS latency 2 or 3 (CAS_LATENCY), burst 2, single-location writes,
// clocked by clk3x (clk) with the chip clock inverted. Requests arrive from
// clk1x (clk_base) registers as one-clk1x pulses; ready/data for clk1x
// consumers are presented so they appear at the first clk1x edge after the
// event and last exactly one clk1x cycle.
//
// Byte address map: [9:1] column A8..A0, [25] column A9, [22:10] row,
// [24:23] bank, [26] chip (only with CS_TIED_LOW=0).
//
// Every access opens one row and closes it with auto-precharge on its last
// READ/WRITE, so nothing ever touches a precharging bank. After an access the
// next ACTIVE/REFRESH waits: 12 clk after a single read, 13 after a 4-word
// read, 4 after the last WRITE, 9 after a REFRESH (tRFC 80 ns).
`default_nettype none
module psx_sdram_ctrl #(
    parameter CS_TIED_LOW = 1,   // one chip: nCS held low, address bit 26 unused
    parameter integer POWERUP_CYCLES = 20480,   // >= 200 us at 101.6 MHz
    parameter integer REFRESH_CYCLES = 780,     // 8192 per 64 ms
    parameter integer CHAIN_LIMIT = 32,         // dmafifo words per row opening
    // CAS latency: 2 (as built so far) or 3. The AS4C32M16MSA-6 datasheet
    // allows CL2 only at tCK >= 12 ns; at 101.6 MHz (9.84 ns) it needs CL3.
    // CL3 delays every read beat by one clk, the same capture window, one
    // clk later (the read tags pass through one extra stage). That clk moves
    // read completion past a clk1x hand-off edge: reads, cache fills, DMA and
    // ch3 reads each take one clk1x (29.5 ns) longer; writes do not.
    parameter integer CAS_LATENCY = 2,
    // SPU_FIRST: a pending ch3 (SPU RAM) request is served right after
    // refresh, ahead of the DMA FIFO, ch1 and ch2, and ends a DMA FIFO write
    // chain. The SPU has a hard 768-clk1x sample deadline and waits for each
    // access; served last, a DMA burst or CPU traffic can starve it (audio
    // underflow seen on hardware, WipEout CD music). SPU RAM shares no
    // addresses with main RAM, so no ordering between channels changes.
    parameter integer SPU_FIRST = 0,
    // OPEN_ROW (CL3 only): rows stay open after an access instead of closing
    // with auto-precharge. An access to the open row of its bank issues its
    // READ on the idle edge (no ACTIVE): with CL3 its data then makes the
    // same clk1x edge as a CL2 access. An access to another row of an open
    // bank first precharges it (one clk1x slower than now). Main RAM
    // alternates 1 KB rows between banks 0 and 1 (address bit 10), so two
    // main-RAM rows are open at once; BIOS and SPU RAM still close their
    // rows. A refresh first precharges all banks.
    parameter integer OPEN_ROW = 0
) (
    input  wire         init,
    input  wire         clk,
    input  wire         clk_base,
    input  wire         SDRAM_EN,
    inout  wire [15:0]  SDRAM_DQ,
    output wire [12:0]  SDRAM_A,
    output wire         SDRAM_DQML,
    output wire         SDRAM_DQMH,
    output wire [1:0]   SDRAM_BA,
    output wire         SDRAM_nCS,
    output wire         SDRAM_nWE,
    output wire         SDRAM_nRAS,
    output wire         SDRAM_nCAS,
    output wire         SDRAM_CKE,
    output wire         SDRAM_CLK,
    input  wire         refreshForce,
    output reg          ram_idle = 0,
    input  wire [26:0]  ch1_addr,
    input  wire         ch1_hint_req,   // ram-read-hint
    input  wire [26:0]  ch1_hint_addr,
    input  wire [76:0]  ch1_hint_x,     // hint-rowsel: sel(76:75) C M R, ch1_hint_addr = the selected one
    output reg  [127:0] ch1_dout = 0,
    output wire [31:0]  ch1_dout32,
    input  wire [15:0]  ch1_din,
    input  wire         ch1_req,
    input  wire         ch1_rnw,
    input  wire         ch1_dma,
    input  wire [1:0]   ch1_cntDMA,
    input  wire         ch1_cache,
    output wire         ch1_ready,
    output reg  [3:0]   cache_wr = 0,
    output reg  [31:0]  cache_data = 0,
    output reg  [7:0]   cache_addr = 0,
    output reg          dma_wr = 0,
    output reg          dma_reqprocessed = 0,
    output reg  [31:0]  dma_data = 0,
    input  wire [26:0]  ch2_addr,
    output reg  [31:0]  ch2_dout = 0,
    input  wire [31:0]  ch2_din,
    input  wire         ch2_req,
    input  wire         ch2_rnw,
    input  wire [3:0]   ch2_be,
    output reg          ch2_ready = 0,
    input  wire [26:0]  ch3_addr,
    output reg  [31:0]  ch3_dout = 0,
    input  wire [31:0]  ch3_din,
    input  wire         ch3_req,
    input  wire         ch3_rnw,
    input  wire [3:0]   ch3_be,
    output wire         ch3_ready,
    input  wire [26:0]  dmafifo_adr,
    input  wire [31:0]  dmafifo_data,
    input  wire         dmafifo_empty,
    output reg          dmafifo_read = 0
);
    // ---------------------------------------------------------------- pins
    localparam [2:0] C_NOP = 3'b111, C_ACT = 3'b011, C_READ = 3'b101, C_WRITE = 3'b100,
                     C_PRE = 3'b010, C_REF = 3'b001, C_MRS = 3'b000;
    (* useioff = 1 *) reg [2:0]  cmd = C_NOP;
    (* useioff = 1 *) reg [12:0] a = 0;
    (* useioff = 1 *) reg [1:0]  ba = 0;
    (* useioff = 1 *) reg [1:0]  dqm = 0;
    (* useioff = 1 *) reg        ncs = 0;
    (* useioff = 1 *) reg [15:0] dq_out = 0;
    (* useioff = 1 *) reg        dq_oe = 0;
    (* useioff = 1 *) reg [15:0] dq_in = 0;

    assign {SDRAM_nRAS, SDRAM_nCAS, SDRAM_nWE} = SDRAM_EN ? cmd : 3'bzzz;
    assign SDRAM_A = SDRAM_EN ? a : 13'bz;
    assign SDRAM_BA = SDRAM_EN ? ba : 2'bz;
    assign {SDRAM_DQMH, SDRAM_DQML} = SDRAM_EN ? dqm : 2'bzz;
    assign SDRAM_nCS = SDRAM_EN ? (CS_TIED_LOW ? 1'b0 : ncs) : 1'bz;
    assign SDRAM_DQ = (SDRAM_EN && dq_oe) ? dq_out : 16'bz;
    assign SDRAM_CKE = 1'b1;

    // Chip clock = inverted clk from a DDR output cell.
    altddio_out #(
        .extend_oe_disable("OFF"), .intended_device_family("Cyclone V"), .invert_output("OFF"),
        .lpm_hint("UNUSED"), .lpm_type("altddio_out"), .oe_reg("UNREGISTERED"),
        .power_up_high("OFF"), .width(1)
    ) clock_out (
        .datain_h(1'b0), .datain_l(1'b1), .outclock(clk), .dataout(SDRAM_CLK),
        .aclr(1'b0), .aset(1'b0), .oe(SDRAM_EN), .outclocken(1'b1), .sclr(1'b0), .sset(1'b0));

    always @(posedge clk) dq_in <= SDRAM_DQ;

    // ------------------------------------------------------- clk1x phase
    // base_toggle flips on every clk1x edge. At a clk edge, after_base is
    // high when the previous clk edge was a clk1x edge; before_base is high
    // one edge later, i.e. right before the next clk1x edge. Outputs read by
    // clk1x logic change only on before_base edges, so each lasts exactly one
    // clk1x cycle and is seen at the next clk1x edge.
    reg base_toggle = 0, base_seen = 0, before_base = 0;
    always @(posedge clk_base) base_toggle <= ~base_toggle;
    wire after_base = base_toggle ^ base_seen;

    // ------------------------------------------------------------ requests
    reg pend1 = 0, pend2 = 0, pend3 = 0, pend3_new = 0;
    // With CL3 a clk1x request starts one clk after its capture on the
    // after_base edge (pend1/pend2), so no clk1x request line reaches the pin
    // registers in one clk (clk3x timing). Its data still makes the same
    // before_base edge: the bench's CL3 minimum latencies are unchanged and
    // the means move by under 0.1 clk1x. With CL2 that clk would cost a clk1x
    // cycle, so CL2 keeps starting on the capture edge.
    localparam LATE_START = CAS_LATENCY == 3;
    wire req1 = pend1 || (!LATE_START && after_base && ch1_req);
    wire req2 = pend2 || (!LATE_START && after_base && ch2_req);
    wire req3 = pend3;           // ch3 is taken one clk after capture
    // Row address of the access an idle edge would start, in the same
    // priority. It is put on the pins on every idle edge: with a NOP or
    // REFRESH command the chip ignores the address, so the pin registers
    // need not wait for the refresh and init decisions (clk3x timing).
    // ch1_req / ch2_req select without after_base (CL2): a request still
    // high on a later edge of its clk1x cycle was taken (the controller is
    // busy for at least five edges) or is pending, so on an idle edge it
    // selects the same channel as req1 / req2.
    // With LATE_START (CL3) the controller also works from registered copies
    // of the DMA FIFO head and of a captured ch3 request, so the FIFO's RAM
    // output and the ch3 source mux do not reach the pin registers in one
    // clk either. The head register pops the FIFO itself (one word per two
    // clks at most, ahead of the 4-clk chained write slots).
    reg        head_v = 0;
    reg [26:0] head_adr = 0;
    reg [31:0] head_data = 0;
    reg [26:0] ch3_adr_q = 0;
    reg [12:0] ch3_row_q = 0; // main-4bank: row_of(ch3_adr_q), registered at capture
    reg [26:0] ch12_adr_q = 0;   // sdram-shared-adr: address captured with pend1 or pend2 (never both set)
    wire [26:0] ch1_adr_q = ch12_adr_q, ch2_adr_q = ch12_adr_q;
    reg [31:0] ch3_din_q = 0;
    reg [3:0]  ch3_be_q = 0;
    reg        ch3_rnw_q = 0;
    wire        fifo_v    = LATE_START ? head_v : !dmafifo_empty;
    wire [26:0] fifo_adr  = LATE_START ? head_adr : dmafifo_adr;
    wire [31:0] fifo_data = LATE_START ? head_data : dmafifo_data;
    wire [26:0] ch3_a     = LATE_START ? ch3_adr_q : ch3_addr;
    wire        spu_first = SPU_FIRST != 0 && pend3;
    wire [26:0] ch1_a     = LATE_START ? ch1_adr_q : ch1_addr;
    wire [26:0] ch2_a     = LATE_START ? ch2_adr_q : ch2_addr;
    wire        need_ref;
    wire [1:0]  next_st;
    reg hint_v = 0, hint_precharged = 0;
    reg [26:0] hint_addr = 0;
    wire [26:0] idle_addr = spu_first ? ch3_a : fifo_v ? fifo_adr : (pend1 || (!LATE_START && ch1_req)) ? ch1_a
                          : (pend2 || (!LATE_START && ch2_req)) ? ch2_a : pend3 ? ch3_a : hint_addr; // ram-face

    // ------------------------------------------------------------- refresh
    reg [10:0] ref_timer = REFRESH_CYCLES[10:0];
    reg [3:0]  ref_owed = 0;
    reg        ref_owed_nz = 0;   // sdram-ref-owed: ref_owed is nonzero, set with every ref_owed write
    reg        force_d = 0, force_pend = 0;
    // sdram-early-refresh: at most one prepaid periodic refresh; pending spans the PRECHARGE.
    reg early_credit = 0, early_pending = 0;
    // ref_timer in (0, WINDOW] on the next edge (exact), and the idle test one edge early
    reg early_window = 0, early_quiet_q = 0;
    reg acc_q = 0; reg [1:0] shadow_n = 0; // ref-shadow: clk3x left in the shadow of the last access
    reg        init_q = 1;   // OPEN_ROW: init registered once (clk1x source)
    reg        force_in = 0;   // sdram-force-reg: refreshForce (clk1x register) registered once on clk3x
    wire force_rise = force_in && !force_d;

    // ------------------------------------------------------ init sequence
    reg [14:0] power_wait = 0;
    reg        power_done = 0;   // power_wait reached POWERUP_CYCLES (registered: clk3x timing)
    reg [5:0]  init_step = 0;
    reg        ready = 0;

    // -------------------------------------------------------- access state
    localparam [3:0] OP_IDLE = 0, OP_READ1 = 1, OP_READ4 = 2, OP_WRITE = 3, OP_WRITE1 = 4, OP_REFRESH = 5, OP_PRE = 6;
    // Read result kinds
    localparam [2:0] K_CH1 = 1, K_CH2 = 2, K_CH3 = 3, K_CACHE = 4, K_DMA = 5;
    reg [3:0]  op = OP_IDLE;
    reg [3:0]  step = 0;
    reg [15:0] st_oh = 16'd1;   // sdram-step-onehot: st_oh == 1 << step, written with step
    reg [3:0]  last = 0;                  // step at which op returns to idle
    reg [2:0]  kind = 0;
    reg [26:0] addr = 0;
    reg [31:0] wdata = 0;
    reg [3:0]  wbe = 0;
    reg        from_fifo = 0;
    reg [5:0]  chain = 0;
    // sdram-chain-row: the step-3 chain row compare, taken on the step-2 edge against the
    // head register as it will be after that edge (take_fifo is 0 there).
    reg        chain_row_q = 0;
    wire [14:0] chain_head_row = (!head_v && !dmafifo_empty && !dmafifo_read) ? dmafifo_adr[24:10] : head_adr[24:10];
    // ram-read-hint: a latched CPU load address, never a memory access by itself.
    reg [1:0] hint_st = 0;
    // ref_timer > 3 on the next edge, registered (the reload after 0 is 779)
    reg hint_ref_ok = 0;
    // the hint PRECHARGE condition, decided one edge ahead (out of the pin cone)
    reg hint_go_q = 0;
    // ram-face: tRAS left per kept-open main-RAM bank (ACTIVE sets 4; PRECHARGE needs 0)
    reg [2:0] ras_left0 = 0, ras_left1 = 0, ras_left2 = 0, ras_left3 = 0;
    reg [3:0] ras_rdy = 4'b1111;   // sdram-cmd0: ras_rdy[N] == (ras_leftN == 0) at every clock
    wire ras_ok_all = &ras_rdy;
    task ras_set(input [1:0] b); begin
        if (b == 2'd0) ras_left0 <= 3'd4; else if (b == 2'd1) ras_left1 <= 3'd4; else if (b == 2'd2) ras_left2 <= 3'd4; else ras_left3 <= 3'd4;
        ras_rdy[b] <= 1'b0;   // sdram-cmd0
    end endtask
    function ras_ok(input [1:0] b); ras_ok = ras_rdy[b]; endfunction   // sdram-cmd0
    // a hint lives 6 clk3x (memorymux sends a hinted load within 2 clk1x); a CPU
    // request held for several clk1x re-arms it, and a stale one must not precharge
    reg [2:0] hint_age = 0;
    reg [1:0]  cnt = 0;
    reg        ch3_write = 0;
    wire       busy = op != OP_IDLE;

    wire [12:0] row = row_of(addr);
    wire [1:0]  bank = bank_of(addr);
    function [12:0] column(input [26:0] at, input [8:0] add, input autopre);
        reg [8:0] low;
        begin
            low = at[9:1] + add;
            column = {2'b00, autopre && !keep_open(at), at[25], low};
        end
    endfunction
    // OPEN_ROW address map: bank = {[24], [10]}, row = {[23], [22:11]}, so
    // main RAM alternates 1 KB rows between banks 0 and 1 (BIOS shares those
    // banks in other rows; SPU RAM uses banks 2 and 3). Plain bit selects:
    // no logic in front of the bank and row pin registers.
    // main-4bank: main RAM over four banks; SPU rows {0,1,..} in banks 2/3, BIOS rows {1,..} in banks 0/1
    function [1:0] bank_of(input [26:0] at);
        bank_of = OPEN_ROW == 0 ? at[24:23] : at[24] ? {1'b1, at[10]} : at[23] ? {1'b0, at[10]} : {at[11], at[10]};
    endfunction
    function [12:0] row_of(input [26:0] at);
        row_of = OPEN_ROW == 0 ? at[22:10] : at[24] ? {2'b01, at[21:11]} : at[23] ? {1'b1, at[22:11]} : {2'b00, at[22:12]};
    endfunction
    // Only main RAM keeps rows open. BIOS runs from the I-cache, and SPU
    // reads jump between voices, so an open row there would mostly cost a
    // PRECHARGE first.
    function keep_open(input [26:0] at);
        keep_open = OPEN_ROW != 0 && at[24:23] == 2'd0;
    endfunction

    // Open main-RAM rows (OPEN_ROW; entry = address bit 10: bank 0 or 1) and
    // the registered row state of each waiting access: ST_EMPTY bank closed,
    // ST_HIT its row is open, ST_MISS another row is (or may be) open. The
    // state is computed one edge ahead from registered addresses (ch1: from
    // the request at its capture edge); the table only changes while an
    // access runs, so it is current on every idle edge. CPU reads (ch1) and
    // writes (ch2) compare rows; DMA FIFO and ch3 accesses to an open bank
    // simply precharge it first.
    // main-4bank: main-RAM row (11 bits) for the open-row table, and the per-bank tRAS counter set
    function [10:0] mb_row_of(input [26:0] at); mb_row_of = at[22:12]; endfunction
    integer i;
    localparam [1:0] ST_EMPTY = 0, ST_HIT = 1, ST_MISS = 2;
    reg [3:0]  open_v = 0; // main-4bank: one entry per bank
    reg [10:0] open_row [0:3];
    initial begin open_row[0] = 0; open_row[1] = 0; open_row[2] = 0; open_row[3] = 0; end
    function [1:0] row_state(input [26:0] at);
        row_state = !open_v[bank_of(at)] ? ST_EMPTY
                  : keep_open(at) && open_row[bank_of(at)] == mb_row_of(at) ? ST_HIT : ST_MISS;
    endfunction
    function [1:0] bank_state(input [26:0] at);
        bank_state = open_v[bank_of(at)] ? ST_MISS : ST_EMPTY;
    endfunction
    reg [1:0] st1 = 0, st2 = 0, st3 = 0, stf = 0;
    // OPEN_ROW: a forced refresh waits one edge in force_pend, so the clk1x
    // refreshForce input does not reach the pin registers' decisions.
    wire early_quiet_c = OPEN_ROW != 0 && // sdram-early-refresh
        ready && !init_q && op == OP_IDLE && !early_credit && !early_pending &&
        !ref_owed_nz && !force_pend && !force_rise && early_window &&
        !req1 && !req2 && !req3 && !pend3_new && !fifo_v && !spu_first &&
        dmafifo_empty && !dmafifo_read && !hint_v && !ch1_hint_req && shadow_n != 0 ; // ram-face, ref-shadow
    // registered: decided on the edge before; a request that became pending in
    // between waits for this refresh as it would for a due one
    wire early_quiet = early_quiet_q; // idle-quiet: read only in the idle branch, where op == OP_IDLE
    assign need_ref = ref_owed_nz || force_pend || (OPEN_ROW == 0 && force_rise) || early_pending || early_quiet;
    // row state of the access an idle edge would start (idle_addr's priority)
    assign next_st = spu_first ? st3 : fifo_v ? stf : pend1 ? st1 : pend2 ? st2 : pend3 ? st3 : ST_EMPTY;
    // OPEN_ROW: the idle edge's open-row READ (ch1 read, row already open)
    // from registered state only. With ch1 chosen the row state is st1, so
    // a HIT never takes the precharge branch; deciding the column address
    // here keeps that branch's compare out of the a[] pin-register path
    // (clk3x timing). Same pins and commands as deciding it in the branch.
    wire open_hit1 = OPEN_ROW != 0 && !need_ref && !spu_first && !fifo_v && req1
                     && st1 == ST_HIT && ch1_rnw;
    // sdram-idle-paths: the idle edge's a[] value as one priority mux; open_hit1 is its ch1 input's
    // pend1-free hit1 (no flag reaches a[] through the open_hit1 AND).
    wire hit1 = OPEN_ROW != 0 && st1 == ST_HIT && ch1_rnw; // ram-face: need_ref left out (a[] only)
    wire pre_cond = OPEN_ROW != 0 && (need_ref ? open_v != 0 : next_st == ST_MISS); // ram-face
    // Decode each possible idle bank before the request priority mux. Its
    // one-hot result clears the row-valid bit on the PRE command edge.
    function [3:0] bank_mask(input [26:0] at);
        bank_mask = 4'b0001 << bank_of(at);
    endfunction
    wire [3:0] pre_bank_mask =
        spu_first ? bank_mask(ch3_a) : fifo_v ? bank_mask(fifo_adr)
        : (pend1 || (!LATE_START && ch1_req)) ? bank_mask(ch1_a)
        : (pend2 || (!LATE_START && ch2_req)) ? bank_mask(ch2_a)
        : pend3 ? bank_mask(ch3_a) : bank_mask(hint_addr);
    // OPEN_ROW keeps only main-RAM banks. Decode the possible banks before
    // choosing which request takes the idle edge.
    function [3:0] keep_bank_mask(input [26:0] at);
        keep_bank_mask = keep_open(at) ? (4'b0001 << at[11:10]) : 4'b0000;
    endfunction
    wire [3:0] activate_bank_mask =
        spu_first ? keep_bank_mask(ch3_a) : fifo_v ? keep_bank_mask(fifo_adr)
        : req1 ? keep_bank_mask(ch1_a) : req2 ? keep_bank_mask(ch2_a)
        : req3 ? keep_bank_mask(ch3_a) : 4'b0000;
    wire idle_nothing = !spu_first && !fifo_v && !pend1 && !pend2 && !pend3;
    wire [3:0] ras_ready = ras_rdy;   // sdram-cmd0
    // Decide the local row and tRAS conditions before selecting the request.
    wire pre_ch1 = st1 == ST_MISS && ras_ready[bank_of(ch1_a)];
    wire pre_ch2 = st2 == ST_MISS && ras_ready[bank_of(ch2_a)];
    wire pre_ch3 = st3 == ST_MISS && ras_ready[bank_of(ch3_a)];
    wire pre_fifo = stf == ST_MISS && ras_ready[bank_of(fifo_adr)];
    wire pre_refresh = open_v != 0 && ras_ok_all;
    wire pre_hint = hint_v && !hint_precharged && hint_st == ST_MISS && hint_addr[26:21] == 0 &&
                    ras_ready[bank_of(hint_addr)] && !pend3_new && dmafifo_empty && !dmafifo_read && hint_ref_ok;
    wire hint_pre = OPEN_ROW != 0 && idle_nothing && !need_ref && pre_hint;

    // Keep the request grants separate from their bank timing comparisons.
    // The lowest priority request can still drive nWE on this same edge.
    wire pre_sel_fifo = !spu_first && fifo_v;
    wire pre_sel_ch1 = !spu_first && !fifo_v && pend1;
    wire pre_sel_ch2 = !spu_first && !fifo_v && !pend1 && pend2;
    wire pre_sel_ch3 = spu_first || (!fifo_v && !pend1 && !pend2 && pend3);
    // sdram-cmd0: pre_pin with fifo_v fixed to 1 and to 0 (separate cells), picked by fifo_v last
    (* keep = 1 *) wire pre_pin_f1 = OPEN_ROW != 0 &&
                   ((!need_ref &&    // sdram-ref-pin: the refresh term is ORed last
                    ((!spu_first && pre_fifo) || (spu_first && pre_ch3))));
    // sdram-hint-empty: pre_hint without its dmafifo_empty term (pre_hint == dmafifo_empty && pre_hint_ne)
    wire pre_hint_ne = hint_v && !hint_precharged && hint_st == ST_MISS && hint_addr[26:21] == 0 &&
                       ras_ready[bank_of(hint_addr)] && !pend3_new && !dmafifo_read && hint_ref_ok;
    (* keep = 1 *) wire pre_pin_f0e1 = OPEN_ROW != 0 &&
                   ((!need_ref &&    // sdram-ref-pin: the refresh term is ORed last
                    ((!spu_first && pend1 && pre_ch1) ||
                     (!spu_first && !pend1 && pend2 && pre_ch2) ||
                     ((spu_first || (!pend1 && !pend2 && pend3)) && pre_ch3) ||
                     (!spu_first && !pend1 && !pend2 && !pend3 && pre_hint_ne))));
    (* keep = 1 *) wire pre_pin_f0e0 = OPEN_ROW != 0 &&
                   ((!need_ref &&    // sdram-ref-pin: the refresh term is ORed last
                    ((!spu_first && pend1 && pre_ch1) ||
                     (!spu_first && !pend1 && pend2 && pre_ch2) ||
                     ((spu_first || (!pend1 && !pend2 && pend3)) && pre_ch3))));
    wire pre_pin_f0 = dmafifo_empty ? pre_pin_f0e1 : pre_pin_f0e0;
    (* keep = 1 *) wire pre_ref_pin = OPEN_ROW != 0 && need_ref && pre_refresh;   // sdram-ref-pin
    wire pre_pin = pre_ref_pin || (fifo_v ? pre_pin_f1 : pre_pin_f0);
    wire [12:0] ch3_row   = LATE_START ? ch3_row_q : row_of(ch3_addr); // main-4bank
    wire [12:0] idle_a = spu_first ? ch3_row : fifo_v ? row_of(fifo_adr)
                       : (pend1 || (!LATE_START && ch1_req)) ? (hit1 ? column(ch1_a, 9'd0, 1'b0) : row_of(ch1_a))
                       : (pend2 || (!LATE_START && ch2_req)) ? row_of(ch2_a) : pend3 ? ch3_row : row_of(hint_addr); // ram-face, main-4bank
    // sdram-a10-split v2 (area-062): need_ref selects last; below it the request flags pick a kept per-source bit
    wire [12:0] a10_ch1_a = hit1 ? column(ch1_a, 9'd0, 1'b0) : row_of(ch1_a);
    wire [12:0] a10_fifo_a = row_of(fifo_adr);
    wire [12:0] a10_ch2_a = row_of(ch2_a);
    wire [12:0] a10_hint_a = row_of(hint_addr);
    wire a10_none = (hint_st == ST_MISS) ? 1'b0 : a10_hint_a[10];   // idle_nothing: next_st is ST_EMPTY
    (* keep = 1 *) wire a10_m3 = (OPEN_ROW != 0 && st3 == ST_MISS) ? 1'b0 : ch3_row[10];
    (* keep = 1 *) wire a10_mf = (OPEN_ROW != 0 && stf == ST_MISS) ? 1'b0 : a10_fifo_a[10];
    (* keep = 1 *) wire a10_m1 = (OPEN_ROW != 0 && st1 == ST_MISS) ? 1'b0 : a10_ch1_a[10];
    (* keep = 1 *) wire a10_m2 = (OPEN_ROW != 0 && st2 == ST_MISS) ? 1'b0 : a10_ch2_a[10];
    wire a10_nr0 = spu_first ? a10_m3 : fifo_v ? a10_mf : pend1 ? a10_m1 : pend2 ? a10_m2 : pend3 ? a10_m3 : a10_none;
    wire a10_nr1b = spu_first ? ch3_row[10] : fifo_v ? a10_fifo_a[10] : pend1 ? a10_ch1_a[10] : pend2 ? a10_ch2_a[10] : pend3 ? ch3_row[10] : a10_none;
    (* keep = 1 *) wire a10_nr1 = (OPEN_ROW != 0 && open_v != 0) ? 1'b1 : a10_nr1b;
    wire a10_idle = need_ref ? a10_nr1 : a10_nr0;

    // synthesis translate_off
    initial if (OPEN_ROW != 0 && CAS_LATENCY != 3) $error("psx_sdram_ctrl: OPEN_ROW needs CAS_LATENCY 3 (registered request path)");
    // synthesis translate_on

    // Read capture pipeline: a READ issued at edge e has beat 0 in dq_in
    // after e+CAS_LATENCY+1 and beat 1 one edge later; the word is complete
    // at edge e+CAS_LATENCY+3. For CL3 the tags wait one edge in q_*.
    reg        q_v = 0;
    reg [2:0]  q_kind = 0;
    reg [1:0]  q_index = 0, q_first = 0, q_cnt = 0;
    reg [7:0]  q_line = 0;
    reg [4:0]  rd_v = 0;
    // The tags become one 5 x 17 shift-tap RAM. Left AUTO, the fitter put it
    // in an MLAB (a whole LAB for 85 bits) once the save-state build filled
    // the M10K (#883/#885), and kept it there with a block free; it was an
    // M10K in the release fits.
    (* ramstyle = "M10K" *) reg [2:0]  rd_kind [0:4];
    (* ramstyle = "M10K" *) reg [1:0]  rd_index [0:4];
    (* ramstyle = "M10K" *) reg [1:0]  rd_first [0:4];
    (* ramstyle = "M10K" *) reg [7:0]  rd_line [0:4];
    (* ramstyle = "M10K" *) reg [1:0]  rd_cnt [0:4];
    reg [15:0] low_half = 0;
    initial for (i = 0; i < 5; i = i + 1) begin
        rd_kind[i] = 0; rd_index[i] = 0; rd_first[i] = 0; rd_line[i] = 0; rd_cnt[i] = 0;
    end
    wire        word_done = rd_v[4];
    wire [31:0] word = {dq_in, low_half};
    wire [2:0]  wk = rd_kind[4];
    wire [1:0]  wj = rd_index[4];

    // clk1x events waiting for the next before_base edge
    reg p_ch1 = 0, p_ch2 = 0, p_ch3 = 0, p_dmarp = 0;
    reg [31:0] ch1_word = 0, ch2_word = 0;
    reg [2:0]  ch3_delay = 0;             // ch3 read ready 4 clk after the data

    // clk1x-facing values, copied into clk1x registers like the core's own
    // memory interface expects; a ch3 write's ready skips that register.
    reg x_ch1_ready = 0, x_ch2_ready = 0, x_dma_reqprocessed = 0, x_dma_wr = 0;
    reg x_ch3_read = 0, x_ch3_write = 0, p_ch3w = 0, ch3_read_ready = 0;
    reg [31:0] x_ch2_dout = 0, x_dma_data = 0;
    // ram-miss-return: set by the PRECHARGE of a ch1 uncached read row conflict.
    reg miss_read_return = 0;
    reg ch1_ready_q = 0;
    reg [31:0] ch1_publish_word = 0;
    // CPU-facing copy of x_ch1_ready: own register, short route into the CPU (K #1446)
    (* preserve *) reg x_ch1_ready_cpu = 0;
    assign ch1_ready = miss_read_return ? x_ch1_ready_cpu : ch1_ready_q;
    assign ch1_dout32 = ch1_publish_word;
    always @(posedge clk_base) begin
        ch1_ready_q <= x_ch1_ready && !miss_read_return;
        ch2_ready <= x_ch2_ready; ch2_dout <= x_ch2_dout;
        dma_reqprocessed <= x_dma_reqprocessed; dma_wr <= x_dma_wr; dma_data <= x_dma_data;
        ch3_read_ready <= x_ch3_read;
    end
    assign ch3_ready = ch3_read_ready || x_ch3_write;

    // DMA words for the clk1x stream
    // At most a READ4's words wait here (they drain one per clk1x), so the
    // ring never holds eight and a write never hits the word being read:
    // no read-during-write pass-through logic (simulation checks it).
    (* ramstyle = "M10K, no_rw_check" *) reg [31:0] dma_q [0:7];
    // Native queue trial: pointer changes on the rising edge. Read the
    // same address on the intervening falling edge for the original rising
    // consumer. Empty-queue bypass and every write remain unchanged.
    reg [31:0] dma_q_head = 0;
    reg [2:0]  dma_w = 0, dma_r = 0;
    always @(negedge clk) dma_q_head <= dma_q[dma_r];
    reg [3:0]  dma_n = 0;
    initial for (i = 0; i < 8; i = i + 1) dma_q[i] = 0;

    // Same-edge views of events raised by the read pipeline
    wire ev_ch1_word  = word_done && (wk == K_CH1 || (wk == K_CACHE && wj == 0));
    // A cache fill is ready once its second word is in the cache RAM.
    reg last_ch1_ram_read = 0;
    reg cache_early_slot = 0;
    reg  cache_second = 0;
    wire first_slot_ready = word_done && wk == K_CACHE && wj == 0 &&
                            rd_first[4] == 0 && cache_early_slot;
    wire ev_ch1_ready = (word_done && wk == K_CH1) || first_slot_ready || cache_second;
    wire ev_ch2       = word_done && wk == K_CH2;
    wire ev_dma_word  = word_done && wk == K_DMA && wj <= rd_cnt[4];
    wire ev_ch3       = ch3_delay == 1;
    // ram-miss-return: one bank holds the public word. A normal read loads it on the
    // clk3x edge of the old clk_base copy (ch1_word holds the word by then),
    // a row-conflict read on before_base.
    always @(posedge clk) if (SDRAM_EN) begin
        if (!after_base && !before_base && x_ch1_ready)
            ch1_publish_word <= ch1_word;
        if (before_base && miss_read_return && (p_ch1 || ev_ch1_ready) && !(OPEN_ROW != 0 ? init_q : init))
            ch1_publish_word <= ev_ch1_word ? word : ch1_word;
    end

    always @(posedge clk) begin
        reg took1, took2, start_ch1w, start_ch2, start_dmarp, start_ch3w, take_fifo;
        reg [3:0] chosen;
        reg [1:0] sel_st;
        reg [2:0] sel_kind;
        reg ld_a, ld_w; reg [1:0] ld_src; // area061-sdram-wsel
        took1 = 0; took2 = 0; start_ch1w = 0; start_ch2 = 0; start_dmarp = 0; start_ch3w = 0; take_fifo = 0;
        chosen = OP_IDLE; sel_st = ST_EMPTY; sel_kind = 0;
        ld_a = 0; ld_w = 0; ld_src = 2'd0;
        if (SDRAM_EN) begin
            base_seen <= base_toggle;
            before_base <= after_base;
            force_in <= refreshForce;
            force_d <= force_in;
            init_q <= init;
            if (force_rise) force_pend <= 1;

            // ch3 requests become eligible one clk after capture.
            if (after_base && ch3_req) begin
                pend3_new <= 1;
                ch3_adr_q <= ch3_addr; ch3_din_q <= ch3_din; ch3_be_q <= ch3_be; ch3_rnw_q <= ch3_rnw;
                ch3_row_q <= row_of(ch3_addr); // main-4bank
            end
            if (pend3_new) begin pend3 <= 1; pend3_new <= 0; end

            ras_rdy[0] <= ras_left0 <= 3'd1;   // sdram-cmd0 (a set below wins)
            if (ras_left0 != 0) ras_left0 <= ras_left0 - 1'b1; // ram-face
            ras_rdy[1] <= ras_left1 <= 3'd1;   // sdram-cmd0 (a set below wins)
            if (ras_left1 != 0) ras_left1 <= ras_left1 - 1'b1;
            ras_rdy[2] <= ras_left2 <= 3'd1;   // sdram-cmd0 (a set below wins)
            if (ras_left2 != 0) ras_left2 <= ras_left2 - 1'b1;
            ras_rdy[3] <= ras_left3 <= 3'd1;   // sdram-cmd0 (a set below wins)
            if (ras_left3 != 0) ras_left3 <= ras_left3 - 1'b1;
            // Refresh interval
            early_window <= ref_timer >= 2 && ref_timer <= 390; // sdram-early-refresh, ref-shadow: wider
            acc_q <= busy && op != OP_REFRESH && op != OP_PRE; // ref-shadow
            if (acc_q && !busy) shadow_n <= 2'd3; else if (shadow_n != 0) shadow_n <= shadow_n - 1'b1; // ref-shadow
            early_quiet_q <= early_quiet_c;
            if (ref_timer == 0) begin
                ref_timer <= REFRESH_CYCLES[10:0] - 1'b1;
                if (early_credit) early_credit <= 0;
                else if (ref_owed != 4'd8) begin ref_owed <= ref_owed + 1'b1; ref_owed_nz <= 1'b1; end
            end else ref_timer <= ref_timer - 1'b1;

            // Defaults for one-cycle pin and strobe outputs
            cmd <= C_NOP;
            dq_oe <= 0;
            dq_out <= st_oh[3] ? wdata[31:16] : wdata[15:0];   // sdram-dq-direct: seen only with dq_oe (write steps)
            dqm <= 2'b00;
            dmafifo_read <= 0;
            cache_wr <= 0;

            // ---------------------------------------------- read results
            rd_v <= {rd_v[3:0], CAS_LATENCY == 3 ? q_v : 1'b0};
            for (i = 4; i > 0; i = i - 1) begin
                rd_kind[i] <= rd_kind[i-1]; rd_index[i] <= rd_index[i-1]; rd_first[i] <= rd_first[i-1];
                rd_line[i] <= rd_line[i-1]; rd_cnt[i] <= rd_cnt[i-1];
            end
            rd_kind[0] <= CAS_LATENCY == 3 ? q_kind : 3'd0;
            if (CAS_LATENCY == 3) begin
                rd_index[0] <= q_index; rd_first[0] <= q_first; rd_line[0] <= q_line; rd_cnt[0] <= q_cnt;
                q_v <= 0;
            end
            if (rd_v[3]) low_half <= dq_in;
            if (ch3_delay != 0) ch3_delay <= ch3_delay - 1'b1;
            cache_second <= word_done && wk == K_CACHE && wj == 1 &&
                            (rd_first[4] != 0 || !cache_early_slot);
            if (word_done) begin
                ch1_dout[wj*32 +: 32] <= word;
                case (wk)
                    K_CH1: ch1_word <= word;
                    K_CH2: ch2_word <= word;
                    K_CH3: begin ch3_dout <= word; ch3_delay <= 4; end
                    K_CACHE: begin
                        if (wj == 0) ch1_word <= word;
                        if ({1'b0, rd_first[4]} + wj <= 3) begin
                            cache_wr <= 4'b0001 << (rd_first[4] + wj);
                            cache_data <= word;
                            cache_addr <= rd_line[4];
                        end
                    end
                    default: ;
                endcase
            end

            // --------------------------------------------------- accesses
            if (OPEN_ROW != 0 ? init_q : init) begin
                ready <= 0; power_wait <= 0; power_done <= 0; init_step <= 0; early_credit <= 0; early_pending <= 0; hint_v <= 0; hint_precharged <= 0; miss_read_return <= 0; // ram-miss-return
                op <= OP_IDLE; rd_v <= 0; q_v <= 0; ch3_delay <= 0; open_v <= 0;
            end else if (!ready) begin
                if (!power_done) begin
                    power_wait <= power_wait + 1'b1;
                    if (power_wait == POWERUP_CYCLES[14:0] - 1'b1) power_done <= 1;
                end else begin
                    init_step <= init_step + 1'b1;
                    case (init_step)
                        0:  begin cmd <= C_PRE; a <= 13'h0400; end            // all banks
                        3:  cmd <= C_REF;
                        13: cmd <= C_REF;
                        23: begin cmd <= C_MRS; a <= CAS_LATENCY == 3 ? 13'h0231 : 13'h0221; ba <= 2'b00; end // BL2, CL2/3, single writes
                        27: begin ready <= 1; ref_timer <= REFRESH_CYCLES[10:0]; ref_owed <= 0; ref_owed_nz <= 1'b0; end
                        default: ;
                    endcase
                end
            end else if (busy) begin
                step <= step + 1'b1; st_oh <= {st_oh[14:0], 1'b0}; // sdram-step-onehot
                ba <= bank;   // sdram-ba-busy: BA is read only with a command; every busy command is a READ / WRITE of this bank
                if (step == last) op <= OP_IDLE;
                case (op)
                    OP_READ1: if (st_oh[2]) begin
                        cmd <= C_READ; a <= column(addr, 9'd0, 1'b1);
                        if (CAS_LATENCY == 3) begin q_v <= 1; q_kind <= kind; q_index <= 0; end
                        else begin rd_v[0] <= 1; rd_kind[0] <= kind; rd_index[0] <= 0; end
                    end
                    OP_READ4: if (st_oh[2] || st_oh[4] || st_oh[6] || st_oh[8]) begin
                        cmd <= C_READ; a <= column(addr, {step[3:1] - 3'd1, 1'b0}, st_oh[8]);
                        if (CAS_LATENCY == 3) begin
                            q_v <= 1; q_kind <= kind; q_index <= step[3:1] - 3'd1;
                            q_first <= addr[3:2]; q_line <= addr[11:4]; q_cnt <= cnt;
                        end else begin
                            rd_v[0] <= 1; rd_kind[0] <= kind; rd_index[0] <= step[3:1] - 3'd1;
                            rd_first[0] <= addr[3:2]; rd_line[0] <= addr[11:4]; rd_cnt[0] <= cnt;
                        end
                    end
                    OP_WRITE1: if (st_oh[2]) begin
                        cmd <= C_WRITE; a <= column(addr, 9'd0, 1'b1);
                        dq_oe <= 1; dqm <= 2'b00;   // sdram-dq-direct: dq_out below
                        start_ch1w = 1;
                    end
                    OP_WRITE: if (st_oh[2]) begin
                        cmd <= C_WRITE; a <= column(addr, 9'd0, 1'b0);
                        chain_row_q <= chain_head_row == addr[24:10]; // sdram-chain-row
                        dq_oe <= 1; dqm <= ~wbe[1:0];   // sdram-dq-direct
                    end else if (st_oh[3]) begin
                        // Second halfword. A waiting FIFO word in the same row
                        // is chained instead of closing the row.
                        cmd <= C_WRITE;
                        dq_oe <= 1; dqm <= ~wbe[3:2];   // sdram-dq-direct
                        if (ch3_write) start_ch3w = 1;
                        if (from_fifo && fifo_v && chain_row_q // sdram-chain-row
                            && chain != CHAIN_LIMIT[5:0] && !ref_owed_nz && !force_pend && !force_rise && !spu_first) begin
                            a <= {2'b00, 1'b0, addr[25], addr[9:2], 1'b1};
                            ld_a = 1; ld_w = 1; ld_src = 2'd0;
                            take_fifo = 1; chain <= chain + 1'b1;
                            step <= 2; st_oh <= 16'd4; op <= OP_WRITE; // sdram-step-onehot
                        end else a <= {2'b00, !keep_open(addr), addr[25], addr[9:2], 1'b1};
                    end
                    default: ;
                endcase
            end else begin
                // Idle: refresh, then dmafifo, ch1, ch2, ch3 (SPU_FIRST: ch3 right after refresh).
                a <= idle_a; ba <= bank_of(idle_addr); ncs <= idle_addr[26];
                if (pre_cond && !pre_pin) begin
                    // The bank was opened less than tRAS ago. Keep the command at NOP.
                end else if (pre_cond) begin
                    // Close the open row(s) first; the access (or refresh) is
                    // chosen again on the idle edge after tRP and then opens
                    // its row as usual.
                    cmd <= C_PRE; a[10] <= need_ref;
                    if (early_quiet) early_pending <= 1;
                    if (!need_ref && !spu_first && !fifo_v && req1 && ch1_rnw && !ch1_dma && !ch1_cache && keep_open(ch1_a))
                        miss_read_return <= 1'b0; // ram-miss-return (ram-face: off)
                    if (need_ref) open_v <= 0; else open_v <= open_v & ~pre_bank_mask;
                    op <= OP_PRE; step <= 1; st_oh <= 16'd2; last <= 1; // sdram-step-onehot
                end else if (need_ref) begin
                    chosen = OP_REFRESH;
                    cmd <= C_REF;
                    early_pending <= 0; // sdram-early-refresh
                    if (force_pend || force_rise) begin
                        // a forced refresh starts a fresh interval when nothing is owed;
                        // it discards a prepaid credit
                        early_credit <= 0;
                        force_pend <= 0;
                        if (!ref_owed_nz) ref_timer <= REFRESH_CYCLES[10:0];
                        else begin ref_owed <= ref_owed - 1'b1 + (ref_timer == 0 && !early_credit); ref_owed_nz <= ref_owed != 4'd1 || (ref_timer == 0 && !early_credit); end
                    end else if (ref_owed_nz) begin
                        ref_owed <= ref_owed - 1'b1 + (ref_timer == 0 && !early_credit && ref_owed != 4'd8);
                        ref_owed_nz <= ref_owed != 4'd1 || (ref_timer == 0 && !early_credit && ref_owed != 4'd8);
                    end else begin
                        // early: a REF on the due tick pays that tick and grants no credit
                        early_credit <= ref_timer != 0;
                        ref_owed <= 0;
                        ref_owed_nz <= 0;
                    end
                    last <= 8;
                end else if (spu_first) begin
                    sel_st = st3;
                    pend3 <= 0;
                    ld_a = 1; ld_w = 1; ld_src = 2'd3;
                    cmd <= C_ACT;
                    if (LATE_START ? ch3_rnw_q : ch3_rnw) begin chosen = OP_READ1; kind <= K_CH3; last <= 11; end
                    else begin chosen = OP_WRITE; from_fifo <= 0; ch3_write <= 1; last <= 6; end
                end else if (fifo_v) begin
                    sel_st = stf;
                    chosen = OP_WRITE;
                    ld_a = 1; ld_w = 1; ld_src = 2'd0;
                    from_fifo <= 1; ch3_write <= 0; chain <= 0; take_fifo = 1; last <= 6;
                    cmd <= C_ACT;
                end else if (req1) begin
                    sel_st = st1; sel_kind = ch1_dma ? K_DMA : ch1_cache ? K_CACHE : K_CH1;
                    took1 = 1; pend1 <= 0;
                    ld_a = 1; ld_src = 2'd1; cnt <= ch1_cntDMA;
                    cmd <= C_ACT;
                    if (!ch1_rnw) begin
                        chosen = OP_WRITE1; ld_w = 1; last <= 5;
                    end else if (ch1_dma) begin
                        chosen = OP_READ4; kind <= K_DMA; last <= 12; start_dmarp = 1;
                    end else if (ch1_cache) begin
                        chosen = OP_READ4; kind <= K_CACHE; last <= 12;
                    end else begin
                        chosen = OP_READ1; kind <= K_CH1; last <= 11;
                    end
                end else if (req2) begin
                    sel_st = st2;
                    took2 = 1; pend2 <= 0;
                    ld_a = 1; ld_w = 1; ld_src = 2'd2;
                    cmd <= C_ACT;
                    if (ch2_rnw) begin chosen = OP_READ1; kind <= K_CH2; last <= 11; end
                    else begin
                        chosen = OP_WRITE; from_fifo <= 0; ch3_write <= 0; last <= 6;
                        start_ch2 = 1;                      // posted write
                    end
                end else if (req3) begin
                    sel_st = st3;
                    pend3 <= 0;
                    ld_a = 1; ld_w = 1; ld_src = 2'd3;
                    cmd <= C_ACT;
                    if (LATE_START ? ch3_rnw_q : ch3_rnw) begin chosen = OP_READ1; kind <= K_CH3; last <= 11; end
                    else begin chosen = OP_WRITE; from_fifo <= 0; ch3_write <= 1; last <= 6; end
                end else if (hint_pre) begin
                    // All real requests win. Only close this bank; the real
                    // request still issues ACTIVE/READ.
                    cmd <= C_PRE; a[10] <= 1'b0; // one bank; ba = bank_of(idle_addr) = the hint's (ram-face)
                    open_v[bank_of(hint_addr)] <= 0;
                    hint_precharged <= 1;
                    op <= OP_PRE; step <= 1; st_oh <= 16'd2; last <= 1; // sdram-step-onehot
                end else if (OPEN_ROW != 0 && hint_v && hint_st == ST_EMPTY && hint_addr[26:21] == 0 &&
                             !pend3_new && dmafifo_empty && !dmafifo_read && hint_ref_ok) begin // ram-face
                    // Open the hinted row; the real read then issues READ as a row hit.
                    cmd <= C_ACT;   // a, ba: idle_a / idle_addr are the hint's when nothing is pending
                    open_v[bank_of(hint_addr)] <= 1;
                    ras_set(bank_of(hint_addr));
                    hint_precharged <= 0;
                    op <= OP_PRE; step <= 1; st_oh <= 16'd2; last <= 1;   // busy 2 edges: tRCD before a READ (sdram-step-onehot)
                end
                if (chosen != OP_IDLE) begin op <= chosen; step <= 1; st_oh <= 16'd2; end // sdram-step-onehot
                if (OPEN_ROW != 0 && chosen != OP_IDLE) begin
                    if (chosen == OP_REFRESH) begin
                    end else if (sel_st == ST_HIT) begin
                        if (took1 && ch1_rnw) begin
                            // CPU/DMA read: first READ now, the access goes on from step 3
                            // (ch1 is the idle edge's choice, so ba already holds its bank)
                            cmd <= C_READ; step <= 3; st_oh <= 16'd8;           // a: column(ch1_a) via open_hit1
                            q_v <= 1; q_kind <= sel_kind; q_index <= 0;
                            q_first <= ch1_a[3:2]; q_line <= ch1_a[11:4]; q_cnt <= ch1_cntDMA;
                        end else begin cmd <= C_NOP; if (chosen == OP_WRITE) last <= 4; end  // wb-openwrite: an open-row write ends after WRITE lo/hi + one tWR edge
                    end else begin
                        open_v <= open_v | activate_bank_mask;
                        if (activate_bank_mask[0]) begin ras_left0 <= 3'd4; ras_rdy[0] <= 1'b0; end
                        if (activate_bank_mask[1]) begin ras_left1 <= 3'd4; ras_rdy[1] <= 1'b0; end
                        if (activate_bank_mask[2]) begin ras_left2 <= 3'd4; ras_rdy[2] <= 1'b0; end
                        if (activate_bank_mask[3]) begin ras_left3 <= 3'd4; ras_rdy[3] <= 1'b0; end
                    end
                end
                if (keep_open(idle_addr) && !open_v[bank_of(idle_addr)]) open_row[bank_of(idle_addr)] <= mb_row_of(idle_addr); // ram-face
                a[10] <= a10_idle; // ram-face; sdram-a10-split: = pre_cond ? need_ref : (idle_nothing && hint_st == ST_MISS) ? 1'b0 : idle_a[10]
                cmd[0] <= !pre_pin;
                cmd[1] <= !((need_ref && open_v == 4'b0000) || open_hit1); // sdram-cmd1: the idle chain's cmd[1], from registered flags
            end

            // DMA FIFO: pop the word taken (CL2), or keep the head register
            // filled (LATE_START); dmafifo_read pops on the next edge, so no
            // word is loaded while a pop is still pending.
            if (!LATE_START) begin
                if (take_fifo) dmafifo_read <= 1;
            end else begin
                if (take_fifo) head_v <= 0;
                stf <= row_state(head_adr);
                if ((!head_v || take_fifo) && !dmafifo_empty && !dmafifo_read) begin
                    head_v <= 1; head_adr <= dmafifo_adr; head_data <= dmafifo_data; dmafifo_read <= 1;
                    stf <= row_state(dmafifo_adr); // sdram-write-hits
                end
            end

            if ((OPEN_ROW != 0 ? init_q : init) || took2) begin
                last_ch1_ram_read <= 0;
            end else if (took1) begin
                last_ch1_ram_read <= ch1_rnw && !ch1_cache && !ch1_dma && ch1_a[26:21] == 0;
            end
            if (took1)
                cache_early_slot <= ch1_cache && last_ch1_ram_read;

            // Requests not started this edge stay pending.
            if (after_base && ch1_req && !took1) begin pend1 <= 1; ch12_adr_q <= ch1_addr;
                // ram-read-hint: a hinted read whose row was closed early returns like a row conflict.
                miss_read_return <= 1'b0; // ram-face: fast return off
            end
            if (after_base && ch2_req && !took2) pend2 <= 1;
            if (after_base && ch2_req && !took2) ch12_adr_q <= ch2_addr;
            // Row states for the next idle edge (OPEN_ROW)
            // sdram-idle-paths: st1 only matters while pend1 is set; took1 with a new capture clears pend1
            st1 <= after_base && ch1_req ? row_state(ch1_addr) : row_state(ch1_adr_q); // st1-late: select after the compare
            // sdram-write-hits: a queued write stays eligible for the row it actually addresses.
            st2 <= after_base && ch2_req && !took2 ? row_state(ch2_addr) : row_state(ch2_adr_q);
            st3 <= bank_state(ch3_adr_q);
            if (OPEN_ROW != 0 && ready && !init_q) begin // ram-read-hint
                if (after_base && ch1_hint_req) begin
                    hint_v <= 1; hint_precharged <= 0; hint_addr <= ch1_hint_addr; hint_age <= 0;
                end else if (hint_v) begin
                    if (hint_age == 3'd5) hint_v <= 0; else hint_age <= hint_age + 1'b1;
                end
                // ch1_hint_addr is a clk1x register (psx_top), like ch1_addr for st1
                hint_st <= after_base && ch1_hint_req ? // hint-late; hint-rowsel: three row states, the select last
                    (ch1_hint_x[76:75] == 2'd1 ? row_state({2'b00, ch1_hint_x[49:25]}) :
                     ch1_hint_x[76:75] == 2'd2 ? row_state({2'b00, ch1_hint_x[74:50]}) : row_state({2'b00, ch1_hint_x[24:0]}))
                    : row_state(hint_addr);
                // The real read consumes the hint; a stale one is never reused.
                if (after_base && ch1_req) begin hint_v <= 0; hint_precharged <= 0; end
            end
            hint_ref_ok <= ref_timer > 4 || ref_timer == 0;
            hint_go_q <= OPEN_ROW != 0 && ready && !init_q && hint_v && !hint_precharged && hint_st == ST_MISS &&
                         hint_addr[26:21] == 0 && !(after_base && (ch1_hint_req || ch1_req));

            // ---------------------------------------- clk1x-facing outputs
            // Events wait for the next before_base edge; events of this very
            // edge are forwarded so nothing is a clk1x cycle late.
            if (before_base) begin
                x_ch1_ready <= p_ch1 || ev_ch1_ready || start_ch1w;
                x_ch1_ready_cpu <= p_ch1 || ev_ch1_ready || start_ch1w;
                x_ch2_ready <= p_ch2 || ev_ch2 || start_ch2;
                if (ev_ch2) x_ch2_dout <= word;
                else if (p_ch2) x_ch2_dout <= ch2_word;
                x_ch3_read <= p_ch3 || ev_ch3;
                x_ch3_write <= p_ch3w || start_ch3w;
                p_ch3w <= 0;
                x_dma_reqprocessed <= p_dmarp || start_dmarp;
                p_ch1 <= 0; p_ch2 <= 0; p_ch3 <= 0; p_dmarp <= 0;
                // DMA stream: one word per clk1x cycle, oldest first
                // synthesis translate_off
                if (dma_n >= 7) $error("psx_sdram_ctrl: DMA ring nearly full (%0d)", dma_n);
                // synthesis translate_on
                if (dma_n != 0) begin
                    x_dma_wr <= 1; x_dma_data <= dma_q_head; dma_r <= dma_r + 1'b1;
                    dma_n <= dma_n - 1'b1 + ev_dma_word;
                    if (ev_dma_word) begin dma_q[dma_w] <= word; dma_w <= dma_w + 1'b1; end
                end else if (ev_dma_word) begin
                    x_dma_wr <= 1; x_dma_data <= word;
                end else x_dma_wr <= 0;
            end else begin
                if (ev_ch1_ready || start_ch1w) p_ch1 <= 1;
                if (ev_ch2 || start_ch2) p_ch2 <= 1;
                if (ev_ch3) p_ch3 <= 1;
                if (start_ch3w) p_ch3w <= 1;
                if (start_dmarp) p_dmarp <= 1;
                if (ev_dma_word) begin
                    dma_q[dma_w] <= word; dma_w <= dma_w + 1'b1; dma_n <= dma_n + 1'b1;
                end
            end

            // area061-sdram-wsel: the one load of addr/wdata/wbe
            if (ld_a) addr <= ld_src == 2'd0 ? fifo_adr : ld_src == 2'd1 ? ch1_a : ld_src == 2'd2 ? ch2_a : ch3_a;
            if (ld_w) begin
                wdata <= ld_src == 2'd0 ? fifo_data : ld_src == 2'd1 ? {16'b0, ch1_din} : ld_src == 2'd2 ? ch2_din
                       : (LATE_START ? ch3_din_q : ch3_din);
                if (ld_src != 2'd1)
                    wbe <= ld_src == 2'd0 ? 4'b1111 : ld_src == 2'd2 ? ch2_be : (LATE_START ? ch3_be_q : ch3_be);
            end

            ram_idle <= ready && !busy && !pend1 && !pend2 && !pend3 && !pend3_new && !ch3_req
                        && !ref_owed_nz && ref_timer > 16 && dmafifo_empty && !head_v;
        end
    end
endmodule
`default_nettype wire
