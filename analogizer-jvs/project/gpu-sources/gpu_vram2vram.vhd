-- GPL-2.0 derived disabled GPU timing specialization.
library IEEE;
use IEEE.std_logic_1164.all;  
use IEEE.numeric_std.all; 

-- todo: how does it behave when copy with srcX + widt wrapping around?

-- todo: if (width == 0 || height == 0 || (srcX == dstX && srcY == dstY && !((PSXRegs.GPUSTAT >> 11) & 1))) -> don't draw

entity gpu_vram2vram is
   port 
   (
      clk2x                : in  std_logic;
      clk2xIndex           : in  std_logic;
      ce                   : in  std_logic;
      reset                : in  std_logic;
      
      DrawPixelsMask       : in  std_logic;
      SetMask              : in  std_logic;
      
      REPRODUCIBLEGPUTIMING: in  std_logic;
      paceOn               : in  std_logic := '1'; -- gpu-v2v-pace
      paceOverIn           : in  std_logic := '0'; -- gpu-v2v-pace: shared debt above slack
      paceCapIn            : in  std_logic := '0'; -- gpu-v2v-cap: debt at the cap
      
      proc_idle            : in  std_logic;
      fifo_Valid           : in  std_logic;
      fifo_data            : in  std_logic_vector(31 downto 0);
      requestFifo          : out std_logic := '0';
      done                 : out std_logic := '0';
      lineEnd              : out std_logic := '0'; -- gpu-copy-line: a copied line's last pixel
      CmdDone              : out std_logic := '0';
      
      pipeline_busy        : in  std_logic;
      fifoOut_idle         : in  std_logic;
      requestVRAMEnable    : out std_logic;
      requestVRAMXPos      : out unsigned(9 downto 0);
      requestVRAMYPos      : out unsigned(8 downto 0);
      requestVRAMSize      : out unsigned(10 downto 0);
      requestVRAMRaw       : out std_logic; -- gpu-req-hoist
      requestVRAMIdle      : in  std_logic;
      requestVRAMDone      : in  std_logic;
      
      vramLineEna          : out std_logic;
      vramLineAddr         : out unsigned(9 downto 0);
      vramLineData         : in  std_logic_vector(15 downto 0);
      
      pixelEmpty           : in  std_logic;
      pixelStall           : in  std_logic;
      pixelColor           : out std_logic_vector(15 downto 0);
      pixelAddr            : out unsigned(19 downto 0);
      pixelWrite           : out std_logic
   );
end entity;

architecture arch of gpu_vram2vram is
   
   type tState is
   (
      IDLE,
      REQUESTWORD2,
      REQUESTWORD3,
      REQUESTWORD4,
      REQUESTFIRST,
      READVRAM,
      WAITREAD,
      WAITIMING,
      READFIRST,
      WRITING,
      PACEWAIT, -- gpu-v2v-pace
      CAPWAIT   -- gpu-v2v-cap
   );
   signal state : tState := IDLE;
   
   signal srcX         : unsigned(9 downto 0);
   signal srcY         : unsigned(8 downto 0);   
   signal dstX         : unsigned(9 downto 0);
   signal dstY         : unsigned(8 downto 0);   
   signal widt         : unsigned(10 downto 0);
   signal heig         : unsigned(9 downto 0);
   
   signal dir          : std_logic;
                       
   signal xSrc         : unsigned(9 downto 0);
   signal xDst         : unsigned(9 downto 0);
   signal xDstEnd      : unsigned(9 downto 0); -- gpu-v2v-lean: the row's last destination column
   signal srcBack, srcDown : std_logic; signal xSrcN, xDstN, stepS, stepD : unsigned(9 downto 0); -- gpu-v2v-step-share
   signal yCnt         : unsigned(9 downto 0);
   
   constant drawTiming : unsigned(6 downto 0) := (others => '0');
  
