-- GPL-2.0 derived disabled GPU timing specialization.
library IEEE;
use IEEE.std_logic_1164.all;  
use IEEE.numeric_std.all; 

library mem;

entity gpu_rect is
   port 
   (
      clk2x                : in  std_logic;
      clk2xIndex           : in  std_logic;
      ce                   : in  std_logic;
      reset                : in  std_logic;
      
      REPRODUCIBLEGPUTIMING: in  std_logic;
      
      error                : out std_logic;
      
      rectDepth            : in  std_logic_vector(1 downto 0);
      rectForward          : in  std_logic;
      DrawPixelsMask       : in  std_logic;
      interlacedDrawing    : in  std_logic;
      activeLineLSB        : in  std_logic;
      drawingOffsetX       : in  signed(10 downto 0);
      drawingOffsetY       : in  signed(10 downto 0);
      drawingAreaLeft      : in  unsigned(9 downto 0);
      drawingAreaRight     : in  unsigned(9 downto 0);
      drawingAreaTop       : in  unsigned(8 downto 0);
      drawingAreaBottom    : in  unsigned(8 downto 0);
      
      fifoOut_idle         : in  std_logic;
      pipeline_busy        : in  std_logic;
      pipeline_stall       : in  std_logic;
      pipeline_new         : out std_logic := '0';
      pipeline_texture     : out std_logic := '0';
      pipeline_transparent : out std_logic := '0';
      pipeline_rawTexture  : out std_logic := '0';
      pipeline_x           : out unsigned(9 downto 0) := (others => '0');
      pipeline_y           : out unsigned(8 downto 0) := (others => '0');
      pipeline_cr          : out unsigned(7 downto 0) := (others => '0');
      pipeline_cg          : out unsigned(7 downto 0) := (others => '0');
      pipeline_cb          : out unsigned(7 downto 0) := (others => '0');
      pipeline_u           : out unsigned(7 downto 0) := (others => '0');
      pipeline_v           : out unsigned(7 downto 0) := (others => '0');
      
      proc_idle            : in  std_logic;
      fifo_Valid           : in  std_logic;
      fifo_data            : in  std_logic_vector(31 downto 0);
      requestFifo          : out std_logic := '0';
      shortDreqHold        : out std_logic;
      done                 : out std_logic := '0';
      CmdDone              : out std_logic := '0';
      
      requestVRAMEnable    : out std_logic;
      requestVRAMXPos      : out unsigned(9 downto 0);
      requestVRAMYPos      : out unsigned(8 downto 0);
      requestVRAMSize      : out unsigned(10 downto 0);
      requestVRAMRaw       : out std_logic; -- gpu-req-hoist
      requestVRAMIdle      : in  std_logic;
      requestVRAMDone      : in  std_logic;
      
      textPalNew           : out std_logic := '0';
      textPalX             : out unsigned(9 downto 0) := (others => '0');   
      textPalY             : out unsigned(8 downto 0) := (others => '0'); 
      
      vramLineEna          : out std_logic;
      vramLineAddr         : out unsigned(9 downto 0)
   );
end entity;

