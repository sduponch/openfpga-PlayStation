-- GPL-2.0 MiSTer memorymux.vhd; dma-io-tail: a DMA requested during a CPU I/O read starts 7 cycles after it.
-- GPL-2.0 MiSTer memorymux; write FIFO instance retargeted to psx_wfifo_m10k (READ_MODE CLK2X), behavior unchanged.
library IEEE;
use IEEE.std_logic_1164.all;  
use IEEE.numeric_std.all; 

library mem;

entity memorymux is
   port 
   (
      clk1x                : in  std_logic;
      clk2x                : in  std_logic;
      ce                   : in  std_logic;
      reset                : in  std_logic;
      
      pauseNext            : in  std_logic;
      dmaRequest           : in  std_logic := '0'; -- dma-io-tail
      dmaResume            : in  std_logic := '0'; -- dma-fresh-gate
      dmaEmptyGpuResume    : in  std_logic := '0';
      ldNew                : in  std_logic := '0'; -- ld-ready: a CPU load became ready
      memChain             : in  std_logic := '1'; -- ld-chain: this CPU access directly follows a RAM load
      anyChain             : in  std_logic := '0'; -- ext-b2b: this CPU access directly follows a load
      anyChain2            : in  std_logic := '0'; -- ext-g1: a load was two instructions before this access
      memChain2            : in  std_logic := '0'; -- ld-nop: a RAM load was two instructions before this access
      useStall             : in  std_logic := '0'; -- ld-use: the CPU's decode waits for a pending load's target
      dmaListPayload       : in  std_logic := '0'; -- store-slot
      dmaListMode          : in  std_logic := '0'; -- wb-gap: ch2 linked list active
      isIdle               : out std_logic;
      isBusFree            : out std_logic; -- dma-gpu-prio
      
      loadExe              : in  std_logic;
      exe_initial_pc       : in  unsigned(31 downto 0);
      exe_initial_gp       : in  unsigned(31 downto 0);
      exe_load_address     : in  unsigned(31 downto 0);
      exe_file_size        : in  unsigned(31 downto 0);
      exe_stackpointer     : in  unsigned(31 downto 0);
      reset_exe            : out std_logic := '0';
      
      fastboot             : in  std_logic;
      PATCHSERIAL          : in  std_logic;
      TURBO                : in  std_logic;
      region_in            : in  std_logic_vector(1 downto 0);
      save_exp1_active     : in  std_logic := '1';
      save_mode            : in  std_logic := '0';   -- save-mode-clk1x

      ram_dataWrite        : out std_logic_vector(31 downto 0) := (others => '0');
      ram_dataRead         : in  std_logic_vector(31 downto 0);
      ram_Adr              : out std_logic_vector(24 downto 0) := (others => '0');
      ram_be               : out std_logic_vector(3 downto 0) := (others => '0');
      ram_rnw              : out std_logic := '0';
      ram_ena              : out std_logic := '0';
      ram_cache            : out std_logic := '0';
      ram_done             : in  std_logic;
      
      mem_in_request       : in  std_logic;
      mem_in_rnw           : in  std_logic; 
      mem_in_isData        : in  std_logic; 
      mem_in_isCache       : in  std_logic;
      mem_in_oldtagvalids  : in  std_logic_vector(3 downto 0);      
      mem_in_addressData   : in  unsigned(31 downto 0); 
      mem_in_reqsize       : in  unsigned(1 downto 0); 
      mem_in_lrMask        : in  std_logic_vector(3 downto 0) := "1111"; -- lwlr-bytes: byte lanes an LWL / LWR uses
      mem_in_writeMask     : in  std_logic_vector(3 downto 0); 
      mem_in_dataWrite     : in  std_logic_vector(31 downto 0); 
      mem_dataRead         : out std_logic_vector(31 downto 0); 
      mem_done             : out std_logic;
      mem_fifofull         : out std_logic;
      rdWaitWb             : out std_logic; -- rd-block: a CPU data read from main RAM is held by the store model
      mem_tagvalids        : out std_logic_vector(3 downto 0);
      
      bios_memctrl         : in  unsigned(13 downto 0);
      
      ex1_memctrl          : in  unsigned(13 downto 0);
      bus_exp1_addr        : out unsigned(12 downto 0);
      bus_exp1_dataWrite   : out std_logic_vector(7 downto 0);
      bus_exp1_read        : out std_logic;
      bus_exp1_write       : out std_logic;
      bus_exp1_dataRead    : in  std_logic_vector(7 downto 0);
      
      bus_memc_addr        : out unsigned(5 downto 0); 
      bus_memc_dataWrite   : out std_logic_vector(31 downto 0);
      bus_memc_read        : out std_logic;
      bus_memc_write       : out std_logic;
      bus_memc_dataRead    : in  std_logic_vector(31 downto 0);
      
      bus_pad_addr         : out unsigned(3 downto 0); 
      bus_pad_dataWrite    : out std_logic_vector(31 downto 0);
      bus_pad_read         : out std_logic;
      bus_pad_write        : out std_logic;
      bus_pad_writeMask    : out std_logic_vector(3 downto 0);
      bus_pad_dataRead     : in  std_logic_vector(31 downto 0);
      
      bus_sio_addr         : out unsigned(3 downto 0); 
      bus_sio_dataWrite    : out std_logic_vector(31 downto 0);
      bus_sio_read         : out std_logic;
      bus_sio_write        : out std_logic;
      bus_sio_writeMask    : out std_logic_vector(3 downto 0);
      bus_sio_dataRead     : in  std_logic_vector(31 downto 0);
      
      bus_memc2_addr       : out unsigned(3 downto 0); 
      bus_memc2_dataWrite  : out std_logic_vector(31 downto 0);
      bus_memc2_read       : out std_logic;
      bus_memc2_write      : out std_logic;
      bus_memc2_dataRead   : in  std_logic_vector(31 downto 0);
      
      bus_irq_addr         : out unsigned(3 downto 0); 
      bus_irq_dataWrite    : out std_logic_vector(31 downto 0);
      bus_irq_read         : out std_logic;
      bus_irq_write        : out std_logic;
      bus_irq_dataRead     : in  std_logic_vector(31 downto 0);
      
      bus_dma_addr         : out unsigned(6 downto 0); 
      bus_dma_dataWrite    : out std_logic_vector(31 downto 0);
      bus_dma_read         : out std_logic;
      bus_dma_write        : out std_logic;
      bus_dma_dataRead     : in  std_logic_vector(31 downto 0);
      
      bus_tmr_addr         : out unsigned(5 downto 0); 
      bus_tmr_dataWrite    : out std_logic_vector(31 downto 0);
      bus_tmr_read         : out std_logic;
      bus_tmr_write        : out std_logic;
      bus_tmr_dataRead     : in  std_logic_vector(31 downto 0);
      
      cd_memctrl           : in  unsigned(13 downto 0);
      bus_cd_addr          : out unsigned(3 downto 0); 
      bus_cd_dataWrite     : out std_logic_vector(7 downto 0);
      bus_cd_read          : out std_logic;
      bus_cd_write         : out std_logic;
      bus_cd_dataRead      : in  std_logic_vector(7 downto 0);
      
      bus_gpu_addr         : out unsigned(3 downto 0); 
      bus_gpu_dataWrite    : out std_logic_vector(31 downto 0);
      bus_gpu_read         : out std_logic;
      bus_gpu_write        : out std_logic;
      bus_gpu_dataRead     : in  std_logic_vector(31 downto 0);
      bus_gpu_stall        : in  std_logic;
      
      bus_mdec_addr        : out unsigned(3 downto 0); 
      bus_mdec_dataWrite   : out std_logic_vector(31 downto 0);
      bus_mdec_read        : out std_logic;
      bus_mdec_write       : out std_logic;
      bus_mdec_dataRead    : in  std_logic_vector(31 downto 0);
      
      spu_memctrl          : in  unsigned(13 downto 0);
      bus_spu_addr         : out unsigned(9 downto 0) := (others => '0'); 
      bus_spu_dataWrite    : out std_logic_vector(15 downto 0);
      bus_spu_read         : out std_logic;
      bus_spu_write        : out std_logic;
      bus_spu_dataRead     : in  std_logic_vector(15 downto 0);
      
      ex2_memctrl          : in  unsigned(13 downto 0);
      bus_exp2_addr        : out unsigned(12 downto 0); 
      bus_exp2_dataWrite   : out std_logic_vector(7 downto 0);
      bus_exp2_read        : out std_logic;
      bus_exp2_write       : out std_logic;
      bus_exp2_dataRead    : in  std_logic_vector(7 downto 0);
      
      ex3_memctrl          : in  unsigned(13 downto 0);
      --bus_exp3_dataWrite   : out std_logic_vector(7 downto 0);
      bus_exp3_read        : out std_logic;
      --bus_exp3_write       : out std_logic;
      bus_exp3_dataRead    : in  std_logic_vector(15 downto 0);
      
      com0_delay           : in  unsigned(3 downto 0);
      com1_delay           : in  unsigned(3 downto 0);
      com2_delay           : in  unsigned(3 downto 0);
      com3_delay           : in  unsigned(3 downto 0);
      
      loading_savestate    : in  std_logic;
      SS_reset             : in  std_logic;
      SS_DataWrite         : in  std_logic_vector(31 downto 0);
      SS_Adr               : in  unsigned(18 downto 0);
      SS_wren_SDRam        : in  std_logic;
      SS_rden_SDRam        : in  std_logic
   );
end entity;

