-- GPL-2.0 derived disabled GPU timing specialization.
library IEEE;
use IEEE.std_logic_1164.all;  
use IEEE.numeric_std.all; 

entity gpu_fillVram is
   port 
   (
      clk2x                : in  std_logic;
      clk2xIndex           : in  std_logic;
      ce                   : in  std_logic;
      reset                : in  std_logic;
      palHold              : in  std_logic := '0'; -- gpu-pal-drawclk: this clk2x pays no PS1 time
      
      REPRODUCIBLEGPUTIMING: in  std_logic;
      
      interlacedDrawing    : in  std_logic;
      activeLineLSB        : in  std_logic;
      
      proc_idle            : in  std_logic;
      fifo_Valid           : in  std_logic;
      fifo_data            : in  std_logic_vector(31 downto 0);
      requestFifo          : out std_logic := '0';
      done                 : out std_logic := '0';
      CmdDone              : out std_logic := '0';
      
      pixelStall           : in  std_logic;
      pixelColor           : out std_logic_vector(15 downto 0);
      pixelAddr            : out unsigned(19 downto 0);
      pixelWrite           : out std_logic;
      writerReset          : in  std_logic := '0'; -- gpu-fill-post: save-state reset (GP1(00) does not stop a reported fill)
      bg                   : out std_logic; -- gpu-fill-post: the writer is still running
      wdone                : out std_logic := '0'; -- gpu-fill-post: the writer finished
      ovlEnable            : in  std_logic := '0'; -- gpu-fill-pend-post
      ovlEligible          : in  std_logic := '0'; -- gpu-fill-pend-post: no render24 / 480p hack
      ovlFree              : in  std_logic := '0'; -- gpu-fill-pend-post: unit idle (or covered), pipeline and output FIFO empty
      ovlStart             : out std_logic := '0'; -- gpu-fill-pend-post
      ovlX1W               : out unsigned(7 downto 0); -- gpu-fill-pend-post
      ovlX2W               : out unsigned(8 downto 0); -- gpu-fill-pend-post
      ovlY1                : out unsigned(8 downto 0); -- gpu-fill-pend-post
      ovlY2                : out unsigned(9 downto 0); -- gpu-fill-pend-post
      ovlColor             : out std_logic_vector(14 downto 0); -- gpu-fill-pend-post
      ovlWaiting           : out std_logic -- gpu-fill-pend-post: waiting in OVLWAIT
   );
end entity;

architecture arch of gpu_fillVram is

   -- gpu-fill-post: the command side (IDLE..PACE) and the writer (wact) run separately
   type tState is
   (
      IDLE,
      REQUESTWORD2,
      REQUESTWORD3,
      WAITWRITER,
      OVLWAIT, -- gpu-fill-pend-post
      PACE
   );
   signal state   : tState := IDLE;

   -- the writer's rectangle
   signal wact    : std_logic := '0';
   signal wilace  : std_logic := '0';
   signal color   : std_logic_vector(14 downto 0);
   signal x1      : unsigned(9 downto 0);
   signal y1      : unsigned(8 downto 0);
   signal widt    : unsigned(10 downto 0);
   signal heig    : unsigned(8 downto 0);
   signal x       : unsigned(10 downto 0);
   signal y       : unsigned(8 downto 0);

   -- the command's rectangle
   signal ncolor  : std_logic_vector(14 downto 0);
   signal nx1     : unsigned(9 downto 0);
   signal ny1     : unsigned(8 downto 0);
   signal nwidt   : unsigned(10 downto 0);
   signal nheig   : unsigned(8 downto 0);
   signal covers  : std_logic;

   -- the PS1's time
   signal px      : unsigned(6 downto 0);
   signal py      : unsigned(8 downto 0);
   signal credit  : unsigned(9 downto 0);
   signal rowWait : unsigned(3 downto 0);
   signal chunkCost : unsigned(8 downto 0);
   signal compactProgressive : std_logic;