architecture arch of gpu_rect is
   
   type tState is
   (
      IDLE,
      REQUESTPOS,
      REQUESTTEXTURE,
      REQUESTSIZE,
      CHECKPOS,
      WAIT_RECT_SETUP,
      WAIT_RECT_COMPLETE,
      REQUESTFIRST,
      REQUESTLINE,
      READWAIT,
      PROCPIXELS,
      WAITIMING
   );
   -- Give each rectangle state its own decode bit in the combined Pocket build.
   attribute syn_encoding : string;
   attribute syn_encoding of tState : type is "one-hot";
   signal state : tState := IDLE;
   
   constant drawTiming : unsigned(31 downto 0) := (others => '0');
   constant targetTiming : unsigned(31 downto 0) := (others => '0');
   
   signal rec_texture         : std_logic := '0';
   signal rec_size            : std_logic_vector(1 downto 0) := "00";
   signal rec_transparency    : std_logic := '0';
   signal rec_rawTexture      : std_logic := '0';
      
   signal rec_color           : std_logic_vector(23 downto 0) := (others => '0');
      
   signal rec_posx            : signed(11 downto 0) := (others => '0');
   signal rec_sizex           : unsigned(9 downto 0) := (others => '0');   
   -- gpu-rect-share: the drawing-area tests, once
   signal rLtL, rGtR, yLtT, yGtB : std_logic;
   signal areaLR, areaBad      : std_logic := '0'; -- gpu-rect-area-reg: drawing-area compares, one clk2x ahead
   signal rec_sizey           : unsigned(8 downto 0) := (others => '0');  
   
   signal rec_u               : unsigned(7 downto 0) := (others => '0');     

   signal xPos                : signed(11 downto 0) := (others => '0'); 
   signal yPos                : signed(11 downto 0) := (others => '0');    
   signal xCnt                : unsigned(9 downto 0) := (others => '0');   
   signal yCnt                : unsigned(8 downto 0) := (others => '0');  
   signal uWork               : unsigned(7 downto 0) := (others => '0');   
   signal vWork               : unsigned(7 downto 0) := (others => '0');  

   signal completeClocks : natural range 0 to 124 := 0;
   signal singleDreqClocks : natural range 0 to 34 := 0;
   signal unclippedOpaqueRect : boolean;
   signal singlePixelSetup : boolean;
   signal eightPixelSetup : boolean;
   signal repeatBoundary : std_logic;
   signal firstPixel          : std_logic;
   -- gpu-rect-yend-parallel: the last-row test of PROCPIXELS, outside the clocked process
   signal yEndCntSum          : unsigned(8 downto 0);
   signal yEndPosSum          : signed(11 downto 0);
   signal yEndNow             : std_logic;
   attribute keep             : boolean;
   attribute keep of yEndCntSum : signal is true;
   attribute keep of yEndPosSum : signal is true;
   
   signal timeout             : integer range 0 to 1048575 := 0;

