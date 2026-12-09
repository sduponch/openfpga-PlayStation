-- GPL-2.0 derived bounded VRAM read-wrap arithmetic.
library IEEE;
use IEEE.std_logic_1164.all;  
use IEEE.numeric_std.all; 
use STD.textio.all;

library mem;
use work.pGPU.all;

entity gpu is
   port 
   (
      clk1x                : in  std_logic;
      clk2x                : in  std_logic;
      clk2xIndex           : in  std_logic;
      clkvid               : in  std_logic;
      ce                   : in  std_logic;
      reset                : in  std_logic;
      
      allowunpause         : out std_logic;
      savestate_busy       : in  std_logic;
      system_paused        : in  std_logic;
      
      ditherOff            : in  std_logic;
      interlaced480pHack   : in  std_logic;
      REPRODUCIBLEGPUTIMING: in  std_logic;
      videoout_on          : in  std_logic;
      isPal                : in  std_logic;
      pal60                : in  std_logic;
      fpscountOn           : in  std_logic;
      noTexture            : in  std_logic;
      textureFilter        : in  std_logic_vector(1 downto 0);
      textureFilterStrength: in  std_logic_vector(1 downto 0);
      textureFilter2DOff   : in  std_logic;
      dither24             : in  std_logic;
      render24             : in  std_logic;
      drawSlow             : in  std_logic;
      paceOn               : in  std_logic := '1'; -- gpu-pace-turbo
      debugmodeOn          : in  std_logic;
      syncVideoOut         : in  std_logic;
      syncInterlace        : in  std_logic;
      rotate180            : in  std_logic;
      fixedVBlank          : in  std_logic;
      vCrop                : in  std_logic_vector(1 downto 0);
      hCrop                : in  std_logic;

	  oldGPU               : in  std_logic;

      Gun1CrosshairOn      : in  std_logic;
      Gun1X                : in  unsigned(7 downto 0);
      Gun1Y_scanlines      : in  unsigned(8 downto 0);
      Gun1offscreen        : in  std_logic;
      Gun1IRQ10            : out std_logic;

      Gun2CrosshairOn      : in  std_logic;
      Gun2X                : in  unsigned(7 downto 0);
      Gun2Y_scanlines      : in  unsigned(8 downto 0);
      Gun2offscreen        : in  std_logic;
      Gun2IRQ10            : out std_logic;
	  
      cdSlow               : in  std_logic;
      
      errorOn              : in  std_logic;
      errorEna             : in  std_logic;
      errorCode            : in  unsigned(3 downto 0);
      
      LBAOn                : in  std_logic;
      LBAdisplay           : in  unsigned(19 downto 0);
      
      errorLINE            : out std_logic;
      errorRECT            : out std_logic;
      errorPOLY            : out std_logic;
      errorGPU             : out std_logic;
      errorMASK            : out std_logic;
      errorFIFO            : out std_logic;
      
      bus_addr             : in  unsigned(3 downto 0); 
      bus_dataWrite        : in  std_logic_vector(31 downto 0);
      bus_read             : in  std_logic;
      bus_write            : in  std_logic;
      bus_dataRead         : out std_logic_vector(31 downto 0);
      save_gpu_ranges      : out std_logic_vector(63 downto 0);   -- gp0-wait-bound: bit 63 gp0_bound_fired
      bus_stall            : out std_logic := '0';
      
      dmaOn                : in  std_logic;
      gpu_dmaRequest       : out std_logic;
      gpu_dmaDrawActive    : out std_logic;
      DMA_GPU_waiting      : in  std_logic;
      DMA_GPU_writeEna     : in  std_logic;
      DMA_GPU_readEna      : in  std_logic;
      DMA_GPU_write        : in  std_logic_vector(31 downto 0);
      DMA_GPU_read         : out std_logic_vector(31 downto 0);
      
      irq_VBLANK           : out std_logic := '0';
      irq_GPU              : out std_logic := '0';
           
      vram_pause           : in  std_logic;
      vram_paused          : out std_logic := '0';
      vram_BUSY            : in  std_logic;                    
      vram_DOUT            : in  std_logic_vector(63 downto 0);
      vram_DOUT_READY      : in  std_logic;
      vram_BURSTCNT        : out std_logic_vector(7 downto 0) := (others => '0'); 
      vram_ADDR            : out std_logic_vector(27 downto 0) := (others => '0');                       
      vram_DIN             : out std_logic_vector(63 downto 0) := (others => '0');
      vram_BE              : out std_logic_vector(7 downto 0) := (others => '0'); 
      vram_WE              : out std_logic := '0';
      vram_RD              : out std_logic := '0';     

      hblank_tmr           : out std_logic := '0';
      vblank_tmr           : out std_logic := '0';
      dotclock             : out std_logic;
      
      video_hsync          : out std_logic := '0';
      video_vsync          : out std_logic := '0';
      video_hblank         : out std_logic := '0';
      video_vblank         : out std_logic := '0';
      video_dispblank      : out std_logic := '1';   -- PSXEarly fill display
      video_DisplayWidth   : out unsigned(10 downto 0);
      video_DisplayHeight  : out unsigned( 9 downto 0);
      video_DisplayOffsetX : out unsigned( 9 downto 0) := (others => '0'); 
      video_DisplayOffsetY : out unsigned( 8 downto 0) := (others => '0'); 
      video_ce             : out std_logic;
      video_interlace      : out std_logic;
      video_r              : out std_logic_vector(7 downto 0);
      video_g              : out std_logic_vector(7 downto 0);
      video_b              : out std_logic_vector(7 downto 0);
      video_isPal          : out std_logic;
      video_fbmode         : out std_logic;
      video_fb24           : out std_logic;
      video_hResMode       : out std_logic_vector(2 downto 0);
      video_frameindex     : out std_logic_vector(3 downto 0);
      
-- synthesis translate_off
      export_gtm           : out unsigned(11 downto 0);
      export_line          : out unsigned(11 downto 0);
      export_gpus          : out unsigned(31 downto 0);
      export_gobj          : out unsigned(15 downto 0) := (others => '0');
-- synthesis translate_on
      
      loading_savestate    : in  std_logic;
      SS_reset             : in  std_logic;
      SS_DataWrite         : in  std_logic_vector(31 downto 0);
      SS_Adr               : in  unsigned(2 downto 0);
      SS_wren_GPU          : in  std_logic;
      SS_wren_Timing       : in  std_logic;
      SS_rden_GPU          : in  std_logic;
      SS_rden_Timing       : in  std_logic;
      SS_DataRead_GPU      : out std_logic_vector(31 downto 0);
      SS_DataRead_Timing   : out std_logic_vector(31 downto 0);
      SS_Idle              : out std_logic
   );
end entity;

-- gpu-div-sm: GPU-only copy (sign-magnitude, via gpu-div-comb) of divider-bank/divider.vhd (the CPU keeps the original)
-- SPDX-License-Identifier: GPL-2.0-only
-- Private adaptation of the pinned PSX_MiSTer signed restoring divider.
-- Reuse a bank for unconsumed numerator bits and accumulated quotient bits.
-- Intermediate quotient/remainder values while busy are not preserved.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity gpu_lane_divider is
   port (
      clk       : in std_logic;
      start     : in std_logic;
      done      : out std_logic := '0';
      busy      : out std_logic := '0';
      dividend  : in signed;
      divisor   : in signed;
      quotient  : out signed;
      remainder : out signed
   );
end entity;

