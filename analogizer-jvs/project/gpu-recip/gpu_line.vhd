-- GPL-2.0 derived disabled GPU timing specialization.
library IEEE;
use IEEE.std_logic_1164.all;  
use IEEE.numeric_std.all; 

library mem;
use work.pGPU.all;

entity gpu_line is
   port 
   (
      clk2x                : in  std_logic;
      clk2xIndex           : in  std_logic;
      ce                   : in  std_logic;
      reset                : in  std_logic;
      drawer_reset         : in  std_logic; -- gpu-up061: line
      
      REPRODUCIBLEGPUTIMING: in  std_logic;
      
      error                : out std_logic;
      
      DrawPixelsMask       : in  std_logic;
      interlacedDrawing    : in  std_logic;
      activeLineLSB        : in  std_logic;
      drawingOffsetX       : in  signed(10 downto 0);
      drawingOffsetY       : in  signed(10 downto 0);
      drawingAreaLeft      : in  unsigned(9 downto 0);
      drawingAreaRight     : in  unsigned(9 downto 0);
      drawingAreaTop       : in  unsigned(8 downto 0);
      drawingAreaBottom    : in  unsigned(8 downto 0);
      
      div1                 : inout div_type; 
      div2                 : inout div_type; 
      div3                 : inout div_type; 
      div4                 : inout div_type; 
      div5                 : inout div_type; 
      div6                 : inout div_type; 
      -- gpu-recip: shared-divisor gradient unit (psx_gpu_recip_unit)
      recipStart           : out std_logic := '0';
      recipDivisor         : out signed(20 downto 0);
      gradValid            : out std_logic := '0';
      gradN                : out signed(20 downto 0) := (others => '0');
      gradIdx              : out unsigned(3 downto 0) := (others => '0');
      gradOutValid         : in  std_logic;
      gradOutIdx           : in  unsigned(3 downto 0);
      gradOutQ             : in  signed(31 downto 0);
      recipReady           : in  std_logic;
      
      fifoOut_idle         : in  std_logic;
      pipeline_busy        : in  std_logic;
      pipeline_stall       : in  std_logic;
      pipeline_new         : out std_logic := '0';
      pipeline_transparent : out std_logic := '0';
      semiSetup            : out std_logic := '0'; -- gpu-line-semi-setup: a long semi line starts
      shallow              : out std_logic := '0'; -- gpu-line-shallow: x-major line with 0 < dy < dx
      pipeline_x           : out unsigned(9 downto 0) := (others => '0');
      pipeline_y           : out unsigned(8 downto 0) := (others => '0');
      pipeline_cr          : out unsigned(7 downto 0) := (others => '0');
      pipeline_cg          : out unsigned(7 downto 0) := (others => '0');
      pipeline_cb          : out unsigned(7 downto 0) := (others => '0');
      
      proc_idle            : in  std_logic;
      fifo_Valid           : in  std_logic;
      fifo_data            : in  std_logic_vector(31 downto 0);
      requestFifo          : out std_logic := '0';
      done                 : out std_logic := '0';
      CmdDone              : out std_logic := '0';
      
      requestVRAMEnable    : out std_logic;
      requestVRAMXPos      : out unsigned(9 downto 0);
      requestVRAMYPos      : out unsigned(8 downto 0);
      requestVRAMSize      : out unsigned(10 downto 0);
      requestVRAMRaw       : out std_logic; -- gpu-req-hoist
      requestVRAMIdle      : in  std_logic;
      requestVRAMDone      : in  std_logic;
      
      vramLineEna          : out std_logic;
      vramLineAddr         : out unsigned(9 downto 0)
   );
end entity;

