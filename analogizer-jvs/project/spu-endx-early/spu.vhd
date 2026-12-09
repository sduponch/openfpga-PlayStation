-- Modified by scripts/prepare_spu_reverb_work_ram.py: see its docstring.
-- GPL-2.0 SPU specialization; guest readback copies in block RAM.
-- GPL-2.0 SPU specialization; reverb configuration block read from LUT RAM.
library IEEE;
use IEEE.std_logic_1164.all;  
use IEEE.numeric_std.all; 
use STD.textio.all;

library mem;

entity spu is
   port 
   (
      clk1x                : in  std_logic;
      clk2x                : in  std_logic;
      clk2xIndex           : in  std_logic;
      ce                   : in  std_logic;
      reset                : in  std_logic;
      
      SPUon                : in  std_logic;
      SPUIRQTrigger        : in  std_logic;
      useSDRAM             : in  std_logic;
      REPRODUCIBLESPUIRQ   : in  std_logic;
      REPRODUCIBLESPUDMA   : in  std_logic;
      REVERBOFF            : in  std_logic;
      
      cpuPaused            : in  std_logic;
      
      spu_tick             : out std_logic := '0';
      cd_left              : in  signed(15 downto 0);
      cd_right             : in  signed(15 downto 0);
      
      irqOut               : out std_logic := '0';
      
      sound_timeout        : out std_logic := '0';
      
      sound_out_left       : out std_logic_vector(15 downto 0) := (others => '0');
      sound_out_right      : out std_logic_vector(15 downto 0) := (others => '0');
      sound_out_valid      : out std_logic := '0';
      
      bus_addr             : in  unsigned(9 downto 0); 
      bus_dataWrite        : in  std_logic_vector(15 downto 0);
      bus_read             : in  std_logic;
      bus_write            : in  std_logic;
      bus_dataRead         : out std_logic_vector(15 downto 0);
      
      spu_dmaRequest       : out std_logic;
      spu_dmaWriteSpace    : out std_logic;
      dma_transfer_active  : in  std_logic := '0';
      dma_read             : in  std_logic;
      dma_readdata         : out std_logic_vector(15 downto 0);     
      dma_write            : in  std_logic;
      dma_writedata        : in  std_logic_vector(15 downto 0);
      
      -- SDRAM interface        
      sdram_dataWrite      : out std_logic_vector(31 downto 0);
      sdram_Adr            : out std_logic_vector(18 downto 0);
      sdram_be             : out std_logic_vector(3 downto 0);
      sdram_rnw            : out std_logic;
      sdram_ena            : out std_logic;
      sdram_voice          : out std_logic_vector(4 downto 0);   -- spu-voice-sets: the request's voice
      sdram_isvoice        : out std_logic;                      -- spu-voice-sets: a voice read, with sdram_ena
      sdram_dataRead       : in  std_logic_vector(31 downto 0);
      sdram_done           : in  std_logic;
      
      -- DDR3 interface
      mem_request          : out std_logic := '0';
      mem_BURSTCNT         : out std_logic_vector(7 downto 0) := (others => '0'); 
      mem_ADDR             : out std_logic_vector(19 downto 0) := (others => '0');                       
      mem_DIN              : out std_logic_vector(63 downto 0) := (others => '0');
      mem_BE               : out std_logic_vector(7 downto 0) := (others => '0'); 
      mem_WE               : out std_logic := '0';
      mem_RD               : out std_logic := '0';
      mem_ack              : in  std_logic;
      mem_DOUT             : in  std_logic_vector(63 downto 0);
      mem_DOUT_READY       : in  std_logic;
      
      -- savestates
      SS_reset             : in  std_logic;
      loading_savestate    : in  std_logic;
      SS_DataWrite         : in  std_logic_vector(31 downto 0);
      SS_Adr               : in  unsigned(8 downto 0);
      SS_wren              : in  std_logic;
      SS_rden              : in  std_logic;
      SS_DataRead          : out std_logic_vector(31 downto 0);
      SS_idle              : out std_logic;
      save_spu_hold        : in  std_logic := '0';
      save_spu_quiet       : out std_logic := '0';
      
      SS_RAM_dataWrite     : in  std_logic_vector(15 downto 0);
      SS_RAM_Adr           : in  std_logic_vector(18 downto 0);
      SS_RAM_request       : in  std_logic;
      SS_RAM_rnw           : in  std_logic;
      SS_RAM_dataRead      : out std_logic_vector(15 downto 0);
      SS_RAM_done          : out std_logic
   );
end entity;