architecture packed of gpu_lane_divider is
   signal work_q : unsigned(dividend'length downto 0) := (others => '0');
   signal divisor_q : unsigned(divisor'length downto 0);
   signal remainder_q : unsigned(divisor'length downto 0);
   signal digit : integer range 0 to quotient'length := 0;
   signal active : boolean := false;
   signal done_q : std_logic := '0';
   signal sign_n, sign_d : std_logic := '0';
begin
   assert dividend'length = quotient'length and dividend'right = 0 and
          divisor'right = 0 and quotient'right = 0 and remainder'right = 0 and
          remainder'length = divisor'length
      report "Packed divider requires the selected equal dividend/quotient and divisor/remainder widths"
      severity failure;
   process(clk)
      variable r_next, diff : unsigned(divisor'length downto 0);
      variable bit_q : std_logic;
   begin
      if rising_edge(clk) then
         done_q <= '0';
         busy <= '0';
         r_next := remainder_q;
         if start = '1' then
            busy <= '1';
            active <= true;
            digit <= quotient'length;
            work_q <= '0' & unsigned(dividend(dividend'left - 1 downto 0)) & '0'; -- gpu-div-sm: magnitude in, sign in bit 44
            divisor_q <= unsigned(resize(divisor, divisor'length + 1));   -- lab-div: sign-extended, no abs
            sign_n <= dividend(dividend'left);
            sign_d <= divisor(divisor'left);
            r_next := (others => '0');
         elsif active then
            busy <= '1';
            -- lab-div: r - |d| as one add/subtract chain on the latched sign
            diff := remainder_q + (divisor_q xor (divisor_q'range => not sign_d)) + ("" & not sign_d);
            if diff(diff'left) = '0' then
               r_next := shift_left(diff, 1);
               bit_q := '1';
            else
               r_next := shift_left(remainder_q, 1);
               bit_q := '0';
            end if;
            r_next(0) := work_q(work_q'left);
            work_q <= work_q(work_q'left-1 downto 0) & bit_q;
            if digit = 0 then
               active <= false;
               done_q <= '1';
            else
               digit <= digit - 1;
            end if;
         end if;
         remainder_q <= r_next;
         -- gpu-div-comb: quotient is driven outside the process (no register)
         if sign_n = '1' then
            remainder <= -signed(r_next(remainder'left+1 downto 1));
         else
            remainder <= signed(r_next(remainder'left+1 downto 1));
         end if;
         done <= done_q;
      end if;
   end process;
   -- gpu-div-comb: the old register's value from done on (work_q and the signs are steady until the next start)
   quotient <= signed((sign_n xor sign_d) & std_logic_vector(work_q(quotient'left - 1 downto 0))); -- gpu-div-sm: sign | magnitude
end architecture;


-- gpu-fill-pending (gpu-fill-onewriter): one pending fill rectangle, cleared in the background on the VRAM port;
-- every fill comes here (interlaced, wrapping, render24 / 480p hack too)
library IEEE;
use IEEE.std_logic_1164.all;
use IEEE.numeric_std.all;

entity gpu_fill_pending is
   port (
      clk        : in  std_logic;
      reset      : in  std_logic;
      start      : in  std_logic;
      s_x1w      : in  unsigned(7 downto 0);   -- first word of a line (x / 4)
      s_nw       : in  unsigned(8 downto 0);   -- words per line (1..256)
      s_y1       : in  unsigned(8 downto 0);
      s_h        : in  unsigned(8 downto 0);   -- lines (1..511)
      s_color    : in  std_logic_vector(14 downto 0);
      s_ilace    : in  std_logic;              -- interlaced drawing (not the 480p hack): skip the active field's lines
      lsb        : in  std_logic;              -- the active field (activeLineLSB), live
      idraw      : in  std_logic;              -- interlaced drawing, live (480p hack first-write drop)
      r24        : in  std_logic;              -- render24: mirror write to bank 04, zeros
      h480       : in  std_logic;              -- 480p hack: mirror write to bank 1 & frameidx, the colour
      frameidx   : in  std_logic_vector(1 downto 0);
      active     : out std_logic;
      covers     : out std_logic;   -- the offered rectangle covers the pending one (restart allowed; never when one wraps)
      wreq_o     : out std_logic;
      yield_i    : in  std_logic;
      g_RD       : in  std_logic;
      g_scan     : in  std_logic := '0';
      q_addr     : in  std_logic_vector(16 downto 0) := (others => '0');   -- gpu-fill-nostarve: the pixel FIFO head (row, word)
      q_stall    : out std_logic;                                         -- that write would stall: leave it queued
      g_WE       : in  std_logic;
      g_ADDR     : in  std_logic_vector(27 downto 0);
      g_BURSTCNT : in  std_logic_vector(7 downto 0);
      g_DIN      : in  std_logic_vector(63 downto 0);
      g_BE       : in  std_logic_vector(7 downto 0);
      g_BUSY     : out std_logic;
      g_DOUT     : out std_logic_vector(63 downto 0);
      g_DOUT_READY : out std_logic;
      m_RD       : out std_logic;
      m_WE       : out std_logic;
      m_ADDR     : out std_logic_vector(27 downto 0);
      m_BURSTCNT : out std_logic_vector(7 downto 0);
      m_DIN      : out std_logic_vector(63 downto 0);
      m_BE       : out std_logic_vector(7 downto 0);
      m_BUSY     : in  std_logic;
      m_DOUT     : in  std_logic_vector(63 downto 0);
      m_DOUT_READY : in std_logic
   );
end entity;

architecture arch of gpu_fill_pending is
   signal end_x : unsigned(7 downto 0) := (others => '0');
   signal end_y : unsigned(8 downto 0);
   signal incoming_end_x, pending_end_x : unsigned(8 downto 0) := (others => '0');
   signal incoming_end_y, pending_end_y : unsigned(9 downto 0) := (others => '0');
   function inside_ring(p, first, limit : unsigned) return boolean is
   begin
      if first <= limit then
         return p >= first and p < limit;
      end if;
      return p >= first or p < limit;
   end function;
   signal act      : std_logic := '0';
   signal x1w      : unsigned(7 downto 0) := (others => '0');
   signal nw       : unsigned(8 downto 0) := (others => '0');
   signal y1       : unsigned(8 downto 0) := (others => '0');
   signal h        : unsigned(8 downto 0) := (others => '0');
   signal wrapped  : std_logic := '0';                          -- the pending rectangle wraps in x or y
   signal ilace    : std_logic := '0';
   signal wc       : unsigned(7 downto 0) := (others => '0');   --           word, from x1w
   signal phase    : std_logic := '0';                          -- 1: the mirror write of word (row, wc)
   signal color    : std_logic_vector(14 downto 0) := (others => '0');
   signal wreq     : std_logic := '0';
   signal row      : unsigned(8 downto 0) := (others => '0');
   signal colw     : unsigned(7 downto 0);
   signal mirror   : std_logic;
   signal skipLine : std_logic;                                 -- interlaced: this line is the active field's
   signal dropFirst : std_logic;                                -- 480p hack + interlaced: no first write on this line
   signal stall    : std_logic;
   signal rstall   : std_logic;
   signal gy       : unsigned(8 downto 0);
   signal gx       : unsigned(7 downto 0);
   signal burst_start_limit : unsigned(7 downto 0);
   signal snew_wrap : std_logic;
   signal colorw   : std_logic_vector(63 downto 0);
   signal bank     : std_logic_vector(7 downto 0);
   signal qy : unsigned(8 downto 0); signal qx : unsigned(7 downto 0);
   signal sb_on, sb_rowpend : std_logic := '0'; signal sb_x, sb_wc, sb_idx : unsigned(7 downto 0) := (others => '0');
   signal rsub, sb_pend : std_logic;
begin
   active <= act;
   wreq_o <= wreq;
   colw   <= x1w + wc;
   mirror <= r24 or h480;
   skipLine  <= '1' when (ilace = '1' and lsb = row(0)) else '0';   -- @PARITY@
   dropFirst <= '1' when (h480 = '1' and idraw = '1' and lsb = row(0)) else '0';   -- @SUPPRESS@
   colorw <= ('0' & color) & ('0' & color) & ('0' & color) & ('0' & color);
   bank   <= x"04" when r24 = '1' else "000001" & frameidx;   -- gpu.vhd WRITESECOND: render24 first

   -- covers: the new rectangle holds the pending one; never when either wraps
   incoming_end_x <= ('0' & s_x1w) + s_nw;
   incoming_end_y <= ('0' & s_y1) + s_h;
   snew_wrap <= '1' when (incoming_end_x > 256 or incoming_end_y > 512) else '0';
   covers <= '1' when (wrapped = '0' and snew_wrap = '0' and s_x1w <= x1w and incoming_end_x >= pending_end_x and
                       s_y1 <= y1 and incoming_end_y >= pending_end_y) else '0';

   -- The GPU's own request in absolute VRAM coordinates.
   gy  <= unsigned(g_ADDR(19 downto 11));
   gx  <= unsigned(g_ADDR(10 downto 3));
   -- a write to a word the clear has not passed waits (bank 0 only; the mirror write follows its first write)
   -- Select the relevant interval for the current scan row.
   end_x <= x1w when nw(8) = '1' else pending_end_x(7 downto 0);
   end_y <= pending_end_y(8 downto 0);
   stall <= '1' when (false and g_WE = '1' and act = '1' and g_ADDR(27 downto 20) = x"00" and
                      h /= 0 and inside_ring(gy, row, end_y) and
                      ((gy /= row and (nw(8) = '1' or inside_ring(gx, x1w, end_x))) or
                       (gy = row and ('0' & wc) < nw and
                         ((nw(8) = '1' and wc = 0) or inside_ring(gx, colw, end_x)))))
            else '0';   -- gpu-fill-write-range-lean
   qy <= unsigned(q_addr(16 downto 8)); qx <= unsigned(q_addr(7 downto 0));
   q_stall <= '1' when (act = '1' and h /= 0 and inside_ring(qy, row, end_y) and
                        ((qy /= row and (nw(8) = '1' or inside_ring(qx, x1w, end_x))) or
                         (qy = row and ('0' & wc) < nw and ((nw(8) = '1' and wc = 0) or inside_ring(qx, colw, end_x)))))
              else '0';   -- gpu-fill-nostarve
   -- gpu-fill-nostarve: a bank-0 read of rows the clear has not finished is substituted (not stalled) unless interlaced
   rsub <= '1' when (act = '1' and ilace = '0' and h /= 0 and g_ADDR(27 downto 20) = x"00" and inside_ring(gy, row, end_y)) else '0';
   sb_idx <= sb_x - x1w;
   sb_pend <= '1' when (sb_on = '1' and (nw(8) = '1' or ('0' & sb_idx) < nw) and (sb_rowpend = '1' or sb_idx >= sb_wc)) else '0';
   -- a read of a pending line whose burst meets the rectangle's words waits (the video output's reads pass)
   -- Starts whose burst reaches past the fill origin. Count zero means 256 words.
   -- The +1 keeps a burst ending exactly at the origin outside this interval.
   burst_start_limit <= x1w + 1 - unsigned(g_BURSTCNT);
   -- render24 reads the second plane (bank 04) before the word itself: those reads wait too
   rstall <= '1' when (g_RD = '1' and g_scan = '0' and act = '1' and ((g_ADDR(27 downto 20) = x"00" and ilace = '1') or (r24 = '1' and g_ADDR(27 downto 20) = x"04")) and
                       h /= 0 and inside_ring(gy, row, end_y) and
                       (nw(8) = '1' or inside_ring(gx, x1w, end_x) or
                        inside_ring(gx, burst_start_limit, x1w))) else '0'; -- gpu-fill-read-range

   m_RD       <= '0'      when wreq = '1' else g_RD and not rstall;
   m_WE       <= '1'      when wreq = '1' else g_WE and not stall;
   m_ADDR     <= bank & std_logic_vector(row) & std_logic_vector(colw) & "000" when (wreq = '1' and phase = '1') else
                 x"00" & std_logic_vector(row) & std_logic_vector(colw) & "000" when wreq = '1' else g_ADDR;
   m_BURSTCNT <= x"01"    when wreq = '1' else g_BURSTCNT;
   m_DIN      <= colorw   when (wreq = '1' and (phase = '0' or h480 = '1')) else x"0000000000000000" when wreq = '1' else g_DIN;
   m_BE       <= x"FF"    when wreq = '1' else g_BE;
   g_BUSY     <= '1'      when wreq = '1' else m_BUSY or stall or rstall;
   g_DOUT       <= colorw when sb_pend = '1' else m_DOUT;   -- gpu-fill-nostarve
   g_DOUT_READY <= m_DOUT_READY;

   process (clk)
      variable vact, vph, vadv, vwant : std_logic;
      variable vrow : unsigned(8 downto 0);
      variable vwc : unsigned(7 downto 0);
   begin
      if rising_edge(clk) then
         vact := act; vph := phase; vwc := wc; vadv := '0';
         vrow := row;
         if (wreq = '1' and m_BUSY = '0') then                     -- the presented write was taken
            if (vph = '0' and mirror = '1') then vph := '1'; else vph := '0'; vadv := '1'; end if;
         elsif (wreq = '0' and act = '1' and skipLine = '1') then  -- interlaced: the rest of this line is skipped
            vwc := (others => '1'); vph := '0'; vadv := '1';
         elsif (wreq = '0' and act = '1' and phase = '0' and dropFirst = '1' and mirror = '1') then   -- 480p hack: no first write here
            vph := '1';
         end if;
         if (vadv = '1') then                                       -- next word / line
            if ('0' & vwc) + 1 >= nw then
               vwc := (others => '0');
               -- A nonempty fill reaches end_y after its last row, including wrap.
               if (h = 0 or vrow + 1 = end_y) then
                  vact := '0';
               else
                  vrow := vrow + 1;
               end if;
            else
               vwc := vwc + 1;
            end if;
         end if;
         act <= vact; phase <= vph; wc <= vwc;
         row <= vrow;  -- current absolute row, including VRAM wrap

         -- the next write is presented when the GPU has no request of its own (a held GPU request overrides a yield)
         vwant := vact;
         if (ilace = '1' and lsb = vrow(0)) then vwant := '0'; end if;                                  -- skipped next clock
         if (h480 = '1' and idraw = '1' and lsb = vrow(0) and vph = '0') then vwant := '0'; end if;   -- first write dropped next clock
         if (wreq = '1' and m_BUSY = '1') then
            null;                                                  -- hold the request until it is taken
         elsif (vwant = '1' and (yield_i = '0' or stall = '1') and (g_RD = '0' or rstall = '1') and (g_WE = '0' or stall = '1')) then
            wreq <= '1';
         else
            wreq <= '0';
         end if;

         if (wreq = '0' and g_RD = '1' and rstall = '0' and m_BUSY = '0') then   -- gpu-fill-nostarve: a read is accepted
            sb_on <= rsub; sb_x <= gx; sb_wc <= wc; if (gy /= row) then sb_rowpend <= '1'; else sb_rowpend <= '0'; end if;
         elsif (m_DOUT_READY = '1') then
            sb_x <= sb_x + 1;
         end if;
         if (start = '1') then   -- also while active, when the new rectangle covers the old one
            act <= '1'; x1w <= s_x1w; nw <= s_nw; y1 <= s_y1; h <= s_h; color <= s_color; ilace <= s_ilace;
            wc <= (others => '0'); phase <= '0'; wrapped <= snew_wrap; wreq <= '0';
            row <= s_y1;
            pending_end_x <= incoming_end_x;
            pending_end_y <= incoming_end_y;
         end if;
         if (reset = '1') then act <= '0'; wreq <= '0'; phase <= '0'; end if;
      end if;
   end process;
end architecture;

architecture arch of gpu is
  
   signal softReset                 : std_logic := '0';
   signal softResetPal              : std_logic := '0'; -- PAL bit to use on soft reset
   signal consolePal_meta, consolePal_sync : std_logic := '0';
   signal palDrawAcc  : unsigned(9 downto 0) := (others => '0'); -- gpu-pal-drawclk
   signal palDrawK    : unsigned(9 downto 0);   -- gpu-top-adders
   signal palDrawHold : std_logic := '0';
   attribute altera_attribute : string;
   attribute altera_attribute of consolePal_meta, consolePal_sync : signal is
      "-name SYNCHRONIZER_IDENTIFICATION FORCED_IF_ASYNCHRONOUS; -name AUTO_SHIFT_REGISTER_RECOGNITION OFF";
   attribute preserve : boolean;
   attribute preserve of consolePal_meta, consolePal_sync : signal is true;
   signal drawer_reset              : std_logic := '0';
   
   signal videoout_settings         : tvideoout_settings;
   signal videoout_reports          : tvideoout_reports;
   signal videoout_out              : tvideoout_out;
   
   signal GPUREAD                   : std_logic_vector(31 downto 0) := (others => '0');
   signal GPUSTAT                   : std_logic_vector(31 downto 0) := (others => '0');
   signal GPUSTAT_TextPageX         : std_logic_vector(3 downto 0);
   signal GPUSTAT_TextPageY         : std_logic;
   signal GPUSTAT_Transparency      : std_logic_vector(1 downto 0);
   signal GPUSTAT_TextPageColors    : std_logic_vector(1 downto 0);
   signal GPUSTAT_Dither            : std_logic;
   signal GPUSTAT_DrawToDisplay     : std_logic;
   signal GPUSTAT_SetMask           : std_logic;
   signal GPUSTAT_DrawPixelsMask    : std_logic;
   signal GPUSTAT_ReverseFlag       : std_logic;
   signal GPUSTAT_TextureDisable    : std_logic;
   signal texDisableAllow           : std_logic := '0';  -- prepare_gpu_texpage: GP1(09h) bit 0
   signal GPUSTAT_HorRes2           : std_logic := '0';
   signal GPUSTAT_HorRes1           : std_logic_vector(1 downto 0) := "00";
   signal GPUSTAT_VerRes            : std_logic := '0';
   signal GPUSTAT_PalVideoMode      : std_logic := '0';
   signal GPUSTAT_ColorDepth24      : std_logic := '0';
   signal GPUSTAT_VertInterlace     : std_logic := '0';
   signal GPUSTAT_DisplayDisable    : std_logic := '1';
   signal GPUSTAT_IRQRequest        : std_logic;
   signal GPUSTAT_DMADataRequest    : std_logic;
   signal GPUSTAT_ReadyRecCmd       : std_logic;
   signal GPUSTAT_ReadySendVRAM     : std_logic;
   signal GPUSTAT_ReadyRecDMA       : std_logic;
   signal GPUSTAT_FIFOReady         : std_logic := '1';
   signal GPUSTAT_DMADirection      : std_logic_vector(1 downto 0);
      
   signal vramRange                 : unsigned(18 downto 0) := (others => '0');
   signal hDisplayRange             : unsigned(23 downto 0) := x"C60260";
   signal vDisplayRange             : unsigned(19 downto 0) := x"3FC10";
      
   signal drawMode                  : unsigned(13 downto 0) := (others => '0');
      
   signal textureWindow             : unsigned(19 downto 0) := (others => '0');
   signal textureWindow_AND_X       : unsigned(7 downto 0) := (others => '0');
   signal textureWindow_AND_Y       : unsigned(7 downto 0) := (others => '0');   
   signal textureWindow_OR_X        : unsigned(7 downto 0) := (others => '0');
   signal textureWindow_OR_Y        : unsigned(7 downto 0) := (others => '0');
      
   signal drawingAreaLeft           : unsigned(9 downto 0) := (others => '0');
   signal drawingAreaRight          : unsigned(9 downto 0) := (others => '0');
   signal drawingAreaTop            : unsigned(8 downto 0) := (others => '0');
   signal drawingAreaBottom         : unsigned(8 downto 0) := (others => '0');
   signal drawingOffsetX            : signed(10 downto 0) := (others => '0');
   signal drawingOffsetY            : signed(10 downto 0) := (others => '0');
   signal interlacedDrawing         : std_logic;
      
   -- FIFO IN  
   signal fifoIn_reset              : std_logic; 
   signal fifoIn_Din                : std_logic_vector(31 downto 0);
   signal bus_read_stall : std_logic := '0';
   signal bus_gp0_accepted : std_logic := '0';
   signal gp0_wait_vs : unsigned(1 downto 0) := "00";   -- gp0-wait-bound: vsync edges a GP0 word has waited
   signal gp0_vs_last : std_logic := '0';
   signal gp0_bound_fired : std_logic := '0';   -- gp0-wait-bound: the bound ended a wait since reset
   signal gp0_bypass : std_logic := '0';   -- gp0-wait-bound: after the bound, no stall until the FIFO drains
   signal fifoIn_Wr                 : std_logic; 
   signal fifoIn_Dout               : std_logic_vector(31 downto 0);
   signal fifoIn_Rd                 : std_logic;
   signal fifoIn_Empty              : std_logic;
   signal fifoIn_Full               : std_logic;
   signal fifoIn_Count              : unsigned(7 downto 0) := (others => '0');
   signal fifoIn_NearFull           : std_logic; -- gpu-stat26
   signal fifoIn_Valid              : std_logic;
   signal fifoIn_Pending            : unsigned(8 downto 0);
      
   -- Processing  
   signal proc_idle                 : std_logic;
   signal proc_idle_pace            : std_logic; -- same-edge, local pacing copy
   signal proc_done                 : std_logic;
   --signal proc_CmdDone              : std_logic;
   signal proc_requestFifo          : std_logic;
   signal fifoIn_lastWrClass        : std_logic_vector(2 downto 0) := "000"; -- gpu-up061: line
   signal proc_cmdClass             : std_logic_vector(2 downto 0) := "000"; -- gpu-up061: line
   signal cmdQueued_dreqHold        : std_logic; -- gpu-up061: line
   signal costScanRect : std_logic := '0';
   signal scanDrawSlot : std_logic;
   signal costIssue, costReqLast : std_logic := '0'; -- gpu-cost-terms
   signal costKind               : std_logic_vector(1 downto 0) := "00"; -- gpu-cost-terms
   signal costShade, costQuad    : std_logic := '0'; -- gpu-cost-terms
   signal costTexPoly            : std_logic := '0'; -- gpu-texel-floor
   signal costSetup              : signed(17 downto 0) := (others => '0'); -- gpu-cost-terms
   signal costLineFirst          : std_logic := '0'; -- gpu-line-setup: a line command's first segment
   signal costRect, costRectTex  : std_logic := '0'; -- gpu-rect-setup
   signal costSemiCmd            : std_logic := '0'; -- gpu-tex-poly-setup: the command's semi bit
   
   signal pixelStall                : std_logic;
   signal pixelColor                : std_logic_vector(15 downto 0);
   signal pixelColor2               : std_logic_vector(15 downto 0);
   signal pixelAddr                 : unsigned(19 downto 0);
   signal pixelWrite                : std_logic;
      
   signal pixel64data               : std_logic_vector(63 downto 0) := (others => '0');
   signal pixel64data2              : std_logic_vector(63 downto 0) := (others => '0');
   signal pixel64wordEna            : std_logic_vector(3 downto 0) := (others => '0');
   signal pixel64addr               : std_logic_vector(16 downto 0) := (others => '0');
   signal pixel64filled             : std_logic := '0';
   signal pixel64source             : std_logic := '0';
   signal pixel64check              : std_logic := '0'; -- gpu-mask-check
   signal maskReady                 : std_logic := '0';
   signal maskBits                  : std_logic_vector(3 downto 0) := (others => '0');
   signal maskUse                   : std_logic_vector(3 downto 0);
   signal pixel64timeout            : integer range 0 to 15;
      
   -- workers  
   type t_div_array is array(0 to 5) of div_type;
   signal div_array                 : t_div_array;
   -- gpu-recip: the shared-divisor gradient unit, driven by line or polygon
   signal line_recipStart, poly_recipStart, recipStart : std_logic;
   signal line_recipDivisor, poly_recipDivisor, recipDivisor : signed(20 downto 0);
   signal line_gradValid, poly_gradValid, gradValid : std_logic;
   signal line_gradN, poly_gradN, gradN : signed(20 downto 0);
   signal line_gradIdx, poly_gradIdx, gradIdx : unsigned(3 downto 0);
   signal recipReady, gradOutValid : std_logic;
   signal gradOutIdx : unsigned(3 downto 0);
   signal gradOutQ : signed(31 downto 0);
   
   signal vramFill_requestFifo      : std_logic; 
   signal vramFill_done             : std_logic; 
   signal vramFill_CmdDone          : std_logic;
   signal fillCpuSingles            : std_logic := '0'; 
   signal vramFill_pixelColor       : std_logic_vector(15 downto 0);
   signal vramFill_pixelAddr        : unsigned(19 downto 0);
   signal vramFill_pixelWrite       : std_logic;   
   signal vramFill_bg, vramFill_wdone : std_logic; -- gpu-fill-post
   signal fillHold, fifoIn_ValidG : std_logic; -- gpu-fill-post: a command word waits for the fill's writer
      
   signal cpu2vram_requestFifo      : std_logic; 
   signal xferWords                 : unsigned(7 downto 0) := (others => '0'); -- gpu-xfer-debt: DMA words in this block
   signal xferDrainCnt              : unsigned(5 downto 0) := (others => '1'); -- gpu-xfer-debt: clk2x since the FIFO drained
   signal xferPer                   : signed(13 downto 0) := (others => '0'); -- gpu-xfer-period: PS1 block time owed, 1/32 clk2x
   signal xferGap                   : unsigned(1 downto 0) := (others => '1'); -- gpu-xfer-first: clk2x since the last DMA word, saturating
   signal xferOK                    : std_logic := '1'; -- gpu-xfer-debt: the block's PS1 time has passed
   signal xferDebt                  : unsigned(14 downto 0) := (others => '0'); -- gpu-xfer-debt: 1/16 clk2x owed (readback)
   signal v2cHold, v2cPop           : std_logic := '0'; -- gpu-xfer-debt
   signal cpu2vram_done             : std_logic; 
   --signal cpu2vram_CmdDone          : std_logic; 
   signal cpu2vram_pixelColor       : std_logic_vector(15 downto 0);
   signal cpu2vram_pixelAddr        : unsigned(19 downto 0);
   signal cpu2vram_pixelWrite       : std_logic;
      
   signal vram2vram_requestFifo     : std_logic; 
   signal vram2vram_done            : std_logic; 
   signal vram2vram_lineEnd         : std_logic; -- gpu-copy-line
   signal costCopyCmd               : std_logic := '0'; -- gpu-copy-cmd: a copy command was dispatched
   --signal vram2vram_CmdDone         : std_logic; 
   signal vram2vram_pixelColor      : std_logic_vector(15 downto 0);
   signal vram2vram_pixelAddr       : unsigned(19 downto 0);
   signal vram2vram_pixelWrite      : std_logic;
   signal vram2vram_reqVRAMEnable   : std_logic;
   signal vram2vram_reqVRAMRaw      : std_logic; -- gpu-req-hoist
   signal vram2vram_reqVRAMXPos     : unsigned(9 downto 0);
   signal vram2vram_reqVRAMYPos     : unsigned(8 downto 0);
   signal vram2vram_reqVRAMSize     : unsigned(10 downto 0);
   signal vram2vram_vramLineEna     : std_logic;
   signal vram2vram_vramLineAddr    : unsigned(9 downto 0);
   
   signal vram2cpu_requestFifo      : std_logic; 
   signal vram2cpu_done             : std_logic; 
   --signal vram2cpu_CmdDone          : std_logic; 
   signal vram2cpu_reqVRAMEnable    : std_logic;
   signal vram2cpu_reqVRAMRaw       : std_logic; -- gpu-req-hoist
   signal vram2cpu_reqVRAMXPos      : unsigned(9 downto 0);
   signal vram2cpu_reqVRAMYPos      : unsigned(8 downto 0);
   signal vram2cpu_reqVRAMSize      : unsigned(10 downto 0);
   signal vram2cpu_vramLineEna      : std_logic;
   signal vram2cpu_vramLineAddr     : unsigned(9 downto 0);
   signal vram2cpu_Fifo_Dout        : std_logic_vector(31 downto 0);
   signal vram2cpu_Fifo_Rd          : std_logic;
   signal vram2cpu_Fifo_Empty       : std_logic;
   signal vram2cpu_Fifo_ready       : std_logic;
   
   signal line_requestFifo          : std_logic; 
   signal line_done                 : std_logic;
   --signal line_CmdDone              : std_logic;
   signal line_div                  : t_div_array;
   signal line_pipeline_new         : std_logic;
   signal line_pipeline_transparent : std_logic;
   signal line_semiSetup           : std_logic; -- gpu-line-semi-setup
   signal line_shallow             : std_logic; -- gpu-line-shallow
   signal line_pipeline_x           : unsigned(9 downto 0);
   signal line_pipeline_y           : unsigned(8 downto 0);
   signal line_pipeline_cr          : unsigned(7 downto 0);
   signal line_pipeline_cg          : unsigned(7 downto 0);
   signal line_pipeline_cb          : unsigned(7 downto 0);
   signal line_reqVRAMEnable        : std_logic;
   signal line_reqVRAMRaw           : std_logic; -- gpu-req-hoist
   signal line_reqVRAMXPos          : unsigned(9 downto 0);
   signal line_reqVRAMYPos          : unsigned(8 downto 0);
   signal line_reqVRAMSize          : unsigned(10 downto 0);
   signal line_vramLineEna          : std_logic;
   signal line_vramLineAddr         : unsigned(9 downto 0);
   
   signal rect_requestFifo          : std_logic; 
   signal rect_shortDreqHold        : std_logic;
   signal rect_shortDreqLast        : std_logic := '0';
   signal rect_cpuReadyClocks       : natural range 0 to 86 := 0;
   signal rect_cpuBusy              : std_logic;
   signal fixedSingleRect          : std_logic := '0';
   signal rect_done                 : std_logic;
   --signal rect_CmdDone              : std_logic;
   signal rect_pipeline_new         : std_logic;
   signal rect_pipeline_texture     : std_logic;
   signal rect_pipeline_transparent : std_logic;
   signal rect_pipeline_rawTexture  : std_logic;
   signal rect_pipeline_x           : unsigned(9 downto 0);
   signal rect_pipeline_y           : unsigned(8 downto 0);
   signal rect_pipeline_cr          : unsigned(7 downto 0);
   signal rect_pipeline_cg          : unsigned(7 downto 0);
   signal rect_pipeline_cb          : unsigned(7 downto 0);
   signal rect_pipeline_u           : unsigned(7 downto 0);
   signal rect_pipeline_v           : unsigned(7 downto 0);
   signal rect_reqVRAMEnable        : std_logic;
   signal rect_reqVRAMRaw           : std_logic; -- gpu-req-hoist
   signal rect_reqVRAMXPos          : unsigned(9 downto 0);
   signal rect_reqVRAMYPos          : unsigned(8 downto 0);
   signal rect_reqVRAMSize          : unsigned(10 downto 0);
   signal rect_vramLineEna          : std_logic;
   signal rect_vramLineAddr         : unsigned(9 downto 0);
   signal rect_textPalNew           : std_logic;
   signal rect_textPalX             : unsigned(9 downto 0);   
   signal rect_textPalY             : unsigned(8 downto 0); 
   
   signal poly_requestFifo          : std_logic; 
   signal poly_dreqHold             : std_logic;
   signal poly_done                 : std_logic;
   --signal poly_CmdDone              : std_logic;
   signal poly_div                  : t_div_array;
   signal poly_pipeline_new         : std_logic;
   signal poly_pipeline_texture     : std_logic;
   signal poly_pipeline_transparent : std_logic;
   signal poly_pipeline_rawTexture  : std_logic;
   signal poly_pipeline_dithering   : std_logic;
   signal poly_pipeline_x           : unsigned(9 downto 0);
   signal poly_pipeline_y           : unsigned(8 downto 0);
   signal poly_pipeline_cr          : unsigned(7 downto 0);
   signal poly_pipeline_cg          : unsigned(7 downto 0);
   signal poly_pipeline_cb          : unsigned(7 downto 0);
   signal poly_pipeline_u           : unsigned(7 downto 0);
   signal poly_pipeline_v           : unsigned(7 downto 0);
   signal poly_pipeline_u11         : unsigned(7 downto 0);
   signal poly_pipeline_v11         : unsigned(7 downto 0);
   signal poly_reqVRAMEnable        : std_logic;
   signal poly_reqVRAMRaw           : std_logic; -- gpu-req-hoist
   signal poly_reqVRAMXPos          : unsigned(9 downto 0);
   signal poly_reqVRAMYPos          : unsigned(8 downto 0);
   signal poly_reqVRAMSize          : unsigned(10 downto 0);
   signal poly_vramLineEna          : std_logic;
   signal poly_vramLineAddr         : unsigned(9 downto 0);
   signal poly_drawModeRec          : unsigned(11 downto 0);
   signal poly_drawModeNew          : std_logic;
   signal poly_textPalNew           : std_logic;
   signal poly_textPalX             : unsigned(9 downto 0);   
   signal poly_textPalY             : unsigned(8 downto 0); 
   
   signal pipeline_pixelColor       : std_logic_vector(15 downto 0);
   signal pipeline_pixelColor2      : std_logic_vector(15 downto 0);
   signal pipeline_pixelAddr        : unsigned(19 downto 0);
   signal pipeline_pixelWrite       : std_logic;
   signal pipeline_reqVRAMEnable    : std_logic;
   signal pipeline_reqVRAMRaw       : std_logic; -- gpu-req-hoist
   signal pipeline_reqVRAMXPos      : unsigned(9 downto 0);
   signal pipeline_reqVRAMYPos      : unsigned(8 downto 0);
   signal pipeline_reqVRAMSize      : unsigned(10 downto 0);
   
   signal pipeline_busy             : std_logic;
   signal pipeline_stall            : std_logic;
   signal pipeline_new              : std_logic;
   signal pipeline_texture          : std_logic;
   signal pipeline_transparent      : std_logic;
   signal pipeline_rawTexture       : std_logic;
   signal pipeline_dithering        : std_logic;
   signal pipeline_x                : unsigned(9 downto 0);
   signal pipeline_y                : unsigned(8 downto 0);
   signal pipeline_cr               : unsigned(7 downto 0);
   signal pipeline_cg               : unsigned(7 downto 0);
   signal pipeline_cb               : unsigned(7 downto 0);
   signal pipeline_u                : unsigned(7 downto 0);
   signal pipeline_v                : unsigned(7 downto 0);
   signal pipeline_filter           : std_logic;   
   signal pipeline_u11              : unsigned(7 downto 0);
   signal pipeline_v11              : unsigned(7 downto 0);
   signal pipeline_uAcc             : unsigned(7 downto 0);
   signal pipeline_vAcc             : unsigned(7 downto 0);
   
   signal pipeline_clearCacheTexture: std_logic := '0';
   signal pipeline_clearCachePalette: std_logic := '0';
   
   signal pipeline_textPalNew       : std_logic;
   signal pipeline_textPalX         : unsigned(9 downto 0);   
   signal pipeline_textPalY         : unsigned(8 downto 0); 
      
   -- FIFO OUT 
   signal fifoOut_reset             : std_logic; 
   signal fifoOut_Din               : std_logic_vector(86 downto 0);
   signal fifoOut_Wr                : std_logic; 
   signal fifoOut_Wr_1              : std_logic; 
   signal fifoOut_NearFull          : std_logic;
   signal fifoOut_Dout              : std_logic_vector(86 downto 0);
   signal fifoOut_Rd                : std_logic;
   signal fifoOut_Empty             : std_logic;
   signal fifoOut_idle              : std_logic;
   signal paceOverShared            : std_logic; -- gpu-v2v-pace
   signal paceCapShared             : std_logic; -- gpu-v2v-cap
   signal fifoOut_noWr              : std_logic := '1'; -- gpu-idle-reg: not Wr, Wr_1, pixel64filled (registered)
   signal fifoOut_noWrPipe          : std_logic := '1'; -- gpu-idle-reg: the pixel pipeline's copy
   signal fifoOut_idlePipe          : std_logic; -- gpu-idle-reg
   attribute dont_merge : boolean; -- gpu-idle-reg
   attribute dont_merge of proc_idle_pace, consolePal_meta, consolePal_sync : signal is true;
   attribute dont_merge of fifoOut_noWrPipe : signal is true; -- gpu-idle-reg
   
   signal fifoOut2_Din              : std_logic_vector(63 downto 0);
   signal fifoOut2_Dout             : std_logic_vector(63 downto 0);
   signal fifoOut2_Rd               : std_logic; -- gpu-fifo2-defer
   signal rd2Pend                   : std_logic := '0'; -- gpu-fifo2-defer: fifoOut2's head is a written word's second plane, still to send
   
   -- vram access
   type tvramState is
   (
      IDLE,
      WRITESECOND,
      READSECOND,
      READVRAM,
      READMASK, -- gpu-mask-check
      CLEARLINESTART,
      CLEARLINE
   );
   signal vramState : tvramState := IDLE;
   -- gpu-fill-pending: the GPU's VRAM port before the pending-fill unit
   signal gv_BUSY       : std_logic;
   signal gv_DOUT       : std_logic_vector(63 downto 0);
   signal gv_DOUT_READY : std_logic;
   signal gv_BURSTCNT   : std_logic_vector(7 downto 0) := (others => '0');
   signal gv_ADDR       : std_logic_vector(27 downto 0) := (others => '0');
   signal gv_DIN        : std_logic_vector(63 downto 0) := (others => '0');
   signal gv_BE         : std_logic_vector(7 downto 0) := (others => '0');
   signal gv_WE         : std_logic := '0';
   signal gv_RD         : std_logic := '0';
   signal fillPend_active, fillPend_free, fillPend_start, fillPend_covers, fillPend_wreq, fillPend_waiting : std_logic;
   signal fillPend_x1w  : unsigned(7 downto 0);
   signal fillPend_qstall : std_logic; -- gpu-fill-nostarve
   signal fillScanRd    : std_logic := '0'; -- gpu-fill-pend-post: the VRAM read in flight is the video output's
   signal fillPend_x2w  : unsigned(8 downto 0);
   signal fillPend_y1   : unsigned(8 downto 0);
   signal fillPend_y2   : unsigned(9 downto 0);
   signal fillPend_color : std_logic_vector(14 downto 0);
   
   signal VRAMIdle                  : std_logic;
   signal reqVRAMIdle               : std_logic;
   signal reqVRAMLine               : std_logic := '0'; -- gpu-line-rmw-overlap: the read in flight is the line engine's
   signal rmwWrite                  : std_logic; -- gpu-line-rmw-overlap: a pixel write leaves while that read is in flight
   signal reqVRAMDone               : std_logic;
   signal vram_pauseCnt             : integer range 0 to 3;
   
   signal reqVRAMEnable             : std_logic;
   signal reqVRAMEnableRaw          : std_logic; -- gpu-req-hoist
   signal reqVRAMXPos               : unsigned(9 downto 0);
   signal reqVRAMYPos               : unsigned(8 downto 0);
   signal reqVRAMSize               : unsigned(10 downto 0);
   signal reqVRAMremain             : unsigned(7 downto 0);
   signal reqVRAMremain2            : unsigned(7 downto 0);
   signal reqVRAMwait               : unsigned(7 downto 0);
   signal reqVRAMwrap               : unsigned(7 downto 0);
   signal reqVRAMnext               : unsigned(7 downto 0);
   -- gpu-read-late: read setup finished one clk after the request
   signal readLatePend              : std_logic := '0';
   signal readLateWrap              : std_logic := '0';
   signal readLateXPos              : unsigned(9 downto 0) := (others => '0');
   signal readLateSize              : unsigned(10 downto 0) := (others => '0');
   signal reqVRAMaddr               : unsigned(7 downto 0) := (others => '0');
   signal reqVRAMaddr2              : unsigned(7 downto 0) := (others => '0');
   signal reqVRAMStore              : std_logic := '0';        
   signal reqVRAMStore2             : std_logic := '0';        
   signal reqVRAMtwice              : std_logic := '0';        
   
   signal vramLineAddr              : unsigned(9 downto 0);
   
   signal vramLineData              : std_logic_vector(15 downto 0);
   signal vramLineData2             : std_logic_vector(15 downto 0);
   
   -- videoout
   signal videoout_reqVRAMEnable    : std_logic;
   signal videoout_reqVRAMRaw       : std_logic; -- gpu-req-hoist
   signal videoout_reqRAMMirror     : std_logic;
   signal videoout_reqVRAMXPos      : unsigned(9 downto 0);
   signal videoout_reqVRAMYPos      : unsigned(8 downto 0);
   signal videoout_reqVRAMSize      : unsigned(10 downto 0);
   signal vo_wrapBurst, vo_wrapNext, vo_wrapRest : unsigned(7 downto 0); -- gpu-up061: vowrap2 (registered in gpu_videoout)
   signal readLateVo                : std_logic := '0'; -- gpu-up061: vowrap2
   
   -- direct framebuffer mode
   signal frameindex_current        : unsigned(1 downto 0) := (others => '0');
   signal frameindex_last           : unsigned(1 downto 0) := (others => '0');
   signal irq_VBLANK_1              : std_logic := '0';
   signal poly_requestFifo_1        : std_logic := '0';
   signal frameWriteCount           : integer := 0;
   signal framePolyCount            : integer range 0 to 16777215 := 0;
   signal frameFastCount            : integer range 0 to 3 := 0;
   signal frameFastmode             : std_logic := '0';
   signal frameVramType             : std_logic := '0';
   signal frameFirstChangedLine     : unsigned(8 downto 0) := (others => '0');
   signal frameLastChangedLine      : unsigned(8 downto 0) := (others => '0');
   
   signal frameClearRequest         : std_logic := '0';
   signal frameClearYPos            : unsigned(8 downto 0) := (others => '0');
   signal frameClearCnt             : unsigned(8 downto 0) := (others => '0');
   signal frameClearPosLow          : unsigned(8 downto 0) := (others => '0');
   signal frameClearPosHigh         : unsigned(8 downto 0) := (others => '0');
   signal frameClearXPos            : unsigned(9 downto 0) := (others => '0');
   
   -- fps counter
   signal fpscountBCD               : unsigned(7 downto 0) := (others => '0');
   signal fpscountBCD_next          : unsigned(7 downto 0) := (others => '0');
   signal fps_SecondCounter         : integer range 0 to 33868799 := 0;
   signal fps_vramRange_last        : unsigned(18 downto 0) := (others => '0');
   
   -- savestates
   type t_ssarray is array(0 to 7) of std_logic_vector(31 downto 0);
   signal ss_gpu_in     : t_ssarray := (others => (others => '0'));
   signal ss_timing_in  : t_ssarray := (others => (others => '0'));   
   signal ss_gpu_out    : t_ssarray := (others => (others => '0'));
   signal ss_timing_out : t_ssarray := (others => (others => '0'));
   
   signal videoout_ss_in  : tvideoout_ss;
   signal videoout_ss_out : tvideoout_ss;
   
begin 
   -- gpu-fill-pending: GPU VRAM port -> pending-fill unit -> the entity's vram ports
   fillPend_free <= '1' when ((fillPend_active = '0' or (fillPend_covers = '1' and fillPend_wreq = '0')) and fifoOut_idle = '1' and pipeline_busy = '0' and vramState = IDLE and gv_WE = '0' and gv_RD = '0') else '0';
   ifillPending : entity work.gpu_fill_pending
   port map (
      clk => clk2x, reset => reset, start => fillPend_start,
      s_x1w => fillPend_x1w, s_nw => fillPend_x2w, s_y1 => fillPend_y1, s_h => fillPend_y2(8 downto 0), s_color => fillPend_color,
      s_ilace => interlacedDrawing and (not interlaced480pHack), lsb => videoout_reports.activeLineLSB, idraw => interlacedDrawing, -- gpu-fill-onewriter
      r24 => render24, h480 => interlaced480pHack, frameidx => std_logic_vector(frameindex_current),
      active => fillPend_active, covers => fillPend_covers, wreq_o => fillPend_wreq, yield_i => fillPend_waiting and fillPend_covers,
      g_RD => gv_RD, g_scan => fillScanRd, q_addr => fifoOut_Dout(80 downto 64), q_stall => fillPend_qstall, g_WE => gv_WE, g_ADDR => gv_ADDR, g_BURSTCNT => gv_BURSTCNT, g_DIN => gv_DIN, g_BE => gv_BE,
      g_BUSY => gv_BUSY, g_DOUT => gv_DOUT, g_DOUT_READY => gv_DOUT_READY,
      m_RD => vram_RD, m_WE => vram_WE, m_ADDR => vram_ADDR, m_BURSTCNT => vram_BURSTCNT, m_DIN => vram_DIN, m_BE => vram_BE,
      m_BUSY => vram_BUSY, m_DOUT => vram_DOUT, m_DOUT_READY => vram_DOUT_READY);

   -- gpu-cost-terms: a draw command still reading its words; kind and gouraud setup from its command byte
   costIssue <= line_requestFifo or rect_requestFifo or poly_requestFifo;
   process (clk2x)
      variable c : unsigned(7 downto 0);
   begin
      if rising_edge(clk2x) then
         costSetup <= (others => '0');
         costCopyCmd <= '0'; -- gpu-copy-cmd
         if (ce = '1') then
            costReqLast <= costIssue;
            if (fifoIn_ValidG = '1' and proc_idle = '1') then
               c := unsigned(fifoIn_Dout(31 downto 24));
               -- GP0(60/61/68/69/70/71/78/79): opaque, untextured rectangles.
               if (c(7 downto 5) = "011" and c(2 downto 1) = "00") then
                  costScanRect <= '1';
               else
                  costScanRect <= '0';
               end if;
               if (c(7 downto 5) = "100") then costCopyCmd <= '1'; end if; -- gpu-copy-cmd: GP0 80-9F
               if (c(7 downto 5) = "010" and fifoIn_Dout(25) = '0') then costLineFirst <= '1'; end if; -- gpu-line-setup: opaque lines
               if (c(7 downto 5) = "001" and fifoIn_Dout(26) = '1') then costTexPoly <= '1'; else costTexPoly <= '0'; end if; -- gpu-texel-floor
               costShade <= fifoIn_Dout(28);
               costSemiCmd <= fifoIn_Dout(25); -- gpu-tex-poly-setup
               costQuad  <= fifoIn_Dout(27);
               if (c(7 downto 5) = "011") then costRect <= '1'; else costRect <= '0'; end if; -- gpu-rect-setup
               costRectTex <= fifoIn_Dout(26); -- gpu-rect-setup
               if (c(7 downto 1) = "0110100") then fixedSingleRect <= '1';
               else fixedSingleRect <= '0'; end if;
               if (c(7 downto 5) = "010") then costKind <= "01";
               elsif (c(7 downto 5) = "001" and fifoIn_Dout(28) = '1' and fifoIn_Dout(26) = '0') then costKind <= "10";
               else costKind <= "00"; end if;
               if (c(7 downto 5) /= "001" and c(7 downto 5) /= "010") then costShade <= '0'; end if; -- gpu-cost-shade-fix: bit 28 is gouraud only for polygons and lines (a size bit in rects)
            end if;
            if (costReqLast = '1' and costIssue = '0' and costShade = '1') then   -- the last word of a gouraud polygon / line segment
               if (costKind = "01") then costSetup <= to_signed(30720, 18);
               else costSetup <= to_signed(76032, 18); end if;
            end if;
            if (costReqLast = '1' and costIssue = '0') then -- gpu-line-setup: a flat line's fixed cost, once per command
               costLineFirst <= '0';
               if (costKind = "01" and costShade = '0' and costLineFirst = '1') then costSetup(13) <= '1'; end if;
            end if;
            if (costReqLast = '1' and costIssue = '0' and costShade = '0' and costTexPoly = '1' and costQuad = '0') then -- gpu-tex-poly-setup: textured polygon setup
               if (costSemiCmd = '1') then costSetup(11) <= '1'; else costSetup(12) <= '1'; end if;
            end if;
            if (costReqLast = '1' and costIssue = '0' and costRect = '1') then -- gpu-rect-setup: the rectangle's last word
               if (costRectTex = '0') then costSetup(10) <= '1'; end if;
               if (costRectTex = '1' and GPUSTAT_TextPageColors(1) = '0') then costSetup(9) <= '1'; end if; -- gpu-sprite8-refill: 4- and 8-bit pages
            end if;
            if (line_semiSetup = '1') then costSetup(15) <= '1'; end if; -- gpu-line-semi-setup: a long semi line's fixed cost
         end if;
      end if;
   end process;

   -- november-pal-cdc: continuous config sampling, independent of guest CE/reset.
   process(clk1x) begin
      if rising_edge(clk1x) then
         consolePal_meta <= isPal;
         consolePal_sync <= consolePal_meta;
      end if;
   end process;

   -- gpu-pal-drawclk: a PAL console's GPU clock is 53.203425 MHz, the core paces at 53.693182 MHz (NTSC);
   -- one ce clock in 548/5 = 109.6 is held, so PS1-paced time stretches by 109.6/108.6 = 1.009208.
   palDrawHold <= consolePal_sync when palDrawAcc >= 543 else '0';
   palDrawK <= unsigned(to_signed(-543, 10)) when palDrawAcc >= 543 else to_unsigned(5, 10);   -- gpu-top-adders
   process(clk2x) begin
      if rising_edge(clk2x) then
         if (ce = '1') then
            palDrawAcc <= palDrawAcc + palDrawK;   -- gpu-top-adders: one adder
         end if;
      end if;
   end process;
   -- gpu-font-backpressure: GP0 waits only when its FIFO cannot accept.
   bus_stall <= bus_read_stall or (bus_write and (fifoIn_NearFull or DMA_GPU_writeEna) and not bus_gp0_accepted and not gp0_wait_vs(1) and not gp0_bypass) when bus_addr = 0 else bus_read_stall;   -- gp0-wait-bound
   -- gpu-fill-post: hold a non-fill command word while the fill's writer runs
   fillHold      <= (vramFill_bg and proc_idle and fifoIn_Valid and not fifoIn_reset) when fifoIn_Dout(31 downto 24) /= x"02" else '0';
   fifoIn_ValidG <= fifoIn_Valid and not fillHold;


   save_gpu_ranges <= gp0_bound_fired & std_logic_vector(vDisplayRange & hDisplayRange & vramRange);   -- gp0-wait-bound

-- synthesis translate_off
   export_gtm  <= unsigned(videoout_ss_out.nextHCount);
   export_line <= "000" & unsigned(videoout_ss_out.vpos);
   export_gpus <= unsigned(GPUSTAT);
-- synthesis translate_on
   
   gpu_dmaDrawActive <= not proc_idle;
   gpu_dmaRequest <= GPUSTAT_DMADataRequest;

   GPUSTAT(3 downto 0)     <= GPUSTAT_TextPageX;
   GPUSTAT(4)              <= GPUSTAT_TextPageY;
   GPUSTAT(6 downto 5)     <= GPUSTAT_Transparency;
   GPUSTAT(8 downto 7)     <= GPUSTAT_TextPageColors;
   GPUSTAT(9)              <= GPUSTAT_Dither;
   GPUSTAT(10)             <= GPUSTAT_DrawToDisplay;
   GPUSTAT(11)             <= GPUSTAT_SetMask;
   GPUSTAT(12)             <= GPUSTAT_DrawPixelsMask;
   GPUSTAT(13)             <= not videoout_reports.GPUSTAT_InterlaceField; -- gpu-field-exact: the field, held while not interlaced
   GPUSTAT(14)             <= GPUSTAT_ReverseFlag;
   GPUSTAT(15)             <= GPUSTAT_TextureDisable;
   GPUSTAT(16)             <= GPUSTAT_HorRes2;
   GPUSTAT(18 downto 17)   <= GPUSTAT_HorRes1;
   GPUSTAT(19)             <= GPUSTAT_VerRes;
   GPUSTAT(20)             <= GPUSTAT_PalVideoMode;
   GPUSTAT(21)             <= GPUSTAT_ColorDepth24;
   GPUSTAT(22)             <= GPUSTAT_VertInterlace;
   GPUSTAT(23)             <= GPUSTAT_DisplayDisable;
   GPUSTAT(24)             <= GPUSTAT_IRQRequest;
   GPUSTAT(25)             <= GPUSTAT_DMADataRequest;
   rect_cpuBusy <= '1' when (GPUSTAT_DMADirection = "00" and rect_cpuReadyClocks > 0) else '0';
   process (clk2x)
   begin
      if rising_edge(clk2x) then
         if reset = '1' or softReset = '1' then
            rect_shortDreqLast <= '0';
            rect_cpuReadyClocks <= 0;
         elsif ce = '1' then
            rect_shortDreqLast <= rect_shortDreqHold;
            if rect_shortDreqHold = '1' and rect_shortDreqLast = '0' and
                fixedSingleRect = '1' and GPUSTAT_DMADirection = "00" then
               rect_cpuReadyClocks <= 86;
            elsif rect_cpuReadyClocks > 0 then
               rect_cpuReadyClocks <= rect_cpuReadyClocks - 1;
            end if;
         end if;
      end if;
   end process;
   GPUSTAT(26)             <= GPUSTAT_ReadyRecCmd and not rect_cpuBusy and not fifoIn_NearFull and ((not gpu_dmaRequest) or (not DMA_GPU_waiting))
                              and fifoIn_Empty and not fifoIn_Valid; -- gpu-stat26: no command-ready while the GP0 FIFO is nearly full; gpu-stat26-queue: nor while a word waits
   GPUSTAT(27)             <= GPUSTAT_ReadySendVRAM;
   GPUSTAT(28)             <= GPUSTAT_ReadyRecDMA;
   GPUSTAT(30 downto 29)   <= GPUSTAT_DMADirection;
   GPUSTAT(31)             <= videoout_reports.GPUSTAT_DrawingOddline;

   GPUSTAT_DMADataRequest <= '0' when (GPUSTAT_DMADirection = "00") else
                             '0' when (GPUSTAT_DMADirection = "01" and fillCpuSingles = '1' and fifoIn_Count >= 10) else
                             (not fifoIn_NearFull) when (GPUSTAT_DMADirection = "01") else -- gpu-fifo-mode1: FIFO not full (was empty)
                             GPUSTAT_ReadyRecDMA when (GPUSTAT_DMADirection = "10") else
                             (not vram2cpu_Fifo_Empty) and not v2cHold; -- gpu-xfer-debt; -- GPUSTAT_ReadySendVRAM cannot be used, because data is read earlier                

   -- video out
   irq_VBLANK             <= videoout_reports.irq_VBLANK;
   hblank_tmr             <= videoout_reports.hblank_tmr;

   -- savestates

   ss_gpu_out(0)  <= GPUREAD;                
   ss_gpu_out(1)  <= GPUSTAT;                

   ss_timing_out(4)(19)            <= videoout_ss_out.interlacedDisplayField;
   ss_timing_out(2)(18 downto 0)   <= std_logic_vector(vramRange);    
   ss_timing_out(1)(23 downto 0)   <= std_logic_vector(hDisplayRange);
   ss_timing_out(0)(19 downto 0)   <= std_logic_vector(vDisplayRange);
   ss_timing_out(4)(11 downto 0)   <= videoout_ss_out.nextHCount;
   ss_timing_out(3)(24 downto 16)  <= videoout_ss_out.vpos;      
   ss_timing_out(4)(17)            <= videoout_ss_out.inVsync;      
   ss_timing_out(4)(20)            <= videoout_ss_out.activeLineLSB;
   ss_timing_out(4)(29 downto 21)  <= videoout_ss_out.vdisp;

   process (clk1x)
      variable cmdNew           : unsigned(7 downto 0);
      variable frameWriteLineY  : unsigned(8 downto 0);    
   begin
      if rising_edge(clk1x) then
      
         fifoIn_reset  <= '0';
         fifoOut_reset <= '0';
         
         drawer_reset  <= '0';
         
         vblank_tmr <= videoout_reports.inVsync;

         if (reset = '1') then
               
            softReset               <= not loading_savestate;
            softResetPal            <= consolePal_sync; -- start in console region, normally BIOS does it but not with fastboot
            bus_read_stall               <= '0';
            
            fifoIn_reset            <= '1';
            fifoOut_reset           <= '1';
            
            vramRange               <= unsigned(ss_timing_in(2)(18 downto 0));
            hDisplayRange           <= unsigned(ss_timing_in(1)(23 downto 0)); -- x"C60260";
            vDisplayRange           <= unsigned(ss_timing_in(0)(19 downto 0)); -- x"3FC10";
      
            GPUSTAT_ReverseFlag     <= ss_gpu_in(1)(14);
            GPUSTAT_HorRes2         <= ss_gpu_in(1)(16);
            GPUSTAT_HorRes1         <= ss_gpu_in(1)(18 downto 17);
            GPUSTAT_VerRes          <= ss_gpu_in(1)(19);
            GPUSTAT_PalVideoMode    <= ss_gpu_in(1)(20); --isPal;
            GPUSTAT_ColorDepth24    <= ss_gpu_in(1)(21);
            GPUSTAT_VertInterlace   <= ss_gpu_in(1)(22);
            GPUSTAT_DisplayDisable  <= ss_gpu_in(1)(23);
            GPUSTAT_IRQRequest      <= ss_gpu_in(1)(24);
            GPUSTAT_DMADirection    <= ss_gpu_in(1)(30 downto 29);
            GPUREAD                 <= ss_gpu_in(0);       
            
            fpscountBCD_next        <= (others => '0');
            
            frameFastCount          <= 0;
            frameFastmode           <= '0';

         elsif (ce = '1') then
         
            bus_dataRead <= (others => '0');
            softReset    <= '0';
            
            -- bus read
            if (bus_read = '1') then
               if (bus_addr(3 downto 2) = "00") then
               
                  if (vram2cpu_Fifo_Empty = '0') then
                     bus_dataRead <= vram2cpu_Fifo_Dout;
                     GPUREAD      <= vram2cpu_Fifo_Dout;
                  else
                     bus_dataRead <= GPUREAD;
                  end if;
                  
                  if (vram2cpu_Fifo_ready = '0') then
                     bus_read_stall <= '1';
                  end if;
                  
               elsif (bus_addr(3 downto 2) = "01") then
                  bus_dataRead <= GPUSTAT;
               else
                  bus_dataRead <= x"FFFFFFFF";
               end if;
            end if;
            
            if (bus_read_stall = '1' and vram2cpu_Fifo_ready = '1') then
               bus_dataRead <= vram2cpu_Fifo_Dout;
               GPUREAD      <= vram2cpu_Fifo_Dout;
               bus_read_stall    <= '0';
            end if;

            -- bus write
            if (bus_write = '1') then
            
               if (bus_addr = 4) then
                  
                  case (to_integer(unsigned(bus_dataWrite(29 downto 24)))) is
                     when 16#00# => -- reset
                        softReset    <= '1';
                        texDisableAllow <= '0'; -- prepare_gpu_texpage
                        softResetPal <= '0'; -- psx-spx: GP1(00h) always goes to NTSC, The Next Tetris PAL fix
                        fifoIn_reset <= '1'; 
                        
                     when 16#01# => -- clear fifo
                        fifoIn_reset <= '1';   
                        drawer_reset <= '1';
                        -- todo: must reset drawing units to idle? -> ridge racer triggers that in the middle of a rectangle command clearing the screen
                        -- reset CLUT cache?
                        
                     when 16#02# => -- ack irq
                        GPUSTAT_IRQRequest <= '0';
                        
                     when 16#03# => -- display on/off
                        GPUSTAT_DisplayDisable <= bus_dataWrite(0);
                        
                     when 16#04# => -- DMA direction
                        GPUSTAT_DMADirection <= bus_dataWrite(1 downto 0);
                        
                     when 16#05# => -- Start of Display area (in VRAM)
                        vramRange <= unsigned(bus_dataWrite(18 downto 1)) & '0';
                        
                     when 16#06# => -- horizontal diplay range
                        hDisplayRange <= unsigned(bus_dataWrite(23 downto 0));
                        
                     when 16#07# => -- vertical diplay range
                        vDisplayRange <= unsigned(bus_dataWrite(19 downto 0));
                        
                     when 16#08# => -- Set display mode
                        GPUSTAT_HorRes1       <= bus_dataWrite(1 downto 0);
                        GPUSTAT_VerRes        <= bus_dataWrite(2);
                        GPUSTAT_PalVideoMode  <= bus_dataWrite(3);
                        GPUSTAT_ColorDepth24  <= bus_dataWrite(4);
                        GPUSTAT_VertInterlace <= bus_dataWrite(5);
                        GPUSTAT_HorRes2       <= bus_dataWrite(6);
                        GPUSTAT_ReverseFlag   <= bus_dataWrite(7);
                        
                     when 16#09# => -- Allow texture disable
                        texDisableAllow <= bus_dataWrite(0); -- prepare_gpu_texpage
                          
                     when 16#10# | 16#11# | 16#12# | 16#13# | 16#14# | 16#15# | 16#16# | 16#17# | 16#18# | 16#19# | 16#1A# | 16#1B# | 16#1C# | 16#1D# | 16#1E# | 16#1F# => -- GPUInfo
                        case (to_integer(unsigned(bus_dataWrite(3 downto 0)))) is
                           when 2 => --Get Texture Window
                              GPUREAD <= x"000" & std_logic_vector(textureWindow);
                           
                           when 3 => --Get Draw Area Top Left
                              GPUREAD <= x"000" & '0' & std_logic_vector(drawingAreaTop) & std_logic_vector(drawingAreaLeft);
                           
                           when 4 => --Get Draw Area Bottom Right
                              GPUREAD <= x"000" & '0' & std_logic_vector(drawingAreaBottom) & std_logic_vector(drawingAreaRight);
                           
                           when 5 => --Get Drawing Offset
                              GPUREAD <= x"00" & "00" & std_logic_vector(drawingOffsetY) & std_logic_vector(drawingOffsetX);
                           
                           when 7 => GPUREAD <= x"00000002"; -- gpu-gp1-info: GPU version
                           when 8 => GPUREAD <= x"00000000"; -- gpu-gp1-info
                           when others => null;
                        end case;
                     
                     when others => report "GP1 Command not implemented" severity failure; 
                  end case;
               
               end if;
            
            end if;
            
            if (irq_GPU = '1') then
               GPUSTAT_IRQRequest <= '1';
            end if;
            
            -- 480i framebuffer logic
            frameWriteLineY := unsigned(gv_ADDR(19 downto 11)) - videoout_out.DisplayOffsetY;
            
            if (gv_WE = '1' and frameVramType = '1') then
               if (unsigned(gv_ADDR(19 downto 11)) >= videoout_out.DisplayOffsetY) then
                  if (unsigned(gv_ADDR(19 downto 11)) < (videoout_out.DisplayOffsetY + videoout_out.DisplayHeightReal)) then
                     
                     if (frameWriteLineY < frameFirstChangedLine) then
                        frameFirstChangedLine <= frameWriteLineY;
                     end if;
                     
                     if (frameWriteLineY > frameLastChangedLine) then
                        frameLastChangedLine <= frameWriteLineY;
                     end if;
                  
                     if (unsigned(gv_ADDR(10 downto 1)) >= videoout_out.DisplayOffsetX) then
                        if (unsigned(gv_ADDR(10 downto 1)) < (videoout_out.DisplayOffsetX + videoout_out.DisplayWidthReal)) then
                           frameWriteCount <= frameWriteCount + 1;
                        end if;
                     end if;
                  
                  end if;
               end if;

            end if;
            
            poly_requestFifo_1 <= poly_requestFifo;
            if (poly_requestFifo_1 = '0' and poly_requestFifo = '1') then
               framePolyCount <= framePolyCount + 1;
            end if;

            irq_VBLANK_1 <= videoout_reports.irq_VBLANK;
            if (videoout_reports.irq_VBLANK = '1' and irq_VBLANK_1 = '0') then
               frameFastmode    <= '0';
               frameWriteCount  <= 0;
               framePolyCount   <= 0;
               frameFirstChangedLine <= (others => '1');
               frameLastChangedLine  <= (others => '0');
               if (GPUSTAT_VertInterlace = '1' and GPUSTAT_VerRes = '1') then
                  -- condition to allow 480p hack: game is in 480i mode and draws most of the screen every frame
                  if (frameWriteCount > 40000 and framePolyCount > 31 and frameFirstChangedLine < 40 and (videoout_out.DisplayHeightReal - frameLastChangedLine) < 30) then 
                     if (frameFastCount < 3) then
                        frameFastCount <= frameFastCount + 1;
                     else
                        frameFastmode <= interlaced480pHack;
                     end if;
                     frameindex_last <= frameindex_current;
                     if (frameindex_current = 2) then
                        frameindex_current <= (others => '0');
                     else
                        frameindex_current <= frameindex_current + 1;
                     end if;
                  end if;
               else
                  frameFastCount <= 0;
                  frameFastmode  <= '0';
               end if;
            end if;
            
            -- fps counter
            if (videoout_reports.irq_VBLANK = '1') then
               fps_vramRange_last <= vramRange;
               if (vramRange /= fps_vramRange_last) then
                  if (fpscountBCD_next(3 downto 0) = x"9") then
                     fpscountBCD_next(7 downto 4) <= fpscountBCD_next(7 downto 4) + 1;
                     fpscountBCD_next(3 downto 0) <= x"0";
                  else
                     fpscountBCD_next(3 downto 0) <= fpscountBCD_next(3 downto 0) + 1;
                  end if;
               end if;
            end if;
            
            if (fps_SecondCounter = 33868799) then
               fps_SecondCounter <= 0;
               fpscountBCD       <= fpscountBCD_next;
               fpscountBCD_next  <= (others => '0');       
            else
               fps_SecondCounter <= fps_SecondCounter + 1;            
            end if;

            -- softreset
            if (softReset = '1') then
               vramRange              <= (others => '0');
               hDisplayRange          <= x"C60260";
               vDisplayRange          <= x"3FC10";
                     
               GPUSTAT_ReverseFlag    <= '0';
               GPUSTAT_HorRes2        <= '0';
               GPUSTAT_HorRes1        <= "00";
               GPUSTAT_VerRes         <= '0';
               GPUSTAT_PalVideoMode   <= softResetPal;
               GPUSTAT_ColorDepth24   <= '0';
               GPUSTAT_VertInterlace  <= '0';
               GPUSTAT_DisplayDisable <= '1';
               GPUSTAT_IRQRequest     <= '0';
               GPUSTAT_DMADirection   <= "00";

            end if;

         end if;
      end if;
   end process;
   
   video_fbmode <= frameFastmode;
   video_fb24   <= frameFastmode and GPUSTAT_ColorDepth24;
   
   iSyncFifo_IN: entity mem.SyncFifo
   generic map
   (
      --SIZE             => 32, -- 16 is correct, but only allows 15 entries -> use nearfull or allow this big for broken homebrew -> some games seem to exceed it also with DMA, how is that possible?
      SIZE             => 256, -- using larger fifo because of broken homebrew depending on it, shouldn't matter for official games, simply unused there and the full blockram is free anyway
      DATAWIDTH        => 32,
      NEARFULLDISTANCE => 16
   )
   port map
   ( 
      clk      => clk2x,
      reset    => fifoIn_reset,  
      Din      => fifoIn_Din,     
      Wr       => fifoIn_Wr,      
      Full     => fifoIn_Full,    
      NearFull => fifoIn_NearFull, -- gpu-stat26
      Dout     => fifoIn_Dout,    
      Rd       => fifoIn_Rd,      
      Empty    => fifoIn_Empty   
   );
   
   errorFIFO <= fifoIn_Full;

   process (clk2x)
   begin
      if rising_edge(clk2x) then
         if (fifoIn_reset = '1') then
            fifoIn_Count <= (others => '0');
         elsif (fifoIn_Wr = '1' and fifoIn_Full = '0') then
            if (fifoIn_Rd = '0' or fifoIn_Empty = '1') then
               fifoIn_Count <= fifoIn_Count + 1;
            end if;
         elsif (fifoIn_Rd = '1' and fifoIn_Empty = '0') then
            fifoIn_Count <= fifoIn_Count - 1;
         end if;
      end if;
   end process;

   fifoIn_Pending <= resize(fifoIn_Count, 9) + 1 when (fifoIn_Valid = '1') else resize(fifoIn_Count, 9);

   -- gpu-up061: line (upstream 3e2b728): class of the last word written into the FIFO
   process (clk2x)
   begin
      if rising_edge(clk2x) then
         if (fifoIn_Wr = '1' and fifoIn_Full = '0') then
            fifoIn_lastWrClass <= fifoIn_Din(31 downto 29);
         end if;
      end if;
   end process;
   -- GPUSTAT.28 drops as soon as a polygon/line command word is received, even if it is still queued behind a busy primitive
   cmdQueued_dreqHold <= '1' when (fifoIn_Pending = 1 and proc_requestFifo = '0' and
                                   (fifoIn_lastWrClass = "001" or fifoIn_lastWrClass = "010") and
                                   (proc_idle = '1' or proc_cmdClass = "001" or proc_cmdClass = "010" or proc_cmdClass = "011")) else '0';

   fifoIn_Rd <= '1' when (ce = '1' and (proc_idle = '1' or proc_requestFifo = '1') and pipeline_busy = '0' and fifoIn_Empty = '0' and fifoIn_Valid = '0' and (clk2xIndex = '0' or REPRODUCIBLEGPUTIMING = '0')) else '0';
   
   process (clk2x)
   begin
      if rising_edge(clk2x) then
      
         if (reset = '1') then
            bus_gp0_accepted <= '0';
            gp0_wait_vs <= "00";   -- gp0-wait-bound
            fillCpuSingles <= '0';
            gp0_bound_fired <= '0';
            gp0_bypass <= '0';
         elsif (ce = '1') then
            if (bus_write = '0' or bus_addr /= 0) then bus_gp0_accepted <= '0'; end if;
            fifoIn_Wr  <= '0';
            -- CmdDone pulses after the fill size word. An empty queue establishes
            -- a command boundary even when an argument has a zero high byte.
            if (fifoIn_reset = '1' or vramFill_done = '1' or GPUSTAT_DMADirection /= "01" or DMA_GPU_writeEna = '1') then
               fillCpuSingles <= '0';
            elsif (vramFill_CmdDone = '1' and fifoIn_Empty = '1' and fifoIn_Wr = '0' and fifoIn_Valid = '0') then
               fillCpuSingles <= '1';
            end if;
            gp0_vs_last <= videoout_reports.inVsync;   -- gp0-wait-bound
            if (bus_write = '0' or bus_addr /= 0 or bus_gp0_accepted = '1') then
               gp0_wait_vs <= "00";
            elsif (videoout_reports.inVsync = '1' and gp0_vs_last = '0' and gp0_wait_vs(1) = '0') then
               gp0_wait_vs <= gp0_wait_vs + 1;
            end if;
            if (bus_write = '1' and bus_addr = 0 and bus_gp0_accepted = '0' and gp0_wait_vs(1) = '1') then
               gp0_bound_fired <= '1';
               gp0_bypass <= '1';
            elsif (fifoIn_NearFull = '0') then
               gp0_bypass <= '0';
            end if;
         
            if (clk2xIndex = '1' and bus_write = '1' and bus_addr = 0 and ERRORFIFO = '0' and DMA_GPU_writeEna = '0' and bus_gp0_accepted = '0') then
               bus_gp0_accepted <= '1';
               fifoIn_Wr  <= '1';
               fifoIn_Din <= bus_dataWrite;
               if (fillCpuSingles = '1' and GPUSTAT_DMADirection = "01" and bus_dataWrite = x"00000000") then
                  fifoIn_Wr <= '0';
               end if;
               -- Only the physically tested one-word streams preserve this scope.
               -- Let the normal FIFO take an unfamiliar command and all its arguments.
               if (bus_dataWrite /= x"00000000" and bus_dataWrite(31 downto 24) /= x"01" and
                   bus_dataWrite(31 downto 24) /= x"E2" and bus_dataWrite(31 downto 24) /= x"E6") then
                  fillCpuSingles <= '0';
               end if;
            end if;
            
            if (clk2xIndex = '1' and DMA_GPU_writeEna = '1') then
               fifoIn_Wr  <= '1';
               fifoIn_Din <= DMA_GPU_write;
            end if;
            
         end if;

      end if;
   end process;

   ss_gpu_out(2)(19 downto 0)   <= std_logic_vector(textureWindow);
   ss_gpu_out(4)(9 downto 0)    <= std_logic_vector(drawingAreaLeft);  
   ss_gpu_out(5)(9 downto 0)    <= std_logic_vector(drawingAreaRight); 
   ss_gpu_out(4)(24 downto 16)  <= std_logic_vector(drawingAreaTop);   
   ss_gpu_out(5)(24 downto 16)  <= std_logic_vector(drawingAreaBottom);
   ss_gpu_out(6)(10 downto 0)   <= std_logic_vector(drawingOffsetX);   
   ss_gpu_out(6)(26 downto 16)  <= std_logic_vector(drawingOffsetY);   
   ss_gpu_out(3)(13 downto 0)   <= std_logic_vector(drawMode);         
   ss_gpu_out(3)(16)            <= GPUSTAT_DrawPixelsMask;         
   ss_gpu_out(3)(17)            <= GPUSTAT_TextureDisable;         
   
   process (clk2x)
      variable cmdNew : unsigned(7 downto 0);
   begin
      if rising_edge(clk2x) then
      
         textureWindow_AND_X     <= not (textureWindow(4 downto 0) & "000");
         textureWindow_AND_Y     <= not (textureWindow(9 downto 5) & "000");            
         textureWindow_OR_X      <= (textureWindow(4 downto 0) and textureWindow(14 downto 10)) & "000";
         textureWindow_OR_Y      <= (textureWindow(9 downto 5) and textureWindow(19 downto 15)) & "000";
      
         errorGPU <= '0';
      
         if (reset = '1') then
         
            proc_idle <= '1'; proc_idle_pace <= '1';
            
            textureWindow           <= unsigned(ss_gpu_in(2)(19 downto 0));   
            
            drawingAreaLeft         <= unsigned(ss_gpu_in(4)(9 downto 0)); 
            drawingAreaRight        <= unsigned(ss_gpu_in(5)(9 downto 0)); 
            drawingAreaTop          <= unsigned(ss_gpu_in(4)(24 downto 16)); 
            drawingAreaBottom       <= unsigned(ss_gpu_in(5)(24 downto 16)); 
            drawingOffsetX          <= signed(ss_gpu_in(6)(10 downto 0)); 
            drawingOffsetY          <= signed(ss_gpu_in(6)(26 downto 16)); 
            
            drawMode                <= unsigned(ss_gpu_in(3)(13 downto 0));  
            
            --GPUSTAT_DrawPixelsMask  <= ss_gpu_in(3)(16);
            --GPUSTAT_TextureDisable  <= ss_gpu_in(3)(17);
            
            GPUSTAT_TextPageX       <= ss_gpu_in(1)(3 downto 0);
            GPUSTAT_TextPageY       <= ss_gpu_in(1)(4);
            GPUSTAT_Transparency    <= ss_gpu_in(1)(6 downto 5);
            GPUSTAT_TextPageColors  <= ss_gpu_in(1)(8 downto 7);
            GPUSTAT_Dither          <= ss_gpu_in(1)(9);
            GPUSTAT_DrawToDisplay   <= ss_gpu_in(1)(10);
            GPUSTAT_SetMask         <= ss_gpu_in(1)(11);
            GPUSTAT_DrawPixelsMask  <= ss_gpu_in(1)(12);
            GPUSTAT_TextureDisable  <= ss_gpu_in(1)(15);
            GPUSTAT_ReadyRecCmd     <= '1'; --ss_gpu_in(1)(26); -- in savestate should never be busy
            GPUSTAT_ReadyRecDMA     <= '1'; --ss_gpu_in(1)(28);
            GPUSTAT_FIFOReady       <= '1';
            
            fifoIn_Valid            <= '0';
            irq_GPU                 <= '0';
            
         elsif (ce = '1') then
         
            fifoIn_Valid <= (fifoIn_Rd or fillHold) and not fifoIn_reset; -- gpu-fill-post: kept while held
            
            pipeline_clearCacheTexture <= '0';
            pipeline_clearCachePalette <= '0';
         
            if (poly_drawModeNew = '1') then
               drawMode(8 downto 0) <= poly_drawModeRec(8 downto 0);
               drawMode(11)         <= poly_drawModeRec(11) and texDisableAllow; -- prepare_gpu_texpage
               GPUSTAT_TextPageX      <= std_logic_vector(poly_drawModeRec(3 downto 0));
               GPUSTAT_TextPageY      <= poly_drawModeRec(4);
               GPUSTAT_Transparency   <= std_logic_vector(poly_drawModeRec(6 downto 5));
               GPUSTAT_TextPageColors <= std_logic_vector(poly_drawModeRec(8 downto 7));
               GPUSTAT_TextureDisable <= poly_drawModeRec(11) and texDisableAllow;
               if (std_logic_vector(poly_drawModeRec(3 downto 0)) /= GPUSTAT_TextPageX or poly_drawModeRec(4) /= GPUSTAT_TextPageY or
                   (poly_drawModeRec(11) and texDisableAllow) /= GPUSTAT_TextureDisable) then
                  pipeline_clearCacheTexture <= '1'; -- gpu07-cache: Beetle's SetTPage (page or texture-disable change)
               end if;
            end if;
            
            -- GPUSTAT is set on the clk1x edge that also samples irq_GPU in I_STAT.
            -- A clk2x phase pulse can otherwise fall between both clk1x edges.
            if (GPUSTAT_IRQRequest = '1') then
               irq_GPU <= '0';
            end if;
         
            if (fillHold = '1') then GPUSTAT_ReadyRecCmd <= '0'; end if; -- gpu-fill-post: busy, as if it ran
            if (fifoIn_ValidG = '1' and proc_idle = '1') then
               
               cmdNew := unsigned(fifoIn_Dout(31 downto 24));
               
               if ((cmdNew >= 16#20# and cmdNew <=16#DF#) or cmdNew = 16#02#) then
                  
                  proc_idle           <= '0'; proc_idle_pace <= '0';
                  proc_cmdClass       <= fifoIn_Dout(31 downto 29); -- gpu-up061: line
                  GPUSTAT_ReadyRecCmd <= '0';
                  
               else
                  GPUSTAT_ReadyRecCmd <= '1'; -- gpu-fill-post: back after a hold (proc_idle = 1 here)
               end if;
               if (cmdNew = 16#01#) then -- clear cache
                  pipeline_clearCacheTexture <= '1';
                  pipeline_clearCachePalette <= '1';
                  
               elsif (cmdNew = 16#1F#) then -- irq request
                  if (GPUSTAT_IRQRequest = '0') then
                     irq_GPU <= '1';
                  end if;
                  
               elsif (cmdNew = 16#E1#) then -- Draw Mode setting
                  GPUSTAT_TextPageX      <= fifoIn_Dout(3 downto 0);
                  GPUSTAT_TextPageY      <= fifoIn_Dout(4);
                  GPUSTAT_Transparency   <= fifoIn_Dout(6 downto 5);
                  GPUSTAT_TextPageColors <= fifoIn_Dout(8 downto 7);
                  GPUSTAT_Dither         <= fifoIn_Dout(9);
                  GPUSTAT_DrawToDisplay  <= fifoIn_Dout(10);
                  GPUSTAT_TextureDisable <= fifoIn_Dout(11) and texDisableAllow; -- prepare_gpu_texpage
                  if (fifoIn_Dout(3 downto 0) /= GPUSTAT_TextPageX or fifoIn_Dout(4) /= GPUSTAT_TextPageY or
                      (fifoIn_Dout(11) and texDisableAllow) /= GPUSTAT_TextureDisable) then
                     pipeline_clearCacheTexture <= '1'; -- gpu07-cache: Beetle's SetTPage
                  end if;
                  drawMode               <= unsigned(fifoIn_Dout(13 downto 0));
                  drawMode(11)           <= fifoIn_Dout(11) and texDisableAllow;
                  
               elsif (cmdNew = 16#E2#) then -- Set Texture window
                  textureWindow <= unsigned(fifoIn_Dout(19 downto 0));
                  
               elsif (cmdNew = 16#E3#) then -- Set Drawing Area top left (X1,Y1)
                  drawingAreaLeft <= unsigned(fifoIn_Dout(9 downto 0));
                  drawingAreaTop  <= unsigned(fifoIn_Dout(18 downto 10));
                  
               elsif (cmdNew = 16#E4#) then -- Set Drawing Area bottom right (X2,Y2)
                  drawingAreaRight  <= unsigned(fifoIn_Dout(9 downto 0));
                  drawingAreaBottom <= unsigned(fifoIn_Dout(18 downto 10));
                  
               elsif (cmdNew = 16#E5#) then -- Set Drawing Offset (X,Y)
                  drawingOffsetX <= signed(fifoIn_Dout(10 downto 0));
                  drawingOffsetY <= signed(fifoIn_Dout(21 downto 11));
                  
               elsif (cmdNew = 16#E6#) then -- Mask Bit Setting
                  GPUSTAT_SetMask        <= fifoIn_Dout(0);
                  GPUSTAT_DrawPixelsMask <= fifoIn_Dout(1);
                  
               end if;
            
            end if;
            
            if (proc_idle = '1') then
               interlacedDrawing <= GPUSTAT_VertInterlace and GPUSTAT_VerRes and not GPUSTAT_DrawToDisplay;
            end if;

            GPUSTAT_FIFOReady <= fifoIn_Empty;
            if (fifoIn_Valid = '1' and proc_idle = '1' and (fifoIn_Dout(31 downto 29) = "001" or fifoIn_Dout(31 downto 29) = "010")) then -- gpu-up061: line
               GPUSTAT_ReadyRecDMA <= '0';
            elsif (GPUSTAT_DMADirection = "10" and rect_shortDreqHold = '1') then
               GPUSTAT_ReadyRecDMA <= '0';
            elsif (GPUSTAT_DMADirection = "10" and fifoIn_Pending <= 1) then
               GPUSTAT_ReadyRecDMA <= (not (poly_dreqHold or line_requestFifo or cmdQueued_dreqHold)) and xferOK; -- gpu-xfer-debt, gpu-up061: line
            else
               if (GPUSTAT_DMADirection = "01" and fillCpuSingles = '1' and fifoIn_Count >= 2) then
                  GPUSTAT_ReadyRecDMA <= '0';
               elsif (GPUSTAT_DMADirection = "01") then GPUSTAT_ReadyRecDMA <= (not fifoIn_NearFull) and (not (poly_dreqHold or line_requestFifo)) and xferOK; -- gpu-fifo-mode1
               else GPUSTAT_ReadyRecDMA <= fifoIn_Empty and (not (poly_dreqHold or line_requestFifo)) and xferOK; end if; -- gpu-xfer-debt, gpu-up061: line
            end if;
            
            if (proc_done = '1') then
-- synthesis translate_off
               export_gobj          <= export_gobj + 1;
-- synthesis translate_on
               proc_idle            <= '1'; proc_idle_pace <= '1';
               GPUSTAT_ReadyRecCmd  <= '1';
            end if;
            
            if (cpu2vram_done = '1' or vram2vram_done = '1' or vram2cpu_done = '1') then   -- gpu07-cache: Beetle's rule (80h/A0h/C0h, not 02h)
               pipeline_clearCacheTexture <= '1';
            end if;
            
            if (softReset = '1') then
               proc_idle              <= '1'; proc_idle_pace <= '1';
               irq_GPU                <= '0';
               drawMode               <= (others => '0');
               GPUSTAT_TextPageX      <= "0000";
               GPUSTAT_TextPageY      <= '0';
               GPUSTAT_Transparency   <= "00";
               GPUSTAT_TextPageColors <= "00";
               GPUSTAT_Dither         <= '0';
               GPUSTAT_DrawToDisplay  <= '0';
               GPUSTAT_SetMask        <= '0';
               GPUSTAT_DrawPixelsMask <= '0';
               GPUSTAT_TextureDisable <= '0';
               GPUSTAT_ReadyRecCmd    <= '1';
               GPUSTAT_ReadyRecDMA    <= '1';
               GPUSTAT_FIFOReady      <= '1';
               drawingAreaLeft        <= (others => '0');
               drawingAreaTop         <= (others => '0');
               drawingAreaRight       <= (others => '0');
               drawingAreaBottom      <= (others => '0');
               drawingOffsetX         <= (others => '0');
               drawingOffsetY         <= (others => '0');
            end if;
            
         end if;
         
      end if;
   end process; 
   
   proc_done        <= vramFill_done        or cpu2vram_done        or vram2vram_done        or vram2cpu_done        or line_done        or rect_done        or poly_done       ;
   --proc_CmdDone     <= vramFill_CmdDone     or cpu2vram_CmdDone     or vram2vram_CmdDone     or vram2cpu_CmdDone     or line_CmdDone     or rect_CmdDone     or poly_CmdDone    ;
   proc_requestFifo <= vramFill_requestFifo or cpu2vram_requestFifo or vram2vram_requestFifo or vram2cpu_requestFifo or line_requestFifo or rect_requestFifo or poly_requestFifo;
   -- gpu-xfer-debt: CPU->VRAM block spacing and VRAM->CPU word rate at PS1 speed
   v2cPop <= '1' when (vram2cpu_Fifo_Empty = '0' and clk2xIndex = '0' and DMA_GPU_readEna = '1' and v2cHold = '0') else '0';
   process (clk2x)
      variable debt : unsigned(14 downto 0);
      variable xferNext : signed(13 downto 0); -- gpu-xfer-period
      variable xferBase, xferK : signed(13 downto 0);   -- gpu-top-adders
      variable debtK : unsigned(14 downto 0);           -- gpu-top-adders
   begin
      if rising_edge(clk2x) then
         if (reset = '1') then
            xferDebt <= (others => '0'); v2cHold <= '0'; xferOK <= '1'; xferWords <= (others => '0'); xferDrainCnt <= (others => '1'); xferPer <= (others => '0');
         elsif (ce = '1') then
            -- DREQ waits until the FIFO has been drained for BLOCK + 5 * words / 32 clk2x after a block
            if (paceOn = '0' or proc_idle = '1' or GPUSTAT_DMADirection /= "10") then
               xferWords <= (others => '0'); xferDrainCnt <= (others => '1'); xferPer <= (others => '0'); xferOK <= '1';
            else
               -- gpu-xfer-period: each block owes 680 + 70 per word (1/32 clk2x) from its first word; one clk2x is paid per clk,
               -- down to -2048 of credit, so the DMA's own latency after DREQ is paid back and the period is the PS1's
               -- gpu-top-adders: max(xferPer, -2016) + k, one adder (k: -32 idle, +38 a word, +718 a block's first word)
               if (xferPer > to_signed(-2016, 14)) then xferBase := xferPer; else xferBase := to_signed(-2016, 14); end if;
               if (clk2xIndex = '1' and DMA_GPU_writeEna = '1') then
                  if (xferGap = 3) then xferK := to_signed(718, 14); else xferK := to_signed(38, 14); end if;   -- gpu-xfer-first
               else
                  xferK := to_signed(-32, 14);
               end if;
               xferNext := xferBase + xferK;
               xferPer <= xferNext;
               if (clk2xIndex = '1' and DMA_GPU_writeEna = '1') then xferGap <= (others => '0'); elsif (xferGap /= 3) then xferGap <= xferGap + 1; end if; -- gpu-xfer-first
               if (clk2xIndex = '1' and DMA_GPU_writeEna = '1') then
                  if (GPUSTAT_ReadyRecDMA = '1') then xferWords <= to_unsigned(1, 8);   -- first word of a new block
                  elsif (xferWords /= 255) then xferWords <= xferWords + 1; end if;
               end if;
               if (xferNext <= 0) then xferOK <= '1'; else xferOK <= '0'; end if; -- gpu-xfer-period
            end if;
            -- readback debt, held in bursts
            -- gpu-top-adders: one adder; the add condition on the paid-down debt is xferDebt < 32016
            if (xferDebt >= 16) then
               if (v2cPop = '1' and xferDebt < 32016) then debtK := to_unsigned(54, 15); else debtK := unsigned(to_signed(-16, 15)); end if;
               debt := xferDebt + debtK;
            elsif (v2cPop = '1') then debt := to_unsigned(70, 15);
            else debt := (others => '0'); end if;
            xferDebt <= debt;
            if (paceOn = '0' or debt = 0) then v2cHold <= '0'; elsif (debt >= 8192) then v2cHold <= '1'; end if;
         end if;
      end if;
   end process;
   
   pixelStall <= fifoOut_NearFull;
   
   -- workers
   igpu_fillVram : entity work.gpu_fillVram
   port map
   (
      clk2x                => clk2x,     
      clk2xIndex           => clk2xIndex,
      ce                   => ce,        
      palHold              => palDrawHold, -- gpu-pal-drawclk
      reset                => softreset or SS_reset, 

      REPRODUCIBLEGPUTIMING=> REPRODUCIBLEGPUTIMING,      
      
      interlacedDrawing    => interlacedDrawing and (not interlaced480pHack),
      activeLineLSB        => videoout_reports.activeLineLSB,    
      
      proc_idle            => proc_idle,
      fifo_Valid           => fifoIn_ValidG, -- gpu-fill-post
      
      fifo_data            => fifoIn_Dout,
      requestFifo          => vramFill_requestFifo,
      done                 => vramFill_done,
      CmdDone                => vramFill_CmdDone,
      
      pixelStall           => pixelStall,
      pixelColor           => vramFill_pixelColor,
      pixelAddr            => vramFill_pixelAddr, 
      pixelWrite           => vramFill_pixelWrite,
      writerReset          => SS_reset, -- gpu-fill-post
      bg                   => vramFill_bg,
      wdone                => vramFill_wdone,
      ovlEnable            => '1', -- gpu-fill-nostarve; gpu-fill-pending, gpu-fill-pend-post; 0.6.1 shifted-lines fix: posted writer
      ovlEligible          => (not render24) and (not interlaced480pHack),
      ovlFree              => fillPend_free,
      ovlStart             => fillPend_start,
      ovlX1W               => fillPend_x1w,
      ovlX2W               => fillPend_x2w,
      ovlY1                => fillPend_y1,
      ovlY2                => fillPend_y2,
      ovlColor             => fillPend_color,
      ovlWaiting           => fillPend_waiting
   );
   
   igpu_cpu2vram : entity work.gpu_cpu2vram
   port map
   (
      clk2x                => clk2x,     
      clk2xIndex           => clk2xIndex,
      ce                   => ce,        
      reset                => softreset or SS_reset,    
      drawer_reset         => drawer_reset,
      
      DrawPixelsMask       => GPUSTAT_DrawPixelsMask,
      SetMask              => GPUSTAT_SetMask,
      errorMASK            => errorMASK,
      
      proc_idle            => proc_idle,
      fifo_Valid           => fifoIn_ValidG, -- gpu-fill-post
      
      fifo_data            => fifoIn_Dout,
      requestFifo          => cpu2vram_requestFifo,
      done                 => cpu2vram_done,
      --CmdDone              => cpu2vram_CmdDone,
      
      pixelStall           => pixelStall,
      pixelColor           => cpu2vram_pixelColor,
      pixelAddr            => cpu2vram_pixelAddr, 
      pixelWrite           => cpu2vram_pixelWrite
   );
   
   igpu_vram2vram : entity work.gpu_vram2vram
   port map
   (
      clk2x                => clk2x,     
      clk2xIndex           => clk2xIndex,
      ce                   => ce,        
      reset                => softreset or SS_reset,     
      
      DrawPixelsMask       => GPUSTAT_DrawPixelsMask,
      SetMask              => GPUSTAT_SetMask,
      
      REPRODUCIBLEGPUTIMING=> REPRODUCIBLEGPUTIMING,  
      paceOn               => paceOn, -- gpu-v2v-pace
      paceOverIn           => paceOverShared, -- gpu-v2v-pace
      paceCapIn            => paceCapShared, -- gpu-v2v-cap
      
      proc_idle            => proc_idle,
      fifo_Valid           => fifoIn_ValidG, -- gpu-fill-post
      
      fifo_data            => fifoIn_Dout,
      requestFifo          => vram2vram_requestFifo,
      done                 => vram2vram_done,
      lineEnd              => vram2vram_lineEnd, -- gpu-copy-line
      --CmdDone              => vram2vram_CmdDone,
      
      pipeline_busy        => pipeline_busy,
      fifoOut_idle         => fifoOut_idle,
      requestVRAMEnable    => vram2vram_reqVRAMEnable,
      requestVRAMRaw       => vram2vram_reqVRAMRaw, -- gpu-req-hoist
      requestVRAMXPos      => vram2vram_reqVRAMXPos,  
      requestVRAMYPos      => vram2vram_reqVRAMYPos,  
      requestVRAMSize      => vram2vram_reqVRAMSize,  
      requestVRAMIdle      => reqVRAMIdle,
      requestVRAMDone      => reqVRAMDone,
      
      vramLineEna          => vram2vram_vramLineEna, 
      vramLineAddr         => vram2vram_vramLineAddr,
      vramLineData         => vramLineData,
      
      pixelEmpty           => fifoOut_Empty,
      pixelStall           => pixelStall,
      pixelColor           => vram2vram_pixelColor,
      pixelAddr            => vram2vram_pixelAddr, 
      pixelWrite           => vram2vram_pixelWrite
   );
   
   vram2cpu_Fifo_Rd <= '1' when (vram2cpu_Fifo_Empty = '0' and clk2xIndex = '0' and DMA_GPU_readEna = '1' and v2cHold = '0') -- gpu-xfer-debt
                             else
                       '1' when (vram2cpu_Fifo_Empty = '0' and clk2xIndex = '0' and bus_read = '1' and bus_addr(3 downto 2) = "00") else
                       '1' when (vram2cpu_Fifo_Empty = '0' and clk2xIndex = '0' and bus_read_stall = '1') else
                       '0';
   
   DMA_GPU_read <= vram2cpu_Fifo_Dout when (vram2cpu_Fifo_Empty = '0') else (others => '1');
   
   GPUSTAT_ReadySendVRAM <= not vram2cpu_Fifo_Empty;
   
   igpu_vram2cpu : entity work.gpu_vram2cpu
   port map
   (
      clk2x                => clk2x,     
      ce                   => ce,        
      reset                => softreset or SS_reset,   
      drawer_reset         => drawer_reset,

      REPRODUCIBLEGPUTIMING=> REPRODUCIBLEGPUTIMING, 

      proc_idle            => proc_idle,
      fifo_Valid           => fifoIn_ValidG, -- gpu-fill-post
      
      fifo_data            => fifoIn_Dout,
      requestFifo          => vram2cpu_requestFifo,
      done                 => vram2cpu_done,
      --CmdDone              => vram2cpu_CmdDone,
      
      pipeline_busy        => pipeline_busy,
      fifoOut_idle         => fifoOut_idle,
      requestVRAMEnable    => vram2cpu_reqVRAMEnable,
      requestVRAMRaw       => vram2cpu_reqVRAMRaw, -- gpu-req-hoist
      requestVRAMXPos      => vram2cpu_reqVRAMXPos,  
      requestVRAMYPos      => vram2cpu_reqVRAMYPos,  
      requestVRAMSize      => vram2cpu_reqVRAMSize,  
      requestVRAMIdle      => reqVRAMIdle,
      requestVRAMDone      => reqVRAMDone,
      
      vramLineEna          => vram2cpu_vramLineEna, 
      vramLineAddr         => vram2cpu_vramLineAddr,
      vramLineData         => vramLineData,
      
      Fifo_Dout            => vram2cpu_Fifo_Dout, 
      Fifo_Rd              => vram2cpu_Fifo_Rd,   
      Fifo_Empty           => vram2cpu_Fifo_Empty,
      Fifo_ready           => vram2cpu_Fifo_ready
   );
   
   igpu_line : entity work.gpu_line
   port map
   (
      clk2x                => clk2x,     
      clk2xIndex           => clk2xIndex,
      ce                   => ce,
      drawer_reset         => drawer_reset, -- gpu-up061: line        
      reset                => softreset or SS_reset,

      REPRODUCIBLEGPUTIMING=> REPRODUCIBLEGPUTIMING,

      error                => errorLINE,
      
      DrawPixelsMask       => GPUSTAT_DrawPixelsMask,
      interlacedDrawing    => interlacedDrawing and (not interlaced480pHack),
      activeLineLSB        => videoout_reports.activeLineLSB,    
      drawingOffsetX       => drawingOffsetX,   
      drawingOffsetY       => drawingOffsetY,   
      drawingAreaLeft      => drawingAreaLeft,  
      drawingAreaRight     => drawingAreaRight, 
      drawingAreaTop       => drawingAreaTop,   
      drawingAreaBottom    => drawingAreaBottom,
      
      div1                 => line_div(0), 
      div2                 => line_div(1), 
      div3                 => line_div(2), 
      div4                 => line_div(3), 
      div5                 => line_div(4), 
      div6                 => line_div(5), 
      recipStart           => line_recipStart,
      recipDivisor         => line_recipDivisor,
      gradValid            => line_gradValid,
      gradN                => line_gradN,
      gradIdx              => line_gradIdx,
      gradOutValid         => gradOutValid,
      gradOutIdx           => gradOutIdx,
      gradOutQ             => gradOutQ,
      recipReady           => recipReady,
      
      fifoOut_idle         => fifoOut_idle,
      pipeline_busy        => pipeline_busy,
      pipeline_stall       => pipeline_stall,      
      pipeline_new         => line_pipeline_new,        
      pipeline_transparent => line_pipeline_transparent,
      semiSetup            => line_semiSetup, -- gpu-line-semi-setup
      shallow              => line_shallow, -- gpu-line-shallow
      pipeline_x           => line_pipeline_x,          
      pipeline_y           => line_pipeline_y,          
      pipeline_cr          => line_pipeline_cr,         
      pipeline_cg          => line_pipeline_cg,         
      pipeline_cb          => line_pipeline_cb,         
      
      proc_idle            => proc_idle,
      fifo_Valid           => fifoIn_ValidG, -- gpu-fill-post
      
      fifo_data            => fifoIn_Dout,
      requestFifo          => line_requestFifo,
      done                 => line_done,
      --CmdDone              => line_CmdDone,
      
      requestVRAMEnable    => line_reqVRAMEnable,
      requestVRAMRaw       => line_reqVRAMRaw, -- gpu-req-hoist
      requestVRAMXPos      => line_reqVRAMXPos,  
      requestVRAMYPos      => line_reqVRAMYPos,  
      requestVRAMSize      => line_reqVRAMSize,  
      requestVRAMIdle      => reqVRAMIdle,
      requestVRAMDone      => reqVRAMDone,
      
      vramLineEna          => line_vramLineEna, 
      vramLineAddr         => line_vramLineAddr
   );
   
   igpu_rect : entity work.gpu_rect
   port map
   (
      clk2x                => clk2x,  
      clk2xIndex           => clk2xIndex,      
      ce                   => ce,        
      reset                => softreset or SS_reset,     
      
      REPRODUCIBLEGPUTIMING=> REPRODUCIBLEGPUTIMING,
      
      rectDepth            => GPUSTAT_TextPageColors,
      rectForward          => not (drawMode(13) or drawMode(12) or GPUSTAT_TextureDisable),
      error                => errorRECT,
      
      DrawPixelsMask       => GPUSTAT_DrawPixelsMask,
      interlacedDrawing    => interlacedDrawing and (not interlaced480pHack),
      activeLineLSB        => videoout_reports.activeLineLSB,    
      drawingOffsetX       => drawingOffsetX,   
      drawingOffsetY       => drawingOffsetY,   
      drawingAreaLeft      => drawingAreaLeft,  
      drawingAreaRight     => drawingAreaRight, 
      drawingAreaTop       => drawingAreaTop,   
      drawingAreaBottom    => drawingAreaBottom,
      
      fifoOut_idle         => fifoOut_idle,
      pipeline_busy        => pipeline_busy,
      pipeline_stall       => pipeline_stall,      
      pipeline_new         => rect_pipeline_new,        
      pipeline_texture     => rect_pipeline_texture,
      pipeline_transparent => rect_pipeline_transparent,
      pipeline_rawTexture  => rect_pipeline_rawTexture,
      pipeline_x           => rect_pipeline_x,          
      pipeline_y           => rect_pipeline_y,          
      pipeline_cr          => rect_pipeline_cr,         
      pipeline_cg          => rect_pipeline_cg,         
      pipeline_cb          => rect_pipeline_cb,         
      pipeline_u           => rect_pipeline_u,         
      pipeline_v           => rect_pipeline_v,         
      
      proc_idle            => proc_idle,
      fifo_Valid           => fifoIn_ValidG, -- gpu-fill-post
      
      fifo_data            => fifoIn_Dout,
      requestFifo          => rect_requestFifo,
      shortDreqHold        => rect_shortDreqHold,
      done                 => rect_done,
      --CmdDone              => rect_CmdDone,
      
      requestVRAMEnable    => rect_reqVRAMEnable,
      requestVRAMRaw       => rect_reqVRAMRaw, -- gpu-req-hoist
      requestVRAMXPos      => rect_reqVRAMXPos,  
      requestVRAMYPos      => rect_reqVRAMYPos,  
      requestVRAMSize      => rect_reqVRAMSize,  
      requestVRAMIdle      => reqVRAMIdle,
      requestVRAMDone      => reqVRAMDone,
      
      textPalNew           => rect_textPalNew,
      textPalX             => rect_textPalX,  
      textPalY             => rect_textPalY,  
      
      vramLineEna          => rect_vramLineEna, 
      vramLineAddr         => rect_vramLineAddr
   );
   
   igpu_poly : entity work.gpu_poly
   port map
   (
      clk2x                => clk2x,     
      clk2xIndex           => clk2xIndex,
      ce                   => ce,        
      reset                => softreset or SS_reset,   

      REPRODUCIBLEGPUTIMING=> REPRODUCIBLEGPUTIMING,    
      textureFilter        => textureFilter,
      textureFilterStrength=> textureFilterStrength,
      textureFilter2DOff   => textureFilter2DOff,

      error                => errorPOLY,
      
      DrawPixelsMask       => GPUSTAT_DrawPixelsMask,
      interlacedDrawing    => interlacedDrawing and (not interlaced480pHack),
      activeLineLSB        => videoout_reports.activeLineLSB,    
      drawingOffsetX       => drawingOffsetX,   
      drawingOffsetY       => drawingOffsetY,   
      drawingAreaLeft      => drawingAreaLeft,  
      drawingAreaRight     => drawingAreaRight, 
      drawingAreaTop       => drawingAreaTop,   
      drawingAreaBottom    => drawingAreaBottom,
      
      drawModeRec          => poly_drawModeRec,
      drawModeNew          => poly_drawModeNew,
      drawmode_dithering   => drawMode(9),
      
      div1                 => poly_div(0), 
      div2                 => poly_div(1), 
      div3                 => poly_div(2), 
      div4                 => poly_div(3), 
      div5                 => poly_div(4), 
      div6                 => poly_div(5), 
      recipStart           => poly_recipStart,
      recipDivisor         => poly_recipDivisor,
      gradValid            => poly_gradValid,
      gradN                => poly_gradN,
      gradIdx              => poly_gradIdx,
      gradOutValid         => gradOutValid,
      gradOutIdx           => gradOutIdx,
      gradOutQ             => gradOutQ,
      
      fifoOut_idle         => fifoOut_idle,
      pipeline_busy        => pipeline_busy,
      pipeline_stall       => pipeline_stall,      
      pipeline_new         => poly_pipeline_new,        
      pipeline_texture     => poly_pipeline_texture,
      pipeline_transparent => poly_pipeline_transparent,
      pipeline_rawTexture  => poly_pipeline_rawTexture,
      pipeline_dithering   => poly_pipeline_dithering,
      pipeline_x           => poly_pipeline_x,          
      pipeline_y           => poly_pipeline_y,          
      pipeline_cr          => poly_pipeline_cr,         
      pipeline_cg          => poly_pipeline_cg,         
      pipeline_cb          => poly_pipeline_cb,         
      pipeline_u           => poly_pipeline_u,         
      pipeline_v           => poly_pipeline_v, 
      pipeline_filter      => pipeline_filter,
      pipeline_u11         => poly_pipeline_u11,   
      pipeline_v11         => poly_pipeline_v11,         
      pipeline_uAcc        => pipeline_uAcc,
      pipeline_vAcc        => pipeline_vAcc,
      
      proc_idle            => proc_idle,
      fifo_Valid           => fifoIn_ValidG, -- gpu-fill-post
      
      fifo_data            => fifoIn_Dout,
      requestFifo          => poly_requestFifo,
      dreqHold             => poly_dreqHold,
      done                 => poly_done,
      --CmdDone              => poly_CmdDone,
      
      requestVRAMEnable    => poly_reqVRAMEnable,
      requestVRAMRaw       => poly_reqVRAMRaw, -- gpu-req-hoist
      requestVRAMXPos      => poly_reqVRAMXPos,  
      requestVRAMYPos      => poly_reqVRAMYPos,  
      requestVRAMSize      => poly_reqVRAMSize,  
      requestVRAMIdle      => reqVRAMIdle,
      requestVRAMDone      => reqVRAMDone,
      
      textPalNew           => poly_textPalNew,
      textPalX             => poly_textPalX,  
      textPalY             => poly_textPalY,  
      
      vramLineEna          => poly_vramLineEna, 
      vramLineAddr         => poly_vramLineAddr
   );
   
   pipeline_new         <= line_pipeline_new         or rect_pipeline_new         or poly_pipeline_new        ;       
   pipeline_texture     <= '0'                       or rect_pipeline_texture     or poly_pipeline_texture    ;
   pipeline_transparent <= line_pipeline_transparent or rect_pipeline_transparent or poly_pipeline_transparent;          
   pipeline_rawTexture  <= '0'                       or rect_pipeline_rawTexture  or poly_pipeline_rawTexture ; 
   pipeline_dithering   <= (line_pipeline_new        or '0'                       or poly_pipeline_dithering  ) and drawMode(9) and (not ditherOff);
   pipeline_x           <= line_pipeline_x           or rect_pipeline_x           or poly_pipeline_x          ;       
   pipeline_y           <= line_pipeline_y           or rect_pipeline_y           or poly_pipeline_y          ;     
   pipeline_cr          <= line_pipeline_cr          or rect_pipeline_cr          or poly_pipeline_cr         ;
   pipeline_cg          <= line_pipeline_cg          or rect_pipeline_cg          or poly_pipeline_cg         ;
   pipeline_cb          <= line_pipeline_cb          or rect_pipeline_cb          or poly_pipeline_cb         ;
   
   pipeline_u           <= ((rect_pipeline_u or poly_pipeline_u) and textureWindow_AND_X) or textureWindow_OR_X;
   pipeline_v           <= ((rect_pipeline_v or poly_pipeline_v) and textureWindow_AND_Y) or textureWindow_OR_Y;
   
   pipeline_u11         <= (poly_pipeline_u11 and textureWindow_AND_X) or textureWindow_OR_X;
   pipeline_v11         <= (poly_pipeline_v11 and textureWindow_AND_Y) or textureWindow_OR_Y;
   
   
   pipeline_textPalNew  <= rect_textPalNew or poly_textPalNew;
   pipeline_textPalX    <= rect_textPalX   or poly_textPalX  ;
   pipeline_textPalY    <= rect_textPalY   or poly_textPalY  ;
   
   igpu_pixelpipeline : entity work.gpu_pixelpipeline
   port map
   (
      clk2x                => clk2x,     
      clk2xIndex           => clk2xIndex,
      ce                   => ce,        
      palHold              => palDrawHold, -- gpu-pal-drawclk
      reset                => softreset or SS_reset,

      noTexture            => noTexture,     
      render24             => render24,
      drawSlow             => drawSlow,
      paceActive           => not proc_idle_pace, -- gpu-pixel-pace
      paceOn               => paceOn, -- gpu-pace-turbo
      paceScanSlot         => scanDrawSlot,
      paceExtPix           => vram2vram_pixelWrite, -- gpu-v2v-pace
      paceTexPoly          => costTexPoly, -- gpu-texel-floor
      paceQuad             => costQuad,
      paceRectOp           => costScanRect, -- gpu-rect-opk
      paceScanHi           => GPUSTAT_VerRes, -- gpu-scan-weight
      paceCommandStart     => fifoIn_ValidG and proc_idle,
      paceExtLine          => vram2vram_lineEnd, -- gpu-copy-line
      paceExtCmd           => costCopyCmd, -- gpu-copy-cmd
      paceIssue            => costIssue, -- gpu-cost-terms
      paceKind             => costKind, -- gpu-cost-terms
      paceShallow          => line_shallow, -- gpu-line-shallow
      paceSetup            => costSetup, -- gpu-cost-terms
      paceOverOut          => paceOverShared, -- gpu-v2v-pace
      paceCapOut           => paceCapShared, -- gpu-v2v-cap
	  
	  oldGPU           	   => oldGPU,

      drawMode_in          => drawMode,
      DrawPixelsMask_in    => GPUSTAT_DrawPixelsMask,
      SetMask_in           => GPUSTAT_SetMask,
      
      clearCacheTexture    => pipeline_clearCacheTexture,
      clearCachePalette    => pipeline_clearCachePalette,
      
      fifoOut_idle         => fifoOut_idlePipe, -- gpu-idle-reg
      pipeline_busy        => pipeline_busy,
      pipeline_stall       => pipeline_stall,      
      pipeline_new         => pipeline_new,        
      pipeline_texture     => pipeline_texture,    
      pipeline_transparent => pipeline_transparent,
      pipeline_rawTexture  => pipeline_rawTexture, 
      pipeline_dithering   => pipeline_dithering,
      pipeline_x           => pipeline_x,          
      pipeline_y           => pipeline_y,          
      pipeline_cr          => pipeline_cr,         
      pipeline_cg          => pipeline_cg,         
      pipeline_cb          => pipeline_cb,         
      pipeline_u           => pipeline_u,          
      pipeline_v           => pipeline_v, 
      pipeline_filter      => pipeline_filter,
      pipeline_u11         => pipeline_u11,   
      pipeline_v11         => pipeline_v11, 
      pipeline_uAcc        => pipeline_uAcc,
      pipeline_vAcc        => pipeline_vAcc,      
      
      requestVRAMEnable    => pipeline_reqVRAMEnable,
      requestVRAMRaw       => pipeline_reqVRAMRaw, -- gpu-req-hoist
      requestVRAMXPos      => pipeline_reqVRAMXPos,  
      requestVRAMYPos      => pipeline_reqVRAMYPos,  
      requestVRAMSize      => pipeline_reqVRAMSize,  
      requestVRAMIdle      => reqVRAMIdle,
      requestVRAMDone      => reqVRAMDone,
      vram_DOUT            => gv_DOUT,      
      vram_DOUT_READY      => gv_DOUT_READY,
      
      vramLineData         => vramLineData,
      vramLineData2        => vramLineData2,
      
      textPalInNew         => pipeline_textPalNew,
      textPalInX           => pipeline_textPalX,  
      textPalInY           => pipeline_textPalY,  
      
      pixelStall           => pixelStall,
      pixelColor           => pipeline_pixelColor,
      pixelColor2          => pipeline_pixelColor2,
      pixelAddr            => pipeline_pixelAddr, 
      pixelWrite           => pipeline_pixelWrite
   );
   
   gdividers: for i in 0 to 5 generate
   begin
   
      div_array(i).start    <= line_div(i).start    or poly_div(i).start;
      div_array(i).dividend <= line_div(i).dividend or poly_div(i).dividend;
      div_array(i).divisor  <= line_div(i).divisor  or poly_div(i).divisor;
      
      line_div(i).done      <= div_array(i).done;     
      line_div(i).quotient  <= div_array(i).quotient; 
      line_div(i).remainder <= div_array(i).remainder;
      
      poly_div(i).done      <= div_array(i).done;     
      poly_div(i).quotient  <= div_array(i).quotient; 
      poly_div(i).remainder <= div_array(i).remainder;
      
      -- gpu-recip: three dividers with an 11-bit divisor (edge dy < 512,
      -- line points and |dy| < 1024); the gradients use the shared unit.
      glane : if i < 3 generate
         signal laneRemainder : signed(10 downto 0);
      begin
         idivider : entity work.gpu_lane_divider -- gpu-div-sm
         port map
         (
            clk       => clk2x,
            start     => div_array(i).start,
            done      => div_array(i).done,
            dividend  => div_array(i).dividend,
            divisor   => div_array(i).divisor(10 downto 0),
            quotient  => div_array(i).quotient,
            remainder => laneRemainder
         );
         div_array(i).remainder <= resize(laneRemainder, 25);
      end generate;
      gnolane : if i >= 3 generate
         div_array(i).done      <= '0';
         div_array(i).quotient  <= (others => '0');
         div_array(i).remainder <= (others => '0');
      end generate;
   end generate;

   recipStart   <= line_recipStart or poly_recipStart;
   recipDivisor <= line_recipDivisor or poly_recipDivisor;
   gradValid    <= line_gradValid or poly_gradValid;
   -- the numerator registers hold their last value; select by valid
   gradN        <= poly_gradN when poly_gradValid = '1' else line_gradN;
   gradIdx      <= poly_gradIdx when poly_gradValid = '1' else line_gradIdx;

   irecip : entity work.psx_gpu_recip_unit
   port map
   (
      clk          => clk2x,
      ce           => ce,
      reset        => softreset or SS_reset,
      recipStart   => recipStart,
      recipDivisor => recipDivisor,
      recipReady   => recipReady,
      inValid      => gradValid,
      inN          => gradN,
      inIdx        => gradIdx,
      outValid     => gradOutValid,
      outIdx       => gradOutIdx,
      outQ         => gradOutQ
   );
   
   pixelColor  <= cpu2vram_pixelColor or vram2vram_pixelColor or pipeline_pixelColor;
   pixelColor2 <=                                                pipeline_pixelColor2;
   pixelAddr   <= cpu2vram_pixelAddr  or vram2vram_pixelAddr  or pipeline_pixelAddr ;
   pixelWrite  <= cpu2vram_pixelWrite or vram2vram_pixelWrite or pipeline_pixelWrite;
   
   -- pixel writing fifo
   iSyncFifo_OUT: entity mem.SyncFifoFallThrough
   generic map
   (
      SIZE             => 256,
      DATAWIDTH        => 64 + 17 + 4 + 1 + 1,  -- 64bit data + 17 bit address + 4bit word enable + 1bit source=pipeline + 1bit check mask
      NEARFULLDISTANCE => 250
   )
   port map
   ( 
      clk      => clk2x,
      reset    => fifoOut_reset,  
      Din      => fifoOut_Din,     
      Wr       => fifoOut_Wr,      
      Full     => open,    
      NearFull => fifoOut_NearFull,
      Dout     => fifoOut_Dout,    
      Rd       => fifoOut_Rd,      
      Empty    => fifoOut_Empty   
   );
   
   iSyncFifo_OUT2: entity mem.SyncFifoFallThrough
   generic map
   (
      SIZE             => 256,
      DATAWIDTH        => 64,
      NEARFULLDISTANCE => 250
   )
   port map
   ( 
      clk      => clk2x,
      reset    => fifoOut_reset,  
      Din      => fifoOut2_Din,     
      Wr       => fifoOut_Wr,      
      Full     => open,    
      NearFull => open,
      Dout     => fifoOut2_Dout,    
      Rd       => fifoOut2_Rd, -- gpu-fifo2-defer      
      Empty    => open
   );
   
   process (clk2x)
   begin
      if rising_edge(clk2x) then
      
         fifoOut_Wr_1 <= fifoOut_Wr;
      
         fifoOut_Wr   <= '0';
         fifoOut_Din  <= pixel64check & pixel64source & pixel64wordEna & pixel64Addr & pixel64data;
         
         fifoOut2_Din <= pixel64data2;
      
         if (reset = '1') then
            
            pixel64filled <= '0';
            
         elsif (ce = '1') then
         
            if (vramFill_pixelWrite = '1') then
            
               fifoOut_Wr    <= '1';
               fifoOut_Din   <=  "01" & "1111" & std_logic_vector(vramFill_pixelAddr(19 downto 3)) & vramFill_pixelColor & vramFill_pixelColor & vramFill_pixelColor & vramFill_pixelColor;
               pixel64filled <= '0';
         
               fifoOut2_Din  <= x"0000000000000000";
         
            elsif (pixelWrite = '1') then
            
               pixel64timeout <= 15;
            
               if (pixel64filled = '0' or pixelAddr(19 downto 3) /= unsigned(pixel64Addr)) then
               
                  fifoOut_Wr <= pixel64filled;
               
                  pixel64Addr <= std_logic_vector(pixelAddr(19 downto 3));
                  case (pixelAddr(2 downto 1)) is
                     when "00" => pixel64data(15 downto  0) <= pixelColor; pixel64data2(15 downto  0) <= pixelColor2; pixel64wordEna <= "0001";
                     when "01" => pixel64data(31 downto 16) <= pixelColor; pixel64data2(31 downto 16) <= pixelColor2; pixel64wordEna <= "0010";
                     when "10" => pixel64data(47 downto 32) <= pixelColor; pixel64data2(47 downto 32) <= pixelColor2; pixel64wordEna <= "0100";
                     when "11" => pixel64data(63 downto 48) <= pixelColor; pixel64data2(63 downto 48) <= pixelColor2; pixel64wordEna <= "1000";
                     when others => null;
                  end case;
                  
                  pixel64filled <= '1';
               
               else
                  
                  case (pixelAddr(2 downto 1)) is
                     when "00" => pixel64data(15 downto  0) <= pixelColor; pixel64data2(15 downto  0) <= pixelColor2; pixel64wordEna(0) <= '1';
                     when "01" => pixel64data(31 downto 16) <= pixelColor; pixel64data2(31 downto 16) <= pixelColor2; pixel64wordEna(1) <= '1';
                     when "10" => pixel64data(47 downto 32) <= pixelColor; pixel64data2(47 downto 32) <= pixelColor2; pixel64wordEna(2) <= '1';
                     when "11" => pixel64data(63 downto 48) <= pixelColor; pixel64data2(63 downto 48) <= pixelColor2; pixel64wordEna(3) <= '1';
                     when others => null;
                  end case;

               end if;
               
               pixel64source <= pipeline_pixelWrite;
               pixel64check  <= GPUSTAT_DrawPixelsMask and (not pipeline_pixelWrite);
            
            elsif (pixel64timeout > 0) then
            
               pixel64timeout <= pixel64timeout - 1;
               if (pixel64timeout = 1 or pipeline_busy = '0') then
                  pixel64filled  <= '0';
                  fifoOut_Wr     <= '1';
                  pixel64timeout <= 0;
               end if;
               
            end if;
            
         end if;

      end if;
   end process;
   
   -- gpu-line-rmw-overlap: a plain pixel write may leave while the line engine's one-burst read is in flight
   rmwWrite <= '1' when (ce = '1' and vramState = READVRAM and reqVRAMLine = '1' and gv_RD = '0' and readLatePend = '0' and reqVRAMnext = 0 and reqVRAMwrap = 0 and reqVRAMtwice = '0' and render24 = '0' and interlaced480pHack = '0' and
                         (gv_WE = '0' or gv_BUSY = '0') and fifoOut_Empty = '0' and reqVRAMEnableRaw = '0' and vram_pause = '0' and fifoOut_Dout(86) = '0' and fillPend_qstall = '0') else '0';
   fifoOut_Rd <= '1' when (ce = '1' and vramState = IDLE and (gv_WE = '0' or gv_BUSY = '0') and fifoOut_Empty = '0' and reqVRAMEnableRaw = '0' and vram_pause = '0' and (fifoOut_Dout(86) = '0' or maskReady = '1') and fillPend_qstall = '0') or rmwWrite = '1' else '0';
   
   -- gpu-idle-reg: fifoOut_Wr, fifoOut_Wr_1 and pixel64filled folded into one register holding
   -- their next-state NOR (same value every clk as the old expression)
   process (clk2x) begin
      if rising_edge(clk2x) then
         if (fifoOut_Wr = '0' and (reset = '1' or (pixel64filled = '0' and not (ce = '1' and (vramFill_pixelWrite = '1' or pixelWrite = '1' or (pixel64timeout > 0 and (pixel64timeout = 1 or pipeline_busy = '0'))))))) then fifoOut_noWr <= '1'; fifoOut_noWrPipe <= '1';
         else fifoOut_noWr <= '0'; fifoOut_noWrPipe <= '0'; end if;
      end if;
   end process;
   fifoOut_idle     <= fifoOut_Empty and fifoOut_noWr; -- gpu-idle-reg
   -- gpu-fifo2-defer: pop with fifoOut, except a render24 write from IDLE, whose second plane pops as WRITESECOND sends it
   fifoOut2_Rd <= '1' when (fifoOut_Rd = '1' and not (vramState = IDLE and render24 = '1')) or (vramState = WRITESECOND and gv_BUSY = '0' and rd2Pend = '1') else '0';
   fifoOut_idlePipe <= fifoOut_Empty and fifoOut_noWrPipe; -- gpu-idle-reg
   
   maskUse     <= maskBits when (fifoOut_Dout(86) = '1') else "0000";
   VRAMIdle    <= '1' when (vramState = IDLE and (gv_WE = '0' or gv_BUSY = '0')) else '0';
   -- The scanout read already owns the arbiter here. Charge board time
   -- that the renderer cannot use without changing the scan request or data.
   scanDrawSlot <= '1' when (paceOn = '1' and fillScanRd = '1' and vramState = READVRAM and
                             costScanRect = '1' and proc_idle_pace = '0' and
                             rect_requestFifo = '0' and GPUSTAT_DrawPixelsMask = '0') else '0'; -- gpu-pace-scanslot: was costIssue (poly / line idle while costScanRect)
   reqVRAMIdle <= VRAMIdle and (not videoout_reqVRAMEnable) and (not vram_pause);
   
   reqVRAMEnable <= vram2vram_reqVRAMEnable or vram2cpu_reqVRAMEnable or line_reqVRAMEnable or rect_reqVRAMEnable or poly_reqVRAMEnable or pipeline_reqVRAMEnable or videoout_reqVRAMEnable;
   -- gpu-req-hoist: the same OR without the idle terms; equal to reqVRAMEnable wherever
   -- vramState = IDLE, (gv_WE = '0' or gv_BUSY = '0') and vram_pause = '0' hold
   reqVRAMEnableRaw <= vram2vram_reqVRAMRaw or vram2cpu_reqVRAMRaw or line_reqVRAMRaw or rect_reqVRAMRaw or poly_reqVRAMRaw or pipeline_reqVRAMRaw or videoout_reqVRAMRaw;
   reqVRAMXPos   <= videoout_reqVRAMXPos when (videoout_reqVRAMRaw = '1') else -- gpu-req-hoist
                    (vram2vram_reqVRAMXPos or vram2cpu_reqVRAMXPos or line_reqVRAMXPos or rect_reqVRAMXPos or poly_reqVRAMXPos or pipeline_reqVRAMXPos);
   reqVRAMYPos   <= videoout_reqVRAMYPos when (videoout_reqVRAMRaw = '1') else -- gpu-req-hoist
                    (vram2vram_reqVRAMYPos or vram2cpu_reqVRAMYPos or line_reqVRAMYPos or rect_reqVRAMYPos or poly_reqVRAMYPos or pipeline_reqVRAMYPos);
   reqVRAMSize   <= videoout_reqVRAMSize when (videoout_reqVRAMRaw = '1') else -- gpu-req-hoist
                    (vram2vram_reqVRAMSize or vram2cpu_reqVRAMSize or line_reqVRAMSize or rect_reqVRAMSize or poly_reqVRAMSize or pipeline_reqVRAMSize);
   
   vramLineAddr  <= vram2vram_vramLineAddr when vram2vram_vramLineEna else 
                    vram2cpu_vramLineAddr when vram2cpu_vramLineEna else 
                    line_vramLineAddr  when line_vramLineEna else
                    rect_vramLineAddr  when rect_vramLineEna else
                    poly_vramLineAddr  when poly_vramLineEna else
                    (others => '0');
   
   video_frameindex <= "01" & std_logic_vector(frameindex_last) when (interlaced480pHack = '1') else x"0";
   
   -- vram access
   process (clk2x)
      variable reqVRAMSizeRounded : unsigned(10 downto 0);
   begin
      if rising_edge(clk2x) then
      
         if (gv_BUSY = '0') then
            gv_WE <= '0';
            gv_RD <= '0';
         end if;
         
         vram_paused <= '0';
         if (VRAMIdle = '1' and vram_pause = '1' and gv_WE = '0' and fillPend_active = '0') then -- gpu-fill-pending: the clear finishes first
            if (vram_pauseCnt = 3) then
               vram_paused <= '1';
            else
               vram_pauseCnt <= vram_pauseCnt + 1;
            end if;
         else
            vram_pauseCnt <= 0;
         end if;
         
         if (videoout_reports.irq_VBLANK = '1' and irq_VBLANK_1 = '0') then
            if (frameFastCount > 0 and interlaced480pHack = '1') then
               frameClearRequest <= '1';
               frameClearYPos    <= videoout_out.DisplayOffsetY;
               frameClearCnt     <= (others => '0');
               frameClearPosLow  <= frameFirstChangedLine;
               frameClearPosHigh <= frameLastChangedLine;
            end if;
         end if;
         
         if (reset = '1') then
            
            vramState   <= IDLE;
            reqVRAMDone <= '0';
            maskReady   <= '0';
            
         else
         
            reqVRAMDone <= '0';
         
            -- gpu-read-late: the read setup of the request one clk ago (no
            -- gv_DOUT_READY can arrive before it, see prepare_gpu_read_late.py)
            readLatePend <= '0';
            if (readLatePend = '1') then
               reqVRAMremain  <= unsigned(gv_BURSTCNT) - 1;
               reqVRAMremain2 <= unsigned(gv_BURSTCNT) - 1;
               if (readLateSize > 512) then
                  reqVRAMnext <= resize((readLateSize - 512) / 4, 8);
               else
                  reqVRAMnext <= (others => '0');
               end if;
               reqVRAMwrap <= (others => '0');
               if (readLateWrap = '1') then
                  reqVRAMwrap <= work.psx_gpu_read_math.read_wrap(readLateXPos, readLateSize);
               end if;
               if (readLateVo = '1') then -- gpu-up061: vowrap2 (upstream 9f1a35c): the rest from X=0 of the same row
                  reqVRAMwrap <= vo_wrapRest;
                  reqVRAMnext <= vo_wrapNext;
               end if;
            end if;

            case (vramState) is
               when IDLE =>
                  -- gpu-req-hoist: raw requests; the idle terms are this condition's own
                  if ((ce = '1' or (videoout_reqVRAMRaw = '1' and savestate_busy = '0')) and (gv_WE = '0' or gv_BUSY = '0') and vram_pause = '0') then
                     if (reqVRAMEnableRaw = '1') then
                        reqVRAMStore  <= (not pipeline_reqVRAMEnable) and (not videoout_reqVRAMEnable);
                        reqVRAMLine   <= line_reqVRAMEnable; -- gpu-line-rmw-overlap
                        fillScanRd    <= videoout_reqVRAMEnable; -- gpu-fill-pend-post
                        reqVRAMSizeRounded := work.psx_gpu_read_math.rounded_read_size(reqVRAMXPos(1 downto 0), reqVRAMSize);
                        vramState     <= READVRAM;
                        gv_ADDR     <= x"00" & std_logic_vector(reqVRAMYPos) & std_logic_vector(reqVRAMXPos(9 downto 2)) & "000";
                        if (videoout_reqVRAMEnable = '1' and videoout_reqRAMMirror = '1') then
                           gv_ADDR(27 downto 20) <= x"04";
                        end if;
                        reqVRAMtwice   <= '0';
                        reqVRAMStore2  <= '0';
                        if (render24 = '1' and (line_reqVRAMEnable = '1' or rect_reqVRAMEnable = '1' or poly_reqVRAMEnable = '1')) then
                           vramState               <= READSECOND;
                           reqVRAMStore2           <= '1';
                           reqVRAMtwice            <= '1';  
                           gv_ADDR(27 downto 20) <= x"04";
                        end if;
                        gv_RD       <= '1';
                        reqVRAMaddr   <= reqVRAMXPos(9 downto 2);
                        reqVRAMaddr2  <= reqVRAMXPos(9 downto 2);
                        if (reqVRAMSizeRounded > 512) then
                           gv_BURSTCNT  <= x"80";
                        else
                           gv_BURSTCNT  <= std_logic_vector(reqVRAMSizeRounded(9 downto 2));
                        end if;
                        readLateVo <= '0'; -- gpu-up061: vowrap2: a video-out fetch crossing X=1023 (split precomputed)
                        if (videoout_reqVRAMRaw = '1' and vo_wrapBurst /= 0) then
                           readLateVo  <= '1';
                           gv_BURSTCNT <= std_logic_vector(vo_wrapBurst);
                        end if;
                        -- remain, remain2, next and wrap follow on the next clk
                        readLatePend <= '1';
                        readLateWrap <= vram2vram_reqVRAMEnable or vram2cpu_reqVRAMEnable;
                        readLateXPos <= reqVRAMXPos;
                        readLateSize <= reqVRAMSizeRounded;
                     elsif (fifoOut_Empty = '0' and fifoOut_Dout(86) = '1' and maskReady = '0') then -- gpu-mask-check: read the word first
                        vramState     <= READMASK;
                        gv_RD       <= '1';
                        gv_ADDR     <= x"00" & fifoOut_Dout(80 downto 64) & "000";
                        gv_BURSTCNT <= x"01";
                        reqVRAMStore  <= '0';
                     elsif (fifoOut_Empty = '0' and fillPend_qstall = '0') then -- gpu-fill-nostarve
                        maskReady <= '0';
                        if (render24 = '1' or interlaced480pHack = '1') then
                           vramState   <= WRITESECOND;
                        end if;
                        gv_WE         <= '1';
                        gv_ADDR       <= x"00" & fifoOut_Dout(80 downto 64) & "000";
                        gv_BE         <= (fifoOut_Dout(84) & fifoOut_Dout(84) & fifoOut_Dout(83) & fifoOut_Dout(83) & fifoOut_Dout(82) & fifoOut_Dout(82) & fifoOut_Dout(81) & fifoOut_Dout(81))
                                           and not (maskUse(3) & maskUse(3) & maskUse(2) & maskUse(2) & maskUse(1) & maskUse(1) & maskUse(0) & maskUse(0));
                        gv_DIN        <= fifoOut_Dout(63 downto 0);
                        -- gpu-vreq-lean: burst count unused on writes
                        frameVramType   <= fifoOut_Dout(85);
                        rd2Pend <= render24; -- gpu-fifo2-defer
                        if (interlacedDrawing = '1' and interlaced480pHack = '1' and videoout_reports.activeLineLSB = fifoOut_Dout(72) and fifoOut_Dout(85) = '1') then
                           gv_WE    <= '0';
                        end if;
                     elsif (frameClearRequest = '1' and SS_Idle = '1') then
                        vramState      <= CLEARLINESTART;
                     end if;
                  end if;
                  
               when WRITESECOND =>
                  if (gv_BUSY = '0') then
                     vramState     <= IDLE;
                     rd2Pend       <= '0'; -- gpu-fifo2-defer
                     gv_WE       <= '1';
                     if (render24 = '1') then
                        gv_ADDR(27 downto 20) <= x"04";
                        gv_DIN      <= fifoOut2_Dout; -- gpu-fifo2-defer: the deferred head
                     elsif (interlaced480pHack = '1') then
                        gv_ADDR(27 downto 20) <= "000001" & std_logic_vector(frameindex_current);
                     end if;
                  end if;
                  
               when READSECOND =>
                  if (gv_DOUT_READY = '1') then
                     reqVRAMaddr2 <= reqVRAMaddr2 + 1;
                     if (reqVRAMremain2 > 0) then
                        reqVRAMremain2 <= reqVRAMremain2 - 1;
                     else
                        vramState               <= READVRAM;
                        reqVRAMStore2           <= '0';
                        gv_RD                 <= '1';
                        gv_ADDR(27 downto 20) <= x"00";
                     end if;
                  end if;
                  
               when READMASK => -- gpu-mask-check
                  if (gv_DOUT_READY = '1') then
                     maskBits  <= gv_DOUT(63) & gv_DOUT(47) & gv_DOUT(31) & gv_DOUT(15);
                     maskReady <= '1';
                     vramState <= IDLE;
                  end if;

               when READVRAM =>
                  if (rmwWrite = '1') then -- gpu-line-rmw-overlap: as IDLE's plain write; READVRAM's own gv_ writes are for next/wrap/second bursts, excluded
                     gv_WE         <= '1';
                     gv_ADDR       <= x"00" & fifoOut_Dout(80 downto 64) & "000";
                     gv_BE         <= fifoOut_Dout(84) & fifoOut_Dout(84) & fifoOut_Dout(83) & fifoOut_Dout(83) & fifoOut_Dout(82) & fifoOut_Dout(82) & fifoOut_Dout(81) & fifoOut_Dout(81);
                     gv_DIN        <= fifoOut_Dout(63 downto 0);
                     -- gpu-vreq-lean: burst count unused on writes
                     frameVramType <= fifoOut_Dout(85);
                  end if;
                  if (gv_DOUT_READY = '1') then
                     reqVRAMaddr <= reqVRAMaddr + 1;
                     if (reqVRAMremain > 0) then
                        reqVRAMremain <= reqVRAMremain - 1;
                     else
                        if (reqVRAMtwice = '1') then
                           vramState               <= READSECOND;
                           reqVRAMStore2           <= '1';
                           gv_ADDR(27 downto 20) <= x"04";
                        end if;
                        if (reqVRAMnext > 0) then
                           gv_ADDR(10)  <= '1';
                           gv_RD        <= '1';
                           gv_BURSTCNT  <= std_logic_vector(reqVRAMnext);
                           reqVRAMnext    <= (others => '0');
                           reqVRAMremain  <= (reqVRAMnext - 1);
                           reqVRAMremain2 <= (reqVRAMnext - 1);
                        elsif (reqVRAMwrap > 0) then
                           gv_ADDR(10 downto 0) <= (others => '0');
                           gv_RD        <= '1';
                           gv_BURSTCNT  <= std_logic_vector(reqVRAMwrap);
                           reqVRAMwrap    <= (others => '0');
                           reqVRAMaddr    <= (others => '0');
                           reqVRAMremain  <= (reqVRAMwrap - 1);
                           reqVRAMremain2 <= (reqVRAMwrap - 1);
                           if (reqVRAMwrap > 128) then
                              gv_BURSTCNT  <= x"80";
                              reqVRAMremain  <= x"80" - 1;
                              reqVRAMremain2 <= x"80" - 1;
                              reqVRAMnext    <= reqVRAMwrap - 128;
                           end if;
                        else
                           vramState   <= IDLE;
                           reqVRAMDone <= '1';
                        end if;
                     end if;
                  end if;
                  
               when CLEARLINESTART =>
                  vramState      <= IDLE;
                  frameClearCnt  <= frameClearCnt + 1;
                  frameClearXPos <= videoout_out.DisplayOffsetX(9 downto 2) & "00";
                  if (frameClearCnt = videoout_out.DisplayHeightReal) then
                     frameClearRequest <= '0';
                  elsif (frameClearCnt < frameClearPosLow or frameClearCnt > frameClearPosHigh) then
                     vramState      <= CLEARLINE;
                  else
                     frameClearYPos <= frameClearYPos + 1;
                  end if;
              
               when CLEARLINE =>
                  if (frameClearXPos > videoout_out.DisplayWidthReal + 3) then
                     vramState      <= IDLE;
                     frameClearYPos <= frameClearYPos + 1;
                  elsif (gv_BUSY = '0') then
                     gv_WE        <= '1';
                     gv_ADDR      <= "000001" & std_logic_vector(frameindex_current) & std_logic_vector(frameClearYPos) & std_logic_vector(frameClearXPos(9 downto 2)) & "000";
                     gv_BE        <= x"FF";
                     gv_DIN       <= (others => '0');
                     gv_BURSTCNT  <= x"01";
                     frameClearXPos <= frameClearXPos + 4;
                  end if;

            end case;
            
         end if;

      end if;
   end process;
   
   ilineram: entity mem.pocket_dpram_sdp   -- sdp-lines: A write only, B read only
   generic map 
   ( 
      addr_width    => 8,
      data_width    => 64,
      narrow_bits   => 2
   )
   port map
   (
      clock_a     => clk2x,
      address_a   => std_logic_vector(reqVRAMaddr),
      data_a      => gv_DOUT,
      wren_a      => (gv_DOUT_READY and reqVRAMStore and (not reqVRAMStore2)),
      
      clock_b     => clk2x,
      address_b   => std_logic_vector(vramLineAddr),
      data_b      => x"0000",
      wren_b      => '0',
      q_b         => vramLineData
   );
   
   ilineram2: entity mem.pocket_dpram_sdp   -- sdp-lines: A write only, B read only
   generic map 
   ( 
      addr_width    => 8,
      data_width    => 64,
      narrow_bits   => 2
   )
   port map
   (
      clock_a     => clk2x,
      address_a   => std_logic_vector(reqVRAMaddr2),
      data_a      => gv_DOUT,
      wren_a      => (gv_DOUT_READY and reqVRAMStore2),
      
      clock_b     => clk2x,
      address_b   => std_logic_vector(vramLineAddr),
      data_b      => x"0000",
      wren_b      => '0',
      q_b         => vramLineData2
   );
   
--##############################################################
--############################### video out
--##############################################################
   
   videoout_settings.GPUSTAT_VerRes          <= GPUSTAT_VerRes;
   videoout_settings.GPUSTAT_PalVideoMode    <= GPUSTAT_PalVideoMode;
   videoout_settings.GPUSTAT_VertInterlace   <= GPUSTAT_VertInterlace;
   videoout_settings.GPUSTAT_HorRes2         <= GPUSTAT_HorRes2;
   videoout_settings.GPUSTAT_HorRes1         <= GPUSTAT_HorRes1;
   videoout_settings.GPUSTAT_ColorDepth24    <= GPUSTAT_ColorDepth24;
   videoout_settings.GPUSTAT_DisplayDisable  <= GPUSTAT_DisplayDisable;
   videoout_settings.vramRange               <= vramRange;
   videoout_settings.hDisplayRange           <= hDisplayRange;
   videoout_settings.vDisplayRange           <= vDisplayRange;
   videoout_settings.pal60                   <= pal60;
   videoout_settings.syncInterlace           <= syncInterlace;
   videoout_settings.rotate180               <= rotate180;
   videoout_settings.fixedVBlank             <= fixedVBlank;
   videoout_settings.vCrop                   <= vCrop;
   videoout_settings.hCrop                   <= hCrop;
   videoout_settings.dither24                <= dither24;
   videoout_settings.render24                <= render24;
   
   videoout_ss_in.interlacedDisplayField  <= ss_timing_in(4)(19);
   videoout_ss_in.nextHCount              <= ss_timing_in(4)(11 downto 0);
   videoout_ss_in.vpos                    <= ss_timing_in(3)(24 downto 16);
   videoout_ss_in.vdisp                   <= ss_timing_in(4)(29 downto 21);
   videoout_ss_in.inVsync                 <= ss_timing_in(4)(17);
   videoout_ss_in.activeLineLSB           <= ss_timing_in(4)(20);
   videoout_ss_in.GPUSTAT_InterlaceField  <= ss_gpu_in(1)(13);
   videoout_ss_in.GPUSTAT_DrawingOddline  <= ss_gpu_in(1)(31);
   
   igpu_videoout : entity work.gpu_videoout
   port map
   (
      clk1x                      => clk1x,
      clk2x                      => clk2x,
      clkvid                     => clkvid,
      ce                         => ce,   
      reset                      => reset,
      softReset                  => softReset,
               
      allowunpause               => allowunpause,
      savestate_pause            => savestate_busy,
      system_paused              => system_paused,
               
      videoout_settings          => videoout_settings,
      videoout_reports           => videoout_reports,
         
      videoout_on                => videoout_on,
      syncVideoOut               => syncVideoOut,
            
      debugmodeOn                => debugmodeOn,
            
      fpscountOn                 => fpscountOn,
      fpscountBCD                => fpscountBCD,
   
      Gun1CrosshairOn            => Gun1CrosshairOn,
      Gun1X                      => Gun1X,
      Gun1Y_scanlines            => Gun1Y_scanlines,
      Gun1offscreen              => Gun1offscreen,
      Gun1IRQ10                  => Gun1IRQ10,
   
      Gun2CrosshairOn            => Gun2CrosshairOn,
      Gun2X                      => Gun2X,
      Gun2Y_scanlines            => Gun2Y_scanlines,
      Gun2offscreen              => Gun2offscreen,
      Gun2IRQ10                  => Gun2IRQ10,
            
      cdSlow                     => cdSlow,      
                                 
      errorOn                    => errorOn,  
      errorEna                   => errorEna, 
      errorCode                  => errorCode, 
      
      LBAOn                      => LBAOn,
      LBAdisplay                 => LBAdisplay,
                                 
      requestVRAMEnable          => videoout_reqVRAMEnable,
      requestVRAMRaw             => videoout_reqVRAMRaw, -- gpu-req-hoist
      requestVRAMWrapBurst       => vo_wrapBurst, -- gpu-up061: vowrap2
      requestVRAMWrapNext        => vo_wrapNext,
      requestVRAMWrapRest        => vo_wrapRest,
      requestVRAMMirror          => videoout_reqRAMMirror,
      requestVRAMXPos            => videoout_reqVRAMXPos,  
      requestVRAMYPos            => videoout_reqVRAMYPos,  
      requestVRAMSize            => videoout_reqVRAMSize,  
      requestVRAMIdle            => VRAMIdle and (not vram_pause),
      requestVRAMDone            => reqVRAMDone,
                                 
      vram_DOUT                  => gv_DOUT,      
      vram_DOUT_READY            => gv_DOUT_READY,
          
      videoout_out               => videoout_out,
      
      videoout_ss_in             => videoout_ss_in,
      videoout_ss_out            => videoout_ss_out
   );
   
   video_hsync          <= videoout_out.hsync;         
   video_vsync          <= videoout_out.vsync;         
   video_hblank         <= videoout_out.hblank;        
   video_dispblank      <= videoout_out.dispblank;   -- PSXEarly fill display
   video_vblank         <= videoout_out.vblank;        
   video_DisplayOffsetX <= videoout_out.DisplayOffsetX;
   video_DisplayOffsetY <= videoout_out.DisplayOffsetY;
   video_DisplayWidth   <= videoout_out.DisplayWidthReal; 
   video_DisplayHeight  <= videoout_out.DisplayHeightReal;
   video_ce             <= videoout_out.ce;            
   video_interlace      <= videoout_out.interlace;     
   video_r              <= videoout_out.r;             
   video_g              <= videoout_out.g;             
   video_b              <= videoout_out.b;             
   video_isPal          <= videoout_out.isPal;
   video_hResMode       <= videoout_out.hResMode;
   
   dotclock             <= videoout_reports.dotclock;
   
--##############################################################
--############################### savestates
--##############################################################

   process (clk1x)
   begin
      if (rising_edge(clk1x)) then
      
         if (SS_reset = '1') then
         
            for i in 0 to 7 loop
               ss_gpu_in(i)    <= (others => '0');
               ss_timing_in(i) <= (others => '0');
            end loop;
            
            ss_timing_in(0) <= x"0003FC10"; -- vDisplayRange
            ss_timing_in(1) <= x"00C60260"; -- hDisplayRange
            
         else
            if (SS_wren_GPU = '1') then
               ss_gpu_in(to_integer(SS_Adr)) <= SS_DataWrite;
            end if;
            if (SS_wren_Timing = '1') then
               ss_timing_in(to_integer(SS_Adr)) <= SS_DataWrite;
            end if;
         end if;
         
         SS_Idle <= '0';
         if (proc_idle = '1' and fifoIn_Empty = '1' and fifoOut_Empty = '1' and vramState = IDLE and pipeline_busy = '0' and fifoOut_Wr = '0' and pixelWrite = '0' and fifoOut_idle = '1' and vramFill_bg = '0' and gv_WE = '0' and fillPend_active = '0' and rect_cpuReadyClocks = 0) then -- gpu-ssidle, gpu-fill-pending
            SS_Idle <= '1';
         end if;     

         if (SS_rden_GPU = '1') then
            SS_DataRead_GPU <= ss_gpu_out(to_integer(SS_Adr));
         end if;
         
         if (SS_rden_Timing = '1') then
            SS_DataRead_Timing <= ss_timing_out(to_integer(SS_Adr));
         end if;
      
      end if;
   end process;

   -- synthesis translate_off
   
   goutput : if 1 = 1 generate
      signal gpuFifoCount     : integer := 0;
      signal gpuDMAFifoCount  : integer := 0;
      signal gpuCPUFifoCount  : integer := 0;
   begin
   
      process
         file outfile      : text;
         variable f_status : FILE_OPEN_STATUS;
         variable line_out : line;
      begin
   
         file_open(f_status, outfile, "R:\\debug_gpufifo_sim.txt", write_mode);
         file_close(outfile);
         
         file_open(f_status, outfile, "R:\\debug_gpufifo_sim.txt", append_mode);
         
         while (true) loop
            
            wait until rising_edge(clk1x);
            
            if (DMA_GPU_writeEna = '1' and gpuFifoCount >= 0 and gpuDMAFifoCount >= 0) then
               write(line_out, string'("Fifo: ")); 
               write(line_out, to_hstring(DMA_GPU_write));
               writeline(outfile, line_out);
               gpuFifoCount    <= gpuFifoCount + 1;
               gpuDMAFifoCount <= gpuDMAFifoCount + 1;
            end if;
            
            if (bus_write = '1' and bus_addr = 0 and gpuCPUFifoCount >= 0) then
               write(line_out, string'("Fifo: ")); 
               write(line_out, to_hstring(bus_dataWrite));
               writeline(outfile, line_out);
               gpuFifoCount    <= gpuFifoCount + 1;
               gpuCPUFifoCount <= gpuCPUFifoCount + 1;
            end if;
            
         end loop;
         
      end process;
   
   end generate goutput;
   
   goutput2 : if 1 = 1 generate
      signal pixelCount          : integer := 0;
   begin
   
      process
         file outfile      : text;
         variable f_status : FILE_OPEN_STATUS;
         variable line_out : line;
      begin
   
         file_open(f_status, outfile, "R:\\debug_pixel_sim.txt", write_mode);
         file_close(outfile);
         
         file_open(f_status, outfile, "R:\\debug_pixel_sim.txt", append_mode);
         
         while (true) loop
            
            wait until rising_edge(clk2x);
            
            if (pixelWrite = '1' and pixelCount >= 0) then
            
               write(line_out, to_integer(pixelAddr(10 downto 1)));
               write(line_out, string'(" ")); 
               write(line_out, to_integer(pixelAddr(19 downto 11)));
               write(line_out, string'(" ")); 
               write(line_out, to_integer(unsigned(pixelColor)));
               writeline(outfile, line_out);
               pixelCount <= pixelCount + 1;
               
               if (render24 = '1') then
                  write(line_out, to_integer(pixelAddr(10 downto 1)));
                  write(line_out, string'(" ")); 
                  write(line_out, to_integer(pixelAddr(19 downto 11)));
                  write(line_out, string'(" ")); 
                  write(line_out, to_integer(unsigned(pixelColor(4 downto 0)) & unsigned(pixelColor2(2 downto 0))));
                  writeline(outfile, line_out);
                  
                  write(line_out, to_integer(pixelAddr(10 downto 1)));
                  write(line_out, string'(" ")); 
                  write(line_out, to_integer(pixelAddr(19 downto 11)));
                  write(line_out, string'(" ")); 
                  write(line_out, to_integer(unsigned(pixelColor(9 downto 5)) & unsigned(pixelColor2(5 downto 3))));
                  writeline(outfile, line_out);
                  
                  write(line_out, to_integer(pixelAddr(10 downto 1)));
                  write(line_out, string'(" ")); 
                  write(line_out, to_integer(pixelAddr(19 downto 11)));
                  write(line_out, string'(" ")); 
                  write(line_out, to_integer(unsigned(pixelColor(14 downto 10)) & unsigned(pixelColor2(8 downto 6))));
                  writeline(outfile, line_out);
                  
                  pixelCount <= pixelCount + 4;
               end if;
   
            end if;
            
         end loop;
         
      end process;
   
   end generate goutput2;
   
   
   -- synthesis translate_on

end architecture;





