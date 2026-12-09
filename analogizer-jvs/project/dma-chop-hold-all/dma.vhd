-- GPL-2.0 DMA specialization; MADR/BCR kept in LUT RAM, behavior unchanged.
library IEEE;
use IEEE.std_logic_1164.all;  
use IEEE.numeric_std.all; 

library mem;

entity dma is
   port 
   (
      clk1x                : in  std_logic;
      clk3x                : in  std_logic;
      clk3xIndex           : in  std_logic;
      ce                   : in  std_logic;
      reset                : in  std_logic;
      
      errorCHOP            : out std_logic;
      errorDMACPU          : out std_logic;
      errorDMAFIFO         : out std_logic;
      
      TURBO                : in  std_logic;
      TURBO_CACHE          : in  std_logic;
      ram8mb               : in  std_logic;
      ignoreCDTiming       : in  std_logic;
      
      canDMA               : in  std_logic;
      cpuPaused            : in  std_logic;
      dmaRequest           : out std_logic;
      dmaPrioRequest       : out std_logic; -- dma-gpu-prio
      dmaResume            : out std_logic := '0'; -- dma-fresh-gate: the request resumes a channel already on
      dmaEmptyGpuResume    : out std_logic := '0';
      dmaStallCPU          : out std_logic;
      dmaOn                : out std_logic;
      listPayload          : out std_logic := '0'; -- store-slot
      listMode             : out std_logic := '0'; -- wb-gap: ch2 linked list active
      irqOut               : out std_logic := '0';
      
      ram_Adr              : out std_logic_vector(22 downto 0) := (others => '0');
      ram_cnt              : buffer std_logic_vector(1 downto 0) := (others => '0');
      ram_ena              : out std_logic := '0';
      ramHint_ena          : out std_logic; -- ram-face: next main-RAM read address, a hint only
      ramHint_adr          : out std_logic_vector(22 downto 0);
      ramHint_armed        : out std_logic;
      ramHint_madr         : out std_logic_vector(22 downto 0);
      ramHint_side         : out std_logic; -- ram-face (side-reg)
      ramHint_rawadr       : out std_logic_vector(22 downto 0); -- hint-rowsel: ram_Adr
      ramHint_rawmadr      : out std_logic_vector(22 downto 0); -- hint-rowsel: hint_madr
      ramHint_pickm        : out std_logic; -- hint-rowsel: the DMA side picks hint_madr
      ramHint_run          : out std_logic; -- hint-rowsel: hint_run
      
      dma_wr               : in  std_logic;
      dma_reqprocessed     : in  std_logic;
      dma_data             : in  std_logic_vector(31 downto 0);
      
      ram_dmafifo_adr      : out std_logic_vector(22 downto 0);
      ram_dmafifo_data     : out std_logic_vector(31 downto 0);
      ram_dmafifo_empty    : out std_logic;
      ram_dmafifo_read     : in  std_logic;
      
      dma_cache_Adr        : out std_logic_vector(20 downto 0);
      dma_cache_data       : out std_logic_vector(31 downto 0);
      dma_cache_write      : out std_logic;
      
      gpu_dmaRequest       : in  std_logic;
      gpu_dmaDrawActive    : in  std_logic;
      DMA_GPU_waiting      : out std_logic := '0';
      DMA_GPU_writeEna     : out std_logic := '0';
      DMA_GPU_readEna      : out std_logic := '0';
      DMA_GPU_write        : out std_logic_vector(31 downto 0);
      DMA_GPU_read         : in  std_logic_vector(31 downto 0);
      
      mdec_dmaWriteRequest : in  std_logic;
      mdec_dmaReadRequest  : in  std_logic;
      DMA_MDEC_writeEna    : out std_logic := '0';
      DMA_MDEC_readEna     : out std_logic := '0';
      DMA_MDEC_write       : out std_logic_vector(31 downto 0);
      DMA_MDEC_read        : in  std_logic_vector(31 downto 0);
      mdec_outEmpty        : in  std_logic := '0';                         -- mdec-ps1-buffering
      mdec_readOffset      : in  signed(7 downto 0) := (others => '0');    -- mdec-ps1-buffering      
      
      cd_memctrl           : in  unsigned(13 downto 0);
      com0_delay           : in  unsigned(3 downto 0);
      DMA_CD_readEna       : out std_logic := '0';
      DMA_CD_read          : in  std_logic_vector(7 downto 0);
      
      spu_timing_on        : in  std_logic;
      spu_timing_value     : in  unsigned(3 downto 0);
      
      spu_dmaRequest       : in  std_logic;
      spu_dmaWriteSpace    : in  std_logic;
      spuTransferActive    : out std_logic;
      DMA_SPU_writeEna     : out std_logic := '0';
      DMA_SPU_readEna      : out std_logic := '0';
      DMA_SPU_write        : out std_logic_vector(15 downto 0);
      DMA_SPU_read         : in  std_logic_vector(15 downto 0);
      
      bus_addr             : in  unsigned(6 downto 0); 
      bus_dataWrite        : in  std_logic_vector(31 downto 0);
      bus_read             : in  std_logic;
      bus_write            : in  std_logic;
      bus_dataRead         : out std_logic_vector(31 downto 0);
      save_set_sel         : in  std_logic_vector(2 downto 0) := (others => '0');
      save_set_data        : in  std_logic_vector(7 downto 0) := (others => '0');
      
      loading_savestate    : in  std_logic;
      SS_reset             : in  std_logic;
      SS_DataWrite         : in  std_logic_vector(31 downto 0);
      SS_Adr               : in  unsigned(5 downto 0);
      SS_wren              : in  std_logic;
      SS_rden              : in  std_logic;
      SS_DataRead          : out std_logic_vector(31 downto 0);
      SS_idle              : out std_logic
   );
end entity;