begin

   -- synthesis translate_off
   assert REPRODUCIBLEGPUTIMING = '0'
      report "Pruned gpu_fillVram timing requires REPRODUCIBLEGPUTIMING off" severity failure;
   -- synthesis translate_on

   requestFifo <= '1' when (state = REQUESTWORD2 or state = REQUESTWORD3) else '0';
   bg          <= wact;
   -- Apply the measured row correction through 64 pixels of rounded width.
   compactProgressive <= '1' when wilace = '0' and nwidt(10 downto 4) <= 4 else '0';
   chunkCost   <= to_unsigned(340, 9) when compactProgressive = '1' else to_unsigned(442, 9);
   -- gpu-fill-pend-post: the command's rectangle as wires (stable from OVLWAIT on)
   ovlX1W     <= nx1(9 downto 2);
   ovlX2W     <= resize(nwidt / 4, 9); -- gpu-fill-onewriter: words per line (nwidt is a multiple of 16)
   ovlY1      <= ny1;
   ovlY2      <= '0' & nheig; -- gpu-fill-onewriter: lines
   ovlColor   <= ncolor;
   ovlWaiting <= '1' when state = OVLWAIT else '0';

   -- the new rectangle covers what the writer still has to do (both whole, not interlaced)
   covers <= '1' when (wilace = '0' and interlacedDrawing = '0' and nx1 = x1 and ny1 = y1 and nwidt = widt and nheig = heig) else '0';

   process (clk2x)
      variable row     : unsigned(8 downto 0);
      variable col     : unsigned(10 downto 0);
      variable lineEnd : std_logic;
   begin
      if rising_edge(clk2x) then

         if (reset = '1') then
            state <= IDLE;
         elsif (ce = '1') then

            done       <= '0';
            CmdDone    <= '0';
            ovlStart   <= '0'; -- gpu-fill-pend-post

            case (state) is

               when IDLE =>
                  if (proc_idle = '1' and fifo_Valid = '1' and fifo_data(31 downto 24) = x"02") then
                     state <= REQUESTWORD2;
                     ncolor( 4 downto  0) <= fifo_data( 7 downto  3);
                     ncolor( 9 downto  5) <= fifo_data(15 downto 11);
                     ncolor(14 downto 10) <= fifo_data(23 downto 19);
                  end if;

               when REQUESTWORD2 =>
                  if (fifo_Valid = '1') then
                     state <= REQUESTWORD3;
                     nx1   <= unsigned(fifo_data( 9 downto  4) & x"0");
                     ny1   <= unsigned(fifo_data(24 downto 16));
                  end if;

               when REQUESTWORD3 =>
                  if (fifo_Valid = '1') then
                     CmdDone <= '1';
                     state   <= WAITWRITER;
                     nwidt   <= resize(unsigned(fifo_data( 9 downto  0)), 11) + 15;
                     nwidt(3 downto 0) <= x"0";
                     nheig   <= unsigned(fifo_data(24 downto 16));
                     if (unsigned(fifo_data( 9 downto  0)) = 0 or unsigned(fifo_data(24 downto 16)) = 0) then
                        state <= IDLE;
                        done  <= '1';
                     elsif (ovlEnable = '1') then -- gpu-fill-onewriter: every fill goes to the VRAM-port unit (the posted writer is not used)
                        state <= OVLWAIT; -- gpu-fill-pend-post: the clear goes to the VRAM-port unit
                     end if;
                  end if;

               when WAITWRITER =>   -- start (or restart) the writer, then pace the command
                  if (wact = '0' or covers = '1') then
                     state  <= PACE;
                     px     <= (others => '0');
                     py     <= (others => '0');
                     credit <= (others => '0');
                     rowWait <= to_unsigned(11, rowWait'length);
                  end if;

               when OVLWAIT => -- gpu-fill-pend-post: hand the rectangle over once the unit, the pipeline and the posted writer are free
                  if (ovlFree = '1' and wact = '0') then
                     ovlStart <= '1';
                     state    <= PACE;
                     px       <= (others => '0');
                     py       <= (others => '0');
                     credit   <= (others => '0');
                     rowWait <= to_unsigned(11, rowWait'length);
                  end if;

               when PACE =>   -- Fixed progressive row time plus one charge per 16 pixels.
                  if (wilace = '1' and activeLineLSB = (ny1(0) xor py(0))) then   -- gpu-fill-ilace-pace: a line the writer skips takes no PS1 time
                     px     <= (others => '0');
                     if (py + 1 < nheig) then py <= py + 1; else state <= IDLE; done <= '1'; end if;
                  elsif (palHold = '1') then -- gpu-pal-drawclk: a held clock does not count
                  elsif (compactProgressive = '1' and rowWait /= 0) then
                     rowWait <= rowWait - 1;
                  elsif (credit >= chunkCost) then
                     credit <= credit - chunkCost;
                     if (px + 1 < nwidt(10 downto 4)) then px <= px + 1;
                     else
                        px <= (others => '0');
                        if (py + 1 < nheig) then
                           py <= py + 1;
                           rowWait <= to_unsigned(11, rowWait'length);
                        else
                           state <= IDLE;
                           done <= '1';
                        end if;
                     end if;
                  else
                     credit <= credit + 256;
                  end if;

            end case;
         end if;

         -- the writer: the old WRITING state, unchanged, on its own rectangle
         if (writerReset = '1' or (reset = '1' and state = PACE)) then   -- GP1(00) stops only a fill not yet reported done
            wact <= '0';
         elsif (ce = '1') then
            pixelColor <= (others => '0');
            pixelAddr  <= (others => '0');
            pixelWrite <= '0';
            wdone      <= '0';
            if (state = WAITWRITER and (wact = '0' or covers = '1')) then
               wact   <= '1';
               wilace <= interlacedDrawing;
               color  <= ncolor;
               x1     <= nx1;
               y1     <= ny1;
               widt   <= nwidt;
               heig   <= nheig;
               x      <= (others => '0');
               y      <= (others => '0');
            elsif (state = OVLWAIT and ovlFree = '1') then   -- gpu-fill-onewriter: PACE skips the lines the unit skips
               wilace <= interlacedDrawing;
            elsif (wact = '1' and pixelStall = '0') then
               lineEnd := '0';
               row := y1 + y;
               col := x1 + x;
               if (wilace = '0' or (activeLineLSB /= row(0))) then
                  pixelWrite <= '1';
                  pixelAddr  <= row & col(9 downto 0) & '0';
                  pixelColor <= '0' & color;
                  if (x + 4 < widt) then
                     x <= x + 4;
                  else
                     lineEnd := '1';
                  end if;
               else
                  lineEnd := '1';
               end if;
               if (lineEnd = '1') then
                  x <= (others => '0');
                  if (y + 1 < heig) then
                     y <= y + 1;
                  else
                     wact  <= '0';
                     wdone <= '1';
                  end if;
               end if;
            end if;
         end if;

      end if;
   end process;

end architecture;
