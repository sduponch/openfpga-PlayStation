-- GPL-2.0 MiSTer PSX_MiSTer mdec.vhd; constants and arithmetic after Mednafen psx/mdec.c
-- (Beetle PSX e57860d8, GPL-2.0-or-later): the mdec-mednafen parts.
-- The mdec-ps1-exact parts (dequantisation edges, IDCT pass 2, 17-bit colour sum, 15-bit rounding, the chroma
-- ROM fields) follow kuba-j's MiSTer PSX commit 1e6494c ("MDEC: bit-exact arithmetic matching real PS1
-- hardware"), which is based on psyz by Xeeynamo (PR 191) and the emu-russia MDEC die analysis.
-- GPL-2.0 MDEC specialization; registered IDCT multiplier operands.
library IEEE;
use IEEE.std_logic_1164.all;
use IEEE.numeric_std.all;
use STD.textio.all;

library mem;
library altera_mf;
use altera_mf.altera_mf_components.all;

entity mdec is
   port
   (
      clk1x                : in  std_logic;
      clk2x                : in  std_logic;
      clk2xIndex           : in  std_logic;
      ce                   : in  std_logic;
      reset                : in  std_logic;

      bus_addr             : in  unsigned(3 downto 0);
      bus_dataWrite        : in  std_logic_vector(31 downto 0);
      bus_read             : in  std_logic;
      bus_write            : in  std_logic;
      bus_dataRead         : out std_logic_vector(31 downto 0);

      dmaWriteRequest      : out std_logic;
      dmaReadRequest       : out std_logic;
      dma_write            : in  std_logic;
      dma_writedata        : in  std_logic_vector(31 downto 0);
      dma_read             : in  std_logic;
      dma_readdata         : out std_logic_vector(31 downto 0);
      dma_outEmpty         : out std_logic;              -- mdec-ps1-buffering
      dma_readOffset       : out signed(7 downto 0);     -- mdec-ps1-buffering: DMA 1 word offset
      dma_big              : in  std_logic := '0';                         -- mdec-room: DMA 1 BCR block size > 32
      dma_reqWords         : in  unsigned(7 downto 0) := to_unsigned(32, 8);   -- mdec-room: 32, or min(size, 192)

      -- save-mdec-tap: read tap on the quantisation and scale tables (prepare_save_mdec_tap.py).
      -- While save_tap_on = 1 the tables are read at save_tap_adr; only while the MDEC is idle.
      save_tap_on          : in  std_logic := '0';
      save_tap_adr         : in  unsigned(6 downto 0) := (others => '0');
      save_tap_yuv         : out std_logic_vector(7 downto 0);
      save_tap_scale       : out std_logic_vector(15 downto 0);
      save_tap_ctl         : out std_logic_vector(1 downto 0);   -- save-mdec-ctl: control 30:29 (DMA in, DMA out enables)

      SS_reset             : in  std_logic;
      SS_DataWrite         : in  std_logic_vector(31 downto 0);
      SS_Adr               : in  unsigned(6 downto 0);
      SS_wren              : in  std_logic;
      SS_rden              : in  std_logic;
      SS_DataRead          : out std_logic_vector(31 downto 0);
      SS_Idle              : out std_logic
   );
end entity;