begin 
   srcBack <= '1' when (state = WRITING and paceOn = '1' and paceCapIn = '1') else '0'; -- gpu-v2v-step-share: the cap's step back
   srcDown <= dir xor srcBack; -- gpu-v2v-step-share
   stepS   <= (others => '1') when srcDown = '1' else to_unsigned(1, 10); -- gpu-v2v-step-share: step -1 / +1 as an operand
   stepD   <= (others => '1') when dir = '1' else to_unsigned(1, 10); -- gpu-v2v-step-share
   xSrcN   <= xSrc + stepS; -- gpu-v2v-step-share: one adder
   xDstN   <= xDst + stepD; -- gpu-v2v-step-share
   -- synthesis translate_off
   assert REPRODUCIBLEGPUTIMING = '0'
      report "Pruned gpu_vram2vram timing requires REPRODUCIBLEGPUTIMING off" severity failure;
   assert state /= WAITIMING
      report "Disabled gpu_vram2vram timing state reached" severity failure;
   -- synthesis translate_on

   requestFifo <= '1' when (state = REQUESTWORD2 or state = REQUESTWORD3 or state = REQUESTWORD4) else '0';
   
   requestVRAMEnable <= '1'  when (state = READVRAM and requestVRAMIdle = '1') else '0';
   requestVRAMXPos   <= srcX when (state = READVRAM) else (others => '0'); -- gpu-req-hoist: idle applied in gpu.vhd
   requestVRAMYPos   <= srcY when (state = READVRAM) else (others => '0'); -- gpu-req-hoist: idle applied in gpu.vhd
   requestVRAMSize   <= widt when (state = READVRAM) else (others => '0'); -- gpu-req-hoist: idle applied in gpu.vhd
   requestVRAMRaw    <= '1'  when (state = READVRAM) else '0'; -- gpu-req-hoist: the request without the idle input
   
   vramLineEna       <= '1'  when (state = WRITING or state = READFIRST) else '0';
   vramLineAddr      <= xSrc when (state = WRITING or state = READFIRST) else (others => '0');
   
   process (clk2x)
      variable srcXCheck : unsigned(9 downto 0);
      variable dstXCheck : unsigned(9 downto 0);
   begin
      if rising_edge(clk2x) then
         
         -- must be done here, so it also is effected when ce is off = paused
         if (state = WAITREAD) then
            if (requestVRAMDone = '1') then
               if (REPRODUCIBLEGPUTIMING = '1') then
                  state <= WAITIMING;
               else
                  state <= READFIRST;
               end if;
            end if;
         end if;
         
         if (reset = '1') then
         
            state <= IDLE;
         
         elsif (ce = '1') then
         
            pixelColor        <= (others => '0');
            pixelAddr         <= (others => '0');
            pixelWrite        <= '0';
            
            done              <= '0';
            lineEnd           <= '0'; -- gpu-copy-line
            CmdDone           <= '0';
            
            if (state /= IDLE) then
               null;
            end if;
         
         
            case (state) is
            
               when IDLE =>
                  yCnt <= (others => '0');
                  if (proc_idle = '1' and fifo_Valid = '1' and fifo_data(31 downto 29) = "100") then
                     state <= REQUESTWORD2;
                  end if;
                  
               when REQUESTWORD2 =>
                  if (fifo_Valid = '1') then
                     state    <= REQUESTWORD3;  
                     srcX <= unsigned(fifo_data( 9 downto  0));
                     srcY <= unsigned(fifo_data(24 downto 16));
                  end if;
            
               when REQUESTWORD3 =>
                  if (fifo_Valid = '1') then
                     state    <= REQUESTWORD4;  
                     dstX <= unsigned(fifo_data( 9 downto  0));
                     dstY <= unsigned(fifo_data(24 downto 16));
                  end if;
            
               when REQUESTWORD4 =>
                  -- gpu-v2v-dir: dir is computed in READVRAM from the end-address sums
                  
                  if (fifo_Valid = '1') then
                     CmdDone    <= '1';
                     state      <= REQUESTFIRST;
                     widt       <= '0' & unsigned(fifo_data( 9 downto  0));
                     heig       <= '0' & unsigned(fifo_data(24 downto 16));
                     if (unsigned(fifo_data( 9 downto  0)) = 0) then widt <= to_unsigned(16#400#, 11); end if;
                     if (unsigned(fifo_data(24 downto 16)) = 0) then heig <= to_unsigned(16#200#, 10); end if;
                  end if;
                  
               when REQUESTFIRST =>
                  if (pipeline_busy = '0' and fifoOut_idle = '1' and not (paceOn = '1' and paceOverIn = '1')) then -- gpu-v2v-pace: also waits for the debt
                     state <= READVRAM;
                  end if;
                  
               when READVRAM =>
                  -- gpu-v2v-dir: one pair of end sums for the backward start and for dir
                  srcXCheck := resize(srcX + widt - 1, 10);
                  dstXCheck := resize(dstX + widt - 1, 10);
                  if (srcX < dstX or srcXCheck < dstXCheck) then
                     dir  <= '1';
                     xSrc <= srcXCheck;
                     xDst <= dstXCheck;
                     xDstEnd <= dstX; -- gpu-v2v-lean
                  else
                     dir  <= '0';
                     xSrc <= srcX;
                     xDst <= dstX;
                     xDstEnd <= dstXCheck; -- gpu-v2v-lean
                  end if;

                  if (requestVRAMIdle = '1') then
                     state      <= WAITREAD;
                     null;
                  end if;
                  
               when WAITREAD => null; -- handled outside due to ce
                  
               when WAITIMING =>
                  if (drawTiming >= 80) then
                     state <= READFIRST; 
                  end if;
                  
               when READFIRST => 
                  if (pixelEmpty = '1') then
                     state <= WRITING; 
                     xSrc <= xSrcN; -- gpu-v2v-step-share
                  end if;
                  
               when WRITING => 
                  if (paceOn = '1' and paceCapIn = '1') then -- gpu-v2v-cap: stop mid-line while the debt is at the cap
                     state <= CAPWAIT;
                     xSrc <= xSrcN; -- gpu-v2v-step-share: back to the pixel not yet written
                  else
                  pixelWrite <= '1'; -- gpu-mask-check: the write port checks the destination
                   
                     pixelAddr  <= dstY & xDst & '0';
                     pixelColor <= vramLineData;
                  
                     if (SetMask = '1') then
                        pixelColor(15) <= '1';
                     end if;
               
                     xSrc  <= xSrcN; -- gpu-v2v-step-share
                     xDst  <= xDstN;
                  
                     if (xDst = xDstEnd) then -- gpu-v2v-lean: was xCnt + 1 = widt
                        lineEnd <= '1'; -- gpu-copy-line
                        srcY  <= srcY + 1;
                        dstY  <= dstY + 1;
                        yCnt  <= yCnt + 1;
                        if (yCnt + 1 = heig) then
                           state <= IDLE;
                           done  <= '1';
                        else
                           state <= READVRAM;
                           if (paceOn = '1') then state <= PACEWAIT; end if; -- gpu-v2v-pace
                           if (dstY /= srcY and resize(dstY - srcY, 10) < heig) then -- gpu-mask-check: the next source row was written, drain first
                              state <= REQUESTFIRST;
                           end if;
                        end if;
                     end if;
            
                  end if;

               when CAPWAIT => -- gpu-v2v-cap: resume through READFIRST, which re-reads the pixel
                  if not (paceOn = '1' and paceCapIn = '1') then state <= READFIRST; end if;

               when PACEWAIT => -- gpu-v2v-pace: the next line's read waits until the PS1 time has passed
               if not (paceOn = '1' and paceOverIn = '1') then state <= READVRAM; end if;
         end case;
         
         end if;
         
      end if;
   end process; 


end architecture;





