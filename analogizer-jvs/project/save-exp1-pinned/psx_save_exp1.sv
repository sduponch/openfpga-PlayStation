// SPDX-License-Identifier: MIT
// Copyright (c) 2026 PSX Pocket contributors
//
// Pocket save states, CPU-assisted (notes/save-states-design.md, design B):
// a small device on the PlayStation's expansion region 1 (EXP1, 0x1F000000,
// the address a cheat cartridge uses) plus the APF save/load handshake.
//
// On an APF save or load request the block raises `trap` until the save
// routine acknowledges it. The CPU (prepare --save-states) takes the trap
// like an interrupt, only with interrupts enabled, and runs the routine in
// ROM here. The routine moves the machine state through a 2 KiB staging page
// and asks this block to copy the page to or from the 4 MiB save buffer
// (PSRAM die 1 through psx_vram_psram's aux port, SAVE_AUX), the same
// buffer the Pocket reads and writes over the bridge (psx_memcard_slot
// SAVE_BASE). When it is done it reports OK or an error, which the
// handshake passes to the Pocket.
//
// EXP1 map (ext bus address, 13 bits; byte accesses, 8-bit bus):
//   0x0000-0x0FFF  routine ROM (read; bits 31:0 of ROM_HEX)
//   0x1000-0x17FF  staging page (read/write)
//   0x1800  read STATUS: [0] copy busy, [1] save requested, [2] load requested
//           write COMMAND: [0] start a copy, [1] direction (0 page -> buffer,
//           1 buffer -> page); the page number is PAGE_LO/PAGE_HI
//   0x1801  write PAGE_LO, 0x1802 write PAGE_HI ([2:0]): 2 KiB page of the buffer
//   0x1803  write FINISH: [0] OK, [1] error (ends the request), [2] retry:
//           the machine is not at a quiet point (a DMA or GPU command is
//           running); trap falls and rises again about 1 ms later (the
//           handler counts the retries and ends a request with an error
//           after about 1.5 s)
//   0x1804  write ACK: the routine is running; trap falls
//   0x1805  write SET_IRQ_LO, 0x1806 SET_IRQ_HI ([2:0]): I_STAT bits to set
//   0x1807  write SET_DMA ([6:0]): DICR flag bits (24-30) to set
//   0x1808-0x180A  timer 0-2 hidden flags, {irqDone, T_MODE[12:10]}:
//           read the live value (no side effect), write the value to set
//   0x180B  read DISC: the disc in the drive - 1 (0-3)
//           write SET_GO: [0] while 1 the set values are applied (IRQ and
//           DMA bits ORed in, timer flags forced); the routine writes 1, then 0
//   0x180C  write SPU_HOLD ([0]): stop the SPU at a quiet point (no new
//           sample); read [0] the SPU is quiet (voice loop idle)
//   0x180D  write CD_PUT: set tap 7 with the byte; cd_top writes it into the
//           CD data FIFO once per tap (the next other register write ends it)
//   0x180E  write SAVE_MODE ([0]): the routine's stage 2 in SDRAM is reachable
//   0x180F  write CD_FREEZE ([0]): the CD controller stands still
//   (no other device; the SPU savestate port is not used, the
//   save routine restores the SPU by guest register writes)
//   COMMAND bit 2 (with [1] direction) copies the staging page to or from
//           SPU RAM instead of the buffer: 1024 halfwords of the 2 KiB SPU
//           RAM page PAGE_LO, through the SPU's savestate RAM port (only
//           while the SPU is held quiet)
//   0x1810-0x1817  read the GPU's display ranges (GP1 05/06/07 values, which
//           no register reads back): {vDisplayRange[19:0], hDisplayRange[23:0],
//           vramRange[18:0]} little-endian, bit 0 = vramRange[0]
//   0x1818-0x181F  read the CD controller state no register gives back
//           (cd_state, prepare_save_states.py cd tap): stat byte, mode,
//           XA filter file, channel, the last sector read (LBA, 3 bytes) and
//           [0] busy: a command or a second response or a drive interrupt is
//           on its way, or a sector is being copied into the data FIFO (a
//           command from the routine now would change that)
//   0x1818, 0x1819  write SIZE_LO, SIZE_HI ([3:0]): the state's size in 2 KiB
//           pages, which the Pocket copies (savestate_size; 2048 after reset).
//           Taken over by the APF side with FINISH.
//   0x1C00-0x1FFF  second routine ROM (read; 1 KiB, bits 39:32 of ROM_HEX)
// The set/flag taps are state no game can write (or read without clearing):
// prepare_save_states.py wires them into irq.vhd, dma.vhd and timer.vhd.
// Reads are combinational from the current address (no read side effects),
// so the bus timing of memorymux's EXT state machine is always met: data
// follows the address one clk2x later.
//
// Clocks: the bus side and the copy engine run on clk2x; the bus signals
// are clk1x registers of memorymux (clk1x and clk2x share the PLL, so they
// are sampled directly; strobes are edge-detected). The APF side is clk_74a
// with two-flop synchronisers on toggles both ways.
//
// APF requests: one at a time; a request while one runs is acked with an
// error at once (the Pocket waits for every ack). A load that arrives while
// the Pocket holds the core in reset (core_held: a wake from Sleep, where the
// Pocket can send the state and the load before it lets the core run, and
// may wait for the answer first) is answered OK at once and runs when the
// CPU takes the trap after the reset; until then other requests get errors.
//
// Aux port: the copy engine is a client in front of the card slot's aux
// requests (up_*). A card access waits while a copy word is in flight and
// vice versa; nothing else changes for the card.
`default_nettype none
module psx_save_exp1 #(
    parameter ROM_HEX = "",     // 1024 x 40 bits: {second ROM byte i, first ROM word i}
    parameter EXT_HEX = "",     // save-rom-ext: 1024 x 8 bits, the extension ROM (one byte per line)

    parameter [31:0] SAVE_BASE = 32'h3000_0000,
    parameter [31:0] SAVE_SIZE = 32'h0040_0000,
    parameter TRAP_AGE_BITS = 27    // save-trap-timeout: an untaken trap ends after 2^TRAP_AGE_BITS clk2x (1.98 s)
) (
    input  wire        clk2x,
    input  wire        reset_2x,
    // save-core-reset: the core's reset (clk1x register, asserted asynchronously). Its rising edge
    // ends what the routine left: an open request is answered with an error; SAVE_MODE, CD_FREEZE,
    // SPU_HOLD, the set tap, the retry timer and the copy engine go back to idle. A request that
    // arrives while the reset is held (a wake's load) comes after the edge and stays.
    input  wire        core_reset,
    // EXP1 bus (memorymux, clk1x registers)
    input  wire [12:0] bus_addr,
    input  wire        bus_write,
    input  wire [7:0]  bus_dataWrite,
    output reg  [7:0]  bus_dataRead = 8'd0,
    output reg         trap = 1'b0,
    input  wire        cpu_trap_ctx,      // area061-exp1-gate: the CPU runs the save routine (clk1x level)
    // SAVE_MODE (0x180E): the CPU's main RAM address bits 22:21 reach the SDRAM
    // above main RAM (prepare_save_states.py psx_top), where the routine's
    // stage 2 runs; 0 after reset
    output reg         save_mode = 1'b0,
    // CD_FREEZE (0x180F): cd_top's clock enable off (prepare_save_states.py
    // psx_top): no drive event, command or interrupt while the routine copies
    // (the Pocket's sector fetch still completes); 0 after reset
    output reg         cd_freeze = 1'b0,
    input  wire        cue_busy,          // save-readout-end: the cue reader's APF command in flight (clk_74a)
    // hidden-state taps (clk1x side reads them as levels): the last of the
    // 0x1805-0x180A writes (set_sel 1-6: I_STAT 7:0, I_STAT 10:8, DICR
    // flags, timer 0-2 flags) and its byte, held until the next register
    // write. The target applies it while it is held (each target ORs or sets
    // the same bits again on every clock, so how long does not matter).
    output reg  [2:0]  set_sel = 3'd0,
    output reg  [7:0]  set_data = 8'd0,
    input  wire [11:0] timer_flags,
    input  wire [63:0] gpu_ranges,      // gp0-wait-bound: bit 63 the GPU's GP0 wait bound fired
    // SPU tap (clk1x side: strobes are one clk1x cycle)
    input  wire        clk1x,
    output reg         spu_hold = 1'b0,
    input  wire        spu_quiet,
    output wire [8:0]  spu_ss_adr,
    output wire [31:0] spu_ss_wdata,
    output reg         spu_ss_rden = 1'b0,
    output reg         spu_ss_wren = 1'b0,
    input  wire [31:0] spu_ss_rdata,
    output reg         spuram_req = 1'b0,
    output reg         spuram_rnw = 1'b1,
    output wire [18:0] spuram_adr,
    output wire [15:0] spuram_wdata,
    input  wire [15:0] spuram_rdata,
    input  wire        spuram_done,
    // save-mdec-tap: SPU_HOLD (0x180C) bit 1 puts spu_ss_adr[6:0] on the MDEC's table read addresses;
    // 0x1824 reads the quantisation byte, 0x1825 byte spu_ss_adr[0] of scale word spu_ss_adr[6:1]
    output reg         mdec_tap = 1'b0,
    input  wire [25:0] mdec_q,          // {scale word, quantisation byte}
    // save-disc-id: the track table as psx_cd_stream writes it into cd_top at a mount (clk1x). Words 0
    // and 1 are kept: DISC_ID = {track count [3:0], disc end LBA [19:0]}, read at 0x1828-0x182A
    // (0x182B reads 0)
    input  wire        trackinfo_write,
    input  wire [8:0]  trackinfo_addr,
    input  wire [19:0] trackinfo_data,
    // aux port toward psx_vram_psram
    output wire        aux_req,
    output wire        aux_we,
    output wire [20:0] aux_addr,
    output wire [31:0] aux_din,
    input  wire [31:0] aux_dout,
    input  wire        aux_done,
    // the card slot's aux requests
    input  wire        up_req,
    input  wire        up_we,
    input  wire [20:0] up_addr,
    input  wire [31:0] up_din,
    output wire [31:0] up_dout,
    output wire        up_done,
    // APF (clk_74a)
    input  wire        clk_74a,
    output wire        savestate_supported,
    output wire [31:0] savestate_addr,
    output wire [31:0] savestate_size,
    output wire [31:0] savestate_maxloadsize,
    input  wire        savestate_start,
    output reg         savestate_start_ack = 1'b0,
    output reg         savestate_start_busy = 1'b0,
    output reg         savestate_start_ok = 1'b0,
    output reg         savestate_start_err = 1'b0,
    input  wire        savestate_load,
    output reg         savestate_load_ack = 1'b0,
    output reg         savestate_load_busy = 1'b0,
    output reg         savestate_load_ok = 1'b0,
    output reg         savestate_load_err = 1'b0,
    // the disc in the drive - 1 (multi-disc game files), kept in the state's
    // magic word so a state of another disc does not load
    input  wire [2:0]  disc,
    // save-disc-set: DISC_SET (0x1823) toward the menu's disc setting, and the settled level
    output reg  [2:0]  disc_set = 3'd0,
    output reg         disc_set_tgl = 1'b0,
    output reg         disc_silent = 1'b0,
    input  wire        disc_settled,
    input  wire        disc_wrong,
    // clk_74a: the Pocket holds the core in reset (bridge reset_n low)
    input  wire        core_held,
    input  wire        core_paused,       // save-trap-timeout: the core stands still (psx_top pausing, clk1x)
    // CD controller state (clk1x levels, read as they are; see 0x1818)
    input  wire [63:0] cd_state,
    // save-checksum: psx_memcard_slot's sticky overflow (clk_74a: a bridge strobe was dropped) and its
    // clear, a one-clk2x pulse at every FINISH write
    input  wire        overflow,
    output reg         overflow_clear = 1'b0
);
    assign savestate_supported = 1'b1;
    assign savestate_addr = SAVE_BASE;
    assign savestate_maxloadsize = SAVE_SIZE;

    // ------------------------------------------------------------------
    // APF side (clk_74a): one request at a time
    // ------------------------------------------------------------------
    reg req_seen_2x = 1'b0, fin_tgl_2x = 1'b0, fin_ok_2x = 1'b0;
    reg start_d = 1'b0, load_d = 1'b0;
    reg req_tgl_74 = 1'b0, req_load_74 = 1'b0;   // request toggle and its kind (held)
    (* altera_attribute = "-name SYNCHRONIZER_IDENTIFICATION FORCED_IF_ASYNCHRONOUS" *)
    reg [1:0] s74_fin = 2'b00;
    reg fin_seen_74 = 1'b0;
    reg held_load_74 = 1'b0;   // a load answered in reset, not run yet
    wire busy_74 = savestate_start_busy || savestate_load_busy || held_load_74;
    always @(posedge clk_74a) begin
        start_d <= savestate_start; load_d <= savestate_load;
        savestate_start_ack <= 1'b0; savestate_load_ack <= 1'b0;
        s74_fin <= {s74_fin[0], fin_tgl_2x};
        if (savestate_start && !start_d) begin
            savestate_start_ack <= 1'b1;   // (a second save while one runs: only acked)
            if (!busy_74) begin
                savestate_start_busy <= 1'b1; savestate_start_ok <= 1'b0; savestate_start_err <= 1'b0;
                req_load_74 <= 1'b0; req_tgl_74 <= !req_tgl_74;
            end else if (!savestate_start_busy) begin
                savestate_start_ok <= 1'b0; savestate_start_err <= 1'b1;
            end
        end else if (savestate_load && !load_d) begin
            savestate_load_ack <= 1'b1;   // (a second load while one runs: only acked)
            if (!busy_74) begin
                savestate_load_busy <= !core_held; held_load_74 <= core_held;
                savestate_load_ok <= core_held; savestate_load_err <= 1'b0;
                req_load_74 <= 1'b1; req_tgl_74 <= !req_tgl_74;
            end else if (!savestate_load_busy && !held_load_74) begin
                savestate_load_ok <= 1'b0; savestate_load_err <= 1'b1;
            end
        end
        if (s74_fin[1] != fin_seen_74) begin
            fin_seen_74 <= s74_fin[1];
            held_load_74 <= 1'b0;
            if (savestate_start_busy) begin
                savestate_start_busy <= 1'b0; savestate_start_ok <= fin_ok_2x; savestate_start_err <= !fin_ok_2x;
            end
            if (savestate_load_busy) begin
                savestate_load_busy <= 1'b0; savestate_load_ok <= fin_ok_2x; savestate_load_err <= !fin_ok_2x;
            end
        end
    end

    // ------------------------------------------------------------------
    // clk2x: request state, bus registers
    // ------------------------------------------------------------------
    (* altera_attribute = "-name SYNCHRONIZER_IDENTIFICATION FORCED_IF_ASYNCHRONOUS" *)
    reg [1:0] s2x_req = 2'b00;
    reg want_save = 1'b0, want_load = 1'b0;
    // save-trap-timeout: clk2x of a running core with the trap up and not taken; after the time-out the
    // trap is down and retry_wait runs as a grace for an ACK of a trap taken just before
    reg [TRAP_AGE_BITS:0] trap_age = 0;
    reg trap_tout = 1'b0;
    reg wake_req = 1'b0;   // wake-hold: the running request is a wake's load (no time-out)
    reg wr_d = 1'b0;
    reg [15:0] retry_wait = 16'd0;
    reg [7:0] page_lo = 8'd0; reg [2:0] page_hi = 3'd0;
    reg [11:0] size_pages = 12'd2048;
    // pages, set by the routine before FINISH and held until the next
    // request (read on clk_74a as it is; SDC max delay)
    assign savestate_size = {9'd0, size_pages, 11'd0};
    wire wr_edge = bus_write && !wr_d && (trap || cpu_trap_ctx);   // save-exp1-wrgate (SAVE-12): only the routine writes
    wire reg_area = bus_addr[12] && bus_addr[11] && bus_addr[10:6] == 5'd0;
    wire page_area = bus_addr[12] && !bus_addr[11];

    // Both ROMs in one 1024 x 40 ROM (4 M10K in 256 x 40 mode): entry i
    // holds word i of the first ROM (0x0000-0x0FFF) in bits 31:0 and byte i
    // of the second (0x1C00-0x1FFF) in bits 39:32, so the second ROM takes
    // the bits a 32-bit ROM leaves unused. Read every clock; the byte is
    // picked from the current address like the other sources.
    reg [39:0] rom [0:1023];
    initial if (ROM_HEX != "") $readmemh(ROM_HEX, rom);
    reg [39:0] rom_q = 40'd0;
    always @(posedge clk2x) rom_q <= rom[bus_addr[12] ? bus_addr[9:0] : bus_addr[11:2]];
    wire [7:0] rom2_q = rom_q[39:32];
    wire [7:0] rom1_q = rom_q[8*bus_addr[1:0] +: 8];
    // save-rom-ext: one more M10K (1024 x 8) in the second ROM's window 0x1C00-0x1FFF while rom_bank
    // (SAVE_MODE write bit 1) is set. Read every clock with the second ROM's address bits.
    reg rom_bank = 1'b0;
    wire [7:0] ext_q;
    psx_save_rom_ext #(.HEX(EXT_HEX)) rom_ext (.clk(clk2x), .addr(bus_addr[9:0]), .q(ext_q));
    wire [7:0] page_q;
    // page word cp_word, valid from the second clk2x edge after it is set:
    // aux_req and spuram_req are registered, so a request started on the
    // edge that sets cp_word reaches its consumer when cp_q is valid
    wire [31:0] cp_q;
    reg [8:0] cp_word = 9'd0;      // copy word, SPU RAM word, SPU port address
    wire cp_we;
    reg [31:0] cp_wd;
    // The page as the MiSTer dpram_dif (altsyncram): two behavioural write
    // ports were built from registers (2026-10-18 Fit).
    dpram_dif #(.addr_width_a(11), .data_width_a(8), .addr_width_b(9), .data_width_b(32)) page (
        .clock_a(clk2x), .clken_a(1'b1), .address_a(bus_addr[10:0]), .data_a(bus_dataWrite),
        .wren_a(wr_edge && page_area), .q_a(page_q),
        .clock_b(clk2x), .clken_b(1'b1), .address_b(cp_word), .data_b(cp_wd), .wren_b(cp_we), .q_b(cp_q));

    reg cp_busy = 1'b0;
    // the SPU savestate port is unused (constant outputs)
    reg ss_tgl = 0, ss_wr = 0, ss_seen1 = 0, ss_ack1 = 0, ss_ack2 = 0, ss_ack3 = 0;
    wire ss_busy = ss_tgl != ss_ack3;
    wire ss_store = ss_ack2 != ss_ack3 && !ss_wr;
    reg [8:0] ss_adr_1x = 0;
    assign spu_ss_adr = ss_adr_1x;
    assign spu_ss_wdata = cp_q;
    always @(posedge clk1x) begin
        ss_adr_1x <= cp_word;
        spu_ss_rden <= 0; spu_ss_wren <= 0;
        if (reset_2x || core_reset) begin ss_seen1 <= ss_tgl; ss_ack1 <= ss_tgl; end   // save-core-reset
        else begin
            if (ss_tgl != ss_seen1) begin
                ss_seen1 <= ss_tgl;
                if (ss_wr) spu_ss_wren <= 1; else spu_ss_rden <= 1;
            end
            ss_ack1 <= ss_seen1;
        end
    end
    // save-disc-id
    reg [23:0] disc_id = 24'd0;
    always @(posedge clk1x) if (trackinfo_write) begin
        if (trackinfo_addr == 9'd0) disc_id[23:20] <= trackinfo_data[3:0];
        if (trackinfo_addr == 9'd1) disc_id[19:0] <= trackinfo_data[19:0];
    end
    wire [7:0] disc_id_q = bus_addr[1] ? (bus_addr[0] ? 8'd0 : disc_id[23:16]) : bus_addr[0] ? disc_id[15:8] : disc_id[7:0];
    // save-checksum: rotated sum of the copy engine's buffer words, read at 0x1830-0x1833; bit 31 reads
    // flipped while a load request is open and the card slot has dropped a bridge word
    reg [31:0] cs = 32'd0;
    // the word goes through a register first (cs_w, taken every clk2x, no enable) and is added one clk2x
    // later (cs_v): aux_dout comes from the psram's clock and drives one flop here, never the adder
    reg [31:0] cs_w = 32'd0;
    reg cs_v = 1'b0;
    (* altera_attribute = "-name SYNCHRONIZER_IDENTIFICATION FORCED_IF_ASYNCHRONOUS" *)
    reg [1:0] s2x_ovf = 2'b00;
    wire [31:0] cs_rd = {cs[31] ^ (want_load && s2x_ovf[1]), cs[30:0]};
    wire [7:0] cs_q = cs_rd[8*bus_addr[1:0] +: 8];
    // Read selects are mutually exclusive, including the legacy aliases.
    wire base_read = reg_area && bus_addr[5:4] == 2'b00;
    wire tap_read = reg_area && bus_addr[5:4] == 2'b01;
    wire high_read = reg_area && bus_addr[5];
    wire mdec_data_read = high_read && bus_addr[2];
    wire disc_id_read = high_read && !bus_addr[2] && bus_addr[3];
    wire checksum_read = high_read && bus_addr[4] && !bus_addr[3] && !bus_addr[2];
    wire status_read = high_read && !bus_addr[4] && !bus_addr[3] && !bus_addr[2];
    wire rom_extension_read = bus_addr[12] && bus_addr[11] && bus_addr[10];
    wire page_read = bus_addr[12] && !reg_area && !rom_extension_read;

    reg [7:0] base_status;
    always @(*) case (bus_addr[3:0])
        4'd8:    base_status = {4'd0, timer_flags[3:0]};
        4'd9:    base_status = {4'd0, timer_flags[7:4]};
        4'd10:   base_status = {4'd0, timer_flags[11:8]};
        4'd11:   base_status = {5'd0, disc};
        4'd12:   base_status = {4'd0, cue_busy_s[1], rd_last, rd_seen, spu_quiet};
        default: base_status = {5'd0, want_load, want_save, cp_busy};
    endcase

    wire [127:0] tap_bytes = {cd_state, gpu_ranges};
    // area061-save-readmux: one mux tree; the selects above are mutually exclusive
    reg [7:0] reg_q;
    always @(*) begin
        case (bus_addr[5:4])
            2'b00: reg_q = base_status;
            2'b01: reg_q = tap_bytes[8*bus_addr[3:0] +: 8];
            default:
                if (bus_addr[2])
                    reg_q = !bus_addr[0] ? mdec_q[7:0] : ss_adr_1x[0] ? mdec_q[23:16] : mdec_q[15:8];
                else if (bus_addr[3]) reg_q = disc_id_q;
                else if (bus_addr[4]) reg_q = cs_q;
                else case (bus_addr[1:0])
                    2'd0: reg_q = {6'd0, mdec_q[25:24]};
                    2'd2: reg_q = {7'd0, ss_busy};
                    2'd3: reg_q = {6'd0, disc_wrong, disc_settled};
                    default: reg_q = 8'd0;
                endcase
        endcase
    end

    always @(*) begin
        // area061-exp1-gate: outside the save routine EXP1 reads as an empty port (0xFF, MiSTer psx_top)
        bus_dataRead = !(trap || cpu_trap_ctx) ? 8'hFF
                     : !bus_addr[12] ? rom1_q
                     : rom_extension_read ? (rom_bank ? ext_q : rom2_q)
                     : reg_area ? reg_q : page_q;
    end

    // ------------------------------------------------------------------
    // copy engine: 512 words between the page and the save buffer
    // ------------------------------------------------------------------
    reg cp_dir = 1'b0;             // 0 page -> buffer, 1 buffer -> page
    reg [1:0] cp_st = 2'd0;
    reg own_req = 1'b0;            // a copy word is on the aux port
    reg up_go = 1'b0;              // a card access is on the aux port
    // save-readout-hold: a bridge read of the save window (the slot's aux read, address bit 20) was on the
    // aux port since the last SPU_HOLD write; read as bit 1 of 0x180C
    reg rd_seen = 1'b0;
    // save-readout-end: a read of the Memory's last page since the last SPU_HOLD write (0x180C bit 2);
    // the cue reader's command in flight, synchronised (bit 3)
    reg rd_last = 1'b0;
    (* altera_attribute = "-name SYNCHRONIZER_IDENTIFICATION FORCED" *) reg [1:0] cue_busy_s = 2'b00;
    always @(posedge clk2x) cue_busy_s <= {cue_busy_s[0], cue_busy};
    localparam CP_IDLE = 2'd0, CP_AUX = 2'd2;
    // SPU RAM mode: the two halfwords of each word through the SPU's RAM port
    reg sp_hi = 1'b0;
    reg sp_tgl = 1'b0, sp_seen1 = 1'b0, sp_pend = 1'b0, sp_done1 = 1'b0, sp_done2 = 1'b0, sp_done3 = 1'b0;
    reg [15:0] sp_q1 = 16'd0, sp_lo = 16'd0;
    // save-sp-far-edge: sp_q1 as the rising clk2x edge sees it, loaded on the falling edge between
    reg [15:0] sp_qf = 16'd0;
    always @(negedge clk2x) sp_qf <= sp_q1;
    reg [1:0] sp_st = 2'd0;
    localparam SP_WAIT = 2'd2;
    wire sp_done = sp_done3 != sp_done2;
    assign spuram_adr = {page_lo, cp_word, sp_hi, 1'b0};
    assign spuram_wdata = sp_hi ? cp_q[31:16] : cp_q[15:0];
    always @(posedge clk1x) begin
        spuram_req <= 1'b0;
        if (sp_tgl != sp_seen1) begin sp_seen1 <= sp_tgl; spuram_req <= 1'b1; sp_pend <= 1'b1; end
        // done also pulses for the SPU's own accesses: count only ours
        if (spuram_done && sp_pend) begin sp_q1 <= spuram_rdata; sp_done1 <= !sp_done1; sp_pend <= 1'b0; end
        if (core_reset) begin sp_seen1 <= sp_tgl; sp_pend <= 1'b0; spuram_req <= 1'b0; end   // save-core-reset
    end
    // the card goes first when both want the port
    wire up_start  = up_req && !up_go && !own_req;
    wire own_start = cp_st == CP_AUX && !own_req && !up_go && !up_start;

    assign aux_req  = own_req || up_go;
    assign aux_we   = own_req ? !cp_dir : up_we;
    assign aux_addr = own_req ? {1'b1, page_hi, page_lo, cp_word} : up_addr;
    assign aux_din  = own_req ? cp_q : up_din;
    assign up_dout  = aux_dout;
    assign up_done  = up_go && aux_done;

    // page writes of the copy engine: a buffer word, two SPU RAM halfwords
    wire buf_store = own_req && aux_done && cp_dir;
    wire sp_store = sp_st == SP_WAIT && sp_done && spuram_rnw && sp_hi;
    assign cp_we = buf_store || sp_store || ss_store;
    always @(*) cp_wd = cp_st == CP_AUX ? aux_dout : sp_st != CP_IDLE ? {sp_qf, sp_lo} : spu_ss_rdata;

    // save-core-reset
    (* altera_attribute = "-name SYNCHRONIZER_IDENTIFICATION FORCED_IF_ASYNCHRONOUS" *)
    reg [2:0] s2x_core = 3'b000;
    wire core_edge = s2x_core[1] && !s2x_core[2];
    reg cp_stop = 1'b0;            // the copy ends with the buffer word on the aux port
    always @(posedge clk2x) begin
        s2x_core <= {s2x_core[1:0], core_reset};
        s2x_ovf <= {s2x_ovf[0], overflow};   // save-checksum
        cs_w <= cp_dir ? aux_dout : cp_q;
        cs_v <= own_req && aux_done && !reset_2x && !(wr_edge && reg_area && bus_addr[5] && bus_addr[4] && !bus_addr[3] && !bus_addr[2]);
        overflow_clear <= wr_edge && reg_area && !bus_addr[5] && !bus_addr[4] && bus_addr[3:0] == 4'd3 && !bus_dataWrite[2];
        s2x_req <= {s2x_req[0], req_tgl_74};
        sp_done2 <= sp_done1; sp_done3 <= sp_done2;
        ss_ack2 <= ss_ack1; ss_ack3 <= ss_ack2;
        wr_d <= bus_write;
        if (reset_2x) begin
            trap <= 1'b0; want_save <= 1'b0; want_load <= 1'b0; set_sel <= 3'd0; retry_wait <= 16'd0; save_mode <= 1'b0; rom_bank <= 1'b0; cd_freeze <= 1'b0;
            cp_busy <= 1'b0; cp_st <= CP_IDLE; own_req <= 1'b0; up_go <= 1'b0;
            trap_age <= 0; trap_tout <= 1'b0;   // save-trap-timeout
            wake_req <= 1'b0;   // wake-hold
            spu_hold <= 1'b0; mdec_tap <= 1'b0; sp_st <= CP_IDLE; disc_silent <= 1'b0; cp_stop <= 1'b0;
            ss_ack2 <= ss_tgl; ss_ack3 <= ss_tgl;
        end else begin
            // a new APF request
            if (s2x_req[1] != req_seen_2x) begin
                req_seen_2x <= s2x_req[1];
                want_load <= req_load_74; want_save <= !req_load_74; trap <= 1'b1;
                wake_req <= req_load_74 && s2x_core[1];   // wake-hold: a load that came in reset (a wake)
            end
            if (retry_wait != 16'd0 && !(trap_tout && core_paused)) begin
                retry_wait <= retry_wait - 1'b1;
                if (retry_wait == 16'd1) begin
                    if (trap_tout) begin   // save-trap-timeout: no ACK in the grace: the request ends with an error
                        trap_tout <= 1'b0; fin_ok_2x <= 1'b0; fin_tgl_2x <= !fin_tgl_2x; want_save <= 1'b0; want_load <= 1'b0;
                    end else trap <= 1'b1;
                end
            end
            // save-trap-timeout: the trap's age (0 while it is down), held while the core is paused
            trap_age <= trap ? trap_age + {{TRAP_AGE_BITS{1'b0}}, !core_paused && !s2x_core[1] && !wake_req} : 0;   // wake-hold: not while the core is held in reset, never for a wake's load
            if (trap && trap_age[TRAP_AGE_BITS]) begin trap <= 1'b0; trap_tout <= 1'b1; retry_wait <= 16'hFFFF; end
            if (wr_edge && reg_area && !bus_addr[5] && !bus_addr[4] && bus_addr[3:0] == 4'd14) begin save_mode <= bus_dataWrite[0]; rom_bank <= bus_dataWrite[1]; end   // save-rom-ext
            if (wr_edge && reg_area && !bus_addr[5] && !bus_addr[4] && bus_addr[3:0] == 4'd15) cd_freeze <= bus_dataWrite[0];
            if (wr_edge && reg_area && !bus_addr[5] && bus_addr[4] && bus_addr[3:1] == 3'd4) begin
                if (bus_addr[0]) size_pages[11:8] <= bus_dataWrite[3:0];
                else size_pages[7:0] <= bus_dataWrite;
            end
            if (wr_edge && reg_area && !bus_addr[5] && !bus_addr[4]) begin
                set_sel <= bus_addr[3:0] >= 4'd5 && bus_addr[3:0] <= 4'd10 ? bus_addr[2:0] - 3'd4 :
                           bus_addr[3:0] == 4'd13 ? 3'd7 : 3'd0;
                set_data <= bus_dataWrite;
            end
            if (wr_edge && reg_area && !bus_addr[5] && !bus_addr[4]) case (bus_addr[3:0])
                4'd0: if (bus_dataWrite[0] && !cp_busy) begin
                          cp_busy <= 1'b1; cp_dir <= bus_dataWrite[1]; cp_word <= 9'd0; sp_hi <= 1'b0;
                          if (bus_dataWrite[2]) begin
                              sp_st <= SP_WAIT; spuram_rnw <= bus_dataWrite[1]; sp_tgl <= !sp_tgl;
                          end else cp_st <= CP_AUX;
                      end
                4'd1: page_lo <= bus_dataWrite;
                4'd2: page_hi <= bus_dataWrite[2:0];
                4'd3: if (bus_dataWrite[2]) begin
                          trap <= 1'b0; retry_wait <= 16'hFFFF;
                      end else begin
                          fin_ok_2x <= bus_dataWrite[0] && !bus_dataWrite[1];
                          fin_tgl_2x <= !fin_tgl_2x; want_save <= 1'b0; want_load <= 1'b0; trap <= 1'b0;
                      end
                4'd4: begin trap <= 1'b0;   // save-trap-timeout: an ACK cancels a time-out (also one in this clock)
                          if (trap_tout || (trap && trap_age[TRAP_AGE_BITS])) begin trap_tout <= 1'b0; retry_wait <= 16'd0; end
                      end
                4'd12: begin spu_hold <= bus_dataWrite[0]; mdec_tap <= bus_dataWrite[1]; rd_seen <= 1'b0; rd_last <= 1'b0; end   // save-mdec-tap, save-readout-hold
                default: ;
            endcase

            if (wr_edge && reg_area && bus_addr[5] && bus_addr[4:0] == 5'd3) begin   // save-disc-set
                disc_set <= bus_dataWrite[2:0]; disc_silent <= bus_dataWrite[3]; disc_set_tgl <= !disc_set_tgl;
            end
            if (wr_edge && reg_area && bus_addr[5] && !cp_busy && !ss_busy) begin
                case (bus_addr[4:0])
                    5'd0: cp_word[7:0] <= bus_dataWrite;
                    5'd1: cp_word[8] <= bus_dataWrite[0];
                    5'd2: if (bus_dataWrite[1:0] != 0) begin ss_wr <= bus_dataWrite[1]; ss_tgl <= !ss_tgl; end
                    default: ;
                endcase
            end

            // SPU RAM mode of the copy engine
            case (sp_st)
                SP_WAIT: if (sp_done) begin
                    if (spuram_rnw && !sp_hi) sp_lo <= sp_qf;
                    if (!sp_hi) begin sp_hi <= 1'b1; sp_tgl <= !sp_tgl; end
                    else if (cp_word == 9'd511) begin sp_st <= CP_IDLE; cp_busy <= 1'b0; end
                    else begin
                        cp_word <= cp_word + 1'b1; sp_hi <= 1'b0; sp_tgl <= !sp_tgl;
                    end
                end
                default: ;
            endcase

            if (up_go && !up_we && up_addr[20]) rd_seen <= 1'b1;   // save-readout-hold (after the bus writes: set wins)
            if (up_go && !up_we && up_addr[20] && {1'b0, up_addr[19:9]} + 12'd1 == size_pages) rd_last <= 1'b1;   // save-readout-end
            // save-checksum: every copy word on the aux port, either direction, one clk2x after its done; a write
            // to 0x1830-0x1833 clears (after the sum: the clear wins, also over a word done on its clock)
            if (cs_v) cs <= {cs[30:0], cs[31]} + cs_w;
            if (wr_edge && reg_area && bus_addr[5] && bus_addr[4] && !bus_addr[3] && !bus_addr[2]) cs <= 32'd0;
            if (up_go) begin if (aux_done) up_go <= 1'b0; end
            else if (up_start) up_go <= 1'b1;
            if (own_start) own_req <= 1'b1;

            case (cp_st)
                CP_AUX: if (own_req && aux_done) begin
                    own_req <= 1'b0;
                    if (cp_word == 9'd511) begin cp_st <= CP_IDLE; cp_busy <= 1'b0; end
                    else cp_word <= cp_word + 1'b1;
                end
                default: ;
            endcase
            // save-core-reset (last, so it wins over the bus writes of the same clock)
            if (core_edge) begin
                trap_tout <= 1'b0;   // save-trap-timeout
                if (want_save || want_load || s2x_req[1] != req_seen_2x) begin
                    fin_ok_2x <= 1'b0; fin_tgl_2x <= !fin_tgl_2x;       // the open request: an error
                end
                req_seen_2x <= s2x_req[1];
                trap <= 1'b0; want_save <= 1'b0; want_load <= 1'b0; set_sel <= 3'd0; retry_wait <= 16'd0;
                save_mode <= 1'b0; rom_bank <= 1'b0; cd_freeze <= 1'b0; disc_silent <= 1'b0;
                spu_hold <= 1'b0; mdec_tap <= 1'b0;
                sp_st <= CP_IDLE; ss_ack2 <= ss_tgl; ss_ack3 <= ss_tgl;
                if (cp_st == CP_AUX && ((own_req && !aux_done) || own_start)) cp_stop <= 1'b1;
                else begin cp_st <= CP_IDLE; cp_busy <= 1'b0; end
            end
            if (cp_stop && own_req && aux_done) begin cp_stop <= 1'b0; cp_st <= CP_IDLE; cp_busy <= 1'b0; end
        end
    end
endmodule

// save-rom-ext: the routine ROM's extension, one M10K (1024 x 8; read like the routine ROM: the address
// is taken on every clock). A module of its own: its contents get their own memory file in a fit,
// which a ROM update replaces together with the routine ROM's (scripts/update_save_fit.py).
module psx_save_rom_ext #(
    parameter HEX = ""          // 1024 lines of one byte
) (
    input  wire       clk,
    input  wire [9:0] addr,
    output reg  [7:0] q = 8'd0
);
    (* romstyle = "M10K" *) reg [7:0] rom [0:1023];
    initial if (HEX != "") $readmemh(HEX, rom);
    always @(posedge clk) q <= rom[addr];
endmodule
`default_nettype wire