architecture arch of mdec is

   component psx_mdec_chroma_rom is
      port(clk,cr_enable,cb_enable: in std_logic;
           address: in std_logic_vector(7 downto 0);
           cr_q: out std_logic_vector(22 downto 0);
           cb_q: out std_logic_vector(21 downto 0));   -- mdec-ps1-exact
   end component;
   signal color_cr_q: std_logic_vector(22 downto 0);
   signal color_cb_q: std_logic_vector(21 downto 0);   -- mdec-ps1-exact: low field (-88 Cb) >> 3, 12 bits
   signal chroma_cr_enable,chroma_cb_enable: std_logic;

   component psx_mdec_idct_mac is
      port (clk, enable, valid, first : in std_logic;
            a0, b0, a1, b1 : in std_logic_vector(15 downto 0);
            sum : out std_logic_vector(30 downto 0));
   end component;
   signal idct_mac_enable : std_logic;
   signal idct_mac_sum : std_logic_vector(30 downto 0);
   -- mdec-ps1-arith (DSP-free): the correction of the DSP's plain sum, in fabric
   signal ps1_la0, ps1_lb0, ps1_la1, ps1_lb1 : unsigned(9 downto 0) := (others => '0');
   signal ps1_n0, ps1_n1 : std_logic := '0';
   signal ps1_l0, ps1_l1 : unsigned(19 downto 0);
   attribute multstyle : string;
   attribute multstyle of ps1_l0, ps1_l1 : signal is "dsp";   -- area061-mdec-mul-dsp
   signal ps1_d : signed(19 downto 0) := (others => '0');
   function ps1_corr(l : unsigned(19 downto 0); neg : std_logic; stage : std_logic) return signed is
   begin
      if stage = '0' then
         return signed(resize(l(9 downto 0), 20));                                     -- pass 1: low 10 bits
      else
         return signed(resize(l(6 downto 0), 20));                                     -- mdec-ps1-exact: pass 2 floors to 2^7
      end if;
   end function;
   function ps1_dpre(stage : std_logic) return signed is
   begin
      return to_signed(16#4000#, 20);   -- mdec-ps1-exact: the DSP preload cancelled in both passes
   end function;
   function ps1_scaled(v : signed(30 downto 0); stage : std_logic) return signed is
   begin
      if stage = '0' then return shift_left(v, 10); else return shift_left(v, 7); end if;
   end function;
   -- mdec-ps1-arith: the arithmetic for the simulation self-check
   function ps1_term(p : signed(31 downto 0); stage : std_logic) return signed is
      variable r : signed(25 downto 0);
   begin
      if stage = '0' then
         r := resize(shift_right(p, 10), 26);                                    -- pass 1: floor to 2^10
      else
         r := resize(shift_right(p, 7), 26);                                     -- mdec-ps1-exact: pass 2 floors to 2^7
      end if;
      return r;
   end function;
   function ps1_pre(stage : std_logic) return signed is
   begin
      return to_signed(0, 26);
   end function;
   -- synthesis translate_off
   signal idct_sum_expected : signed(30 downto 0);
   -- synthesis translate_on

   signal reset_receive       : std_logic := '0';
   signal resetStatusCount    : std_logic := '0';
   signal reset_calc          : std_logic := '0';

   signal FifoIn_Din          : std_logic_vector(31 downto 0) := (others => '0');
   signal FifoIn_Wr           : std_logic;
   signal FifoIn_NearFull     : std_logic;
   signal FifoIn_Dout         : std_logic_vector(31 downto 0);
   signal FifoIn_Rd           : std_logic;
   signal FifoIn_Empty        : std_logic;

   type treceiveState is
   (
      RECEIVE_IDLE,
      RECEIVE_YUV,
      RECEIVE_SCALE,
      RECEIVE_BLOCK
   );
   signal receiveState        : treceiveState := RECEIVE_IDLE;

   signal isColor             : std_logic := '0';
   signal recCount            : unsigned(4 downto 0);
   signal wordsRemain         : unsigned(15 downto 0) := (others => '0');

   signal rec_depth           : std_logic_vector(1 downto 0) := "00";
   signal rec_signed          : std_logic := '0';
   signal rec_bit15           : std_logic := '0';

   signal RamYUVaddrA         : unsigned(4 downto 0) := (others => '0');
   signal RamYUVdataA         : std_logic_vector(31 downto 0) := (others => '0');
   signal RamYUVwrite         : std_logic := '0';
   signal rx_word             : std_logic_vector(31 downto 0) := (others => '0');   -- mdec-in-word
   signal RamYUVaddrB         : unsigned(6 downto 0) := (others => '0');
   signal RamYUVdataB         : std_logic_vector(7 downto 0);

   signal scaleT1_address_b   : std_logic_vector(5 downto 0) := (others => '0');
   signal scaleT1_data_b      : std_logic_vector(15 downto 0);

   signal scaleT2_data_b      : std_logic_vector(15 downto 0);

   -- RL decoding
   signal decodeDone          : std_logic := '0';
   signal fifoSecondAvail     : std_logic := '0';
   signal RLdata              : std_logic_vector(15 downto 0);
   signal currentBlock        : unsigned(2 downto 0);
   signal currentCoeff        : unsigned(6 downto 0) := (others => '0');
   signal currentQScale       : unsigned(5 downto 0);
   signal currentData         : signed(9 downto 0);
   signal calcNextRL          : std_logic := '0';
   signal currentBlockDone    : std_logic := '0';
   signal rlFinishPend        : std_logic := '0';   -- mdec-coeff64: a block ended at index 63
   signal rlPendDone          : std_logic := '0';   -- mdec-coeff64: that block ends the decode
   signal rlPendLast          : std_logic := '0';   -- mdec-coeff64: on the command's last halfword

   signal calcNowRL           : std_logic := '0';
   signal calcBlockDone       : std_logic := '0';
   signal calcQScale          : unsigned(5 downto 0);
   signal calcData            : signed(9 downto 0);
   signal calcBlock           : unsigned(2 downto 0);
   signal calcCoeff           : unsigned(5 downto 0);
   signal calcZigzag          : integer range 0 to 63;

   type tzigzag is array(0 to 63) of integer range 0 to 63;
   constant zigzag : tzigzag :=
   (0,  1,  8,  16, 9,  2,  3,  10, 17, 24, 32, 25, 18, 11, 4,  5,
	12, 19, 26, 33, 40, 48, 41, 34, 27, 20, 13, 6,  7,  14, 21, 28,
	35, 42, 49, 56, 57, 50, 43, 36, 29, 22, 15, 23, 30, 37, 44, 51,
	58, 59, 52, 45, 38, 31, 39, 46, 53, 60, 61, 54, 47, 55, 62, 63);

   signal FifoRL_Din          : std_logic_vector(25 downto 0) := (others => '0');   -- mdec-mednafen: 16-bit values
   signal FifoRL_Wr           : std_logic;
   signal FifoRL_Dout         : std_logic_vector(25 downto 0);
   signal FifoRL_Rd           : std_logic;
   signal FifoRL_Empty        : std_logic;

   -- IDCT
   type tidctState is
   (
      IDCT_IDLE,
      IDCT_STAGE1,
      IDCT_STAGE2,
      IDCT_WAIT
   );
   signal idctState           : tidctState := IDCT_IDLE;

   signal idct_wait_cnt       : integer range 0 to 10;   -- mdec-pace: loaded only with 10 (was 0 to 2171)
   signal idct_pace           : integer range 0 to 1024 := 0;   -- mdec-pace: clk2x until the next IDCT block may start

   -- synthesis translate_off
   type tidct_input is array(0 to 63) of signed(10 downto 0);
   signal idct_input          : tidct_input;
   -- synthesis translate_on

   signal IDCTi_address_a     : std_logic_vector(5 downto 0) := (others => '0');
   signal IDCTi_data_a        : std_logic_vector(15 downto 0) := (others => '0');
   signal IDCTi_wren_a        : std_logic := '0';
   signal IDCTi_wren_b        : std_logic := '0';
   signal IDCTi_address_b     : std_logic_vector(5 downto 0) := (others => '0');
   signal IDCTi_dataO_a       : std_logic_vector(15 downto 0) := (others => '0');
   signal IDCTi_dataO_b       : std_logic_vector(15 downto 0) := (others => '0');

   signal scaleT_address_a    : std_logic_vector(5 downto 0) := (others => '0');
   signal scaleT_address_Wr   : std_logic_vector(5 downto 0) := (others => '0');
   signal scaleT_data_a       : std_logic_vector(15 downto 0) := (others => '0');
   signal scaleT_data_aFirst  : std_logic_vector(15 downto 0) := (others => '0');
   signal scaleT_data_aNext   : std_logic_vector(15 downto 0) := (others => '0');
   signal scaleT_wren_a       : std_logic := '0';
   signal scale_pair_data     : std_logic_vector(31 downto 0);
   signal scale_pair_lane     : std_logic := '0';

   signal idct_block          : integer range 0 to 5;
   signal idct_x              : integer range 0 to 7;
   signal idct_y              : integer range 0 to 7;
   signal idct_u              : integer range 0 to 7;
   signal idct_u1             : integer range 0 to 7;
   signal idct_sum            : signed(30 downto 0);   -- mdec-mednafen: int32 sum, bits 30..0 used
   signal idct_done           : std_logic := '0';

   --type tidct_temp is array(0 to 63) of signed(29 downto 0);
   --signal idct_temp           : tidct_temp;

   signal IDCTt_address_a     : std_logic_vector(5 downto 0) := (others => '0');
   signal IDCTt_data_a        : std_logic_vector(15 downto 0) := (others => '0');
   signal IDCTt_wren_a        : std_logic := '0';
   signal IDCTt_wren_b        : std_logic := '0';
   signal IDCTt_address_b1    : std_logic_vector(5 downto 0) := (others => '0');
   signal IDCTt_pair_data     : std_logic_vector(31 downto 0);
   signal IDCTt_dataO_b1      : std_logic_vector(15 downto 0) := (others => '0');
   signal IDCTt_dataO_b2      : std_logic_vector(15 downto 0) := (others => '0');

   signal idct_calc0_ena      : std_logic := '0';
   signal idct_calc0_stage    : std_logic := '0';
   signal idct_calc0_target2  : integer range 0 to 511;
   signal idct_calc0_first    : std_logic := '0';
   signal idct_calc0_last     : std_logic := '0';
   signal idct_calc0_mul11    : signed(15 downto 0);
   signal idct_calc0_mul12    : signed(15 downto 0);
   signal idct_calc0_mul21    : signed(15 downto 0);
   signal idct_calc0_mul22    : signed(15 downto 0);
   -- Operand register stage (mdec-idct-pipe).
   signal idct_calcP_ena       : std_logic;
   signal idct_calcP_stage     : std_logic;
   signal idct_calcP_target2   : integer range 0 to 511;
   signal idct_calcP_first     : std_logic;
   signal idct_calcP_last      : std_logic;
   signal idct_calcP_mul11     : signed(15 downto 0);
   signal idct_calcP_mul12     : signed(15 downto 0);
   signal idct_calcP_mul21     : signed(15 downto 0);
   signal idct_calcP_mul22     : signed(15 downto 0);
   signal idct_calc1_ena      : std_logic := '0';
   signal idct_calc1_stage    : std_logic := '0';
   signal idct_calc1_target2  : integer range 0 to 511;
   signal idct_calc1_first    : std_logic := '0';
   signal idct_calc1_last     : std_logic := '0';
   signal idct_calc1_swap     : std_logic := '0';
-- synthesis translate_off
   signal idct_calc1_mul1     : signed(31 downto 0);
-- synthesis translate_on
-- synthesis translate_off
   signal idct_calc1_mul2     : signed(31 downto 0);
-- synthesis translate_on
   signal idct_calc2_ena      : std_logic := '0';
   signal idct_calc2_stage    : std_logic := '0';
   signal idct_calc2_target2  : integer range 0 to 511;
   signal idct_calc2_last     : std_logic := '0';
   signal idct_calc2_swap     : std_logic := '0';

   signal idct_write          : std_logic := '0';
   signal idct_buffer         : std_logic := '0';
   signal idct_target         : unsigned(9 downto 0) := (others => '0');
   signal idct_resultClip     : signed(7 downto 0) := (others => '0');

   -- color conversion
   type tcolorState is
   (
      COLOR_IDLE,
      COLOR_SELECTBLOCK,
      COLOR_READ0,
      COLOR_READ1,
      COLOR_READ2,
      COLOR_READ3,
      COLOR_CALC,
      COLOR_BW_READ,
      COLOR_BW_WRITE
   );
   signal colorState          : tcolorState := COLOR_IDLE;

   signal color_buffer        : std_logic := '0';
   signal color_block         : integer range 2 to 5;
   signal color_x             : integer range 0 to 7;
   signal color_y             : integer range 0 to 7;
   signal color_xBase         : integer range 0 to 8;
   signal color_yBase         : integer range 0 to 8;

   signal idct_readAddr       : unsigned(9 downto 0) := (others => '0');
   signal idct_readData       : std_logic_vector(7 downto 0) := (others => '0');
   signal color_read_Y        : signed(7 downto 0) := (others => '0');

   signal color_conv_R        : signed(9 downto 0) := (others => '0');   -- mdec-mednafen: product bits 16..7
   signal color_conv_G        : signed(9 downto 0) := (others => '0');   -- mdec-mednafen: product bits 16..7
   signal color_conv_B        : signed(9 downto 0) := (others => '0');   -- mdec-mednafen: product bits 16..7

   signal color_bwAddr        : integer range 0 to 63;
   signal color_addr          : unsigned(7 downto 0) := (others => '0');
   signal color_result        : std_logic_vector(23 downto 0);
   signal color_write         : std_logic := '0';
   signal color_done          : std_logic := '0';

   -- output
   signal FifoOut_Din         : std_logic_vector(31 downto 0) := (others => '0');
   signal FifoOut_Wr          : std_logic;
   signal FifoOut_NearFull    : std_logic;
   signal FifoOut_Dout        : std_logic_vector(31 downto 0);
   signal FifoOut_Rd          : std_logic;
   signal FifoOut_Empty       : std_logic;

   type toutputState is
   (
      OUTPUT_IDLE,
      OUTPUT_READ
   );
   signal outputState         : toutputState := OUTPUT_IDLE;

   signal color_readAddr      : unsigned(7 downto 0) := (others => '0');
   signal color_readData      : std_logic_vector(23 downto 0) := (others => '0');
   signal color_readData_1    : std_logic_vector(23 downto 0) := (others => '0');
   signal color_readNext      : std_logic := '0';
   signal color_readValid     : std_logic := '0';
   -- mdec-bytes: output bytes in the colour RAM (256 x 8 write, 64 x 32 read)
   signal pk_we       : std_logic := '0';
   signal pk_waddr    : unsigned(7 downto 0) := (others => '0');
   signal pk_wdata    : std_logic_vector(7 downto 0) := (others => '0');
   signal pk_cnt      : unsigned(7 downto 0) := (others => '0');
   signal pk_ph       : unsigned(1 downto 0) := "00";   -- 1: G next, 2: B next
   signal pk_m15      : std_logic := '0';
   signal pk_flip     : std_logic := '0';
   signal pk_r5       : std_logic_vector(4 downto 0) := (others => '0');
   signal pk_ghi      : std_logic_vector(1 downto 0) := (others => '0');
   signal pk_nib      : std_logic_vector(3 downto 0) := (others => '0');
   signal pk_q        : std_logic_vector(31 downto 0);
   signal pk_raddr    : unsigned(5 downto 0) := (others => '1');
   signal pk_mode     : std_logic_vector(1 downto 0) := "00";
   signal pk_act      : std_logic := '0';
   signal pk_oph      : unsigned(2 downto 0) := (others => '0');
   signal pk_s_lo     : std_logic := '0';
   signal pk_b_lo     : std_logic := '0';
   signal pk_word     : std_logic;

   type tcolormapState is
   (
      COLORMAP_IDLE,
      COLORMAP_4_1,
      COLORMAP_4_2,
      COLORMAP_4_3,
      COLORMAP_4_4,
      COLORMAP_4_5,
      COLORMAP_4_6,
      COLORMAP_4_7,
      COLORMAP_4_8,
      COLORMAP_8_1,
      COLORMAP_8_2,
      COLORMAP_8_3,
      COLORMAP_8_4,
      COLORMAP_16_1,
      COLORMAP_16_2,
      COLORMAP_24_1,
      COLORMAP_24_2,
      COLORMAP_24_3,
      COLORMAP_24_4
   );
   signal colormapState       : tcolormapState := COLORMAP_IDLE;

   signal fifoOut_done        : std_logic := '0';

   -- mdec-ps1-buffering (scripts/model_mdec_ps1_buffering.py)
   signal ps1_inLevel     : unsigned(7 downto 0) := (others => '0');   -- words in FifoIn
   signal ps1_total       : unsigned(15 downto 0) := (others => '0');  -- words of the decode command
   signal ps1_taken       : unsigned(15 downto 0) := (others => '0');  -- words the run-length stage took
   signal ps1_received    : unsigned(16 downto 0);
   signal ps1_chunkOK     : std_logic;
   signal ps1_go          : std_logic;
   signal ps1_starved     : std_logic;   -- no output can come without new input
   signal ps1_rlDone      : unsigned(1 downto 0) := (others => '0');   -- blocks completed by the run-length stage
   signal ps1_accepted    : unsigned(1 downto 0) := (others => '0');   -- blocks accepted by the IDCT stage
   signal ps1_queued      : unsigned(1 downto 0);
   signal ps1_stalled     : std_logic;
   signal ps1_blockStart  : std_logic := '1';
   signal ps1_seq         : unsigned(2 downto 0) := (others => '0');   -- block the IDCT stage waits for
   signal ps1_seqNext     : unsigned(2 downto 0);
   signal ps1_accWords    : unsigned(7 downto 0) := (others => '0');
   signal ps1_wrWords     : unsigned(7 downto 0) := (others => '0');
   signal ps1_buffer      : unsigned(7 downto 0);
   signal ps1_outCnt      : unsigned(8 downto 0) := (others => '0');   -- words in FifoOut
   signal ps1_big         : std_logic;                       -- DMA 1 blocks over 32 words
   signal ps1_reqWords    : unsigned(8 downto 0);            -- words certain before the DMA 1 request
   signal ps1_limit       : unsigned(9 downto 0);            -- output FIFO hold
   signal ps1_wdCnt       : unsigned(11 downto 0) := (others => '0');
   signal ps1_noStall     : std_logic := '0';
   signal ps1_inflight    : unsigned(2 downto 0) := (others => '0');   -- words whose last read is issued
   signal ps1_blockWords  : unsigned(7 downto 0);
   signal ps1_chromaMax   : unsigned(7 downto 0);
   signal ps1_reqMin      : unsigned(7 downto 0);
   signal ps1_isY         : std_logic;
   signal ps1_accept      : std_logic;
   signal ps1_take        : std_logic;
   signal ps1_issue       : std_logic;
   signal ps1_produce     : std_logic;
   signal ps1_nextAddr    : unsigned(7 downto 0);
   signal ps1_inputDone   : std_logic;
   signal ps1_full        : std_logic;
   signal ps1_inReq       : std_logic;
   signal mdec_drop       : std_logic;   -- mdec-busy-drop: input dropped while the previous decode is busy
   signal ps1_avail       : unsigned(8 downto 0);
   -- mdec-req-early: ps1_outCnt + ps1_buffer as a register, and the request from it
   signal ps1_sum         : unsigned(8 downto 0) := (others => '0');
   signal ps1_sumAdd      : unsigned(8 downto 0);
   signal ps1_sumDec      : std_logic;
   signal ps1_req10       : signed(9 downto 0);
   signal ps1_thr1        : signed(9 downto 0);
   signal ps1_thr2        : signed(9 downto 0);
   signal ps1_geS0        : std_logic;
   signal ps1_geS1        : std_logic;
   signal ps1_geS2        : std_logic;
   signal ps1_geOut       : std_logic;
   signal ps1_availGE     : std_logic;
   signal dl_thr          : signed(9 downto 0);     -- mdec-dma-lean
   signal dl_lhs          : unsigned(8 downto 0);
   -- synthesis translate_off
   signal dl_offsetOld    : signed(7 downto 0);
   signal dl_availOld     : std_logic;
   -- synthesis translate_on
   -- synthesis translate_off
   signal ps1_reqOld      : std_logic;
   signal ps1_st27Old     : std_logic;
   -- synthesis translate_on
   signal ps1_queuedY     : unsigned(8 downto 0);
   signal ps1_queuedY2    : unsigned(8 downto 0);
   signal ps1_newCmd      : std_logic := '0';
   signal ps1_posBlk      : unsigned(1 downto 0) := (others => '0');
   signal ps1_posRow      : unsigned(2 downto 0) := (others => '0');
   signal ps1_posCol      : unsigned(2 downto 0) := (others => '0');
   signal ps1_remaining   : unsigned(16 downto 0);
   signal ps1_wdiff       : unsigned(17 downto 0);   -- mdec-words-adder: total - g - 1
   signal ps1_wge         : std_logic;               -- g >= total
   signal ps1_chunkSum    : unsigned(8 downto 0);
   -- synthesis translate_off
   signal wa_receivedOld, wa_remainingOld : unsigned(16 downto 0);
   signal wa_statusOld : std_logic_vector(15 downto 0);
   signal wa_chunkOld, wa_reqOld : std_logic;
   -- synthesis translate_on

   -- readback + registers
   signal MDECSTAT            : std_logic_vector(31 downto 0);
   signal MDECCONTROL         : std_logic_vector( 2 downto 0);

   -- savestates
   type t_ssarray is array(0 to 1) of std_logic_vector(31 downto 0);
   signal ss_in  : t_ssarray  := (others => (others => '0'));
   signal ss_out : t_ssarray  := (others => (others => '0'));

   signal RamSSaddrA          : unsigned(5 downto 0) := (others => '0');
   signal RamSSdataA          : std_logic_vector(31 downto 0) := (others => '0');
   signal RamSSwrite          : std_logic := '0';
   signal RamSSaddrB          : unsigned(5 downto 0) := (others => '0');
   signal RamSSdataB          : std_logic_vector(31 downto 0);

   signal ram_SSrden          : std_logic;

   signal ss_timeout          : unsigned(23 downto 0);

   -- mdec-ps1-exact: upstream's 17-bit colour sum v = 256 Y + product, from c = product >> 7 (f = floor(v / 256))
   function ps1_colour(y : signed(7 downto 0); c : signed(9 downto 0); m15 : std_logic) return std_logic_vector is
      variable f, r : signed(9 downto 0);
      variable rounding : signed(9 downto 0);
      variable o : std_logic_vector(7 downto 0);
   begin
      f := resize(y, 10) + shift_right(c, 1);
      rounding := (others => '0');
      rounding(2) := m15;
      rounding(0) := c(0) and not m15;
      r := f + rounding;

      -- An overflowing 17-bit sum wraps to the opposite signed extreme.
      if f(9) /= f(8) then
         o := f(8) & (6 downto 0 => f(9));
      elsif r(9) /= r(7) or r(8) /= r(7) then
         o := r(9) & (6 downto 0 => not r(9));
      else
         o := std_logic_vector(r(7 downto 0));
      end if;

      -- Clamping to eight bits then discarding the low three bits is
      -- equivalent to dividing by eight then clamping to five bits.
      if m15 = '1' then o(2 downto 0) := "000"; end if;
      return o;
   end function;
   function roundUp8to5(data : std_logic_vector(7 downto 0)) return std_logic_vector is
   begin
      if (data(7 downto 3) /= "11111" and data(2) = '1') then
         return std_logic_vector(unsigned(data(7 downto 3)) + 1);
      else
         return data(7 downto 3);
      end if;
   end function;

   -- mdec-rom-logic: tables as logic, not a RAM block each (prepare_mdec_rom_logic.py)
   attribute altera_attribute : string;
   attribute altera_attribute of arch : architecture is "-name AUTO_ROM_RECOGNITION OFF";

begin

   chroma_cr_enable <= '1' when reset_calc='0' and ce='1' and colorState=COLOR_READ1 else '0';
   chroma_cb_enable <= '1' when reset_calc='0' and ce='1' and colorState=COLOR_READ2 else '0';
   chroma_rom: psx_mdec_chroma_rom port map(clk=>clk2x,
      cr_enable=>chroma_cr_enable,cb_enable=>chroma_cb_enable,address=>idct_readData,
      cr_q=>color_cr_q,cb_q=>color_cb_q);

   idct_mac_enable <= ce and not reset_calc;
   idct_sum <= signed(idct_mac_sum) - resize(ps1_d, 31);   -- mdec-ps1-arith (DSP-free)
   process (clk2x)
   begin
      if rising_edge(clk2x) then
         if idct_mac_enable = '1' then   -- beside the DSP's operand registers
            ps1_la0 <= unsigned(idct_calcP_mul11(9 downto 0)); ps1_lb0 <= unsigned(idct_calcP_mul12(9 downto 0));
            ps1_la1 <= unsigned(idct_calcP_mul21(9 downto 0)); ps1_lb1 <= unsigned(idct_calcP_mul22(9 downto 0));
            ps1_l0 <= unsigned(idct_calcP_mul11(9 downto 0)) * unsigned(idct_calcP_mul12(9 downto 0));   -- mdec-mac-hold
            ps1_l1 <= unsigned(idct_calcP_mul21(9 downto 0)) * unsigned(idct_calcP_mul22(9 downto 0));
            ps1_n0 <= idct_calcP_mul11(15) xor idct_calcP_mul12(15);
            ps1_n1 <= idct_calcP_mul21(15) xor idct_calcP_mul22(15);
         end if;
         if idct_mac_enable = '1' and idct_calc1_ena = '1' then   -- beside the DSP's accumulator
            if idct_calc1_first = '1' then
               ps1_d <= ps1_dpre(idct_calc1_stage) + ps1_corr(ps1_l0, ps1_n0, idct_calc1_stage) + ps1_corr(ps1_l1, ps1_n1, idct_calc1_stage);
            else
               ps1_d <= ps1_d + ps1_corr(ps1_l0, ps1_n0, idct_calc1_stage) + ps1_corr(ps1_l1, ps1_n1, idct_calc1_stage);
            end if;
         end if;
      end if;
   end process;
   idctmac : psx_mdec_idct_mac port map (
      clk => clk2x, enable => idct_mac_enable,
      valid => idct_calcP_ena, first => idct_calcP_first,   -- mdec-mac-hold: the wrapper adds at the P edge
      a0 => std_logic_vector(idct_calcP_mul11),
      b0 => std_logic_vector(idct_calcP_mul12),
      a1 => std_logic_vector(idct_calcP_mul21),
      b1 => std_logic_vector(idct_calcP_mul22), sum => idct_mac_sum);
   -- synthesis translate_off
   process(clk2x)
   begin
      if rising_edge(clk2x) then
         if ce = '1' and reset_calc = '0' and idct_calc2_ena = '1' then
            assert idct_sum = ps1_scaled(idct_sum_expected, idct_calc2_stage)   -- mdec-ps1-arith (DSP-free)
               report "MDEC DSP accumulator differs from original" severity failure;
         end if;
         if idct_mac_enable = '1' and idct_calcP_ena = '1' then
            assert resize(resize(idct_calcP_mul12,13),16) = idct_calcP_mul12
               and resize(resize(idct_calcP_mul22,13),16) = idct_calcP_mul22
               report "MDEC scale coefficient exceeds its source range" severity failure;
         end if;
      end if;
   end process;
   -- synthesis translate_on

   FifoIn_Din <= dma_writedata when (dma_write = '1') else bus_dataWrite;
   FifoIn_Wr  <= ce when ((bus_write = '1' and bus_addr = x"0") or dma_write = '1') else '0';
   mdec_drop  <= '1' when (receiveState = RECEIVE_IDLE and MDECSTAT(29) = '1') else '0';   -- mdec-busy-drop

   ififoIn: entity mem.SyncFifoFallThrough
   generic map
   (
      SIZE             => 128,
      DATAWIDTH        => 32,
      NEARFULLDISTANCE => 96
   )
   port map
   (
      clk      => clk1x,
      reset    => reset_calc,

      Din      => FifoIn_Din,
      Wr       => FifoIn_Wr,
      Full     => open,
      NearFull => FifoIn_NearFull,

      Dout     => FifoIn_Dout,
      Rd       => FifoIn_Rd,
      Empty    => FifoIn_Empty
   );

   FifoIn_Rd  <= '0' when (rlFinishPend = '1') else   -- mdec-coeff64: no input in the block-end cycle
                 '1' when (FifoIn_Empty = '0' and mdec_drop = '1') else   -- mdec-busy-drop
                 '1' when (FifoIn_Empty = '0' and receiveState = RECEIVE_IDLE and FifoIn_Dout(31 downto 29) = "001") else
                 '1' when (FifoIn_Empty = '0' and receiveState = RECEIVE_IDLE and FifoIn_Dout(31 downto 29) = "010") else
                 '1' when (FifoIn_Empty = '0' and receiveState = RECEIVE_IDLE and FifoIn_Dout(31 downto 29) = "011") else
                 '1' when (FifoIn_Empty = '0' and receiveState = RECEIVE_IDLE and ps1_total /= ps1_taken) else   -- mdec-words-remain
                 '1' when (FifoIn_Empty = '0' and receiveState = RECEIVE_YUV) else
                 '1' when (FifoIn_Empty = '0' and receiveState = RECEIVE_SCALE) else
                 '1' when (FifoIn_Empty = '0' and receiveState = RECEIVE_BLOCK and decodeDone = '0' and fifoSecondAvail = '1' and ps1_go = '1') else
                 '0';

   RLdata <= FifoIn_Dout(15 downto 0) when fifoSecondAvail = '0' else FifoIn_Dout(31 downto 16);


   ss_out(0)               <= MDECSTAT;
   ss_out(1)(31 downto 29) <= MDECCONTROL;
   ss_out(1)(28)           <= resetStatusCount;

   -- receive FIFO handling
   process (clk1x)
      variable nextCoeff : unsigned(6 downto 0);
      variable fin63     : boolean;   -- mdec-coeff64
   begin
      if rising_edge(clk1x) then

         reset_receive     <= '0';
         reset_calc        <= '0';

         RamYUVwrite       <= '0';
         RamSSwrite        <= '0';
         calcNextRL        <= '0';
         currentBlockDone  <= '0';
         ps1_newCmd        <= '0';
         scaleT_wren_a     <= '0';

         if (reset = '1') then

            reset_calc      <= '1';

            receiveState    <= RECEIVE_IDLE;
            fifoSecondAvail <= '0';
            currentBlock    <= (others => '0');
            currentCoeff    <= to_unsigned(64, 7);

            wordsRemain     <= (others => '0');
            ps1_total       <= (others => '0');   -- mdec-words-remain
            ps1_taken       <= (others => '0');
            rlFinishPend    <= '0';   -- mdec-coeff64

            MDECCONTROL     <= ss_in(1)(31 downto 29);
            resetStatusCount <= ss_in(1)(28);
            rec_bit15       <= ss_in(0)(23);
            rec_signed      <= ss_in(0)(24);
            rec_depth       <= ss_in(0)(26 downto 25);

         elsif (SS_wren = '1') then

            if (SS_Adr >= 16 and SS_Adr < 48) then
               RamYUVaddrA <= resize(SS_Adr - 16, 5);
               rx_word     <= SS_DataWrite;   -- mdec-in-word
               RamYUVwrite <= '1';
               RamSSaddrA  <= '0' & resize(SS_Adr - 16, 5);
               RamSSwrite  <= '1';
            end if;

            if (SS_Adr >= 64 and SS_Adr < 96) then
               scaleT_address_Wr  <= std_logic_vector(SS_Adr(4 downto 0)) & '0';
               rx_word            <= SS_DataWrite;   -- mdec-in-word
               scaleT_wren_a      <= '1';
               RamSSaddrA  <= '1' & resize(SS_Adr - 64, 5);
               RamSSwrite  <= '1';
            end if;

         elsif (ce = '1') then

            if (bus_write = '1' and bus_addr = x"4") then
               MDECCONTROL <= bus_dataWrite(31 downto 29);
               if (bus_dataWrite(31) = '1') then
                  reset_receive <= '1';
                  reset_calc    <= '1';
               end if;
            end if;

            fin63 := false;   -- mdec-coeff64
            if (rlFinishPend = '1') then   -- mdec-coeff64: the block end held back one cycle
               rlFinishPend     <= '0';
               currentBlockDone <= '1';
               currentCoeff     <= to_unsigned(64, 7);
               if (rlPendLast = '1' or rec_depth(1) = '0' or currentBlock = 5) then   -- mdec-ps1-buffering
                  currentBlock <= (others => '0');
               else
                  currentBlock <= currentBlock + 1;
               end if;
               ps1_rlDone       <= ps1_rlDone + 1;   -- mdec-ps1-buffering: no macroblock handshake
            else
            case (receiveState) is

               when RECEIVE_IDLE =>
                  if (FifoIn_Empty = '0' and mdec_drop = '0') then   -- mdec-busy-drop
                     if FifoIn_Rd = '1' then resetStatusCount <= '0'; end if;
                     rec_depth  <= FifoIn_Dout(28 downto 27);
                     rec_signed <= FifoIn_Dout(26);
                     rec_bit15  <= FifoIn_Dout(25);

                     case (FifoIn_Dout(31 downto 29)) is
                        when "001" => -- decode macroblock
                           receiveState <= RECEIVE_BLOCK;
                           wordsRemain  <= unsigned(FifoIn_Dout(15 downto 0));
                           decodeDone   <= '0';
                           ps1_total    <= unsigned(FifoIn_Dout(15 downto 0));
                           ps1_taken    <= (others => '0');
                           ps1_newCmd   <= '1';

                        when "010" => -- Set Quant Table
                           receiveState <= RECEIVE_YUV;
                           isColor      <= FifoIn_Dout(0);
                           recCount     <= (others => '0');
                           if (FifoIn_Dout(0) = '1') then
                              wordsRemain  <= to_unsigned(32, 16);
                              ps1_total    <= to_unsigned(32, 16);   -- mdec-words-remain
                           else
                              wordsRemain  <= to_unsigned(16, 16);
                              ps1_total    <= to_unsigned(16, 16);   -- mdec-words-remain
                           end if;
                           ps1_taken    <= (others => '0');          -- mdec-words-remain

                        when "011" => -- Set Scale Table
                           receiveState <= RECEIVE_SCALE;
                           recCount     <= (others => '0');
                           wordsRemain  <= to_unsigned(32, 16);
                           ps1_total    <= to_unsigned(32, 16);   -- mdec-words-remain
                           ps1_taken    <= (others => '0');

                        when others =>
                           if (wordsRemain > 0) then
                              wordsRemain <= wordsRemain - 1;
                           end if;
                           if (ps1_total /= ps1_taken) then ps1_taken <= ps1_taken + 1; end if;   -- mdec-words-remain

                     end case;
                  end if;

               when RECEIVE_YUV =>
                  if (FifoIn_Empty = '0') then
                     RamYUVaddrA <= recCount;
                     rx_word     <= FifoIn_Dout;   -- mdec-in-word
                     RamYUVwrite <= '1';
                     RamSSaddrA  <= '0' & recCount;
                     RamSSwrite  <= '1';
                     recCount    <= recCount + 1;
                     if ((isColor = '1' and recCount = 31) or (isColor = '0' and recCount = 15)) then
                        receiveState <= RECEIVE_IDLE;
                        wordsRemain  <= wordsRemain - 16; -- todo : this is very likely wrong, but emulators do it that way. need to verify
                        ps1_taken    <= to_unsigned(16, 16);   -- mdec-words-remain: total - 16
                     end if;
                  end if;

               when RECEIVE_SCALE =>
                  if (FifoIn_Empty = '0') then
                     scaleT_address_Wr  <= std_logic_vector(recCount) & '0';
                     rx_word            <= FifoIn_Dout;   -- mdec-in-word
                     scaleT_wren_a      <= '1';
                     RamSSaddrA  <= '1' & recCount;
                     RamSSwrite  <= '1';
                     recCount    <= recCount + 1;
                     if (recCount = 31) then
                        receiveState <= RECEIVE_IDLE;
                        wordsRemain  <= wordsRemain - 16; -- todo : this is very likely wrong, but emulators do it that way. need to verify
                        ps1_taken    <= to_unsigned(16, 16);   -- mdec-words-remain: total - 16
                     end if;
                  end if;

               when RECEIVE_BLOCK =>
                  if (decodeDone = '1' and fifoOut_done = '1') then
                     decodeDone   <= '0';
                     currentBlock <= (others => '0');
                  elsif (FifoIn_Empty = '0' and decodeDone = '0' and ps1_go = '1') then

                     currentData <= signed(RLdata(9 downto 0));
                     if (currentCoeff = 64) then
                        if (RLdata /= x"FE00") then
                           currentCoeff  <= (others => '0');
                           currentQScale <= unsigned(RLdata(15 downto 10));
                           calcNextRL    <= '1';
                        end if;
                     else
                        nextCoeff    := currentCoeff + unsigned(RLdata(15 downto 10)) + 1;
                        currentCoeff <= nextCoeff;
                        if (nextCoeff = 63) then -- mdec-coeff64: store index 63, end the block next cycle
                           fin63        := true;
                           calcNextRL   <= '1';
                           rlFinishPend <= '1';
                           rlPendLast   <= '0';
                           if ((rec_depth(1) = '1' and currentBlock = 5) or rec_depth(1) = '0') then
                              rlPendDone <= '1';
                           else
                              rlPendDone <= '0';
                           end if;
                        elsif (nextCoeff > 63) then -- RL finished
                           currentCoeff <= to_unsigned(64, 7);
                           if (rec_depth(1) = '1' and currentBlock /= 5) then
                              currentBlock <= currentBlock + 1;
                           else
                              currentBlock <= (others => '0');
                           end if;
                           currentBlockDone <= '1';
                           ps1_rlDone       <= ps1_rlDone + 1;
                        else
                           calcNextRL    <= '1';
                        end if;
                     end if;

                     if (fifoSecondAvail = '0') then
                        fifoSecondAvail <= '1';
                     else
                        fifoSecondAvail <= '0';
                        wordsRemain <= wordsRemain - 1;
                        ps1_taken   <= ps1_taken + 1;
                        if (ps1_taken + 1 = ps1_total) then -- only if at last block?   (mdec-words-remain: wordsRemain = 1)
                           receiveState <= RECEIVE_IDLE;
                           if (fin63) then   -- mdec-coeff64: index 63 stays for the calc stage
                              rlPendLast <= '1';
                           else
                              currentCoeff <= to_unsigned(64, 7);
                              currentBlock <= (others => '0');
                           end if;
                        end if;
                     end if;

                  end if;

            end case;
            end if;   -- mdec-coeff64

         end if;

         if (reset = '1' or reset_receive = '1') then
            ps1_rlDone      <= (others => '0');
         end if;

         if (reset_receive = '1') then
            resetStatusCount <= '1';
            rlFinishPend    <= '0';   -- mdec-coeff64
            receiveState    <= RECEIVE_IDLE;
            fifoSecondAvail <= '0';
            currentBlock    <= (others => '0');
            currentCoeff    <= to_unsigned(64, 7);
            wordsRemain     <= (others => '0');
            ps1_total       <= (others => '0');   -- mdec-words-remain
            ps1_taken       <= (others => '0');
            rec_bit15       <= '0';
            rec_signed      <= '0';
            rec_depth       <= "00";
         end if;

      end if;
   end process;

   iramYUV: entity mem.pocket_dpram_sdp   -- sdp-lines: A write only, B read only
   generic map
   (
      addr_width    => 5,
      data_width    => 32,
      narrow_bits   => 2
   )
   port map
   (
      clock_a     => clk1x,
      address_a   => std_logic_vector(RamYUVaddrA),
      data_a      => rx_word,
      wren_a      => (RamYUVwrite),

      clock_b     => clk1x,
      address_b   => std_logic_vector(RamYUVaddrB),
      data_b      => x"00",
      wren_b      => '0',
      q_b         => RamYUVdataB
   );

   RamYUVaddrB <= save_tap_adr when (save_tap_on = '1') else   -- save-mdec-tap
                  '0' & currentCoeff(5 downto 0) when (currentBlock >= 2 or rec_depth(1) = '0') else '1' & currentCoeff(5 downto 0);   -- mdec-mednafen: luminance table for monochrome

   iramSS: entity work.dpram_dif
   generic map
   (
      addr_width_a  => 6,
      data_width_a  => 32,
      addr_width_b  => 6,
      data_width_b  => 32
   )
   port map
   (
      clock_a     => clk1x,
      address_a   => std_logic_vector(RamSSaddrA),
      data_a      => rx_word,
      wren_a      => (RamSSwrite),

      clock_b     => clk1x,
      address_b   => std_logic_vector(RamSSaddrB),
      data_b      => x"00000000",
      wren_b      => '0',
      q_b         => RamSSdataB
   );

   RamSSaddrB <= (SS_Adr(5 downto 0) - 16) when SS_Adr < 64 else '1' & SS_Adr(4 downto 0);

   -- RL decoding
   process (clk1x)
      variable calcvalue : integer;
      variable dqFactor  : integer;                -- mdec-mednafen
      variable dqProduct : signed(23 downto 0);
      variable dqValue   : signed(15 downto 0);
   begin
      if rising_edge(clk1x) then

         -- get values from block ram
         calcBlockDone <= currentBlockDone;
         calcNowRL     <= calcNextRL;
         calcQScale    <= currentQScale;
         calcData      <= currentData;
         calcBlock     <= currentBlock;
         calcCoeff     <= currentCoeff(5 downto 0);
         if (currentQScale = 0) then   -- mdec-q0-raster (MDEC-01): no zigzag at qscale 0, as the reference PS1
            calcZigzag <= to_integer(currentCoeff(5 downto 0));
         else
            calcZigzag <= zigzag(to_integer(currentCoeff(5 downto 0)));
         end if;

         -- generate output value
         FifoRL_Wr <= '0';
         if (calcBlockDone = '1') then
            FifoRL_Wr      <= '1';
            FifoRL_Din(25) <= '1';
         elsif (calcNowRL = '1') then
            FifoRL_Wr <= '1';

            -- mdec-mednafen: DC factor = quant byte, AC factor = quant byte * qscale
            dqFactor := to_integer(unsigned(RamYUVdataB));
            if (calcCoeff > 0) then
               dqFactor := dqFactor * to_integer(calcQScale);
            end if;
            -- p * 16 + 8 (value < 0) or - 8 (value > 0), clamped to -16384..16383, as
            -- (p << 4) | 8 or ((p - 1) << 4) | 8 with the clamp tested on p; value * 32
            -- (never clamped) when the factor is 0
            dqProduct := to_signed(to_integer(calcData) * dqFactor, 24);
            if (calcCoeff > 0) then
               if (dqProduct >= 0) then dqProduct := dqProduct + 4; end if;   -- mdec-ps1-arith: x >= 0 rounds, x < 0 floors
               dqProduct := shift_right(dqProduct, 3);
            end if;
            if (calcQScale = 0) then   -- mdec-dc-q0: qscale 0, the DC included (mdec-ps1-exact: a zero factor gives 0)
               dqValue := resize(calcData, 11) & "00000";
            elsif (dqProduct < 0) then   -- mdec-ps1-arith: the bias follows the sign of the result
               if (dqProduct < -1024) then dqValue := to_signed(-16376, 16); else dqValue := dqProduct(11 downto 0) & "1000"; end if;
            elsif (dqProduct > 0) then
               if (dqProduct > 1024) then dqValue := to_signed(16376, 16); else dqValue := (dqProduct(11 downto 0) - 1) & "1000"; end if;
            else
               dqValue := (others => '0');
            end if;

            FifoRL_Din(15 downto 0) <= std_logic_vector(dqValue);

            FifoRL_Din(18 downto 16) <= std_logic_vector(calcBlock);
            FifoRL_Din(24 downto 19) <= std_logic_vector(to_unsigned(calcZigzag, 6));   -- mdec-mednafen: always zigzag

            FifoRL_Din(25) <= '0'; -- block not finished

         end if;

         if (reset_calc = '1') then
            FifoRL_Wr <= '0';
         end if;

      end if;
   end process;

   ififoRL: entity mem.SyncFifoFallThrough
   generic map
   (
      SIZE             => 512,
      DATAWIDTH        => 26,
      NEARFULLDISTANCE => 256
   )
   port map
   (
      clk      => clk2x,
      reset    => reset_calc,

      Din      => FifoRL_Din,
      Wr       => (FifoRL_Wr and clk2xIndex),
      Full     => open,
      NearFull => open,

      Dout     => FifoRL_Dout,
      Rd       => FifoRL_Rd,
      Empty    => FifoRL_Empty
   );

   FifoRL_Rd <= ps1_take;   -- mdec-ps1-buffering

   -- IDCT
   IDCTi_address_a <= std_logic_vector(to_unsigned(idct_u  * 8 + idct_x, 6)) when (idctState = IDCT_STAGE1) else FifoRL_Dout(24 downto 19);
   IDCTi_address_b <= std_logic_vector(to_unsigned(idct_u1 * 8 + idct_x, 6)) when (idctState = IDCT_STAGE1) else std_logic_vector(to_unsigned(idct_x * 8 + idct_y, 6));

   IDCTi_wren_a    <= ce when (ps1_take = '1' and FifoRL_Dout(25) = '0') else '0';
   IDCTi_wren_b    <= ce when (idctState = IDCT_STAGE2) else '0';

   IDCTi_data_a    <= FifoRL_Dout(15 downto 0);

   iIDCTiTable: entity work.dpram
   generic map ( addr_width => 6, data_width => 16)
   port map
   (
      clock_a     => clk2x,
      address_a   => IDCTi_address_a,
      data_a      => IDCTi_data_a,
      wren_a      => IDCTi_wren_a,
      q_a         => IDCTi_dataO_a,

      clock_b     => clk2x,
      address_b   => IDCTi_address_b,
      data_b      => (15 downto 0 => '0'),
      wren_b      => IDCTi_wren_b,
      q_b         => IDCTi_dataO_b
   );

-------------------------

   scaleT_address_a <= scaleT_address_WR(5 downto 1) & '1' when (clk2xIndex = '1') else scaleT_address_WR(5 downto 1) & '0';
   scaleT_data_a    <= rx_word(31 downto 16) when (clk2xIndex = '1') else rx_word(15 downto 0);   -- mdec-in-word

   -- u and u+1 differ in address bit 3. Move that bit to the narrow
   -- write port's lane position and return both coefficients together.
   iScalePairs: altsyncram
   generic map (
      address_reg_b => "CLOCK1", indata_reg_b => "CLOCK1",
      clock_enable_input_a => "NORMAL", clock_enable_input_b => "NORMAL",
      clock_enable_output_b => "BYPASS", outdata_reg_b => "UNREGISTERED",
      intended_device_family => "Cyclone V", operation_mode => "DUAL_PORT",
      ram_block_type => "M10K", power_up_uninitialized => "FALSE",
      numwords_a => 64, widthad_a => 6, width_a => 16,
      numwords_b => 32, widthad_b => 5, width_b => 32,
      width_byteena_a => 1, width_byteena_b => 1
   )
   port map (
      clock0 => clk2x, clock1 => clk2x,
      address_a => scaleT_address_a(5 downto 4) & scaleT_address_a(2 downto 0) & scaleT_address_a(3),
      data_a => scaleT_data_a, wren_a => scaleT_wren_a,
      address_b => scaleT1_address_b(5 downto 4) & scaleT1_address_b(2 downto 0),
      q_b => scale_pair_data
   );

   -- The save tap can select either column while the decoder is idle.
   process (clk2x)
   begin
      if rising_edge(clk2x) then
         scale_pair_lane <= scaleT1_address_b(3);
      end if;
   end process;

   scaleT1_data_b <= scale_pair_data(31 downto 16) when scale_pair_lane = '1' else scale_pair_data(15 downto 0);
   scaleT2_data_b <= scale_pair_data(31 downto 16);

   scaleT1_address_b <= std_logic_vector(save_tap_adr(6 downto 1)) when (save_tap_on = '1') else   -- save-mdec-tap
                        std_logic_vector(to_unsigned(idct_u  * 8 + idct_y, 6)) when (idctState = IDCT_STAGE1) else std_logic_vector(to_unsigned(idct_u  * 8 + idct_x, 6));
   save_tap_yuv <= RamYUVdataB;
   save_tap_scale <= scaleT1_data_b;
   save_tap_ctl <= MDECCONTROL(1 downto 0);   -- save-mdec-ctl
   idct_calc0_mul12  <= shift_right(signed(scaleT1_data_b), 3) when (idct_calc0_stage = '0') else shift_right(signed(scaleT1_data_b), 4);   -- mdec-ps1-exact
   idct_calc0_mul22  <= shift_right(signed(scaleT2_data_b), 3) when (idct_calc0_stage = '0') else shift_right(signed(scaleT2_data_b), 4);

-------------------------

   IDCTt_address_a <= std_logic_vector(resize(to_unsigned(idct_calc2_target2, 9), 6));   -- mdec-room: stage-0 target, bits 5:0
   IDCTt_wren_a    <= ce when (idct_calc2_ena = '1' and idct_calc2_last = '1' and idct_calc2_stage = '0') else '0';
   IDCTt_data_a    <= std_logic_vector(resize(idct_sum(26 downto 14), 16));   -- mdec-idct-wrap13: 13-bit store of the pass-1 sum >> 4 (sign-extended to 16), as on the PS1

   -- The second IDCT pass always reads adjacent even/odd columns.
   -- One wide read port returns both columns on the existing read edge.
   iIDCTtPairs: altsyncram
   generic map (
      address_reg_b => "CLOCK1", indata_reg_b => "CLOCK1",
      clock_enable_input_a => "NORMAL", clock_enable_input_b => "NORMAL",
      clock_enable_output_b => "BYPASS", outdata_reg_b => "UNREGISTERED",
      intended_device_family => "Cyclone V", operation_mode => "DUAL_PORT",
      ram_block_type => "M10K", power_up_uninitialized => "FALSE",
      numwords_a => 64, widthad_a => 6, width_a => 16,
      numwords_b => 32, widthad_b => 5, width_b => 32,
      width_byteena_a => 1, width_byteena_b => 1
   )
   port map (
      clock0 => clk2x, clock1 => clk2x,
      address_a => IDCTt_address_a, data_a => IDCTt_data_a, wren_a => IDCTt_wren_a,
      address_b => IDCTt_address_b1(5 downto 1), q_b => IDCTt_pair_data
   );

   IDCTt_address_b1 <= std_logic_vector(to_unsigned(idct_u + idct_y * 8, 6));
   IDCTt_dataO_b1 <= IDCTt_pair_data(15 downto 0);
   IDCTt_dataO_b2 <= IDCTt_pair_data(31 downto 16);

-------------------------

   idct_calc0_mul11 <= resize(signed(IDCTi_dataO_a), idct_calc0_mul11'length) when (idct_calc0_stage = '0') else signed(IDCTt_dataO_b1);
   idct_calc0_mul21 <= resize(signed(IDCTi_dataO_b), idct_calc0_mul11'length) when (idct_calc0_stage = '0') else signed(IDCTt_dataO_b2);

   process (clk2x)
      variable shifted : signed(16 downto 0);
      variable wrapped : signed(8 downto 0);   -- mdec-mednafen
      variable p2 : signed(17 downto 0);       -- mdec-ps1-exact
      variable r2 : signed(9 downto 0);
   begin
      if rising_edge(clk2x) then

         idct_write     <= '0';
         idct_done      <= '0';
         idct_calc0_ena <= '0';

         if (reset_calc = '1') then

            idctState    <= IDCT_IDLE;
            idct_pace    <= 0;   -- mdec-pace
            ps1_blockStart <= '1';
            ps1_accepted   <= (others => '0');
            ps1_seq        <= (others => '0');
            ps1_accWords   <= (others => '0');

         elsif (ce = '1') then

            if (idct_pace /= 0) then idct_pace <= idct_pace - 1; end if;   -- mdec-pace

            case (idctState) is

               when IDCT_IDLE =>
                  idct_wait_cnt <= 10;   -- mdec-pace: one wait for every depth (the block period sets throughput)

                  if (ps1_take = '1') then
                     if (ps1_blockStart = '1') then
                        ps1_blockStart <= '0';
                        ps1_accepted   <= ps1_accepted + 1;
                        ps1_seq        <= ps1_seqNext;
                        if (ps1_isY = '1') then ps1_accWords <= ps1_accWords + ps1_blockWords; end if;
                     end if;
                     if (FifoRL_Dout(25) = '1') then
                        ps1_blockStart <= '1';
                        idct_pace   <= 1023;   -- mdec-pace: this block's start
                        idctState   <= IDCT_STAGE1;
                        idct_x      <= 0;
                        idct_y      <= 0;
                        idct_u      <= 0;
                        idct_u1     <= 1;
                     else
                        if (unsigned(FifoRL_Dout(24 downto 19)) = 0) then
                           idct_block <= to_integer(unsigned(FifoRL_Dout(18 downto 16)));
                        end if;
                        -- synthesis translate_off
                        idct_input(to_integer(unsigned(FifoRL_Dout(24 downto 19)))) <= resize(signed(FifoRL_Dout(15 downto 0)), 11);
                        -- synthesis translate_on
                     end if;
                  end if;

               when IDCT_STAGE1 =>
                  idct_calc0_ena     <= '1';
                  idct_calc0_stage   <= '0';
                  --idct_calc0_mul11   <= resize(idct_input(idct_u * 8 + idct_x), idct_calc0_mul11'length);
                  --idct_calc0_mul12   <= scaleTable(idct_u * 8 + idct_y);
                  --idct_calc0_mul21   <= resize(idct_input(idct_u1 * 8 + idct_x), idct_calc0_mul11'length);
                  --idct_calc0_mul22   <= scaleTable(idct_u1 * 8 + idct_y);
                  idct_calc0_target2 <= idct_x + idct_y * 8;   -- mdec-room: one target pipeline
                  if (idct_u = 0) then idct_calc0_first <= '1'; else idct_calc0_first <= '0'; end if;
                  if (idct_u = 6) then idct_calc0_last  <= '1'; else idct_calc0_last  <= '0'; end if;

                  if (idct_u < 6) then
                     idct_u  <= idct_u  + 2;
                     idct_u1 <= idct_u1 + 2;
                  else
                     idct_u  <= 0;
                     idct_u1 <= 1;
                     if (idct_y < 7) then
                        idct_y <= idct_y + 1;
                     else
                        idct_y <= 0;
                        if (idct_x < 7) then
                           idct_x <= idct_x + 1;
                        else
                           idct_x <= 0;
                           idctState <= IDCT_STAGE2;
                        end if;
                     end if;
                  end if;

               when IDCT_STAGE2 =>
                  idct_calc0_ena     <= '1';
                  idct_calc0_stage   <= '1';
                  --idct_calc0_mul11   <= idct_temp(idct_u + idct_y * 8);
                  --idct_calc0_mul12   <= scaleTable(idct_u * 8 + idct_x);
                  --idct_calc0_mul21   <= idct_temp(idct_u1 + idct_y * 8);
                  --idct_calc0_mul22   <= scaleTable(idct_u1 * 8 + idct_x);
                  idct_calc0_target2 <= idct_x + idct_y * 8 + idct_block * 64;
                  if (idct_u = 0) then idct_calc0_first <= '1'; else idct_calc0_first <= '0'; end if;
                  if (idct_u = 6) then idct_calc0_last  <= '1'; else idct_calc0_last  <= '0'; end if;

                  if (idct_u < 6) then
                     idct_u  <= idct_u  + 2;
                     idct_u1 <= idct_u1 + 2;
                  else
                     idct_u  <= 0;
                     idct_u1 <= 1;
                     if (idct_y < 7) then
                        idct_y <= idct_y + 1;
                     else
                        idct_y <= 0;
                        if (idct_x < 7) then
                           idct_x <= idct_x + 1;
                        else
                           idct_x <= 0;
                           idctState <= IDCT_IDLE;
                           if (rec_depth(1) = '0' or idct_block >= 2) then   -- mdec-ps1-buffering: each Y block
                              idctState <= IDCT_WAIT;
                              if (rec_depth(1) = '1' and idct_block /= 5) then
                                 idct_wait_cnt <= 10;
                              end if;
                           end if;
                        end if;
                     end if;
                  end if;

                  -- synthesis translate_off
                  idct_input(idct_x * 8 + idct_y) <= (others => '0'); -- clear table here for next usage
                  -- synthesis translate_on

               when IDCT_WAIT =>
                  if (idct_wait_cnt > 0) then
                     idct_wait_cnt <= idct_wait_cnt - 1;
                  else
                     idctState <= IDCT_IDLE;
                     idct_done <= '1';
                  end if;


            end case;

            -- calculation pipeline -> pipeline delay can be ignored as following stages don't read last written value early
            -- stage 0 multiply
            idct_calcP_ena      <= idct_calc0_ena;
            idct_calcP_stage    <= idct_calc0_stage;
            idct_calcP_target2  <= idct_calc0_target2;
            idct_calcP_first    <= idct_calc0_first;
            idct_calcP_last     <= idct_calc0_last;
            idct_calcP_mul11    <= idct_calc0_mul11;
            idct_calcP_mul12    <= idct_calc0_mul12;
            idct_calcP_mul21    <= idct_calc0_mul21;
            idct_calcP_mul22    <= idct_calc0_mul22;

            idct_calc1_ena     <= idct_calcP_ena;
            idct_calc1_stage   <= idct_calcP_stage;
            idct_calc1_target2 <= idct_calcP_target2;
            idct_calc1_first   <= idct_calcP_first;
            idct_calc1_last    <= idct_calcP_last;
-- synthesis translate_off
            idct_calc1_mul1    <= idct_calcP_mul11 * idct_calcP_mul12;
-- synthesis translate_on
-- synthesis translate_off
            idct_calc1_mul2    <= idct_calcP_mul21 * idct_calcP_mul22;
-- synthesis translate_on
            idct_calc1_swap    <= idct_done;

            -- stage 1 add sum
            idct_calc2_ena     <= idct_calc1_ena;
            idct_calc2_stage   <= idct_calc1_stage;
            idct_calc2_last    <= idct_calc1_last;
            idct_calc2_target2 <= idct_calc1_target2;
            idct_calc2_swap    <= idct_calc1_swap;
-- synthesis translate_off
            if (idct_calc1_ena = '1') then
               if (idct_calc1_first = '1') then
                  idct_sum_expected <= resize(ps1_pre(idct_calc1_stage) + ps1_term(idct_calc1_mul1, idct_calc1_stage) + ps1_term(idct_calc1_mul2, idct_calc1_stage), 31);   -- mdec-ps1-arith
               else
                  idct_sum_expected <= idct_sum_expected + resize(ps1_term(idct_calc1_mul1, idct_calc1_stage) + ps1_term(idct_calc1_mul2, idct_calc1_stage), 31);   -- mdec-ps1-arith
               end if;
            end if;


-- synthesis translate_on

            -- stage 2 write
            -- mdec-ps1-buffering: one result buffer (the block buffer gates acceptance)

            if (idct_calc2_ena = '1' and idct_calc2_last = '1') then
               if (idct_calc2_stage = '0') then
               else
                  idct_target <= idct_buffer & to_unsigned(idct_calc2_target2, 9);
                  idct_write  <= '1';
                  p2 := resize(idct_sum(23 downto 7), 18) + 128;   -- mdec-ps1-exact: (sext17(S) + 128) >> 8, clamped
                  r2 := p2(17 downto 8);
                  if (r2 < -128) then
                     idct_resultClip <= to_signed(-128, 8);
                  elsif (r2 > 127) then
                     idct_resultClip <= to_signed(127, 8);
                  else
                     idct_resultClip <= resize(r2, 8);
                  end if;

               end if;
            end if;

         end if;

      end if;
   end process;

   iramIDCTResult: entity work.pocket_dpram_sdp
   generic map
   (
      addr_width => 10,
      data_width => 8
   )
   port map
   (
      clock_a     => clk2x,
      clken_a     => '1',
      address_a   => std_logic_vector(idct_target),
      data_a      => std_logic_vector(idct_resultClip),
      wren_a      => idct_write,

      clock_b     => clk2x,
      address_b   => std_logic_vector(idct_readAddr),
      data_b      => x"00",
      wren_b      => '0',
      q_b         => idct_readData
   );

   idct_readAddr <= color_buffer & to_unsigned(color_bwAddr, 9) when (colorState = COLOR_BW_READ) else
                    color_buffer & "000" & to_unsigned((color_x + color_xBase) / 2 + ((color_y + color_yBase) / 2) * 8, 6) when (colorState = COLOR_READ0) else
                    color_buffer & "001" & to_unsigned((color_x + color_xBase) / 2 + ((color_y + color_yBase) / 2) * 8, 6) when (colorState = COLOR_READ1) else
                    color_buffer & to_unsigned(color_block, 3) & to_unsigned(color_x + color_y * 8, 6);

   -- Color
   process (clk2x)
      variable conv_R   : signed(16 downto 0);
      variable chroma_green : signed(13 downto 0);
      variable conv_G   : signed(16 downto 0);
      variable conv_B   : signed(16 downto 0);
      variable mix_R    : signed(9 downto 0);
      variable mix_G    : signed(9 downto 0);
      variable mix_B    : signed(9 downto 0);
      variable final_R  : signed(8 downto 0);
      variable final_G  : signed(8 downto 0);
      variable final_B  : signed(8 downto 0);
      variable bwValue  : signed(8 downto 0);   -- mdec-mednafen
      variable cR, cG, cB : std_logic_vector(7 downto 0);   -- mdec-ps1-exact
   begin
      if rising_edge(clk2x) then

         color_write <= '0';
         color_done  <= '0';

         if (reset_calc = '1') then

            colorState    <= COLOR_IDLE;

         elsif (ce = '1') then

            case (colorState) is

               when COLOR_IDLE =>
                  if (idct_done = '1') then
                     color_buffer <= idct_buffer;
                     if (rec_depth(1) = '1') then
                        color_block <= idct_block;
                        colorState  <= COLOR_SELECTBLOCK;
                        color_x     <= 0;
                        color_y     <= 0;
                     else
                        colorState   <= COLOR_BW_READ;
                        color_bwAddr <= 0;
                     end if;
                  end if;

               when COLOR_SELECTBLOCK =>
                  colorState  <= COLOR_READ0;
                  color_xBase <= 0;
                  color_yBase <= 0;
                  case (color_block) is
                     when 3 => color_xBase <= 8;
                     when 4 => color_yBase <= 8;
                     when 5 => color_xBase <= 8; color_yBase <= 8;
                     when others => null;
                  end case;

               when COLOR_READ0 =>
                  colorState <= COLOR_READ1;

               when COLOR_READ1 =>
                  colorState   <= COLOR_READ2;


               when COLOR_READ2 =>
                  colorState   <= COLOR_READ3;


               when COLOR_READ3 =>
                  colorState   <= COLOR_CALC;
                  color_read_Y <= signed(idct_readData);
                  color_conv_R <= signed(color_cr_q(22 downto 13));
                  chroma_green := shift_left(resize(signed(color_cr_q(12 downto 0)),14),2) +   -- mdec-ps1-exact: (-88 Cb + ((-183 Cr) & ~31)) / 8
                     resize(signed(color_cb_q(11 downto 0)),14);
                  color_conv_G <= chroma_green(13 downto 4);
                  color_conv_B <= signed(color_cb_q(21 downto 12));

               when COLOR_CALC =>
                  mix_R := resize(color_read_Y,10) + resize(color_conv_R(9 downto 1),10) + resize(signed('0' & color_conv_R(0 downto 0)),10);   -- + bit 7: (p + 128) >> 8
                  mix_G := resize(color_read_Y,10) + resize(color_conv_G(9 downto 1),10) + resize(signed'('0' & (color_conv_G(0) and not (rec_depth(1) and rec_depth(0)))),10);   -- RGB555 rounds green in the packer
                  mix_B := resize(color_read_Y,10) + resize(color_conv_B(9 downto 1),10) + resize(signed('0' & color_conv_B(0 downto 0)),10);   -- + bit 7: (p + 128) >> 8
                  -- mdec-mednafen: wrap to 9 bits, then clamp
                  final_R := mix_R(8 downto 0); final_G := mix_G(8 downto 0); final_B := mix_B(8 downto 0);
                  if (final_R(8) /= final_R(7)) then
                     final_R(6 downto 0) := (others => not final_R(8));
                  end if;
                  final_R(7) := final_R(8) xor ((rec_depth(1) and rec_depth(0)) or not rec_signed);
                  if (final_G(8) /= final_G(7)) then
                     final_G(6 downto 0) := (others => not final_G(8));
                  end if;
                  final_G(7) := final_G(8) xor ((rec_depth(1) and rec_depth(0)) or not rec_signed);
                  if (final_B(8) /= final_B(7)) then
                     final_B(6 downto 0) := (others => not final_B(8));
                  end if;
                  final_B(7) := final_B(8) xor ((rec_depth(1) and rec_depth(0)) or not rec_signed);

                  color_write  <= '1';
                  color_addr   <= to_unsigned(color_x + color_y * 8, 8);
                  cR := ps1_colour(color_read_Y, color_conv_R, rec_depth(1) and rec_depth(0));   -- mdec-ps1-exact
                  cG := ps1_colour(color_read_Y, color_conv_G, rec_depth(1) and rec_depth(0));
                  cB := ps1_colour(color_read_Y, color_conv_B, rec_depth(1) and rec_depth(0));
                  cR(7) := cR(7) xor ((rec_depth(1) and rec_depth(0)) or not rec_signed);
                  cG(7) := cG(7) xor ((rec_depth(1) and rec_depth(0)) or not rec_signed);
                  cB(7) := cB(7) xor ((rec_depth(1) and rec_depth(0)) or not rec_signed);
                  color_result( 7 downto  0) <= cR;
                  color_result(15 downto  8) <= cG;
                  color_result(23 downto 16) <= cB;

                  colorState <= COLOR_READ0;
                  if (color_x < 7) then
                     color_x <= color_x + 1;
                  else
                     color_x <= 0;
                     if (color_y < 7) then
                        color_y <= color_y + 1;
                     else
                        color_y <= 0;
                        colorState <= COLOR_IDLE;
                        color_done <= '1';
                     end if;
                  end if;

               when COLOR_BW_READ =>
                  colorState <= COLOR_BW_WRITE;

               when COLOR_BW_WRITE =>
                  color_write  <= '1';
                  color_addr   <= to_unsigned(color_bwAddr, 8);
                  -- mdec-mednafen: 8-bit y, 4-bit (y + 8) capped at 127; top bit flipped unless signed
                  bwValue := resize(signed(idct_readData), 9);
                  if (rec_depth(0) = '0') then
                     bwValue := bwValue + 8;
                     if (bwValue > 127) then bwValue := to_signed(127, 9); end if;
                  end if;
                  if (rec_signed = '0') then bwValue(7) := not bwValue(7); end if;
                  color_result <= x"0000" & std_logic_vector(bwValue(7 downto 0));
                  if (color_bwAddr = 63) then
                     colorState   <= COLOR_IDLE;
                     color_done <= '1';
                  else
                     color_bwAddr <= color_bwAddr + 1;
                     colorState   <= COLOR_BW_READ;
                  end if;

            end case;

         end if;

      end if;
   end process;

   -- mdec-bytes: one colour unit for R, G and B, and the bytes of the output words
   process (clk2x)
      variable c       : std_logic_vector(7 downto 0);
      variable m15     : std_logic;
      variable flip    : std_logic;
      variable conv    : signed(9 downto 0);
      variable bwValue : signed(8 downto 0);
      variable we      : std_logic;
      variable wd      : std_logic_vector(7 downto 0);
   begin
      if rising_edge(clk2x) then
         pk_we <= '0';
         if (reset_calc = '1') then
            pk_ph  <= "00";
            pk_cnt <= (others => '0');
         elsif (ce = '1') then
            we := '0'; wd := (others => '0');
            if (pk_ph = "00") then
               m15 := rec_depth(1) and rec_depth(0); flip := m15 or not rec_signed; conv := color_conv_R;
            else
               m15 := pk_m15; flip := pk_flip;
               if (pk_ph = "01") then conv := color_conv_G; else conv := color_conv_B; end if;
            end if;
            c := ps1_colour(color_read_Y, conv, m15);
            c(7) := c(7) xor flip;
            if (pk_ph = "00") then
               if (colorState = COLOR_CALC) then
                  pk_m15 <= m15; pk_flip <= flip; pk_ph <= "01";
                  if (m15 = '1') then pk_r5 <= c(7 downto 3); else we := '1'; wd := c; end if;
               end if;
            elsif (pk_ph = "01") then
               pk_ph <= "10";
               if (m15 = '1') then we := '1'; wd := c(5 downto 3) & pk_r5; pk_ghi <= c(7 downto 6); else we := '1'; wd := c; end if;
            else
               pk_ph <= "00";
               if (m15 = '1') then we := '1'; wd := '0' & c(7 downto 3) & pk_ghi; else we := '1'; wd := c; end if;
            end if;
            if (colorState = COLOR_BW_WRITE) then
               bwValue := resize(signed(idct_readData), 9);
               if (rec_depth(0) = '0') then
                  bwValue := bwValue + 8;
                  if (bwValue > 127) then bwValue := to_signed(127, 9); end if;
               end if;
               if (rec_signed = '0') then bwValue(7) := not bwValue(7); end if;
               if (rec_depth(0) = '1') then
                  we := '1'; wd := std_logic_vector(bwValue(7 downto 0));
               elsif (color_bwAddr mod 2 = 0) then
                  pk_nib <= std_logic_vector(bwValue(7 downto 4));
               else
                  we := '1'; wd := std_logic_vector(bwValue(7 downto 4)) & pk_nib;
               end if;
            end if;
            pk_we <= we; pk_wdata <= wd; pk_waddr <= pk_cnt;
            if (colorState = COLOR_IDLE and idct_done = '1') then
               pk_cnt <= (others => '0');
            elsif (we = '1') then
               pk_cnt <= pk_cnt + 1;
            end if;
         end if;
      end if;
   end process;

   ipkram : altsyncram
   generic map (
      address_reg_b => "CLOCK1", clock_enable_input_a => "NORMAL", clock_enable_input_b => "NORMAL",
      clock_enable_output_a => "BYPASS", clock_enable_output_b => "BYPASS", indata_reg_b => "CLOCK1",
      intended_device_family => "Cyclone V", lpm_type => "altsyncram",
      numwords_a => 256, numwords_b => 64, operation_mode => "DUAL_PORT", ram_block_type => "M10K",
      outdata_aclr_a => "NONE", outdata_aclr_b => "NONE", outdata_reg_a => "UNREGISTERED", outdata_reg_b => "UNREGISTERED",
      power_up_uninitialized => "FALSE", read_during_write_mode_mixed_ports => "DONT_CARE",
      widthad_a => 8, widthad_b => 6, width_a => 8, width_b => 32, width_byteena_a => 1, width_byteena_b => 1,
      wrcontrol_wraddress_reg_b => "CLOCK1"
   )
   port map (
      clock0 => clk2x, clock1 => clk2x, clocken0 => '1', clocken1 => '1',
      address_a => std_logic_vector(pk_waddr), data_a => pk_wdata, wren_a => pk_we,
      address_b => std_logic_vector(pk_raddr), data_b => (31 downto 0 => '0'), wren_b => '0',
      q_b => pk_q
   );

   -- mdec-bytes: the issue that completes an output word, under the depth taken at the output start
   pk_word <= '1' when (ps1_issue = '1' and ((pk_mode = "11" and ps1_nextAddr(0) = '1') or
                        (pk_mode = "10" and ps1_nextAddr(1 downto 0) /= "00") or
                        (pk_mode = "01" and ps1_nextAddr(1 downto 0) = "11") or
                        (pk_mode = "00" and ps1_nextAddr(2 downto 0) = "111"))) else '0';

   -- Output
   process (clk2x)
      variable color_round16_r : std_logic_vector(4 downto 0);
      variable color_round16_g : std_logic_vector(4 downto 0);
      variable color_round16_b : std_logic_vector(4 downto 0);
   begin
      if rising_edge(clk2x) then

         FifoOut_Wr      <= '0';
         color_readNext  <= '0';
         color_readValid <= color_readNext;

         if (decodeDone = '0') then
            fifoOut_done    <= '0';
         end if;

         if (reset_calc = '1') then

            outputState    <= OUTPUT_IDLE;
            pk_act         <= '0';   -- mdec-bytes

         elsif (ce = '1') then

            case (outputState) is

               when OUTPUT_IDLE =>
                  if (color_done = '1') then
                     outputState    <= OUTPUT_READ;
                     color_readAddr <= (others => '1');
                     pk_mode <= rec_depth; pk_act <= '1'; pk_oph <= (others => '0');   -- mdec-bytes
                     pk_raddr <= (others => '1');
                  end if;

               when OUTPUT_READ =>
                  if (ps1_issue = '1') then
                     color_readNext <= '1';
                     color_readAddr <= ps1_nextAddr;
                     if (pk_word = '1') then pk_raddr <= pk_raddr + 1; end if;   -- mdec-bytes
                     if (color_readAddr = 62) then
                        outputState    <= OUTPUT_IDLE;
                        fifoOut_done   <= '1';
                     end if;
                  end if;

            end case;

            -- mdec-bytes: the old packer's cadence; the word comes from the RAM
            if (pk_act = '1' and color_readValid = '1') then
               pk_oph <= pk_oph + 1;
               case (pk_mode) is
                  when "00" =>
                     if (pk_oph = 7) then FifoOut_Wr <= '1'; FifoOut_Din <= pk_q; end if;
                  when "01" =>
                     if (pk_oph(1 downto 0) = 3) then FifoOut_Wr <= '1'; FifoOut_Din <= pk_q; end if;
                  when "10" =>
                     if (pk_oph(1 downto 0) /= 0) then FifoOut_Wr <= '1'; FifoOut_Din <= pk_q; end if;
                  when others =>
                     if (pk_oph(0) = '0') then
                        pk_s_lo <= rec_signed; pk_b_lo <= rec_bit15;
                     else
                        FifoOut_Wr <= '1';
                        FifoOut_Din <= (rec_bit15 & (pk_q(30) xor rec_signed) & pk_q(29 downto 26) & (pk_q(25) xor rec_signed) &
                                        pk_q(24 downto 21) & (pk_q(20) xor rec_signed) & pk_q(19 downto 16) &
                                        pk_b_lo & (pk_q(14) xor pk_s_lo) & pk_q(13 downto 10) & (pk_q(9) xor pk_s_lo) &
                                        pk_q(8 downto 5) & (pk_q(4) xor pk_s_lo) & pk_q(3 downto 0));
                     end if;
               end case;
            end if;

         end if;

      end if;
   end process;

   ififoOut: entity mem.SyncFifoFallThrough
   generic map
   (
      SIZE             => 256,
      DATAWIDTH        => 32,
      NEARFULLDISTANCE => 3
   )
   port map
   (
      clk      => clk2x,
      reset    => reset_calc,

      Din      => FifoOut_Din,
      Wr       => FifoOut_Wr,
      Full     => open,
      NearFull => FifoOut_NearFull,

      Dout     => FifoOut_Dout,
      Rd       => FifoOut_Rd,
      Empty    => FifoOut_Empty
   );

   FifoOut_Rd <= (not clk2xIndex) when (FifoOut_Empty = '0' and bus_read = '1' and bus_addr(3 downto 2) = "00") else
                 (not clk2xIndex) when (FifoOut_Empty = '0' and dma_read = '1') else
                 '0';


   MDECSTAT(15 downto  0) <= x"0000" when resetStatusCount = '1' else
                               std_logic_vector(ps1_remaining(15 downto 0));   -- mdec-words-remain: wordsRemain - 1 (mdec-words-adder: every state)
   -- synthesis translate_off
   process (clk1x) begin
      if rising_edge(clk1x) then
         if (wordsRemain /= ps1_total - ps1_taken) then report "WR-DERIVE differs" severity warning; end if;
         if (resetStatusCount = '0' and receiveState /= RECEIVE_BLOCK and MDECSTAT(15 downto 0) /= std_logic_vector(wordsRemain - 1)) then
            report "WR-STATUS differs" severity warning; end if;
      end if;
   end process;
   -- synthesis translate_on
   MDECSTAT(18 downto 16) <= "100" when (ps1_seq = 0) else "101" when (ps1_seq = 1) else std_logic_vector(ps1_seq - 2);
   MDECSTAT(22 downto 19) <= "0000";
   MDECSTAT(23)           <= rec_bit15;
   MDECSTAT(24)           <= rec_signed;
   MDECSTAT(26 downto 25) <= rec_depth;
   MDECSTAT(27)           <= '1' when (MDECCONTROL(0) = '1' and (ps1_queued /= 0 or ps1_buffer > ps1_reqMin or
                                          (ps1_inputDone = '1' and ps1_sum > 1))) else '0';   -- mdec-req-early
   -- the DMA request keeps the release rule outside a decode; the status bit also
   -- reads 0 once a decode is complete (PS1 log: idle after the last word)
   ps1_inReq              <= '1' when (MDECCONTROL(1) = '1' and ps1_full = '0' and
                                          not (receiveState = RECEIVE_BLOCK and ps1_wge = '1') and
                                          mdec_drop = '0') else '0';   -- mdec-words-adder, mdec-busy-drop
   MDECSTAT(28)           <= '0' when (receiveState = RECEIVE_IDLE and ps1_newCmd = '0') else ps1_inReq;
   MDECSTAT(29)           <= '0' when (receiveState = RECEIVE_IDLE and ps1_queued = 0 and FifoRL_Empty = '1' and idctState = IDCT_IDLE and
                                       colorState = COLOR_IDLE and outputState = OUTPUT_IDLE and ps1_buffer = 0 and FifoOut_Empty = '1') else '1';
   MDECSTAT(30)           <= ps1_full;
   MDECSTAT(31)           <= FifoOut_Empty;

   -- mdec-ps1-buffering: counters and status
   -- mdec-words-adder: g = taken + inLevel in a block (taken outside), one subtractor for g >= total and the count
   ps1_received  <= resize(ps1_taken, 17) + resize(ps1_inLevel, 17) when receiveState = RECEIVE_BLOCK else resize(ps1_taken, 17);
   ps1_wdiff     <= resize(ps1_total, 18) + not resize(ps1_received, 18);
   ps1_wge       <= ps1_wdiff(17);
   ps1_chunkSum  <= resize(ps1_taken(4 downto 0), 9) + resize(ps1_inLevel, 9);
   ps1_chunkOK   <= '1' when (ps1_wge = '1' or ps1_chunkSum(8 downto 5) /= "0000") else '0';
   -- synthesis translate_off
   wa_receivedOld  <= resize(ps1_taken, 17) + resize(ps1_inLevel, 17);
   wa_remainingOld <= (others => '1') when wa_receivedOld >= resize(ps1_total, 17) else resize(ps1_total, 17) - wa_receivedOld - 1;
   wa_statusOld    <= std_logic_vector(wa_remainingOld(15 downto 0)) when receiveState = RECEIVE_BLOCK else std_logic_vector(ps1_total + not ps1_taken);
   wa_chunkOld     <= '1' when (wa_receivedOld >= resize(ps1_total, 17) or
                                resize(ps1_taken, 17) < (wa_receivedOld(16 downto 5) & "00000")) else '0';
   wa_reqOld       <= '1' when (MDECCONTROL(1) = '1' and ps1_full = '0' and
                                not (receiveState = RECEIVE_BLOCK and wa_receivedOld >= resize(ps1_total, 17))) else '0';
   process (clk1x) begin
      if rising_edge(clk1x) then
         if (resetStatusCount = '0' and MDECSTAT(15 downto 0) /= wa_statusOld) then report "WA-STATUS differs" severity warning; end if;
         if (receiveState = RECEIVE_BLOCK and ps1_chunkOK /= wa_chunkOld) then report "WA-GO differs" severity warning; end if;
         if (ps1_inReq /= wa_reqOld) then report "WA-REQ differs" severity warning; end if;
      end if;
   end process;
   -- synthesis translate_on
   ps1_queued    <= ps1_rlDone - ps1_accepted;
   ps1_stalled   <= '1' when ps1_queued >= 2 else '0';
   ps1_go        <= '1' when (ps1_stalled = '0' and ps1_chunkOK = '1') else '0';
   ps1_buffer    <= ps1_accWords - ps1_wrWords;
   ps1_blockWords <= to_unsigned(32, 8) when rec_depth = "11" else to_unsigned(48, 8) when rec_depth = "10" else
                     to_unsigned(16, 8) when rec_depth = "01" else to_unsigned(8, 8);
   ps1_chromaMax <= to_unsigned(24, 8) when rec_depth = "11" else to_unsigned(36, 8);
   ps1_reqMin    <= to_unsigned(8, 8) when rec_depth = "11" else to_unsigned(12, 8) when rec_depth = "10" else
                    to_unsigned(4, 8) when rec_depth = "01" else to_unsigned(2, 8);
   ps1_isY       <= '1' when (rec_depth(1) = '0' or unsigned(FifoRL_Dout(18 downto 16)) >= 2) else '0';
   ps1_accept    <= '1' when (ps1_queued /= 0 and ((ps1_isY = '1' and ps1_buffer = 0) or
                              (ps1_isY = '0' and ps1_buffer <= ps1_chromaMax))) else '0';
   ps1_take      <= '1' when (idctState = IDCT_IDLE and FifoRL_Empty = '0' and (ps1_blockStart = '0' or ps1_accept = '1') and not (FifoRL_Dout(25) = '1' and idct_pace /= 0)) else '0';   -- mdec-pace: a block starts at most every 1024 clk2x
   ps1_seqNext   <= (others => '0') when (rec_depth(1) = '0' or ps1_seq = 5) else ps1_seq + 1;
   ps1_nextAddr  <= color_readAddr + 1;
   -- DMA 1 blocks over 32 words (BCR block size; 0 is a CPU-read decode or an untouched
   -- channel and stays at 32): the request waits for a whole block of certain words (up
   -- to a 192-word macroblock) and the output FIFO may hold up to 240 words for it.
   ps1_big       <= dma_big;
   ps1_reqWords  <= resize(dma_reqWords, 9);   -- mdec-room: from psx_top
   ps1_limit     <= to_unsigned(240, 10) when ps1_big = '1' else to_unsigned(17, 10);
   ps1_issue     <= '1' when (outputState = OUTPUT_READ and resize(ps1_outCnt, 10) + resize(ps1_inflight, 10) < ps1_limit) else '0';
   ps1_produce   <= '1' when (ps1_issue = '1' and ((rec_depth = "11" and ps1_nextAddr(0) = '1') or
                              (rec_depth = "10" and ps1_nextAddr(1 downto 0) /= "00") or
                              (rec_depth = "01" and ps1_nextAddr(1 downto 0) = "11") or
                              (rec_depth = "00" and ps1_nextAddr(2 downto 0) = "111"))) else '0';
   ps1_inputDone <= '1' when (receiveState /= RECEIVE_BLOCK and ps1_queued = 0) else '0';
   ps1_full      <= '1' when ((ps1_stalled = '1' and receiveState = RECEIVE_BLOCK and ps1_inLevel /= 0) or FifoIn_NearFull = '1') else '0';
   ps1_queuedY   <= resize(ps1_blockWords, 9) when (ps1_queued >= 1 and (rec_depth(1) = '0' or ps1_seq >= 2)) else (others => '0');
   ps1_queuedY2  <= resize(ps1_blockWords, 9) when (ps1_queued >= 2 and (rec_depth(1) = '0' or ps1_seqNext >= 2)) else (others => '0');
   -- mdec-dma-ready: OUTPUT_READ starts only after color_done: this RAM
   -- block contains completed pixels. Accepted/queued IDCT work is not yet
   -- transferable; requesting it holds the CPU bus during decompression.
   -- Keep monochrome's original request: a 4-bit block is only eight words
   -- and cannot satisfy a 32-word request within the small output window.
   ps1_avail     <= resize(ps1_outCnt, 9) + resize(ps1_buffer, 9) + ps1_queuedY + ps1_queuedY2 when rec_depth(1) = '0' else
                    resize(ps1_outCnt, 9) + resize(ps1_buffer, 9) when outputState = OUTPUT_READ else
                    resize(ps1_outCnt, 9);
   ps1_remaining <= (others => '1') when ps1_wge = '1' else ps1_wdiff(16 downto 0);   -- mdec-words-adder

   process (clk1x)
   begin
      if rising_edge(clk1x) then
         if (reset_calc = '1') then
            ps1_inLevel <= (others => '0');
         elsif (FifoIn_Wr = '1' and ps1_inLevel /= 127) then
            if (FifoIn_Rd = '0' or ps1_inLevel = 0) then ps1_inLevel <= ps1_inLevel + 1; end if;
         elsif (FifoIn_Rd = '1' and ps1_inLevel /= 0) then
            ps1_inLevel <= ps1_inLevel - 1;
         end if;
      end if;
   end process;

   process (clk2x)
   begin
      if rising_edge(clk2x) then
         if (reset_calc = '1' or ps1_newCmd = '1') then
            ps1_posBlk <= (others => '0'); ps1_posRow <= (others => '0'); ps1_posCol <= (others => '0');
         elsif (FifoOut_Rd = '1' and FifoOut_Empty = '0') then
            if ((rec_depth = "11" and ps1_posCol = 3) or (rec_depth /= "11" and ps1_posCol = 5)) then
               ps1_posCol <= (others => '0');
               if (ps1_posRow = 7) then ps1_posBlk <= ps1_posBlk + 1; end if;
               ps1_posRow <= ps1_posRow + 1;
            else
               ps1_posCol <= ps1_posCol + 1;
            end if;
         end if;
         if (reset_calc = '1') then
            ps1_outCnt <= (others => '0'); ps1_inflight <= (others => '0'); ps1_wrWords <= (others => '0');
            ps1_sum <= (others => '0');   -- mdec-req-early
         else
            if (FifoOut_Wr = '1') then ps1_wrWords <= ps1_wrWords + 1; end if;
            if (ps1_sumDec = '1') then ps1_sum <= ps1_sum + ps1_sumAdd - 1; else ps1_sum <= ps1_sum + ps1_sumAdd; end if;   -- mdec-req-early
            if (FifoOut_Wr = '1' and (FifoOut_Rd = '0' or ps1_outCnt = 0)) then
               ps1_outCnt <= ps1_outCnt + 1;
            elsif (FifoOut_Wr = '0' and FifoOut_Rd = '1' and ps1_outCnt /= 0) then
               ps1_outCnt <= ps1_outCnt - 1;
            end if;
            if (ps1_produce = '1' and ce = '1' and FifoOut_Wr = '0') then ps1_inflight <= ps1_inflight + 1;
            elsif ((ps1_produce = '0' or ce = '0') and FifoOut_Wr = '1') then ps1_inflight <= ps1_inflight - 1;
            end if;
         end if;
      end if;
   end process;

   -- DMA 1 stalls (holding the bus) while FifoOut is empty. The request rule (a whole
   -- block certain, or the tail) means a stall always ends with output. Safety net only,
   -- for blocks past the 192-word cap or longer than the decode: if the MDEC sits with
   -- nothing certain (starved below) for 4,096 cycles, DMA 1 stops stalling until the
   -- next output word, instead of holding the bus forever. It must never fire in a
   -- valid flow (run_mdec_ps1_buffering.py counts it).
   ps1_starved    <= '1' when (idctState = IDCT_IDLE and colorState = COLOR_IDLE and outputState = OUTPUT_IDLE and
                               ps1_buffer = 0 and ps1_queued = 0 and ps1_inflight = 0 and FifoOut_Empty = '1' and
                               rlFinishPend = '0' and   -- mdec-coeff64: a block end is pending
                               fifoSecondAvail = '0' and   -- a held second halfword can still end a block
                               (FifoIn_Empty = '1' or (receiveState = RECEIVE_BLOCK and ps1_go = '0'))) else '0';
   process (clk2x)
   begin
      if rising_edge(clk2x) then
         if (reset_calc = '1' or FifoOut_Wr = '1') then
            ps1_wdCnt <= (others => '0'); ps1_noStall <= '0';
         elsif (FifoOut_Empty = '1' and ps1_starved = '1') then
            if (ps1_wdCnt = 4095) then ps1_noStall <= '1'; else ps1_wdCnt <= ps1_wdCnt + 1; end if;
         else
            ps1_wdCnt <= (others => '0');
         end if;
      end if;
   end process;
   dma_outEmpty   <= FifoOut_Empty and not ps1_noStall;
   -- mdec-dma-lean: 64*b1 + 4*row + 4*b0 - 32*blk = 4*row - 28*b0; 96*b1 + 6*row + 6*b0 - 48*blk = 6*row - 42*b0
   dma_readOffset <= (others => '0') when rec_depth(1) = '0' else
                     signed(resize(ps1_posRow & "00", 8)) - (to_signed(28, 8) and (7 downto 0 => ps1_posBlk(0))) when rec_depth = "11" else
                     signed(resize(ps1_posRow & "00", 8)) + signed(resize(ps1_posRow & '0', 8)) - (to_signed(42, 8) and (7 downto 0 => ps1_posBlk(0)));
   -- synthesis translate_off
   dl_offsetOld <= (others => '0') when rec_depth(1) = '0' else
                     to_signed(64 * to_integer(ps1_posBlk(1 downto 1)) + 4 * to_integer(ps1_posRow) + 4 * to_integer(ps1_posBlk(0 downto 0))
                               - 32 * to_integer(ps1_posBlk), 8) when rec_depth = "11" else
                     to_signed(96 * to_integer(ps1_posBlk(1 downto 1)) + 6 * to_integer(ps1_posRow) + 6 * to_integer(ps1_posBlk(0 downto 0))
                               - 48 * to_integer(ps1_posBlk), 8);
   -- synthesis translate_on

   dmaWriteRequest <= ps1_inReq;   -- mdec-ps1-buffering
   -- mdec-req-early: the same request, from ps1_sum (= ps1_outCnt + ps1_buffer). Mono: avail
   -- = sum + k * blockWords >= req becomes sum >= req - k * blockWords (the subtractions use
   -- only clk1x registers); colour: sum or outCnt >= req. Tails: sum /= 0, accWords = wrWords.
   ps1_sumAdd    <= resize(ps1_blockWords, 9) when (ce = '1' and ps1_take = '1' and ps1_blockStart = '1' and ps1_isY = '1') else (others => '0');
   ps1_sumDec    <= '1' when (FifoOut_Rd = '1' and ps1_outCnt /= 0) else '0';
   ps1_req10     <= signed(resize(ps1_reqWords, 10));
   ps1_thr1      <= ps1_req10 - signed(resize(ps1_blockWords, 10));
   ps1_thr2      <= ps1_req10 - signed(resize(ps1_blockWords & '0', 10));
   ps1_geS0      <= '1' when ps1_sum >= ps1_reqWords else '0';
   ps1_geS1      <= '1' when (ps1_thr1 <= 0 or ps1_sum >= unsigned(ps1_thr1(8 downto 0))) else '0';
   ps1_geS2      <= '1' when (ps1_thr2 <= 0 or ps1_sum >= unsigned(ps1_thr2(8 downto 0))) else '0';
   ps1_geOut     <= '1' when ps1_outCnt >= ps1_reqWords else '0';
   -- mdec-dma-lean: one compare against the selected threshold
   dl_thr        <= ps1_thr2 when (rec_depth(1) = '0' and ps1_queued >= 2) else
                    ps1_thr1 when (rec_depth(1) = '0' and ps1_queued = 1) else
                    ps1_req10;
   dl_lhs        <= ps1_sum when (rec_depth(1) = '0' or outputState = OUTPUT_READ) else ps1_outCnt;
   ps1_availGE   <= '1' when (dl_thr <= 0 or dl_lhs >= unsigned(dl_thr(8 downto 0))) else '0';
   -- synthesis translate_off
   dl_availOld   <= ps1_geS2 when (rec_depth(1) = '0' and ps1_queued >= 2) else
                    ps1_geS1 when (rec_depth(1) = '0' and ps1_queued = 1) else
                    ps1_geS0 when (rec_depth(1) = '0' or outputState = OUTPUT_READ) else
                    ps1_geOut;
   process (clk2x) begin
      if rising_edge(clk2x) then
         if (dma_readOffset /= dl_offsetOld) then report "DL-OFFSET differs" severity warning; end if;
         if (ps1_availGE /= dl_availOld) then report "DL-AVAIL differs" severity warning; end if;
      end if;
   end process;
   -- synthesis translate_on
   dmaReadRequest  <= '1' when (MDECCONTROL(0) = '1' and (ps1_availGE = '1' or
                               (rec_depth(1) = '0' and ps1_inputDone = '1' and ps1_sum /= 0) or
                               (rec_depth(1) = '1' and ps1_inputDone = '1' and idctState = IDCT_IDLE and colorState = COLOR_IDLE and
                                outputState = OUTPUT_IDLE and ps1_accWords = ps1_wrWords and ps1_outCnt /= 0))) else '0';   -- mdec-dma-ready

   -- synthesis translate_off
   -- mdec-req-early self-check: the expressions it replaces, on every clk2x edge
   ps1_reqOld    <= '1' when (MDECCONTROL(0) = '1' and (ps1_avail >= ps1_reqWords or
                               (rec_depth(1) = '0' and ps1_inputDone = '1' and resize(ps1_buffer, 9) + resize(ps1_outCnt, 9) > 0) or
                               (rec_depth(1) = '1' and ps1_inputDone = '1' and idctState = IDCT_IDLE and colorState = COLOR_IDLE and
                                outputState = OUTPUT_IDLE and ps1_buffer = 0 and ps1_outCnt /= 0))) else '0';
   ps1_st27Old   <= '1' when (MDECCONTROL(0) = '1' and (ps1_queued /= 0 or ps1_buffer > ps1_reqMin or
                               (ps1_inputDone = '1' and resize(ps1_buffer, 9) + resize(ps1_outCnt, 9) > 1))) else '0';
   process (clk2x)
   begin
      if rising_edge(clk2x) then
         if (ps1_sum /= resize(ps1_outCnt, 9) + resize(ps1_buffer, 9)) then report "REQ-EARLY sum differs" severity warning; end if;
         if (dmaReadRequest /= ps1_reqOld) then report "REQ-EARLY request differs" severity warning; end if;
         if (MDECSTAT(27) /= ps1_st27Old) then report "REQ-EARLY status 27 differs" severity warning; end if;
      end if;
   end process;
   -- synthesis translate_on

   dma_readdata <= FifoOut_Dout when (FifoOut_Empty = '0') else (others => '1');

   -- readback
   process (clk1x)
   begin
      if rising_edge(clk1x) then

         bus_dataRead <= (others => '0');

         if (bus_read = '1') then
            if (bus_addr(3 downto 2) = "00") then
               if (FifoOut_Empty = '0') then
                  bus_dataRead <= FifoOut_Dout;
               else
                  bus_dataRead <= x"FFFFFFFF";
               end if;
            elsif (bus_addr(3 downto 2) = "01") then
               bus_dataRead <= MDECSTAT;
            else
               bus_dataRead <= x"FFFFFFFF";
            end if;
         end if;

      end if;
   end process;

--##############################################################
--############################### savestates
--##############################################################

   process (clk1x)
   begin
      if (rising_edge(clk1x)) then
         if (SS_reset = '1') then
            ss_in <= (others => (others => '0'));
         elsif (SS_wren = '1' and SS_Adr < 2) then
            ss_in(to_integer(SS_Adr)) <= SS_DataWrite;
         end if;

         SS_Idle <= '0';
         if (FifoIn_Empty = '1' and FifoOut_Empty = '1' and receiveState = RECEIVE_IDLE and idctState = IDCT_IDLE and colorState = COLOR_IDLE and outputState = OUTPUT_IDLE) then
            SS_Idle    <= '1';
            ss_timeout <= (others => '0');
         end if;

         if (ss_timeout(23) = '1') then
            SS_Idle    <= '1';
         else
            ss_timeout <= ss_timeout + 1;
         end if;

         ram_SSrden <= '0';
         if (SS_rden = '1' and ((SS_Adr >= 16 and SS_Adr < 48) or (SS_Adr >= 64 and SS_Adr < 96))) then
            ram_SSrden <= '1';
         end if;

         if (ram_SSrden = '1') then
            SS_DataRead <= RamSSdataB;
         elsif (SS_rden = '1' and SS_Adr < 2) then
            SS_DataRead <= ss_out(to_integer(SS_Adr));
         elsif (SS_rden = '1') then
            SS_DataRead <= (others => '0');
         end if;

      end if;
   end process;

   -- synthesis translate_off

   goutput : if 1 = 1 generate
      type tdb_idct_result is array(0 to 63) of signed(7 downto 0);
      type tdb_color_result is array(0 to 255) of std_logic_vector(23 downto 0);
      type tdb_fifoout_result is array(0 to 255) of std_logic_vector(31 downto 0);

      signal debugCnt_RL      : integer;
      signal debugCnt_IDCT    : integer;
      signal debugCnt_COLOR   : integer;
      signal debugCnt_FIFOOUT : integer;
   begin

      process
         file outfile_RL            : text;
         file outfile_IDCT          : text;
         file outfile_COLOR         : text;
         file outfile_FIFOOUT       : text;
         variable f_status          : FILE_OPEN_STATUS;
         variable line_out          : line;
         variable regcheck          : integer range 0 to 3;

         variable idctState_last    : tidctState;
         variable db_idct_result    : tdb_idct_result;
         variable db_color_result   : tdb_color_result;
         variable db_fifoout_result : tdb_fifoout_result;
         variable fifoout_cnt       : integer;
      begin

         file_open(f_status, outfile_RL, "R:\\debug_mdec_RL_sim.txt", write_mode);
         file_close(outfile_RL);
         file_open(f_status, outfile_RL, "R:\\debug_mdec_RL_sim.txt", append_mode);

         file_open(f_status, outfile_IDCT, "R:\\debug_mdec_IDCT_sim.txt", write_mode);
         file_close(outfile_IDCT);
         file_open(f_status, outfile_IDCT, "R:\\debug_mdec_IDCT_sim.txt", append_mode);

         file_open(f_status, outfile_COLOR, "R:\\debug_mdec_COLOR_sim.txt", write_mode);
         file_close(outfile_COLOR);
         file_open(f_status, outfile_COLOR, "R:\\debug_mdec_COLOR_sim.txt", append_mode);

         file_open(f_status, outfile_FIFOOUT, "R:\\debug_mdec_FIFOOUT_sim.txt", write_mode);
         file_close(outfile_FIFOOUT);
         file_open(f_status, outfile_FIFOOUT, "R:\\debug_mdec_FIFOOUT_sim.txt", append_mode);

         debugCnt_RL      <= 0;
         debugCnt_IDCT    <= 0;
         debugCnt_COLOR   <= 0;
         debugCnt_FIFOOUT <= 0;

         while (true) loop

            wait until rising_edge(clk2x);

            if (idctState_last = IDCT_IDLE and idctState = IDCT_STAGE1) then
               write(line_out, to_string(debugCnt_RL));
               write(line_out, string'(" RL decoded block "));
               write(line_out, to_string(idct_block));
               writeline(outfile_RL, line_out);
               for i in 0 to 63 loop
                  write(line_out, to_string(to_integer(idct_input(i))));
                  writeline(outfile_RL, line_out);
               end loop;
               debugCnt_RL <= debugCnt_RL + 1;
            end if;
            idctState_last := idctState;

            if (idct_write = '1') then
               db_idct_result(to_integer(idct_target(5 downto 0))) := idct_resultClip;

               if (idct_target(5 downto 0) = 0) then
                  write(line_out, to_string(debugCnt_IDCT));
                  write(line_out, string'(" IDCT converted block "));
                  write(line_out, to_string(to_integer(idct_target(8 downto 6))));
                  writeline(outfile_IDCT, line_out);
               end if;
               if (idct_target(5 downto 0) = 63) then
                  for i in 0 to 63 loop
                     write(line_out, to_string(to_integer(db_idct_result(i))));
                     writeline(outfile_IDCT, line_out);
                  end loop;
                  debugCnt_IDCT <= debugCnt_IDCT + 1;
               end if;
            end if;

            if (color_write = '1') then
               db_color_result(to_integer(color_addr)) := color_result;

               if (color_addr= 0) then
                  write(line_out, to_string(debugCnt_COLOR));
                  write(line_out, string'(" color converted"));
                  writeline(outfile_COLOR, line_out);
               end if;
               if (rec_depth(1) = '1' and color_addr = 255) then
                  for i in 0 to 255 loop
                     write(line_out, to_hstring(db_color_result(i)));
                     writeline(outfile_COLOR, line_out);
                  end loop;
                  debugCnt_COLOR <= debugCnt_COLOR + 1;
               end if;
               if (rec_depth(1) = '0' and color_addr = 63) then
                  for i in 0 to 63 loop
                     write(line_out, to_hstring(db_color_result(i)));
                     writeline(outfile_COLOR, line_out);
                  end loop;
                  debugCnt_COLOR <= debugCnt_COLOR + 1;
               end if;
            end if;

            if (color_done = '1') then
               fifoout_cnt := 0;
            end if;
            if (FifoOut_Wr = '1') then
               db_fifoout_result(fifoout_cnt) := FifoOut_Din;
               fifoout_cnt := fifoout_cnt + 1;
            end if;
            if (fifoout_cnt > 0 and outputState = OUTPUT_IDLE and color_readValid = '0' and FifoOut_Wr = '0') then
               write(line_out, to_string(debugCnt_FIFOOUT));
               write(line_out, string'(" fifo out"));
               writeline(outfile_FIFOOUT, line_out);
               for i in 0 to fifoout_cnt - 1 loop
                  write(line_out, to_hstring(db_fifoout_result(i)));
                  writeline(outfile_FIFOOUT, line_out);
               end loop;
               fifoout_cnt := 0;
               debugCnt_FIFOOUT <= debugCnt_FIFOOUT + 1;
            end if;

         end loop;

      end process;

   end generate goutput;

   -- synthesis translate_on

end architecture;