architecture arch of gpu_line is
   
   -- receive
   type trecState is
   (
      REQUESTIDLE,
      REQUESTPOS1,
      REQUESTCOLOR2,
      REQUESTPOS2,
      REQUESTWAITDONE,
      REQUESTWAITIMING
   );
   signal recstate : trecState := REQUESTIDLE;
   
   constant drawTiming : unsigned(31 downto 0) := (others => '0');
   constant targetTiming : unsigned(31 downto 0) := (others => '0');
   
   signal rec_polyline        : std_logic := '0';
   signal rec_shading         : std_logic := '0';
   signal rec_transparency    : std_logic := '0';
      
   signal rec_color1          : std_logic_vector(23 downto 0) := (others => '0');
   signal rec_color2          : std_logic_vector(23 downto 0) := (others => '0');
      
   signal rec_pos1x           : signed(11 downto 0) := (others => '0');
   signal rec_pos1y           : signed(11 downto 0) := (others => '0');   
   signal rec_pos2x           : signed(11 downto 0) := (others => '0');
   signal rec_pos2y           : signed(11 downto 0) := (others => '0');
   
   signal swap12              : std_logic := '0';
   signal checkEnd            : std_logic := '0';
   
   -- fifo
   signal cacheDx, cacheDy, cacheNx, cacheNy, cacheAx, cacheAy : signed(11 downto 0);
   -- november-line-order: final signed deltas and comparison, before FIFO.
   signal cacheOx, cacheOy : signed(11 downto 0);
   signal cacheSwap : std_logic;
   signal fifoLine_Din        : std_logic_vector(135 downto 0);
   signal fifoLine_Wr         : std_logic := '0'; 
   signal fifoLine_Full       : std_logic;
   signal fifoLine_Dout       : std_logic_vector(135 downto 0);
   signal fifoLine_Rd         : std_logic;
   signal fifoLine_Empty      : std_logic;
   signal fifoLine_Valid      : std_logic;
   
   -- base line handling
   type tprocState is
   (
      PROCIDLE,
      PROCRECEIVE,
      PROCCALC1,
      PROCCALC2,
      PROCCALC3,
      PROCREQUESTFIRST,
      PROCREADLINE,
      PROCREADWAIT,
      PROCPIXELS
   );
   signal procstate : tprocState := PROCIDLE;
   
   signal proc_shading        : std_logic;
   signal swapPos, swapCol    : std_logic := '0'; -- gpu-line-fifo
   signal proc_transparency   : std_logic;
          
   signal proc_color1         : std_logic_vector(23 downto 0);
   signal proc_color2         : std_logic_vector(23 downto 0);
          
   signal proc_pos1x          : signed(11 downto 0);
   signal proc_pos1y          : signed(11 downto 0);
   signal proc_pos2x          : signed(11 downto 0);
   signal proc_pos2y          : signed(11 downto 0);
   
   signal points              : unsigned(9 downto 0) := (others => '0');
   signal singlePixelLines    : std_logic := '0';
   
   signal stepDx              : signed(43 downto 0);   -- lab-room-line: the held lane quotients
   signal stepDy              : signed(43 downto 0);
   signal stepDyMask          : signed(44 downto 0); -- gpu-div-sm: stepDy is a magnitude; its sign as an add mask
   signal stepDyOne           : signed(1 downto 0); -- gpu-div-sm
   signal stepDr              : signed(19 downto 0) := (others => '0');
   signal stepDg              : signed(19 downto 0) := (others => '0');
   signal stepDb              : signed(19 downto 0) := (others => '0');   
   signal recipStartReg       : std_logic := '0';
   signal gradStep            : integer range 0 to 3 := 3;
   signal gradColor1, gradColor2 : std_logic_vector(7 downto 0);
   
   signal workx               : signed(44 downto 0) := (others => '0');
   signal worky               : signed(44 downto 0) := (others => '0');
   signal workr               : signed(20 downto 0) := (others => '0');
   signal workg               : signed(20 downto 0) := (others => '0');
   signal workb               : signed(20 downto 0) := (others => '0');
   
   signal yPerLine            : unsigned(10 downto 0) := (others => '0');
   
   signal firstReq            : std_logic; -- gpu-line-semi-first: the first row's read, during PROCCALC3
   signal firstOk             : std_logic := '0'; -- gpu-line-semi-first: this line's first row is known before the dividers finish (PROCCALC2)
   signal firstSent, firstBack : std_logic := '0'; -- gpu-line-semi-first: that read accepted / returned
   signal firstArm            : std_logic := '0'; -- gpu-line-semi-first: PROCCALC3 has run a clock (workx/worky hold the swapped pos1)
   
   signal firstPixel          : std_logic;
   