architecture arch of dma is

   component psx_gpu_work_dsp is
      port(clk, enable, load, initialize : in std_logic;
           base, increment : in std_logic_vector(19 downto 0);
           value : out std_logic_vector(19 downto 0));
   end component;
   signal reqDsp_enable, reqDsp_load : std_logic;
   signal reqDsp_increment, reqDsp_value : std_logic_vector(19 downto 0);

   type tdmaState is
   (
      OFF,
      STARTING,
      READHEADER,
      CHAINNEXT,
      SLOWDOWN,
      WORKING,
      STOPPING,
      PAUSING
   );
   signal dmaState : tdmaState := OFF;
   signal hint_off : std_logic := '1'; -- hint-off: dmaState = OFF, registered with it
   attribute dont_merge : boolean;
   attribute dont_merge of hint_off : signal is true;

   type dmaRecord is record
      D_MADR            : unsigned(23 downto 0);
      D_BCR             : unsigned(31 downto 0);
      D_CHCR            : unsigned(31 downto 0);
      request           : std_logic;
      timeupPending     : std_logic;
      requestsPending   : std_logic;
      channelOn         : std_logic;
      chopwaiting       : std_logic;
      chopdeadline      : unsigned(7 downto 0); -- dma-compact: chop_now value of the last waiting tick
   end record;
  
   type tdmaArray is array (0 to 6) of dmaRecord;
   signal dmaArray    : tdmaArray;
   signal dmaSettings : dmaRecord;

   -- MADR/BCR tables: one write port, asynchronous reads (MLAB).
   -- lab-dma zero-row: rows 8-15 are never written; a channel without a valid entry reads one of them
   type tmadrMem is array(0 to 15) of unsigned(23 downto 0);
   type tbcrMem  is array(0 to 15) of unsigned(31 downto 0);
   signal madrMem_bus  : tmadrMem := (others => (others => '0'));
   signal bcrMem_bus   : tbcrMem := (others => (others => '0'));
   attribute ramstyle : string;
   attribute ramstyle of madrMem_bus  : signal is "M10K, no_rw_check";
   attribute ramstyle of bcrMem_bus   : signal is "M10K, no_rw_check";
   signal madrValid    : std_logic_vector(7 downto 0) := (others => '0');
   signal bcrValid     : std_logic_vector(7 downto 0) := (others => '0');
   signal bus_channel  : integer range 0 to 7;
   signal read_channel : integer range 0 to 7;
   signal bus_MADR     : unsigned(23 downto 0);
   signal bus_BCR      : unsigned(31 downto 0);
   signal trig_MADR    : unsigned(23 downto 0);
   signal hint_madr    : std_logic_vector(22 downto 0) := (others => '0'); -- ram-face
   signal hint_armed   : std_logic := '0';
   signal hint_run     : std_logic := '0';
   signal hint_idle    : integer range 0 to 63 := 0;
   signal trig_BCR     : unsigned(31 downto 0);
   -- Static CHCR fields {30:29, 22:20, 18:16, 10:8, 1:0} (dma-chcr-ram).
   type tchcrMem is array(0 to 15) of unsigned(12 downto 0);
   signal chcrMem_bus  : tchcrMem := (others => (others => '0'));
   function zrow(ch : integer range 0 to 7; v : std_logic) return integer is
   begin
      if v = '1' then return ch; else return ch + 8; end if;
   end function;
   attribute ramstyle of chcrMem_bus  : signal is "M10K, no_rw_check";
   signal chcrValid    : std_logic_vector(7 downto 0) := (others => '0');
   signal bus_CHCRs    : unsigned(12 downto 0);
   signal trig_CHCRs   : unsigned(12 downto 0);
   -- Falling-edge block RAM reads (dma-m10k).
   signal madrMem_bus_q : unsigned(23 downto 0);
   signal bcrMem_bus_q : unsigned(31 downto 0);
   signal chcrMem_bus_q : unsigned(12 downto 0);
   signal madr_pm4      : unsigned(23 downto 0);   -- lab-dma madr-step: D_MADR +4 / -4, one adder
   signal madr_stepv    : unsigned(23 downto 0);
   signal dev_write     : std_logic_vector(31 downto 0); -- dma-compact: GPU and MDEC write data
   function chcrPack(v : unsigned(31 downto 0)) return unsigned is
   begin
      return v(30 downto 29) & v(22 downto 20) & v(18 downto 16) & v(10 downto 8) & v(1 downto 0);
   end function;
   function chcrExpand(s : unsigned(12 downto 0); b24 : std_logic; b28 : std_logic) return unsigned is
      variable v : unsigned(31 downto 0) := (others => '0');
   begin
      v(30 downto 29) := s(12 downto 11); v(28) := b28; v(24) := b24;
      v(22 downto 20) := s(10 downto 8); v(18 downto 16) := s(7 downto 5);
      v(10 downto 8) := s(4 downto 2); v(1 downto 0) := s(1 downto 0);
      return v;
   end function;
  
   signal DPCR                : unsigned(31 downto 0);
   signal DICR                : unsigned(23 downto 0);
   signal DICR_readback       : unsigned(31 downto 0);
   signal DICR_IRQs           : unsigned(6 downto 0);
         
   signal triggerDMA          : std_logic_vector(6 downto 0);
   signal chopHold            : std_logic_vector(6 downto 0) := (others => '0'); -- dma-chop-hold: on and in a chopping pause
   signal gpuEmptyNodePending : std_logic := '0';
   signal triggerchannel      : integer range 0 to 6;
      
   signal readStall           : std_logic;
      
   signal spuReadPrevious     : std_logic_vector(15 downto 0) := x"FFFF";
   signal spuReadBus          : std_logic_vector(15 downto 0);
   signal wordAccu            : integer range 0 to 3 := 0;
   signal DMA_CD_read_accu    : std_logic_vector(23 downto 0);
   signal slowcnt             : integer range 0 to 24;
      
   signal isOn                : std_logic;
   signal activeChannel       : integer range 0 to 6;
   signal paused              : std_logic;
   signal gpupaused           : std_logic;
   signal wordcount           : unsigned(16 downto 0);
   signal toDevice            : std_logic;
   signal ram_fill            : std_logic_vector(5 downto 0);   -- dma-lean2
   signal directionNeg        : std_logic;   -- dma-lean1: from D_CHCR
   signal nextAddr            : std_logic_vector(23 downto 0);
   signal linkedNodeSingle    : std_logic := '0';
   signal gpuDrawMeta         : std_logic := '0';
   signal gpuDrawSync         : std_logic := '0';
   signal linkedExtraWords    : integer range 0 to 3 := 0;
         
   signal chopsize            : unsigned(7 downto 0);
   signal chopd               : unsigned(16 downto 0);   -- dma-lean1: BCR(15:0) - chopsize
   signal chopwaittime        : unsigned(7 downto 0);
   signal chopwaitmask        : unsigned(7 downto 0); -- dma-compact: chopwaittime - 1
   signal chop_now            : unsigned(7 downto 0) := (others => '0'); -- dma-compact
   -- n + m + t in one adder (t as carry in)
   function chopAdd(n, m : unsigned(7 downto 0); t : std_logic) return unsigned is
      variable s : unsigned(9 downto 0);
   begin
      s := ('0' & n & '1') + ('0' & m & t);
      return s(8 downto 1);
   end function;
        
   signal autoread            : std_logic := '0';
   signal useDataDirect       : std_logic := '0';
   
   signal requestedDwords     : integer range 0 to 65536;
   signal requiredDwords      : integer range 0 to 65536;
      
   signal fifoIn_reset        : std_logic := '0';
   signal fifoIn_Din          : std_logic_vector(31 downto 0);
   signal fifoIn_Wr           : std_logic; 
   signal fifoIn_Full         : std_logic;
   signal fifoIn_Dout         : std_logic_vector(31 downto 0);
   signal fifoIn_Rd           : std_logic;
   signal fifoIn_Empty        : std_logic;
   signal fifoIn_Valid        : std_logic;   
   signal fifoIn_Valid_1      : std_logic;   
      
   signal fifoOut_reset       : std_logic := '0';
   signal fifoOut_Din         : std_logic_vector(52 downto 0);
   signal fifoOut_Wr          : std_logic; 
   signal fifoOut_Wr_3x       : std_logic; 
   signal fifoOut_Full        : std_logic;
   signal fifoOut_NearFull_3x : std_logic;
   signal fifoOut_NearFull    : std_logic;
   signal fifoOut_Dout        : std_logic_vector(52 downto 0);
   signal fifoOut_Empty       : std_logic;
   signal fifoOut_NearEmpty_3x: std_logic;
   signal fifoOut_NearEmpty   : std_logic;
      
   -- REPRODUCIBLEDMATIMING   
   signal REP_counter         : integer range 0 to 1048575;
   signal REP_target          : integer range 0 to 1048575;
   signal REP_refresh         : integer range 0 to 127;
   signal REP_required        : std_logic;
   signal spuReqHeld          : integer range 0 to 32 := 0; -- prepare_dma_ps1_timing: cycles the SPU DMA request is held
   -- prepare_dma_ps1_timing
   
   -- Advance service debt with each accepted halfword.
   -- Larger blocks use the slower measured service rate.
   signal spuShortWrite       : std_logic := '0';
   signal spuWriteDebt        : unsigned(10 downto 0) := (others => '0');
   signal spuDebtDelta        : unsigned(10 downto 0);
   signal spuDebtSum          : unsigned(10 downto 0);
   signal spuWriteLong        : std_logic := '0';
   signal spuWriteHalfPhase   : std_logic := '0';
   signal spuWriteBurst       : std_logic := '0';
   signal debtDrain           : std_logic;
   signal debtFirst           : std_logic;
   signal debtSlow            : std_logic;
   signal debtPlus31          : std_logic;

   -- savestates
   type t_ssarray is array(0 to 63) of std_logic_vector(31 downto 0);
   signal ss_out  : t_ssarray := (others => (others => '0'));  
  
   function any_set(bits : std_logic_vector) return std_logic is
      variable result : std_logic := '0';
   begin
      for i in bits'range loop
         result := result or bits(i);
      end loop;
      return result;
   end function;

   -- Keep the candidates favored by this priority bit when at least one exists.
   function prefer_dma(pool, preferred : std_logic_vector(6 downto 0)) return std_logic_vector is
      variable survivors : std_logic_vector(6 downto 0);
   begin
      survivors := pool and preferred;
      if survivors /= "0000000" then return survivors; end if;
      return pool;
   end function;