architecture arch of memorymux is
  
   type tState is
   (
      IDLE,
      WAITFORRAMREAD,
      WAITFORRAMWRITE,
      READBIOS,
      BUSWRITE,
      BUSWRITEEXTERNAL,
      BUSREADEXTERNAL,
      BUSREADREQUEST,
      BUSREAD, 
      WAITING
   );
   signal state                  : tState := IDLE;
   -- dma-io-tail: a DMA requested during a CPU I/O read starts 7 cycles after it
   signal dmaio_req_1            : std_logic := '0';
   signal dmaio_seen             : std_logic := '0';
   signal dmaio_gate             : integer range 0 to 7 := 0;   -- mm-room: loaded with 6
      
   signal mem_request            : std_logic;
   signal mem_rnw                : std_logic; 
   signal mem_isData             : std_logic; 
   signal mem_isCache            : std_logic; 
   signal mem_oldtagvalids       : std_logic_vector(3 downto 0);
   signal mem_addressData        : unsigned(31 downto 0); 
   signal mem_reqsize            : unsigned(1 downto 0); 
   signal mem_writeMask          : std_logic_vector(3 downto 0); 
   signal mem_dataWrite          : std_logic_vector(31 downto 0); 
   
   signal mem_save_request       : std_logic := '0'; 
   signal mem_save_isData        : std_logic := '0'; 
   signal mem_save_isCache       : std_logic := '0'; 
   signal mem_save_oldtagvalids  : std_logic_vector(3 downto 0) := (others => '0');
   signal mem_save_addressData   : unsigned(31 downto 0) := (others => '0');
   signal mem_save_reqsize       : unsigned(1 downto 0) := (others => '0'); 
   signal mem_save_lrMask        : std_logic_vector(3 downto 0) := "1111"; -- lwlr-bytes
   signal mem_lrMask             : std_logic_vector(3 downto 0); -- lwlr-bytes
   signal lrMask_buf             : std_logic_vector(3 downto 0) := "1111"; -- lwlr-bytes
   
   signal writeFifo_Din          : std_logic_vector(69 downto 0);
   signal writeFifo_Wr           : std_logic; 
   signal writeFifo_NearFull     : std_logic; 
   signal writeFifo_Dout         : std_logic_vector(69 downto 0);
   signal writeFifo_Rd           : std_logic;
   signal writeFifo_Empty        : std_logic;
   signal writeFifo_busy         : std_logic;
   -- ram-face store model: PS1 write buffer (docs/memctrl-redesign.md, "Stores rebuilt as a PS1 write buffer")
   signal wb_qs          : std_logic_vector(7 downto 0) := (others => '0'); -- per entry: same 1 KiB page as the store before it
   signal wb_head        : unsigned(2 downto 0) := (others => '0');
   signal wb_tail        : unsigned(2 downto 0) := (others => '0');
   signal wb_lastpg      : unsigned(12 downto 0) := (others => '0');
   signal wb_lastlo      : unsigned(9 downto 2) := (others => '0'); -- rdb-same: the last CPU store's word within its page (wb_lastpg holds 22:10)
   signal rs_hold        : std_logic := '0'; -- rdb-same
   signal rs_hit         : std_logic; -- rdb-same
   signal rs_word_in     : std_logic; -- rdb-same lean: the incoming read is the last store's word
   signal wb_save_word   : std_logic := '0'; -- rdb-same lean: rs_word_in of the saved read, taken with wb_save_same
   signal wb_busy        : std_logic := '0';
   signal wb_slot        : std_logic := '0'; -- store-slot: a drain used this DMA release
   signal wb_slot2       : std_logic := '0'; -- store-slot: a second one
   signal wb_isref       : std_logic := '0';
   signal wb_open        : std_logic := '0';
   signal wb_refp        : std_logic := '0';
   signal wb_afterref    : std_logic := '1';
   signal wb_left        : unsigned(3 downto 0) := (others => '0');
   signal wb_t           : unsigned(7 downto 0) := (others => '0');
   signal wb_gap         : unsigned(1 downto 0) := (others => '1');
   signal wb_stl         : std_logic := '0';
   signal wb_hold        : std_logic := '0';
   signal wb_store       : std_logic;
   signal wb_same_in     : std_logic;
   signal wb_save_same   : std_logic := '0'; -- rde-reg: page test of the saved read, taken when it was saved
   signal wb_rd_same     : std_logic; -- rde-reg
   signal wb_cnt         : unsigned(2 downto 0);
   signal wb_fin         : std_logic;
   signal wb_fin_w       : std_logic;
   signal wb_left_cnt    : unsigned(2 downto 0);
   signal wb_full_now    : std_logic;
   signal wb_full        : std_logic;
   signal wb_rd_early    : std_logic;
   signal wb_req_k1      : std_logic; -- kseg1-flush: the waiting request is uncached (KSEG1)
   signal wb_rdblock     : std_logic;
   signal wb_req_io      : std_logic; -- wb-io-pass: the waiting request is a data read outside main RAM
   signal wb_nxt_same    : std_logic;
   signal wb_rdblk_io    : std_logic;
   signal wb_ra          : unsigned(31 downto 0); -- wb-io-pass lean: the waiting request's address, muxed once
   signal wb_rd          : std_logic;
   signal wb_req_ram     : std_logic;
   signal wb_req_rnw     : std_logic;
   signal wb_take        : std_logic;
   signal rd_hold        : std_logic; -- rd-slot
   signal gapcnt         : integer range 0 to 31 := 0; -- wb-gap: clocks since the DMA held RAM
   signal writeFifo_Wr_1         : std_logic;
   
   signal bios_page_open         : std_logic;
   signal fast_bios              : std_logic := '1';  -- PSXEarly --fast-bios: BIOS start-up before the shell
   signal ram_page_open          : std_logic;
   signal ram_page_addr          : unsigned(12 downto 0); -- store-row-timing: 22..10, not 20..10
   signal store_row_misses       : unsigned(3 downto 0) := (others => '0'); -- store-row-timing
   signal ram_load_last          : integer range 0 to 7 := 0;
   signal ld_rdy                 : integer range 0 to 15 := 15; -- ld-ready
   signal ld_gap                 : integer range 0 to 15 := 15; -- ld-ready
   signal ld_hold                : std_logic; -- ld-ready
   signal ld_slow                : std_logic := '0'; -- ld-chain: the last CPU RAM read took the dead-wait path
   signal ld_afterio             : std_logic := '0'; -- ld-chain: the last CPU RAM read started within io_gap of an I/O read
   signal lc_hold                : std_logic; -- ld-chain
   signal lc_waited              : std_logic := '0'; -- ld-chain
   signal ld_us                  : std_logic := '0'; -- ld-use: the CPU waited on a load's data since the last RAM read started
   
   signal io_gap                 : integer range 0 to 7 := 0; -- io-b2b
   signal waitcnt                : integer range 0 to 63;   -- area061-mm-biosreload
   signal biosK                  : integer range 0 to 3 := 0;   -- area061-mm-biosreload: extra BIOS strobes left
   signal bios_data_access       : std_logic := '0';
   signal bios_recovery          : integer range 0 to 30 := 0;
   signal bios_idle_clocks       : integer range 0 to 15 := 15;
   signal bios_first_wait        : integer range 0 to 44; -- bios-fw-comb: READBIOS first-strobe wait, from registers
   signal bios_step              : integer range 0 to 63; -- bios-data-wait
   signal ext_step               : integer range 0 to 63; -- ext-step
         
   signal mem_dataRead_buf       : std_logic_vector(31 downto 0);
   signal mem_done_buf           : std_logic := '0';
         
   signal readram                : std_logic := '0';
   -- ram-face: PS1 face (scalar RAM reads released at the fixed MiSTer time)
   signal face_pend              : std_logic := '0';
   signal face_got               : std_logic := '0';
   signal face_rel               : unsigned(2 downto 0) := (others => '0');
   signal face_early_now         : std_logic;
   signal face_win_now           : std_logic;
   signal face_done              : std_logic;
   signal ram_done_ps1           : std_logic;
   signal wb_page_burst        : std_logic := '0';
   signal wb_uncached_burst    : std_logic := '0';
   signal wb_page_io           : std_logic;
   signal wb_page_io_window    : std_logic;
   signal wb_posted_io_take    : std_logic;
   signal wb_nonram_writes     : unsigned(2 downto 0) := (others => '0');
   -- area061-cam-depth: 5 entries, pointers wrap at 5
   type tPostedWordAddresses is array(0 to 4) of unsigned(20 downto 2);
   signal wb_posted_addresses : tPostedWordAddresses;
   signal wb_posted_valid     : std_logic_vector(4 downto 0) := (others => '0');
   signal wb_posted_head      : integer range 0 to 4 := 0;
   signal wb_posted_tail      : integer range 0 to 4 := 0;
   signal wb_posted_alias     : std_logic;
   signal wb_ram_grant        : std_logic := '0';
   signal wb_ram_window       : std_logic;
   signal wb_posted_ram_take  : std_logic;
   signal ram_access_address : unsigned(31 downto 0);
   signal ram_main_address   : std_logic_vector(24 downto 0);
   signal ram_bios_address   : std_logic_vector(24 downto 0);
   signal ram_access_rotate  : std_logic_vector(1 downto 0);
   signal writeram               : std_logic := '0';
         
   signal data_ram               : std_logic_vector(31 downto 0);
   signal data_ram_rotate        : std_logic_vector(31 downto 0);
   signal ram_rotate_bits        : std_logic_vector(1 downto 0);
   signal region                 : std_logic_vector(1 downto 0);
            
   signal addressData_buf        : unsigned(31 downto 0);
   signal dataWrite_buf          : std_logic_vector(31 downto 0);
   signal reqsize_buf            : unsigned(1 downto 0);   
   signal writeMask_buf          : std_logic_vector(3 downto 0);
            
   signal bios_read_size         : unsigned(1 downto 0);
   signal bios_patch_target      : std_logic_vector(1 downto 0);
   signal bios_patch_buf         : std_logic_vector(1 downto 0);
            
   signal bus_stall              : std_logic;
   signal dataFromBusses         : std_logic_vector(31 downto 0);
   signal rotate32               : std_logic;
   signal rotate16               : std_logic;
         
   -- EXE handling      
   -- external busses
   type tExtState is
   (
      EXT_IDLE,
      EXE_WRITE_PREWAIT,
      EXT_WRITE,
      EXT_WRITE_WAIT,
      EXT_READ_NEXT,
      EXT_READ,
      EXT_READ_WAIT
   );
   signal ext_state              : tExtState := EXT_IDLE; 
   
   signal ext_done               : std_logic := '0';
   signal ext_finished           : std_logic := '0';
   signal ext_read_gap : integer range 0 to 15 := 15;
   signal ext_data_access        : std_logic := '0';
   signal ext_chain              : std_logic := '0'; -- ext-b2b
   signal ext_chain2             : std_logic := '0'; -- ext-g1
   signal ext_lastactive         : std_logic := '0';
   signal ext_recovered          : std_logic := '0';
   signal ext_data               : std_logic_vector(31 downto 0);
   signal ext_data_new           : std_logic_vector(31 downto 0);
   signal ext_dataWrite_buf      : std_logic_vector(31 downto 0);
   signal ext_writeMask_buf      : std_logic_vector(3 downto 0);
   
   signal ext_bus_addr           : unsigned(12 downto 0) := (others => '0'); 
   
   signal ext_memctrl            : unsigned(13 downto 0);
   signal ext_memctrl_WDelay     : unsigned(3 downto 0);
   signal ext_memctrl_RDelay     : unsigned(3 downto 0);
   signal ext_memctrl_RecP       : std_logic;
   signal ext_memctrl_Hold       : std_logic;
   signal ext_memctrl_Float      : std_logic;
   signal ext_memctrl_PStrobe    : std_logic;
   signal ext_memctrl_width      : std_logic;
   signal ext_memctrl_autoinc    : std_logic;
   signal ext_byteStep           : unsigned(1 downto 0);
   signal ext_waitcnt            : integer range 0 to 63;
   signal ext_reccount           : integer range 0 to 31;
   signal ext_write_ena          : std_logic;
   signal ext_dataWrite          : std_logic_vector(15 downto 0);
   
   signal ext_select_spu         : std_logic := '0';
   signal ext_select_spu_saved   : std_logic := '0';   
   signal ext_select_cd          : std_logic := '0';
   signal ext_select_cd_saved    : std_logic := '0';
   signal ext_select_ex1         : std_logic := '0';
   signal ext_select_ex1_saved   : std_logic := '0';   
   signal ext_select_ex2         : std_logic := '0';
   signal ext_select_ex2_saved   : std_logic := '0';   
   signal ext_select_ex3         : std_logic := '0';
   signal ext_select_ex3_saved   : std_logic := '0';     
         
   -- debug    
   signal stallcountRead         : integer;
   signal stallcountReadC        : integer;
   signal stallcountWrite        : integer;
   signal stallcountWriteF       : integer;
   signal stallcountIntBus       : integer;
         
   signal addressDataF           : std_logic := '0';
   
   signal en_rdw_norm, en_rdw_ss : std_logic; -- mux-rdw-ena