begin 
   -- synthesis translate_off
   assert REPRODUCIBLEGPUTIMING = '0'
      report "Pruned gpu_rect timing requires REPRODUCIBLEGPUTIMING off" severity failure;
   assert state /= WAITIMING
      report "Disabled gpu_rect timing state reached" severity failure;
   -- synthesis translate_on

   shortDreqHold <= '1' when (singleDreqClocks /= 0) else '0';

   -- These special waits only apply to opaque, untextured, unclipped rectangles.
   -- Decode the original coordinates and size without the shared clipping adders.
   rLtL <= '1' when rec_posx < to_integer(drawingAreaLeft) else '0';   -- gpu-rect-share
   rGtR <= '1' when rec_posx > to_integer(drawingAreaRight) else '0';
   yLtT <= '1' when to_integer(yPos) < to_integer(drawingAreaTop) else '0';
   yGtB <= '1' when yPos > to_integer(drawingAreaBottom) else '0';
   unclippedOpaqueRect <= rec_texture = '0' and rec_transparency = '0' and
                          DrawPixelsMask = '0' and interlacedDrawing = '0' and
                          rLtL = '0' and rGtR = '0' and yLtT = '0' and yGtB = '0';
   singlePixelSetup <= unclippedOpaqueRect and rec_sizex = 1 and rec_sizey = 1;
   eightPixelSetup <= unclippedOpaqueRect and rec_sizex = 8 and rec_sizey = 8;

   process (clk2x)
   begin
      if rising_edge(clk2x) then
         if (reset = '1') then
            singleDreqClocks <= 0;
         elsif (ce = '1') then
            if (state = CHECKPOS and singlePixelSetup) then
               singleDreqClocks <= 34;
            elsif (singleDreqClocks > 0) then
               singleDreqClocks <= singleDreqClocks - 1;
            end if;
         end if;
      end if;
   end process;

   requestFifo <= '1' when (state = REQUESTPOS or state = REQUESTTEXTURE or state = REQUESTSIZE) else '0';
   
   requestVRAMEnable <= '1'                        when (state = REQUESTLINE and requestVRAMIdle = '1' and pipeline_stall = '0') else '0';
   requestVRAMXPos   <= unsigned(xPos(9 downto 0)) when (state = REQUESTLINE and pipeline_stall = '0') else (others => '0'); -- gpu-req-hoist: idle applied in gpu.vhd
   requestVRAMYPos   <= unsigned(yPos(8 downto 0)) when (state = REQUESTLINE and pipeline_stall = '0') else (others => '0'); -- gpu-req-hoist: idle applied in gpu.vhd
   requestVRAMSize   <= '0' & rec_sizex            when (state = REQUESTLINE and pipeline_stall = '0') else (others => '0'); -- gpu-req-hoist: idle applied in gpu.vhd
   requestVRAMRaw    <= '1'                        when (state = REQUESTLINE and pipeline_stall = '0') else '0'; -- gpu-req-hoist: the request without the idle input
   
   vramLineEna  <= '1' when (state = PROCPIXELS) else '0';
   vramLineAddr <= unsigned(xPos(9 downto 0)) when (state = PROCPIXELS) else (others => '0');
   
   -- gpu-rect-yend-parallel: yCnt + yAdd and yPos + yAdd as the process forms them (same types, same wrap)
   process (yCnt, yPos, interlacedDrawing)
      variable yAddNow : integer range 1 to 2;
   begin
      yAddNow := 1;
      if (interlacedDrawing = '1') then
         yAddNow := 2;
      end if;
      yEndCntSum <= yCnt + yAddNow;
      yEndPosSum <= yPos + yAddNow;
   end process;
   yEndNow <= '1' when (yEndCntSum >= rec_sizey or yEndPosSum > to_integer(drawingAreaBottom)) else '0';
   -- gpu-rect-area-reg: E3/E4 change the drawing area only while gpu_rect is idle, several clk2x before PROCPIXELS
   process (clk2x)
   begin
      if rising_edge(clk2x) then
         if (drawingAreaLeft <= drawingAreaRight) then areaLR <= '1'; else areaLR <= '0'; end if;
         if (drawingAreaLeft > drawingAreaRight or drawingAreaTop > drawingAreaBottom) then areaBad <= '1'; else areaBad <= '0'; end if;
      end if;
   end process;
   
   process (clk2x)
      variable xrec12 : signed(11 downto 0);
      variable yrec12 : signed(11 downto 0);
      variable xsize  : signed(11 downto 0);
      variable ysize  : signed(11 downto 0);
      variable xdiff  : signed(11 downto 0);
      variable ydiff  : signed(11 downto 0);
      variable ynew   : signed(11 downto 0);
      variable yAdd   : integer range 1 to 2;
   begin
      if rising_edge(clk2x) then
      
         -- must be done here, so it also is effected when ce is off = paused
         if (state = READWAIT) then
            if (requestVRAMDone = '1') then
               state <= PROCPIXELS;
            end if;
         end if;
      
         if (reset = '1') then
         
            completeClocks <= 0;
            state <= IDLE;
         
         elsif (ce = '1') then
            if (completeClocks > 0) then completeClocks <= completeClocks - 1; end if;
         
            done                 <= '0';
            CmdDone              <= '0';
            
            pipeline_new         <= '0';
            pipeline_texture     <= '0';
            pipeline_transparent <= '0';
            pipeline_rawTexture  <= '0';
            pipeline_x           <= (others => '0');
            pipeline_y           <= (others => '0');
            pipeline_cr          <= (others => '0');
            pipeline_cg          <= (others => '0');
            pipeline_cb          <= (others => '0');
            pipeline_u           <= (others => '0');
            pipeline_v           <= (others => '0');
            
            textPalNew           <= '0';
            textPalX             <= (others => '0');
            textPalY             <= (others => '0');
         
            if (state /= IDLE) then
               null;
            end if;
            
            error <= '0';
            if (state = IDLE) then
               timeout <= 0;
            elsif (true) then -- watchdog removed (gpu-no-watchdog)
               timeout  <= timeout + 1;
            else
               error <= '1';
               state <= IDLE;
               done  <= '1';
            end if;
         
            case (state) is
            
               when IDLE =>
                  null;
                  firstPixel   <= '1';
                  if (proc_idle = '1' and fifo_Valid = '1' and fifo_data(31 downto 29) = "011") then
                     state             <= REQUESTPOS;
                     rec_texture       <= fifo_data(26);
                     rec_size          <= fifo_data(28 downto 27);
                     rec_transparency  <= fifo_data(25);
                     rec_rawTexture    <= fifo_data(24);
                     rec_color         <= fifo_data(23 downto 0);
                  end if;
                  
               when REQUESTPOS =>
                  xCnt <= to_unsigned(1, 10);   -- gpu-rect-share
                  yCnt <= (others => '0');
                  case (rec_size) is
                     when "01" =>
                        rec_sizex <= to_unsigned(1, 10);
                        rec_sizey <= to_unsigned(1, 9);
                        
                     when "10" =>
                        rec_sizex <= to_unsigned(8, 10);
                        rec_sizey <= to_unsigned(8, 9);
                        
                     when "11" =>
                        rec_sizex <= to_unsigned(16, 10);
                        rec_sizey <= to_unsigned(16, 9);
                        
                     when others => null;
                  end case;
               
                  if (fifo_Valid = '1') then
                     xrec12     := resize(drawingOffsetX, 12) + signed('0' & fifo_data(10 downto  0));
                     yrec12     := resize(drawingOffsetY, 12) + signed('0' & fifo_data(26 downto 16));                     
                     rec_posx   <= resize(xrec12(10 downto 0), 12);
                     yPos       <= resize(yrec12(10 downto 0), 12);
                     
                     if (rec_texture = '1') then
                        state    <= REQUESTTEXTURE;  
                     elsif (rec_size = "00") then
                        state    <= REQUESTSIZE;  
                     else
                        state    <= CHECKPOS;
                        CmdDone  <= '1'; 
                     end if;
                  end if;
                  
               when REQUESTTEXTURE =>
                  if (fifo_Valid = '1') then
                     uWork         <= unsigned(fifo_data( 7 downto  0));
                     vWork         <= unsigned(fifo_data(15 downto  8));
                     rec_u         <= unsigned(fifo_data( 7 downto  0));
                     textPalX      <= unsigned(fifo_data(21 downto 16)) & "0000";
                     textPalY      <= unsigned(fifo_data(30 downto 22));
                     textPalNew    <= '1';
                     if (rec_size = "00") then
                        state    <= REQUESTSIZE;  
                     else
                        state    <= CHECKPOS;
                        CmdDone  <= '1'; 
                     end if;
                  end if;
            
               when REQUESTSIZE =>
                  if (fifo_Valid = '1') then
                     rec_sizex   <= unsigned(fifo_data(9 downto  0));
                     rec_sizey   <= unsigned(fifo_data(24 downto 16));
                     state       <= CHECKPOS;
                     CmdDone     <= '1'; 
                  end if;
                  
               when CHECKPOS =>
                  if (rec_transparency = '1' or rec_texture = '1') then 
                     null;
                  else
                     null;
                  end if;
               
                  xsize := to_signed(to_integer(rec_sizex), 12);
                  xdiff := (others => '0');
                  if (rLtL = '1') then   -- gpu-rect-share
                     xdiff := to_signed(to_integer(drawingAreaLeft), 12) - rec_posx;
                     xsize := xsize - xdiff;
                  end if;
                  -- Captured forward, unclipped rectangles. Keep indexed semi draws on their old path.
                  repeatBoundary <= '0';
                  if rectForward = '1' and rec_texture = '1' and rec_u(0) = '1'
                     and xdiff = 0 and yLtT = '0'   -- gpu-rect-share
                     and (rectDepth = "10" or (rectDepth = "01" and rec_transparency = '0')) then
                     repeatBoundary <= '1';
                  end if;
                  rec_posx  <= rec_posx + xdiff;
                  xPos      <= rec_posx + xdiff;
                  uWork     <= uWork + unsigned(xdiff(7 downto 0));
                  rec_u     <= rec_u + unsigned(xdiff(7 downto 0));
                  rec_sizex <= unsigned(xsize(9 downto 0)); 
               
                  ysize := to_signed(to_integer(rec_sizey), 12);
                  ydiff := (others => '0');
                  if (yLtT = '1') then   -- gpu-rect-share
                     ydiff := to_signed(to_integer(drawingAreaTop), 12) - yPos;
                     ysize := ysize - ydiff;
                  end if;
                  ynew := yPos + ydiff;
                  if (interlacedDrawing = '1' and (activeLineLSB = ynew(0))) then
                     ydiff := ydiff + 1;
                     ysize := ysize - 1;
                  end if;
                  yPos      <= yPos + ydiff;
                  vWork     <= vWork + unsigned(ydiff(7 downto 0));
                  rec_sizey <= unsigned(ysize(8 downto 0)); 
                  
                  if (singlePixelSetup) then
                     state <= WAIT_RECT_SETUP;
                  elsif (eightPixelSetup) then
                     completeClocks <= 124;
                     state <= PROCPIXELS;
                  elsif (xsize < 1 or ysize < 1 or rGtR = '1' or yGtB = '1') then   -- gpu-rect-share
                     if (REPRODUCIBLEGPUTIMING = '1') then
                        state <= WAITIMING;
                     else
                        state <= IDLE;
                        done  <= '1';
                     end if;
                  elsif (rec_transparency = '1' or DrawPixelsMask = '1') then
                     state  <= REQUESTFIRST;
                  else
                     state  <= PROCPIXELS;
                  end if;
               
               when WAIT_RECT_SETUP =>
                  -- Both waits start together. Setup expires ten enabled
                  -- clocks before the end of the DMA request hold.
                  if (singleDreqClocks = 11) then
                     state <= PROCPIXELS;
                  end if;

               when WAIT_RECT_COMPLETE =>
                  if (completeClocks = 0) then
                     state <= IDLE;
                     done <= '1';
                  end if;

               when REQUESTFIRST =>
                  if (pipeline_busy = '0' and fifoOut_idle = '1') then
                     state <= REQUESTLINE;
                  end if;
                       
               when REQUESTLINE =>
                  if (pipeline_stall = '0' and requestVRAMIdle = '1') then
                     state  <= READWAIT;
                  end if;
                  
               when READWAIT => null; -- handled outside due to ce
               
               when PROCPIXELS =>
                  if (pipeline_stall = '0' and (firstPixel = '0' or pipeline_busy = '0')) then
                     firstPixel <= '0';
                  
                     xCnt  <= xCnt + 1;
                     xPos  <= xPos + 1;
                     uWork <= uWork + 1;
                     
                     if (xCnt = rec_sizex or xPos >= to_integer(drawingAreaRight)) then   -- gpu-rect-share: xCnt counts from 1; -- gpu-rect-xend: was xCnt + 1 >= rec_sizex or xPos + 1 > right
                        yAdd := 1;
                        if (interlacedDrawing = '1') then
                           yAdd := 2;
                        end if;
                        yCnt  <= yEndCntSum;   -- gpu-rect-share: = yCnt + yAdd
                        ypos  <= yEndPosSum;   -- gpu-rect-share: = yPos + yAdd
                        vWork <= vWork + yAdd;
                        if (yEndNow = '1') then -- gpu-rect-yend-parallel
                           if (REPRODUCIBLEGPUTIMING = '1') then
                              state <= WAITIMING;
                           elsif (completeClocks > 0) then
                              state <= WAIT_RECT_COMPLETE;
                           else
                              state <= IDLE;
                              done  <= '1';
                           end if;
                        else
                           xPos  <= rec_posx;
                           xCnt  <= to_unsigned(1, 10);   -- gpu-rect-share
                           uWork <= rec_u;
                           if (rec_transparency = '1' or DrawPixelsMask = '1') then
                              state <= REQUESTLINE;
                           end if;
                        end if;
                     end if; 
                     
                     if (areaLR = '1' and yGtB = '0') then   -- gpu-rect-share; -- gpu-rect-area: x >= left, x <= right, y >= top hold by construction
                        pipeline_new         <= '1';
                        pipeline_texture     <= rec_texture;
                        pipeline_transparent <= rec_transparency;
                        pipeline_rawTexture  <= rec_rawTexture;
                        pipeline_x           <= unsigned(xPos(9 downto 0));
                        pipeline_y           <= unsigned(yPos(8 downto 0));
                        pipeline_cr          <= unsigned(rec_color( 7 downto  0));
                        pipeline_cg          <= unsigned(rec_color(15 downto  8));
                        pipeline_cb          <= unsigned(rec_color(23 downto 16));
                        pipeline_u <= uWork;
                        if repeatBoundary = '1' and uWork(1 downto 0) = "00"
                           and (rectDepth = "10" or uWork(2) = '0') then
                           pipeline_u <= uWork - 1;
                        end if;
                        pipeline_v           <= vWork;
                     end if;
                  end if;
               
                  if (areaBad = '1') then -- gpu-rect-area-reg: was drawingAreaLeft > drawingAreaRight or drawingAreaTop > drawingAreaBottom
                     if (REPRODUCIBLEGPUTIMING = '1') then
                        state <= WAITIMING;
                     else
                        state <= IDLE;
                        done  <= '1';
                     end if;
                  end if;
                  
                when WAITIMING =>
                  if (clk2xIndex = '0' and drawTiming + 4 >= targetTiming) then
                     state <= IDLE;
                     done  <= '1';
                  end if;
                       
            end case;
         
         end if;
         
      end if;
   end process; 


end architecture;