architecture arch of spu is

   component psx_spu_gaussian_sum is
      port (x0,x1,x2,x3,c0,c1,c2,c3 : in std_logic_vector(15 downto 0);
            sum : out std_logic_vector(30 downto 0));
   end component;
   signal gaussian_sum : std_logic_vector(30 downto 0);

   function clamp16(value_in: signed) return signed is
      variable result: signed(15 downto 0);
   begin
 
      if (value_in < -32768) then result := x"8000";
      elsif (value_in > 32767) then result := x"7FFF";
      else result := value_in(15 downto 0);
      end if;
      
      return result;  
   end;
   
   -- voiceregs
   signal RamVoice_addrA      : unsigned(7 downto 0) := (others => '0');
   signal RamVoice_dataA      : std_logic_vector(15 downto 0) := (others => '0');
   signal RamVoice_write      : std_logic := '0';     
   
   type tvoiceregs_addrB is array(0 to 1) of unsigned(7 downto 0);
   signal RamVoice_addrB      : tvoiceregs_addrB;
   
   type tvoiceregs_dataB is array(0 to 1) of std_logic_vector(15 downto 0);
   signal RamVoice_dataB     : tvoiceregs_dataB; 
  
   -- adpcm ram
   type tadpcm_addr is array(0 to 3) of unsigned(7 downto 0);
   type tadpcm_data is array(0 to 3) of std_logic_vector(15 downto 0);
   
   signal adpcm_ram_address_a : unsigned(7 downto 0) := (others => '0'); 
   signal adpcm_ram_data_a    : tadpcm_data;
   -- synthesis translate_off
   signal adpcm_expected : tadpcm_data := (others => (others => '0'));
   -- synthesis translate_on
   signal adpcm_ram_wren_a    : std_logic_vector(3 downto 0) := (others => '0'); 
   signal adpcm_ram_address_b : tadpcm_addr := (others => (others => '0')); 
   signal adpcm_ram_q_b       : tadpcm_data; 
   signal sample_save_page : unsigned(1 downto 0) := (others => '0');
   signal sample_save_scan : std_logic;
   signal global_scan_pad : std_logic_vector(11 downto 0) := (others => '0');
   signal global_scan : std_logic_vector(255 downto 0);
   signal global_scan_next : std_logic_vector(255 downto 0);
   signal global_scan_index : integer range 0 to 7 := 0;
   signal global_scan_access : std_logic;

   signal sample_save_addr_a : unsigned(7 downto 0);
   signal sample_save_addr_b : tadpcm_addr;
   signal sample_save_data_a : tadpcm_data;
   signal sample_save_we_a : std_logic_vector(3 downto 0);

   -- voice volume
   signal RamVoiceVolumes_addrA      : unsigned(5 downto 0) := (others => '0');
   signal RamVoiceVolumes_dataA      : std_logic_vector(15 downto 0);
   -- synthesis translate_off
   signal volume_expected : std_logic_vector(15 downto 0) := (others => '0');
   -- synthesis translate_on
   signal RamVoiceVolumes_write      : std_logic := '0';     
   
   type tvoiceVolumes_addrB is array(0 to 1) of unsigned(5 downto 0);
   signal RamVoiceVolumes_addrB      : tvoiceVolumes_addrB;
   
   type tvoiceVolumes_dataB is array(0 to 1) of std_logic_vector(15 downto 0);
   signal RamVoiceVolumes_dataB      : tvoiceVolumes_dataB; 
   
   -- envelope counter ram
   signal EnvCounterRam_addrA : unsigned(5 downto 0) := (others => '0');
   signal EnvCounterRam_addrB : unsigned(5 downto 0) := (others => '0');
   signal EnvCounterRam_dataA : std_logic_vector(24 downto 0);
   -- synthesis translate_off
   signal counter_expected : std_logic_vector(24 downto 0) := (others => '0');
   -- synthesis translate_on
   signal EnvCounterRam_dataB : std_logic_vector(24 downto 0) := (others => '0');
   signal EnvCounterRam_write : std_logic := '0';
   signal volume_feed_zero, counter_feed_zero : std_logic := '1';
   signal adpcm_feed_mode : integer range 0 to 2 := 0; -- zero, decode, copy
     
   
   -- Regs                          
	signal VOLUME_LEFT         : std_logic_vector(15 downto 0);  -- 0x1F801D80
	signal VOLUME_RIGHT        : std_logic_vector(15 downto 0);  -- 0x1F801D82
                              
	signal KEYON               : std_logic_vector(31 downto 0);  -- 0x1F801D88
	signal KEYOFF              : std_logic_vector(31 downto 0);  -- 0x1F801D8C
	signal PITCHMODENA         : std_logic_vector(31 downto 0);  -- 0x1F801D90
	signal NOISEMODE           : std_logic_vector(31 downto 0);  -- 0x1F801D94
	signal REVERBON            : std_logic_vector(31 downto 0);  -- 0x1F801D98
	signal ENDX                : std_logic_vector(31 downto 0);  -- 0x1F801D9C
                              
	signal IRQ_ADDR            : std_logic_vector(15 downto 0);  -- 0x1F801DA4
   
	signal TRANSFERADDR        : std_logic_vector(15 downto 0);  -- 0x1F801DA6
                              
	signal CNT                 : std_logic_vector(15 downto 0);  -- 0x1F801DAA
	signal TRANSFER_CNT        : std_logic_vector(15 downto 0);  -- 0x1F801DAC
	signal STAT                : std_logic_vector(15 downto 0);  -- 0x1F801DAE
                              
	signal CDAUDIO_VOL_L       : std_logic_vector(15 downto 0);  -- 0x1F801DB0	
	signal CDAUDIO_VOL_R       : std_logic_vector(15 downto 0);  -- 0x1F801DB2	
	signal EXT_VOL_L           : std_logic_vector(15 downto 0);  -- 0x1F801DB4	
	signal EXT_VOL_R           : std_logic_vector(15 downto 0);  -- 0x1F801DB6	
	signal CURVOL_L            : std_logic_vector(15 downto 0);  -- 0x1F801DB8	
	signal CURVOL_R            : std_logic_vector(15 downto 0);  -- 0x1F801DBA	
   
	signal REVERB_vLOUT        : std_logic_vector(15 downto 0);  -- 0x1F801D84
	signal REVERB_vROUT        : std_logic_vector(15 downto 0);  -- 0x1F801D86
	signal REVERB_mBASE        : std_logic_vector(15 downto 0);  -- 0x1F801DA2
	signal REVERB_dAPF1        : std_logic_vector(15 downto 0);  -- 0x1F801DC0
	signal REVERB_dAPF2        : std_logic_vector(15 downto 0);  -- 0x1F801DC2
	signal REVERB_vIIR         : std_logic_vector(15 downto 0);  -- 0x1F801DC4
	signal REVERB_vCOMB1       : std_logic_vector(15 downto 0);  -- 0x1F801DC6
	signal REVERB_vCOMB2       : std_logic_vector(15 downto 0);  -- 0x1F801DC8
	signal REVERB_vCOMB3       : std_logic_vector(15 downto 0);  -- 0x1F801DCA
	signal REVERB_vCOMB4       : std_logic_vector(15 downto 0);  -- 0x1F801DCC
	signal REVERB_vWALL        : std_logic_vector(15 downto 0);  -- 0x1F801DCE
	signal REVERB_vAPF1        : std_logic_vector(15 downto 0);  -- 0x1F801DD0
	signal REVERB_vAPF2        : std_logic_vector(15 downto 0);  -- 0x1F801DD2
	signal REVERB_mLSAME       : std_logic_vector(15 downto 0);  -- 0x1F801DD4
	signal REVERB_mRSAME       : std_logic_vector(15 downto 0);  -- 0x1F801DD6
	signal REVERB_mLCOMB1      : std_logic_vector(15 downto 0);  -- 0x1F801DD8
	signal REVERB_mRCOMB1      : std_logic_vector(15 downto 0);  -- 0x1F801DDA
	signal REVERB_mLCOMB2      : std_logic_vector(15 downto 0);  -- 0x1F801DDC
	signal REVERB_mRCOMB2      : std_logic_vector(15 downto 0);  -- 0x1F801DDE
	signal REVERB_dLSAME       : std_logic_vector(15 downto 0);  -- 0x1F801DE0
	signal REVERB_dRSAME       : std_logic_vector(15 downto 0);  -- 0x1F801DE2
	signal REVERB_mLDIFF       : std_logic_vector(15 downto 0);  -- 0x1F801DE4
	signal REVERB_mRDIFF       : std_logic_vector(15 downto 0);  -- 0x1F801DE6
	signal REVERB_mLCOMB3      : std_logic_vector(15 downto 0);  -- 0x1F801DE8
	signal REVERB_mRCOMB3      : std_logic_vector(15 downto 0);  -- 0x1F801DEA
	signal REVERB_mLCOMB4      : std_logic_vector(15 downto 0);  -- 0x1F801DEC
	signal REVERB_mRCOMB4      : std_logic_vector(15 downto 0);  -- 0x1F801DEE
	signal REVERB_dLDIFF       : std_logic_vector(15 downto 0);  -- 0x1F801DF0
	signal REVERB_dRDIFF       : std_logic_vector(15 downto 0);  -- 0x1F801DF2
	signal REVERB_mLAPF1       : std_logic_vector(15 downto 0);  -- 0x1F801DF4
	signal REVERB_mRAPF1       : std_logic_vector(15 downto 0);  -- 0x1F801DF6
	signal REVERB_mLAPF2       : std_logic_vector(15 downto 0);  -- 0x1F801DF8
	signal REVERB_mRAPF2       : std_logic_vector(15 downto 0);  -- 0x1F801DFA
	signal REVERB_vLIN         : std_logic_vector(15 downto 0);  -- 0x1F801DFC
   -- Reverb block 0x1C0-0x1FE in LUT RAM: guest and engine read copies.
   type trvTable is array(0 to 31) of std_logic_vector(15 downto 0);
   signal rvTable_engine : trvTable;
   attribute ramstyle : string;
   attribute ramstyle of rvTable_engine : signal is "MLAB, no_rw_check";
   signal rvValid        : std_logic_vector(31 downto 0) := (others => '0');
   -- spu-cfg-mlab: PITCHMODENA, NOISEMODE, REVERBON (lo/hi), vLOUT, vROUT, CDAUDIO_VOL_L/R, dAPF1/2
   type trvCfg is array(0 to 15) of std_logic_vector(15 downto 0);
   signal rvCfg          : trvCfg;
   attribute ramstyle of rvCfg : signal is "MLAB, no_rw_check";
   signal cfgValid       : std_logic_vector(11 downto 0) := (others => '0');
   signal cfg_raddr      : integer range 0 to 15;
   signal cfg_q          : std_logic_vector(15 downto 0);
   signal cfg_bit        : std_logic;
   signal rv_guest_addr  : integer range 0 to 31;
   signal rv_engine_addr : integer range 0 to 31;
   signal rv_guest_q     : std_logic_vector(15 downto 0);
   signal rv_guest_ram_q : std_logic_vector(15 downto 0);
   -- Static control register readback copy (spu-static-readback).
   constant STATIC_RB    : std_logic_vector(31 downto 0) := "00001111011011100011111100001111";
   -- lab-spu rv-gs: static readback (0-31) and guest reverb copy (32-63) in one block, index bus_addr(6 downto 1)
   type trvGuestStatic is array(0 to 63) of std_logic_vector(15 downto 0);
   signal rvGuestStatic  : trvGuestStatic;
   attribute ramstyle of rvGuestStatic : signal is "M10K, no_rw_check";
   signal rv_gs_ram_q    : std_logic_vector(15 downto 0);
   signal staticValid    : std_logic_vector(31 downto 0) := (others => '0');
   signal static_ram_q   : std_logic_vector(15 downto 0);
   signal static_q       : std_logic_vector(15 downto 0);
   signal rv_engine_q    : std_logic_vector(15 downto 0);
   -- spu-reverb-work-ram: the reverb step values (read values, IIR and MD terms)
   type trvWork is array(0 to 31) of std_logic_vector(15 downto 0);   -- spu-rvlp-ram: 16-31 low-pass history
   signal rvWork         : trvWork;
   attribute ramstyle of rvWork : signal is "M10K, no_rw_check";
   signal rv_work_ram_q : std_logic_vector(15 downto 0);
   signal rv_work_raddr  : integer range 0 to 31;
   signal rv_work_engine_raddr : integer range 0 to 31;
   signal rvh_ptr        : unsigned(2 downto 0) := (others => '0');   -- spu-rvlp-ram: next history slot
   signal rvh_cnt        : integer range 0 to 5 := 0;                -- spu-rvlp-ram: valid history samples
   signal rvh_seq        : integer range 0 to 7 := 0;                -- spu-rvlp-ram: sum sequencer step
   signal rv_work_q      : std_logic_vector(15 downto 0);
   signal rvLastValid    : std_logic_vector(1 downto 0) := "00";
   signal rv_last_q      : signed(15 downto 0);
	signal REVERB_vRIN         : std_logic_vector(15 downto 0);  -- 0x1F801DFE
   
   -- fifoIn
   signal FifoIn_reset        : std_logic := '0';
   signal FifoIn_Din          : std_logic_vector(15 downto 0) := (others => '0');
   signal FifoIn_Wr           : std_logic := '0'; 
   signal FifoIn_Full         : std_logic; 
   signal FifoIn_Dout         : std_logic_vector(15 downto 0);
   signal FifoIn_Rd           : std_logic := '0';
   signal FifoIn_Empty        : std_logic;
   
   -- Keep the deferred SPUADDR with the first accepted data halfword.
   signal FifoIn_Tag          : std_logic_vector(16 downto 0) := (others => '0');
   signal FifoIn_TagOut       : std_logic_vector(16 downto 0);
   signal FifoIn_NearFull     : std_logic;
   signal FifoIn_Cm           : std_logic := '0'; -- spu-fifo-mode: pushed while a write runs
   signal FifoIn_CmOut        : std_logic;        -- spu-fifo-mode
   signal man_go              : std_logic := '0'; -- spu-fifo-mode: Manual Write armed at a sample boundary
   signal fifo_flush          : std_logic := '0'; -- spu-fifo-mode: read mode entered, drop uncommitted data
   signal rd_shown            : std_logic := '0';   -- spu-stat-snap: SPUSTAT(8)'s FIFO-full, per sample

   -- fifoOut
   signal FifoOut_reset       : std_logic := '0';
   signal FifoOut_Din         : std_logic_vector(15 downto 0) := (others => '0');
   signal FifoOut_Wr          : std_logic := '0'; 
   signal FifoOut_NearFull    : std_logic; 
   signal FifoOut_Dout        : std_logic_vector(15 downto 0);
   signal FifoOut_Rd          : std_logic := '0';
   signal FifoOut_Empty       : std_logic;
   
   -- A RAM read may complete before the FIFO raises its registered near-full flag.
   signal FifoOut_Cnt         : integer range 0 to 63;
   
   -- Data transfer
   signal ramTransferAddr     : unsigned(18 downto 0);
   signal ta_pend             : std_logic := '0'; -- spu-fifo-keep: an address write waits for the FIFO
   signal ta_next             : unsigned(18 downto 0) := (others => '0'); -- spu-fifo-keep
   
   -- interrupt
   signal IRQ9                : std_logic := '0';
   signal irqSaved            : std_logic := '0';
   signal irqVoicetrigger     : std_logic := '0';
   
   -- processing
   signal busy                : std_logic := '0';
   signal capturePosition     : unsigned(9 downto 0) := (others => '0');
   signal keyon_due            : std_logic;
   signal captureHalf          : std_logic := '0';   -- spu-key-slot
   signal captureNext          : unsigned(9 downto 0);
   signal sampleticks         : unsigned(9 downto 0) := (others => '0');
   signal stashedSamples      : integer range 0 to 15 := 0;
   
   -- ram
   signal ram_dataWrite       : std_logic_vector(15 downto 0) := (others => '0');
   signal ram_Adr             : std_logic_vector(18 downto 0) := (others => '0');
   signal ram_request         : std_logic := '0';
   signal ram_check_irq       : std_logic := '0';
   signal ram_rnw             : std_logic := '0';
   signal ram_dataRead        : std_logic_vector(15 downto 0);
   signal ram_done            : std_logic;
   
   signal ram_isTransfer      : std_logic := '0';
   signal ram_isVoice         : std_logic := '0';
   signal ram_isReverb        : std_logic := '0';
   signal ram_ReverbIndex     : integer range 0 to 9;
   
   -- statemachine
   type tState is
   (
      IDLE,
      
      VOICE_START,
      VOICE_READHEADER,
      VOICE_EVALHEADER,
      VOICE_EVALSAMPLE,
      VOICE_DECODESAMPLE,
      VOICE_PICKSAMPLE,
      VOICE_APPLYADSR,
      VOICE_APPLYVOLUME,
      VOICE_CHECKEND,
      VOICE_CHECKKEY,
      VOICE_END,
      
      RAM_READ,
      RAM_WRITE,
      RAM_WAIT,
      
      REVERB_READ1,
      REVERB_PROCOUT,
      REVERB_WRITE1,
      REVERB_READ2,
      REVERB_PROCIN,
      REVERB_WRITE2,
      REVERB_END,
      
      CAPTURE0,
      CAPTURE1,
      CAPTURE2,
      CAPTURE3,
      RAM_READ_IDLE
   );
   signal state : tState := IDLE;
   
   signal index        : integer range 0 to 23;
   signal voiceCounter : integer range 0 to 31;
   
   constant ADSRPHASE_OFF     : unsigned(2 downto 0) := "000";
   constant ADSRPHASE_ATTACK  : unsigned(2 downto 0) := "001";
   constant ADSRPHASE_DECAY   : unsigned(2 downto 0) := "010";
   constant ADSRPHASE_SUSTAIN : unsigned(2 downto 0) := "011";
   constant ADSRPHASE_RELEASE : unsigned(2 downto 0) := "100";
   constant ADSR_OFF         : integer := 0;
   constant ADSR_ATTACK      : integer := 1;
   constant ADSR_DECAY       : integer := 2;
   constant ADSR_SUSTAIN     : integer := 3;
   constant ADSR_RELEASE     : integer := 4;
   type voiceRecord is record
      currentAddr      : unsigned(15 downto 0);
      adpcmLast0       : signed(15 downto 0);
      adpcmLast1       : signed(15 downto 0);
      adpcmSamplePos   : unsigned(19 downto 0);
      adpcmDecodePtr   : unsigned(5 downto 0);
      adsrphase        : unsigned(2 downto 0);
      adsrTicks        : unsigned(23 downto 0);
      firstBlock       : std_logic;
      ignoreLoopWB     : std_logic;
      keyWarm          : unsigned(1 downto 0);
      keyArmed         : std_logic;   -- spu-key-slot
   end record;
   
   signal voice        : voiceRecord := ((others => '0'), (others => '0'), (others => '0'), (others => '0'), (others => '0'), (others => '0'), (others => '0'), '0', '0', "00", '0');
   
   signal voice_lastVolume  : signed(15 downto 0);
   
   signal voice_adsrWrite   : std_logic_vector(23 downto 0) := (others => '0');
   signal voice_repeatWrite : std_logic_vector(23 downto 0) := (others => '0');
   signal save_released     : std_logic_vector(23 downto 0) := (others => '0');   -- save states: ADSR release
   
   -- voicerecordram
   signal RamVoiceRecord_addrA : unsigned(4 downto 0) := (others => '0');
   signal RamVoiceRecord_dataA : std_logic_vector(102 downto 0);
   -- synthesis translate_off
   signal record_expected : std_logic_vector(102 downto 0) := (others => '0');
   -- synthesis translate_on
   signal RamVoiceRecord_write : std_logic := '0';     
   
   type tvoicerecords_addrB is array(0 to 1) of unsigned(4 downto 0);
   signal RamVoiceRecord_addrB : tvoicerecords_addrB;
   
   type tvoicerecords_dataB is array(0 to 1) of std_logic_vector(102 downto 0);
   signal RamVoiceRecord_dataB : tvoicerecords_dataB; 
   
   --type tvoicearray is array(0 to 23) of voiceRecord;
   --signal voiceArray : tvoicearray := (others => ((others => '0'), (others => '0'), (others => '0'), (others => '0'), (others => '0'), (others => '0'), (others => '0'), (others => '0')));
   
   -- voice intermediate
   signal adpcmShift     : unsigned(3 downto 0);
   signal adpcmFilter    : unsigned(2 downto 0);
   signal loopEnd        : std_logic;
   signal loopRepeat     : std_logic;
   signal updateRepeat   : std_logic;
   signal sampleIndex    : unsigned(5 downto 0);
   signal irqLookS       : unsigned(6 downto 0);   -- spu-irq-lookahead
   signal irqLookU       : unsigned(15 downto 0);  -- area061-spu-irqlook-cheap
   signal irqLookHit     : std_logic;              -- area061-spu-irqlook-cheap
   signal adpcmData      : std_logic_vector(15 downto 0);
   signal decodeCnt      : integer range 0 to 3;
   signal filterPos      : integer range -128 to 127;
   signal filterNeg      : integer range -128 to 127;
   
   signal gauss1         : signed(15 downto 0);
   signal gauss2         : signed(15 downto 0);
   signal gauss3         : signed(15 downto 0);
   signal gauss4         : signed(15 downto 0);
   
   type tfilterArray is array(0 to 4) of integer range -128 to 127;
   constant filtertablePos : tfilterArray := ( 0, 60, 115, 98, 122 );
	constant filtertableNeg : tfilterArray := ( 0, 0, -52, -55, -60 );
   
   type tadpcmSamples is array(0 to 3) of signed(15 downto 0);
   --type tadpcmSamples is array(0 to 23, 0 to 30) of signed(15 downto 0);
  -- signal adpcmSamples : tadpcmSamples := (others => (others => (others => '0')));
   signal adpcmSamples : tadpcmSamples := (others => (others => '0'));
   
   signal sample         : signed(15 downto 0);
   signal step           : unsigned(15 downto 0);
   signal volumeSetting  : unsigned(15 downto 0);
   signal volumeSettingR : unsigned(15 downto 0);   
   signal adsrSetting    : unsigned(31 downto 0);
   signal adsrVolume     : signed(15 downto 0);
   signal adsrVolumeNew  : signed(15 downto 0);
   
   signal volume         : signed(16 downto 0);  
   signal volLeft        : signed(15 downto 0);  
   signal volRight       : signed(15 downto 0);  
   signal chanLeft       : signed(17 downto 0);  
   signal chanRight      : signed(17 downto 0);  
   
   signal soundleft      : signed(23 downto 0) := (others => '0');  
   signal soundright     : signed(23 downto 0) := (others => '0');     
    
   -- envelope
   type tenvelopeState is
   (
      ENV_IDLE,
      ENV_START,
      ENV_CALC,
      ENV_WRITE
   );
   signal envelopeState      : tenvelopeState := ENV_IDLE;
   signal envelopeVoice      : std_logic := '0'; 
   signal envelopeRight      : std_logic := '0'; 
   signal envelope_startnext : std_logic := '0'; 
   signal envelopeIndex      : integer range 0 to 49;
   signal envVolume          : signed(15 downto 0);
   signal envTicks           : unsigned(23 downto 0);
   signal envTicksNew        : std_logic := '0'; 
   signal envVolLeft         : signed(15 downto 0);  
   signal envVolRight        : signed(15 downto 0); 
   
   -- adsr
   type tadsr_rate   is array(0 to 4) of unsigned(6 downto 0);
   type tadsr_ticks  is array(0 to 4) of unsigned(23 downto 0);
   type tadsr_steps  is array(0 to 4) of signed(15 downto 0);
   type tadsr_target is array(0 to 4) of unsigned(14 downto 0);
   
   signal adsr_dec      : std_logic_vector(0 to 4);
   signal adsr_exp      : std_logic_vector(0 to 4);
   signal adsr_rate     : tadsr_rate;
   signal adsr_ticks    : tadsr_ticks;
   signal adsr_step     : tadsr_steps;
   signal adsr_target   : tadsr_target;
   
   signal reset_adsr    : std_logic := '0';
   -- spu-adsr-lean
   signal adsr_dec_q    : std_logic_vector(0 to 4);
   signal adsr_rate_q   : tadsr_rate;
   
   -- reverb
   signal reverbRight            : std_logic := '0';
   signal reverbCurrentAddress   : unsigned(17 downto 0);
   
   signal reverbsumleft          : signed(23 downto 0) := (others => '0');  
   signal reverbsumright         : signed(23 downto 0) := (others => '0');  
   
   signal reverb_offset_hi      : unsigned(15 downto 0);
   signal reverb_dec             : std_logic;              -- lab-spu
   signal reverbAddAddr          : unsigned(18 downto 0);
   signal reverb_calcAddr        : unsigned(18 downto 0);
   
   signal reverb_count           : integer range 0 to 13;
   
   signal REVERB_mSAME           : unsigned(15 downto 0);
	signal REVERB_mCOMB1          : unsigned(15 downto 0);
	signal REVERB_mCOMB2          : unsigned(15 downto 0);
	signal REVERB_dSAME           : unsigned(15 downto 0);
	signal REVERB_mDIFF           : unsigned(15 downto 0);
	signal REVERB_mCOMB3          : unsigned(15 downto 0);
	signal REVERB_mCOMB4          : unsigned(15 downto 0);
	signal REVERB_dDIFF           : unsigned(15 downto 0);
	signal REVERB_mAPF1           : unsigned(15 downto 0);
	signal REVERB_mAPF2           : unsigned(15 downto 0);
	signal REVERB_vIN             : signed(15 downto 0);
   
   
   
   signal reverb_acc             : signed(19 downto 0);
   signal rv_accnext             : signed(19 downto 0);   -- lab-spu rv-cse2
   signal rv_iiasm               : signed(17 downto 0);
   signal apf1neg                : signed(15 downto 0);
   signal apf2neg                : signed(15 downto 0);
   


   
   -- noise
   signal noiseLevel             : unsigned(15 downto 0);
   signal noiseCnt               : unsigned(31 downto 0);
   signal noiseShift             : unsigned(3 downto 0);   -- CNT(13:10) one ce behind
   signal noiseMask              : unsigned(15 downto 0);  -- noiseCnt(31:16) bits >= old noiseCheck

   -- cd processing
   signal cdProcStep             : integer range 0 to 4 := 4;
   signal cd_next_left           : signed(16 downto 0);
   signal cd_next_right          : signed(16 downto 0);
   -- spu-cd-queue: CD pair of each pending tick, oldest first
   signal cdq_wren               : std_logic := '0';
   signal cdq_wp                 : unsigned(3 downto 0) := (others => '0');
   signal cdq_rp                 : unsigned(3 downto 0) := (others => '0');
   signal cdq_count              : integer range 0 to 16 := 0;
   signal cdq_skip               : std_logic := '0';
   signal cdq_head               : std_logic_vector(31 downto 0);
   signal cd_use_left            : signed(15 downto 0);
   signal cd_use_right           : signed(15 downto 0);

   -- end processing
   signal endProcStep            : integer range 0 to 4 := 4;
   
   signal soundmulresult14       : signed(25 downto 0);
   signal soundmulresult14_1     : signed(25 downto 0);
   signal soundmulresult15       : signed(24 downto 0);
   signal rv_pair26              : signed(25 downto 0);   -- lab-spu rv-cse: shared reverb sums / clamps
   signal rv_pairc               : signed(15 downto 0);
   signal rv_ivop                : signed(25 downto 0);   -- spu-rvw-adders
   signal rv_out15c              : signed(15 downto 0);
   signal soundmul1              : signed(23 downto 0);
   signal soundmul2              : signed(17 downto 0);   -- spu-reverb-operands: IIASM fits

   -- reproducible timing
   signal writeDMAReady          : std_logic;
   signal rep_done               : std_logic := '1';
   signal rep_counter            : integer range 0 to 4095;

   -- savestates
   type t_ssarray is array(0 to 63) of std_logic_vector(31 downto 0);
   signal ss_out : t_ssarray := (others => (others => '0'));
      
   signal ss_voice_loading    : std_logic := '0';
   
   signal ss_timeout          : unsigned(23 downto 0);
      
   -- debug_out
   type outtype is record
      datatype  : integer range 0 to 255;
      addr      : unsigned(15 downto 0);
      data      : unsigned(15 downto 0);
   end record;
   type tdebugout_buf is array(0 to 1023) of outtype;
  
   -- spu-adsr-ticks: the ADSR step of one phase (as the adsr_step(i) process), so
   -- the voice computes only the current phase's step instead of five
   function adsr_step_of(rate : unsigned(6 downto 0); dec : std_logic) return signed is
      variable step : signed(15 downto 0);
      variable high : unsigned(4 downto 0);
      variable onehot : std_logic_vector(0 to 11);
      variable low_bits : std_logic_vector(1 downto 0);
   begin
      high := rate(6 downto 2);
      low_bits := std_logic_vector(rate(1 downto 0)) xor (1 downto 0 => not dec);
      onehot := (others => '0');
      if high >= 11 then onehot(0) := '1'; end if;
      for bit_index in 1 to 11 loop
         if high = 11 - bit_index then onehot(bit_index) := '1'; end if;
      end loop;
      step := (others => '0');
      for bit_index in step'range loop
         if bit_index <= 11 then
            step(bit_index) := onehot(bit_index) and low_bits(0);
         end if;
         if bit_index >= 1 and bit_index <= 12 then
            step(bit_index) := step(bit_index) or (onehot(bit_index - 1) and low_bits(1));
         end if;
         if bit_index >= 2 and bit_index <= 13 then
            step(bit_index) := step(bit_index) or (onehot(bit_index - 2) and not dec);
         end if;
         if bit_index >= 14 then
            step(bit_index) := dec;
         elsif bit_index >= 3 then
            if high >= 14 - bit_index then step(bit_index) := step(bit_index) or dec; end if;
         end if;
      end loop;
      return step;
   end function;

   function sweep_ticks(rate : unsigned(6 downto 0)) return unsigned is
      variable ticks : unsigned(23 downto 0);
   begin
      ticks := (others => '0');
      for bit_index in 0 to 20 loop
         if rate(6 downto 2) = 11 + bit_index then ticks(bit_index) := '1'; end if;
      end loop;
      return ticks;
   end function;

   function adsr_ticks_of(rate : unsigned(6 downto 0); extra : natural) return unsigned is
      variable ticks : unsigned(23 downto 0);
      variable high : unsigned(4 downto 0);
   begin
      high := rate(6 downto 2);
      if high < 11 then high := to_unsigned(11, high'length); end if;
      high := high - extra;
      ticks := (others => '0');
      for bit_index in 0 to 20 loop
         if high = 11 + bit_index then ticks(bit_index) := '1'; end if;
      end loop;
      return ticks;
   end function;


   type tStepRom is array(0 to 255) of signed(15 downto 0);

   function init_step_rom return tStepRom is
      variable words : tStepRom;
      variable dec : std_logic;
   begin
      for address in words'range loop
         dec := '0';
         if address >= 128 then dec := '1'; end if;
         words(address) := adsr_step_of(to_unsigned(address mod 128, 7), dec);
      end loop;
      return words;
   end function;

   signal step_rom : tStepRom := init_step_rom;
   attribute ramstyle of step_rom : signal is "M10K";
   signal voice_step_addr, sweep_step_addr : unsigned(7 downto 0);
   signal voice_step_rom, sweep_step_rom : signed(15 downto 0);

   signal noise_add : unsigned(31 downto 0);   -- spu-shared-adders
   signal mix_opL, mix_opR   : signed(23 downto 0);   -- spu-shared-adders: sound accumulators' operand
   signal mix_rvL, mix_rvR   : signed(23 downto 0);   -- spu-shared-adders: reverb sums' operand
   signal rv_apfsub : unsigned(15 downto 0);   -- spu-shared-adders
begin
   -- spu-irq-lookahead
   irqLookS    <= resize(sampleIndex, 7) + 8;   -- spu-kon-hold: +3
   -- spu-irq-block: a block-start unit matches while the look-ahead is anywhere in that block, the mid unit only
   -- at halfword 4 (S 12-15), as Beetle's per-sample check of the current halfword or its block start
   irqLookU    <= unsigned(IRQ_ADDR) - voice.currentAddr;
   irqLookHit  <= '1' when (irqLookU = 0 and irqLookS < 28) or
                           (irqLookU = 1 and (irqLookS >= 12 and irqLookS < 16)) or
                           (irqLookU = 2 and irqLookS >= 28) else '0';


   -- Both addresses are valid at their existing setup edges, VOICE_PICKSAMPLE
   -- and ENV_START. The next rising edge consumes each registered ROM result.
   process(all)
      variable phase : natural range 0 to 4;
   begin
      phase := ADSR_OFF;
      if voice.adsrphase <= ADSRPHASE_RELEASE then
         phase := to_integer(voice.adsrphase);
      end if;
      voice_step_addr <= unsigned(adsr_dec_q(phase) & std_logic_vector(adsr_rate_q(phase)));
   end process;

   sweep_step_addr <= volumeSetting(13) & volumeSetting(6 downto 0);

   process(clk1x)
   begin
      if rising_edge(clk1x) then
         voice_step_rom <= step_rom(to_integer(voice_step_addr));
         sweep_step_rom <= step_rom(to_integer(sweep_step_addr));
      end if;
   end process;

   -- spu-shared-adders: noiseCnt's one adder (CAPTURE1: by CNT(9:8); CAPTURE2: by the low half against 210)
   noise_add <= to_unsigned(84, 32)       when (state = CAPTURE1 and CNT(9 downto 8) = "01") else
                to_unsigned(140, 32)      when (state = CAPTURE1 and CNT(9 downto 8) = "10") else
                to_unsigned(180, 32)      when (state = CAPTURE1) else
                to_unsigned(16#1FF2E#, 32) when (noiseCnt(15 downto 0) >= 210) else
                to_unsigned(16#10000#, 32);
   -- spu-shared-adders: the mix accumulators' one adder each (RAM_WAIT: CD audio; REVERB_END: reverb out; else voice)
   mix_opL <= resize(cd_next_left, 24)     when (state = RAM_WAIT) else
              resize(soundmulresult15, 24) when (state = REVERB_END) else resize(chanLeft, 24);
   mix_opR <= resize(cd_next_right, 24)    when (state = RAM_WAIT) else
              resize(soundmulresult15, 24) when (state = REVERB_END) else resize(chanRight, 24);
   mix_rvL <= resize(cd_next_left, 24)  when (state = RAM_WAIT) else resize(chanLeft, 24);
   mix_rvR <= resize(cd_next_right, 24) when (state = RAM_WAIT) else resize(chanRight, 24);


   gaussian_mac : psx_spu_gaussian_sum port map (
      x0 => std_logic_vector(adpcmSamples(0)), x1 => std_logic_vector(adpcmSamples(1)),
      x2 => std_logic_vector(adpcmSamples(2)), x3 => std_logic_vector(adpcmSamples(3)),
      c0 => std_logic_vector(gauss1), c1 => std_logic_vector(gauss2),
      c2 => std_logic_vector(gauss3), c3 => std_logic_vector(gauss4), sum => gaussian_sum);

   sdram_voice   <= std_logic_vector(to_unsigned(index, 5));   -- spu-voice-sets
   sdram_isvoice <= ram_isVoice;                               -- spu-voice-sets
   -- spu-cd-queue
   icdq : entity mem.pocket_dpram_sdp
   GENERIC MAP (addr_width => 4, data_width => 32)
   PORT MAP (
      clock_a    => clk1x,
      address_a  => std_logic_vector(cdq_wp),
      data_a     => std_logic_vector(cd_left) & std_logic_vector(cd_right),
      wren_a     => cdq_wren,
      q_a        => open,
      clock_b    => clk1x,
      address_b  => std_logic_vector(cdq_rp),
      data_b     => (others => '0'),
      wren_b     => '0',
      q_b        => cdq_head
   );
   cdq_wren     <= '1' when (ce = '1' and reset = '0' and sampleticks = 16 and cdq_skip = '0') else '0';
   cd_use_left  <= signed(cdq_head(31 downto 16)) when (cdq_count > 0) else cd_left;
   cd_use_right <= signed(cdq_head(15 downto  0)) when (cdq_count > 0) else cd_right;

   ififoIn: entity mem.SyncFifoFallThrough
   generic map
   (
      SIZE             => 256,
      DATAWIDTH        => 34, -- spu-fifo-mode: + committed
      NEARFULLDISTANCE => 126
   )
   port map
   ( 
      clk      => clk1x,     
      reset    => FifoIn_reset,   
                
      Din      => FifoIn_Cm & FifoIn_Tag & FifoIn_Din,     
      Wr       => FifoIn_Wr,      
      Full     => FifoIn_Full,    
      NearFull => FifoIn_NearFull,

      Dout(33)           => FifoIn_CmOut, -- spu-fifo-mode
      Dout(32 downto 16) => FifoIn_TagOut,
      Dout(15 downto  0) => FifoIn_Dout,    
      Rd       => FifoIn_Rd,      
      Empty    => FifoIn_Empty   
   );
   
   ififoOut: entity mem.SyncFifoFallThrough
   generic map
   (
      SIZE             => 64,
      DATAWIDTH        => 16,
      NEARFULLDISTANCE => 32
   )
   port map
   ( 
      clk      => clk1x,     
      reset    => FifoOut_reset,   
                
      Din      => FifoOut_Din,     
      Wr       => FifoOut_Wr,      
      Full     => open,    
      NearFull => FifoOut_NearFull,

      Dout     => FifoOut_Dout,    
      Rd       => FifoOut_Rd,      
      Empty    => FifoOut_Empty   
   );
   
   FifoOut_Rd   <= dma_read     when (FifoOut_Empty = '0') else '0';
   dma_readdata <= FifoOut_Dout when (FifoOut_Empty = '0') else (others => '0');
   
   -- An address change may start one block with the old data still queued.
   -- Leave at least the old FIFO capacity available for the new block.
   writeDMAReady <= rep_done when (REPRODUCIBLESPUDMA = '1') else
                    '1' when (ta_pend = '1' and FifoIn_NearFull = '0') else
                    FifoIn_Empty;
   
   STAT(15) <= '0'; -- unused
   STAT(14) <= '0'; -- unused
   STAT(13) <= '0'; -- unused
   STAT(12) <= '0'; -- unused
   captureNext <= capturePosition + 2;
   keyon_due <= voice.keyArmed when not (capturePosition(1) = '0') else '0';   -- spu-key-slot: one sample after the slot
   STAT(11) <= captureHalf;   -- spu-key-slot: shown from sampleticks FLAG_TICK of the sample that writes it
   STAT(10) <= busy; -- Data Transfer Busy Flag
   STAT( 9) <= '1' when (CNT(5 downto 4) = "10" and STAT(5 downto 4) = "10" and writeDMAReady = '1') else '0'; -- Data Transfer DMA Write Request   -- todo no$ has 9 as read, duckstation 9 as write?
   STAT( 8) <= '1' when (CNT(5 downto 4) = "11" and STAT(5 downto 4) = "11" and rd_shown = '1') else '0'; -- spu-stat-snap; -- Data Transfer DMA Read Request    -- todo no$ has 8 as write, duckstation 8 as read?
   STAT( 7) <= STAT(8) or STAT(9); -- Data Transfer DMA Read/Write Request ;seems to be same as SPUCNT.Bit5
   STAT( 6) <= IRQ9;
   STAT(5 downto 0) <= global_scan_pad(5 downto 0) when global_scan_pad(6) = '1' else CNT(5 downto 0);

   spu_dmaRequest <= '1' when (STAT(9) = '1' or (CNT(5 downto 4) = "11" and STAT(5 downto 4) = "11" and FifoOut_NearFull = '1')) else '0';   -- spu-stat-snap: the DMA request is live
   spu_dmaWriteSpace <= '1' when (CNT(5 downto 4) = "10" and
                                  FifoIn_NearFull = '0') else '0';
   
   
   ispu_gauss : entity work.spu_gauss_r -- spu-bank
   port map
   (
      clk1x          => clk1x,        
      interpolIndex  => voice.adpcmSamplePos(11 downto 4),
      sampleIdx      => voice.adpcmSamplePos(13 downto 12),
      gauss1         => gauss1,       
      gauss2         => gauss2,       
      gauss3         => gauss3,       
      gauss4         => gauss4       
   );
   
-- VOICEREGS  
 
   gVOICEREGS : for i in 0 to 1 generate
   begin
      guest_table : if i /= 1 generate
         -- Guest readback copy in block RAM, read on the falling edge.
         ram : entity mem.pocket_dpram_sdp
         generic map (addr_width => 8, data_width => 16)
         port map (
            clock_a => clk1x,
            address_a => std_logic_vector(RamVoice_addrA),
            data_a => RamVoice_dataA, wren_a => RamVoice_write,
            q_a => open,
            clock_b => not clk1x,
            address_b => std_logic_vector(RamVoice_addrB(i)),
            data_b => (others => '0'), wren_b => '0',
            q_b => RamVoice_dataB(i)
         );
      end generate;
      context_table : if i = 1 generate
         ram : entity mem.pocket_dpram_sdp
         generic map (addr_width => 8, data_width => 16)
         port map (
            clock_a => clk1x,
            address_a => std_logic_vector(RamVoice_addrA),
            data_a => RamVoice_dataA, wren_a => RamVoice_write,
            q_a => open,
            clock_b => not clk1x,
            address_b => std_logic_vector(RamVoice_addrB(i)),
            data_b => (others => '0'), wren_b => '0',
            q_b => RamVoice_dataB(i)
         );
      end generate;
   end generate;
   
   RamVoice_addrB(0) <= bus_addr(8 downto 1);
   
   RamVoice_addrB(1) <=                         to_unsigned(((index * 8) + 4), 8) when (state = VOICE_START)      else -- read ADSR Attack / Decay / Sustain / Release
                        to_unsigned(((index * 8) + 5), 8) when (state = VOICE_READHEADER) else -- read ADSR Attack / Decay / Sustain / Release
                        to_unsigned(((index * 8) + 0), 8) when (state = VOICE_EVALHEADER) else -- read Volume Left  
                        to_unsigned(((index * 8) + 1), 8) when (state = VOICE_EVALSAMPLE) else -- read Volume Right
                        to_unsigned(((index * 8) + 6), 8) when (state = VOICE_PICKSAMPLE) else -- read ADSR Current Volume
                        to_unsigned(((index * 8) + 2), 8) when (state = VOICE_APPLYADSR)  else -- read ADPCM Sample Rate
                        to_unsigned(((index * 8) + 3), 8) when (state = VOICE_CHECKKEY)   else -- read ADPCM Start Address
                        to_unsigned(((index * 8) + 7), 8) when (state = VOICE_CHECKEND)   else -- read ADPCM Repeat Address
                        (others => '0');
                        
-- VOICEVOLUMES
 
   gVOICEVOLUMES : for i in 0 to 1 generate
   begin
      guest_table : if i /= 1 generate
         -- Guest readback copy in block RAM, read on the falling edge.
         ram : entity mem.pocket_dpram_sdp
         generic map (addr_width => 6, data_width => 16)
         port map (
            clock_a => clk1x,
            address_a => std_logic_vector(RamVoiceVolumes_addrA),
            data_a => RamVoiceVolumes_dataA, wren_a => RamVoiceVolumes_write,
            q_a => open,
            clock_b => not clk1x,
            address_b => std_logic_vector(RamVoiceVolumes_addrB(i)),
            data_b => (others => '0'), wren_b => '0',
            q_b => RamVoiceVolumes_dataB(i)
         );
      end generate;
      context_table : if i = 1 generate
         ram : entity mem.pocket_dpram_sdp
         generic map (addr_width => 6, data_width => 16)
         port map (
            clock_a => clk1x,
            address_a => std_logic_vector(RamVoiceVolumes_addrA),
            data_a => RamVoiceVolumes_dataA, wren_a => RamVoiceVolumes_write,
            q_a => open,
            clock_b => not clk1x,
            address_b => std_logic_vector(RamVoiceVolumes_addrB(i)),
            data_b => (others => '0'), wren_b => '0',
            q_b => RamVoiceVolumes_dataB(i)
         );
      end generate;
   end generate;
   
   RamVoiceVolumes_addrB(0) <= bus_addr(6 downto 1);
   
   RamVoiceVolumes_addrB(1) <= SS_Adr(5 downto 0)                when (SS_rden = '1')            else 
                               to_unsigned(((index * 2) + 0), 6) when (state = VOICE_START)      else -- left value
                               to_unsigned(((index * 2) + 1), 6);                                     -- right value
     
-- VOICERECORDS
 
   gVOICERECORDS : for i in 0 to 1 generate
   begin
      guest_table : if i /= 0 generate
      itagramVOICECORDS : entity mem.RamMLAB
      GENERIC MAP 
      (
         width         => 103,
         widthad       => 5,
         width_byteena => 1
      )
      PORT MAP (
         inclock    => clk1x,
         wren       => RamVoiceRecord_write,
         data       => RamVoiceRecord_dataA,
         wraddress  => std_logic_vector(RamVoiceRecord_addrA),
         rdaddress  => std_logic_vector(RamVoiceRecord_addrB(i)),
         q          => RamVoiceRecord_dataB(i)
      );
      end generate;
      context_table : if i = 0 generate
         ram : entity mem.pocket_dpram_sdp
         generic map (addr_width => 5, data_width => 103)
         port map (
            clock_a => clk1x,
            address_a => std_logic_vector(RamVoiceRecord_addrA),
            data_a => RamVoiceRecord_dataA, wren_a => RamVoiceRecord_write,
            q_a => open,
            clock_b => not clk1x,
            address_b => std_logic_vector(RamVoiceRecord_addrB(i)),
            data_b => (others => '0'), wren_b => '0',
            q_b => RamVoiceRecord_dataB(i)
         );
      end generate;
   end generate;
   
   RamVoiceRecord_addrB(0)  <= SS_Adr(6 downto 2) when (save_spu_quiet = '1') else to_unsigned(index, 5);
   
   RamVoiceRecord_addrB(1)  <= SS_Adr(6 downto 2);
     
   global_scan <= global_scan_pad & std_logic_vector(cd_next_right) & std_logic_vector(cd_next_left) & CURVOL_R & CURVOL_L & IRQ9 & ENDX & irqSaved & voice_repeatWrite & voice_adsrWrite & std_logic_vector(noiseCnt) & std_logic_vector(noiseLevel) & reverbRight & std_logic_vector(reverbCurrentAddress) & std_logic_vector(ramTransferAddr) & std_logic_vector(capturePosition);
   global_scan_access <= '1' when save_spu_quiet = '1' and SS_Adr >= 32 and SS_Adr <= 39 else '0';
   global_scan_next <= SS_DataWrite & global_scan(255 downto 32) when global_scan_access = '1' and SS_wren = '1' else
                       global_scan(31 downto 0) & global_scan(255 downto 32);
   RamVoiceRecord_dataA <= voice.ignoreLoopWB &
                            voice.firstBlock &
                            voice.keyArmed & std_logic_vector(voice.keyWarm) & std_logic_vector(voice.adsrTicks(20 downto 0)) &
                            std_logic_vector(voice.adsrphase) &
                            std_logic_vector(voice.adpcmDecodePtr) &
                            std_logic_vector(voice.adpcmSamplePos) &
                            std_logic_vector(voice.adpcmLast1) &
                            std_logic_vector(voice.adpcmLast0) &
                            std_logic_vector(voice.currentAddr);
   -- synthesis translate_off
   process (clk1x)
   begin
      if rising_edge(clk1x) then
         if RamVoiceRecord_write = '1' then
            assert RamVoiceRecord_dataA = record_expected
               report "Record-feed payload differs from source latch" severity failure;
         end if;
         if ss_voice_loading = '1' and RamVoice_addrA < 24 then
            assert state = IDLE or reset = '1'
               report "Record initialization overlaps active voice" severity failure;
         end if;
         if SS_wren = '1' and SS_Adr >= 384 and SS_Adr < 480 then
            assert save_spu_quiet = '1'
               report "Record restore requires quiet SPU" severity failure;
         end if;
      end if;
   end process;
   -- synthesis translate_on
   RamVoiceVolumes_dataA <= (others => '0') when volume_feed_zero = '1' else std_logic_vector(envVolume);
   EnvCounterRam_dataA <= (others => '0') when counter_feed_zero = '1' else envTicksNew & std_logic_vector(envTicks);
   pending_samples : for i in 0 to 3 generate
      adpcm_ram_data_a(i) <= (others => '0') when adpcm_feed_mode = 0 else
                            std_logic_vector(voice.adpcmLast0) when adpcm_feed_mode = 1 else adpcm_ram_q_b(i);
   end generate;
   -- synthesis translate_off
   process (clk1x)
   begin
      if rising_edge(clk1x) then
         if RamVoiceVolumes_write = '1' then
            assert RamVoiceVolumes_dataA = volume_expected report "Volume-feed payload differs from source latch" severity failure;
         end if;
         if EnvCounterRam_write = '1' then
            assert EnvCounterRam_dataA = counter_expected report "Counter-feed payload differs from source latch" severity failure;
         end if;
         for i in 0 to 3 loop
            if adpcm_ram_wren_a(i) = '1' then
               assert adpcm_ram_data_a(i) = adpcm_expected(i) report "Sample-feed payload differs from source latch" severity failure;
            end if;
         end loop;
         if SS_wren = '1' and ((SS_Adr >= 256 and SS_Adr < 304) or (SS_Adr >= 320 and SS_Adr < 370)) then
            assert envelopeState = ENV_IDLE and save_spu_quiet = '1'
               report "Envelope restore requires idle working state" severity failure;
         end if;
      end if;
   end process;
   -- synthesis translate_on
   sample_save_scan <= '1' when save_spu_quiet = '1' and SS_Adr(8 downto 7) = "01" else '0';
   sample_save_addr_a <= sample_save_page(0) & SS_Adr(6 downto 0) when sample_save_scan = '1' else adpcm_ram_address_a;
   sample_save_ports : for bank in 0 to 3 generate
      sample_save_addr_b(bank) <= sample_save_page(0) & SS_Adr(6 downto 0) when sample_save_scan = '1' else adpcm_ram_address_b(bank);
      sample_save_data_a(bank) <= SS_DataWrite(15 downto 0) when sample_save_scan = '1' and bank mod 2 = 0 else
                                 SS_DataWrite(31 downto 16) when sample_save_scan = '1' else adpcm_ram_data_a(bank);
      sample_save_we_a(bank) <= SS_wren when sample_save_scan = '1' and to_integer(sample_save_page(1 downto 1)) = bank / 2 else
                               '0' when sample_save_scan = '1' else adpcm_ram_wren_a(bank);
   end generate;
-- adpcmSamples
   gram_adpcmSamples: for i in 0 to 3 generate
   begin
      iram_adpcmSamples: entity mem.pocket_dpram_sdp
      generic map (addr_width => 8, data_width => 16)
      port map
      (
         clock_a     => clk1x,
         address_a   => std_logic_vector(sample_save_addr_a),
         data_a      => sample_save_data_a(i),
         wren_a      => sample_save_we_a(i),
         
         clock_b     => clk1x,
         address_b   => std_logic_vector(sample_save_addr_b(i)),
         data_b      => x"0000",
         wren_b      => '0',
         q_b         => adpcm_ram_q_b(i)
      );
   end generate; 
   
-- envelopecounters  
 
   iEnvCounterRam : entity mem.pocket_dpram_sdp
   generic map (addr_width => 6, data_width => 25)
   port map (
      clock_a => clk1x,
      address_a => std_logic_vector(EnvCounterRam_addrA),
      data_a => EnvCounterRam_dataA, wren_a => EnvCounterRam_write,
      q_a => open,
      clock_b => not clk1x,
      address_b => std_logic_vector(EnvCounterRam_addrB),
      data_b => (others => '0'), wren_b => '0',
      q_b => EnvCounterRam_dataB
   );
   
   EnvCounterRam_addrB <= (SS_Adr(5 downto 0)) when (SS_rden = '1') else to_unsigned(envelopeIndex, 6);
     
-- savestates
     
   ss_out(2)( 9 downto 0)   <= std_logic_vector(capturePosition);
   ss_out(3)(18 downto 0)   <= std_logic_vector(ramTransferAddr);   
   ss_out(4)(17 downto 0)   <= std_logic_vector(reverbCurrentAddress);
   ss_out(4)(31)            <= reverbRight;
   ss_out(5)(15 downto 0)   <= std_logic_vector(noiseLevel);
   ss_out(6)(31 downto 0)   <= std_logic_vector(noiseCnt);
   ss_out(7) <= sound_out_right & sound_out_left;
   ss_out(19) <= (31 downto 2 => '0') & rvLastValid;
   ss_out(20) <= (31 downto 17 => '0') & std_logic_vector(cd_next_left);
   ss_out(21) <= (31 downto 17 => '0') & std_logic_vector(cd_next_right);
   ss_out(22) <= (31 downto 1 => '0') & irqSaved;
   ss_out(8) <= x"00" & voice_adsrWrite;
   ss_out(9) <= x"00" & voice_repeatWrite;

      

-- cpu interface + processing
   process(clk1x)
      variable env_calcticks       : unsigned(23 downto 0);
      variable env_rate            : unsigned(6 downto 0);
      variable env_calcstep        : signed(16 downto 0);
      variable envVolumeSum        : signed(17 downto 0);
      variable adsr_rateshift      : integer range 0 to 11;
      variable adsr_index          : integer range 0 to 4;
      variable tk_mode             : integer range 0 to 2;   -- spu-adsr-ticks: 1 decode, 2 value
      variable tk_rate             : unsigned(6 downto 0);
      variable tk_extra            : integer range 0 to 2;
      variable tk_val              : unsigned(23 downto 0);
      variable adsr_stepcalc       : signed(16 downto 0);
      variable adsr_volumeCalc     : signed(16 downto 0);
      variable adsrVolumeSum       : signed(17 downto 0);
      variable adpcm_nibble : signed(3 downto 0);
      variable adpcm_decode_0      : signed(15 downto 0);
      variable adpcm_decode_1      : signed(17 downto 0);
      variable adpcm_decode_2      : signed(17 downto 0);
      variable adpcm_decode_sum    : signed(19 downto 0);
      variable adpcm_decode_result : signed(15 downto 0);
      variable adpcm_decode_target : integer range 0 to 3;
      variable interpol1           : signed(30 downto 0);
      variable interpol2           : signed(30 downto 0);
      variable interpol3           : signed(30 downto 0);
      variable interpol4           : signed(30 downto 0);
      variable soundmulresult      : signed(41 downto 0);
      variable reverbInputLeft_v   : signed(15 downto 0);
      variable reverbInputRight_v  : signed(15 downto 0);
      variable rv_cdl_v, rv_cdr_v  : signed(23 downto 0);   -- lab-spu rv-cse
      variable rvw_we              : std_logic;
      variable rvw_addr            : integer range 0 to 31;
      variable rvw_data            : std_logic_vector(15 downto 0);
      variable rvw_src             : integer range 0 to 7;   -- lab-rvw: write source code
      -- One-hot writes to the transfer address. Later sources retain their priority.
      variable transfer_update     : std_logic_vector(5 downto 0);
      variable cfg_we              : std_logic;              -- spu-cfg-mlab
      variable cfg_wa              : integer range 0 to 15;
   begin
      if (rising_edge(clk1x)) then

         transfer_update := (others => '0');
         cfg_we := '0'; cfg_wa := 0;   -- spu-cfg-mlab
         rvw_we := '0'; rvw_addr := 0; rvw_data := (others => '0'); rvw_src := 0;   -- lab-rvw
         tk_mode := 0; tk_rate := (others => '0'); tk_extra := 0; tk_val := (others => '0');   -- no state kept
            
         sound_out_valid <= '0';
         FifoIn_Wr               <= '0';
         FifoIn_Rd               <= '0';
         FifoIn_reset            <= '0';
         
         FifoOut_Wr              <= '0';
         FifoOut_reset           <= '0';
               
         RamVoice_write          <= '0';
         RamVoiceVolumes_write   <= '0';
         RamVoiceRecord_write    <= '0';
            
         adpcm_ram_wren_a        <= (others => '0');
               
         EnvCounterRam_write     <= '0';
               
         ram_request             <= '0';
         ram_check_irq           <= '0';
         ram_isTransfer          <= '0';
         ram_isVoice             <= '0';
         ram_isReverb            <= '0';
            
         sound_timeout           <= '0';
         
         if (SS_reset = '1') then
            ss_voice_loading <= '1';
            RamVoice_write <= '1';
            RamVoice_dataA <= x"0000";
            RamVoice_addrA <= (others => '0');
         end if;
         
         if (ss_voice_loading = '1') then
            RamVoice_write <= '1';
            RamVoice_addrA <= RamVoice_addrA + 1;
            if (RamVoice_addrA = 191) then
               ss_voice_loading <= '0';
            end if;
            if (RamVoice_addrA < 48) then
               RamVoiceVolumes_write <= '1';
               volume_feed_zero <= '1';
               -- synthesis translate_off
               volume_expected <= (others => '0');
               -- synthesis translate_on
               RamVoiceVolumes_addrA <= RamVoice_addrA(5 downto 0);
            end if;
            if (RamVoice_addrA < 50) then
               EnvCounterRam_write <= '1';
               EnvCounterRam_addrA <= RamVoice_addrA(5 downto 0);
               counter_feed_zero <= '1';
               -- synthesis translate_off
               counter_expected <= (others => '0'); 
               -- synthesis translate_on
            end if;
            if (RamVoice_addrA < 24) then
               RamVoiceRecord_write <= '1';
               voice <= ((others => '0'), (others => '0'), (others => '0'), (others => '0'), (others => '0'), (others => '0'), (others => '0'), '0', '0', "00", '0');
               -- synthesis translate_off
               record_expected <= (others => '0');
               -- synthesis translate_on
               RamVoiceRecord_addrA <= RamVoice_addrA(4 downto 0);
            end if;
            adpcm_ram_address_a    <= RamVoice_addrA;
            adpcm_feed_mode <= 0;
            -- synthesis translate_off
            adpcm_expected <= (others => (others => '0'));
            -- synthesis translate_on
            adpcm_ram_wren_a       <= "1111";
         end if;
      
         if (reset = '1') then
            
            state                <= IDLE;
            irqOut               <= '0';
            irqSaved             <= '0';
            stashedSamples       <= 0;
            cdq_wp               <= (others => '0');
            cdq_rp               <= (others => '0');
            cdq_count            <= 0;
            cdq_skip             <= '0';
            
            FifoOut_Cnt          <= 0;
            FifoOut_reset        <= '1';
            FifoIn_reset         <= '1';
            ta_pend              <= '0'; -- spu-fifo-keep
            man_go               <= '0'; fifo_flush <= '0'; -- spu-fifo-mode
               
            sound_out_left       <= (others => '0');
            sound_out_right      <= (others => '0');
            
            rvLastValid          <= "00";
            rvh_ptr              <= (others => '0');   -- spu-rvlp-ram: history reads as 0
            rvh_cnt              <= 0;
            rvh_seq              <= 0;
            
            cd_next_left         <= (others => '0');
            cd_next_right        <= (others => '0');
               
            global_scan_pad <= (others => '0'); global_scan_index <= 0;
            sample_save_page <= (others => '0');
            sampleticks          <= to_unsigned(512, 10); --unsigned(ss_in(1)(9 downto 0));
            
            if (loading_savestate = '0') then
               global_scan_pad(6) <= '1';
               capturePosition      <= (others => '0');
               transfer_update := "000001";
               reverbCurrentAddress <= (others => '0');
               reverbRight          <= '0';
               noiseLevel           <= x"0001";
               noiseCnt             <= (others => '0');
               
               IRQ9                 <= '0';
                  
               KEYON                <= (others => '0');
               KEYOFF               <= (others => '0');
               ENDX                 <= (others => '0');
                     
               VOLUME_LEFT          <= (others => '0');
               VOLUME_RIGHT         <= (others => '0');
               TRANSFERADDR         <= (others => '0');
               CNT		            <= (others => '0');
               TRANSFER_CNT         <= (others => '0');
               EXT_VOL_L	         <= (others => '0');
               EXT_VOL_R	         <= (others => '0');
               CURVOL_L	            <= (others => '0');
               CURVOL_R	            <= (others => '0');
               IRQ_ADDR             <= (others => '0');
               rvValid              <= (others => '0');
               cfgValid             <= (others => '0');   -- spu-cfg-mlab
               staticValid          <= (others => '0');
               REVERB_mBASE         <= (others => '0');
               REVERB_vIIR          <= (others => '0');
               REVERB_vCOMB1        <= (others => '0');
               REVERB_vCOMB2        <= (others => '0');
               REVERB_vCOMB3        <= (others => '0');
               REVERB_vCOMB4        <= (others => '0');
               REVERB_vWALL         <= (others => '0');
               REVERB_vAPF1         <= (others => '0');
               REVERB_vAPF2         <= (others => '0');
               REVERB_mLSAME        <= (others => '0');
               REVERB_mRSAME        <= (others => '0');
               REVERB_mLCOMB1       <= (others => '0');
               REVERB_mRCOMB1       <= (others => '0');
               REVERB_mLCOMB2       <= (others => '0');
               REVERB_mRCOMB2       <= (others => '0');
               REVERB_dLSAME        <= (others => '0');
               REVERB_dRSAME        <= (others => '0');
               REVERB_mLDIFF        <= (others => '0');
               REVERB_mRDIFF        <= (others => '0');
               REVERB_mLCOMB3       <= (others => '0');
               REVERB_mRCOMB3       <= (others => '0');
               REVERB_mLCOMB4       <= (others => '0');
               REVERB_mRCOMB4       <= (others => '0');
               REVERB_dLDIFF        <= (others => '0');
               REVERB_dRDIFF        <= (others => '0');
               REVERB_mLAPF1        <= (others => '0');
               REVERB_mRAPF1        <= (others => '0');
               REVERB_mLAPF2        <= (others => '0');
               REVERB_mRAPF2        <= (others => '0');
               REVERB_vLIN          <= (others => '0');
               REVERB_vRIN          <= (others => '0');
            end if;
            
         elsif ((global_scan_access = '1' and (SS_rden = '1' or SS_wren = '1')) or
                (save_spu_hold = '0' and global_scan_index /= 0)) then
            capturePosition <= unsigned(global_scan_next(9 downto 0));
            transfer_update := "000010";
            reverbCurrentAddress <= unsigned(global_scan_next(46 downto 29));
            reverbRight <= global_scan_next(47);
            noiseLevel <= unsigned(global_scan_next(63 downto 48));
            noiseCnt <= unsigned(global_scan_next(95 downto 64));
            voice_adsrWrite <= global_scan_next(119 downto 96);
            voice_repeatWrite <= global_scan_next(143 downto 120);
            irqSaved <= global_scan_next(144);
            ENDX <= global_scan_next(176 downto 145);
            IRQ9 <= global_scan_next(177);
            CURVOL_L <= global_scan_next(193 downto 178);
            CURVOL_R <= global_scan_next(209 downto 194);
            cd_next_left <= signed(global_scan_next(226 downto 210));
            cd_next_right <= signed(global_scan_next(243 downto 227));
            global_scan_pad <= global_scan_next(255 downto 244);
            if global_scan_index = 7 then global_scan_index <= 0; else global_scan_index <= global_scan_index + 1; end if;
         elsif (SS_wren = '1') then
            if SS_Adr = 63 then sample_save_page <= unsigned(SS_DataWrite(1 downto 0)); end if;
            if sample_save_scan = '0' then
            
                                                                                               
                                                                                                       
                                                                                                 
            
            
            if (SS_Adr >= 256 and SS_Adr < 304) then
               RamVoiceVolumes_write <= '1';
               envVolume <= signed(SS_DataWrite(15 downto 0)); volume_feed_zero <= '0';
               -- synthesis translate_off
               volume_expected <= SS_DataWrite(15 downto 0);
               -- synthesis translate_on
               RamVoiceVolumes_addrA <= SS_Adr(5 downto 0);
            end if;
            
            if (SS_Adr >= 320 and SS_Adr < 370) then
               EnvCounterRam_write <= '1';
               EnvCounterRam_addrA <= SS_Adr(5 downto 0);
               envTicksNew <= SS_DataWrite(24); envTicks <= resize(unsigned(SS_DataWrite(20 downto 0)), 24); counter_feed_zero <= '0';
               -- synthesis translate_off
               counter_expected <= SS_DataWrite(24 downto 0);
               -- synthesis translate_on
            end if;
            
            if (SS_Adr >= 384 and SS_Adr < 480) then
               RamVoiceRecord_addrA <= SS_Adr(6 downto 2);
               case (SS_Adr(1 downto 0)) is
                  when "00" =>
                     voice.currentAddr <= unsigned(SS_DataWrite(15 downto  0));
                     -- synthesis translate_off
                     record_expected(15 downto  0) <= SS_DataWrite(15 downto  0); --voice.currentAddr
                     -- synthesis translate_on
                  
                  when "01" =>
                     voice.adpcmLast0 <= signed(SS_DataWrite(15 downto  0));
                     -- synthesis translate_off
                     record_expected(31 downto 16) <= SS_DataWrite(15 downto  0); -- voice.adpcmLast0
                     -- synthesis translate_on
                     voice.adpcmLast1 <= signed(SS_DataWrite(31 downto 16));
                     -- synthesis translate_off
                     record_expected(47 downto 32) <= SS_DataWrite(31 downto 16); -- voice.adpcmLast1
                     -- synthesis translate_on
                  
                  when "10" =>
                     voice.adpcmSamplePos <= unsigned(SS_DataWrite(19 downto  0));
                     -- synthesis translate_off
                     record_expected(67 downto 48) <= SS_DataWrite(19 downto  0); -- voice.adpcmSamplePos
                     -- synthesis translate_on
                     voice.adpcmDecodePtr <= unsigned(SS_DataWrite(25 downto 20));
                     -- synthesis translate_off
                     record_expected(73 downto 68) <= SS_DataWrite(25 downto 20); -- voice.adpcmDecodePtr
                     -- synthesis translate_on
                     voice.adsrphase <= unsigned(SS_DataWrite(28 downto 26));
                     -- synthesis translate_off
                     record_expected(76 downto 74) <= SS_DataWrite(28 downto 26); -- voice.adsrphase
                     -- synthesis translate_on
                     
                  when "11" =>
                     tk_mode := 2; tk_val := "000" & unsigned(SS_DataWrite(20 downto 0));
                     -- synthesis translate_off
                     record_expected(100 downto 77) <= SS_DataWrite(28 downto 26) & SS_DataWrite(20 downto 0); -- voice.adsrTicks
                     -- synthesis translate_on
                     voice.firstBlock <= SS_DataWrite(24);
                     -- synthesis translate_off
                     record_expected(101) <= SS_DataWrite(24);          -- voice.firstBlock
                     -- synthesis translate_on
                     voice.ignoreLoopWB <= SS_DataWrite(25);
                     voice.keyWarm <= unsigned(SS_DataWrite(27 downto 26));
                     voice.keyArmed <= SS_DataWrite(28);   -- spu-key-slot
                     -- synthesis translate_off
                     record_expected(102) <= SS_DataWrite(25);          -- voice.ignoreLoopWB
                     -- synthesis translate_on
                     RamVoiceRecord_write <= '1';
                  
                  when others =>
               end case;
            end if;
            
            end if; -- legacy context write, not decoded sample memory
         elsif (ce = '1') then
         
            irqOut <= '0';
            
            envelope_startnext <= '0';
            
            if ((ram_request = '1' or ram_check_irq = '1') and cnt(15) = '1' and cnt(6) = '1' and (IRQ_ADDR = ram_Adr(18 downto 3)) and irq9 = '0') and save_spu_quiet = '0' then   -- spu-save-noirq: not the save engine's accesses
               if (state /= VOICE_EVALHEADER and state /= VOICE_EVALSAMPLE) then -- spu-irq-lookahead: voice reads use the look-ahead check
                  if (REPRODUCIBLESPUIRQ = '1') then
                     irqSaved <= '1';
                  else
                     IRQ9 <= '1';
                     irqOut <= '1';
                  end if;
               end if;
            end if;
            
            -- spu-irq-lookahead: compare the IRQ address with the 8-byte unit holding sample index + 5
            -- (the next block's unit unless this block ends in a loop/end flag; that block is checked after the jump)
            -- (a pending key-on restarts the voice: the old position is not read; the PS1 reads the new header
            -- in the key-on pass, checked at VOICE_CHECKKEY)
            if (state = VOICE_EVALHEADER and ram_done = '1' and keyon_due = '0' and cnt(15) = '1' and cnt(6) = '1' and IRQ9 = '0') then
               if ((irqLookS < 28 or ram_dataRead(8) = '0') and irqLookHit = '1') then
                  IRQ9   <= '1';
                  irqOut <= '1';
               end if;
            end if;
            if (state = VOICE_CHECKKEY and keyon_due = '1' and cnt(15) = '1' and cnt(6) = '1' and IRQ9 = '0' and
                IRQ_ADDR = RamVoice_dataB(1)(15 downto 1) & '0') then
               IRQ9   <= '1';
               irqOut <= '1';
            end if;

            if (SPUIRQTrigger = '1') then
               if (REPRODUCIBLESPUIRQ = '1') then
                  irqSaved <= '1';
               else
                  IRQ9 <= '1';
                  irqOut <= '1';
               end if;
            end if;
         
            if (bus_write = '1') then
               
               if (bus_addr < 16#180#) then
                  RamVoice_write <= '1';
                  RamVoice_dataA <= bus_dataWrite;
                  RamVoice_addrA <= bus_addr(8 downto 1);

                  case (bus_addr(3 downto 0)) is
                     when x"8" | x"A" => if save_spu_hold = '0' then voice_adsrWrite(to_integer(bus_addr(8 downto 4))) <= '1'; end if;
                     when x"E"        => if save_spu_hold = '0' then voice_repeatWrite(to_integer(bus_addr(8 downto 4))) <= '1'; end if;
                     when others => null;
                  end case;
                  
               else
                  if (bus_addr(9 downto 6) = "0110" and bus_addr(0) = '0' and STATIC_RB(rv_guest_addr) = '1') then
                     staticValid(rv_guest_addr)    <= '1';
                  end if;
                  if (((bus_addr(9 downto 6) = "0110" and STATIC_RB(rv_guest_addr) = '1') or bus_addr(9 downto 6) = "0111") and bus_addr(0) = '0') then
                     rvGuestStatic(to_integer(bus_addr(6 downto 1))) <= bus_dataWrite;   -- lab-spu rv-gs: one write port
                  end if;
                  if (bus_addr(9 downto 6) = "0111" and bus_addr(0) = '0') then
                     rvTable_engine(rv_guest_addr) <= bus_dataWrite;
                     rvValid(rv_guest_addr)        <= '1';
                  end if;
                  case (to_integer(bus_addr)) is
                     when 16#180# => VOLUME_LEFT               <= bus_dataWrite;
                     when 16#182# => VOLUME_RIGHT              <= bus_dataWrite;
                  
                     when 16#188# => KEYON(15 downto 0)        <= bus_dataWrite;
                     when 16#18A# => KEYON(31 downto 16)       <= bus_dataWrite;
                     when 16#18C# => KEYOFF(15 downto 0)       <= bus_dataWrite;
                     when 16#18E# => KEYOFF(31 downto 16)      <= bus_dataWrite;
                     when 16#190# => cfg_we := '1'; cfg_wa := 0;   -- spu-cfg-mlab
                     when 16#192# => cfg_we := '1'; cfg_wa := 1;   -- spu-cfg-mlab
                     when 16#194# => cfg_we := '1'; cfg_wa := 2;   -- spu-cfg-mlab
                     when 16#196# => cfg_we := '1'; cfg_wa := 3;   -- spu-cfg-mlab
                     when 16#198# => cfg_we := '1'; cfg_wa := 4;   -- spu-cfg-mlab
                     when 16#19A# => cfg_we := '1'; cfg_wa := 5;   -- spu-cfg-mlab
                     
                     when 16#1A4# => IRQ_ADDR                  <= bus_dataWrite;
                                     
                     when 16#1A6# => 
                        TRANSFERADDR     <= bus_dataWrite;
                        if ((FifoIn_Empty = '0' and FifoIn_CmOut = '1') or (FifoIn_Wr = '1' and FifoIn_Cm = '1')) then -- spu-fifo-keep: after the FIFO drains; spu-fifo-mode: committed data only
                           ta_pend <= '1';
                           ta_next <= unsigned(bus_dataWrite) & "000";
                        else
                           ta_pend          <= '0';
                           transfer_update := "000100";
                        end if;
                     
                     when 16#1A8# =>
                        if (FifoIn_Full = '0') then
                           FifoIn_Wr  <= '1';
                           FifoIn_Din <= bus_dataWrite;
                           if (CNT(5 downto 4) = "10" or (CNT(5 downto 4) = "01" and man_go = '1')) then FifoIn_Cm <= '1'; else FifoIn_Cm <= '0'; end if; -- spu-fifo-mode
                           FifoIn_Tag <= ta_pend & std_logic_vector(ta_next(18 downto 3));
                           ta_pend    <= '0';
                        end if;
                                                             
                     when 16#1AA# => 
                        if ((CNT(5 downto 4) /= bus_dataWrite(5 downto 4)) and bus_dataWrite(5 downto 4) = "00") then
                           if (CNT(5 downto 4) = "11") then -- read
                              FifoOut_reset <= '1';
                           else -- write: spu-fifo-keep, the write FIFO still drains to SPU RAM
                              null;
                           end if;
                        end if;

                        if (bus_dataWrite(5 downto 4) /= "01") then man_go <= '0'; end if; -- spu-fifo-mode
                        if (bus_dataWrite(5 downto 4) = "11" and CNT(5 downto 4) /= "11") then fifo_flush <= '1'; end if; -- spu-fifo-mode
                        -- todo if enable turned off changed -> mute
                        CNT <= bus_dataWrite;
                        
                        if (bus_dataWrite(6) = '0') then
                           IRQ9 <= '0';
                        end if;
                        
                     when 16#1AC# => TRANSFER_CNT              <= bus_dataWrite;
                                     
                     when 16#1B0# => cfg_we := '1'; cfg_wa := 8;   -- spu-cfg-mlab
                     when 16#1B2# => cfg_we := '1'; cfg_wa := 9;   -- spu-cfg-mlab
                     when 16#1B4# => EXT_VOL_L                 <= bus_dataWrite;
                     when 16#1B6# => EXT_VOL_R                 <= bus_dataWrite;
                     
                     when 16#184# => cfg_we := '1'; cfg_wa := 6;   -- spu-cfg-mlab
                     when 16#186# => cfg_we := '1'; cfg_wa := 7;   -- spu-cfg-mlab
                     when 16#1A2# => REVERB_mBASE              <= bus_dataWrite; reverbCurrentAddress <= unsigned(bus_dataWrite) & "00";
                     when 16#1C0# => cfg_we := '1'; cfg_wa := 10;   -- spu-cfg-mlab
                     when 16#1C2# => cfg_we := '1'; cfg_wa := 11;   -- spu-cfg-mlab
                     when 16#1C4# => REVERB_vIIR               <= bus_dataWrite;
                     when 16#1C6# => REVERB_vCOMB1             <= bus_dataWrite;
                     when 16#1C8# => REVERB_vCOMB2             <= bus_dataWrite;
                     when 16#1CA# => REVERB_vCOMB3             <= bus_dataWrite;
                     when 16#1CC# => REVERB_vCOMB4             <= bus_dataWrite;
                     when 16#1CE# => REVERB_vWALL              <= bus_dataWrite;
                     when 16#1D0# => REVERB_vAPF1              <= bus_dataWrite;
                     when 16#1D2# => REVERB_vAPF2              <= bus_dataWrite;
                     when 16#1D4# => REVERB_mLSAME             <= bus_dataWrite;
                     when 16#1D6# => REVERB_mRSAME             <= bus_dataWrite;
                     when 16#1D8# => REVERB_mLCOMB1            <= bus_dataWrite;
                     when 16#1DA# => REVERB_mRCOMB1            <= bus_dataWrite;
                     when 16#1DC# => REVERB_mLCOMB2            <= bus_dataWrite;
                     when 16#1DE# => REVERB_mRCOMB2            <= bus_dataWrite;
                     when 16#1E0# => REVERB_dLSAME             <= bus_dataWrite;
                     when 16#1E2# => REVERB_dRSAME             <= bus_dataWrite;
                     when 16#1E4# => REVERB_mLDIFF             <= bus_dataWrite;
                     when 16#1E6# => REVERB_mRDIFF             <= bus_dataWrite;
                     when 16#1E8# => REVERB_mLCOMB3            <= bus_dataWrite;
                     when 16#1EA# => REVERB_mRCOMB3            <= bus_dataWrite;
                     when 16#1EC# => REVERB_mLCOMB4            <= bus_dataWrite;
                     when 16#1EE# => REVERB_mRCOMB4            <= bus_dataWrite;
                     when 16#1F0# => REVERB_dLDIFF             <= bus_dataWrite;
                     when 16#1F2# => REVERB_dRDIFF             <= bus_dataWrite;
                     when 16#1F4# => REVERB_mLAPF1             <= bus_dataWrite;
                     when 16#1F6# => REVERB_mRAPF1             <= bus_dataWrite;
                     when 16#1F8# => REVERB_mLAPF2             <= bus_dataWrite;
                     when 16#1FA# => REVERB_mRAPF2             <= bus_dataWrite;
                     when 16#1FC# => REVERB_vLIN               <= bus_dataWrite;
                     when 16#1FE# => REVERB_vRIN               <= bus_dataWrite;
                     
                     when others => null;
                  end case;
               end if;
            
            end if; -- end bus write
            if (cfg_we = '1') then   -- spu-cfg-mlab
               rvCfg(cfg_wa)    <= bus_dataWrite;
               cfgValid(cfg_wa) <= '1';
            end if;
         
            if (bus_read = '1') then
               bus_dataRead <= (others => '1');
               if (bus_addr < 16#180#) then
                  bus_dataRead <= RamVoice_dataB(0);   
               elsif (bus_addr >= 16#200# and bus_addr < 16#260#) then
                  bus_dataRead <= RamVoiceVolumes_dataB(0);
               elsif (bus_addr(9 downto 6) = "0111" and bus_addr(0) = '0') then
                  bus_dataRead <= rv_guest_q;
               elsif (bus_addr(9 downto 6) = "0110" and bus_addr(0) = '0' and STATIC_RB(rv_guest_addr) = '1') then
                  bus_dataRead <= static_q;
               else
                  case (to_integer(bus_addr)) is
                  
                     when 16#188# => bus_dataRead <= KEYON(15 downto 0);
                     when 16#18A# => bus_dataRead <= KEYON(31 downto 16);
                     when 16#18C# => bus_dataRead <= KEYOFF(15 downto 0);
                     when 16#18E# => bus_dataRead <= KEYOFF(31 downto 16);
                     when 16#19C# => bus_dataRead <= ENDX(15 downto 0);
                     when 16#19E# => bus_dataRead <= ENDX(31 downto 16);
                  
                     
                
                     when 16#1AE# => bus_dataRead <= STAT;
                   
                     when 16#1B8# => bus_dataRead <= CURVOL_L;
                     when 16#1BA# => bus_dataRead <= CURVOL_R;
                     when 16#1BC# => if (save_spu_hold = '1') then bus_dataRead <= save_released(15 downto 0); end if;
                     when 16#1BE# => if (save_spu_hold = '1') then bus_dataRead <= x"00" & save_released(23 downto 16); end if;
                     
                        
                     when others => null;
                  end case;
               end if;
            end if;
            
            -- envelope
            env_calcticks := sweep_ticks(env_rate);
            env_rate      := unsigned(volumeSetting(6 downto 0));
            
            case (envelopeState) is
            
               when ENV_IDLE =>
                  null;
               
               when ENV_START =>
                  if (volumeSetting(15) = '0') then
                     envelopeState <= ENV_WRITE;
                     envVolume     <= signed(volumeSetting(14 downto 0) & '0');
                     envTicksNew   <= '1';
                  else
                     if (envelopeVoice = '1') then
                        if (envelopeRight = '1') then
                           envVolume <= envVolRight;
                        else
                           envVolume <= envVolLeft;
                        end if;
                     else
                        if (envelopeRight = '1') then
                           envVolume <= signed(CURVOL_R);
                        else
                           envVolume <= signed(CURVOL_L);
                        end if;
                     end if;
                     
                     envTicks        <= resize(unsigned(EnvCounterRam_dataB(20 downto 0)), 24); 
                     envTicksNew     <= EnvCounterRam_dataB(24);
                  
                     envelopeState <= ENV_CALC;
                     
                     if (EnvCounterRam_dataB(24) = '1') then
                        envTicks    <= env_calcticks;
                        envTicksNew <= '0';
                     end if;
                     
                  end if;
                  
               when ENV_CALC =>
                  envelopeState <= ENV_WRITE;
                  if (envTicks < 2) then
                     -- base trim spu_envstep: the step from the same volumeSetting ENV_START saw
                     -- (any volumeSetting write also forces ENV_START, so CALC follows START unchanged)
                     env_calcstep := resize(sweep_step_rom, 17);
                     envTicks     <= env_calcticks;
                     if (volumeSetting(14) = '1') then 
                        if (volumeSetting(13) = '1') then 
                           env_calcstep := resize(shift_right(env_calcstep * envVolume, 15), 17);
                        else
                           if (envVolume >= 16#6000#) then
                              if (env_rate < 40) then
                                 env_calcstep := shift_right(env_calcstep, 2);
                              elsif (env_rate >= 44) then
                                 envTicks <= "00" & env_calcticks(23 downto 2);
                              else
                                 env_calcstep := shift_right(env_calcstep, 1);
                                 envTicks     <= "0" & env_calcticks(23 downto 1);
                              end if;
                           end if;
                        
                        end if;
                     end if;
                     
                     envVolumeSum := resize(envVolume, 18) + resize(env_calcstep, 18);
                     
                     if (envVolumeSum < 0) then
                        envVolume <= (others => '0');
                     elsif (envVolumeSum > 16#7FFF#) then 
                        envVolume <= x"7FFF";
                     else 
                        envVolume <= resize(envVolumeSum, 16);
                     end if;
                  else
                     envTicks <= resize(envTicks(20 downto 0) - 1, 24);
                  end if;
                  
               when ENV_WRITE =>
                  if (envelopeVoice = '1') then
                     RamVoiceVolumes_write <= '1';
                     volume_feed_zero <= '0';
                     -- synthesis translate_off
                     volume_expected <= std_logic_vector(envVolume);
                     -- synthesis translate_on
                     RamVoiceVolumes_addrA <= to_unsigned(envelopeIndex, 6);
                  else
                     if (envelopeRight = '1') then
                        CURVOL_R <= std_logic_vector(envVolume);
                     else
                        CURVOL_L <= std_logic_vector(envVolume);
                     end if;
                  end if;
                  
                  EnvCounterRam_write <= '1';
                  EnvCounterRam_addrA <= to_unsigned(envelopeIndex, 6);
                  counter_feed_zero <= '0';
                  -- synthesis translate_off
                  counter_expected <= envTicksNew & std_logic_vector(envTicks);
                  -- synthesis translate_on
                     
                  if (envelopeIndex < 49) then
                     envelopeIndex  <= envelopeIndex + 1;
                  end if;
                  if (envelopeRight = '1') then
                     envelopeState   <= ENV_IDLE;
                  else
                     volumeSetting   <= volumeSettingR;
                     envelopeState   <= ENV_START;
                     envelopeRight   <= '1';
                  end if;
                  
            end case;
            
            -- processing
            spu_tick <= '0';
            if (save_spu_hold = '1' and sampleticks = 512 and FifoIn_Empty = '1') then
               null;   -- save states: no new sample
            elsif (sampleticks < 767) then
               if (sampleticks = 0) then captureHalf <= captureNext(9); end if;   -- spu-key-slot
               sampleticks <= sampleticks + 1;
            else
               sampleticks <= (others => '0');
               global_scan_pad(6 downto 0) <= '1' & CNT(5 downto 0);
               spu_tick    <= '1';
               if (CNT(5 downto 4) = "01" and FifoIn_Empty = '0' and not (bus_write = '1' and bus_addr = 16#1AA#)) then man_go <= '1'; end if; -- spu-fifo-mode
               if (irqSaved = '1') then
                  irqSaved <= '0';
                  IRQ9     <= '1';
                  irqOut   <= '1';
               end if;
            end if;
            
            noiseShift <= unsigned(cnt(13 downto 10));
            
            if (sampleticks = 0 and state /= IDLE) then
               if (stashedSamples < 15) then
                  stashedSamples    <= stashedSamples + 1;
               else
                  sound_timeout <= '1';
                  cdq_skip      <= '1'; -- spu-cd-queue: this tick is dropped, so is its CD pair
               end if;
            end if;

            -- spu-cd-queue bookkeeping (push at sampleticks = 16, pop when a tick ends)
            if (sampleticks = 16) then
               cdq_skip <= '0';
            end if;
            if (cdq_wren = '1') then
               cdq_wp <= cdq_wp + 1;
               if (state = CAPTURE3 and cdq_count > 0) then
                  cdq_rp <= cdq_rp + 1;
               elsif (cdq_count = 16) then
                  cdq_rp <= cdq_rp + 1; -- cannot happen (15 stashed + 1 active); keep the newest
               else
                  cdq_count <= cdq_count + 1;
               end if;
            elsif (state = CAPTURE3 and cdq_count > 0) then
               cdq_rp    <= cdq_rp + 1;
               cdq_count <= cdq_count - 1;
            end if;
            
            if (voiceCounter < 31) then
               voiceCounter <= voiceCounter + 1;
            end if;

            -- spu-rvlp-ram: steps 3-7 sum the five weighted history products (step 3 loads)
            if (rvh_seq /= 0) then
               if (rvh_seq = 3) then
                  reverb_acc <= resize(soundmulresult14, 20);
               elsif (rvh_seq >= 4) then
                  reverb_acc <= rv_accnext;
               end if;
               if (rvh_seq = 7) then rvh_seq <= 0; else rvh_seq <= rvh_seq + 1; end if;
            end if;

            case (state) is
            
               when IDLE =>
                  if (sampleticks = 0 or stashedSamples > 0) then
                     state          <= VOICE_START;
                     index          <= 0;
                     rvh_seq        <= 1;   -- spu-rvlp-ram
                     envelopeIndex  <= 0;
                     envelopeVoice  <= '1';
                     
                     soundleft      <= (others => '0');
                     soundright     <= (others => '0');
                     reverbsumleft  <= (others => '0');
                     reverbsumright <= (others => '0');
                     
                     if (stashedSamples > 0 and sampleticks /= 0) then
                        stashedSamples <= stashedSamples - 1;
                     end if;
                  elsif (global_scan_pad(7) = '0' and dma_transfer_active = '1' and sampleticks < 704 and save_spu_hold = '0' and ram_request = '0' and
                         cnt(5 downto 4) = "11" and FifoOut_Cnt >= 30 and FifoOut_NearFull = '0' and
                         FifoIn_Empty = '1' and FifoIn_Wr = '0' and ta_pend = '0' and
                         not (bus_write = '1' and (bus_addr = 16#1A6# or bus_addr = 16#1AA#))) then
                     state           <= RAM_READ_IDLE;
                     ram_Adr         <= std_logic_vector(ramTransferAddr);
                     ram_request     <= '1';
                     ram_isTransfer  <= '1';
                     ram_rnw         <= '1';
                     transfer_update := "001000";
                  end if;
               
               -- VOICE
               when VOICE_START =>
                  if (bus_write = '0') then
                     state         <= VOICE_READHEADER;
                     voiceCounter  <= 0;
                     
                     volLeft       <= signed(RamVoiceVolumes_dataB(1));
                     envVolLeft    <= signed(RamVoiceVolumes_dataB(1));
                     chanLeft      <= (others => '0');
                     chanRight     <= (others => '0');
                     adsrSetting(15 downto 0) <= unsigned(RamVoice_dataB(1));
                     
                     --voice         <= voiceArray(index);
                     voice.currentAddr    <= unsigned(RamVoiceRecord_dataB(0)( 15 downto   0));
                     voice.adpcmLast0     <=   signed(RamVoiceRecord_dataB(0)( 31 downto  16));
                     voice.adpcmLast1     <=   signed(RamVoiceRecord_dataB(0)( 47 downto  32));
                     voice.adpcmSamplePos <= unsigned(RamVoiceRecord_dataB(0)( 67 downto  48));
                     voice.adpcmDecodePtr <= unsigned(RamVoiceRecord_dataB(0)( 73 downto  68));
                     voice.adsrphase      <= unsigned(RamVoiceRecord_dataB(0)( 76 downto  74));
                     tk_mode := 2; tk_val := resize(unsigned(RamVoiceRecord_dataB(0)(97 downto  77)), 24);
                     voice.firstBlock     <= RamVoiceRecord_dataB(0)(101);
                     voice.ignoreLoopWB   <= RamVoiceRecord_dataB(0)(102);
                     voice.keyWarm        <= unsigned(RamVoiceRecord_dataB(0)(99 downto 98)); -- spu-kon-grid
                     voice.keyArmed       <= RamVoiceRecord_dataB(0)(100);   -- spu-key-slot
                     if (capturePosition(1) = '0') then   -- spu-key-slot: KON latched at the slot
                        voice.keyArmed    <= KEYON(index);
                     end if;
                     if (KEYOFF(index) = '1' and capturePosition(1) = '0') then -- spu-koff-early: before this sample's envelope step; spu-key-slot
                        KEYOFF(index) <= '0';
                        if (unsigned(RamVoiceRecord_dataB(0)(76 downto 74)) /= ADSRPHASE_OFF and unsigned(RamVoiceRecord_dataB(0)(76 downto 74)) /= ADSRPHASE_RELEASE) then
                           voice.adsrphase <= ADSRPHASE_RELEASE;
                           tk_mode := 1; tk_rate := adsr_rate_q(ADSR_RELEASE); tk_extra := 0;
                        end if;
                     end if;
                        
                     reset_adsr <= '0';
                     if (voice_adsrWrite(index) = '1') then
                        voice_adsrWrite(index) <= '0'; 
                        reset_adsr             <= '1';
                     end if;
                     
                     if (voice_repeatWrite(index) = '1') then
                        voice_repeatWrite(index) <= '0'; 
                        if (RamVoiceRecord_dataB(0)(99 downto 98) = "00") then
                           voice.ignoreLoopWB <= '1';
                        end if;
                     end if;
                     
                     
                  end if;
                     
               when VOICE_READHEADER =>
                  state           <= VOICE_EVALHEADER;
                  ram_request     <= '1';
                  ram_isVoice     <= '1';
                  ram_rnw         <= '1';
                  ram_Adr         <= std_logic_vector(voice.currentAddr) & "000";
                  
                  irqVoicetrigger <= '0';
                  if (voice.adpcmDecodePtr <= voice.adpcmSamplePos(17 downto 12)) then
                     irqVoicetrigger <= '1';
                  end if;
                  
                  sampleIndex     <= voice.adpcmSamplePos(17 downto 12);
                  volRight        <= signed(RamVoiceVolumes_dataB(1));
                  envVolRight     <= signed(RamVoiceVolumes_dataB(1));
   
                  adsrSetting(31 downto 16) <= unsigned(RamVoice_dataB(1));
                  
                  if (voice.adpcmSamplePos(13 downto 12) > 0) then adpcm_ram_address_b(0) <= to_unsigned(index, 5) & (voice.adpcmSamplePos(16 downto 14) + 1); 
                  else                                             adpcm_ram_address_b(0) <= to_unsigned(index, 5) & voice.adpcmSamplePos(16 downto 14); end if;
                  
                  if (voice.adpcmSamplePos(13 downto 12) > 1) then adpcm_ram_address_b(1) <= to_unsigned(index, 5) & (voice.adpcmSamplePos(16 downto 14) + 1); 
                  else                                             adpcm_ram_address_b(1) <= to_unsigned(index, 5) & voice.adpcmSamplePos(16 downto 14); end if;
                  
                  if (voice.adpcmSamplePos(13 downto 12) > 2) then adpcm_ram_address_b(2) <= to_unsigned(index, 5) & (voice.adpcmSamplePos(16 downto 14) + 1); 
                  else                                             adpcm_ram_address_b(2) <= to_unsigned(index, 5) & voice.adpcmSamplePos(16 downto 14); end if;
                  
                  adpcm_ram_address_b(3) <= to_unsigned(index, 5) & voice.adpcmSamplePos(16 downto 14);
                  
               when VOICE_EVALHEADER =>
                  if (ram_done = '1') then
                     if (unsigned(ram_dataRead(3 downto 0)) > 12) then
                        adpcmShift <= to_unsigned(9, 4);
                     else
                        adpcmShift <= unsigned(ram_dataRead(3 downto 0));
                     end if;
                     if (unsigned(ram_dataRead(6 downto 4)) > 4) then
                        adpcmFilter <= to_unsigned(4, 3);
                     else
                        adpcmFilter <= unsigned(ram_dataRead(6 downto 4));
                     end if;
                     loopEnd      <= ram_dataRead(8);
                     loopRepeat   <= ram_dataRead(9);
                     updateRepeat <= '0';
                     if (ram_dataRead(10) = '1' and (voice.adpcmDecodePtr = 0 or voice.keyWarm /= 0) and voice.ignoreLoopWB = '0') then -- write ADPCM Repeat Address
                        updateRepeat <= '1';
                     end if;
                     volumeSetting      <= unsigned(RamVoice_dataB(1));
                     envelope_startnext <= '1';
                     envelopeRight      <= '0';
                     envelopeState      <= ENV_START; 
                     
                     state           <= VOICE_EVALSAMPLE;
                     ram_request     <= '1';
                     ram_isVoice     <= '1';
                     ram_rnw         <= '1';
                     ram_Adr         <= std_logic_vector((voice.currentAddr & "000" ) + (voice.adpcmDecodePtr(5 downto 2) & '0') + 2);
                     
                     -- spu-bank: bank order; spu_gauss_r rotates the coefficients by sampleIndex(1:0)
                     for j in 0 to 3 loop
                        adpcmSamples(j) <= signed(adpcm_ram_q_b(j));
                     end loop;
                  
                  end if;
                  
               when VOICE_EVALSAMPLE =>
                  if (ram_done = '1') then
                     if (voice.adpcmDecodePtr <= sampleIndex) then
                        state  <= VOICE_DECODESAMPLE;
                     else
                        state  <= VOICE_PICKSAMPLE;
                     end if;
                     adpcmData <= ram_dataRead;
                     decodeCnt <= 0;
                     filterPos <= filtertablePos(to_integer(adpcmFilter));
                     filterNeg <= filtertableNeg(to_integer(adpcmFilter));
                  end if;
                  
                  if (envelope_startnext = '1') then
                     volumeSettingR     <= unsigned(RamVoice_dataB(1));
                  end if;
                  
                  if (reset_adsr = '1') then
                     case (voice.adsrphase) is
                        when ADSRPHASE_OFF     => tk_mode := 1; tk_rate := adsr_rate_q(ADSR_OFF); tk_extra := 0;
                        when ADSRPHASE_ATTACK  => tk_mode := 1; tk_rate := adsr_rate_q(ADSR_ATTACK); tk_extra := 0;
                        when ADSRPHASE_DECAY   => tk_mode := 1; tk_rate := adsr_rate_q(ADSR_DECAY); tk_extra := 0;
                        when ADSRPHASE_SUSTAIN => tk_mode := 1; tk_rate := adsr_rate_q(ADSR_SUSTAIN); tk_extra := 0;
                        when ADSRPHASE_RELEASE => tk_mode := 1; tk_rate := adsr_rate_q(ADSR_RELEASE); tk_extra := 0;
                        when others => null;
                     end case;
                  end if;
               
               when VOICE_DECODESAMPLE =>
                  if (decodeCnt < 3) then
                     decodeCnt <= decodeCnt + 1;
                  else
                     state <= VOICE_PICKSAMPLE;
                  end if;
                  
                  case (decodeCnt) is
                     when 0      => adpcm_nibble := signed(adpcmData( 3 downto  0));
                     when 1      => adpcm_nibble := signed(adpcmData( 7 downto  4));
                     when 2      => adpcm_nibble := signed(adpcmData(11 downto  8));
                     when others => adpcm_nibble := signed(adpcmData(15 downto 12));
                  end case;
                  adpcm_decode_0 := shift_right(adpcm_nibble & x"000", to_integer(adpcmShift));
                  
                  adpcm_decode_1 := resize(shift_right(voice.adpcmLast0 * filterPos, 6), 18);
                  adpcm_decode_2 := resize(shift_right(voice.adpcmLast1 * filterNeg, 6), 18);
                  
                  adpcm_decode_sum := resize(adpcm_decode_0, 20) + resize(adpcm_decode_1, 20) + resize(adpcm_decode_2, 20);
                  if (adpcm_decode_sum < -32768) then adpcm_decode_result := x"8000";
                  elsif (adpcm_decode_sum > 32767) then adpcm_decode_result := x"7FFF";
                  else adpcm_decode_result := adpcm_decode_sum(15 downto 0);
                  end if;
                  
                  voice.adpcmLast1 <= voice.adpcmLast0;
                  voice.adpcmLast0 <= adpcm_decode_result;
                  
                  --adpcmSamples(index, to_integer(voice.adpcmDecodePtr) + 3) <= adpcm_decode_result;
                  if (decodeCnt = 0) then
                     adpcm_ram_address_a                     <= to_unsigned(index, 5) & (voice.adpcmDecodePtr(4 downto 2));
                  else
                     adpcm_ram_address_a                     <= to_unsigned(index, 5) & ((voice.adpcmDecodePtr(4 downto 2)) + 1);
                  end if;
                  adpcm_feed_mode <= 1;
                  -- synthesis translate_off
                  adpcm_expected((decodeCnt + 3) mod 4) <= std_logic_vector(adpcm_decode_result);
                  -- synthesis translate_on
                  adpcm_ram_wren_a((decodeCnt + 3) mod 4) <= '1';
                  
                  if ((sampleIndex(1 downto 0) = 0 and decodeCnt < 1) or (sampleIndex(1 downto 0) = 1 and decodeCnt < 2) or (sampleIndex(1 downto 0) = 2 and decodeCnt < 3) or (sampleIndex(1 downto 0) = 3)) then
                     adpcm_decode_target := (decodeCnt + 3) mod 4; -- spu-bank: the bank this sample goes to
                     adpcmSamples(adpcm_decode_target) <= adpcm_decode_result;
                  end if;
                  
                  voice.adpcmDecodePtr <= voice.adpcmDecodePtr + 1;
               
               when VOICE_PICKSAMPLE =>
                  state      <= VOICE_APPLYADSR;
                  if voice.keyWarm = 0 then
                     adsrVolume <= signed(RamVoice_dataB(1));
                  else
                     adsrVolume <= (others => '0');
                  end if;
                  
                  --interpol1  := resize(gauss(255 - to_integer(interpolIndex)) * adpcmSamples(index, to_integer(sampleIndex) + 0), 31); 
                  --interpol2  := resize(gauss(511 - to_integer(interpolIndex)) * adpcmSamples(index, to_integer(sampleIndex) + 1), 31); 
                  --interpol3  := resize(gauss(256 + to_integer(interpolIndex)) * adpcmSamples(index, to_integer(sampleIndex) + 2), 31); 
                  --interpol4  := resize(gauss(  0 + to_integer(interpolIndex)) * adpcmSamples(index, to_integer(sampleIndex) + 3), 31); 
                  -- synthesis translate_off
                  interpol1  := resize(gauss1 * adpcmSamples(0), 31); 
                  interpol2  := resize(gauss2 * adpcmSamples(1), 31); 
                  interpol3  := resize(gauss3 * adpcmSamples(2), 31); 
                  interpol4  := resize(gauss4 * adpcmSamples(3), 31); 
                  
                  assert gaussian_sum = std_logic_vector(interpol1 + interpol2 + interpol3 + interpol4)
                     report "SPU Gaussian DSP sum differs from original" severity failure;
                  -- synthesis translate_on
                  sample <= signed(gaussian_sum(30 downto 15));
                  --sample     <= adpcmSamples(index, to_integer(sampleIndex) + 3);
                  
                  if (cfg_bit = '1') then   -- spu-cfg-mlab: NOISEMODE(index)
                     sample <= signed(noiseLevel);
                  end if;
               
               when VOICE_APPLYADSR =>
                  state                <= VOICE_APPLYVOLUME;
                  adsr_volumeCalc      := resize(shift_right(sample * adsrVolume, 15), 17);
                  volume               <= adsr_volumeCalc;
                  if (adsr_volumeCalc < -32768) then voice_lastVolume <= x"8000";
                  elsif (adsr_volumeCalc > 32767) then voice_lastVolume <= x"7FFF";
                  else voice_lastVolume <= adsr_volumeCalc(15 downto 0);
                  end if;
                  
                  step       <= unsigned(RamVoice_dataB(1));
                  if (index > 0 and cfg_bit = '1') then   -- spu-cfg-mlab: PITCHMODENA(index)
                     step <= resize(shift_right(unsigned(RamVoice_dataB(1)) * unsigned(voice_lastVolume + x"8000"), 15), 16);
                  end if;
                  
                  for i in 0 to 3 loop
                     adpcm_ram_address_b(i) <= to_unsigned(index, 5) & "111" ; -- prepare read of last samples for copy back
                  end loop;
                  
                  -- adsr new volume
                  adsrVolumeNew <= adsrVolume;
                  if (voice.adsrphase /= ADSRPHASE_OFF and voice.keyWarm = 0) then
                     if (voice.adsrTicks < 2) then
                        
                        tk_mode := 1; tk_rate := adsr_rate_q(to_integer(voice.adsrphase)); tk_extra := 0;
                        
                        adsr_index    := to_integer(voice.adsrphase);
                        adsr_stepcalc := resize(voice_step_rom, 17);
                        if (adsr_exp(adsr_index) = '1') then
                           if (adsr_dec(adsr_index) = '1') then
                              adsr_stepcalc := resize(shift_right(adsr_stepcalc * adsrVolume, 15), 17);
                           else
                              if (adsrVolume >= 16#6000#) then
                                 if (adsr_rate(adsr_index) < 40) then
                                    adsr_stepcalc := shift_right(adsr_stepcalc, 2);
                                 elsif (adsr_rate(adsr_index) >= 44) then
                                    tk_mode := 1; tk_rate := adsr_rate_q(to_integer(voice.adsrphase)); tk_extra := 2;
                                 else
                                    adsr_stepcalc   := shift_right(adsr_stepcalc, 1);
                                    tk_mode := 1; tk_rate := adsr_rate_q(to_integer(voice.adsrphase)); tk_extra := 1;
                                 end if;
                              end if;
                           end if;
                        end if;
                        
                        adsrVolumeSum := resize(adsrVolume, 18) + resize(adsr_stepcalc, 18);
                        
                        if (adsrVolumeSum < 0) then
                           adsrVolumeNew <= (others => '0');
                        elsif (adsrVolumeSum > 16#7FFF#) then 
                           adsrVolumeNew <= x"7FFF";
                        else 
                           adsrVolumeNew <= resize(adsrVolumeSum, 16);
                        end if;
                        
                     else
                        tk_mode := 2; tk_val := resize(voice.adsrTicks(20 downto 0) - 1, 24);
                     end if;
                  end if;
                  
               when VOICE_APPLYVOLUME =>
                  if (bus_write = '0') then
                     state      <= VOICE_CHECKEND;
                     
                     chanLeft  <= resize(shift_right(volume *  volLeft, 15), 18);
                     chanRight <= resize(shift_right(volume * volRight, 15), 18);
                     
                     if (voice.keyWarm /= 0) then
                        null;   -- spu-kon-hold: the position waits out the key-on warm-up
                     elsif (step < 16#3FFF#) then
                        voice.adpcmSamplePos <= voice.adpcmSamplePos + step;
                     else
                        voice.adpcmSamplePos <= voice.adpcmSamplePos + 16#3FFF#;
                     end if;
                     
                     -- adsr phase switch
                     if (voice.adsrphase /= ADSRPHASE_OFF and voice.adsrphase /= ADSRPHASE_SUSTAIN) then
                        adsr_index    := to_integer(voice.adsrphase);
                        if ((adsr_dec(adsr_index) = '1' and to_integer(adsrVolumeNew) <= to_integer(adsr_target(adsr_index))) or (adsr_dec(adsr_index) = '0' and to_integer(adsrVolumeNew) >= to_integer(adsr_target(adsr_index)))) then
                           case (voice.adsrphase) is
                              when ADSRPHASE_ATTACK  => voice.adsrphase <= ADSRPHASE_DECAY;   tk_mode := 1; tk_rate := adsr_rate_q(ADSR_DECAY); tk_extra := 0;
                              when ADSRPHASE_DECAY   => voice.adsrphase <= ADSRPHASE_SUSTAIN; tk_mode := 1; tk_rate := adsr_rate_q(ADSR_SUSTAIN); tk_extra := 0;
                              when ADSRPHASE_RELEASE => voice.adsrphase <= ADSRPHASE_OFF;     tk_mode := 1; tk_rate := adsr_rate_q(ADSR_OFF); tk_extra := 0;
                              when others => null;
                           end case;
                        end if;
                     end if;
                     
                     -- writeback repeat address
                     if (updateRepeat = '1') then
                        RamVoice_write <= '1';
                        RamVoice_dataA <= std_logic_vector(voice.currentAddr);
                        RamVoice_addrA <= to_unsigned((index * 8) + 7, 8); 
                     end if;
                     
                  end if;
                  
               when VOICE_CHECKEND =>
                  if (bus_write = '0') then
                     state            <= VOICE_CHECKKEY;
                     
                     -- writeback current ADSR volume
                     RamVoice_write <= '1';
                     if keyon_due = '1' then
                        RamVoice_dataA <= (others => '0');
                     else
                        RamVoice_dataA <= std_logic_vector(adsrVolumeNew);
                     end if;
                     RamVoice_addrA <= to_unsigned((index * 8) + 6, 8); 
                     
                     if (loopEnd = '1' and voice.adpcmSamplePos(19 downto 12) >= 17) then -- spu-key-slot: -1 (KON one sample later); spu-kon-hold: -3; -- spu-endx-early: PS1 sets ENDX 6 samples early; spu-kon-grid: 7 with the KON grid
                        ENDX(index) <= '1';
                     end if;
                     if (voice.adpcmSamplePos(19 downto 12) >= 28) then
                        voice.firstBlock      <= '0';
                        voice.adpcmSamplePos  <= voice.adpcmSamplePos - 114688; -- (28 << 12)
                        voice.AdpcmDecodePtr  <= (others => '0');
                        --adpcmSamples(index,0) <= adpcmSamples(index,28);
                        --adpcmSamples(index,1) <= adpcmSamples(index,29);
                        --adpcmSamples(index,2) <= adpcmSamples(index,30);
                        adpcm_ram_address_a    <= to_unsigned(index, 5) & "000";
                        adpcm_feed_mode <= 2;
                        -- synthesis translate_off
                        adpcm_expected <= adpcm_ram_q_b;
                        -- synthesis translate_on
                        adpcm_ram_wren_a       <= "0111";
                        if (loopEnd = '1') then
                           -- spu-endx-early: ENDX is already set by the early check (pos >= 22 covers pos >= 28)
                           voice.currentAddr     <= unsigned(RamVoice_dataB(1)(15 downto 1)) & '0';
                           if (loopRepeat = '0' and cfg_bit = '0') then   -- spu-cfg-mlab: NOISEMODE(index)
                              voice.adsrphase <= ADSRPHASE_OFF;
                              RamVoice_dataA  <= (others => '0');
                           end if;
                        else
                           voice.currentAddr <= voice.currentAddr + 2;
                        end if;
                     end if;
                     
                     -- spu off
                     --if (cnt(15) = '0') then
                     --   RamVoice_dataA  <= (others => '0');
                     --end if;
                     
                  end if;
                  
               when VOICE_CHECKKEY =>
                  state <= VOICE_END;
               
                  if (false) then   -- spu-key-slot: KOFF only at the load
                     KEYOFF(index) <= '0';
                     if (voice.adsrphase /= ADSRPHASE_OFF and voice.adsrphase /= ADSR_RELEASE) then
                        voice.adsrphase <= ADSRPHASE_RELEASE;
                        tk_mode := 1; tk_rate := adsr_rate_q(ADSR_RELEASE); tk_extra := 0;
                     end if;
                  end if;  
               
                  if (keyon_due = '1') then
                     KEYON(index)            <= '0';
                     voice.keyArmed          <= '0';
                     voice.keyWarm           <= to_unsigned(3, 2);
                     ENDX(index)             <= '0';
                     voice_adsrWrite(index)  <= '0'; 
                     voice.firstBlock        <= '1'; 
                     voice.ignoreLoopWB      <= '0'; 
                     voice.adpcmDecodePtr    <= (others => '0');
                     voice.currentAddr       <= unsigned(RamVoice_dataB(1)(15 downto 1)) & '0';
                     voice.adsrphase         <= ADSRPHASE_ATTACK;
                     voice.adpcmSamplePos    <= (others => '0');
                     voice.adpcmLast0        <= (others => '0');
                     voice.adpcmLast1        <= (others => '0');
                     tk_mode := 1; tk_rate := adsr_rate_q(ADSR_ATTACK); tk_extra := 0;
                     --adpcmSamples(index,0)  <= (others => '0');
                     --adpcmSamples(index,1)  <= (others => '0');
                     --adpcmSamples(index,2)  <= (others => '0');
                     adpcm_ram_address_a     <= to_unsigned(index, 5) & "000";
                     adpcm_feed_mode <= 0;
                     -- synthesis translate_off
                     adpcm_expected <= (others => (others => '0'));
                     -- synthesis translate_on
                     adpcm_ram_wren_a        <= "0111";
                  elsif voice.keyWarm /= 0 then
                     voice.keyWarm <= voice.keyWarm - 1;
                  end if;   
                  
                  -- spu off
                  --if (cnt(15) = '0') then
                  --   voice.adsrphase <= ADSRPHASE_OFF;
                  --end if;
                  
               when VOICE_END =>
                  if (cnt(14) = '1') then -- mute voices
                     soundleft  <= soundleft  + mix_opL;   -- spu-shared-adders
                     soundright <= soundright + mix_opR;
                  end if;
                  if (cfg_bit = '1') then   -- spu-cfg-mlab: REVERBON(index)
                     reverbsumleft  <= reverbsumleft  + mix_rvL;   -- spu-shared-adders
                     reverbsumright <= reverbsumright + mix_rvR;
                  end if;
                  
                  if (index = 1) then rvw_we := '1'; rvw_addr := 13; rvw_src := 0; end if;
                  if (index = 3) then rvw_we := '1'; rvw_addr := 14; rvw_src := 0; end if;
                  
                  ram_Adr         <= std_logic_vector(ramTransferAddr);
                  
                  if (CNT(5 downto 4) = "11" and FifoOut_NearFull = '0' and FifoIn_Empty = '1' and FifoIn_Wr = '0' and ta_pend = '0') then -- spu-fifo-keep
                     state           <= RAM_READ;
                     ram_request     <= '1';
                     ram_isTransfer  <= '1';
                     ram_rnw         <= '1';
                     transfer_update := "001000";
                  elsif (FifoIn_Empty = '0' and FifoIn_CmOut = '0' and fifo_flush = '1') then -- spu-fifo-mode: dropped
                     state           <= RAM_WAIT;
                     ram_check_irq   <= '1';
                     FifoIn_Rd       <= '1';
                  elsif (FifoIn_Empty = '0' and (FifoIn_CmOut = '1' or CNT(5 downto 4) = "10" or (CNT(5 downto 4) = "01" and man_go = '1'))) then
                     state           <= RAM_WRITE;
                     ram_request     <= '1';
                     ram_isTransfer  <= '1';
                     ram_rnw         <= '0';
                     ram_dataWrite   <= FifoIn_Dout;
                     FifoIn_Rd       <= '1';
                     transfer_update := "001000";
                     if (FifoIn_TagOut(16) = '1') then
                        ram_Adr         <= FifoIn_TagOut(15 downto 0) & "000";
                        transfer_update := "010000";
                     end if;
                  else
                     state         <= RAM_WAIT;
                     ram_check_irq <= '1'; -- seperate signal, so there is no useless SPU request to ddr3
                  end if;
                  
                  --voiceArray(index) <= voice;
                  RamVoiceRecord_write <= '1';
                  RamVoiceRecord_addrA <= to_unsigned(index, 5);
                  -- synthesis translate_off
                  record_expected( 15 downto   0) <= std_logic_vector(voice.currentAddr);
                  -- synthesis translate_on
                  -- synthesis translate_off
                  record_expected( 31 downto  16) <= std_logic_vector(voice.adpcmLast0);
                  -- synthesis translate_on
                  -- synthesis translate_off
                  record_expected( 47 downto  32) <= std_logic_vector(voice.adpcmLast1);
                  -- synthesis translate_on
                  -- synthesis translate_off
                  record_expected( 67 downto  48) <= std_logic_vector(voice.adpcmSamplePos);
                  -- synthesis translate_on
                  -- synthesis translate_off
                  record_expected( 73 downto  68) <= std_logic_vector(voice.adpcmDecodePtr);
                  -- synthesis translate_on
                  -- synthesis translate_off
                  record_expected( 76 downto  74) <= std_logic_vector(voice.adsrphase);
                  -- synthesis translate_on
                  save_released(index) <= voice.adsrphase(2);   -- save states: RELEASE = "100"
                  -- synthesis translate_off
                  record_expected(100 downto  77) <= voice.keyArmed & std_logic_vector(voice.keyWarm) & std_logic_vector(voice.adsrTicks(20 downto 0));
                  -- synthesis translate_on
                  -- synthesis translate_off
                  record_expected(101) <= voice.firstBlock;
                  -- synthesis translate_on
                  -- synthesis translate_off
                  record_expected(102) <= voice.ignoreLoopWB;
                  -- synthesis translate_on

               -- DATA TRANSFER   
               when RAM_READ | RAM_READ_IDLE =>
                  if (ram_done = '1') then
                     if (state = RAM_READ_IDLE) then
                        state <= IDLE;
                     else
                        state <= RAM_WAIT;
                     end if;
                     FifoOut_Din <= ram_dataRead;
                     if (CNT(5 downto 4) = "11") then -- spu-fifo-keep: a read that lands after Stop is dropped
                        FifoOut_Wr  <= '1';
                        FifoOut_Cnt <= FifoOut_Cnt + 1;
                     end if;
                  end if;
               
               when RAM_WRITE =>
                  if (ram_done = '1') then
                     state <= RAM_WAIT;
                  end if;
                  
               when RAM_WAIT =>
                  if (true) then   -- --spu-free-slot: no fixed SDRAM voice slot (as useSDRAM='0')
                     if (index = 23) then

                        if (cnt(7) = '1' and REVERBOFF = '0') then
                           ram_ReverbIndex <= 0;
                           state           <= REVERB_READ1;
                        else
                           ram_ReverbIndex <= 6;
                           state           <= REVERB_READ2;
                        end if;
                        reverb_count <= 0;
                        
                        -- CD audio add
                        cdProcStep     <= 0;
                        if (cnt(0) = '1') then
                           soundleft      <= soundleft  + mix_opL;   -- spu-shared-adders
                           soundright     <= soundright + mix_opR;
                           if (cnt(2) = '1') then
                              reverbsumleft  <= reverbsumleft  + mix_rvL;   -- spu-shared-adders
                              reverbsumright <= reverbsumright + mix_rvR;
                           end if;
                        end if;
                        
                     else
                        state <= VOICE_START;
                        index <= index + 1;
                     end if;
                  end if;

               -- REVERB
               when REVERB_READ1 =>
                  if (reverb_count = 0 or ram_done = '1') then
                     reverb_count <= reverb_count + 1;
                     if (reverb_count < 4) then
                        ram_request    <= '1';
                        ram_isReverb   <= '1';
                        ram_rnw        <= '1';
                        ram_Adr        <= std_logic_vector(reverb_calcAddr);
                     end if;
                     case (reverb_count) is
                        when 1 => rvw_we := '1'; rvw_addr := 0; rvw_src := 1; 
                        when 2 => rvw_we := '1'; rvw_addr := 1; rvw_src := 1;
                        when 3 => rvw_we := '1'; rvw_addr := 2; rvw_src := 1;
                        when 4 => rvw_we := '1'; rvw_addr := 3; rvw_src := 1; state <= REVERB_PROCOUT; reverb_count <= 0;
                        when others => null;                     
                     end case;
                  end if;
                  if (ram_done = '1') then
                     ram_ReverbIndex <= ram_ReverbIndex + 1;
                  end if;
               
               when REVERB_PROCOUT =>
                  reverb_count <= reverb_count + 1;
                  case (reverb_count) is
                     when 0 => null;
                     when 1 => null;
                     when 2 => null;
                     when 3 => null;
                     when 4 =>
                        --IIR_INPUT_B = clamp16((wallmult + volmult) >> 1);
                        rvw_we := '1'; rvw_addr := 6; rvw_src := 2;
                        --IIRMultOld = IIASM(PSXRegs.SPU_REVERB_vIIR, value3) >> 14;
                        
                     when 5 => null;
                     when 6 =>
                        -- IIR_A = clamp16((IIRmultNew + IIRMultOld) >> 1);
                        rvw_we := '1'; rvw_addr := 7; rvw_src := 2;
                        -- IIRMultOld = IIASM(PSXRegs.SPU_REVERB_vIIR, value4) >> 14;
                        
                     when 7 => null;
                     
                     when 8 => 
                        -- IIR_B = clamp16((IIRmultNew + IIRMultOld) >> 1);
                        rvw_we := '1'; rvw_addr := 8; rvw_src := 2;
                     
                        state <= REVERB_WRITE1; 
                        reverb_count <= 0;
                     when others => null;                     
                  end case;
               
               when REVERB_WRITE1 =>
                  if (reverb_count = 0 or ram_done = '1') then
                     reverb_count <= reverb_count + 1;
                     if (reverb_count < 2) then
                        ram_request    <= '1';
                        ram_isReverb   <= '1';
                        ram_rnw        <= '0';
                        ram_Adr        <= std_logic_vector(reverb_calcAddr);
                     end if;
                     case (reverb_count) is
                        when 0 => ram_dataWrite <= rv_work_q; 
                        when 1 => ram_dataWrite <= rv_work_q; 
                        when 2 => state <= REVERB_READ2; reverb_count <= 0; ram_ReverbIndex <= 4;
                        when others => null;                     
                     end case;
                  end if;
               
               when REVERB_READ2 =>
                  if (reverb_count = 0 or ram_done = '1') then
                     reverb_count <= reverb_count + 1;
                     if (reverb_count < 6) then
                        ram_request    <= '1';
                        ram_isReverb   <= '1';
                        ram_rnw        <= '1';
                        ram_Adr        <= std_logic_vector(reverb_calcAddr);
                     end if;
                     case (reverb_count) is
                        when 1 => rvw_we := '1'; rvw_addr := 0; rvw_src := 1; 
                        when 2 => rvw_we := '1'; rvw_addr := 1; rvw_src := 1;
                        when 3 => rvw_we := '1'; rvw_addr := 2; rvw_src := 1;
                        when 4 => rvw_we := '1'; rvw_addr := 3; rvw_src := 1;
                        when 5 => rvw_we := '1'; rvw_addr := 4; rvw_src := 1;
                        when 6 => rvw_we := '1'; rvw_addr := 5; rvw_src := 1; state <= REVERB_PROCIN; reverb_count <= 0;
                        when others => null;                     
                     end case;
                  end if;
                  
                  if (ram_done = '1' and ram_ReverbIndex < 9) then
                     ram_ReverbIndex <= ram_ReverbIndex + 1;
                  end if;
                               
                  -- start envelope calculation
                  if (reverb_count = 0) then 
                     envelopeVoice  <= '0';
                     volumeSetting  <= unsigned(VOLUME_LEFT);
                     volumeSettingR <= unsigned(VOLUME_RIGHT);
                     envelopeRight  <= '0';
                     envelopeState  <= ENV_START; 
                  end if;
               
               when REVERB_PROCIN =>
                  reverb_count <= reverb_count + 1;
                  case (reverb_count) is
                     when 0 => null;
                     when 1 => null;
                     when 2 => 
                        reverb_acc <= resize(soundmulresult14, 20);
                        -- acc_mul3 = (valueOut1 * PSXRegs.SPU_REVERB_vCOMB1) >> 14;
                        
                     when 3 => 
                        reverb_acc <= rv_accnext;
                        -- acc_mul4 = (valueOut1 * PSXRegs.SPU_REVERB_vCOMB1) >> 14;

                     when 4 =>
                        reverb_acc <= rv_accnext;
                        -- apf1negMul = (valueOut5 * apf1neg) >> 14;
                     
                     when 5 => 
                        reverb_acc <= rv_accnext;
                     
                     when 6 =>
                        -- MDA = clamp16((ACC + apf1negMul) >> 1);
                        rvw_we := '1'; rvw_addr := 9; rvw_src := 3;
                        -- apf2negMul = (valueOut6 * apf2neg) >> 14;
                        
                     when 7 => null;
                     when 8 => null;
                     
                     when 9 =>
                        -- MDB = clamp16(valueOut5 + ((apf1posMul + apf2negMul) >> 1));
                        rvw_we := '1'; rvw_addr := 10; rvw_src := 4;

                     when 10 => null;
                     when 11 => null;

                     when 12 =>
                        -- IVB = clamp16(valueOut6 + apf2posMul);
                        if (reverbRight = '1') then
                           rvw_we := '1'; rvw_addr := 12; rvw_src := 5; rvLastValid(1) <= '1';
                        else
                           rvw_we := '1'; rvw_addr := 11; rvw_src := 5; rvLastValid(0) <= '1';
                        end if;
                        
                        reverb_count <= 0;
                        if (cnt(7) = '1' and REVERBOFF = '0') then
                           state <= REVERB_WRITE2;
                        else
                           state <= REVERB_END;
                        end if;
                        
                     when others => null;                     
                  end case;
               
               when REVERB_WRITE2 =>
                  if (reverb_count = 0 or ram_done = '1') then
                     reverb_count <= reverb_count + 1;
                     if (reverb_count < 2) then
                        ram_request    <= '1';
                        ram_isReverb   <= '1';
                        ram_rnw        <= '0';
                        ram_Adr        <= std_logic_vector(reverb_calcAddr);
                     end if;
                     case (reverb_count) is
                        when 0 => ram_dataWrite <= rv_work_q; 
                        when 1 => ram_dataWrite <= rv_work_q; 
                        when 2 => state <= REVERB_END; reverb_count <= 0;
                        when others => null;                     
                     end case;
                  end if;
                  
               when REVERB_END =>
                  reverb_count <= reverb_count + 1;
                  case (reverb_count) is
                     when 0 => null;
                     when 1 => null;
                     when 2 =>
                        if (REVERBOFF = '0') then
                           soundleft <= soundleft + mix_opL;   -- spu-shared-adders
                        end if;
                     
                     when 3 =>
                        if (REVERBOFF = '0') then
                           soundright  <= soundright + mix_opR;   -- spu-shared-adders
                        end if;
                        state       <= CAPTURE0;
                        endProcStep <= 0;
                        reverbRight <= not reverbRight;
                        if (reverbRight = '1') then
                           if (reverbCurrentAddress = 16#3FFFF#) then
                              reverbCurrentAddress <= unsigned(REVERB_mBASE) & "00";
                           else
                              reverbCurrentAddress <= reverbCurrentAddress + 1;
                           end if;
                        end if;
                     
                     when others => null; 
                     
                  end case;

               -- CAPTURE
               when CAPTURE0 =>
                  state <= CAPTURE1;
                  rvw_we := '1'; rvw_addr := 16 + to_integer(rvh_ptr); rvw_src := 6;   -- spu-rvlp-ram
                  ram_request   <= '1';
                  ram_rnw       <= '0';
                  ram_Adr       <= "0000000" & "00" & std_logic_vector(capturePosition);
                  ram_dataWrite <= std_logic_vector(cd_use_left);  
                  
               when CAPTURE1 =>
                  state <= CAPTURE2;
                  rvw_we := '1'; rvw_addr := 24 + to_integer(rvh_ptr); rvw_src := 7;   -- spu-rvlp-ram
                  rvh_ptr <= rvh_ptr + 1; if (rvh_cnt < 5) then rvh_cnt <= rvh_cnt + 1; end if;
                  ram_request   <= '1';
                  ram_rnw       <= '0';
                  ram_Adr       <= "0000000" & "01" & std_logic_vector(capturePosition);
                  ram_dataWrite <= std_logic_vector(cd_use_right); 
                  
                  -- noise
                  case (CNT(9 downto 8)) is
                     when "01" | "10" | "11" => noiseCnt <= noiseCnt + noise_add;   -- spu-shared-adders
                     when others => null;
                  end case;
               
               when CAPTURE2 =>
                  state <= CAPTURE3;
                  ram_request   <= '1';
                  ram_rnw       <= '0';
                  ram_Adr       <= "0000000" & "10" & std_logic_vector(capturePosition);
                  ram_dataWrite <= rv_work_q;  

                  -- noise
                  noiseCnt <= noiseCnt + noise_add;   -- spu-shared-adders
               
               when CAPTURE3 =>
                  capturePosition <= capturePosition + 2;
                  state           <= IDLE;
               
                  ram_request   <= '1';
                  ram_rnw       <= '0';
                  ram_Adr       <= "0000000" & "11" & std_logic_vector(capturePosition);
                  ram_dataWrite <= rv_work_q; 
                  
                  -- updateNoise
                  --CNT(13 downto 8) <= std_logic_vector(unsigned(CNT(13 downto 8)) + 1); -- autotest, never synthesize!
                  
                  -- noiseCheck = 2**(31-s): noiseCnt >= noiseCheck iff a bit at or above 31-s
                  -- is set, and noiseCnt and (noiseCheck - 1) clears exactly those bits.
                  if ((noiseCnt(31 downto 16) and noiseMask) /= 0) then
                     noiseCnt(31 downto 16) <= noiseCnt(31 downto 16) and not noiseMask;
                     noiseLevel <= noiseLevel(14 downto 0) & (noiseLevel(15) xor noiseLevel(12) xor noiseLevel(11) xor noiseLevel(10) xor '1');
                  end if;
                  
            end case;

            if (ta_pend = '1' and FifoIn_Empty = '1' and FifoIn_Wr = '0' and
                not (bus_write = '1' and bus_addr = 16#1A6#)) then
               ta_pend         <= '0';
               transfer_update := "100000";
            end if;

            if (FifoIn_Wr = '0' and (FifoIn_Empty = '1' or FifoIn_CmOut = '1')) then fifo_flush <= '0'; end if; -- spu-fifo-mode
            if (FifoIn_Wr = '0' and FifoIn_Empty = '1') then man_go <= '0'; end if; -- spu-fifo-mode: a Manual Write ends with its data
            if (sampleticks = 767) then rd_shown <= FifoOut_NearFull; end if;   -- spu-stat-snap: from the boundary
            busy <= '0';
            if ((CNT(5 downto 4) = "10" or CNT(5 downto 4) = "01") and FifoIn_Empty = '0') then -- spu-fifo-mode: Manual Write too
               busy <= '1';
            end if;
            
            -- Reverb multiplies share the same work-sample and coefficient loads.
            -- CD audio and master volume keep their later write priority.
            if (state = REVERB_PROCOUT) then
               if (reverb_count = 1) then
                  soundmul1 <= resize(reverb_acc(19 downto 4), 24);   -- spu-rvlp-ram: the low-pass output
               elsif (reverb_count = 3) then
                  soundmul1 <= resize(rv_pairc, 24);
               elsif (reverb_count <= 6) then
                  soundmul1 <= resize(signed(rv_work_q), 24);
               end if;
               if (reverb_count = 1) then
                  soundmul2 <= resize(signed(REVERB_vIN), 18);
               elsif (reverb_count = 4 or reverb_count = 6) then
                  if (signed(rv_engine_q) /= -32768) then
                     soundmul2 <= rv_iiasm;
                  elsif (signed(rv_work_q) = -32768) then
                     soundmul2 <= (others => '0');
                  else
                     soundmul2 <= to_signed(-65536, 18);
                  end if;
               elsif (reverb_count <= 6) then
                  soundmul2 <= resize(signed(rv_engine_q), 18);
               end if;
            elsif (state = REVERB_PROCIN) then
               if (reverb_count <= 4 or reverb_count = 6 or reverb_count = 7 or reverb_count = 10) then
                  soundmul1 <= resize(signed(rv_work_q), 24);
               end if;
               if (reverb_count = 4) then
                  soundmul2 <= resize(signed(apf1neg), 18);
               elsif (reverb_count = 6) then
                  soundmul2 <= resize(signed(apf2neg), 18);
               elsif (reverb_count <= 3 or reverb_count = 7 or reverb_count = 10) then
                  soundmul2 <= resize(signed(rv_engine_q), 18);
               end if;
            elsif (rvh_seq >= 1 and rvh_seq <= 5) then   -- spu-rvlp-ram: x[n-k] * w_k * 2^14
               soundmul1 <= resize(signed(rv_work_q), 24);
               if (rvh_seq > rvh_cnt) then
                  soundmul2 <= (others => '0');
               elsif (rvh_seq = 1 or rvh_seq = 5) then
                  soundmul2 <= to_signed(16384, 18);
               elsif (rvh_seq = 3) then
                  soundmul2 <= to_signed(6 * 16384, 18);
               else
                  soundmul2 <= to_signed(65536, 18);
               end if;
            elsif (state = REVERB_END and reverb_count <= 1) then
               soundmul1 <= resize(rv_last_q, 24);
               if (reverb_count = 0) then
                  soundmul2 <= resize(signed(cfg_q), 18);   -- spu-cfg-mlab: vLOUT
               else
                  soundmul2 <= resize(signed(cfg_q), 18);   -- spu-cfg-mlab: vROUT
               end if;
            end if;

            -- cd sound processing
            case (cdProcStep) is
               when 0 =>
                  soundmul1 <= resize(cd_use_left, 24);
                  soundmul2 <= resize(signed(cfg_q), 18);   -- spu-cfg-mlab: CDAUDIO_VOL_L
                  
               when 1 =>
                  soundmul1 <= resize(cd_use_right, 24);
                  soundmul2 <= resize(signed(cfg_q), 18);   -- spu-cfg-mlab: CDAUDIO_VOL_R
                  
               when 2 =>
                  cd_next_left <= resize(soundmulresult15, 17);
               
               when 3 =>
                  cd_next_right <= resize(soundmulresult15, 17);
               
               when others => null;
            end case;
            if (cdProcStep < 4) then
               cdProcStep <= cdProcStep + 1;
            end if; 
            
            -- sound end processing
            case (endProcStep) is
               when 0 =>
                  soundmul1 <= soundleft;
                  soundmul2 <= resize(signed(CURVOL_L), 18);
                  soundleft <= soundright;   -- spu-end-pair: step 1 reads the right sum from soundleft
                  
               when 1 =>
                  soundmul1 <= soundleft;   -- spu-end-pair
                  soundmul2 <= resize(signed(CURVOL_R), 18); 
                  
               when 2 =>
                  sound_out_left <= std_logic_vector(rv_out15c);
               
               when 3 =>
                  sound_out_valid <= '1';
                  sound_out_right <= std_logic_vector(rv_out15c);
               
               when others => null;
            end case;
            if (endProcStep < 4) then
               endProcStep <= endProcStep + 1;
            end if; 
            
            soundmulresult := soundmul1 * soundmul2;
            soundmulresult14 <= resize(shift_right(soundmulresult, 14), 26);  
            soundmulresult15 <= resize(shift_right(soundmulresult, 15), 25);  
            
            soundmulresult14_1 <= soundmulresult14;

         end if; -- ce
         
         if (rep_counter > 0 and cpuPaused = '0') then
            rep_counter <= rep_counter - 1;
            if (rep_counter = 1) then
               rep_done <= '1';
            end if;
         end if;
         
         if (dma_write = '1' and ce = '1') then
            if (FifoIn_Full = '0') then
               FifoIn_Wr  <= '1';
               FifoIn_Din <= dma_writedata;
               FifoIn_Cm  <= '1'; -- spu-fifo-mode
               FifoIn_Tag <= ta_pend & std_logic_vector(ta_next(18 downto 3));
               ta_pend    <= '0';
            end if;
            if (REPRODUCIBLESPUDMA = '1') then
               rep_counter <= rep_counter + 36;
               rep_done    <= '0';
            end if;
         end if;
         
         -- Store the Read-mode history in the existing global scan padding.
         -- Cleared bits from an older save allow the next DMA4 read to use idle slots.
         if (reset = '0' and save_spu_hold = '0' and global_scan_index = 0 and
             not (global_scan_access = '1' and (SS_rden = '1' or SS_wren = '1'))) then
            if (cnt(5 downto 4) /= "11") then
               global_scan_pad(8 downto 7) <= "00";
            else
               global_scan_pad(8) <= dma_transfer_active;
               if (global_scan_pad(8) = '1' and dma_transfer_active = '0') then
                  global_scan_pad(7) <= '1';
               end if;
            end if;
         end if;

         if (dma_read = '1' and FifoOut_Cnt > 0) then
            FifoOut_Cnt <= FifoOut_Cnt - 1;
            if ((state = RAM_READ or state = RAM_READ_IDLE) and ram_done = '1') then
               FifoOut_Cnt <= FifoOut_Cnt;
            end if;
         end if;
         
         if (FifoOut_reset = '1') then
            FifoOut_Cnt <= 0;
         end if;
         
         if (SPUon = '0') then
            sound_out_left  <= (others => '0');
            sound_out_right <= (others => '0');
         end if;
         
         if (SS_RAM_request = '1') then
            ram_dataWrite  <= SS_RAM_dataWrite;    
            ram_Adr        <= SS_RAM_Adr;       
            ram_request    <= SS_RAM_request; 
            ram_isTransfer <= '1';            
            ram_rnw        <= SS_RAM_rnw;        
         end if;
         
         -- spu-adsr-ticks: the last voice.adsrTicks load of this clock, one decoder
         if (tk_mode = 1) then
            voice.adsrTicks <= adsr_ticks_of(tk_rate, tk_extra);
         elsif (tk_mode = 2) then
            voice.adsrTicks <= tk_val;
         end if;

         if (transfer_update /= "000000") then
            ramTransferAddr <= (unsigned(global_scan_next(28 downto 10)) and (18 downto 0 => transfer_update(1))) or
                               ((unsigned(bus_dataWrite) & "000")       and (18 downto 0 => transfer_update(2))) or
                               ((ramTransferAddr + 2)                   and (18 downto 0 => transfer_update(3))) or
                               ((unsigned(FifoIn_TagOut(15 downto 0)) & "010") and (18 downto 0 => transfer_update(4))) or
                               (ta_next and (18 downto 0 => transfer_update(5)));
         end if;

         if (rvw_we = '1') then   -- lab-rvw: one source select at the write
            case (rvw_src) is
               when 0      => rvWork(rvw_addr) <= std_logic_vector(voice_lastVolume);
               when 1      => rvWork(rvw_addr) <= std_logic_vector(signed(ram_dataRead));
               when 2      => rvWork(rvw_addr) <= std_logic_vector(rv_pairc);
               when 3      => rvWork(rvw_addr) <= std_logic_vector(clamp16(shift_right(rv_accnext, 1)));   -- spu-rvw-adders
               when 6      => rvWork(rvw_addr) <= std_logic_vector(clamp16(reverbsumleft));    -- spu-rvlp-ram
               when 7      => rvWork(rvw_addr) <= std_logic_vector(clamp16(reverbsumright));   -- spu-rvlp-ram
               when others => rvWork(rvw_addr) <= std_logic_vector(clamp16(resize(signed(rv_work_q), 26) + rv_ivop));   -- spu-rvw-adders: MDB and IVB share one adder
            end case;
         end if;
      end if;
   end process;
   
--##############################################################
--############################### ADSR
--##############################################################

   noiseMask <= not shift_right(to_unsigned(16#7FFF#, 16), to_integer(noiseShift));

   adsr_dec(ADSR_OFF    )   <= '1';
   adsr_dec(ADSR_ATTACK )   <= '0';
   adsr_dec(ADSR_DECAY  )   <= '1';
   adsr_dec(ADSR_SUSTAIN)   <= adsrSetting(30);
   adsr_dec(ADSR_RELEASE)   <= '1';
                                
   adsr_exp(ADSR_OFF    )   <= '0';
   adsr_exp(ADSR_ATTACK )   <= adsrSetting(15);
   adsr_exp(ADSR_DECAY  )   <= '1';
   adsr_exp(ADSR_SUSTAIN)   <= adsrSetting(31);
   adsr_exp(ADSR_RELEASE)   <= adsrSetting(21);
                                
   adsr_rate(ADSR_OFF    )  <= (others => '0');
   adsr_rate(ADSR_ATTACK )  <= adsrSetting(14 downto 8);
   adsr_rate(ADSR_DECAY  )  <= '0' & adsrSetting(7 downto 4) & "00";
   adsr_rate(ADSR_SUSTAIN)  <= adsrSetting(28 downto 22);
   adsr_rate(ADSR_RELEASE)  <= adsrSetting(20 downto 16) & "00";

   -- spu-adsr-lean: ADSR tables (adsrSetting is stable from VOICE_EVALHEADER on;
   -- every consumer runs in VOICE_EVALSAMPLE or later, so no registered copy)
   adsr_dec_q(ADSR_OFF    )   <= '1';
   adsr_dec_q(ADSR_ATTACK )   <= '0';
   adsr_dec_q(ADSR_DECAY  )   <= '1';
   adsr_dec_q(ADSR_SUSTAIN)   <= adsrSetting(30);
   adsr_dec_q(ADSR_RELEASE)   <= '1';
   adsr_rate_q(ADSR_OFF    )  <= (others => '0');
   adsr_rate_q(ADSR_ATTACK )  <= adsrSetting(14 downto 8);
   adsr_rate_q(ADSR_DECAY  )  <= '0' & adsrSetting(7 downto 4) & "00";
   adsr_rate_q(ADSR_SUSTAIN)  <= adsrSetting(28 downto 22);
   adsr_rate_q(ADSR_RELEASE)  <= adsrSetting(20 downto 16) & "00";

   process (adsr_rate_q, adsr_dec_q, adsrSetting)
      variable adsr_rateshift : integer range 0 to 11;
   begin
      for i in 0 to 4 loop
         if (adsr_rate_q(i) >= 48) then
            adsr_ticks(i) <= (to_unsigned(1, 24) sll to_integer(adsr_rate_q(i)(6 downto 2)) - 11);
         else 
            adsr_ticks(i) <= to_unsigned(1, 24);
         end if;
         
         adsr_rateshift := 0;
         if (adsr_rate_q(i)(6 downto 2) <= 11) then
            adsr_rateshift := (11 - to_integer(adsr_rate_q(i)(6 downto 2)));
         end if;
         
         if (adsr_rate_q(i) < 48) then
            if (adsr_dec_q(i) = '1') then 
               adsr_step(i) <= shift_left(to_signed(-8, 16) + to_integer(adsr_rate_q(i)(1 downto 0)), adsr_rateshift);
            else 
               adsr_step(i) <= shift_left(to_signed( 7, 16) - to_integer(adsr_rate_q(i)(1 downto 0)), adsr_rateshift);
            end if;
         else
            if (adsr_dec_q(i) = '1') then 
               adsr_step(i) <= (to_signed(-8, 16) + to_integer(adsr_rate_q(i)(1 downto 0)));
            else 
               adsr_step(i) <= (to_signed( 7, 16) - to_integer(adsr_rate_q(i)(1 downto 0)));
            end if;
         end if;
      end loop;
      
      adsr_target(ADSR_OFF    ) <= (others => '0');
      adsr_target(ADSR_ATTACK ) <= (others => '1');
      if (adsrSetting(3 downto 0) = "1111") then
         adsr_target(ADSR_DECAY) <= (others => '1');
      else
         adsr_target(ADSR_DECAY) <= (adsrSetting(3 downto 0) + 1) & "00000000000";
      end if;
      adsr_target(ADSR_SUSTAIN) <= (others => '0');
      adsr_target(ADSR_RELEASE) <= (others => '0');
   end process;
     
--##############################################################
--############################### REVERB
--##############################################################  
  
   REVERB_mSAME <= unsigned(rv_engine_q);
   REVERB_mCOMB1 <= unsigned(rv_engine_q);
   REVERB_mCOMB2 <= unsigned(rv_engine_q);
   REVERB_dSAME <= unsigned(rv_engine_q);
   REVERB_mDIFF <= unsigned(rv_engine_q);
   REVERB_mCOMB3 <= unsigned(rv_engine_q);
   REVERB_mCOMB4 <= unsigned(rv_engine_q);
   REVERB_dDIFF <= unsigned(rv_engine_q);
   REVERB_mAPF1 <= unsigned(rv_engine_q);
   REVERB_mAPF2 <= unsigned(rv_engine_q);
   REVERB_vIN <= signed(rv_engine_q);
   -- Feed the reverb core from the lightweight 5-tap low-pass output.
   
   apf1neg <= x"7FFF" when (rv_engine_q = x"8000") else (to_signed(0, 16) - signed(rv_engine_q));
   apf2neg <= apf1neg;   -- lab-spu rv-cse2: the same expression as apf1neg
   
   rv_guest_addr  <= to_integer(bus_addr(5 downto 1));
   -- spu-cfg-mlab: the one engine read of the register file this clock
   process (all)
      variable hiw : integer range 0 to 1;
   begin
      hiw := 0; if (index >= 16) then hiw := 1; end if;
      cfg_raddr <= 0;
      if (cdProcStep = 0) then cfg_raddr <= 8;
      elsif (cdProcStep = 1) then cfg_raddr <= 9;
      else
         case (state) is
            when REVERB_END       => if (reverb_count = 0) then cfg_raddr <= 6; else cfg_raddr <= 7; end if;
            when REVERB_READ2     => if (reverb_count = 4) then cfg_raddr <= 10; else cfg_raddr <= 11; end if;
            when VOICE_APPLYADSR  => cfg_raddr <= 0 + hiw;
            when VOICE_PICKSAMPLE | VOICE_CHECKEND => cfg_raddr <= 2 + hiw;
            when VOICE_END        => cfg_raddr <= 4 + hiw;
            when others           => null;
         end case;
      end if;
   end process;
   cfg_q   <= rvCfg(cfg_raddr) when (cfgValid(cfg_raddr) = '1') else (others => '0');
   cfg_bit <= cfg_q(index mod 16);
   -- Reverb guest copy in block RAM, read on the falling edge (spu-guest-m10k).
   process (clk1x)
   begin
      if falling_edge(clk1x) then
         rv_work_ram_q <= rvWork(rv_work_raddr);   -- selected-work-m10k
         rv_gs_ram_q    <= rvGuestStatic(to_integer(bus_addr(6 downto 1)));   -- lab-spu rv-gs
      end if;
   end process;
   rv_guest_ram_q <= rv_gs_ram_q;   -- read only when bus_addr(9 downto 6) = "0111"
   static_ram_q   <= rv_gs_ram_q;   -- read only when bus_addr(9 downto 6) = "0110"
   rv_guest_q     <= rv_guest_ram_q when rvValid(rv_guest_addr) = '1'  else (others => '0');
   static_q       <= static_ram_q when staticValid(rv_guest_addr) = '1' else (others => '0');
   rv_engine_q    <= rvTable_engine(rv_engine_addr) when rvValid(rv_engine_addr) = '1' else (others => '0');

   process (state, reverb_count, reverbRight)
      variable side : integer range 0 to 1;
   begin
      if (reverbRight = '1') then side := 1; else side := 0; end if;
      rv_engine_addr <= 0;
      case (state) is
         when REVERB_READ1 =>
            case (reverb_count) is
               when 0 => rv_engine_addr <= 16 + side;
               when 1 => rv_engine_addr <= 25 - side;
               when 2 => rv_engine_addr <= 10 + side;
               when 3 => rv_engine_addr <= 18 + side;
               when others => null;
            end case;
         when REVERB_WRITE1 =>
            case (reverb_count) is
               when 0 => rv_engine_addr <= 10 + side;
               when 1 => rv_engine_addr <= 18 + side;
               when others => null;
            end case;
         when REVERB_READ2 =>
            case (reverb_count) is
               when 0 => rv_engine_addr <= 12 + side;
               when 1 => rv_engine_addr <= 14 + side;
               when 2 => rv_engine_addr <= 20 + side;
               when 3 => rv_engine_addr <= 22 + side;
               when 4 => rv_engine_addr <= 26 + side;
               when 5 => rv_engine_addr <= 28 + side;
               when others => null;
            end case;
         when REVERB_WRITE2 =>
            case (reverb_count) is
               when 0 => rv_engine_addr <= 26 + side;
               when others => rv_engine_addr <= 28 + side;
            end case;
         when REVERB_PROCOUT =>
            case (reverb_count) is
               when 0 => rv_engine_addr <= 7;
               when 1 => rv_engine_addr <= 30 + side;
               when 2 => rv_engine_addr <= 7;
               when 3 => rv_engine_addr <= 2;
               when 4 => rv_engine_addr <= 2;
               when 5 => rv_engine_addr <= 2;
               when 6 => rv_engine_addr <= 2;
               when others => null;
            end case;
         when REVERB_PROCIN =>
            case (reverb_count) is
               when 0 => rv_engine_addr <= 3;
               when 1 => rv_engine_addr <= 4;
               when 2 => rv_engine_addr <= 5;
               when 3 => rv_engine_addr <= 6;
               when 4 => rv_engine_addr <= 8;
               when 6 => rv_engine_addr <= 9;
               when 7 => rv_engine_addr <= 8;
               when 10 => rv_engine_addr <= 9;
               when others => null;
            end case;
         when others => null;
      end case;
   end process;


   rv_work_raddr <= rv_work_engine_raddr;
   rv_work_q <= rv_work_ram_q;
   rv_last_q <= signed(rv_work_q) when ((rv_work_raddr = 11 and rvLastValid(0) = '1') or
                                        (rv_work_raddr = 12 and rvLastValid(1) = '1')) else (others => '0');

   process (all)
   begin
      rv_work_engine_raddr <= 0;
      if (rvh_seq >= 1 and rvh_seq <= 5) then   -- spu-rvlp-ram: x[n-k], k = rvh_seq (voice states only)
         rv_work_engine_raddr <= to_integer(unsigned'('1' & reverbRight & (rvh_ptr - to_unsigned(rvh_seq, 3))));
      end if;
      case (state) is
         when REVERB_PROCOUT =>
            case (reverb_count) is
               when 0 => rv_work_engine_raddr <= 0;
               when 2 => rv_work_engine_raddr <= 1;
               when 4 => rv_work_engine_raddr <= 2;
               when 5 => rv_work_engine_raddr <= 6;
               when 6 => rv_work_engine_raddr <= 3;
               when others => null;
            end case;
         when REVERB_WRITE1 =>
            case (reverb_count) is
               when 0 => rv_work_engine_raddr <= 7;
               when 1 => rv_work_engine_raddr <= 8;
               when others => null;
            end case;
         when REVERB_PROCIN =>
            case (reverb_count) is
               when 0 => rv_work_engine_raddr <= 0;
               when 1 => rv_work_engine_raddr <= 1;
               when 2 => rv_work_engine_raddr <= 2;
               when 3 => rv_work_engine_raddr <= 3;
               when 4 => rv_work_engine_raddr <= 4;
               when 6 => rv_work_engine_raddr <= 5;
               when 7 => rv_work_engine_raddr <= 9;
               when 9 => rv_work_engine_raddr <= 4;
               when 10 => rv_work_engine_raddr <= 10;
               when 12 => rv_work_engine_raddr <= 5;
               when others => null;
            end case;
         when REVERB_WRITE2 =>
            case (reverb_count) is
               when 0 => rv_work_engine_raddr <= 9;
               when 1 => rv_work_engine_raddr <= 10;
               when others => null;
            end case;
         when REVERB_END =>
            case (reverb_count) is
               when 0 => rv_work_engine_raddr <= 11;
               when 1 => rv_work_engine_raddr <= 12;
               when others => null;
            end case;
         when CAPTURE2 =>
            rv_work_engine_raddr <= 13;
         when CAPTURE3 =>
            rv_work_engine_raddr <= 14;
         when others => null;
      end case;
   end process;

   -- APF reads and the SAME/DIFF decrement use separate reverb states.
   -- Subtract one from the upper offset and set both low bits for the
   -- latter, which wraps a zero offset to the last halfword.
   reverb_dec <= '1' when (state = REVERB_READ1 and (reverb_count = 2 or reverb_count = 3)) else '0';
   rv_apfsub <= unsigned(cfg_q) when (state = REVERB_READ2 and (reverb_count = 4 or reverb_count = 5)) else   -- spu-cfg-mlab
                to_unsigned(1, 16) when reverb_dec = '1' else (others => '0');
   reverb_offset_hi <= unsigned(rv_engine_q) - rv_apfsub;
   reverbAddAddr <= resize(reverbCurrentAddress, 19) + ('0' & reverb_offset_hi & reverb_dec & reverb_dec);

   reverb_calcAddr <= resize(reverbAddAddr + (unsigned(REVERB_mBASE) & "00"), 18) & '0' when (reverbAddAddr(18) = '1') else resize(reverbAddAddr, 18) & '0';
   
--##############################################################
--############################### RAM IF
--##############################################################
   
   -- lab-spu rv-cse: one adder / clamp each, read by every state that wrote its own copy
   rv_pair26 <= shift_right(soundmulresult14 + soundmulresult14_1, 1);
   rv_pairc  <= clamp16(rv_pair26);
   -- spu-rvw-adders: second operand of the shared MDB / IVB adder (MDB at count 9, IVB at count 12)
   rv_ivop   <= rv_pair26 when (reverb_count = 9) else resize(soundmulresult15, 26);
   rv_out15c <= clamp16(soundmulresult15);

   rv_accnext <= reverb_acc + resize(soundmulresult14, 20);   -- lab-spu rv-cse2
   rv_iiasm   <= to_signed(32768, 18) - resize(signed(rv_engine_q), 18);

   SS_RAM_dataRead   <= ram_dataRead;
   SS_RAM_done       <= ram_done;
   
   ispu_ram : entity work.spu_ram
   port map
   (
      clk1x                => clk1x, 
      clk2x                => clk2x,    
      clk2xIndex           => clk2xIndex,      
      ce                   => ce,                 
      reset                => reset,              
                           
      SPUon                => SPUon,           
      useSDRAM             => useSDRAM,           
                            
      -- internal IF       
      ram_dataWrite        => ram_dataWrite,      
      ram_Adr              => ram_Adr,            
      ram_request          => ram_request,          
      ram_rnw              => ram_rnw,           
      ram_dataRead         => ram_dataRead,       
      ram_done             => ram_done,     

      ram_isTransfer       => ram_isTransfer,
      
      ram_isVoice          => ram_isVoice,  
      ram_VoiceIndex       => index,      
      
      ram_isReverb         => ram_isReverb, 
      ram_ReverbIndex      => ram_ReverbIndex,    
                           
      -- SDRAM interface   
      sdram_dataWrite      => sdram_dataWrite,    
      sdram_Adr            => sdram_Adr,          
      sdram_be             => sdram_be,           
      sdram_rnw            => sdram_rnw,          
      sdram_ena            => sdram_ena,          
      sdram_dataRead       => sdram_dataRead,     
      sdram_done           => sdram_done,

      -- DDR3 interface
      mem_request          => mem_request,   
      mem_BURSTCNT         => mem_BURSTCNT,  
      mem_ADDR             => mem_ADDR,      
      mem_DIN              => mem_DIN,       
      mem_BE               => mem_BE,        
      mem_WE               => mem_WE,        
      mem_RD               => mem_RD,        
      mem_ack              => mem_ack,       
      mem_DOUT             => mem_DOUT,      
      mem_DOUT_READY       => mem_DOUT_READY
   );
   
   
--##############################################################
--############################### savestates
--##############################################################

   process (clk1x)
   begin
      if (rising_edge(clk1x)) then
         
         SS_idle <= '0';
         save_spu_quiet <= '0';
         if (save_spu_hold = '1' and sampleticks = 512 and state = IDLE and stashedSamples = 0 and FifoIn_Empty = '1') then
            save_spu_quiet <= '1';
         end if;
         if ((FifoIn_Empty = '1' or ss_timeout(23) = '1') and (FifoOut_Empty = '1' or ss_timeout(23) = '1') and state = IDLE and sampleticks < 760 and sampleticks > 0 and stashedSamples = 0) then
            SS_idle    <= '1';
            if (FifoIn_Empty = '1' and FifoOut_Empty = '1') then
               ss_timeout <= (others => '0');
            end if;
         end if;
         
         if (ss_timeout(23) = '0') then
            ss_timeout <= ss_timeout + 1;
         end if;
         
         if (SS_rden = '1') then
            -- spu-ss-decode: only the save routine's words (SPU_SS) are decoded
            if global_scan_access = '1' then
               SS_DataRead <= global_scan(31 downto 0);
            elsif SS_Adr(8 downto 7) = "01" then
               if sample_save_page(1) = '0' then
                  SS_DataRead <= adpcm_ram_q_b(1) & adpcm_ram_q_b(0);
               else
                  SS_DataRead <= adpcm_ram_q_b(3) & adpcm_ram_q_b(2);
               end if;
            elsif (SS_Adr(8) = '0') then
               SS_DataRead <= (others => '0');
            elsif (SS_Adr(7) = '0') then
               if (SS_Adr(6) = '0') then
                  SS_DataRead <= x"0000" & RamVoiceVolumes_dataB(1);
               else
                  SS_DataRead <= "0000000" & EnvCounterRam_dataB;
               end if;
            else
                case (SS_Adr(1 downto 0)) is
                   when "00" => SS_DataRead <= x"0000" & RamVoiceRecord_dataB(0)(15 downto 0);     -- voice.currentAddr
                   when "01" => SS_DataRead <= RamVoiceRecord_dataB(0)(47 downto 16);              -- voice.adpcmLast0 + voice.adpcmLast1
                   when "10" => SS_DataRead <= "000" & RamVoiceRecord_dataB(0)(76 downto 48);      -- voice.adpcmSamplePos + voice.adpcmDecodePtr + voice.adsrphase 
                   when "11" => SS_DataRead <= "000" & RamVoiceRecord_dataB(0)(100 downto 98) & RamVoiceRecord_dataB(0)(102 downto 101) & "000" & RamVoiceRecord_dataB(0)(97 downto 77);  -- voice.adsrTicks + voice.firstBlock + voice.ignoreLoopWB
                   when others =>
                end case;
            end if;
         end if;
      
      end if;
   end process;

   -- synthesis translate_off

   goutput : if 1 = 1 generate
   signal outputCnt        : unsigned(31 downto 0) := (others => '0'); 
   signal clkCounter       : unsigned(31 downto 0) := (others => '0'); 
   signal clkCounter_start : unsigned(31 downto 0) := (others => '0'); 
   
   begin
      process
         constant WRITETIME            : std_logic := '1';
         
         file outfile                  : text;
         variable f_status             : FILE_OPEN_STATUS;
         variable line_out             : line;    
         
         variable bus_read_1           : std_logic;
         variable bus_addr_1           : unsigned(9 downto 0);
         
         variable newoutputCnt         : unsigned(31 downto 0); 
         
         variable debugout_buf         : tdebugout_buf;
         variable debugout_ptr         : integer;
         variable outputNext           : integer;
         
         variable irq_1                : std_logic := '0';
         variable adsrphase_1          : unsigned(2 downto 0);
         
         variable envdebug_left        : signed(15 downto 0);
         variable envdebug_right       : signed(15 downto 0);
         
         variable noiseLevel_1         : unsigned(15 downto 0);
         
         variable capture3_1           : std_logic := '0';

      begin
   
         file_open(f_status, outfile, "R:\\debug_sound_sim.txt", write_mode);
         file_close(outfile);
         file_open(f_status, outfile, "R:\\debug_sound_sim.txt", append_mode);
         
         debugout_ptr := -1;
         outputNext := 0;
                     
         wait until reset = '1';
         wait until reset = '0';
         clkCounter <= (others => '0');
         
         while (true) loop
            
            wait until rising_edge(clk1x);
            
            newoutputCnt := outputCnt;
                        
            --if (dma_write = '1') then
            --   write(line_out, string'("DMAWRITE: ")); 
            --   if (WRITETIME = '1') then
            --      write(line_out, to_hstring(clkCounter + 1));
            --   end if;
            --   write(line_out, string'(" 0000 ")); 
            --   write(line_out, to_hstring(dma_writedata));
            --   writeline(outfile, line_out);
            --   newoutputCnt := newoutputCnt + 1;
            --end if;
            
            if (dma_read = '1') then
               write(line_out, string'("DMAREAD: "));
               if (WRITETIME = '1') then
                  write(line_out, to_hstring(clkCounter));
               end if;
               write(line_out, string'(" 0000 ")); 
               write(line_out, to_hstring(dma_readdata));
               writeline(outfile, line_out);
               newoutputCnt := newoutputCnt + 1;
            end if; 
            
            if (outputNext = 2) then
               outputNext := 0;
               for i in 0 to debugout_ptr loop
                  case (debugout_buf(i).datatype) is
                     when  6  => write(line_out, string'("ADPCM: "));
                     when  7  => write(line_out, string'("CHAN: "));
                     when  8  => write(line_out, string'("ADSRTICKS: "));
                     when  9  => write(line_out, string'("REVERBWRITE: "));
                     when  10 => write(line_out, string'("REVERBREAD: "));
                     when  11 => write(line_out, string'("REVERBSAMPLE: "));
                     when  12 => write(line_out, string'("CAPTURE: "));
                     when  13 => write(line_out, string'("ENVCHAN: "));
                     when  14 => write(line_out, string'("NOISE: "));
                     when  15 => write(line_out, string'("DMARAM: "));
                     when  16 => write(line_out, string'("ADSRVOLUME: "));
                     when  17 => write(line_out, string'("IRQ: "));
                     when others => write(line_out, string'("UNKNOWN: ")); 
                  end case;
                  
                  if (WRITETIME = '1') then
                     write(line_out, to_hstring(clkCounter - 1));
                  end if;
                  write(line_out, string'(" "));
                  write(line_out, to_hstring(debugout_buf(i).addr));
                  write(line_out, string'(" "));
                  write(line_out, to_hstring(debugout_buf(i).data));
                  writeline(outfile, line_out);
                  newoutputCnt := newoutputCnt + 1;
               end loop;
            
               write(line_out, string'("SAMPLEOUT: "));
               if (WRITETIME = '1') then
                  write(line_out, to_hstring(clkCounter - 1));
               end if;
               write(line_out, string'(" 0000 ")); 
               write(line_out, to_hstring(sound_out_left));
               writeline(outfile, line_out);
               newoutputCnt := newoutputCnt + 1;
               write(line_out, string'("SAMPLEOUT: "));
               if (WRITETIME = '1') then
                  write(line_out, to_hstring(clkCounter - 1));
               end if;
               write(line_out, string'(" 0001 ")); 
               write(line_out, to_hstring(sound_out_right));
               writeline(outfile, line_out);
               newoutputCnt := newoutputCnt + 1;
               
               clkCounter_start <= clkCounter;
               
               debugout_ptr := -1;
            end if;
            
            if (capture3_1 = '1') then
               outputNext := 1;
            end if;
            
            if (sampleticks = 767 and outputNext = 1) then
               outputNext := 2;
            end if;
            
            if (bus_read_1 = '1') then
               write(line_out, string'("READREG: "));
               if (WRITETIME = '1') then
                  write(line_out, to_hstring(clkCounter));
               end if;
               write(line_out, string'(" ")); 
               write(line_out, to_hstring("000000" & bus_addr_1));
               write(line_out, string'(" ")); 
               write(line_out, to_hstring(bus_dataRead));
               writeline(outfile, line_out);
               newoutputCnt := newoutputCnt + 1;
            end if; 
            bus_read_1 := bus_read;
            bus_addr_1 := bus_addr;
            
            if (bus_write = '1') then
               write(line_out, string'("WRITEREG: ")); 
               if (WRITETIME = '1') then
                  write(line_out, to_hstring(clkCounter + 1));
               end if;
               write(line_out, string'(" ")); 
               write(line_out, to_hstring("000000" & bus_addr));
               write(line_out, string'(" ")); 
               write(line_out, to_hstring(bus_dataWrite));
               writeline(outfile, line_out);
               newoutputCnt := newoutputCnt + 1;
            end if; 
            
            if ((state = REVERB_READ1 or state = REVERB_READ2) and ram_done = '1') then
               debugout_ptr := debugout_ptr + 1;
               debugout_buf(debugout_ptr).datatype := 10;
               debugout_buf(debugout_ptr).addr := unsigned(ram_Adr(15 downto 0));
               debugout_buf(debugout_ptr).data := unsigned(ram_dataRead);
            end if;
            
            if ((state = REVERB_WRITE1 or state = REVERB_WRITE2) and ram_request = '1') then
               debugout_ptr := debugout_ptr + 1;
               debugout_buf(debugout_ptr).datatype := 9;
               debugout_buf(debugout_ptr).addr := unsigned(ram_Adr(15 downto 0));
               debugout_buf(debugout_ptr).data := unsigned(ram_dataWrite);
            end if;            
            
            
            if ((state = CAPTURE1 or state = CAPTURE2 or state = CAPTURE3 or capture3_1 = '1') and ram_dataWrite /= x"0000")  then
               debugout_ptr := debugout_ptr + 1;
               debugout_buf(debugout_ptr).datatype := 12;
               debugout_buf(debugout_ptr).addr := unsigned(ram_Adr(15 downto 0));
               debugout_buf(debugout_ptr).data := unsigned(ram_dataWrite);
            end if;
                        
            if (capture3_1 = '1' and noiseLevel_1 /= noiseLevel) then
               debugout_ptr := debugout_ptr + 1;
               debugout_buf(debugout_ptr).datatype := 14;
               debugout_buf(debugout_ptr).addr := x"0000";
               debugout_buf(debugout_ptr).data := unsigned(noiseLevel);
            end if;
            noiseLevel_1 := noiseLevel;
            
            capture3_1 := '0';
            if (state = CAPTURE3) then
               capture3_1 := '1';
            end if;
            
            if (irq_1 = '0' and irqOut = '1') then
               if (REPRODUCIBLESPUIRQ = '1') then
                  write(line_out, string'("IRQ: ")); 
                  if (WRITETIME = '1') then
                     write(line_out, to_hstring(clkCounter - 1));
                  end if;
                  write(line_out, string'(" 0000 0000")); 
                  writeline(outfile, line_out);
                  newoutputCnt := newoutputCnt + 1;
               else
                  debugout_ptr := debugout_ptr + 1;
                  debugout_buf(debugout_ptr).datatype := 17;
                  debugout_buf(debugout_ptr).addr := x"0000";
                  debugout_buf(debugout_ptr).data := x"0000";
               end if;
            end if;  
            irq_1 := irqOut;
                    
            if (state = VOICE_APPLYVOLUME) then
               adsrphase_1 := voice.adsrphase;
            end if;
            
            if (envelopeState = ENV_WRITE) then
               if (envelopeRight = '1') then
                  envdebug_right := envVolume;
               else
                  envdebug_left := envVolume;
               end if;
            end if;
            
            if (state = VOICE_CHECKEND) then
                 
               if (adsrphase_1 /= ADSRPHASE_OFF) then
                  debugout_ptr := debugout_ptr + 1;
                  debugout_buf(debugout_ptr).datatype := 6;
                  debugout_buf(debugout_ptr).addr := to_unsigned(index, 8) & resize(sampleIndex, 8);
                  debugout_buf(debugout_ptr).data := unsigned(sample);
               end if;

               if (voice.adsrphase /= ADSRPHASE_OFF) then               
                  debugout_ptr := debugout_ptr + 1;
                  debugout_buf(debugout_ptr).datatype := 8;
                  debugout_buf(debugout_ptr).addr := to_unsigned(index, 8) & resize(voice.adsrphase, 8);
                  debugout_buf(debugout_ptr).data := voice.adsrTicks(15 downto 0);
                  
                  debugout_ptr := debugout_ptr + 1;
                  debugout_buf(debugout_ptr).datatype := 16;
                  debugout_buf(debugout_ptr).addr := to_unsigned(index, 8) & x"00";
                  debugout_buf(debugout_ptr).data := unsigned(adsrVolumeNew);
               end if;
            
               if (envdebug_left /= 0) then
                  debugout_ptr := debugout_ptr + 1;
                  debugout_buf(debugout_ptr).datatype := 13;
                  debugout_buf(debugout_ptr).addr := x"00" & to_unsigned(index, 8);
                  debugout_buf(debugout_ptr).data := unsigned(envdebug_left);
               end if;
               if (envdebug_right /= 0) then
                  debugout_ptr := debugout_ptr + 1;
                  debugout_buf(debugout_ptr).datatype := 13;
                  debugout_buf(debugout_ptr).addr := x"01" & to_unsigned(index, 8);
                  debugout_buf(debugout_ptr).data := unsigned(envdebug_right);
               end if;
               
               if (chanLeft /= 0) then
                  debugout_ptr := debugout_ptr + 1;
                  debugout_buf(debugout_ptr).datatype := 7;
                  debugout_buf(debugout_ptr).addr := x"00" & to_unsigned(index, 8);
                  debugout_buf(debugout_ptr).data := unsigned(chanLeft(15 downto 0));
               end if;
               if (chanRight /= 0) then
                  debugout_ptr := debugout_ptr + 1;
                  debugout_buf(debugout_ptr).datatype := 7;
                  debugout_buf(debugout_ptr).addr := x"01" & to_unsigned(index, 8);
                  debugout_buf(debugout_ptr).data := unsigned(chanRight(15 downto 0));
               end if;
               
            end if;
            
            --if (state = RAM_WRITE and FifoIn_Empty = '0' and ramcount < 24) then
            --   debugout_ptr := debugout_ptr + 1;
            --   debugout_buf(debugout_ptr).datatype := 15;
            --   debugout_buf(debugout_ptr).addr := ramTransferAddr(15 downto 0);
            --   debugout_buf(debugout_ptr).data := unsigned(FifoIn_Dout);
            --end if;
            
            outputCnt <= newoutputCnt;
            clkCounter <= clkCounter + 1;
            
            if (reset = '1') then
               clkCounter <= (others => '0');
               file_close(outfile);
               file_open(f_status, outfile, "R:\\debug_sound_sim.txt", write_mode);
               file_close(outfile);
               file_open(f_status, outfile, "R:\\debug_sound_sim.txt", append_mode);
               debugout_ptr := -1;
            end if;
           
         end loop;
         
      end process;
   
   end generate goutput;
   
   -- synthesis translate_on

end architecture;
-- spu-ticks21: envTicks / voice.adsrTicks loads keep bits 20:0 (release062 area061_spu_ticks21.py)
-- spu-rvlp-ram: reverb low-pass history in rvWork, summed on soundmul (release062 area061_spu_rvlp_ram.py)
-- spu-cfg-mlab: write-only config registers in one MLAB (release062 area061_spu_cfg_mlab.py)