begin

   spuTransferActive <= dmaArray(4).channelOn;
   directionNeg <= (not dmaSettings.D_CHCR(10)) and dmaSettings.D_CHCR(1);   -- dma-lean1

   debtDrain <= not (spuShortWrite and DMA_SPU_writeEna);
   debtFirst <= '1' when spuWriteDebt = 0 else '0';
   debtSlow <= spuWriteLong and spuWriteHalfPhase;
   debtPlus31 <= not (spuWriteBurst or debtSlow or debtFirst);
   -- The possible additions are 31, 32, 33, 34, 35 or the decrement -1.
   spuDebtDelta(10 downto 6) <= (others => debtDrain);
   spuDebtDelta(5) <= debtDrain or not debtPlus31;
   spuDebtDelta(4 downto 2) <= (others => debtDrain or debtPlus31);
   spuDebtDelta(1) <= debtDrain or debtSlow or (spuWriteBurst xnor debtFirst);
   spuDebtDelta(0) <= debtDrain or (debtSlow xnor debtFirst);
   spuDebtSum <= spuWriteDebt + spuDebtDelta;

   -- wb-gap: registered, so the compare stays inside dma (one flop)
   process (clk1x) begin
      if rising_edge(clk1x) then
         if (activeChannel = 2 and dmaSettings.D_CHCR(10 downto 9) = "10") then listMode <= '1'; else listMode <= '0'; end if; -- wb-gap
      end if;
   end process;

   -- november-requested-dsp: same edge; late increment overrides zero-load.
   reqDsp_enable <= '1' when reset = '0' and SS_wren = '0' and ce = '1' and
      (ram_ena = '1' or dmaState = OFF or
       (dmaState = CHAINNEXT and linkedExtraWords = 0 and dmaArray(2).D_CHCR(24) = '1')) else '0';
   reqDsp_load <= not ram_ena;
   reqDsp_increment <= std_logic_vector(to_unsigned(1 + to_integer(unsigned(ram_cnt)), 20));
   requestedDwords <= to_integer(unsigned(reqDsp_value(16 downto 0)));
   requested_counter : psx_gpu_work_dsp
      port map(clk => clk1x, enable => reqDsp_enable, load => reqDsp_load,
               initialize => '0', base => (others => '0'),
               increment => reqDsp_increment, value => reqDsp_value);

   toDevice <= dmaSettings.D_CHCR(0);
   -- A continuing empty node is the only transfer that can overlap a CHCR read.
   dmaEmptyGpuResume <= '1' when (gpuEmptyNodePending = '1' and dmaResume = '1' and
       triggerchannel = 2 and dmaState = OFF and dmaArray(2).D_CHCR(24) = '1') else '0';
   -- dma-gpu-prio: GPU block upload (RAM -> GPU) may take the bus while CPU writes are still queued
   dmaPrioRequest <= '1' when (dmaRequest = '1' and triggerchannel = 2 and dmaArray(2).D_CHCR(10 downto 9) = "01" and dmaArray(2).D_CHCR(0) = '1') else '0';

   ram_fill <= (others => not directionNeg);   -- dma-lean2
   ram_cnt <= "11" when (ram_adr(9 downto 4) /= ram_fill or ram_adr(3 downto 2) = "00") else   -- dma-lean2
              std_logic_vector(unsigned(ram_adr(3 downto 2)) - 1) when (directionNeg = '1') else
              not ram_adr(3 downto 2);

   dmaOn <= '0' when ((dmaState = STOPPING or dmaState = PAUSING) and fifoOut_NearEmpty = '1' and (TURBO = '1' or REP_counter >= REP_target)) else
            '1' when (dmaState /= OFF) else 
            '0';
            
   DICR_readback( 5 downto  0) <= DICR( 5 downto 0);
   DICR_readback(14 downto  6) <= "000000000";
   DICR_readback(23 downto 15) <= DICR(23 downto 15);
   DICR_readback(30 downto 24) <= DICR_IRQs;
   DICR_readback(31)           <= '1' when (DICR(15) = '1') else
                                  '1' when (DICR(23) = '1' and DICR_IRQs /= "0000000") else -- dma-irq-any-flag: any flag (Beetle)
                                  '0';
   
   DMA_MDEC_readEna  <= '1' when (dmaState = WORKING and fifoOut_NearFull = '0' and activeChannel = 1 and toDevice = '0' and mdec_outEmpty = '0') else '0';
   
   DMA_GPU_waiting   <= '1' when (dmaOn = '1' and activeChannel = 2) else
                        '1' when (DPCR((2 * 4) + 3) = '1' and dmaArray(2).D_CHCR(24) = '1') else 
                        '0';
                        
   DMA_GPU_readEna   <= '1' when (dmaState = WORKING and fifoOut_NearFull = '0' and activeChannel = 2 and toDevice = '0') else '0';

   DMA_CD_readEna    <= '1' when (dmaState = WORKING and fifoOut_NearFull = '0' and activeChannel = 3 and toDevice = '0') else '0';
   
   -- With the fastest DEV4 DMA override, request-mode SPU reads latch the previous
   -- halfword. Still consume the final halfword on each block.
   spuReadBus <= spuReadPrevious when (dmaSettings.D_CHCR(10 downto 9) = "01" and
                                     spu_timing_on = '1' and spu_timing_value = 0) else DMA_SPU_read;
   DMA_SPU_readEna   <= '1' when (dmaState = WORKING and fifoOut_NearFull = '0' and activeChannel = 4 and toDevice = '0') else '0';

   readStall <= '1' when (activeChannel = 2 and toDevice = '0' and gpu_dmaRequest = '0') else
                '1' when (activeChannel = 1 and toDevice = '0' and mdec_outEmpty = '1') else '0';   -- mdec-ps1-buffering

   chopsize     <= to_unsigned(1, 8) sll to_integer(dmaSettings.D_CHCR(18 downto 16));
   chopd        <= ('0' & dmaSettings.D_BCR(15 downto 0)) - resize(chopsize, 17);   -- dma-lean1
   chopwaittime <= to_unsigned(1, 8) sll to_integer(dmaSettings.D_CHCR(22 downto 20));
   chopwaitmask <= not (x"FF" sll to_integer(dmaSettings.D_CHCR(22 downto 20)));

   gSSout: for i in 0 to 6 generate
   begin
      ss_out(19 + i)(8)           <= dmaArray(i).request;        
      ss_out(19 + i)(9)           <= dmaArray(i).requestsPending;
      ss_out(19 + i)(10)          <= dmaArray(i).timeupPending;  
      ss_out(19 + i)(11)          <= dmaArray(i).channelOn;  
   end generate;

   ss_out(26)               <= std_logic_vector(DPCR);     
   ss_out(27)(23 downto 0)  <= std_logic_vector(DICR);    
   ss_out(27)(30 downto 24) <= std_logic_vector(DICR_IRQs);
   ss_out(27)(31)           <= DICR_readback(31);

   ss_out(4)(7 downto 0)    <= x"07" when (DMA_GPU_waiting = '1') else x"00";
   ss_out(4)(8)             <= isOn;         
   ss_out(2)(18 downto 16)  <= std_logic_vector(to_unsigned(activeChannel, 3));       
   ss_out(4)(9)             <= paused;       
   ss_out(4)(10)            <= gpupaused;    

   bus_channel <= to_integer(unsigned(bus_addr(6 downto 4)));
   -- The memory mux grants simultaneous reads only to channel 2's CHCR poll.
   -- Both users then address the same channel.
   read_channel <= bus_channel when bus_read = '1' else triggerchannel;
   DMA_GPU_write  <= dev_write; -- dma-compact write-merge
   DMA_MDEC_write <= dev_write;
   madr_stepv <= (23 downto 3 => directionNeg, 2 => '1', 1 downto 0 => '0');
   madr_pm4 <= dmaSettings.D_MADR + madr_stepv;
   process (clk1x)
   begin
      if falling_edge(clk1x) then
         madrMem_bus_q <= madrMem_bus(zrow(read_channel, madrValid(read_channel)));
         bcrMem_bus_q <= bcrMem_bus(zrow(read_channel, bcrValid(read_channel)));
         chcrMem_bus_q <= chcrMem_bus(zrow(read_channel, chcrValid(read_channel)));
      end if;
   end process;
   bus_MADR  <= madrMem_bus_q;   -- lab-dma zero-row: invalid channels read a zero row
   bus_BCR   <= bcrMem_bus_q;
   trig_MADR <= madrMem_bus_q;
   -- ram-face: a request waiting in OFF starts at the trigger channel's MADR; a working
   -- channel that reads RAM continues at ram_Adr (advanced at each request)
   -- ram-face (armed form): on the bus side, the start address from registers; while the DMA holds
   -- the bus, OFF (between blocks or before the first) hints the armed start or the advanced
   -- ram_Adr, a working channel that reads RAM hints ram_Adr
   ramHint_ena   <= '1' when (hint_off = '1' or toDevice = '1') else '0'; -- hint-off
   ramHint_adr   <= hint_madr when (hint_off = '1' and hint_armed = '1' and hint_run = '0') else ram_Adr;
   ramHint_armed <= hint_armed;
   ramHint_madr  <= ram_Adr when (hint_run = '1') else hint_madr;
   ramHint_side  <= '1' when (hint_off = '0' or dmaRequest = '1') else '0'; -- ram-face (side-reg): registers only
   ramHint_rawadr  <= ram_Adr;   -- hint-rowsel
   ramHint_rawmadr <= hint_madr; -- hint-rowsel
   ramHint_pickm   <= '1' when (hint_off = '1' and hint_armed = '1' and hint_run = '0') else '0'; -- hint-rowsel
   ramHint_run     <= hint_run;  -- hint-rowsel
   process (clk1x)
   begin
      if rising_edge(clk1x) then
         if (bus_write = '1' and bus_addr(6 downto 4) /= "111" and bus_addr(3 downto 2) = "00") then
            hint_madr <= bus_dataWrite(22 downto 2) & "00";
            hint_armed <= '1'; hint_run <= '0'; hint_idle <= 0; -- ram-face: armed already by the MADR write
         end if;
         if (bus_write = '1' and bus_addr(6 downto 4) /= "111" and bus_addr(3 downto 2) = "10" and bus_dataWrite(24) = '1' and bus_dataWrite(0) = '1') then
            hint_armed <= '1'; hint_run <= '0'; hint_idle <= 0;
         elsif (hint_armed = '1') then
            -- the transfer runs in blocks with CPU time between them: stay armed until the DMA
            -- has been idle for 64 clk1x
            if (dmaState /= OFF or dmaRequest = '1' or dmaOn = '1') then hint_run <= '1'; hint_idle <= 0;
            elsif (hint_idle = 63) then hint_armed <= '0';
            else hint_idle <= hint_idle + 1; end if;
         end if;
      end if;
   end process;
   trig_BCR  <= bcrMem_bus_q;
   bus_CHCRs  <= chcrMem_bus_q;
   trig_CHCRs <= chcrMem_bus_q;

   -- synthesis translate_off
   process (clk1x)
   begin
      if rising_edge(clk1x) then
         assert not (reset = '0' and ce = '1' and dmaState = OFF and dmaRequest = '1' and
                     canDMA = '1' and bus_read = '1' and bus_channel /= triggerchannel)
            report "DMA and CPU attempted to read different channels together" severity failure;
         assert SS_wren = '0' and SS_rden = '0' and loading_savestate = '0'
            report "DMA channel RAM requires savestate transfers off" severity failure;
      end if;
   end process;
   -- synthesis translate_on

   process (clk1x)
      variable madr_we         : std_logic;
      variable madr_wa         : integer range 0 to 7;
      variable madr_wd         : unsigned(23 downto 0);
      variable bcr_we          : std_logic;
      variable bcr_wa          : integer range 0 to 7;
      variable bcr_wd          : unsigned(31 downto 0);
      variable chcr_we         : std_logic;
      variable chcr_wa         : integer range 0 to 7;
      variable chcr_wd         : unsigned(12 downto 0);
      variable bus_madr_we     : std_logic;
      variable bus_bcr_we      : std_logic;
      variable channel         : integer range 0 to 7;
      variable triggerNew      : std_logic;
      variable eligible, held, real_req, channel_on : std_logic_vector(6 downto 0);
      variable prefer2, prefer1, prefer0 : std_logic_vector(6 downto 0);
      variable best, winner, issuing : std_logic_vector(6 downto 0);
      variable winner_index : unsigned(2 downto 0);
      variable trigCh          : integer range 0 to 6;
      variable triggerOn       : std_logic; -- dma-fresh-gate
      variable vEn             : unsigned(6 downto 0);  -- dma-irq-edge-seq: DICR enables after this clock's write
      variable vMaster         : std_logic;             -- dma-irq-edge-seq: DICR(23) after the write
      variable vForce          : std_logic;             -- dma-irq-edge-seq: DICR(15) after the write
      variable vIRQs           : unsigned(6 downto 0);  -- dma-irq-edge-seq: flags after the write's ack
      variable v31mid          : std_logic;             -- dma-irq-edge-seq: bit 31 after the write, before a completion
      variable checkIRQ        : std_logic;
      variable addtime         : integer range 0 to 511;
      variable rep_add         : integer range 0 to 63;
      variable dw_ld           : std_logic; -- dma-devwrite-ena: dev_write loads dma_data this clock
      variable rt_ld           : std_logic; -- dma-rep-one-adder: REP_target loads this clock
      variable rt_keep         : std_logic; -- dma-rep-one-adder: add to the old target (else to 0)
      variable rt_add          : integer range 0 to 63; -- dma-rep-one-adder: the addend
      variable request_madr   : std_logic;
      variable selected_madr  : unsigned(23 downto 0);
      variable madr_ld         : std_logic; -- dma-madr-ena: D_MADR loads this clock
      variable madr_sel        : unsigned(1 downto 0); -- dma-madr-ena: 00 trig, 01 +-4, 10 list end, 11 next node
      variable rep_upd         : std_logic;
      variable ram_step        : unsigned(22 downto 0);
      variable chop_ld         : std_logic; -- dma-compact
      variable chop_cm1        : unsigned(7 downto 0);
   begin
      if rising_edge(clk1x) then

         madr_we := '0'; madr_wa := 0; madr_wd := (others => '0');
         bcr_we  := '0'; bcr_wa  := 0; bcr_wd  := (others => '0');
         bus_madr_we := '0'; bus_bcr_we := '0';
         request_madr := '0';
         chcr_we := '0'; chcr_wa := 0; chcr_wd := (others => '0');
         chop_ld := '0'; chop_cm1 := (others => '0');

         gpuDrawMeta <= gpu_dmaDrawActive;
         gpuDrawSync <= gpuDrawMeta;
         fifoIn_reset  <= '0';
         fifoOut_reset <= '0';
         
         fifoOut_Wr    <= '0';
         
         fifoIn_Valid   <= fifoIn_Rd;
         fifoIn_Valid_1 <= fifoIn_Valid;
      
         if (cpuPaused = '1') then
            REP_counter <= REP_counter + 1;
         else
            REP_counter <= 0;
         end if;
         
         errorCHOP      <= '0';
         rep_upd := '0'; rep_add := 0;
         dw_ld := '0'; -- dma-devwrite-ena
         rt_ld := '0'; rt_keep := '0'; rt_add := 0; -- dma-rep-one-adder
         madr_ld := '0'; madr_sel := "00"; -- dma-madr-ena
         errorDMACPU    <= '0';
         errorDMAFIFO   <= '0';
      
         fifoOut_NearFull  <= fifoOut_NearFull_3x;
         fifoOut_NearEmpty <= fifoOut_NearEmpty_3x;
      
         if (reset = '1') then
            gpuEmptyNodePending <= '0';
            spuShortWrite <= '0';
            spuWriteBurst <= '0';
            spuWriteLong <= '0';
            spuWriteHalfPhase <= '0';
            spuWriteDebt <= (others => '0');
         
            if (loading_savestate = '0') then

               for i in 0 to 6 loop
                  dmaArray(i).D_CHCR            <= (others => '0');
                  dmaArray(i).request           <= '0';
                  dmaArray(i).requestsPending   <= '0';
                  dmaArray(i).timeupPending     <= '0';
                  dmaArray(i).channelOn         <= '0';
                  chopHold(i)                   <= '0';
               end loop;
               
               madrValid      <= (others => '0');
               chcrValid      <= (others => '0');
               bcrValid       <= (others => '0');
               DPCR           <= x"07654321";
               DICR           <= (others => '0');
               DICR_IRQs      <= (others => '0');
                  
               isOn           <= '0';
               activeChannel  <= 0;
               paused         <= '0';
               gpupaused      <= '0';
            
            end if;
            
            dmaState       <= OFF; hint_off <= '1';
            gpuDrawMeta    <= '0';
            gpuDrawSync    <= '0';
            autoread       <= '0';
            fifoIn_reset   <= '1';
            fifoOut_reset  <= '1';
            irqOut         <= '0';
            triggerDMA     <= (others => '0');
            
            for i in 0 to 6 loop
               dmaArray(i).chopwaiting       <= '0';
            end loop;
            
         elsif (SS_wren = '1') then
         
               for i in 0 to 6 loop
                  if (to_integer(SS_Adr) = (19 + i)) then dmaArray(i).request           <= SS_DataWrite(8);                     end if;
                  if (to_integer(SS_Adr) = (19 + i)) then dmaArray(i).requestsPending   <= SS_DataWrite(9);                     end if;
                  if (to_integer(SS_Adr) = (19 + i)) then dmaArray(i).timeupPending     <= SS_DataWrite(10);                    end if;
                  if (to_integer(SS_Adr) = (19 + i)) then dmaArray(i).channelOn         <= SS_DataWrite(11);                    end if;
               end loop;
               
               if (to_integer(SS_Adr) = 26) then DPCR           <= unsigned(SS_DataWrite);                           end if;
               if (to_integer(SS_Adr) = 27) then DICR           <= unsigned(SS_DataWrite(23 downto 0));              end if;
               if (to_integer(SS_Adr) = 27) then DICR_IRQs      <= unsigned(SS_DataWrite(30 downto 24));             end if;
                                                                                                                    
               if (to_integer(SS_Adr) =  4) then isOn           <= SS_DataWrite(8);                                  end if;
               if (to_integer(SS_Adr) =  2) then activeChannel  <= to_integer(unsigned(SS_DataWrite(18 downto 16))); end if;
               if (to_integer(SS_Adr) =  4) then paused         <= SS_DataWrite(9);                                  end if;
               if (to_integer(SS_Adr) =  4) then gpupaused      <= SS_DataWrite(10);                                 end if;

         elsif (ce = '1') then
         
            irqOut               <= '0';
            vEn := DICR(22 downto 16); vMaster := DICR(23); vForce := DICR(15); vIRQs := DICR_IRQs; -- dma-irq-edge-seq
            ram_ena              <= '0';
            
            DMA_MDEC_writeEna    <= '0';
            DMA_GPU_writeEna     <= '0';
            DMA_SPU_writeEna     <= '0';           
            if (fifoIn_Valid_1 = '1' and DMA_SPU_writeEna = '1') then
               DMA_SPU_writeEna <= '1';
               DMA_SPU_write    <= fifoIn_Dout(31 downto 16);
            end if;
         
            bus_dataRead         <= (others => '0');

            channel := to_integer(unsigned(bus_addr(6 downto 4)));
            
            dmaArray(0).request <= mdec_dmaWriteRequest;
            dmaArray(1).request <= mdec_dmaReadRequest;
            dmaArray(2).request <= gpu_dmaRequest;
            dmaArray(3).request <= '1';
            dmaArray(4).request <= spu_dmaRequest;
            dmaArray(5).request <= '0';
            dmaArray(6).request <= '1';
            
            if (dmaArray(4).channelOn = '0') then
               spuWriteDebt <= (others => '0');
               spuWriteHalfPhase <= '0';
            elsif (spuShortWrite = '1' and DMA_SPU_writeEna = '1') then
               spuWriteHalfPhase <= not spuWriteHalfPhase;
               if (spuWriteDebt <= 2013) then
                  spuWriteDebt <= spuDebtSum;
               end if;
            elsif (spuWriteDebt > 0) then
               spuWriteDebt <= spuDebtSum;
            end if;

            -- triggers from modules
            triggerDMA <= (others => '0');
            if (dmaArray(0).D_CHCR(28) = '1' or mdec_dmaWriteRequest = '1')  then triggerDMA(0) <= '1'; end if;
            if (dmaArray(1).D_CHCR(28) = '1' or mdec_dmaReadRequest = '1')   then triggerDMA(1) <= '1'; end if;
            if (dmaArray(2).D_CHCR(28) = '1' or gpu_dmaRequest = '1')        then triggerDMA(2) <= '1'; end if;
            if (dmaArray(3).D_CHCR(28) = '1')                                then triggerDMA(3) <= '1'; end if;
            if (spu_dmaRequest = '0') then -- prepare_dma_ps1_timing: a PS1 answers the SPU's request 32 cycles late
               spuReqHeld <= 0;
            elsif (spuReqHeld < 32) then
               spuReqHeld <= spuReqHeld + 1;
            end if;
            if (dmaArray(4).D_CHCR(28) = '1') then
               triggerDMA(4) <= '1';
            elsif (dmaArray(4).channelOn = '1' and spuShortWrite = '1') then
               if (spu_dmaWriteSpace = '1' and
                   ((spuWriteBurst = '0' and spuWriteDebt <= 48) or
                    (spuWriteBurst = '1' and spuWriteDebt <= 16))) then
                  triggerDMA(4) <= '1';
               end if;
            elsif (spu_dmaRequest = '1' and spuReqHeld = 32) then
               triggerDMA(4) <= '1';
            end if;
            if (dmaArray(6).D_CHCR(28) = '1')                                then triggerDMA(6) <= '1'; end if;
            
            -- bus read
            if (bus_read = '1') then
               if (channel < 7) then
                  case (bus_addr(3 downto 2)) is
                     when "00" => bus_dataRead <= x"00" & std_logic_vector(bus_MADR);
                     when "01" => bus_dataRead <= std_logic_vector(bus_BCR); 
                     when "10" => bus_dataRead <= std_logic_vector(chcrExpand(bus_CHCRs, dmaArray(channel).D_CHCR(24), dmaArray(channel).D_CHCR(28)));
                     when others => bus_dataRead <= (others => '1');
                  end case;
               else
                  case (bus_addr(3 downto 2)) is
                     when "00" => bus_dataRead <= std_logic_vector(DPCR);
                     when "01" => bus_dataRead <= std_logic_vector(DICR_readback); 
                     when others => bus_dataRead <= (others => '1');
                  end case;
               end if;
            end if;

            -- bus write
            if (bus_write = '1') then
               if (channel < 7) then
                  case (bus_addr(3 downto 2)) is
                     when "00" => madr_we := '1'; madr_wa := channel; madr_wd := unsigned(bus_dataWrite(23 downto 0)); bus_madr_we := '1';
                     when "01" => bcr_we := '1'; bcr_wa := channel; bcr_wd := unsigned(bus_dataWrite); bus_bcr_we := '1';
                     when "10" =>  -- todo: channel 6 has only 3 r/w bits
                        chcr_we := '1'; chcr_wa := channel; chcr_wd := chcrPack(unsigned(bus_dataWrite));
                        if (channel = 6) then -- prepare_dma_otc: OTC stores bit 30 only, bit 1 reads 1
                           chcr_wd := chcrPack(unsigned(bus_dataWrite) and x"40000000") or to_unsigned(2, 13);
                        end if;
                        dmaArray(channel).D_CHCR(          24) <= bus_dataWrite(24);
                        dmaArray(channel).D_CHCR(          28) <= bus_dataWrite(28);
                        if (bus_dataWrite(24) = '0') then
                           dmaArray(channel).channelOn <= '0';
                           chopHold(channel) <= '0';
                        end if;
                        triggerDMA(channel) <= '0';
                        
                        if (channel = 2 and bus_dataWrite(10 downto 9) = "10") then
                           -- dma-compact: a running ch2 wait that ticks now keeps its deadline
                           if (dmaArray(2).chopwaiting = '0' or cpuPaused = '1') then
                              dmaArray(2).chopwaiting  <= '1';
                              dmaArray(2).chopdeadline <= chopAdd(chop_now, x"02", not cpuPaused); -- dma-list-ps1: SCPH-5502 list start
                           end if;
                        end if;
                        
                     when others => null;
                  end case;
               else
                  case (bus_addr(3 downto 2)) is
                     when "00" => 
                        DPCR       <= unsigned(bus_dataWrite);
                     when "01" => 
                        DICR( 5 downto  0) <= unsigned(bus_dataWrite(5 downto 0));
                        DICR(14 downto  6) <= (14 downto 6 => '0');
                        DICR(          15) <= bus_dataWrite(15);
                        DICR(23 downto 16) <= unsigned(bus_dataWrite(23 downto 16));
                        DICR_IRQs          <= DICR_IRQs and (not unsigned(bus_dataWrite(30 downto 24)));
                        vEn := unsigned(bus_dataWrite(22 downto 16)); vMaster := bus_dataWrite(23); vForce := bus_dataWrite(15); -- dma-irq-edge-seq
                        vIRQs := DICR_IRQs and (not unsigned(bus_dataWrite(30 downto 24)));
                        -- dma-irq-edge, dma-irq-any-flag: IRQ when this write turns the master flag (bit 31) on: force, or master with a flag pending
                        if (DICR_readback(31) = '0' and (bus_dataWrite(15) = '1' or (bus_dataWrite(23) = '1' and
                            (DICR_IRQs and not unsigned(bus_dataWrite(30 downto 24))) /= "0000000"))) then
                           irqOut <= '1';
                        end if;
                     when others => null;
                  end case;
               end if;
            end if;
             
            -- DMA ordering is held channel first, then DPCR priority, then highest channel on a tie.
            triggerNew := '0';
            triggerOn  := '0';
            trigCh     := 0;
            if (dmaState = OFF and bus_write = '0' and (bus_read = '0' or
                (gpuEmptyNodePending = '1' and bus_addr(6 downto 2) = "01010" and
                 dmaArray(2).D_CHCR(24) = '1'))) then
               for i in 0 to 6 loop
                  channel_on(i) := dmaArray(i).channelOn;
                  held(i) := chopHold(i) and channel_on(i);
                  real_req(i) := triggerDMA(i) and not dmaArray(i).chopwaiting;
                  eligible(i) := held(i) or
                     (real_req(i) and ((DPCR(i*4+3) and dmaArray(i).D_CHCR(24)) or channel_on(i)));
                  prefer2(i) := held(i) or not DPCR(i*4+2);
                  prefer1(i) := held(i) or not DPCR(i*4+1);
                  prefer0(i) := held(i) or not DPCR(i*4);
               end loop;
               best := prefer_dma(prefer_dma(prefer_dma(prefer_dma(eligible, held), prefer2), prefer1), prefer0);
               winner(6) := best(6);
               for i in 0 to 5 loop
                  winner(i) := best(i) and not any_set(best(6 downto i+1));
               end loop;
               -- A held channel can win without issuing, keeping lower-ranked channels blocked.
               issuing := winner and real_req;
               triggerNew := any_set(issuing);
               triggerOn  := any_set(issuing and channel_on);
               winner_index(2) := any_set(issuing(6 downto 4));
               winner_index(1) := issuing(6) or issuing(3) or issuing(2);
               winner_index(0) := issuing(5) or issuing(3) or issuing(1);
               trigCh := to_integer(winner_index);
            end if;
            -- During the poll, register only the existing winning DMA2 resume.
            if (bus_read = '1' and (trigCh /= 2 or triggerOn = '0')) then
               triggerNew := '0';
            end if;
            if (triggerNew = '1') then triggerchannel <= trigCh; end if;
            dmaRequest <= triggerNew;
            dmaResume  <= triggerNew and triggerOn; -- dma-fresh-gate
            
            -- accu
            if (DMA_CD_readEna = '1') then
               case (wordAccu) is
                  when 0 => wordAccu <= 3; 
                  when 1 => wordAccu <= 0; DMA_CD_read_accu(23 downto 16) <= DMA_CD_read;
                  when 2 => wordAccu <= 1; DMA_CD_read_accu(15 downto  8) <= DMA_CD_read;
                  when 3 => wordAccu <= 2; DMA_CD_read_accu( 7 downto  0) <= DMA_CD_read;
                  when others => null;
               end case;
            end if;
            
            if (DMA_SPU_readEna = '1') then
               spuReadPrevious <= DMA_SPU_read;
               case (wordAccu) is
                  when 0 => wordAccu <= 1; 
                  when 1 => wordAccu <= 0; DMA_CD_read_accu(15 downto 0) <= spuReadBus; -- dma-compact: shared accu
                  when others => null;
               end case;
            end if;
            
            -- chopping wait
            if (cpuPaused = '0') then -- dma-compact: one tick counter, a deadline per channel
               chop_now <= chop_now + 1;
            end if;
            for i in 0 to 6 loop
               if (dmaArray(i).chopwaiting = '1' and cpuPaused = '0' and dmaArray(i).chopdeadline = chop_now) then
                  dmaArray(i).chopwaiting   <= '0';
               end if;
            end loop;
            
            if (dmaState /= OFF and (bus_write = '1' or bus_read = '1')) then
               errorDMACPU <= '1';
            end if;
            
            if (fifoIn_Full = '1' or fifoOut_Full = '1') then
               errorDMAFIFO <= '1';
            end if;
            
            
            if (dmaState = WORKING and TURBO_CACHE = '1' and toDevice = '0') then
               dmaStallCPU <= '1';
            elsif (fifoOut_Empty = '1') then
               dmaStallCPU <= '0';
            end if;
            
            case (dmaState) is
            
               when OFF => 
                  fifoIn_reset    <= '1';

                  
                  if (dmaRequest = '1' and canDMA = '1') then
                     gpuEmptyNodePending <= '0';
                     dmaArray(triggerchannel).requestsPending <= '0';
                     dmaArray(triggerchannel).timeupPending   <= '0';
                     dmaArray(triggerchannel).D_CHCR(28)      <= '0';
                     dmaArray(triggerchannel).channelOn       <= '1';
                     chopHold(triggerchannel) <= '0';
                     
                     dmaState      <= STARTING; hint_off <= '0';
                     isOn          <= '1';
                     activeChannel <= triggerchannel;
                     
                     if (dmaArray(triggerchannel).channelOn = '0') then -- dma-refresh-carry: a resumed chop/block keeps the count
                        REP_refresh   <= 0;
                     end if;
                     
                     dmaSettings.D_CHCR <= chcrExpand(trig_CHCRs, dmaArray(triggerchannel).D_CHCR(24), dmaArray(triggerchannel).D_CHCR(28));
                     madr_ld := '1'; madr_sel := "00"; -- dma-madr-ena: trig_MADR
                     dmaSettings.D_BCR  <= trig_BCR;
                     
                     if (trig_CHCRs(0) = '1') then
                        ram_ena  <= '1';
                        request_madr := '1';
                     end if;
                     

                  end if;
               
               when STARTING =>
                  spuReadPrevious <= x"FFFF";
                  if (activeChannel = 4) then
                     spuShortWrite <= '0';
                     spuWriteBurst <= '0';
                     spuWriteLong <= '0';
                     if (toDevice = '1' and dmaSettings.D_CHCR(10 downto 9) = "01" and
                         spu_timing_on = '1' and spu_timing_value = 0) then
                        case dmaSettings.D_BCR(15 downto 0) is
                           when x"0001" | x"0002" => spuShortWrite <= '1';
                           when x"0004" | x"0008" => spuShortWrite <= '1'; spuWriteBurst <= '1';
                           when x"0010" => spuShortWrite <= '1'; spuWriteBurst <= '1'; spuWriteLong <= '1';
                           when others => null;
                        end case;
                     end if;
                  end if;

                  wordAccu     <= 0;
                  if (activeChannel = 3) then
                     wordAccu <= 3;
                  end if;
                  if (activeChannel = 4) then
                     wordAccu <= 1;
                  end if;
                  
                  useDataDirect <= '0';
                  if (activeChannel = 0 or activeChannel = 2) then
                     useDataDirect <= '1';
                  end if;
                  
                  REP_required <= '1';
                  if (toDevice = '0') then
                     rt_ld := '1'; rt_keep := '0'; rt_add := 3; -- dma-rep-one-adder: const
                     if (activeChannel = 3) then
                        rt_ld := '1'; rt_keep := '0'; rt_add := 2; -- dma-rep-one-adder: const
                     end if;
                     if (activeChannel = 4) then
                        rt_ld := '1'; rt_keep := '0'; rt_add := 2; -- dma-rep-one-adder: const
                     end if;
                  else
                     rt_ld := '1'; rt_keep := '0'; rt_add := 3; -- dma-rep-one-adder: const
                     if (activeChannel = 4) then
                        rt_ld := '1'; rt_keep := '0'; rt_add := 5; -- dma-rep-one-adder: const
                     end if;
                     if (activeChannel = 2 and dmaSettings.D_CHCR(10 downto 9) = "01" and dmaSettings.D_BCR(15 downto 4) = 0) then -- dma-gpu-block-floor: GPU request-mode block floor BS + 5 (+5)
                        rt_ld := '1'; rt_keep := '0'; rt_add := 5;
                     end if;
                  end if;
                  
                  if (dmaSettings.D_CHCR(8) = '1' and activeChannel /= 3 and activeChannel /= 6) then
                     errorCHOP <= '1';
                  end if;
                  
                  case (dmaSettings.D_CHCR(10 downto 9)) is
                     when "00" => -- manual
                        if (dmaSettings.D_CHCR(8) = '1') then -- chopping
                           wordcount      <= resize(chopsize, 17);
                           requiredDwords <= to_integer(chopsize);
                           if (dmaSettings.D_BCR(15 downto 0) = 0) then
                              dmaSettings.D_BCR(16 downto 0) <= '0' & chopd(15 downto 0);   -- dma-lean1
                           elsif (chopd(16) = '0') then   -- dma-lean1: BCR >= chopsize (= is the same as the else)
                              dmaSettings.D_BCR(15 downto 0) <= chopd(15 downto 0);
                           else
                              wordcount                                  <= '0' & dmaSettings.D_BCR(15 downto 0);
                              requiredDwords                             <= to_integer(dmaSettings.D_BCR(15 downto 0));
                              dmaSettings.D_BCR(15 downto 0)             <= (others => '0');
                           end if;
                        else
                           if (dmaSettings.D_BCR(15 downto 0) = 0) then
                              wordcount <= '1' & x"0000";
                              requiredDwords <= 16#10000#;
                           else
                              wordcount      <= '0' & dmaSettings.D_BCR(15 downto 0);
                              requiredDwords <= to_integer(dmaSettings.D_BCR(15 downto 0));
                           end if;
                        end if;
                     
                     when "01" => -- request
                        wordcount      <= '0' & dmaSettings.D_BCR(15 downto 0);
                        requiredDwords <= to_integer(dmaSettings.D_BCR(15 downto 0));
                     
                     when others => null;
                  end case;
                  
                  if (toDevice = '0') then -- from device -> can start immidiatly
                     case (dmaSettings.D_CHCR(10 downto 9)) is
                        when "00" => -- manual
                           dmaState    <= WORKING; hint_off <= '0';
                        
                        when "01" => -- request
                           dmaState    <= WORKING; hint_off <= '0';
                           
                        when "10" => -- linked list -> forbidden
                           dmaState <= OFF; hint_off <= '1';
                           isOn     <= '0';
                        
                        when others => 
                           dmaState <= OFF; hint_off <= '1';
                           isOn     <= '0';
                     end case;
                  else
                     case (dmaSettings.D_CHCR(10 downto 9)) is
                        when "00" => -- manual
                           dmaState    <= WORKING; hint_off <= '0';
                           autoread    <= '1';
                        
                        when "01" => -- request
                           dmaState    <= WORKING; hint_off <= '0';
                           autoread    <= '1';
                        
                        when "10" => -- linked list
                           dmaState    <= READHEADER; hint_off <= '0';
                        
                        when others => 
                           dmaState <= OFF; hint_off <= '1';
                           isOn     <= '0';
                     end case;
                  end if;
               
               when READHEADER =>
                  if (dma_wr = '1') then
                     nextAddr  <= dma_data(23 downto 0);
                     if (dma_data(31 downto 24) = x"01") then
                        linkedNodeSingle <= '1';
                     else
                        linkedNodeSingle <= '0';
                     end if;
                     listPayload <= '0'; -- store-slot: this node's size
                     if (unsigned(dma_data(31 downto 24)) > 0) then
                        listPayload <= '1';
                        madr_ld := '1'; madr_sel := "01"; -- dma-madr-ena: madr_pm4
                        dmaState           <= WORKING; hint_off <= '0'; 
                        rt_ld := '1'; rt_keep := '0'; rt_add := 8; -- dma-rep-one-adder: const
                        if (dma_data(23) = '1') then   -- dma-list-end: the last node's payload ends 2 clocks earlier
                           rt_add := 6;
                        end if;
                        wordcount          <= "0" & x"00" & unsigned(dma_data(31 downto 24)); 
                        if (dma_data(23) = '1' and toDevice = '1') then   -- dma-list-end: IRQ at the end-marked header
                           if (vForce = '1' or (vMaster = '1' and vIRQs /= "0000000")) then v31mid := '1'; else v31mid := '0'; end if; -- dma-irq-edge-seq
                           if (vEn(activeChannel) = '1') then -- dma-irq-edge-seq: the enable the write left
                              DICR_IRQs(activeChannel) <= '1';
                              if (vMaster = '1' and v31mid = '0') then   -- dma-irq-edge, dma-irq-edge-seq: bit 31 turns on after the write
                                 irqOut <= '1';
                              end if;
                           end if;
                        end if;
                        requiredDwords     <= to_integer(unsigned(dma_data(31 downto 24))) + 1;
                        if (requestedDwords < (to_integer(unsigned(dma_data(31 downto 24))) + 1)) then
                           autoread        <= '1';
                           ram_ena         <= '1';
                        end if;
                     elsif (dma_data(23) = '1' or toDevice = '0') then
                        dmaState <= STOPPING; hint_off <= '0';
                        if (toDevice = '1') then -- prepare_dma_ps1_timing: PS1 time for a list ending on an empty node
                           rt_ld := '1'; rt_keep := '1'; rt_add := 3; -- dma-rep-one-adder: list end +3
                           REP_required <= '1';
                        end if;
                        if (vForce = '1' or (vMaster = '1' and vIRQs /= "0000000")) then v31mid := '1'; else v31mid := '0'; end if; -- dma-irq-edge-seq
                        if (vEn(activeChannel) = '1') then -- dma-irq-edge-seq: the enable the write left
                           DICR_IRQs(activeChannel) <= '1';
                           if (vMaster = '1' and v31mid = '0') then   -- dma-irq-edge, dma-irq-edge-seq: bit 31 turns on after the write
                              irqOut <= '1';
                           end if;
                        end if;
                     else
                        madr_ld := '1'; madr_sel := "10"; -- dma-madr-ena: list end
                        if (activeChannel = 2) then gpuEmptyNodePending <= '1'; end if;
                        -- The returned header gives the next page before the chop window ends.
                        request_madr := '1';
                        dmaState    <= PAUSING; hint_off <= '0';
                        paused      <= '1';
                        dmaArray(activeChannel).chopwaiting   <= '1';
                        chop_ld := '1'; chop_cm1 := x"02"; -- dma-compact
                     end if;
                  end if;
               
               when CHAINNEXT =>
                  autoread <= '0';
                  ram_ena <= '0';
                  if (linkedExtraWords > 0) then
                     if (dma_wr = '1') then
                        linkedExtraWords <= linkedExtraWords - 1;
                     end if;
                  elsif (dmaArray(2).D_CHCR(24) = '0') then
                     dmaState <= PAUSING; hint_off <= '0';
                     paused <= '1';
                     dmaArray(activeChannel).chopwaiting <= '0';
                  else
                     dmaState <= READHEADER; hint_off <= '0';

                     requiredDwords <= 1;
                     ram_Adr <= nextAddr(22 downto 2) & "00";
                     ram_ena <= '1';
                  end if;

               when SLOWDOWN =>
                  if (slowcnt > 0) then
                     slowcnt <= slowcnt - 1;
                  else
                     dmaState <= WORKING; hint_off <= '0';
                  end if;
               
               when WORKING =>
                  if (fifoIn_Valid = '1' or (useDataDirect = '1' and dma_wr = '1') or (toDevice = '0' and fifoOut_NearFull = '0' and wordAccu = 0 and readStall = '0')) then
                     rep_upd := '1'; rep_add := 1;
                     -- dma-compact din-one: address and data on the data step; used only under fifoOut_Wr
                     fifoOut_Din(52 downto 32) <= std_logic_vector(dmaSettings.D_MADR(22 downto 2));
                     case (activeChannel) is
                        when 1 => fifoOut_Din(31 downto 0) <= DMA_MDEC_read;
                                  fifoOut_Din(52 downto 32) <= std_logic_vector(dmaSettings.D_MADR(22 downto 2) + unsigned(resize(mdec_readOffset, 21)));   -- mdec-ps1-buffering
                        when 3 => fifoOut_Din(31 downto 0) <= DMA_CD_read & DMA_CD_read_accu;
                        when 4 => fifoOut_Din(31 downto 0) <= spuReadBus & DMA_CD_read_accu(15 downto 0);
                        when 6 =>
                           if (wordcount = 1) then
                              fifoOut_Din(31 downto 0) <= x"00FFFFFF";
                           else
                              fifoOut_Din(31 downto 0) <= x"00" & std_logic_vector(madr_pm4(23 downto 2)) & "00";
                           end if;
                        when others => fifoOut_Din(31 downto 0) <= DMA_GPU_read;
                     end case;
                     case (activeChannel) is
                     
                        when 0 =>
                           if (toDevice = '1') then
                              DMA_MDEC_writeEna <= '1'; 
                              dw_ld := '1'; -- dma-devwrite-ena
                           else
                              report "read from MDEC in not possible" severity failure;
                           end if;
                        
                        when 1 =>
                           if (toDevice = '0') then
                              fifoOut_Wr                <= not dmaSettings.D_MADR(23);
                           else
                              report "write to MDEC out not possible" severity failure;
                           end if;
                     
                        when 2 =>
                           if (toDevice = '1') then
                              DMA_GPU_writeEna  <= '1'; 
                              dw_ld := '1'; -- dma-devwrite-ena
                           else
                              fifoOut_Wr                <= not dmaSettings.D_MADR(23);
                           end if;
                           
                        when 3 =>
                           if (toDevice = '0') then
                              fifoOut_Wr                <= not dmaSettings.D_MADR(23);
                           end if;
                           
                        when 4 =>
                           REP_required <= '1';
                           rep_add := 4;
                           if (toDevice = '1') then
                              DMA_SPU_writeEna  <= '1';
                              DMA_SPU_write     <= fifoIn_Dout(15 downto 0);
                           else
                              fifoOut_Wr                <= not dmaSettings.D_MADR(23);
                           end if;
                           
                        when 6 =>
                           if (toDevice = '0') then
                              fifoOut_Wr                <= not dmaSettings.D_MADR(23);
                           end if;
                     
                        when others => report "DMA channel not implemented" severity failure; 
                     end case;
                     
                     if (ram8mb = '0') then
                        fifoOut_Din(52 downto 51) <= "00";
                     end if;
                     
                     madr_ld := '1'; madr_sel := "01"; -- dma-madr-ena: madr_pm4
                     
                     -- timing when hitting new bank
                     if (wordcount > 1) then
                        if (directionNeg = '1')  then 
                           if (dmaSettings.D_MADR(9 downto 2) = x"00") then
                              if (toDevice = '1') then
                                 rep_add := 5;
                              else
                                 rep_add := 6;
                              end if;
                              REP_required <= '1';
                           end if;
                        else
                           if (dmaSettings.D_MADR(9 downto 2) = x"FF") then
                              if (toDevice = '1') then
                                 rep_add := 5;
                              else
                                 rep_add := 6;
                              end if;
                              REP_required <= '1';
                           end if;
                        end if;
                     end if;
                     
                     -- timing for sdram refresh
                     if (REP_refresh /= 127) then REP_refresh <= REP_refresh + 1; end if;   -- mdec-ps1-buffering (">= 100" below sets 0)
                     if (REP_refresh >= 100) then
                        REP_refresh  <= 0;
                        rep_add := 6;
                        REP_required <= '1';
                     end if;
                  
                     -- special timings
                     if (activeChannel = 4 and spu_timing_on = '1' and spu_timing_value > 0) then
                        rep_add := 4 + (to_integer(spu_timing_value) * 2);
                        REP_required <= '1';
                     end if;
                     
                     if (ignoreCDTiming = '0' and activeChannel = 3) then
                        REP_required <= '1';
                        addtime := 24;
                        if (cd_memctrl(8) = '1') then
                           if (wordcount > 1 and com0_delay > 0) then
                              addtime := addtime + to_integer(com0_delay) - 1;
                           end if;
                        end if;
                        if (REP_refresh >= 100) then
                           addtime := addtime + 6;
                        end if;
                        rep_add := addtime;
                     end if; 
                  
                     checkIRQ := '0';
                     wordcount <= wordcount - 1;
                     if (wordcount <= 1) then
                        case (dmaSettings.D_CHCR(10 downto 9)) is
                           when "00" => -- manual
                              if (dmaSettings.D_CHCR(8) = '1' and dmaSettings.D_BCR(15 downto 0) > 0) then
                                 dmaState <= PAUSING; hint_off <= '0';
                                 dmaArray(activeChannel).chopwaiting   <= '1';
                                 chop_ld := '1'; chop_cm1 := chopwaitmask; -- dma-compact
                                 dmaArray(activeChannel).D_CHCR(28)    <= '1';
                                 chopHold(activeChannel) <= '1';
                              else
                                 checkIRQ := '1';
                                 dmaState <= STOPPING; hint_off <= '0';
                              end if;
                                 
                           when "01" => -- request
                              dmaSettings.D_BCR(31 downto 16) <= dmaSettings.D_BCR(31 downto 16) - 1;   -- dma-blocks-bcr
                              if (dmaSettings.D_BCR(31 downto 16) = 1) then   -- dma-blocks-bcr: was blocksleft = 0
                                 dmaState <= STOPPING; hint_off <= '0';
                                 checkIRQ := '1';
                              else
                                 dmaState <= PAUSING; hint_off <= '0';
                                 dmaArray(activeChannel).chopwaiting   <= '1';
                                 chop_ld := '1'; chop_cm1 := x"01"; -- dma-compact
                              end if;
                           
                           when "10" => -- linked list
                              madr_ld := '1'; madr_sel := "11"; -- dma-madr-ena: next node
                              if (nextAddr(23) = '1') then
                                 if (toDevice = '0') then checkIRQ := '1'; end if;   -- dma-list-end: raised at the header
                                 dmaState <= STOPPING; hint_off <= '0';
                              elsif (activeChannel = 2 and toDevice = '1' and
                                     linkedNodeSingle = '1' and gpu_dmaRequest = '1' and
                                     gpuDrawSync = '1' and
                                     dmaArray(2).D_CHCR(24) = '1' and
                                     requestedDwords <= 5) then -- november-single-size: requiredDwords = 2 here
                                 dmaState <= CHAINNEXT; hint_off <= '0';
                                 autoread <= '0';
                                 ram_ena <= '0';
                                 if (requestedDwords > 2) then
                                    linkedExtraWords <= requestedDwords - 2;
                                 else
                                    linkedExtraWords <= 0;
                                 end if;
                              else
                                 dmaState <= PAUSING; hint_off <= '0';
                                 paused   <= '1';
                                 dmaArray(activeChannel).chopwaiting   <= '1';
                                 chop_ld := '1'; chop_cm1 := x"03"; -- dma-compact; dma-list-ps1: a payload node chains 2 clocks later
                              end if;
                           
                           when others => null;
                        end case;
                     else
                        -- todo: slowdown for SPU read
                        if (activeChannel = 4 and toDevice = '1') then -- SPU access is 4 cycles per 32bit
                           slowcnt  <= 1;
                           dmaState <= SLOWDOWN; hint_off <= '0';
                        end if;
                        if (activeChannel = 3 and toDevice = '0' and ignoreCDTiming = '1') then -- CD access; dma-cd-rep-only: with CD timing on, REP charges the word
                           slowcnt  <= 24;
                           dmaState <= SLOWDOWN; hint_off <= '0';
                        end if;
                     end if;
                     
                     if (checkIRQ = '1') then
                        if (vForce = '1' or (vMaster = '1' and vIRQs /= "0000000")) then v31mid := '1'; else v31mid := '0'; end if; -- dma-irq-edge-seq
                        if (vEn(activeChannel) = '1') then -- dma-irq-edge-seq: the enable the write left
                           DICR_IRQs(activeChannel) <= '1';
                           if (vMaster = '1' and v31mid = '0') then   -- dma-irq-edge, dma-irq-edge-seq: bit 31 turns on after the write
                              irqOut <= '1';
                           end if;
                        end if;
                     end if;
                     
                  else
                     if (dmaSettings.D_CHCR(8) = '0' or dmaSettings.D_CHCR(10 downto 9) /= "00") then -- dma-refresh-chop-words
                        if (REP_refresh = 127) then REP_refresh <= 0; else REP_refresh <= REP_refresh + 1; end if;   -- mdec-ps1-buffering
                     end if;
                  
                     if (REP_counter >= REP_target) then
                        REP_required <= '0';
                     end if;
                     
                     if (ignoreCDTiming = '0' and activeChannel = 3 and cd_memctrl(8) = '1' and com0_delay > 0) then
                        rep_upd := '1'; rep_add := to_integer(com0_delay) - 1;
                     end if;
                     
                  end if;
               
               when STOPPING =>
                  listPayload <= '0'; -- store-slot: list (or transfer) ends
                  autoread <= '0';
                  if (fifoOut_NearEmpty = '1') then
                     if (TURBO = '1' or REP_required = '0' or REP_counter >= REP_target) then
                        dmaState   <= OFF; hint_off <= '1';
                        isOn       <= '0';
                        -- synthesis translate_off
                        assert bus_madr_we = '0' and bus_bcr_we = '0'
                           report "DMA writeback coincides with a guest register write" severity failure;
                        -- synthesis translate_on
                        madr_we := '1'; madr_wa := activeChannel; madr_wd := dmaSettings.D_MADR;
                        bcr_we  := '1'; bcr_wa  := activeChannel; bcr_wd  := dmaSettings.D_BCR;
                        dmaArray(activeChannel).D_CHCR(24) <= '0';
                        dmaArray(activeChannel).channelOn  <= '0';
                     end if;
                  end if;
               
               when PAUSING =>
                  autoread <= '0';
                  if (fifoOut_NearEmpty = '1') then
                     if (TURBO = '1' or REP_required = '0' or REP_counter >= REP_target) then
                        dmaState   <= OFF; hint_off <= '1';
                        isOn       <= '0';
                        -- synthesis translate_off
                        assert bus_madr_we = '0' and bus_bcr_we = '0'
                           report "DMA writeback coincides with a guest register write" severity failure;
                        -- synthesis translate_on
                        madr_we := '1'; madr_wa := activeChannel; madr_wd := dmaSettings.D_MADR;
                        bcr_we  := '1'; bcr_wa  := activeChannel; bcr_wd  := dmaSettings.D_BCR;
                     end if;
                  end if;
            
            end case;

            -- A new channel-2 setup cancels the special eligibility.
            if (bus_write = '1' and channel = 2) then gpuEmptyNodePending <= '0'; end if;

            if (chop_ld = '1') then -- dma-compact: one adder for the state machine's wait loads
               dmaArray(activeChannel).chopdeadline <= chopAdd(chop_now, chop_cm1, not cpuPaused);
            end if;

            if (dw_ld = '1') then -- dma-devwrite-ena: one enable
               dev_write <= dma_data;
            end if;
            if (rep_upd = '1') then
               rt_ld := '1'; rt_keep := '1'; rt_add := rep_add; -- dma-rep-one-adder: wins over a constant this clock
            end if;
            if (rt_ld = '1') then -- dma-rep-one-adder: one adder, the old value gated into it
               if (rt_keep = '1') then
                  REP_target <= REP_target + rt_add;
               else
                  REP_target <= 0 + rt_add;
               end if;
            end if;

            if (madr_ld = '1') then -- dma-madr-ena: one enable, one data mux
               case madr_sel is
                  when "00"   => selected_madr := trig_MADR;
                  when "01"   => selected_madr := madr_pm4;
                  when "10"   => selected_madr := unsigned(dma_data(23 downto 0));
                  when others => selected_madr := unsigned(nextAddr);
               end case;
               dmaSettings.D_MADR <= selected_madr;
               if request_madr = '1' then
                  ram_Adr <= std_logic_vector(selected_madr(22 downto 2)) & "00";
               end if;
            end if;