begin

   stepDx <= div1.quotient(43 downto 0);   -- lab-room-line
   stepDy <= signed('0' & div2.quotient(42 downto 0)); -- gpu-div-sm: magnitude (< 2^43)
   stepDyMask <= (others => div2.quotient(44)); stepDyOne <= '0' & div2.quotient(44); -- gpu-div-sm

   recipStart   <= recipStartReg;
   recipDivisor <= signed(resize(points, 21)) when recipStartReg = '1' else (others => '0');
   -- one colour channel per step, through one subtractor
   gradColor1 <= proc_color1(7 downto 0) when gradStep = 0 else proc_color1(15 downto 8) when gradStep = 1 else proc_color1(23 downto 16);
   gradColor2 <= proc_color2(7 downto 0) when gradStep = 0 else proc_color2(15 downto 8) when gradStep = 1 else proc_color2(23 downto 16);
   -- synthesis translate_off
   assert REPRODUCIBLEGPUTIMING = '0'
      report "Pruned gpu_line timing requires REPRODUCIBLEGPUTIMING off" severity failure;
   assert recstate /= REQUESTWAITIMING
      report "Disabled gpu_line timing state reached" severity failure;
   -- synthesis translate_on

   requestFifo <= '1' when (recstate = REQUESTPOS1 or recstate = REQUESTCOLOR2 or recstate = REQUESTPOS2) else '0';
   
   -- gpu-line-semi-first: y-major lines (one pixel per row) and dy = 0 lines (one row) read their first row during PROCCALC3, with
   -- READLINE's own position and size: workx/worky hold the first pixel there and yPerLine is set in PROCCALC2
   firstReq <= '1' when (procstate = PROCCALC3 and firstArm = '1' and firstSent = '0' and firstOk = '1' and (proc_transparency = '1' or DrawPixelsMask = '1') and pipeline_busy = '0' and fifoOut_idle = '1') else '0';
   requestVRAMEnable <= '1'                           when ((procstate = PROCREADLINE and requestVRAMIdle = '1' and pipeline_stall = '0') or (firstReq = '1' and requestVRAMIdle = '1')) else '0';
   requestVRAMXPos   <= unsigned(workx(41 downto 32)) when ((procstate = PROCREADLINE and pipeline_stall = '0') or firstReq = '1') else (others => '0'); -- gpu-req-hoist: idle applied in gpu.vhd
   requestVRAMYPos   <= unsigned(worky(40 downto 32)) when ((procstate = PROCREADLINE and pipeline_stall = '0') or firstReq = '1') else (others => '0'); -- gpu-req-hoist: idle applied in gpu.vhd
   requestVRAMSize   <= yPerLine                      when ((procstate = PROCREADLINE and pipeline_stall = '0') or firstReq = '1') else (others => '0'); -- gpu-req-hoist: idle applied in gpu.vhd
   requestVRAMRaw    <= '1'                           when ((procstate = PROCREADLINE and pipeline_stall = '0') or firstReq = '1') else '0'; -- gpu-req-hoist: the request without the idle input
   
   vramLineEna  <= '1' when (procstate = PROCPIXELS) else '0';
   vramLineAddr <= unsigned(workx(41 downto 32)) when (procstate = PROCPIXELS) else (others => '0');
   
   -- receive details
   process (clk2x)
   begin
      if rising_edge(clk2x) then
         
         if (reset = '1') then
         
            recstate <= REQUESTIDLE;
            checkEnd <= '0';
         
         elsif (ce = '1') then
         
            done         <= '0';
            CmdDone      <= '0';
            fifoLine_Wr  <= '0';
            swap12       <= '0';
         
            if (swap12 = '1') then
               rec_pos1x  <= rec_pos2x;
               rec_pos1y  <= rec_pos2y;
               if (rec_shading = '1') then
                  rec_color1 <= rec_color2;
               end if;
            end if;
            
            if (recstate /= REQUESTIDLE) then
               null;
            end if;
            
            error <= '0';
            
            if (fifoLine_Full = '1') then
               error <= '1';
            end if;
         
            case (recstate) is
            
               when REQUESTIDLE =>
                  null;
                  null;
                  if (proc_idle = '1' and fifo_Valid = '1' and fifo_data(31 downto 29) = "010") then
                     recstate          <= REQUESTPOS1;
                     rec_polyline      <= fifo_data(27);
                     rec_shading       <= fifo_data(28);
                     rec_transparency  <= fifo_data(25);
                     rec_color1        <= fifo_data(23 downto 0);
                     checkEnd          <= '0';
                  end if;
                  
               when REQUESTPOS1 =>
                  if (fifo_Valid = '1') then
                     rec_pos1x   <= resize(signed(fifo_data(10 downto  0)),12) + resize(drawingOffsetX, 12);
                     rec_pos1y   <= resize(signed(fifo_data(26 downto 16)),12) + resize(drawingOffsetY, 12);
                     if (rec_shading = '0') then
                        recstate    <= REQUESTPOS2;  
                     else
                        recstate    <= REQUESTCOLOR2;  
                     end if;
                  end if;
                  
               when REQUESTCOLOR2 =>
                  if (fifo_Valid = '1') then
                     rec_color2     <= fifo_data(23 downto 0);
                     recstate       <= REQUESTPOS2;  
                     if (checkEnd = '1' and rec_shading = '1' and fifo_data(31 downto 28) = x"5" and fifo_data(15 downto 12) = x"5") then
                        recstate  <= REQUESTWAITDONE; 
                        CmdDone   <= '1';                        
                     end if;
                  end if;
            
               when REQUESTPOS2 =>
                  if (fifo_Valid = '1') then
                     rec_pos2x   <= resize(signed(fifo_data(10 downto  0)),12) + resize(drawingOffsetX, 12);
                     rec_pos2y   <= resize(signed(fifo_data(26 downto 16)),12) + resize(drawingOffsetY, 12);
                     swap12      <= '1';
                     if (rec_polyline = '1') then
                        checkEnd    <= '1';
                        if (checkEnd = '1' and rec_shading = '0' and fifo_data(31 downto 28) = x"5" and fifo_data(15 downto 12) = x"5") then
                           recstate  <= REQUESTWAITDONE; 
                           CmdDone   <= '1';                           
                        else
                           fifoLine_Wr  <= '1';
                           null;
                           if (rec_shading = '0') then
                              recstate    <= REQUESTPOS2;  
                           else
                              recstate    <= REQUESTCOLOR2;  
                           end if;
                        end if;
                     else
                        null; 
                        fifoLine_Wr <= '1';
                        recstate    <= REQUESTWAITDONE;  
                        CmdDone     <= '1';
                     end if;
                  end if;
                  
               when REQUESTWAITDONE =>
                  if (procstate = PROCIDLE and fifoLine_Empty = '1' and fifoLine_Wr = '0') then
                     if (REPRODUCIBLEGPUTIMING = '1') then
                        recstate    <= REQUESTWAITIMING;  
                     else
                        recstate    <= REQUESTIDLE;  
                        done        <= '1';
                     end if;
                  end if;
                  
               when REQUESTWAITIMING =>
                  if (drawTiming + 2 >= targetTiming) then
                     recstate <= REQUESTIDLE;
                     done     <= '1';
                  end if;
                       
            end case;

            -- gpu-up061: line (upstream 3e2b728): GP1(01h) drops a line command that is still waiting for parameters
            if (drawer_reset = '1' and (recstate = REQUESTPOS1 or recstate = REQUESTCOLOR2 or recstate = REQUESTPOS2)) then
               recstate    <= REQUESTWAITDONE;
               fifoLine_Wr <= '0';
               swap12      <= '0';
            end if;
         
         end if;
         
      end if;
   end process; 
   
   -- gpu-line-delta-cache: preserve 12-bit wrap, including abs(-2048).
   cacheDx <= rec_pos2x - rec_pos1x;
   cacheDy <= rec_pos2y - rec_pos1y;
   cacheNx <= -cacheDx;
   cacheNy <= -cacheDy;
   cacheAx <= abs(cacheDx);
   cacheAy <= abs(cacheDy);
   cacheSwap <= '1' when rec_pos1x >= rec_pos2x else '0';
   cacheOx <= cacheNx when cacheSwap = '1' else cacheDx;
   cacheOy <= cacheNy when cacheSwap = '1' else cacheDy;
   -- fifowidth          1                 1            24                          12                           12              24                          12                            12
   fifoLine_Din <= cacheSwap & std_logic_vector(cacheAy & cacheAx) & cacheOy(11) & std_logic_vector(cacheOx) & rec_shading & rec_transparency & rec_color2 & std_logic_vector(rec_pos2y) & std_logic_vector(rec_pos2x) & rec_color1 & std_logic_vector(rec_pos1y) & std_logic_vector(rec_pos1x);
   
   iFifoLines: entity mem.SyncFifo
   generic map
   (
      SIZE             => 64,
      DATAWIDTH        => 136,  -- 2 bit status + 2 * (2bit color + 2 * 12bit position)
      NEARFULLDISTANCE => 60
   )
   port map
   ( 
      clk      => clk2x,
      reset    => reset,  
      Din      => fifoLine_Din,     
      Wr       => fifoLine_Wr,      
      Full     => fifoLine_Full,    
      NearFull => open,
      Dout     => fifoLine_Dout,    
      Rd       => fifoLine_Rd,      
      Empty    => fifoLine_Empty   
   );
   
   fifoLine_Rd <= '1' when (fifoLine_Empty = '0' and procstate = PROCIDLE) else '0';
   -- gpu-line-fifo: the current line straight from the FIFO output (Dout changes only on a read, only in PROCIDLE)
   proc_pos1x        <= signed(fifoLine_Dout(59 downto 48)) when swapPos = '1' else signed(fifoLine_Dout(11 downto  0));
   proc_pos1y        <= signed(fifoLine_Dout(71 downto 60)) when swapPos = '1' else signed(fifoLine_Dout(23 downto 12));
   proc_pos2x        <= signed(fifoLine_Dout(59 downto 48)); -- gpu-line-lean: read only in CALC1, swapPos = '0'
   proc_pos2y        <= signed(fifoLine_Dout(71 downto 60)); -- gpu-line-lean
   proc_color1       <= fifoLine_Dout(95 downto 72) when swapCol = '1' else fifoLine_Dout(47 downto 24);
   proc_color2       <= fifoLine_Dout(47 downto 24) when swapCol = '1' else fifoLine_Dout(95 downto 72);
   proc_transparency <= fifoLine_Dout(96);
   proc_shading      <= fifoLine_Dout(97);

   -- process lines
   process (clk2x)
      variable dx    : signed(11 downto 0);
      variable dy    : signed(11 downto 0);
      variable drawx : signed(10 downto 0);
      variable drawy : signed(10 downto 0);
      variable nexty : signed(44 downto 0);
   begin
      if rising_edge(clk2x) then
         
         -- must be done here, so it also is effected when ce is off = paused
         if (procstate = PROCREADWAIT) then
            if (requestVRAMDone = '1') then
               procstate <= PROCPIXELS;
            end if;
         end if;
         if (procstate = PROCCALC3 and firstSent = '1' and requestVRAMDone = '1') then firstBack <= '1'; end if; -- gpu-line-semi-first: kept even with ce off
         
         if (reset = '1') then
         
            procstate <= PROCIDLE;
         
         elsif (ce = '1') then
         
            pipeline_new         <= '0';
            pipeline_transparent <= '0';
            pipeline_x           <= (others => '0');
            pipeline_y           <= (others => '0');
            pipeline_cr          <= (others => '0');
            pipeline_cg          <= (others => '0');
            pipeline_cb          <= (others => '0');
            
            div1.start           <= '0';
            semiSetup            <= '0'; -- gpu-line-semi-setup
            div2.start           <= '0';
            div3.start           <= '0';
            div4.start           <= '0';
            div5.start           <= '0';
            div6.start           <= '0';
            recipStartReg        <= '0';
            gradValid            <= '0';
            
            div1.dividend        <= (others => '0');
            div2.dividend        <= (others => '0');
            div3.dividend        <= (others => '0');
            div4.dividend        <= (others => '0');
            div5.dividend        <= (others => '0');
            div6.dividend        <= (others => '0');
            
            div1.divisor         <= (others => '0');
            div2.divisor         <= (others => '0');
            div3.divisor         <= (others => '0');
            div4.divisor         <= (others => '0');
            div5.divisor         <= (others => '0');
            div6.divisor         <= (others => '0');
            
            case (procstate) is
            
               when PROCIDLE =>
                  firstPixel   <= '1';
                  firstSent    <= '0'; firstBack <= '0'; firstArm <= '0'; -- gpu-line-semi-first
                  if (fifoLine_Empty = '0') then
                     procstate <= PROCRECEIVE;
                  end if;
                       
               when PROCRECEIVE =>   
                  procstate            <= PROCCALC1;
                  swapPos <= '0'; swapCol <= '0'; -- gpu-line-fifo: proc_* are fifoLine_Dout, held until the next read
                       
               when PROCCALC1 =>
                  procstate   <= PROCCALC2;
                  if ((proc_transparency = '1' and (unsigned(fifoLine_Dout(122 downto 111)) >= 32 or
                                                     unsigned(fifoLine_Dout(134 downto 123)) >= 32)) or
                      (DrawPixelsMask = '1' and unsigned(fifoLine_Dout(134 downto 123)) = 0 and
                                               unsigned(fifoLine_Dout(122 downto 111)) >= 32)) then
                     semiSetup <= '1';
                  end if; -- gpu-line-semi-setup
                  workx       <= resize(proc_pos1x & x"80000000", 45) - 1024;
                  worky       <= resize(proc_pos1y & x"80000000", 45); 
                  workr       <= '0' & signed(proc_color1( 7 downto  0)) & x"800";
                  workg       <= '0' & signed(proc_color1(15 downto  8)) & x"800";
                  workb       <= '0' & signed(proc_color1(23 downto 16)) & x"800";
                  dx          := signed(fifoLine_Dout(122 downto 111));
                  dy          := signed(fifoLine_Dout(134 downto 123));
                  shallow <= '0'; -- gpu-line-shallow
                  if (dx > dy) then 
                     if (dy /= 0) then shallow <= '1'; end if; -- gpu-line-shallow
                     points            <= unsigned(dx(9 downto 0)); 
                     singlePixelLines  <= '0';
                  else
                     if (dy(9 downto 0) = 0) then 
                        if (proc_transparency = '1' or DrawPixelsMask = '1') then
                           procstate <= PROCREQUESTFIRST;
                        else
                           procstate <= PROCPIXELS;
                        end if;
                     end if;
                     points            <= unsigned(dy(9 downto 0));
                     singlePixelLines  <= '1';
                     yPerLine          <= to_unsigned(1, 11);
                  end if;
                  
                  if (dx >= 16#400# or dy >= 16#200#)                                                            then procstate <= PROCIDLE; end if;
                  if (proc_pos1x < to_integer(drawingAreaLeft)   and proc_pos2x < to_integer(drawingAreaLeft))   then procstate <= PROCIDLE; end if;
                  if (proc_pos1x > to_integer(drawingAreaRight)  and proc_pos2x > to_integer(drawingAreaRight))  then procstate <= PROCIDLE; end if;
                  if (proc_pos1y < to_integer(drawingAreaTop)    and proc_pos2y < to_integer(drawingAreaTop))    then procstate <= PROCIDLE; end if;
                  if (proc_pos1y > to_integer(drawingAreaBottom) and proc_pos2y > to_integer(drawingAreaBottom)) then procstate <= PROCIDLE; end if;
                  
                  if (fifoLine_Dout(135) = '1') then
                     swapPos <= '1'; swapCol <= proc_shading; -- gpu-line-fifo
                  end if;
                  
               when PROCCALC2 =>   
                  procstate   <= PROCCALC3;
                  if (singlePixelLines = '1' or unsigned(fifoLine_Dout(134 downto 123)) = 0) then firstOk <= '1'; else firstOk <= '0'; end if; -- gpu-line-semi-first
                  if (singlePixelLines = '0' and unsigned(fifoLine_Dout(134 downto 123)) = 0) then yPerLine <= resize(points, 11) + 1; end if; -- gpu-line-semi-first: div3's quotient + 1 (divisor 1), early
                  div1.start     <= '1';
                  dx := signed(fifoLine_Dout(109 downto 98));
                  -- prepare_gpu_line_dividend: dx >= 0 here (PROCCALC1 orders the endpoints by x)
                  div1.dividend <= resize(dx, 13) & signed(x"00000" & "00" & std_logic_vector(points - 1));
                  div1.divisor   <= "000" & x"000" & signed(points);
                  
                  div2.start     <= '1';
                  -- november-line-magnitude: DIV2 already expects sign/magnitude.
                  -- abs(ordered dy) has the same 12 bits as cached abs(raw dy),
                  -- including -2048. points=1 makes points-1 zero in all cases.
                  div2.dividend <= signed(fifoLine_Dout(110) & fifoLine_Dout(134 downto 123)) &
                                   signed(x"00000" & "00" & std_logic_vector(points - 1));
                  div2.divisor   <= "000" & x"000" & signed(points);
                  
                  
                  

                  -- calculate pixels per line for transparency readback
                  div3.start     <= '1';
                  recipStartReg  <= '1';
                  gradStep       <= 0;
                  div3.dividend  <= "000" & x"00000000" & signed(points);
                  if (unsigned(fifoLine_Dout(134 downto 123)) = 0) then  div3.divisor   <= to_signed(1, div3.divisor'length);
                  else              div3.divisor   <= "0" & x"000" & (signed(fifoLine_Dout(134 downto 123))); end if;
                  
               when PROCCALC3 =>
                  -- gpu-recip: colour steps once the reciprocal of points is ready
                  if (recipReady = '1' and gradStep < 3) then
                     gradStep  <= gradStep + 1;
                     gradValid <= '1';
                     gradIdx   <= to_unsigned(gradStep, 4);
                     gradN     <= resize(('0' & signed(gradColor2)) - ('0' & signed(gradColor1)), 21);
                  end if;
                  if (gradOutValid = '1') then
                     case (to_integer(gradOutIdx)) is
                        when 0      => stepDr <= gradOutQ(19 downto 0);
                        when 1      => stepDg <= gradOutQ(19 downto 0);
                        when others => stepDb <= gradOutQ(19 downto 0);
                     end case;
                  end if;
                  workx <= resize(proc_pos1x & x"80000000", 45) - 1024;
                  if (div2.quotient(44) = '1') then -- gpu-div-sm; gpu-line-lean: the sign alone (a negative step is never zero here)
                     worky <= resize(proc_pos1y & x"80000000", 45) - 1024;
                  else                        
                     worky <= resize(proc_pos1y & x"80000000", 45); 
                  end if;
                  workr <= '0' & signed(proc_color1( 7 downto  0)) & x"800";
                  workg <= '0' & signed(proc_color1(15 downto  8)) & x"800";
                  workb <= '0' & signed(proc_color1(23 downto 16)) & x"800";
                  firstArm <= '1'; -- gpu-line-semi-first
                  if (firstReq = '1' and requestVRAMIdle = '1') then firstSent <= '1'; end if; -- gpu-line-semi-first
                  if (div1.done = '1') then
                     if (firstSent = '1' or (firstReq = '1' and requestVRAMIdle = '1')) then -- gpu-line-semi-first: the first row's read is out (or leaves now)
                        if (firstSent = '1' and (firstBack = '1' or requestVRAMDone = '1')) then procstate <= PROCPIXELS; else procstate <= PROCREADWAIT; end if;
                     elsif (proc_transparency = '1' or DrawPixelsMask = '1') then
                        procstate <= PROCREQUESTFIRST;
                     else
                        procstate <= PROCPIXELS;
                     end if;
                     if (singlePixelLines = '0') then
                        yPerLine <= resize(unsigned(div3.quotient(9 downto 0)),11) + 1;
                     end if;
                  end if;
                  
               when PROCREQUESTFIRST =>
                  if (pipeline_busy = '0' and fifoOut_idle = '1') then
                     procstate <= PROCREADLINE;
                  end if;
                  
               when PROCREADLINE =>
                  if (pipeline_stall = '0' and requestVRAMIdle = '1') then
                     procstate         <= PROCREADWAIT;
                  end if;
                  
               when PROCREADWAIT => null; -- handled outside due to ce
                  if (requestVRAMDone = '1') then
                     procstate <= PROCPIXELS;
                  end if;
                  
               when PROCPIXELS =>
                  if (pipeline_stall = '0' and (firstPixel = '0' or pipeline_busy = '0')) then
                     firstPixel <= '0';
                     
                     points <= points - 1; -- gpu-line-lean: counts the line's pixels down
                     
                     nexty := worky + (resize(stepDy, 45) xor stepDyMask) + stepDyOne; -- gpu-div-sm
                     if (points = 0) then -- gpu-line-lean: was pixelCnt >= points
                        procstate <= PROCIDLE;
                     elsif ((proc_transparency = '1' or DrawPixelsMask = '1') and nexty(40 downto 32) /= worky(40 downto 32)) then
                        procstate <= PROCREADLINE;
                     end if;
                     
                     drawx := workx(42 downto 32);
                     drawy := worky(42 downto 32);
                     
                     if (interlacedDrawing = '0' or (activeLineLSB /= drawy(0))) then
                        if (drawx >= to_integer(drawingAreaLeft) and drawx <= to_integer(drawingAreaRight) and drawy >= to_integer(drawingAreaTop) and drawy <= to_integer(drawingAreaBottom)) then
                           pipeline_new         <= '1';
                           pipeline_transparent <= proc_transparency;
                           pipeline_x           <= unsigned(drawx(9 downto 0));
                           pipeline_y           <= unsigned(drawy(8 downto 0));
                           if (proc_shading = '0') then
                              pipeline_cr       <= unsigned(proc_color1( 7 downto  0));
                              pipeline_cg       <= unsigned(proc_color1(15 downto  8));
                              pipeline_cb       <= unsigned(proc_color1(23 downto 16));
                           else
                              pipeline_cr       <= unsigned(workr(19 downto 12));
                              pipeline_cg       <= unsigned(workg(19 downto 12));
                              pipeline_cb       <= unsigned(workb(19 downto 12));
                           end if;
                        end if;
                     end if;
                     
                     workx <= workx + stepDx;
                     worky <= worky + (resize(stepDy, 45) xor stepDyMask) + stepDyOne; -- gpu-div-sm
                     workr <= workr + stepDr;
                     workg <= workg + stepDg;
                     workb <= workb + stepDb;
                  end if;
                       
            end case;
         
         end if;
         
      end if;
   end process; 
   

end architecture;