begin    -- mux-rdw-ena: ram_dataWrite's two loads (main process: IDLE start of a RAM data access / save-state SDRAM write)
   -- bios-fw-comb: the READBIOS first wait (bios-b2b's saving included), off the branch-select cone
   process (bios_recovery, bios_idle_clocks, bios_memctrl, anyChain, anyChain2) -- ext-g1: anyChain2
      variable w : integer range 0 to 44;
   begin
      w := bios_recovery;
      if (bios_memctrl(7 downto 4) <= 3 and bios_idle_clocks = 15) then
         w := w + 1;
      elsif (bios_memctrl(7 downto 4) /= 0) then
         w := w + to_integer(bios_memctrl(7 downto 4)) - 1;
      end if;
      if (anyChain = '1' and bios_memctrl(8) = '0') then   -- bios-b2b: right behind a load
         if (w > 2) then w := w - 2; else w := 0; end if;
      elsif (anyChain2 = '1' and bios_memctrl(8) = '0' and bios_idle_clocks < 15) then   -- ext-g1: one instruction between
         if (w > 1) then w := w - 1; else w := 0; end if;
      end if;
      bios_first_wait <= w;
   end process;
   en_rdw_norm <= '1' when (reset = '0' and ce = '1' and state = IDLE and wb_posted_io_take = '0' and wb_posted_ram_take = '0' and (pauseNext = '0' and ld_hold = '0' and lc_hold = '0' and ((readram = '0' and writeram = '0') or ram_done_ps1 = '1') and ((mem_request = '1' and wb_take = '1') or writeFifo_Empty = '0')) and mem_isData = '1' and mem_addressData(28 downto 0) < 16#800000#) else '0'; -- mux-rdw-ena normal
   en_rdw_ss   <= '1' when (reset = '0' and ce = '0' and state = IDLE and SS_wren_SDRam = '1') else '0'; -- mux-rdw-ena
   process (clk1x)
   begin
      if rising_edge(clk1x) then
         if (en_rdw_norm = '1') then ram_dataWrite <= mem_dataWrite;
         elsif (en_rdw_ss = '1') then ram_dataWrite <= SS_DataWrite; end if;
      end if;
   end process;



   -- ram-face store model: the R3000 write buffer's timing (Psy-Q table 2-5) decides when the CPU
   -- stalls on a store and when a read may start; the FIFO/SDRAM path below only carries the data.
   wb_store    <= '1' when (ce = '1' and mem_in_request = '1' and mem_in_rnw = '0' and mem_in_addressData(28 downto 0) < 16#800000#) else '0';
   wb_same_in  <= '1' when (mem_in_addressData(22 downto 10) = wb_lastpg) else '0';
   wb_cnt      <= wb_tail - wb_head;
   -- A saved I/O read can use the last virtual refresh clock after
   -- the only posted store has reached the physical bus.
   wb_fin      <= '1' when (wb_busy = '1' and (wb_left = 1 or
                     (wb_isref = '1' and wb_left = 2 and wb_cnt = 1 and
                      wb_req_io = '1' and mem_save_request = '1' and
                      writeFifo_Empty = '1' and
                      (writeram = '0' or ram_done_ps1 = '1') and dmaRequest = '0'))) else '0';
   wb_fin_w    <= wb_fin and not wb_isref;
   wb_left_cnt <= wb_cnt - ("00" & wb_fin_w);
   wb_full_now <= '1' when (wb_left_cnt >= 5 or (wb_left_cnt = 4 and wb_store = '1')) else '0';
   wb_full     <= wb_full_now or (wb_stl and wb_hold);
   wb_req_k1   <= '1' when ((mem_save_request = '1' and mem_save_isData = '0' and mem_save_addressData(31 downto 29) = "101") or (mem_save_request = '0' and mem_in_isData = '0' and mem_in_addressData(31 downto 29) = "101")) else '0'; -- kseg1-flush
   wb_rd_early <= '1' when (wb_cnt = 1 and wb_busy = '1' and wb_isref = '0' and wb_req_k1 = '0' and wb_left <= 2) else '0';
   -- wb-io-pass: an I/O or BIOS data read waits only for the write in progress (and a same-page write that
   -- continues it this edge); RAM reads and fetches wait for the queue as before
   wb_ra       <= mem_save_addressData when (mem_save_request = '1') else mem_in_addressData; -- wb-io-pass lean
   wb_rd       <= mem_save_isData      when (mem_save_request = '1') else mem_in_isData;
   wb_req_io   <= '1' when (wb_rd = '1' and wb_ra(28 downto 12) = 16#1F801# and wb_ra(11 downto 10) /= "11" and wb_ra(11 downto 4) /= 16#80#) else '0';
   wb_nxt_same <= wb_qs(to_integer(wb_head + ("00" & wb_fin_w)));
   wb_rdblk_io <= '1' when ((wb_page_burst = '1' and wb_uncached_burst = '1' and wb_cnt /= 0 and wb_rd_early = '0') or
                            (wb_busy = '1' and wb_fin = '0') or -- io-turn
                            (wb_fin = '1' and wb_open = '1' and wb_left_cnt /= 0 and wb_nxt_same = '1') or
                            (wb_isref = '1' and wb_cnt /= 0)) else '0'; -- wb-refq: a store queued behind a refresh is not passed
   -- wb-io-pass ram-full: a data read from main RAM waits for the whole write (no early start in its last 2 cycles)
   wb_req_ram  <= '1' when (wb_rd = '1' and wb_ra(28 downto 0) < 16#800000#) else '0';
   wb_rd_same  <= wb_save_same when (mem_save_request = '1') else wb_same_in; -- rde-reg
   wb_page_io <= '1' when (wb_page_burst = '1' and wb_uncached_burst = '0' and wb_req_io = '1' and
                               wb_cnt /= 0 and wb_nonram_writes = 0) else '0';
   wb_page_io_window <= '1' when (wb_fin_w = '1' and mem_save_request = '1' and
                                    (wb_left_cnt = 0 or wb_nxt_same = '0')) else '0';
   wb_posted_io_take <= '1' when (ce = '1' and pauseNext = '0' and state = IDLE and readram = '0' and
                                    wb_page_io = '1' and wb_page_io_window = '1') else '0';
   process(wb_posted_addresses, wb_posted_valid, mem_save_addressData)
   begin
      wb_posted_alias <= '0';
      for i in wb_posted_addresses'range loop
         if (wb_posted_valid(i) = '1' and wb_posted_addresses(i) = mem_save_addressData(20 downto 2)) then
            wb_posted_alias <= '1';
         end if;
      end loop;
   end process;

   wb_ram_window <= '1' when (wb_page_burst = '1' and wb_uncached_burst = '0' and wb_left_cnt >= 2 and
                               wb_req_ram = '1' and wb_nonram_writes = 0 and mem_save_addressData(31 downto 29) /= "101" and
                               save_mode = '0' and wb_page_io_window = '1' and wb_posted_alias = '0') else '0';
   wb_posted_ram_take <= '1' when ((wb_ram_grant = '1' or wb_ram_window = '1') and mem_save_request = '1' and
                                   wb_posted_alias = '0' and wb_req_ram = '1' and wb_nonram_writes = 0 and save_mode = '0' and ce = '1' and pauseNext = '0' and rd_hold = '0' and state = IDLE and
                                   readram = '0' and (writeram = '0' or ram_done_ps1 = '1')) else '0';

   process(clk1x)
   begin
      if rising_edge(clk1x) then
         if (reset = '1') then
            wb_posted_head <= 0;
            wb_posted_tail <= 0;
            wb_posted_valid <= (others => '0');
            wb_ram_grant <= '0';
         elsif (ce = '1') then
            if (writeFifo_Rd = '1') then
               if wb_posted_head = 4 then wb_posted_head <= 0; else wb_posted_head <= wb_posted_head + 1; end if;
               wb_posted_valid(wb_posted_head) <= '0';
            end if;
            if (writeFifo_Wr = '1') then
               if wb_posted_tail = 4 then wb_posted_tail <= 0; else wb_posted_tail <= wb_posted_tail + 1; end if;
               wb_posted_addresses(wb_posted_tail) <= mem_in_addressData(20 downto 2);
               wb_posted_valid(wb_posted_tail) <= '1';
            end if;
            if (wb_posted_ram_take = '1' or mem_save_request = '0') then
               wb_ram_grant <= '0';
            elsif (wb_ram_window = '1') then
               wb_ram_grant <= '1';
            end if;
         end if;
      end if;
   end process;

   wb_rdblock  <= not wb_page_io_window when (wb_page_io = '1') else
                  wb_rdblk_io when (wb_req_io = '1') else
                  '1' when (wb_cnt /= 0 and (wb_rd_early = '0' or (wb_req_ram = '1' and wb_rd_same = '1'))) else '0'; -- rd-diff-early: ram-full only for a same-page read
   wb_req_rnw  <= '1'          when (mem_save_request = '1') else mem_in_rnw;
   wb_take     <= '1' when (writeFifo_busy = '0' and not (wb_rdblock = '1' and wb_req_rnw = '1') and rd_hold = '0') else '0';
   -- rd-slot: under an empty list node a RAM data read waits for a DMA release of its own
   rd_hold     <= '1' when ((wb_req_rnw = '1' and wb_req_ram = '1') and mem_request = '1' and dmaRequest = '1' and dmaListPayload = '0' and wb_slot = '1') else '0';

   process (clk1x)
      variable free, has_next, cont, refgo, need_ok : boolean;
      variable enqueue_mmio, dequeue_mmio : boolean;
      variable same : std_logic;
      variable wrem : unsigned(2 downto 0);
   begin
      if rising_edge(clk1x) then
         if (ce = '1') then
            free     := (wb_busy = '0') or (wb_fin = '1');
            wrem     := wb_cnt - ("00" & wb_fin_w);
            has_next := (wrem /= 0) or (wb_store = '1');
            if (wrem /= 0) then same := wb_qs(to_integer(wb_head + ("00" & wb_fin_w))); else same := wb_same_in; end if;
            cont     := (wb_fin_w = '1') and has_next and (wb_open = '1' and same = '1');
            need_ok  := (wb_fin = '0' and wb_gap >= 2) or (same = '1' and wb_open = '1' and wb_afterref = '0' and not (wb_fin = '1' and wb_isref = '1'));
            refgo := free and wb_refp = '1' and not cont;
            wb_t <= wb_t + 1;
            if (wb_t = 0) then wb_refp <= '1'; end if;
            if (wb_busy = '1') then wb_left <= wb_left - 1; end if;
            if (wb_fin = '1') then
               wb_busy <= '0';
               wb_gap  <= "01";
            elsif (wb_busy = '0' and wb_gap /= 3) then
               wb_gap  <= wb_gap + 1;
            end if;
            if (mem_in_request = '1' and mem_in_rnw = '1') then wb_save_same <= wb_same_in; end if; -- rde-reg
            if (mem_done = '1') then rs_hold <= '0'; elsif (rs_hit = '1' and ((mem_save_request = '1' and wb_save_word = '1') or (mem_save_request = '0' and rs_word_in = '1'))) then rs_hold <= '1'; end if; -- rdb-same
            if (mem_in_request = '1' and mem_in_rnw = '1') then wb_save_word <= rs_word_in; end if; -- rdb-same lean
            if (wb_store = '1') then
               wb_qs(to_integer(wb_tail)) <= wb_same_in;
               wb_lastpg <= mem_in_addressData(22 downto 10);
               wb_lastlo <= mem_in_addressData(wb_lastlo'range); -- rdb-same
               wb_tail   <= wb_tail + 1;
            end if;
            if (wb_fin_w = '1') then wb_head <= wb_head + 1; end if;
            if (wb_store = '1' and wb_cnt /= 0 and wb_same_in = '0') then
               wb_page_burst <= '1';
            elsif (wb_fin_w = '1' and not has_next) then
               wb_page_burst <= '0';
            end if;
            if (wb_store = '1' and mem_in_addressData(31 downto 29) = "101") then
               wb_uncached_burst <= '1';
            elsif (wb_fin_w = '1' and not has_next) then
               wb_uncached_burst <= '0';
            end if;
            enqueue_mmio := writeFifo_Wr = '1' and mem_in_addressData(28 downto 0) >= 16#800000#;
            dequeue_mmio := writeFifo_Rd = '1' and unsigned(writeFifo_Dout(60 downto 32)) >= 16#800000#;
            if (enqueue_mmio and not dequeue_mmio) then
               wb_nonram_writes <= wb_nonram_writes + 1;
            elsif (dequeue_mmio and not enqueue_mmio) then
               wb_nonram_writes <= wb_nonram_writes - 1;
            end if;
            if (refgo) then
               wb_busy <= '1'; wb_isref <= '1'; wb_left <= to_unsigned(8, 4); wb_refp <= '0'; wb_open <= '0'; wb_afterref <= '1';
            elsif (free and has_next and (cont or need_ok) and pauseNext = '0' and
                   not (dmaRequest = '1' and wb_slot = '1' and (dmaListPayload = '0' or wb_slot2 = '1') and
                        not (mem_request = '1' and wb_req_rnw = '1'))) then -- store-slot
               wb_slot <= '1'; wb_slot2 <= wb_slot;
               wb_busy <= '1'; wb_isref <= '0'; wb_open <= '1'; wb_afterref <= '0';
               if (cont) then wb_left <= to_unsigned(2, 4); else wb_left <= to_unsigned(4, 4); end if;
               if ((gapcnt /= 0 or pauseNext = '1') and dmaListMode = '1' and dmaListPayload = '0' and not cont) then wb_left <= to_unsigned(6, 4); end if; -- wb-gap
            end if;
            if (pauseNext = '1') then wb_slot <= '0'; wb_slot2 <= '0'; end if; -- store-slot: the DMA took RAM
            if (pauseNext = '1') then gapcnt <= 31; elsif (gapcnt /= 0) then gapcnt <= gapcnt - 1; end if; -- wb-gap
            if (wb_full_now = '1') then
               wb_stl  <= '1';
               wb_hold <= '1';
            elsif (wb_stl = '1') then
               if (wb_hold = '1') then wb_hold <= '0'; else wb_stl <= '0'; end if;
            end if;
         end if;
         if (reset = '1') then
            wb_head <= (others => '0'); wb_tail <= (others => '0'); wb_busy <= '0'; wb_refp <= '0';
            wb_open <= '0'; wb_hold <= '0'; wb_stl <= '0';
            wb_page_burst <= '0'; wb_uncached_burst <= '0'; wb_nonram_writes <= (others => '0');
            gapcnt <= 0; -- wb-gap
            rs_hold <= '0'; -- rdb-same
         end if;
      end if;
   end process;

   -- ram-face: a read parked in WAITFORRAMREAD was sent on the parking edge (early send);
   -- any other scalar RAM read starts its release time when ram_ena is seen.
   face_early_now <= '1' when (state = WAITFORRAMREAD and face_pend = '0') else '0';
   face_win_now   <= '1' when (ram_ena = '1' and ram_rnw = '1' and ram_cache = '0' and state /= WAITFORRAMREAD) else '0';
   face_done      <= '1' when (face_pend = '1' and face_rel = 1 and (face_got = '1' or ram_done = '1')) else '0';
   ram_done_ps1   <= face_done when (face_pend = '1') else ram_done;

   process (clk1x)
   begin
      if rising_edge(clk1x) then
         if (face_early_now = '1' or face_win_now = '1') then
            face_pend <= '1';
            face_got  <= '0';
            if (face_early_now = '1') then face_rel <= to_unsigned(4, 3); else face_rel <= to_unsigned(3, 3); end if;
         else
            if (face_rel > 1) then face_rel <= face_rel - 1; end if;
            if (face_pend = '1' and ram_done = '1') then face_got <= '1'; end if;
            if (face_done = '1') then
               face_pend <= '0';
               face_got  <= '0';
               face_rel  <= (others => '0');
            end if;
         end if;
         if (reset = '1') then
            face_pend <= '0';
            face_got  <= '0';
            face_rel  <= (others => '0');
         end if;
      end if;
   end process;

   -- bios-data-wait + ext-step: one later-byte step for BIOS data reads (read in IDLE) and EXT_READ (only while
   -- the main state is BUSREADEXTERNAL): RDelay + max(RecP ? COM0 : 0, PStrobe ? COM3 : 0) + (Float ? COM2) + c,
   -- c = 2 (no RecP) or 1 + Float + (COM0 = 0); EXT_READ's wait is the step minus 2 (READ_NEXT / READ).
   process (ext_state, ext_select_spu_saved, ext_memctrl_RDelay, ext_memctrl_RecP, ext_memctrl_PStrobe, ext_memctrl_Float,
            bios_memctrl, com0_delay, com2_delay, com3_delay)
      variable a, b, f, c, rd, s : unsigned(5 downto 0);
      variable rec, ps, fl    : std_logic;
   begin
      rd := (others => '0');
      if (ext_state = EXT_READ) then
         rd(3 downto 0) := ext_memctrl_RDelay; rec := ext_memctrl_RecP; ps := ext_memctrl_PStrobe; fl := ext_memctrl_Float;
      else
         rd(3 downto 0) := bios_memctrl(7 downto 4); rec := bios_memctrl(8); ps := bios_memctrl(11); fl := bios_memctrl(10);
      end if;
      a := (others => '0'); b := (others => '0'); f := (others => '0');
      if (rec = '1') then a(3 downto 0) := com0_delay; end if;
      if (ps = '1' and (com3_delay > rd(3 downto 0) or
                        (ext_state = EXT_READ and ext_select_spu_saved = '1'))) then b(3 downto 0) := com3_delay; end if;
      if (b > a) then a := b; end if;
      if (fl = '1') then f(3 downto 0) := com2_delay; end if;
      c := to_unsigned(2, 6);
      if (rec = '1') then
         if (fl = '0' and com0_delay /= 0) then c := to_unsigned(1, 6);
         elsif (fl = '1' and com0_delay = 0) then c := to_unsigned(3, 6); end if;
      end if;
      s := rd + a + f + c;
      bios_step <= to_integer(s - 1);   -- area061-mm-biosreload: step - 1 (step >= 1)
      ext_step  <= to_integer(s - 2);   -- s >= 2 always (c >= 1, and c = 1 only with RecP and COM0 >= 1)
   end process;
   lc_hold <= '1' when (writeFifo_Empty = '1' and mem_request = '1' and mem_isData = '1' and mem_rnw = '1' and memChain = '0' and
                        (mem_addressData(28 downto 0) < 16#800000# or ld_afterio = '1') and
                        ((ld_slow = '0' and ld_gap < 7) or (ld_slow = '1' and ld_gap < 8))) else '0'; -- ld-chain
   ld_hold <= '1' when (writeFifo_Empty = '1' and mem_request = '1' and mem_isData = '1' and mem_rnw = '1' and mem_addressData(28 downto 0) < 16#800000# and ((ld_gap < 8 and ld_rdy < 6) or (ld_gap = 7 and ld_rdy = 15 and lc_waited = '0'))) else '0'; -- ld-ready, ld-chain
   -- dma-gpu-prio: no access in progress; queued CPU writes may still wait in the write fifo
   isBusFree <= '1' when (state = IDLE and readram = '0' and writeram = '0') else '0';
   -- CHCR is captured by the DMA registers without using the SDRAM bus.
   isIdle <= '1' when ((state = IDLE or (dmaEmptyGpuResume = '1' and bus_stall = '0' and
                        (state = BUSREADREQUEST or state = BUSREAD) and
                        addressData_buf(28 downto 2) = 16#07E0042A#)) and readram = '0' and writeram = '0' and writeFifo_busy = '0' and (mem_save_request = '0' or rd_hold = '1') -- rd-slot: a held read lets the DMA in
                       and dmaio_seen = '0' and dmaio_gate = 0
                       and not (dmaRequest = '1' and ((wb_busy = '1' and wb_isref = '0') or
                                (wb_cnt /= 0 and (wb_slot = '0' or (dmaListPayload = '1' and wb_slot2 = '0')))))) else '0'; -- dma-io-tail, store-slot: only while the DMA asks

   process (state, addressData_buf, writeMask_buf, dataWrite_buf)
      variable address  : unsigned(28 downto 0);
      variable io       : boolean;                 -- mm-room: 1F801xxx
      variable sub      : unsigned(7 downto 0);    -- mm-room: address(11 downto 4)
      variable enableRead  : std_logic;
      variable enableWrite : std_logic;
   begin
   
      address := addressData_buf(28 downto 0);
      io  := address(28 downto 12) = 16#1F801#;   -- mm-room: the ranges are aligned slices
      sub := address(11 downto 4);
   
      enableRead  := '0';
      enableWrite := '0';
      if (state = BUSREADREQUEST and io_gap = 0) then -- io-b2b
         enableRead := '1';
      end if;
      if (state = BUSWRITE) then 
         enableWrite := '1';
      end if;
      
      -- memc
      bus_memc_read      <= '0';
      bus_memc_write     <= '0';
      bus_memc_addr      <= address(5 downto 0);
      bus_memc_dataWrite <= dataWrite_buf;
      if (io and sub(7 downto 2) = "000000") then   -- mm-room: 1F801000-1F801040
         bus_memc_read  <= enableRead;
         bus_memc_write <= enableWrite;
      end if;
      
      -- pad
      bus_pad_read      <= '0';
      bus_pad_write     <= '0';
      bus_pad_addr      <= address(3 downto 0);
      bus_pad_dataWrite <= dataWrite_buf;
      bus_pad_writeMask <= writeMask_buf;
      if (io and sub = x"04") then   -- mm-room: 1F801040-1F801050
         bus_pad_read  <= enableRead;
         bus_pad_write <= enableWrite;
      end if;
      
      -- sio
      bus_sio_read      <= '0';
      bus_sio_write     <= '0';
      bus_sio_addr      <= address(3 downto 0);
      bus_sio_dataWrite <= dataWrite_buf;
      bus_sio_writeMask <= writeMask_buf;
      if (io and sub = x"05") then   -- mm-room: 1F801050-1F801060
         bus_sio_read  <= enableRead;
         bus_sio_write <= enableWrite;
      end if;
      
      -- memc2
      bus_memc2_read      <= '0';
      bus_memc2_write     <= '0';
      bus_memc2_addr      <= address(3 downto 0);
      bus_memc2_dataWrite <= dataWrite_buf;
      if (io and sub = x"06") then   -- mm-room: 1F801060-1F801070
         bus_memc2_read  <= enableRead;
         bus_memc2_write <= enableWrite;
      end if;
      
      -- irq
      bus_irq_read      <= '0';
      bus_irq_write     <= '0';
      bus_irq_addr      <= address(3 downto 0);
      bus_irq_dataWrite <= dataWrite_buf;
      if (io and sub = x"07") then   -- mm-room: 1F801070-1F801080
         bus_irq_read  <= enableRead;
         bus_irq_write <= enableWrite;
      end if;
      
      -- dma
      bus_dma_read      <= '0';
      bus_dma_write     <= '0';
      bus_dma_addr      <= address(6 downto 0);
      bus_dma_dataWrite <= dataWrite_buf;
      if (io and sub(7 downto 3) = "00001") then   -- mm-room: 1F801080-1F801100
         bus_dma_read  <= enableRead;
         bus_dma_write <= enableWrite;
      end if;
      
      -- timer
      bus_tmr_read      <= '0';
      bus_tmr_write     <= '0';
      bus_tmr_addr      <= address(5 downto 0);
      bus_tmr_dataWrite <= dataWrite_buf;
      if (io and sub(7 downto 2) = "000100") then   -- mm-room: 1F801100-1F801140
         bus_tmr_read  <= enableRead;
         bus_tmr_write <= enableWrite;
      end if;
      
      -- gpu
      bus_gpu_read      <= '0';
      bus_gpu_write     <= '0';
      bus_gpu_addr      <= address(3 downto 0);
      bus_gpu_dataWrite <= dataWrite_buf;
      if (io and sub = x"81") then   -- mm-room: 1F801810-1F801820
         bus_gpu_read  <= enableRead;
         bus_gpu_write <= enableWrite;
      end if;
      
      -- mdec
      bus_mdec_read      <= '0';
      bus_mdec_write     <= '0';
      bus_mdec_addr      <= address(3 downto 0);
      bus_mdec_dataWrite <= dataWrite_buf;
      if (io and sub = x"82") then   -- mm-room: 1F801820-1F801830
         bus_mdec_read  <= enableRead;
         bus_mdec_write <= enableWrite;
      end if;

   end process;
   
   bus_stall         <= bus_gpu_stall;
   
   dataFromBusses    <= bus_memc_dataRead or bus_pad_dataRead or bus_sio_dataRead or bus_memc2_dataRead or bus_irq_dataRead or 
                        bus_dma_dataRead or bus_tmr_dataRead or bus_gpu_dataRead or bus_mdec_dataRead;
   
   data_ram          <= ram_dataRead;
  
   data_ram_rotate   <= data_ram                            when ram_rotate_bits(1 downto 0) = "00" else
                        x"00" & data_ram(31 downto 8)       when ram_rotate_bits(1 downto 0) = "01" else
                        x"0000" & data_ram(31 downto 16)    when ram_rotate_bits(1 downto 0) = "10" else
                        x"000000" & data_ram(31 downto 24);
      
   mem_dataRead      <= data_ram_rotate when (readram = '1' and ram_done_ps1 = '1') else
                        ext_data_new    when (ext_done = '1') else
                        mem_dataRead_buf;
                        
   mem_done          <= '1'            when (readram = '1'  and ram_done_ps1 = '1') else 
                        '1'            when (ext_done = '1') else 
                        mem_done_buf;
   
   
   -- write fifo
   -- memorymux-fifo-ram: block RAM storage, MLAB FIFO timing (after MiSTer, GPL-2.0).
   iwritefifo: entity mem.psx_wfifo_m10k
   generic map
   (
      SIZE              => 8,
      DATAWIDTH         => 70,
      NEARFULLDISTANCE  => 4,
      NEAREMPTYDISTANCE => 2,
      READ_MODE         => "MID1X"
   )
   port map
   ( 
      clk         => clk1x,
      clk2x       => clk2x,
      reset       => reset,
                  
      Din         => writeFifo_Din,     
      Wr          => writeFifo_Wr,      
      Full        => open,                -- NearFull will stall cpu to have full 4 element size
      NearFull    => writeFifo_NearFull,
            
      Dout        => writeFifo_Dout,     
      Rd          => writeFifo_Rd,   
      Empty       => writeFifo_Empty,
      NearEmpty   => open
   );
   
   writeFifo_Din <= mem_in_writeMask & std_logic_vector(mem_in_reqsize) & std_logic_vector(mem_in_addressData) & mem_in_dataWrite;
   writeFifo_Wr  <= '1' when (ce = '1' and mem_in_request = '1' and mem_in_rnw = '0' and (pauseNext = '1' or state /= IDLE or writeFifo_busy = '1' or ((readram = '1' or writeram = '1') and ram_done_ps1 = '0'))) else '0';
   
   writeFifo_Rd  <= '1' when (ce = '1' and pauseNext = '0' and state = IDLE and wb_posted_io_take = '0' and wb_posted_ram_take = '0' and writeFifo_Empty = '0' and ((readram = '0' and writeram = '0') or ram_done_ps1 = '1')) else '0';
   
   mem_fifofull  <= writeFifo_NearFull or wb_full; -- ram-face store model
   rs_hit        <= '1' when (wb_req_ram = '1' and wb_req_rnw = '1' and wb_rdblock = '1' and (mem_save_request = '1' or mem_in_request = '1')) else '0'; -- rdb-same: the old rd-block condition
   rdWaitWb      <= '1' when (rs_hit = '1' or rs_hold = '1') else '0'; -- rd-block, rdb-same
   rs_word_in    <= '1' when (wb_same_in = '1' and mem_in_addressData(9 downto 2) = wb_lastlo) else '0'; -- rdb-same lean: wb_same_in is the page compare
   
   -- input muxing with buffer and writefifo
   -- A posted RAM read uses the saved CPU address even with the write FIFO
   -- at the front. All other SDRAM requests keep the normal request address.
   ram_access_address <= mem_save_addressData when wb_posted_ram_take = '1' else mem_addressData;
   ram_main_address <= "00" & (std_logic_vector(ram_access_address(22 downto 21)) and (save_mode & save_mode)) &
                       std_logic_vector(ram_access_address(20 downto 2)) & "00";
   -- BIOS requests are reads and cannot come from the store FIFO.
   ram_bios_address <= "01" & "00" & region & std_logic_vector(wb_ra(18 downto 2)) & "00";
   bios_read_size <= mem_save_reqsize when mem_save_request = '1' else mem_in_reqsize;
   bios_patch_target <= "01" when wb_ra(18 downto 2) = 16#1BC3# else
                        "10" when wb_ra(18 downto 2) = 16#1BC5# else
                        "00";
   ram_access_rotate <= std_logic_vector(ram_access_address(1 downto 0));

   mem_request      <= mem_in_request or mem_save_request;
   mem_rnw          <= '0'                                    when writeFifo_Empty = '0' else '1'                   when mem_save_request = '1' else mem_in_rnw         ;
   mem_isData       <= '1'                                    when writeFifo_Empty = '0' else mem_save_isData       when mem_save_request = '1' else mem_in_isData      ;
   mem_isCache      <= '0'                                    when writeFifo_Empty = '0' else mem_save_isCache      when mem_save_request = '1' else mem_in_isCache     ;
   mem_oldtagvalids <= "0000"                                 when writeFifo_Empty = '0' else mem_save_oldtagvalids when mem_save_request = '1' else mem_in_oldtagvalids; 
   -- mem-one-address: one request address (the CPU sends the fetch or the data address on mem_in_addressData)
   mem_addressData  <= unsigned(writeFifo_Dout(63 downto 32)) when writeFifo_Empty = '0' else mem_save_addressData  when mem_save_request = '1' else mem_in_addressData ;
   mem_reqsize      <= mem_save_reqsize when mem_save_request = '1' else mem_in_reqsize;   -- mm-room: the FIFO arm is never read
   mem_lrMask       <= "1111" when writeFifo_Empty = '0' else mem_save_lrMask when mem_save_request = '1' else mem_in_lrMask; -- lwlr-bytes
   mem_writeMask    <= writeFifo_Dout(69 downto 66)           when writeFifo_Empty = '0' else mem_in_writeMask; -- mem-save-reads
   mem_dataWrite    <= writeFifo_Dout(31 downto  0)           when writeFifo_Empty = '0' else mem_in_dataWrite; -- mem-save-reads
  
   process (clk1x)
      variable biosFirstWait : integer range 0 to 44;
      variable busReadShift : unsigned(1 downto 0);
   begin
      if rising_edge(clk1x) then
      
         ram_ena              <= '0';
         mem_done_buf         <= '0';
         reset_exe            <= '0';
         
         if (ram_done_ps1 = '1') then
            readram  <= '0';
            writeram <= '0';
         end if;
      
         if (ldNew = '1') then ld_rdy <= 0; elsif (ld_rdy < 15) then ld_rdy <= ld_rdy + 1; end if; -- ld-ready
         if (useStall = '1') then ld_us <= '1'; elsif (ld_gap = 0) then ld_us <= '0'; end if; -- ld-use
         if (lc_hold = '1' and (lc_waited = '1' or (ld_gap < 7 and ld_hold = '0') or (ld_slow = '1' and ld_gap = 7 and ld_rdy = 15 and ld_us = '1') or (ld_slow = '1' and ld_gap = 7 and ld_rdy = 15 and memChain2 = '1'))) then lc_waited <= '1'; else lc_waited <= '0'; end if; -- ld-chain, ld-use, ld-nop
         if (bios_recovery > 0) then bios_recovery <= bios_recovery - 1; end if;
         if (bios_idle_clocks < 15) then bios_idle_clocks <= bios_idle_clocks + 1; end if;
         if (ld_gap < 15) then ld_gap <= ld_gap + 1; end if; -- ld-ready
      
         if (reset = '1') then

            state            <= IDLE;
            region           <= region_in;
            mem_save_request <= '0';
            writeFifo_busy   <= '0';
            ram_page_open    <= '0';
            store_row_misses <= (others => '0'); -- store-row-timing
            ext_lastactive   <= '0';
            dmaio_seen       <= '0'; -- dma-io-tail
            dmaio_gate       <= 0;
            bios_data_access <= '0';
            bios_recovery    <= 0;
            bios_idle_clocks <= 15;
            fast_bios        <= '1';  -- PSXEarly --fast-bios

         elsif (ce = '1') then
         
            if (io_gap /= 0) then io_gap <= io_gap - 1; end if; -- io-b2b
            if (mem_in_request = '1' and mem_in_rnw = '1') then
               mem_save_request      <= '1';
               mem_save_isData       <= mem_in_isData;
               mem_save_isCache      <= mem_in_isCache;     
               mem_save_oldtagvalids <= mem_in_oldtagvalids;     
               mem_save_addressData  <= mem_in_addressData; 
               mem_save_reqsize      <= mem_in_reqsize;     
               mem_save_lrMask       <= mem_in_lrMask; -- lwlr-bytes
            end if;
            
            -- dma-io-tail
            dmaio_req_1 <= dmaRequest;
            if (dmaio_gate > 0) then
               dmaio_gate <= dmaio_gate - 1;
            end if;
            if (dmaRequest = '1' and dmaio_req_1 = '0' and dmaResume = '0' and (state = BUSREADREQUEST or state = BUSREAD or state = BUSREADEXTERNAL) and addressData_buf(12 downto 7) /= "100001") then
               dmaio_seen <= '1';
            elsif (dmaio_seen = '1' and state = IDLE) then
               dmaio_seen <= '0';
               dmaio_gate <= 6;
            end if;

            writeFifo_Wr_1 <= writeFifo_Wr;
            if (writeFifo_Wr = '1') then
               writeFifo_busy <= '1';
            elsif (writeFifo_Wr_1 = '0' and writeFifo_Empty = '1') then
               writeFifo_busy <= '0';
            end if;
          
            case (state) is
               when IDLE =>

                  addressData_buf <= mem_addressData;
                  dataWrite_buf   <= mem_dataWrite;
                  reqsize_buf     <= mem_reqsize;
                  ext_data_access <= mem_isData;
                  ext_chain       <= anyChain; -- ext-b2b
                  ext_chain2      <= anyChain2; -- ext-g1
                  lrMask_buf      <= mem_lrMask; -- lwlr-bytes
                  writeMask_buf   <= mem_writeMask;
                  
                  -- A previously saved internal I/O read uses the virtual
                  -- page-turnaround window even while RAM stores are posted.
                  if (wb_posted_io_take = '1') then
                     addressData_buf <= mem_save_addressData;
                     reqsize_buf     <= mem_save_reqsize;
                     lrMask_buf      <= mem_save_lrMask;
                     mem_save_request <= '0';
                     ram_page_open  <= '0';
                     bios_page_open <= '0';
                     ext_lastactive <= '0';
                     waitcnt <= 0;
                     state <= BUSREADREQUEST;
                  elsif (wb_posted_ram_take = '1') then
                     mem_save_request <= '0';
                     ext_lastactive <= '0';
                     ram_page_open <= '0';
                     bios_page_open <= '0';
                     ram_cache <= '0';
                     ram_rnw <= '1';
                     ram_Adr <= ram_main_address;
                     ram_rotate_bits <= ram_access_rotate;
                     ram_ena <= '1';
                     ld_gap <= 0;
                     if (TURBO = '1' or ld_gap < 7) then   -- area061-mm-deadwait
                        ld_slow <= '0'; -- ld-chain
                        if (io_gap /= 0) then ld_afterio <= '1'; else ld_afterio <= '0'; end if; -- ld-chain
                        state <= IDLE;
                        readram <= '1';
                     else
                        ld_slow <= '1'; -- ld-chain
                        if (io_gap /= 0) then ld_afterio <= '1'; else ld_afterio <= '0'; end if; -- ld-chain
                        state <= WAITFORRAMREAD;
                        waitcnt <= 0;
                     end if;
                  elsif (pauseNext = '0' and ld_hold = '0' and lc_hold = '0' and ((readram = '0' and writeram = '0') or ram_done_ps1 = '1') and ((mem_request = '1' and wb_take = '1') or writeFifo_Empty = '0')) then -- ram-face store model
                  
                     if (mem_request = '1' and wb_take = '1') then -- ram-face store model
                        mem_save_request <= '0';
                     end if;
                  
                     readram  <= '0';
                     writeram <= '0';
                     
                     ram_page_open  <= '0';
                     bios_page_open <= '0';
                  
                     if (mem_isData = '0') then
               
                        if (mem_addressData(28 downto 0) < 16#800000#) then -- RAM
                           if (mem_addressData(22 downto 16) /= "0000000") then fast_bios <= '0'; end if;  -- PSXEarly --fast-bios: the shell runs
                           ram_ena     <= '1';
                           ram_cache   <= mem_isCache;
                           ram_rnw     <= '1';
                           ram_Adr     <= ram_main_address;   -- save-mode-clk1x
                           state       <= IDLE;
                           readram     <= '1';
                           ram_rotate_bits <= "00";
                           if (mem_isCache = '0') then
                              if (TURBO = '0') then
                                 state   <= WAITFORRAMREAD;
                                 waitcnt <= 0;
                                 ram_ena <= '1'; -- ram-face: early send
                                 readram <= '0';
                              end if;
                           end if;
                           
                           case (mem_addressData(3 downto 2)) is
                              when "00" => mem_tagvalids <= "1111";
                              when "01" => mem_tagvalids <= "1110";
                              when "10" => mem_tagvalids <= "1100";
                              when "11" => mem_tagvalids <= "1000";
                              when others => null;
                           end case;
                           
                        elsif (wb_ra(28 downto 0) >= 16#1FC00000# and wb_ra(28 downto 0) < 16#1FC80000#) then -- BIOS
                           ram_ena         <= '1';
                           ram_cache       <= '0';
                           ram_rnw         <= '1';
                           ram_Adr         <= ram_bios_address;
                           state           <= READBIOS;
                           bios_patch_buf  <= bios_patch_target;
                           ram_rotate_bits <= "00";
                           if (bios_page_open = '1') then
                              waitcnt        <= 25;
                           else
                              waitcnt        <= 26;
                              bios_page_open <= '1';
                           end if;
                           
                           mem_tagvalids <= mem_oldtagvalids;
                           case (mem_addressData(3 downto 2)) is
                              when "00" => mem_tagvalids(0) <= '1';
                              when "01" => mem_tagvalids(1) <= '1';
                              when "10" => mem_tagvalids(2) <= '1';
                              when "11" => mem_tagvalids(3) <= '1';
                              when others => null;
                           end case;
                        elsif (mem_addressData(28 downto 23) = "111110") then -- EXP1 0x1F000000-0x1F7FFFFF (save states)
                           ext_select_spu  <= '0';
                           ext_select_cd   <= '0';
                           ext_select_ex1  <= '1';
                           ext_select_ex2  <= '0';
                           ext_select_ex3  <= '0';
                           addressData_buf(12 downto 0) <= mem_addressData(12 downto 0);
                           reqsize_buf     <= "10";
                           lrMask_buf      <= "1111"; -- lwlr-bytes: fetch
                           mem_tagvalids   <= mem_oldtagvalids;
                           state           <= BUSREADEXTERNAL;
                        else
                           report "should never happen" severity failure; 
                        end if;
            
                     else
                     
                        if (mem_addressData(28 downto 0) < 16#800000#) then -- RAM
                           ext_lastactive  <= '0';
                           ram_cache       <= '0';
                           ram_rnw         <= mem_rnw;
                           ram_Adr         <= ram_main_address;   -- save-mode-clk1x
                           ram_rotate_bits <= ram_access_rotate;
                           if (mem_rnw = '1') then
                              ld_gap        <= 0; -- ld-ready
                              if (TURBO = '1' or ld_gap < 7 or lc_waited = '1') then   -- area061-mm-deadwait, ld-chain
                                 ld_slow <= '0'; -- ld-chain
                                 if (io_gap /= 0) then ld_afterio <= '1'; else ld_afterio <= '0'; end if; -- ld-chain
                                 state   <= IDLE;
                                 ram_ena <= '1';
                                 readram <= '1';
                              else
                                 ld_slow <= '1'; -- ld-chain
                                 if (io_gap /= 0) then ld_afterio <= '1'; else ld_afterio <= '0'; end if; -- ld-chain
                                 state   <= WAITFORRAMREAD;
                                 waitcnt <= 0;
                                 ram_ena <= '1'; -- ram-face: early send
                              end if;
                           else
                              ram_page_open <= '1';
                              ram_page_addr <= mem_addressData(22 downto 10);
                              -- ram-face store model: every RAM write goes out from IDLE
                              state    <= IDLE;
                              ram_ena  <= '1';
                              writeram <= '1';
                           end if;
                           ram_be        <= mem_writeMask;
                        elsif (mem_rnw = '1' and wb_ra(28 downto 0) >= 16#1FC00000# and wb_ra(28 downto 0) < 16#1FC80000#) then -- BIOS
                           ram_ena         <= '1';
                           ram_cache       <= '0';
                           ram_rnw         <= '1';
                           ram_Adr         <= ram_bios_address;
                           ram_rotate_bits <= std_logic_vector(wb_ra(1 downto 0));
                           state           <= READBIOS;
                           bios_patch_buf  <= bios_patch_target;
                           -- The SDRAM path covers the first two read-delay clocks.
                           -- Charge any remaining first-strobe wait as well as the later strobes.
                           bios_data_access <= '1';
                           biosFirstWait := bios_first_wait; -- bios-fw-comb
                           case (bios_read_size) is
                              when "00" => waitcnt <= biosFirstWait; biosK <= 0;   -- area061-mm-biosreload
                              when "01" => waitcnt <= biosFirstWait; if (bios_memctrl(12) = '1') then biosK <= 0; else biosK <= 1; end if;
                              when "10" => waitcnt <= biosFirstWait; if (bios_memctrl(12) = '1') then biosK <= 1; else biosK <= 3; end if;
                              when others => null;
                           end case;
                        else
                           ext_select_spu <= '0';
                           ext_select_cd  <= '0';
                           ext_select_ex1 <= '0';
                           ext_select_ex2 <= '0';
                           ext_select_ex3 <= '0';
                           if (mem_addressData(28 downto 0) >= 16#1F801800# and mem_addressData(28 downto 0) < 16#1F801810#) then
                              ext_select_cd <= '1';
                              if (mem_rnw = '1') then
                                 state    <= BUSREADEXTERNAL;
                              else
                                 state    <= BUSWRITEEXTERNAL;
                              end if;
                           elsif (mem_addressData(28 downto 0) >= 16#1F801C00# and mem_addressData(28 downto 0) < 16#1F802000#) then
                              ext_select_spu <= '1';
                              if (mem_rnw = '1') then
                                 state    <= BUSREADEXTERNAL;
                              else
                                 state    <= BUSWRITEEXTERNAL;
                              end if;
                           elsif (mem_addressData(28 downto 0) >= 16#1F000000# and mem_addressData(28 downto 0) < 16#1F800000#) then
                              ext_select_ex1 <= '1';
                              if (mem_rnw = '1') then
                                 state    <= BUSREADEXTERNAL;
                              else
                                 state    <= BUSWRITEEXTERNAL;
                              end if;                 
                           elsif (mem_addressData(28 downto 0) >= 16#1F802000# and mem_addressData(28 downto 0) < 16#1F804000#) then
                              ext_select_ex2 <= '1';
                              if (mem_rnw = '1') then
                                 state    <= BUSREADEXTERNAL;
                              else
                                 state    <= BUSWRITEEXTERNAL;
                              end if;                           
                           elsif (mem_addressData(28 downto 0) = 16#1FA00000#) then
                              ext_select_ex3 <= '1';
                              if (mem_rnw = '1') then
                                 state    <= BUSREADEXTERNAL;
                              else
                                 state    <= BUSWRITEEXTERNAL;
                              end if;
                           else  
                              ext_lastactive <= '0';
                              if (mem_rnw = '0') then
                                 state   <= BUSWRITE;
                              else
                                 state   <= BUSREADREQUEST;
                                 waitcnt <= 0;
                              end if;
                           end if;
                        end if;
            
                     end if;
                     
                  end if;        

               when WAITFORRAMREAD =>   -- area061-mm-deadwait: waitcnt is always 0 here
                  state   <= IDLE;
                  -- ram-face: sent on the parking edge already
                  readram <= '1';
                  
               when READBIOS =>
                  if (ram_done_ps1 = '1') then
                     if PATCHSERIAL = '1' and bios_patch_buf = "01" then
                        mem_dataRead_buf <= x"24010001";
                     elsif PATCHSERIAL = '1' and bios_patch_buf = "10" then
                        mem_dataRead_buf <= x"AF81A9C0";
                     else
                        mem_dataRead_buf <= data_ram_rotate;
                     end if;
                        
                     state    <= WAITING;
                  end if;
                  
               when BUSWRITE => 
                  -- gpu-font-backpressure: retain the request until accepted.
                  if (bus_stall = '0') then state <= IDLE; end if;               
                  
               when BUSWRITEEXTERNAL => 
                  if (ext_state = EXT_IDLE) then
                     state          <= IDLE;
                  end if;
                  
               when BUSREADEXTERNAL => 
                  if (ext_done = '1') then
                     state          <= IDLE;
                     ext_lastactive <= '1';
                  end if;
                  
               when BUSREADREQUEST =>
                  if (io_gap = 0) then state <= BUSREAD; end if; -- io-b2b
                  rotate32       <= '0';
                  rotate16       <= '0';
                  if (bus_memc_read  = '1') then rotate32 <= '1'; end if;
                  if (bus_pad_read   = '1') then rotate16 <= '1'; end if;
                  if (bus_sio_read   = '1') then rotate16 <= '1'; end if;
                  if (bus_memc2_read = '1') then rotate32 <= '1'; end if;
                  if (bus_dma_read   = '1') then rotate32 <= '1'; end if;
                  if (bus_tmr_read   = '1') then rotate32 <= '1'; end if;
                  if (bus_irq_read   = '1') then rotate32 <= '1'; end if;
                  if (bus_gpu_read   = '1') then rotate32 <= '1'; end if;
                  if (bus_mdec_read  = '1') then rotate32 <= '1'; end if;
                  
               when BUSREAD =>
                  if (bus_stall = '0') then
                     -- Select the byte count before the shared data shifter.
                     busReadShift := "00";
                     if (rotate32 = '1') then
                        busReadShift := addressData_buf(1 downto 0);
                     elsif (rotate16 = '1' and addressData_buf(0) = '1') then
                        busReadShift := "01";
                     end if;
                        case (busReadShift) is
                           when "00" => mem_dataRead_buf <= dataFromBusses;
                           when "01" => mem_dataRead_buf <= x"00" & dataFromBusses(31 downto 8);
                           when "10" => mem_dataRead_buf <= x"0000" & dataFromBusses(31 downto 16);
                           when "11" => mem_dataRead_buf <= x"000000" & dataFromBusses(31 downto 24);
                           when others => null;
                        end case;
                     mem_done_buf <= '1';
                     io_gap       <= 4; -- io-b2b
                     state        <= IDLE;
                  end if;
                  
               when WAITING =>
                  if (waitcnt > 0 and (fastboot = '0' or fast_bios = '0')) then  -- PSXEarly --fast-bios
                     waitcnt <= waitcnt - 1;
                  elsif (biosK > 0 and (fastboot = '0' or fast_bios = '0')) then   -- area061-mm-biosreload: next strobe
                     waitcnt <= bios_step;
                     biosK   <= biosK - 1;
                  else
                     biosK   <= 0;
                     if (bios_data_access = '1') then
                        bios_data_access <= '0';
                        bios_idle_clocks <= 0;
                        if (bios_memctrl(8) = '1') then
                           biosFirstWait := to_integer(com0_delay);
                           if (bios_memctrl(10) = '1') then
                              biosFirstWait := biosFirstWait + to_integer(com2_delay);
                           end if;
                           if (biosFirstWait > 4) then
                              bios_recovery <= biosFirstWait - 4;
                           end if;
                        end if;
                     end if;
                     mem_done_buf <= '1';
                     state        <= IDLE;
                  end if;
                  
               when others => null;
            
            end case;
            
         else
         
            case (state) is
               when IDLE =>
                  if (SS_wren_SDRam = '1') then
                     ram_ena       <= '1';
                     ram_cache     <= '0';
                     ram_rnw       <= '0';
                     ram_Adr       <= "00" & "00" & std_logic_vector(SS_Adr(18 downto 0)) & "00";
                     ram_be        <= "1111";
                  end if;
                  if (SS_rden_SDRam = '1') then
                     ram_ena       <= '1';
                     ram_cache     <= '0';
                     ram_rnw       <= '1';
                     ram_Adr       <= "00" & "00" & std_logic_vector(SS_Adr(18 downto 0)) & "00";
                  end if;
            
               when others => null;
            end case;

         end if;
      end if;
   end process;
   
--##############################################################
--############################### external busses
--##############################################################
   
   
   ext_memctrl <= spu_memctrl when (ext_select_spu = '1') else
                  cd_memctrl  when (ext_select_cd  = '1') else
                  ('1' & ex1_memctrl(12 downto 0)) when
                     (ext_select_ex1 = '1' and state = BUSREADEXTERNAL and save_exp1_active = '0') else
                  ("10" & ex1_memctrl(11 downto 0)) when (ext_select_ex1 = '1') else
                  ex2_memctrl when (ext_select_ex2 = '1') else
                  ex3_memctrl when (ext_select_ex3 = '1') else
                  (others => '0');
   
   
   bus_spu_addr      <= ext_bus_addr(9 downto 0);
   bus_spu_write     <= '1' when (ext_write_ena = '1' and ext_select_spu_saved = '1') else '0';
   bus_spu_read      <= '1' when (ext_state = EXT_READ_NEXT and ext_select_spu_saved = '1') else '0';
   bus_spu_dataWrite <= ext_dataWrite;
   
   bus_cd_addr       <= ext_bus_addr(3 downto 0);
   bus_cd_write      <= '1' when (ext_write_ena = '1' and ext_select_cd_saved = '1') else '0';
   bus_cd_read       <= '1' when (ext_state = EXT_READ_NEXT and ext_select_cd_saved = '1') else '0';
   bus_cd_dataWrite  <= ext_dataWrite(7 downto 0);
   
   bus_exp2_addr      <= ext_bus_addr;
   bus_exp2_write     <= '1' when (ext_write_ena = '1' and ext_select_ex2_saved = '1') else '0';
   bus_exp2_read      <= '1' when (ext_state = EXT_READ_NEXT and ext_select_ex2_saved = '1') else '0';
   bus_exp2_dataWrite <= ext_dataWrite(7 downto 0);
   
   -- busses EXP1+3 are stubs that are working in general, but there is nothing connected to them, so unused parts are not implemented
   bus_exp1_read     <= '1' when (ext_state = EXT_READ_NEXT and ext_select_ex1_saved = '1') else '0';
   bus_exp1_addr      <= ext_bus_addr;
   bus_exp1_write     <= '1' when (ext_write_ena = '1' and ext_select_ex1_saved = '1') else '0';
   bus_exp1_dataWrite <= ext_dataWrite(7 downto 0);
   bus_exp3_read     <= '1' when (ext_state = EXT_READ_NEXT and ext_select_ex3_saved = '1') else '0';
   
   ext_done          <= '1' when (ext_state = EXT_READ and ext_finished = '1') else '0';
   
   
   process (ext_select_spu_saved, ext_select_cd_saved, ext_select_ex1_saved, ext_select_ex2_saved, ext_select_ex3_saved,
            bus_spu_dataRead, bus_cd_dataRead, bus_exp1_dataRead, bus_exp2_dataRead, bus_exp3_dataRead,
            ext_byteStep, addressData_buf, ext_data, ext_memctrl_width)
      variable byte_data : std_logic_vector(7 downto 0);
      variable half_data : std_logic_vector(15 downto 0);
      variable any_byte, exp1_wide : boolean;
   begin
      ext_data_new <= ext_data;
      any_byte := ext_select_cd_saved = '1' or ext_select_ex1_saved = '1' or ext_select_ex2_saved = '1';
      -- The internal save device returns FF outside a trap. In 16-bit mode
      -- the empty expansion bus supplies FF on both byte lanes.
      exp1_wide := (ext_select_ex1_saved = '1' and ext_select_cd_saved = '0' and ext_memctrl_width = '1');

      -- SPU takes priority over the byte devices. Expansion 3 is last.
      if ext_select_spu_saved = '1' or exp1_wide or (not any_byte and ext_select_ex3_saved = '1') then
         if ext_select_spu_saved = '1' then
            half_data := bus_spu_dataRead;
         elsif exp1_wide then
            half_data := x"FFFF";
         else
            half_data := bus_exp3_dataRead;
         end if;
         case ext_byteStep is
            when "00" =>
               if addressData_buf(0) = '1' then
                  ext_data_new(7 downto 0) <= half_data(15 downto 8);
               else
                  ext_data_new(15 downto 0) <= half_data;
               end if;
            when "10" =>
               if addressData_buf(0) = '1' then
                  ext_data_new(23 downto 8) <= half_data;
               else
                  ext_data_new(31 downto 16) <= half_data;
               end if;
            when others => null;
         end case;
      elsif any_byte then
         if ext_select_cd_saved = '1' then
            byte_data := bus_cd_dataRead;
         elsif ext_select_ex1_saved = '1' then
            byte_data := bus_exp1_dataRead;
         else
            byte_data := bus_exp2_dataRead;
         end if;
         case ext_byteStep is
            when "00" => ext_data_new( 7 downto  0) <= byte_data;
            when "01" => ext_data_new(15 downto  8) <= byte_data;
            when "10" => ext_data_new(23 downto 16) <= byte_data;
            when "11" => ext_data_new(31 downto 24) <= byte_data;
            when others => null;
         end case;
      end if;
   end process;


   process (clk1x)
      variable newWait : integer range 0 to 63;
      variable write_half : std_logic_vector(15 downto 0);
      variable write_delay, write_hold : unsigned(3 downto 0);
      variable first_delay, first_extra : unsigned(3 downto 0);
      variable common_gap : unsigned(4 downto 0);
   begin
      if rising_edge(clk1x) then
      
         ext_write_ena        <= '0';
         ext_recovered        <= '0';
         if (ext_read_gap < 15) then ext_read_gap <= ext_read_gap + 1; end if;
         if (ext_done = '1') then ext_read_gap <= 0; end if;
         
         if (reset = '1') then

            ext_state     <= EXT_IDLE;
            ext_reccount  <= 0;
            ext_read_gap  <= 15;

         elsif (ce = '1') then
         
            if (ext_reccount > 0) then
               ext_reccount  <= ext_reccount - 1;
               ext_recovered <= '1';
            end if;
         
            case (ext_state) is
            
               when EXT_IDLE =>
                  ext_finished         <= '0';
                  ext_dataWrite_buf    <= dataWrite_buf;
                  ext_writeMask_buf    <= writeMask_buf;
                  ext_byteStep         <= (others => '0');
                  ext_data             <= (others => '0');
                  ext_bus_addr         <= addressData_buf(12 downto 0);
                  
                  ext_select_spu_saved <= ext_select_spu;
                  ext_select_cd_saved  <= ext_select_cd;
                  ext_select_ex1_saved <= ext_select_ex1;
                  ext_select_ex2_saved <= ext_select_ex2;
                  ext_select_ex3_saved <= ext_select_ex3;

                  ext_memctrl_WDelay   <= ext_memctrl(3 downto 0);
                  ext_memctrl_RDelay   <= ext_memctrl(7 downto 4);
                  ext_memctrl_RecP     <= ext_memctrl(8);
                  ext_memctrl_Hold     <= ext_memctrl(9);
                  ext_memctrl_Float    <= ext_memctrl(10);
                  ext_memctrl_PStrobe  <= ext_memctrl(11);
                  ext_memctrl_width    <= ext_memctrl(12);
                  ext_memctrl_autoinc  <= ext_memctrl(13);
                  
                  if (state = BUSWRITEEXTERNAL) then
                  
                     ext_state  <= EXT_WRITE;
                     if (ext_reccount > 1) then
                        ext_state   <= EXE_WRITE_PREWAIT;
                        ext_waitcnt <= ext_reccount - 1;
                     end if;
                     
                     if (ext_memctrl(12) = '0' and writeMask_buf(2 downto 0) = "000") then
                        ext_byteStep                   <= "11";
                        ext_bus_addr(1 downto 0)       <= "11";
                     elsif (writeMask_buf(1 downto 0) = "00") then
                        ext_byteStep                   <= "10";
                        ext_bus_addr(1 downto 0)       <= "10";
                     elsif (ext_memctrl(12) = '0' and writeMask_buf(0) = '0') then
                        ext_byteStep                   <= "01";
                        ext_bus_addr(1 downto 0)       <= "01";
                     end if;

                  elsif (state = BUSREADEXTERNAL and ext_reccount = 0) then
                  
                     if (reqsize_buf = "10") then -- lwlr: start at the first byte (8-bit) or half (16-bit) the load uses
                     if (ext_memctrl(12) = '0') then
                        if (lrMask_buf(0) = '1') then null;
                        elsif (lrMask_buf(1) = '1') then
                           ext_byteStep             <= "01";
                           ext_bus_addr(1 downto 0) <= "01";
                        elsif (lrMask_buf(2) = '1') then
                           ext_byteStep             <= "10";
                           ext_bus_addr(1 downto 0) <= "10";
                        else
                           ext_byteStep             <= "11";
                           ext_bus_addr(1 downto 0) <= "11"; -- lwlr
                        end if;
                     elsif (lrMask_buf(1 downto 0) = "00") then -- 16-bit: upper half only
                        ext_byteStep             <= "10";
                        ext_bus_addr(1 downto 0) <= "10";
                     end if;
                     end if; -- lwlr-bytes

                     first_delay := ext_memctrl(7 downto 4);
                     first_extra := (others => '0');
                     if (ext_lastactive = '1' and ext_recovered = '0') then
                        first_extra := to_unsigned(1, first_extra'length);
                     end if;
                     if (ext_memctrl(11) = '1' and com3_delay > ext_memctrl(7 downto 4)) then -- assumption from cd test! 
                        first_delay := com3_delay;
                     end if;
                     -- A repeated expansion data read with no programmed
                     -- recovery pays two more clocks on its first strobe.
                     if (ext_data_access = '1' and ext_lastactive = '1' and ext_chain = '0' and -- ext-b2b
                         ext_read_gap < 15 and (ext_memctrl(8) = '0' or com0_delay = 0) and
                         (ext_memctrl(11) = '0' or com3_delay <= ext_memctrl(7 downto 4)) and
                         (ext_select_cd = '1' or (ext_select_ex1 = '1' and (ex1_memctrl(12) = '0' or save_exp1_active = '0')) or
                          ext_select_ex2 = '1' or ext_select_ex3 = '1')) then
                        if (ext_chain2 = '1') then first_extra := first_extra + 1; else first_extra := first_extra + 2; end if; -- ext-g1
                     elsif (ext_data_access = '1' and ext_lastactive = '1' and ext_recovered = '1' and
                            ext_memctrl(8) = '1' and com0_delay /= 0 and
                            (ext_memctrl(11) = '0' or com3_delay <= ext_memctrl(7 downto 4)) and
                            ext_memctrl_RDelay = ext_memctrl(7 downto 4) and
                            ext_memctrl_RecP = ext_memctrl(8) and ext_memctrl_Float = ext_memctrl(10) and
                            ((ext_select_cd = '1' and ext_select_cd_saved = '1') or
                             (ext_select_ex1 = '1' and ext_select_ex1_saved = '1' and (ex1_memctrl(12) = '0' or save_exp1_active = '0')) or
                             (ext_select_ex2 = '1' and ext_select_ex2_saved = '1') or
                             (ext_select_ex3 = '1' and ext_select_ex3_saved = '1'))) then
                        -- Three clocks of CPU turnaround, one for the bus
                        -- handoff and two for the consecutive first strobe.
                        -- Effective common recovery overlaps those clocks.
                        -- This branch requires ext_recovered, so first_extra is zero.
                        if (ext_memctrl(10) = '0') then
                           if (com0_delay < 6) then
                              first_extra := 6 - com0_delay;
                           end if;
                        else
                           common_gap := resize(com0_delay, common_gap'length) + resize(com2_delay, common_gap'length);
                           if (common_gap < 6) then
                              first_extra := resize(5 - common_gap, first_extra'length);
                           elsif (first_delay /= 0) then
                              first_delay := first_delay - 1;
                           end if;
                        end if;
                     end if;
                     newWait := to_integer(resize(first_delay, 5) + resize(first_extra, 5));
                     ext_waitcnt <= newWait;
                     
                     if (newWait > 0) then
                        ext_state    <= EXT_READ_WAIT;
                     else
                        ext_state    <= EXT_READ_NEXT;
                     end if;
                        
                  end if;
                  
               -- write
               when EXE_WRITE_PREWAIT =>
                  if (ext_waitcnt > 0) then
                     ext_waitcnt    <= ext_waitcnt - 1;
                  else
                     ext_state  <= EXT_WRITE; 
                  end if;
               
               when EXT_WRITE =>
                  case ext_byteStep is
                     when "00" | "01" | "10" | "11" =>
                        if ext_writeMask_buf(to_integer(ext_byteStep)) = '1' then
                           ext_write_ena <= '1';
                           if ext_byteStep(1) = '0' then
                              write_half := ext_dataWrite_buf(15 downto 0);
                           else
                              write_half := ext_dataWrite_buf(31 downto 16);
                           end if;
                           if ext_byteStep(0) = '0' then
                              ext_dataWrite <= write_half;
                           else
                              ext_dataWrite <= x"00" & write_half(15 downto 8);
                           end if;
                        end if;
                     when others => null;
                  end case;
                  ext_state   <= EXT_WRITE_WAIT;

                  write_delay := ext_memctrl_WDelay;
                  if ext_memctrl_PStrobe = '1' and com3_delay > ext_memctrl_WDelay then
                     write_delay := com3_delay;
                  end if;
                  write_hold := (others => '0');
                  if ext_memctrl_Hold = '1' then
                     write_hold := com1_delay;
                  end if;
                  newWait := to_integer(resize(write_delay, 5) + resize(write_hold, 5));
                  ext_waitcnt <= newWait;
                  
                  if (ext_memctrl_width = '0' and ext_byteStep = "11") then
                     ext_finished       <= '1';
                  elsif (ext_memctrl_width = '0' and ext_byteStep = "01" and ext_writeMask_buf(3 downto 2) = "00") then
                     ext_finished       <= '1';
                  elsif (ext_memctrl_width = '0' and ext_byteStep = "00" and ext_writeMask_buf(3 downto 1) = "000") then
                     ext_finished       <= '1';
                  elsif (ext_memctrl_width = '1' and (ext_byteStep = "10" or ext_writeMask_buf(2) = '0')) then
                     ext_finished       <= '1';
                  end if;
                  
                  if (ext_memctrl_RecP = '1') then 
                     if (ext_memctrl_PStrobe = '1') then  -- assumption from cd test! 
                        ext_reccount <= to_integer(com0_delay) + to_integer(ext_memctrl_WDelay);
                     else
                        ext_reccount <= to_integer(com0_delay);
                     end if;
                  end if;
                  
               when EXT_WRITE_WAIT =>
                  if (ext_waitcnt > 0) then
                     ext_waitcnt    <= ext_waitcnt - 1;
                  elsif (ext_finished = '1') then
                     ext_state      <= EXT_IDLE;
                     if (ext_memctrl_RecP = '1' and ext_memctrl_Hold = '1' and com0_delay > 1) then -- bus-waits: rec1's recovery count, loaded where the wait ends
                        ext_reccount  <= to_integer(com0_delay) - 2;
                        ext_recovered <= '1';
                     end if;
                  else
                     
                     if (ext_memctrl_RecP = '1' and com0_delay > 1) then 
                        ext_state   <= EXE_WRITE_PREWAIT;
                        ext_waitcnt <= to_integer(com0_delay) - 2; 
                     else
                        ext_state   <= EXT_WRITE;
                     end if;
                     
                     if (ext_memctrl_width = '1') then
                        ext_byteStep             <= ext_byteStep + 2;
                        if (ext_memctrl_autoinc = '1') then
                           ext_bus_addr(1 downto 0) <= ext_bus_addr(1 downto 0) + 2;
                        end if;
                     else
                        ext_byteStep             <= ext_byteStep + 1;
                        if (ext_memctrl_autoinc = '1') then
                           ext_bus_addr(1 downto 0) <= ext_bus_addr(1 downto 0) + 1;
                        end if;
                     end if;
                  end if;
                  
               -- read
               when EXT_READ_NEXT =>
                  ext_state <= EXT_READ;
                  
                  if (ext_memctrl_width = '0' and ext_byteStep = "11") then
                     ext_finished       <= '1';
                  elsif (ext_memctrl_width = '0' and ext_byteStep = "01" and reqsize_buf = "01") then
                     ext_finished       <= '1';
                  elsif (ext_memctrl_width = '0' and ext_byteStep = "00" and reqsize_buf = "00") then
                     ext_finished       <= '1';
                  elsif (ext_memctrl_width = '1' and (ext_byteStep = "10" or reqsize_buf /= "10")) then
                     ext_finished       <= '1';
                  elsif (reqsize_buf = "10" and ( -- lwlr-bytes: word read ends after the last byte / half it uses
                         (ext_memctrl_width = '0' and ((ext_byteStep = "10" and lrMask_buf(3) = '0') or (ext_byteStep = "01" and lrMask_buf(3 downto 2) = "00")
                                                       or (ext_byteStep = "00" and lrMask_buf(3 downto 1) = "000")))
                      or (ext_memctrl_width = '1' and ext_byteStep = "00" and lrMask_buf(3 downto 2) = "00"))) then
                     ext_finished       <= '1';
                  end if;
                  
                  newWait := 0;
                  if (ext_memctrl_RecP = '1') then 
                     newWait := newWait + to_integer(com0_delay);
                  end if;
                  if (ext_memctrl_Float = '1') then 
                     newWait := newWait + to_integer(com2_delay) + 1;
                  end if;
                  ext_reccount <= newWait;
                  
               when EXT_READ =>
               
                  ext_data <= ext_data_new;
               
                  if (ext_finished = '1') then
                     ext_state      <= EXT_IDLE;
                  else
                  
                     newWait  := ext_step; -- ext-step: same value, slim form
                     ext_waitcnt  <= newWait;
                  
                     if (newWait > 0) then
                        ext_state    <= EXT_READ_WAIT;
                     else
                        ext_state    <= EXT_READ_NEXT;
                     end if;
                     
                     if (ext_memctrl_width = '1') then
                        ext_byteStep             <= ext_byteStep + 2;
                        if (ext_memctrl_autoinc = '1') then
                           ext_bus_addr(1 downto 0) <= ext_bus_addr(1 downto 0) + 2;
                        end if;
                     else
                        ext_byteStep             <= ext_byteStep + 1;
                        if (ext_memctrl_autoinc = '1') then
                           ext_bus_addr(1 downto 0) <= ext_bus_addr(1 downto 0) + 1;
                        end if;
                     end if;
                  end if;
                  
               when EXT_READ_WAIT =>
                  if (ext_waitcnt > 1) then
                     ext_waitcnt <= ext_waitcnt - 1;
                  else
                     ext_state   <= EXT_READ_NEXT;
                  end if;
            
            end case;
   
         end if;
         
      end if;
   end process;
   
--##############################################################
--############################### debug
--##############################################################

   process (clk1x)
   begin
      if (rising_edge(clk1x)) then
      
         if (reset = '1') then
         
            stallcountRead    <= 0;
            stallcountReadC    <= 0;
            stallcountWrite   <= 0;
            stallcountWriteF  <= 0;
            stallcountIntBus  <= 0;
      
         elsif (ce = '1') then
         
            if (stallcountRead = 0 and stallcountReadC = 0 and stallcountWrite = 0 and stallcountIntBus = 0 and stallcountWriteF = 0) then
               stallcountRead <= 0;
            end if;
            
            if (readram = '1') then
               stallcountRead <= stallcountRead + 1;
               if (ram_cache = '1') then
                  stallcountReadC <= stallcountReadC + 1;
               end if;
            end if;            
            
            if (writeram = '1') then
               stallcountWrite <= stallcountWrite + 1;
               if (addressDataF = '1') then
                  stallcountWriteF <= stallcountWriteF + 1;
               end if;
            end if;
            
            if (mem_request = '1') then
               addressDataF <= '0';
               if (mem_addressData(30) = '0' and mem_rnw = '0' and mem_addressData(28 downto 0) < 16#800000#) then
                  addressDataF <= '1';
               end if;
            end if;
            
            --if (state = BUSREAD or state = BUSWRITE or state = SPU_WRITE or state = SPU_READ or state = SPU_READ_WAIT or state = CD_READ or state = CD_READ_WAIT or state = CD_WRITE) then
            --   stallcountIntBus <= stallcountIntBus + 1;
            --end if;
            
         end if;
      end if;
   end process;
   

   -- synthesis translate_off
   -- save-mode-clk1x: the masked address equals the old (address AND save_mode) behind the
   -- register only while save_mode holds from the edge that registered the address to the
   -- end of the access (ram_done_ps1, at most 24 clk1x here)
   save_mode_check : process (clk1x)
      variable pending : integer range 0 to 24 := 0;
      variable level, prev : std_logic := '0';
   begin
      if rising_edge(clk1x) then
         if ram_ena = '1' then pending := 24; level := prev; end if;
         if pending /= 0 then
            assert save_mode = level report "save-mode-clk1x: save_mode changed during a RAM access" severity failure;
            if ram_done_ps1 = '1' then pending := 0; else pending := pending - 1; end if;
         end if;
         prev := save_mode;
      end if;
   end process;
   -- synthesis translate_on
end architecture;