--##############################################################
--############################### ram read handling
--##############################################################
            
            if (dma_reqprocessed = '1') then
               if (autoread = '1') then
                  ram_ena         <= '1';
               end if;
               -- one adder: step = +/-(cnt+1)*4; -(cnt+1) = not cnt in two's complement
               if (directionNeg = '1') then
                  ram_step := "1111111111111111111" & not unsigned(ram_cnt) & "00";
               else
                  ram_step := "000000000000000000" & (('0' & unsigned(ram_cnt)) + 1) & "00";
               end if;
               ram_Adr <= std_logic_vector(unsigned(ram_Adr) + ram_step);
            end if;
            
            if ((dmaState = WORKING or dmaState = SLOWDOWN) and requestedDwords >= requiredDwords) then
               autoread <= '0';
               ram_ena  <= '0';
            end if;
            
            -- requested counter is updated by its same-edge native accumulator.
            
            if (save_set_sel = "011") then DICR_IRQs <= DICR_IRQs or unsigned(save_set_data(6 downto 0)); end if;
         end if; -- ce
         

         if (chcr_we = '1') then
            chcrMem_bus(chcr_wa)  <= chcr_wd;
            chcrValid(chcr_wa)    <= '1';
         end if;
         if (madr_we = '1') then
            madrMem_bus(madr_wa)  <= madr_wd;
            madrValid(madr_wa)    <= '1';
         end if;
         if (bcr_we = '1') then
            bcrMem_bus(bcr_wa)  <= bcr_wd;
            bcrValid(bcr_wa)    <= '1';
         end if;

      end if;
   end process;
   
   fifoIn_Wr  <= ce when (toDevice = '1' and dma_wr = '1' and useDataDirect = '0') else '0'; 
   fifoIn_Din <= dma_data(31 downto 0);
   
   
   fifoIn_Rd <= '1' when (fifoIn_Empty = '0' and toDevice = '1' and dmaState = working and (activeChannel /= 4 or fifoIn_Valid = '0')) else '0';

   iDMAfifoIn: entity mem.Syncfifo
   generic map
   (
      SIZE             => 64,
      DATAWIDTH        => 32,
      NEARFULLDISTANCE => 32
   )
   port map
   ( 
      clk      => clk1x,
      reset    => fifoIn_reset,  
      Din      => fifoIn_Din,     
      Wr       => fifoIn_Wr,      
      Full     => fifoIn_Full,    
      NearFull => open, -- todo: is there any situation where data is coming faster? SPU? -> full error should trigger
      Dout     => fifoIn_Dout,    
      Rd       => fifoIn_Rd,      
      Empty    => fifoIn_Empty   
   );
   
   DMAfifoOut: entity mem.SyncFifoFallThrough
   generic map
   (
      SIZE              => 64,
      DATAWIDTH         => 53,
      NEARFULLDISTANCE  => 56,
      NEAREMPTYDISTANCE => 2
   )
   port map
   ( 
      clk       => clk3x,
      reset     => fifoOut_reset,  
      Din       => fifoOut_Din,     
      Wr        => fifoOut_Wr_3x,      
      Full      => fifoOut_Full,    
      NearFull  => fifoOut_NearFull_3x,
      Dout      => fifoOut_Dout,    
      Rd        => ram_dmafifo_read,      
      Empty     => fifoOut_Empty,   
      NearEmpty => fifoOut_NearEmpty_3x   
   );
   
   fifoOut_Wr_3x <= clk3xIndex and fifoOut_Wr;
   
   ram_dmafifo_adr   <= fifoOut_Dout(52 downto 32) & "00";
   ram_dmafifo_data  <= fifoOut_Dout(31 downto 0);
   ram_dmafifo_empty <= fifoOut_Empty;
   
   dma_cache_Adr   <= fifoOut_Din(50 downto 32) & "00";
   dma_cache_data  <= fifoOut_Din(31 downto 0);
   dma_cache_write <= fifoOut_Wr;
   
--##############################################################
--############################### savestates
--##############################################################

   process (clk1x)
   begin
      if (rising_edge(clk1x)) then
         
         if (SS_rden = '1') then
            SS_DataRead <= ss_out(to_integer(SS_Adr));
         end if;
      
         SS_idle <= '0';
         if (dmaOn = '0' and dmaRequest = '0') then
            SS_idle <= '1';
         end if;
      
      end if;
   end process;

end architecture;





