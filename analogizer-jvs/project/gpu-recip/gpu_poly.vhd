-- GPL-2.0 derived disabled polygon timing specialization.
-- GPL-2.0 derived scanline multiplier sharing; experimental added setup cycles.
library IEEE;
use IEEE.std_logic_1164.all;  
use IEEE.numeric_std.all; 

library altera_mf;
use altera_mf.altera_mf_components.all;

library mem;
use work.pGPU.all;

entity gpu_poly is
   port 
   (
      clk2x                : in  std_logic;
      clk2xIndex           : in  std_logic;
      ce                   : in  std_logic;
      reset                : in  std_logic;
      
      REPRODUCIBLEGPUTIMING: in  std_logic;
      textureFilter        : in  std_logic_vector(1 downto 0);
      textureFilterStrength: in  std_logic_vector(1 downto 0);
      textureFilter2DOff   : in  std_logic;
      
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
      
      drawModeRec          : out unsigned(11 downto 0);
      drawModeNew          : out std_logic := '0';
      drawmode_dithering   : in  std_logic := '0';
      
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
      
      fifoOut_idle         : in  std_logic;
      pipeline_busy        : in  std_logic;
      pipeline_stall       : in  std_logic;
      pipeline_new         : out std_logic := '0';
      pipeline_texture     : out std_logic := '0';
      pipeline_transparent : out std_logic := '0';
      pipeline_rawTexture  : out std_logic := '0';
      pipeline_dithering   : out std_logic := '0';
      pipeline_x           : out unsigned(9 downto 0) := (others => '0');
      pipeline_y           : out unsigned(8 downto 0) := (others => '0');
      pipeline_cr          : out unsigned(7 downto 0) := (others => '0');
      pipeline_cg          : out unsigned(7 downto 0) := (others => '0');
      pipeline_cb          : out unsigned(7 downto 0) := (others => '0');
      pipeline_u           : out unsigned(7 downto 0) := (others => '0');
      pipeline_v           : out unsigned(7 downto 0) := (others => '0'); 
      pipeline_filter      : out std_logic := '0';   
      pipeline_u11         : out unsigned(7 downto 0) := (others => '0');
      pipeline_v11         : out unsigned(7 downto 0) := (others => '0');      
      pipeline_uAcc        : out unsigned(7 downto 0) := (others => '0');
      pipeline_vAcc        : out unsigned(7 downto 0) := (others => '0');
      
      proc_idle            : in  std_logic;
      fifo_Valid           : in  std_logic;
      fifo_data            : in  std_logic_vector(31 downto 0);
      requestFifo          : out std_logic := '0';
      dreqHold             : out std_logic := '0';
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

architecture arch of gpu_poly is
   signal cse_gradDiff : signed(20 downto 0);   -- lab-cse gpu-grad: was 10 copies

   component psx_gpu_base_dsp is
      port(clk,enable,load,initialize : in std_logic;
           vertex : in std_logic_vector(7 downto 0);
           increment : in std_logic_vector(19 downto 0);
           value : out std_logic_vector(19 downto 0));
   end component;
   type t_base_dsp_values is array(0 to 4) of std_logic_vector(19 downto 0);

   component psx_gpu_work_dsp is
      port(clk,enable,load,initialize: in std_logic;
           base,increment: in std_logic_vector(19 downto 0);
           value: out std_logic_vector(19 downto 0));
   end component;
   signal work_dsp_q,work_dsp_base,work_dsp_increment: t_base_dsp_values;
   signal work_dsp_enable: std_logic_vector(4 downto 0);
   signal work_dsp_load: std_logic;
   -- synthesis translate_off
   signal work_expected_R,work_expected_G,work_expected_B,work_expected_U,work_expected_V:
      unsigned(19 downto 0) := (others=>'0');
   -- synthesis translate_on
   type t_base_dsp_vertices is array(0 to 4) of std_logic_vector(7 downto 0);
   signal base_dsp_q : t_base_dsp_values;
   signal base_dsp_vertex : t_base_dsp_vertices;
   signal base_dsp_enable : std_logic_vector(4 downto 0);
   signal base_dsp_load : std_logic;
   signal base_dsp_initialize : std_logic := '1';
   -- synthesis translate_off
   signal base_expected_R,base_expected_G,base_expected_B,base_expected_U,base_expected_V : unsigned(19 downto 0) := (others=>'0');
   -- synthesis translate_on
   
   type tState is
   (
      IDLE,
      REQUESTCOLOR,
      REQUESTPOS,
      REQUESTTEXTURE,
      ISSUE,
      ISSUE_READ1,
      ISSUE_READ2,
      ISSUE_READ3,
      SORTVERTICES,
      SORT_ADDR,
      SORT_READ1,
      SORT_READ2,
      SORT_READ3,
      CALCBOUNDARY1,
      CALCBOUNDARY2,
      CALCCOLOR1,
      CALCCOLOR2,
      CALCCOLOR3,
      CALCCOLOR4,
      CALCTEXTURE1,
      CALCTEXTURE2,
      CALCTEXTURE3,
      CALCTEXTURE4,
      PREPAREHALFWAIT,
      PREPAREHALFWAIT2,
      PREPAREHALF,
      PREPAREDECMODE,
      PREPARELINE,
      CALCLINE,
      CALCLINEADD,
      REQUESTFIRST,
      REQUESTLINE,
      READWAIT,
      RDWAIT, -- gpu-poly-early-read
      PROCPIXELS,
      WAITIMING
   );

   -- gpu-div-sm: sign | magnitude of the old value d +/- (dy - 1) (d = dx << 32): bit 44 = dx < 0,
   -- bits 43..32 = |dx|, bits 31..0 = dy - 1 (0 when dx = 0)
   function slopeDividend(d : signed(44 downto 0); dy : signed(12 downto 0)) return signed is
      variable high : signed(12 downto 0);
      variable result : signed(44 downto 0);
   begin
      result := (others => '0');
      high := d(44 downto 32);
      if (high /= 0) then
         if (high < 0) then high := -high; result(44) := '1'; end if;
         result(43 downto 32) := high(11 downto 0);
         result(31 downto 0)  := resize(dy - 1, 32);
      end if;
      return result;
   end function;

   attribute syn_encoding : string;
   attribute syn_encoding of tState : type is "one-hot";
   signal state     : tState := IDLE;
   
   signal mulStep             : integer range 0 to 7;

   
   signal rec_shading         : std_logic := '0';
   signal rec_quad            : std_logic := '0';
   signal rec_texture         : std_logic := '0';
   signal rec_transparency    : std_logic := '0';
   signal rec_rawTexture      : std_logic := '0';
   signal rec_dithering       : std_logic := '0';
   
   type tVertex is record
      x         : integer range -2048 to 2047; 
      y         : integer range -2048 to 2047;    
      r         : unsigned(7 downto 0);
      g         : unsigned(7 downto 0);
      b         : unsigned(7 downto 0);
      u         : unsigned(7 downto 0);
      v         : unsigned(7 downto 0);
   end record;
   type tRecVertexArray is array(0 to 3) of tVertex;
   signal rec_vertices        : tRecVertexArray := (others => (0, 0, (others => '0') , (others => '0') , (others => '0') , (others => '0') , (others => '0')));

   signal rec_index           : integer range 0 to 3;
   
   signal rec_textPalX        : unsigned(9 downto 0) := (others => '0');   
   signal rec_textPalY        : unsigned(8 downto 0) := (others => '0');

   signal quadFirst           : std_logic := '0';
   signal nextQuad            : std_logic := '0';
   
   type tworkVertexArray is array(0 to 2) of tVertex;
   signal vt                  : tworkVertexArray;
   -- The two synchronous banks share the receive and draw addresses.
   -- A UV byte occupies the remaining lane in each position/colour word.
   signal positionInput       : std_logic_vector(23 downto 0);
   signal vertexWritePos, vertexWriteCol, vertexWriteUV : std_logic;
   signal vertexWrite, vertexRead : std_logic_vector(1 downto 0);
   attribute ramstyle : string;
   signal posTexQ, colTexQ     : std_logic_vector(31 downto 0);
   signal ramRa              : integer range 0 to 3 := 0;
   signal ramRaIndex         : integer range 0 to 3 := 0;
   signal posQ, colQ         : std_logic_vector(23 downto 0);
   signal texQ               : std_logic_vector(15 downto 0);
   signal flatColor          : std_logic_vector(23 downto 0) := (others => '0');
   signal readVertex         : tVertex;
   signal loadSecond         : std_logic := '0';
   -- gpu-sort-reread: vertex RAM addresses of the triangle, as loaded and sorted by y.
   type tVertexIndex is array(0 to 2) of integer range 0 to 3;
   signal triIdx             : tVertexIndex; -- gpu-poly-lean: (2*loadSecond, 1, 2 + loadSecond), no registers
   signal sortIdx            : tVertexIndex := (others => 0);
   signal coreVertex          : integer range 0 to 2;
   signal vo                  : integer range 0 to 1;
   signal vp                  : integer range 0 to 1;
   signal denom               : integer range -16777216 to 16777215;
   signal recipStartReg       : std_logic := '0';
   
   signal rightFacing         : integer range 0 to 1;
   signal baseCoordX          : signed(12 downto 0) := (others => '0');   -- lab-room-poly: the live bits of baseCoord
   signal baseCoord           : signed(44 downto 0);
   signal baseStep            : signed(44 downto 0);
   signal boundCoordUs        : signed(44 downto 0);
   signal boundCoordLs        : signed(44 downto 0);
   
   signal firsthalf           : std_logic := '0';
   signal secondhalf          : std_logic := '0';
   
   
   

   signal dxR                 : unsigned(19 downto 0) := (others => '0'); 
   -- dyR: gpu-dy-ram entry 
   signal dxG                 : unsigned(19 downto 0) := (others => '0'); 
   -- dyG: gpu-dy-ram entry
   signal dxB                 : unsigned(19 downto 0) := (others => '0'); 
   -- dyB: gpu-dy-ram entry
   signal dxU                 : unsigned(19 downto 0) := (others => '0'); 
   -- dyU: gpu-dy-ram entry
   signal dxV                 : unsigned(19 downto 0) := (others => '0'); 
   -- dyV: gpu-dy-ram entry

   -- gpu-dy-ram: y gradients R, G, B, U, V in a falling-edge block RAM
   type tDyRam is array(0 to 7) of unsigned(19 downto 0);
   signal dyRam               : tDyRam := (others => (others => '0'));
   attribute ramstyle of dyRam : signal is "M10K, no_rw_check";
   signal dyRead              : unsigned(19 downto 0) := (others => '0');
   signal dyWe                : std_logic := '0';
   signal dyWaddr             : integer range 0 to 7 := 0;
   signal dyWdata             : unsigned(19 downto 0) := (others => '0');
   signal dyU_zero            : std_logic := '1';
   signal dyV_4096            : std_logic := '0';
   signal dxU_4096            : std_logic := '0';
   signal dxV_zero            : std_logic := '0';
   signal gradAct             : std_logic; -- gpu-poly-grad-ena
   signal weR, weG, weB, weU, weV, weY : std_logic; -- gpu-poly-grad-ena: one write enable per gradient register
   attribute keep : boolean; -- gpu-poly-grad-ena
   attribute keep of weR, weG, weB, weU, weV, weY : signal is true; -- gpu-poly-grad-ena: the select stays a net -> ENA

   signal base_R              : unsigned(19 downto 0);   
   signal base_G              : unsigned(19 downto 0);   
   signal base_B              : unsigned(19 downto 0);   
   signal base_U              : unsigned(19 downto 0);   
   signal base_V              : unsigned(19 downto 0); 

   signal muldiv1In1          : signed(8 downto 0) := (others => '0'); -- gpu-poly-mul-lookahead: register
   -- gpu-poly-mul-lookahead: selects and operands of the next enabled clock
   signal laFirst             : std_logic;
   signal laStep              : integer range 0 to 7;
   signal laIn11, laIn21      : signed(8 downto 0);
   signal laIn12, laIn22      : signed(12 downto 0);
   -- gpu-poly-diffmux: select the channel first, subtract after
   signal dmTex, dmEven       : std_logic;
   signal dmV0, dmV1, dmV2    : unsigned(7 downto 0);
   signal dmD10, dmD21        : signed(8 downto 0);
   signal dmP0, dmP1, dmP2    : signed(12 downto 0);
   signal dmE10, dmE21        : signed(12 downto 0);
   signal muldiv1In2          : signed(12 downto 0) := (others => '0'); -- gpu-poly-mul-lookahead: register
   signal muldivResult1       : signed(21 downto 0) := (others => '0'); 
   signal muldivDiffclk       : signed(21 downto 0) := (others => '0');   -- gpu-grad-dsp
   
   signal muldiv2In1          : signed(8 downto 0) := (others => '0'); -- gpu-poly-mul-lookahead: register
   signal muldiv2In2          : signed(12 downto 0) := (others => '0'); -- gpu-poly-mul-lookahead: register
   signal muldivResult2       : signed(21 downto 0) := (others => '0'); 
   
   signal coreNegativeX       : signed(12 downto 0) := (others => '0');
   signal coreNegativeY       : signed(12 downto 0) := (others => '0');
   signal mulIn1              : unsigned(19 downto 0);
   signal mulIn2              : unsigned(31 downto 0);
   signal mulProduct          : signed(32 downto 0);
   signal mulResult32clk      : unsigned(19 downto 0);
   signal mulOp1              : unsigned(19 downto 0) := (others => '0');
   signal mulOp2              : unsigned(12 downto 0) := (others => '0');
   signal lineMulStep         : integer range 0 to 9 := 0;
   signal lineNextState       : tState := PROCPIXELS;
   signal earlyRd             : std_logic := '0'; -- gpu-poly-early-read: this row's read goes before CALCLINE
   signal rdPend              : std_logic := '0'; -- gpu-poly-early-read: that read is in flight
   signal lineGradient        : unsigned(19 downto 0);
   signal gradientIndex       : integer range 0 to 9;
   signal lineCoordinate      : unsigned(31 downto 0); 

   signal work_R              : unsigned(19 downto 0);   
   signal work_G              : unsigned(19 downto 0);   
   signal work_B              : unsigned(19 downto 0);   
   signal work_U              : unsigned(19 downto 0);   
   signal work_V              : unsigned(19 downto 0); 

   signal vo_diff             : integer range 0 to 511; -- gpu-poly-lean: y1 - y0 or 0 of a sorted, uncull triangle
   signal vp_diff             : integer range 0 to 511; -- gpu-poly-lean: y1 - y0 or y2 - y0
   
   signal vo_diff_base        : signed(44 downto 0) := (others => '0');
   signal vp_diff_base        : signed(44 downto 0) := (others => '0');

   signal yCoord              : integer range -2048 to 2047; 
   signal yBound              : integer range -2048 to 2047; 
   signal xStart              : signed(44 downto 0);   -- gpu-edge-role: side view of xLong/xShort
   signal xLong, xShort       : signed(44 downto 0) := (others => '0');   -- gpu-edge-role
   signal xLongNext, xShortNext : signed(44 downto 0);   -- gpu-edge-role
   signal xShortStep          : signed(44 downto 0);   -- gpu-edge-role
   signal xShortNeg           : std_logic;   -- gpu-edge-role
   signal xLongMask, xShortMask : signed(44 downto 0);   -- gpu-edge-role
   signal xLongOne, xShortOne : signed(1 downto 0);   -- gpu-edge-role
   signal xStepStart          : signed(44 downto 0);
   signal xEnd                : signed(44 downto 0);   -- gpu-edge-role: side view of xLong/xShort
   signal xStepEnd            : signed(44 downto 0);
   -- Shared edge stepping: subtract exactly when decMode = 1.
   signal xStepSub            : std_logic;
   signal xStepMask           : signed(44 downto 0);
   signal xStepOne            : signed(1 downto 0);
   signal xStepStartNeg       : std_logic; -- gpu-div-sm: sign of the selected step
   signal xStepEndNeg         : std_logic; -- gpu-div-sm
   signal xStartMask, xEndMask : signed(44 downto 0); -- gpu-div-sm
   signal xStartOne, xEndOne  : signed(1 downto 0); -- gpu-div-sm
   signal halfDiffS           : integer range -511 to 511; -- gpu-div-sm; gpu-poly-lean
   signal xStartNext          : signed(44 downto 0);
   signal xEndNext            : signed(44 downto 0);
   -- Shared half setup: first half uses vo, second half vp.
   signal halfDiffBase        : signed(44 downto 0);
   signal halfDiff            : integer range 0 to 511; -- gpu-poly-lean
   signal halfCoord           : signed(44 downto 0);
   signal halfX               : integer range -2048 to 2047;
   signal halfStart           : signed(44 downto 0);
   signal decMode             : integer range 0 to 1;
   
   signal xPos                : signed(11 downto 0) := (others => '0'); 
   -- xPos >= drawingAreaLeft / xPos <= drawingAreaRight (gpu-area-reg)
   signal xPosInLeft          : std_logic := '1';
   signal xPosInRight         : std_logic := '1';
   signal yPos                : signed(10 downto 0) := (others => '0'); 
   signal xStop               : signed(11 downto 0) := (others => '0'); 
   signal xSize               : unsigned(10 downto 0) := (others => '0'); 

   signal firstPixel          : std_logic;   
   
   signal filterStrength      : integer range 0 to 4;
   signal filter_on           : std_logic;
   signal filter_maxU         : unsigned(7 downto 0);
   signal filter_maxV         : unsigned(7 downto 0);
   
   signal wdLfsr              : std_logic_vector(19 downto 0) := (others => '0'); -- gpu-poly-wdog: S_k after k counts
   signal wdSat               : std_logic := '0'; -- gpu-poly-wdog: the old timeout = 1048575
   
begin

   -- gpu-poly-grad-ena: the big process's write conditions for the six gradient registers, as single enables
   gradAct <= '1' when (reset = '0' and ce = '1' and gradOutValid = '1' and
                        (state = CALCCOLOR2 or state = CALCCOLOR3 or state = CALCTEXTURE2 or state = CALCTEXTURE3)) else '0';
   weR <= gradAct when gradOutIdx = 0 else '0';
   weG <= gradAct when gradOutIdx = 2 else '0';
   weB <= gradAct when gradOutIdx = 4 else '0';
   weU <= gradAct when gradOutIdx = 6 else '0';
   weV <= gradAct when gradOutIdx = 8 else '0';
   weY <= gradAct when (gradOutIdx /= 0 and gradOutIdx /= 2 and gradOutIdx /= 4 and gradOutIdx /= 6 and gradOutIdx /= 8) else '0';
   process (clk2x)
   begin
      if rising_edge(clk2x) then
         if (weR = '1') then dxR <= unsigned(gradOutQ(19 downto 0)); end if;
         if (weG = '1') then dxG <= unsigned(gradOutQ(19 downto 0)); end if;
         if (weB = '1') then dxB <= unsigned(gradOutQ(19 downto 0)); end if;
         if (weU = '1') then dxU <= unsigned(gradOutQ(19 downto 0)); end if;
         if (weV = '1') then dxV <= unsigned(gradOutQ(19 downto 0)); end if;
         if (weY = '1') then dyWdata <= unsigned(gradOutQ(19 downto 0)); end if;
      end if;
   end process;
   cse_gradDiff <= resize(muldivDiffclk, 21);   -- lab-cse gpu-grad; gpu-grad-dsp: the pair's difference, registered

   process(all)
   begin
      work_dsp_enable <= (others=>'0');
      work_dsp_load <= '0';
      for lane in 0 to 4 loop
         work_dsp_increment(lane) <= std_logic_vector(mulResult32clk);
      end loop;
      if reset='0' and ce='1' then
         case state is
            when PREPARELINE =>
               work_dsp_enable <= (others=>'1'); work_dsp_load <= '1';
            when CALCLINEADD =>
               case lineMulStep is
                  when 0 | 1 => work_dsp_enable(0) <= '1';
                  when 2 | 3 => work_dsp_enable(1) <= '1';
                  when 4 | 5 => work_dsp_enable(2) <= '1';
                  when 6 | 7 => work_dsp_enable(3) <= '1';
                  when 8 | 9 => work_dsp_enable(4) <= '1';
                  when others => null;
               end case;
            when PROCPIXELS =>
               work_dsp_increment(0) <= std_logic_vector(dxR);
               work_dsp_increment(1) <= std_logic_vector(dxG);
               work_dsp_increment(2) <= std_logic_vector(dxB);
               work_dsp_increment(3) <= std_logic_vector(dxU);
               work_dsp_increment(4) <= std_logic_vector(dxV);
               if pipeline_stall='0' and (firstPixel='0' or pipeline_busy='0') then
                  if rec_shading='1' then work_dsp_enable(2 downto 0) <= "111"; end if;
                  if rec_texture='1' then work_dsp_enable(4 downto 3) <= "11"; end if;
               end if;
            when others => null;
         end case;
      end if;
   end process;
   g_work_dsp: for lane in 0 to 4 generate
      accumulator: psx_gpu_work_dsp port map(clk=>clk2x,
         enable=>work_dsp_enable(lane),load=>work_dsp_load,initialize=>base_dsp_initialize,
         base=>work_dsp_base(lane),increment=>work_dsp_increment(lane),value=>work_dsp_q(lane));
   end generate;
   -- synthesis translate_off
   process(clk2x) begin
      if falling_edge(clk2x) and base_dsp_initialize='0' then
         assert work_R=work_expected_R and work_G=work_expected_G and work_B=work_expected_B
            and work_U=work_expected_U and work_V=work_expected_V
            report "GPU DSP work differs from original registers" severity failure;
      end if;
   end process;
   -- synthesis translate_on
   work_R <= unsigned(work_dsp_q(0));
   work_dsp_base(0) <= std_logic_vector(base_R);
   work_G <= unsigned(work_dsp_q(1));
   work_dsp_base(1) <= std_logic_vector(base_G);
   work_B <= unsigned(work_dsp_q(2));
   work_dsp_base(2) <= std_logic_vector(base_B);
   work_U <= unsigned(work_dsp_q(3));
   work_dsp_base(3) <= std_logic_vector(base_U);
   work_V <= unsigned(work_dsp_q(4));
   work_dsp_base(4) <= std_logic_vector(base_V);

   -- Explicit one-time cold initialization; a warm reset retains the old base.
   process(clk2x) begin
      if rising_edge(clk2x) then base_dsp_initialize <= '0'; end if;
   end process;
   process(all)
   begin
      base_dsp_enable <= (others=>'0');
      base_dsp_load <= '0';
      if reset='0' and ce='1' then
         case state is
            when CALCBOUNDARY2 =>
               base_dsp_enable <= (others=>'1'); base_dsp_load <= '1';
            when CALCCOLOR4 =>
               case mulStep is
                  when 1 | 4 => base_dsp_enable(0) <= '1';
                  when 2 | 5 => base_dsp_enable(1) <= '1';
                  when 3 | 6 => base_dsp_enable(2) <= '1';
                  when others => null;
               end case;
            when CALCTEXTURE4 =>
               case mulStep is
                  when 1 | 3 => base_dsp_enable(3) <= '1';
                  when 2 | 4 => base_dsp_enable(4) <= '1';
                  when others => null;
               end case;
            when others => null;
         end case;
      end if;
   end process;
   g_base_dsp : for lane in 0 to 4 generate
      accumulator : psx_gpu_base_dsp port map (
         clk=>clk2x, enable=>base_dsp_enable(lane), load=>base_dsp_load,
         initialize=>base_dsp_initialize, vertex=>base_dsp_vertex(lane),
         increment=>std_logic_vector(mulResult32clk), value=>base_dsp_q(lane));
   end generate;
   -- synthesis translate_off
   process(clk2x) begin
      if falling_edge(clk2x) and base_dsp_initialize='0' then
         assert base_R=base_expected_R and base_G=base_expected_G and base_B=base_expected_B
            and base_U=base_expected_U and base_V=base_expected_V
            report "GPU DSP base differs from original registers" severity failure;
      end if;
   end process;
   -- synthesis translate_on
   base_R <= unsigned(base_dsp_q(0));
   base_dsp_vertex(0) <= std_logic_vector(vt(coreVertex).r);
   base_G <= unsigned(base_dsp_q(1));
   base_dsp_vertex(1) <= std_logic_vector(vt(coreVertex).g);
   base_B <= unsigned(base_dsp_q(2));
   base_dsp_vertex(2) <= std_logic_vector(vt(coreVertex).b);
   base_U <= unsigned(base_dsp_q(3));
   base_dsp_vertex(3) <= std_logic_vector(vt(coreVertex).u);
   base_V <= unsigned(base_dsp_q(4));
   base_dsp_vertex(4) <= std_logic_vector(vt(coreVertex).v);

   posQ <= posTexQ(23 downto 0);
   colQ <= colTexQ(23 downto 0);
   texQ <= colTexQ(31 downto 24) & posTexQ(31 downto 24);

   vertexWrite <= std_logic_vector(to_unsigned(rec_index, 2));
   vertexRead <= std_logic_vector(to_unsigned(ramRa, 2));
   vertexWritePos <= '1' when ce = '1' and reset = '0' and fifo_Valid = '1' and state = REQUESTPOS else '0';
   vertexWriteCol <= '1' when ce = '1' and reset = '0' and fifo_Valid = '1' and state = REQUESTCOLOR else '0';
   vertexWriteUV  <= '1' when ce = '1' and reset = '0' and fifo_Valid = '1' and state = REQUESTTEXTURE else '0';

   process (drawingOffsetX, drawingOffsetY, fifo_data)
      variable xrec12, yrec12 : signed(11 downto 0);
      variable posX, posY : std_logic_vector(11 downto 0);
   begin
      if (drawingOffsetX < 0) then
         xrec12                    := resize(drawingOffsetX, 12) + signed('0' & fifo_data(10 downto  0));
         posX := std_logic_vector(to_signed(to_integer(xrec12(10 downto 0)), 12));
      else
         posX := std_logic_vector(to_signed(to_integer(resize(signed(fifo_data(10 downto  0)),12) + resize(drawingOffsetX, 12)), 12));
      end if;

      if (drawingOffsetY < 0) then
         yrec12                    := resize(drawingOffsetY, 12) + signed('0' & fifo_data(26 downto 16));    
         posY := std_logic_vector(to_signed(to_integer(yrec12(10 downto 0)), 12));
      else
         posY := std_logic_vector(to_signed(to_integer(resize(signed(fifo_data(26 downto 16)),12) + resize(drawingOffsetY, 12)), 12));
      end if;
      positionInput <= posY & posX;
   end process;

   positionRam : altsyncram
      generic map (
         operation_mode => "DUAL_PORT", intended_device_family => "Cyclone V", ram_block_type => "M10K",
         width_a => 32, widthad_a => 2, numwords_a => 4, width_byteena_a => 4, byte_size => 8,
         width_b => 32, widthad_b => 2, numwords_b => 4, address_reg_b => "CLOCK0", rdcontrol_reg_b => "CLOCK0",
         outdata_reg_b => "UNREGISTERED", read_during_write_mode_mixed_ports => "OLD_DATA",
         power_up_uninitialized => "FALSE"
      )
      port map (
         clock0 => clk2x, address_a => vertexWrite, wren_a => vertexWritePos or vertexWriteUV,
         data_a => fifo_data(7 downto 0) & positionInput,
         byteena_a => vertexWriteUV & vertexWritePos & vertexWritePos & vertexWritePos,
         address_b => vertexRead, rden_b => ce, q_b => posTexQ
      );

   colourRam : altsyncram
      generic map (
         operation_mode => "DUAL_PORT", intended_device_family => "Cyclone V", ram_block_type => "M10K",
         width_a => 32, widthad_a => 2, numwords_a => 4, width_byteena_a => 4, byte_size => 8,
         width_b => 32, widthad_b => 2, numwords_b => 4, address_reg_b => "CLOCK0", rdcontrol_reg_b => "CLOCK0",
         outdata_reg_b => "UNREGISTERED", read_during_write_mode_mixed_ports => "OLD_DATA",
         power_up_uninitialized => "FALSE"
      )
      port map (
         clock0 => clk2x, address_a => vertexWrite, wren_a => vertexWriteCol or vertexWriteUV,
         data_a => fifo_data(15 downto 8) & fifo_data(23 downto 0),
         byteena_a => vertexWriteUV & vertexWriteCol & vertexWriteCol & vertexWriteCol,
         address_b => vertexRead, rden_b => ce, q_b => colTexQ
      );

   process (clk2x)
   begin
      if rising_edge(clk2x) then
         if (ce = '1') then
            ramRaIndex <= ramRa;
         end if;
      end if;
   end process;

   -- gpu-poly-lean: the slots ISSUE_READ1..3 read
   triIdx(0) <= 2 when loadSecond = '1' else 0;
   triIdx(1) <= 1;
   triIdx(2) <= 3 when loadSecond = '1' else 2;
   -- Vertex order: first triangle 0,1,2; second triangle of a quad 2,1,3.
   process (state, loadSecond, ramRaIndex, rec_quad, quadFirst, sortIdx)
   begin
      ramRa <= ramRaIndex;
      if (state = ISSUE) then
         if (rec_quad = '1' and quadFirst = '0') then ramRa <= 2; else ramRa <= 0; end if;
      elsif (state = ISSUE_READ1) then
         ramRa <= 1;
      elsif (state = ISSUE_READ2) then
         if (loadSecond = '1') then ramRa <= 3; else ramRa <= 2; end if;
      elsif (state = SORT_ADDR) then
         ramRa <= sortIdx(0);
      elsif (state = SORT_READ1) then
         ramRa <= sortIdx(1);
      elsif (state = SORT_READ2) then
         ramRa <= sortIdx(2);
      end if;
   end process;

   readVertex.x <= to_integer(signed(posQ(11 downto 0)));
   readVertex.y <= to_integer(signed(posQ(23 downto 12)));
   readVertex.r <= unsigned(flatColor( 7 downto  0)) when (rec_shading = '0' or ramRaIndex = 0) else unsigned(colQ( 7 downto  0));
   readVertex.g <= unsigned(flatColor(15 downto  8)) when (rec_shading = '0' or ramRaIndex = 0) else unsigned(colQ(15 downto  8));
   readVertex.b <= unsigned(flatColor(23 downto 16)) when (rec_shading = '0' or ramRaIndex = 0) else unsigned(colQ(23 downto 16));
   readVertex.u <= unsigned(texQ( 7 downto 0));
   readVertex.v <= unsigned(texQ(15 downto 8));


   -- lab-room-poly: the steps read from the held lane quotients (no copies).
   baseCoord    <= baseCoordX & x"FFFFF800";
   baseStep     <= div1.quotient;
   boundCoordUs <= div2.quotient;   -- lab-room-polyflat: no zero flags
   boundCoordLs <= div3.quotient;
   -- gpu-div-sm: the steps are sign | magnitude; the magnitude goes to the adders, the sign joins their mask
   xStepStart   <= ('0' & baseStep(43 downto 0)) when rightFacing = 1 else ('0' & boundCoordUs(43 downto 0)) when secondhalf = '1' else ('0' & boundCoordLs(43 downto 0));
   xStepEnd     <= ('0' & baseStep(43 downto 0)) when rightFacing = 0 else ('0' & boundCoordUs(43 downto 0)) when secondhalf = '1' else ('0' & boundCoordLs(43 downto 0));
   xStepStartNeg <= baseStep(44) when rightFacing = 1 else boundCoordUs(44) when secondhalf = '1' else boundCoordLs(44);
   xStepEndNeg   <= baseStep(44) when rightFacing = 0 else boundCoordUs(44) when secondhalf = '1' else boundCoordLs(44);

   xStepSub   <= '1' when decMode = 1 else '0';
   xStepMask  <= (others => xStepSub);
   xStepOne   <= '0' & xStepSub;
   xStartMask <= (others => xStepSub xor xStepStartNeg); xStartOne <= '0' & (xStepSub xor xStepStartNeg); -- gpu-div-sm
   xEndMask   <= (others => xStepSub xor xStepEndNeg);   xEndOne   <= '0' & (xStepSub xor xStepEndNeg); -- gpu-div-sm
   -- gpu-edge-role: the long edge steps by baseStep, the short edge by Us/Ls; no side swap on the adders
   xShortStep <= ('0' & boundCoordUs(43 downto 0)) when secondhalf = '1' else ('0' & boundCoordLs(43 downto 0));
   xShortNeg  <= boundCoordUs(44) when secondhalf = '1' else boundCoordLs(44);
   xLongMask  <= (others => xStepSub xor baseStep(44)); xLongOne  <= '0' & (xStepSub xor baseStep(44));
   xShortMask <= (others => xStepSub xor xShortNeg);    xShortOne <= '0' & (xStepSub xor xShortNeg);
   xLongNext  <= xLong  + (('0' & baseStep(43 downto 0)) xor xLongMask) + xLongOne;
   xShortNext <= xShort + (xShortStep xor xShortMask) + xShortOne;
   xStart     <= xLong when rightFacing = 1 else xShort;   -- gpu-edge-role: readers use bits 43:32 only
   xEnd       <= xShort when rightFacing = 1 else xLong;
   halfDiff     <= vo_diff when firsthalf = '1' else vp_diff;
   halfDiffS    <= -halfDiff when baseStep(44) = '1' else halfDiff; -- gpu-div-sm
   -- Product and sum registered two clocks ahead of PREPAREHALF (gpu-half-pipe).
   process (clk2x)
   begin
      if rising_edge(clk2x) then
         halfDiffBase <= resize(halfDiffS * signed('0' & baseStep(41 downto 0)), 45); -- gpu-div-sm: the sign on halfDiff; gpu-poly-lean: |baseStep| < 2^42
         halfCoord    <= baseCoord + halfDiffBase;
      end if;
   end process;
   halfX        <= vt(vo).x when firsthalf = '1' else vt(1 + vp).x;
   halfStart    <= (to_signed(halfX, 13) & x"00000000") + x"100000000" - 2048;
 
   recipStart   <= recipStartReg;
   recipDivisor <= resize(to_signed(denom, 25), 21) when recipStartReg = '1' else (others => '0');

   -- synthesis translate_off
   assert REPRODUCIBLEGPUTIMING = '0'
      report "Pruned polygon timing requires REPRODUCIBLEGPUTIMING off" severity failure;
   -- synthesis translate_on

   requestFifo <= '1' when (state = REQUESTCOLOR or state = REQUESTPOS or state = REQUESTTEXTURE) else '0';
   
   requestVRAMEnable <= '1'                        when (state = REQUESTLINE and requestVRAMIdle = '1' and pipeline_stall = '0') else '0';
   requestVRAMXPos   <= unsigned(xPos(9 downto 0)) when (state = REQUESTLINE and pipeline_stall = '0') else (others => '0'); -- gpu-req-hoist: idle applied in gpu.vhd
   requestVRAMYPos   <= unsigned(yPos(8 downto 0)) when (state = REQUESTLINE and pipeline_stall = '0') else (others => '0'); -- gpu-req-hoist: idle applied in gpu.vhd
   requestVRAMSize   <= xSize                      when (state = REQUESTLINE and pipeline_stall = '0') else (others => '0'); -- gpu-req-hoist: idle applied in gpu.vhd
   requestVRAMRaw    <= '1'                        when (state = REQUESTLINE and pipeline_stall = '0') else '0'; -- gpu-req-hoist: the request without the idle input
   
   vramLineEna  <= '1' when (state = PROCPIXELS) else '0';
   vramLineAddr <= unsigned(xPos(9 downto 0)) when (state = PROCPIXELS) else (others => '0');
   
   
   
   
   imul9s1 : entity work.mul9s
   port map 
   (
      mul1     => muldiv1In1,
      mul2     => muldiv1In2,
      result   => muldivResult1
   );
   
   imul9s2 : entity work.mul9s
   port map 
   (
      mul1     => muldiv2In1,
      mul2     => muldiv2In2,
      result   => muldivResult2
   );
     
   -- gpu-poly-mul-lookahead: dm* below are evaluated for the next enabled clock (laStep, not mulStep)
   laFirst <= '1' when (state = CALCCOLOR1 or state = CALCTEXTURE1) else '0';
   laStep  <= 0 when laFirst = '1' else (mulStep + 1) mod 8;
   dmTex  <= '1' when ((state = CALCTEXTURE1 or state = CALCTEXTURE2) and laStep < 4) else '0';
   dmEven <= '1' when (laStep = 0 or laStep = 2 or laStep = 4) else '0';
   dmV0 <= vt(0).u when (dmTex = '1' and laStep < 2) else
            vt(0).v when dmTex = '1' else
            vt(0).r when laStep < 2 else
            vt(0).g when laStep < 4 else
            vt(0).b;
   dmV1 <= vt(1).u when (dmTex = '1' and laStep < 2) else
            vt(1).v when dmTex = '1' else
            vt(1).r when laStep < 2 else
            vt(1).g when laStep < 4 else
            vt(1).b;
   dmV2 <= vt(2).u when (dmTex = '1' and laStep < 2) else
            vt(2).v when dmTex = '1' else
            vt(2).r when laStep < 2 else
            vt(2).g when laStep < 4 else
            vt(2).b;
   dmD10 <= ('0' & signed(dmV1)) - ('0' & signed(dmV0));
   dmD21 <= ('0' & signed(dmV2)) - ('0' & signed(dmV1));
   laIn11 <= dmD10 when dmEven = '1' else dmD21;
   dmP0 <= to_signed(vt(0).y, 13) when dmEven = '1' else to_signed(vt(0).x, 13);
   dmP1 <= to_signed(vt(1).y, 13) when dmEven = '1' else to_signed(vt(1).x, 13);
   dmP2 <= to_signed(vt(2).y, 13) when dmEven = '1' else to_signed(vt(2).x, 13);
   dmE10 <= dmP1 - dmP0;
   dmE21 <= dmP2 - dmP1;
                 
   laIn12 <= dmE21 when dmEven = '1' else dmE10;
   
   laIn21 <= dmD21 when dmEven = '1' else dmD10;
                 
   laIn22 <= dmE10 when dmEven = '1' else dmE21;
   process (clk2x) -- gpu-poly-mul-lookahead: operand registers in front of the mul9s pair
   begin
      if rising_edge(clk2x) then
         if (ce = '1') then -- gpu-poly-mul-lookahead: hold with state and mulStep
            muldiv1In1 <= laIn11;
            muldiv1In2 <= laIn12;
            muldiv2In1 <= laIn21;
            muldiv2In2 <= laIn22;
         end if;
      end if;
   end process;
   
   -- mulIn2 is always a sign-extended 13-bit value (gpu-mul-narrow).
   -- Product of the registered operands (gpu-mul-retime).
   mulProduct     <= signed(mulOp1) * signed(mulOp2);
   mulResult32clk <= unsigned(mulProduct(19 downto 0));
   -- synthesis translate_off
   process (mulIn2)
   begin
      assert mulIn2(31 downto 12) = (31 downto 12 => mulIn2(12)) or Is_X(std_logic_vector(mulIn2))
         report "gpu-mul-narrow: multiplier operand exceeds 13 bits" severity failure;
   end process;
   -- synthesis translate_on
   
   gradientIndex <= lineMulStep when state = CALCLINE else
                    6 when (state = CALCTEXTURE4 and mulStep = 0) else
                    8 when (state = CALCTEXTURE4 and mulStep = 1) else
                    7 when (state = CALCTEXTURE4 and mulStep = 2) else
                    9 when (state = CALCTEXTURE4 and mulStep = 3) else
                    0 when (mulStep = 0) else
                    2 when (mulStep = 1) else
                    4 when (mulStep = 2) else
                    1 when (mulStep = 3) else
                    3 when (mulStep = 4) else
                    5;
   lineGradient <= dxR when gradientIndex=0 else dyRead when gradientIndex=1 else
                   dxG when gradientIndex=2 else dyRead when gradientIndex=3 else
                   dxB when gradientIndex=4 else dyRead when gradientIndex=5 else
                   dxU when gradientIndex=6 else dyRead when gradientIndex=7 else
                   dxV when gradientIndex=8 else dyRead;

   -- gpu-dy-ram: read at gradientIndex/2 on the falling edge, write a cycle
   -- after the state machine names the entry
   process (clk2x)
   begin
      if falling_edge(clk2x) then
         dyRead <= dyRam(gradientIndex / 2);
      end if;
   end process;
   process (clk2x)
   begin
      if rising_edge(clk2x) then
         if (dyWe = '1') then
            dyRam(dyWaddr) <= dyWdata;
         end if;
      end if;
   end process;
   lineCoordinate <= unsigned(to_signed(yCoord,32)) when lineMulStep mod 2=1 else
                     (others=>'0') when xStart(43 downto 32)<0 else
                     unsigned(resize(xStart(43 downto 32),32));

   mulIn1 <= lineGradient;

   mulIn2 <= lineCoordinate when state=CALCLINE else
             unsigned(resize(coreNegativeX, 32)) when (state = CALCTEXTURE4 and mulStep = 0) else
             unsigned(resize(coreNegativeX, 32)) when (state = CALCTEXTURE4 and mulStep = 1) else
             unsigned(resize(coreNegativeY, 32)) when (state = CALCTEXTURE4 and mulStep = 2) else
             unsigned(resize(coreNegativeY, 32)) when (state = CALCTEXTURE4 and mulStep = 3) else
             unsigned(resize(coreNegativeX, 32)) when (mulStep = 0) else 
             unsigned(resize(coreNegativeX, 32)) when (mulStep = 1) else 
             unsigned(resize(coreNegativeX, 32)) when (mulStep = 2) else 
             unsigned(resize(coreNegativeY, 32)) when (mulStep = 3) else 
             unsigned(resize(coreNegativeY, 32)) when (mulStep = 4) else 
             unsigned(resize(coreNegativeY, 32));
   
   process (clk2x)
      variable cull     : std_logic;    

      variable dx1      : signed(44 downto 0);
      variable dx2      : signed(44 downto 0);
      variable dx3      : signed(44 downto 0);
      variable dy1      : signed(12 downto 0);
      variable dy2      : signed(12 downto 0);
      variable dy3      : signed(12 downto 0);
      variable calc1    : signed(44 downto 0);
      variable calc2    : signed(44 downto 0);
      variable calc3    : signed(44 downto 0);
      variable calc4    : signed(44 downto 0);
      variable stop     : std_logic;
      variable skip     : std_logic; 
      variable uFilter  : unsigned(10 downto 0);
      variable vFilter  : unsigned(10 downto 0);
   begin
      if rising_edge(clk2x) then
         
         filterStrength <= to_integer(unsigned(textureFilterStrength)) + 1;
         
         -- must be done here, so it also is effected when ce is off = paused
         if (state = READWAIT) then
            if (requestVRAMDone = '1') then
               state <= PROCPIXELS;
            end if;
         end if;
         if (rdPend = '1' and requestVRAMDone = '1') then rdPend <= '0'; end if; -- gpu-poly-early-read: outside ce, as READWAIT
         
         if (reset = '1') then
         
            state <= IDLE;
            dreqHold <= '0';
         
         elsif (ce = '1') then
         
            done                 <= '0';
            CmdDone              <= '0';

            if (state = IDLE or (rec_quad = '0' and state = PROCPIXELS) or
                (rec_quad = '1' and state = ISSUE and nextQuad = '1')) then
               dreqHold <= '0';
            end if;

            drawModeNew          <= '0';
            
            textPalNew           <= '0';
            textPalX             <= (others => '0');
            textPalY             <= (others => '0');
            
            pipeline_new         <= '0';
            pipeline_texture     <= '0';
            pipeline_transparent <= '0';
            pipeline_rawTexture  <= '0';
            pipeline_dithering   <= '0';
            pipeline_x           <= (others => '0');
            pipeline_y           <= (others => '0');
            pipeline_cr          <= (others => '0');
            pipeline_cg          <= (others => '0');
            pipeline_cb          <= (others => '0');
            pipeline_u           <= (others => '0');
            pipeline_v           <= (others => '0');  
            pipeline_filter      <= '0';       
            pipeline_u11         <= (others => '0');
            pipeline_v11         <= (others => '0');            
            pipeline_uAcc        <= (others => '0');
            pipeline_vAcc        <= (others => '0');
            
            div1.start           <= '0';
            div2.start           <= '0';
            div3.start           <= '0';
            div4.start           <= '0';
            div5.start           <= '0';
            div6.start           <= '0';
            recipStartReg        <= '0';
            gradValid            <= '0';
            dyWe                 <= '0';

            -- gpu-recip: gradients from the shared unit, in index order
            -- (0 dxR, 1 dyR, 2 dxG, 3 dyG, 4 dxB, 5 dyB, 6 dxU, 7 dyU, 8 dxV, 9 dyV)
            if (gradOutValid = '1' and (state = CALCCOLOR2 or state = CALCCOLOR3 or state = CALCTEXTURE2 or state = CALCTEXTURE3)) then
               case (to_integer(gradOutIdx)) is
                  when 0 => null;
                  when 2 => null;
                  when 4 => null;
                  when 6 =>
                     if (unsigned(gradOutQ) = 4096) then dxU_4096 <= '1'; else dxU_4096 <= '0'; end if;
                  when 8 =>
                     if (gradOutQ = 0) then dxV_zero <= '1'; else dxV_zero <= '0'; end if;
                  when others =>
                     dyWe <= '1'; dyWaddr <= to_integer(gradOutIdx) / 2;
               end case;
               if (gradOutIdx = 7) then
                  if (gradOutQ = 0) then dyU_zero <= '1'; else dyU_zero <= '0'; end if;
               end if;
               if (gradOutIdx = 9) then
                  if (unsigned(gradOutQ) = 4096) then dyV_4096 <= '1'; else dyV_4096 <= '0'; end if;
               end if;
            end if;

            if (state /= CALCCOLOR2 and state /= CALCTEXTURE2) then
               div1.dividend        <= (others => '0');
               div2.dividend        <= (others => '0');
               div3.dividend        <= (others => '0');
               div4.dividend        <= (others => '0');
               div5.dividend        <= (others => '0');
               div6.dividend        <= (others => '0');
            end if;
            
            div1.divisor         <= (others => '0');
            div2.divisor         <= (others => '0');
            div3.divisor         <= (others => '0');
            div4.divisor         <= (others => '0');
            div5.divisor         <= (others => '0');
            div6.divisor         <= (others => '0');
            

            
            error <= '0';
            if (state = IDLE) then -- gpu-poly-wdog
               wdLfsr <= (others => '0'); wdSat <= '0';
            elsif (wdSat = '0') then
               wdLfsr <= wdLfsr(18 downto 0) & (wdLfsr(19) xnor wdLfsr(16));
               if (wdLfsr = x"80000") then wdSat <= '1'; end if;
            else
               error <= '1';
               state <= IDLE;
               done  <= '1';
            end if;
         
            case (state) is
            
               when IDLE =>


                  firstPixel   <= '1';
                  filter_maxU  <= x"00";
                  filter_maxV  <= x"00";
                  if (proc_idle = '1' and fifo_Valid = '1' and fifo_data(31 downto 29) = "001") then
                     state             <= REQUESTPOS;
                     dreqHold          <= '1';
                     rec_index         <= 0;
                     rec_shading       <= fifo_data(28);
                     rec_quad          <= fifo_data(27);
                     quadFirst         <= fifo_data(27);
                     rec_texture       <= fifo_data(26);
                     rec_transparency  <= fifo_data(25);
                     rec_rawTexture    <= fifo_data(24);
                     rec_dithering     <= fifo_data(28) or (fifo_data(26) and (not fifo_data(24)));
                     flatColor <= fifo_data(23 downto 0);
                  end if;
                              
               when REQUESTCOLOR =>

                  if (fifo_Valid = '1') then
                     state             <= REQUESTPOS;
                  end if;   
                  
               when REQUESTPOS =>

                  if (fifo_Valid = '1') then
                     
                     if (rec_texture = '1') then
                        state    <= REQUESTTEXTURE;  
                     elsif ((rec_quad = '1' and rec_index = 3) or (rec_quad = '0' and rec_index = 2)) then
                        state    <= ISSUE; 
                        CmdDone  <= '1';                        
                     else
                        rec_index <= rec_index +1;
                        if (rec_shading = '1') then
                           state  <= REQUESTCOLOR;
                        else
                           state  <= REQUESTPOS;
                        end if;
                     end if;
                  end if;
                  
               when REQUESTTEXTURE =>

                  if (fifo_Valid = '1') then
                     if (rec_index = 0) then
                        rec_textPalX  <= unsigned(fifo_data(21 downto 16)) & "0000";
                        rec_textPalY  <= unsigned(fifo_data(30 downto 22));
                     end if;
                     if (rec_index = 1) then
                        drawModeRec   <= unsigned(fifo_data(27 downto 16));
                        drawModeNew   <= '1';
                     end if;
                     if (rec_index = 2) then
                        textPalX    <= rec_textPalX;
                        textPalY    <= rec_textPalY;
                        textPalNew  <= '1';
                     end if;
                     
                     if ((rec_quad = '1' and rec_index = 3) or (rec_quad = '0' and rec_index = 2)) then
                        state    <= ISSUE;  
                        CmdDone  <= '1'; 
                     else
                        rec_index <= rec_index +1;
                        if (rec_shading = '1') then
                           state  <= REQUESTCOLOR;
                        else
                           state  <= REQUESTPOS;
                        end if;
                     end if;
                  end if;
            
               when ISSUE_READ1 =>
                  vt(0) <= readVertex;
                  state <= ISSUE_READ2;

               when ISSUE_READ2 =>
                  vt(1) <= readVertex;
                  state <= ISSUE_READ3;

               when ISSUE_READ3 =>
                  vt(2) <= readVertex;
                  state <= SORTVERTICES;

               when ISSUE =>
                  nextQuad <= '0';
                  state <= ISSUE_READ1;
                  if (rec_quad = '0' or quadFirst = '1') then
                     loadSecond <= '0';
                     quadFirst <= '0';
                     if (rec_quad = '1') then
                        nextQuad <= '1';
                     end if;
                  else
                     loadSecond <= '1';
                  end if;
                  if (drawingAreaLeft > drawingAreaRight or drawingAreaTop > drawingAreaBottom) then
                     if (REPRODUCIBLEGPUTIMING = '1') then
                        state <= WAITIMING;
                     else
                        state <= IDLE;
                        done  <= '1';
                     end if;
                  end if; 

               when SORTVERTICES =>
                  state     <= SORT_ADDR;
                  firsthalf <= '1';
                  sortIdx   <= triIdx;   -- 0 1 2 requires no resorting
                  if (vt(0).y <= vt(2).y and vt(2).y <= vt(1).y) then -- 0 2 1
                     sortIdx(0) <= triIdx(0);
                     sortIdx(1) <= triIdx(2);
                     sortIdx(2) <= triIdx(1);
                  elsif (vt(1).y <= vt(0).y and vt(0).y <= vt(2).y) then -- 1 0 2
                     sortIdx(0) <= triIdx(1);
                     sortIdx(1) <= triIdx(0);
                     sortIdx(2) <= triIdx(2);
                  elsif (vt(1).y <= vt(2).y and vt(2).y <= vt(0).y) then -- 1 2 0
                     sortIdx(0) <= triIdx(1);
                     sortIdx(1) <= triIdx(2);
                     sortIdx(2) <= triIdx(0);
                  elsif (vt(2).y <= vt(0).y and vt(0).y <= vt(1).y) then -- 2 0 1
                     sortIdx(0) <= triIdx(2);
                     sortIdx(1) <= triIdx(0);
                     sortIdx(2) <= triIdx(1);
                  elsif (vt(2).y <= vt(1).y and vt(1).y <= vt(0).y) then -- 2 1 0
                     sortIdx(0) <= triIdx(2);
                     sortIdx(1) <= triIdx(1);
                     sortIdx(2) <= triIdx(0);
                  end if; -- 0 1 2 requires no resorting
                  
                  if (vt(0).u >= vt(1).u and vt(0).u >= vt(2).u) then 
                     filter_maxU <= vt(0).u; 
                  elsif (vt(1).u >= vt(0).u and vt(1).u >= vt(2).u) then 
                     filter_maxU <= vt(1).u; 
                  else
                     filter_maxU <= vt(2).u; 
                  end if;
                  
                  if (vt(0).v >= vt(1).v and vt(0).v >= vt(2).v) then 
                     filter_maxV <= vt(0).v; 
                  elsif (vt(1).v >= vt(0).v and vt(1).v >= vt(2).v) then 
                     filter_maxV <= vt(1).v; 
                  else
                     filter_maxV <= vt(2).v; 
                  end if;
               
               when SORT_ADDR =>
                  state <= SORT_READ1;

               when SORT_READ1 =>
                  vt(0) <= readVertex;
                  state <= SORT_READ2;

               when SORT_READ2 =>
                  vt(1) <= readVertex;
                  state <= SORT_READ3;

               when SORT_READ3 =>
                  vt(2) <= readVertex;
                  state <= CALCBOUNDARY1;

               when CALCBOUNDARY1 =>
                  state <= CALCBOUNDARY2;
                  

                  
                  coreVertex <= 0;
                  vo         <= 0;
                  vp         <= 0;
                  if (vt(1).x <= vt(0).x) then
                     coreVertex <= 1;
                     vo         <= 1;
                     if(vt(2).x <= vt(1).x) then
                        coreVertex <= 2;
                        vp         <= 1;
                     end if;
                  elsif (vt(2).x < vt(0).x) then
                     coreVertex <= 2;
                     vo         <= 1;
                     vp         <= 1;
                  end if;
                  
                  denom <= ((vt(1).x - vt(0).x) * (vt(2).y - vt(1).y)) - ((vt(2).x - vt(1).x) * (vt(1).y - vt(0).y));
                  
                  baseCoordX <= to_signed(vt(0).x, 13);
                  
                  dy1 := (to_signed(vt(2).y, 13) - to_signed(vt(0).y, 13));
                  dx1 := (to_signed(vt(2).x, 13) - to_signed(vt(0).x, 13)) & x"00000000";
                  dx1 := slopeDividend(dx1, dy1);
                  div1.start     <= '1';
                  div1.dividend  <= dx1;
                  div1.divisor   <= x"000" & dy1;
                  
                  dy2 := (to_signed(vt(1).y, 13) - to_signed(vt(0).y, 13));
                  dx2 := (to_signed(vt(1).x, 13) - to_signed(vt(0).x, 13)) & x"00000000";
                  dx2 := slopeDividend(dx2, dy2);
                  div2.start     <= '1';
                  div2.dividend  <= dx2;
                  div2.divisor   <= x"000" & dy2;
                  
                  dy3 := (to_signed(vt(2).y, 13) - to_signed(vt(1).y, 13));
                  dx3 := (to_signed(vt(2).x, 13) - to_signed(vt(1).x, 13)) & x"00000000";
                  dx3 := slopeDividend(dx3, dy3);
                  div3.start     <= '1';
                  div3.dividend  <= dx3;
                  div3.divisor   <= x"000" & dy3;
                  recipStartReg  <= '1';
                  
                  -- culling of large polygons
                  cull := '0';
                  if (vt(0).y = vt(2).y)                 then cull := '1'; end if;
                  if (abs(vt(2).x - vt(0).x) >= 16#400#) then cull := '1'; end if;
                  if (abs(vt(2).x - vt(1).x) >= 16#400#) then cull := '1'; end if;
                  if (abs(vt(1).x - vt(0).x) >= 16#400#) then cull := '1'; end if;
                  if (abs(vt(2).y - vt(0).y) >= 16#200#) then cull := '1'; end if;
                  
                  if (cull = '1') then
                     div1.start <= '0';
                     div2.start <= '0';
                     div3.start <= '0';
                     recipStartReg <= '0';
                     if (nextQuad = '1') then 
                        state <= ISSUE;
                     else
                        if (REPRODUCIBLEGPUTIMING = '1') then
                           state <= WAITIMING;
                        else
                           state <= IDLE;
                           done  <= '1';
                        end if;
                     end if;
                  end if;
                  
               
               when CALCBOUNDARY2 =>
                  coreNegativeX <= -to_signed(vt(coreVertex).x, 13);
                  coreNegativeY <= -to_signed(vt(coreVertex).y, 13);
                  
                  rightFacing <= 0;
                  if (vt(1).y = vt(0).y) then
                     if (vt(1).x > vt(0).x) then rightFacing <= 1; end if;
                  else
                     if (((div2.quotient(44) = '0' or div2.quotient(43 downto 0) = 0) and div1.quotient(44) = '1' and div1.quotient(43 downto 0) /= 0) or (div2.quotient(44) = '0' and (div1.quotient(44) = '0' or div1.quotient(43 downto 0) = 0) and unsigned(div2.quotient(43 downto 0)) > unsigned(div1.quotient(43 downto 0))) or (div2.quotient(44) = '1' and div1.quotient(44) = '1' and unsigned(div2.quotient(43 downto 0)) < unsigned(div1.quotient(43 downto 0)))) then rightFacing <= 1; end if; -- gpu-div-sm: sign-magnitude div2 > div1
                  end if;
                  
                  if (vt(2).y = vt(1).y) then
                  else
                  end if;
                  
                  vo_diff <= vt(vo).y - vt(0).y;
                  vp_diff <= vt(1 + vp).y - vt(0).y;
                  
                  
                  
                  -- synthesis translate_off
                  base_expected_R <= vt(coreVertex).r & x"800";
                  -- synthesis translate_on

                  
                  -- synthesis translate_off
                  base_expected_G <= vt(coreVertex).g & x"800";
                  -- synthesis translate_on

                  
                  -- synthesis translate_off
                  base_expected_B <= vt(coreVertex).b & x"800";
                  -- synthesis translate_on

                  
                  -- synthesis translate_off
                  base_expected_U <= vt(coreVertex).u & x"800";
                  -- synthesis translate_on

                  
                  -- synthesis translate_off
                  base_expected_V <= vt(coreVertex).v & x"800";
                  -- synthesis translate_on

                  
                  
                  if (div1.done = '1') then
                     if (denom = 0) then
                        if (nextQuad = '1') then 
                           state <= ISSUE;
                        else
                           if (REPRODUCIBLEGPUTIMING = '1') then
                              state <= WAITIMING;
                           else
                              state <= IDLE;
                              done  <= '1';
                           end if;
                        end if;
                     elsif (rec_shading = '1') then
                        state <= CALCCOLOR1;
                     elsif (rec_texture = '1') then
                        state <= CALCTEXTURE1;
                     else
                        state <= PREPAREHALFWAIT;
                     end if;
                  end if;
               
               when CALCCOLOR1 =>
                  mulStep <= 0;
                  state   <= CALCCOLOR2;
               
               when CALCCOLOR2 =>
                  mulStep <= mulStep + 1;
                  case (mulStep) is
                     when 0 => muldivDiffclk <= muldivResult1 - muldivResult2;
                     when 1 => muldivDiffclk <= muldivResult1 - muldivResult2; gradValid <= '1'; gradN <= cse_gradDiff; gradIdx <= to_unsigned(0, 4);
                     when 2 => muldivDiffclk <= muldivResult1 - muldivResult2; gradValid <= '1'; gradN <= cse_gradDiff; gradIdx <= to_unsigned(1, 4);  
                     when 3 => muldivDiffclk <= muldivResult1 - muldivResult2; gradValid <= '1'; gradN <= cse_gradDiff; gradIdx <= to_unsigned(2, 4);
                     when 4 => muldivDiffclk <= muldivResult1 - muldivResult2; gradValid <= '1'; gradN <= cse_gradDiff; gradIdx <= to_unsigned(3, 4);
                     when 5 => muldivDiffclk <= muldivResult1 - muldivResult2; gradValid <= '1'; gradN <= cse_gradDiff; gradIdx <= to_unsigned(4, 4);
                     when 6 =>                                                             
                        gradValid <= '1'; gradN <= cse_gradDiff; gradIdx <= to_unsigned(5, 4);
                        state  <= CALCCOLOR3;
                     when others => null;
                  end case;
               
               when CALCCOLOR3 =>
                  mulStep <= 0;
                  if (gradOutValid = '1' and gradOutIdx = 5) then
                     state <= CALCCOLOR4;
                  end if;
                  
               when CALCCOLOR4 =>
                  mulStep <= mulStep + 1;
                  case (mulStep) is
                     when 0 => mulOp1 <= mulIn1; mulOp2 <= mulIn2(12 downto 0);
                     when 1 => mulOp1 <= mulIn1; mulOp2 <= mulIn2(12 downto 0); 
                  -- synthesis translate_off
                  base_expected_R <= base_expected_R + mulResult32clk;
                  -- synthesis translate_on

                     when 2 => mulOp1 <= mulIn1; mulOp2 <= mulIn2(12 downto 0); 
                  -- synthesis translate_off
                  base_expected_G <= base_expected_G + mulResult32clk;
                  -- synthesis translate_on
   
                     when 3 => mulOp1 <= mulIn1; mulOp2 <= mulIn2(12 downto 0); 
                  -- synthesis translate_off
                  base_expected_B <= base_expected_B + mulResult32clk;
                  -- synthesis translate_on

                     when 4 => mulOp1 <= mulIn1; mulOp2 <= mulIn2(12 downto 0); 
                  -- synthesis translate_off
                  base_expected_R <= base_expected_R + mulResult32clk;
                  -- synthesis translate_on

                     when 5 => mulOp1 <= mulIn1; mulOp2 <= mulIn2(12 downto 0); 
                  -- synthesis translate_off
                  base_expected_G <= base_expected_G + mulResult32clk;
                  -- synthesis translate_on

                     when 6 =>                                               
                        
                  -- synthesis translate_off
                  base_expected_B <= base_expected_B + mulResult32clk;
                  -- synthesis translate_on

                        if (rec_texture = '1') then
                           state <= CALCTEXTURE1;
                        else
                           state <= PREPAREHALF;
                        end if;
                     when others => null;
                  end case;
                  
               when CALCTEXTURE1 =>
                  mulStep <= 0;
                  state   <= CALCTEXTURE2;
                  
               when CALCTEXTURE2 =>
                  mulStep <= mulStep + 1;
                  case (mulStep) is
                     when 0 => muldivDiffclk <= muldivResult1 - muldivResult2;
                     when 1 => muldivDiffclk <= muldivResult1 - muldivResult2; gradValid <= '1'; gradN <= cse_gradDiff; gradIdx <= to_unsigned(6, 4);
                     when 2 => muldivDiffclk <= muldivResult1 - muldivResult2; gradValid <= '1'; gradN <= cse_gradDiff; gradIdx <= to_unsigned(7, 4);  
                     when 3 => muldivDiffclk <= muldivResult1 - muldivResult2; gradValid <= '1'; gradN <= cse_gradDiff; gradIdx <= to_unsigned(8, 4);
                     when 4 =>                                                             
                        gradValid <= '1'; gradN <= cse_gradDiff; gradIdx <= to_unsigned(9, 4);
                        state  <= CALCTEXTURE3;
                     when others => null;
                  end case;
               
               when CALCTEXTURE3 =>
                  mulStep <= 0;
                  if (gradOutValid = '1' and gradOutIdx = 9) then
                     state <= CALCTEXTURE4;
                  end if;
                  
               when CALCTEXTURE4 =>
                  mulStep <= mulStep + 1;
                  case (mulStep) is
                     when 0 => mulOp1 <= mulIn1; mulOp2 <= mulIn2(12 downto 0);
                     when 1 => mulOp1 <= mulIn1; mulOp2 <= mulIn2(12 downto 0); 
                  -- synthesis translate_off
                  base_expected_U <= base_expected_U + mulResult32clk;
                  -- synthesis translate_on

                     when 2 => mulOp1 <= mulIn1; mulOp2 <= mulIn2(12 downto 0); 
                  -- synthesis translate_off
                  base_expected_V <= base_expected_V + mulResult32clk;
                  -- synthesis translate_on
   
                     when 3 => mulOp1 <= mulIn1; mulOp2 <= mulIn2(12 downto 0); 
                  -- synthesis translate_off
                  base_expected_U <= base_expected_U + mulResult32clk;
                  -- synthesis translate_on

                     when 4 =>                                               
                        
                  -- synthesis translate_off
                  base_expected_V <= base_expected_V + mulResult32clk;
                  -- synthesis translate_on

                        state <= PREPAREHALF;
                     when others => null;
                  end case;
                  
               when PREPAREHALFWAIT =>
                  state <= PREPAREHALFWAIT2;

               when PREPAREHALFWAIT2 =>
                  state <= PREPAREHALF;

               when PREPAREHALF =>
                  state <= PREPARELINE;
                  if (firsthalf = '1') then
                     firsthalf  <= '0';
                     secondhalf <= '1';
                     yCoord     <= vt(vo).y;
                     yBound     <= vt(1-vo).y;
                     calc1      := halfStart;
                     calc2      := halfCoord;
                     xShort     <= calc1;   -- gpu-edge-role
                     xLong      <= calc2;
                     decMode    <= vo;
                     if (vo = 1) then
                        state <= PREPAREDECMODE;
                     end if;
                  else
                     secondhalf <= '0';
                     yCoord     <= vt(1 + vp).y;
                     yBound     <= vt(2 - vp).y;
                     calc3      := halfStart;
                     calc4      := halfCoord;
                     xShort     <= calc3;   -- gpu-edge-role
                     xLong      <= calc4;
                     decMode    <= vp;
                     if (vp = 1) then
                        state <= PREPAREDECMODE;
                     end if;
                  end if;
                  
                  filter_on <= '0';
                  if (textureFilter = "01") then -- always on
                     filter_on <= '1';
                  elsif (textureFilter = "10" and rec_dithering = '1' and drawmode_dithering = '1') then -- dithered
                     filter_on <= '1';
                  elsif (textureFilter = "11" and rec_dithering = '1' and drawmode_dithering = '1' and rec_shading = '1') then -- dith + shaded
                     filter_on <= '1';
                  end if;
                  
                  if (textureFilter2DOff = '1' and dyU_zero = '1' and dxV_zero = '1') then
                     if (dxU_4096 = '1' or dyV_4096 = '1') then
                        filter_on <= '0';
                     end if;
                  end if;
                  
               when PREPAREDECMODE =>
                  state  <= PREPARELINE;
                  yCoord <= yCoord - 1;
                  xLong  <= xLongNext;   -- gpu-edge-role
                  xShort <= xShortNext;
                  
               when PREPARELINE =>
                  if (xStart(43 downto 32) < 0) then
                     xPos  <= (others => '0');
                     if (drawingAreaLeft = 0) then xPosInLeft <= '1'; else xPosInLeft <= '0'; end if;
                     xPosInRight <= '1';
                  else
                     xPos  <= xStart(43 downto 32);
                     if (xStart(43 downto 32) >= to_integer(drawingAreaLeft)) then xPosInLeft <= '1'; else xPosInLeft <= '0'; end if;
                     if (xStart(43 downto 32) <= to_integer(drawingAreaRight)) then xPosInRight <= '1'; else xPosInRight <= '0'; end if;
                  end if;
                  yPos  <= to_signed(yCoord, 11);
                  xStop <= xEnd(43 downto 32);
                  if (xStart(43 downto 32) < 0 and xEnd(43 downto 32) > 1023) then
                     xSize <= to_unsigned(1024, 11);
                  elsif (xStart(43 downto 32) >= 0 and xEnd(43 downto 32) > 1023) then
                     xSize <= to_unsigned(1024, 11) - unsigned(xStart(41 downto 32));
                  else 
                     xSize <= ('0' & (unsigned(xEnd(41 downto 32)) - unsigned(xStart(41 downto 32)))) + 1;
                  end if;
               
                  if (rec_transparency = '1' or DrawPixelsMask = '1') then
                     if (firstPixel = '1') then
                        state <= REQUESTFIRST;
                     else
                        state <= REQUESTLINE;
                     end if;
                  else
                     state <= PROCPIXELS;
                  end if;
                  
                  
                  -- synthesis translate_off
                  work_expected_R <= base_R;
                  -- synthesis translate_on
 
                  -- synthesis translate_off
                  work_expected_G <= base_G;
                  -- synthesis translate_on
 
                  -- synthesis translate_off
                  work_expected_B <= base_B;
                  -- synthesis translate_on

                  
                  -- synthesis translate_off
                  work_expected_U <= base_U;
                  -- synthesis translate_on
 
                  -- synthesis translate_off
                  work_expected_V <= base_V;
                  -- synthesis translate_on


                  stop := '0';
                  skip := '0';
                  
                  if (xStart(43 downto 32) = xEnd(43 downto 32)) then
                     skip := '1';
                  end if;
                  
                  if (to_integer(xStart(43 downto 32)) > drawingAreaRight) then
                     skip := '1';
                  end if;                  
                  
                  if (xEnd(43 downto 32) <= 0) then
                     skip := '1';
                  end if;
                  
                  if (interlacedDrawing = '1' and (activeLineLSB = to_signed(yCoord, 12)(0))) then
                     skip := '1';
                  end if;
                  
                  if (decMode = 1) then
                     if (to_signed(yCoord, 11) < to_integer(drawingAreaTop))    then stop := '1'; end if;
                     if (to_signed(yCoord, 11) > to_integer(drawingAreaBottom)) then skip := '1'; end if;
                  else
                     if (to_signed(yCoord, 11) > to_integer(drawingAreaBottom)) then stop := '1'; end if;
                     if (to_signed(yCoord, 11) < to_integer(drawingAreaTop))    then skip := '1'; end if;
                  end if;
                  
                  if (skip = '1') then
                     state  <= PREPARELINE;
                     if (decMode = 1) then
                        yCoord <= yCoord - 1;
                        xLong  <= xLongNext;   -- gpu-edge-role
                        xShort <= xShortNext;
                     else
                        yCoord <= yCoord + 1;
                        xLong  <= xLongNext;   -- gpu-edge-role
                        xShort <= xShortNext;
                     end if;
                  end if;
                  
                  if (decMode = 1) then
                     if (yCoord < yBound) then stop := '1'; end if;
                  else
                     if (yCoord >= yBound) then stop := '1'; end if;
                  end if;
                  
                  if (stop = '1') then
                     if (secondhalf = '1') then
                        state <= PREPAREHALF;
                     else
                        if (nextQuad = '1') then 
                           state <= ISSUE;
                        else
                           if (REPRODUCIBLEGPUTIMING = '1') then
                              state <= WAITIMING;
                           else
                              state <= IDLE;
                              done  <= '1';
                           end if;
                        end if;
                     end if;
                  end if;
                       
                  if skip='0' and stop='0' and (rec_shading='1' or rec_texture='1') then
                     if rec_transparency='1' or DrawPixelsMask='1' then
                        if firstPixel='1' then lineNextState <= REQUESTFIRST;
                        else lineNextState <= RDWAIT; end if; -- gpu-poly-early-read: the read is requested first
                     else lineNextState <= PROCPIXELS; end if;
                     if rec_shading='1' then lineMulStep<=0; else lineMulStep<=6; end if;
                     state<=CALCLINE;
                     if (rec_transparency='1' or DrawPixelsMask='1') and firstPixel='0' then state<=REQUESTLINE; earlyRd<='1'; end if; -- gpu-poly-early-read
                  end if;

               when CALCLINE =>
                  mulOp1 <= mulIn1; mulOp2 <= mulIn2(12 downto 0);
                  state<=CALCLINEADD;

               when CALCLINEADD =>
                  case lineMulStep is
                     when 0 | 1 => 
                  -- synthesis translate_off
                  work_expected_R <= work_expected_R + mulResult32clk;
                  -- synthesis translate_on

                     when 2 | 3 => 
                  -- synthesis translate_off
                  work_expected_G <= work_expected_G + mulResult32clk;
                  -- synthesis translate_on

                     when 4 | 5 => 
                  -- synthesis translate_off
                  work_expected_B <= work_expected_B + mulResult32clk;
                  -- synthesis translate_on

                     when 6 | 7 => 
                  -- synthesis translate_off
                  work_expected_U <= work_expected_U + mulResult32clk;
                  -- synthesis translate_on

                     when 8 | 9 => 
                  -- synthesis translate_off
                  work_expected_V <= work_expected_V + mulResult32clk;
                  -- synthesis translate_on

                     when others => null;
                  end case;
                  if lineMulStep=9 or (lineMulStep=5 and rec_texture='0') then
                     state<=lineNextState;
                  else lineMulStep<=lineMulStep+1;state<=CALCLINE; end if;

                when REQUESTFIRST =>
                  if (pipeline_busy = '0' and fifoOut_idle = '1') then
                     state <= REQUESTLINE;
                  end if;
                       
               when REQUESTLINE =>
                  if (pipeline_stall = '0' and requestVRAMIdle = '1') then
                     if (earlyRd = '1') then state <= CALCLINE; earlyRd <= '0'; rdPend <= '1'; -- gpu-poly-early-read
                     else state  <= READWAIT; end if;
                  end if;
                  
               when READWAIT => null; -- handled outside due to ce
               when RDWAIT => -- gpu-poly-early-read
                  if (rdPend = '0') then state <= PROCPIXELS; end if;
               
               when PROCPIXELS =>
                  if (pipeline_stall = '0' and (firstPixel = '0' or pipeline_busy = '0')) then
                     firstPixel <= '0';
                     
                     xPos  <= xPos + 1;
                     if (xPos + 1 >= to_integer(drawingAreaLeft)) then xPosInLeft <= '1'; else xPosInLeft <= '0'; end if;
                     if (xPos + 1 <= to_integer(drawingAreaRight)) then xPosInRight <= '1'; else xPosInRight <= '0'; end if;
                     
                     if (rec_shading = '1') then
                        
                  -- synthesis translate_off
                  work_expected_R <= work_expected_R + dxR;
                  -- synthesis translate_on

                        
                  -- synthesis translate_off
                  work_expected_G <= work_expected_G + dxG;
                  -- synthesis translate_on

                        
                  -- synthesis translate_off
                  work_expected_B <= work_expected_B + dxB;
                  -- synthesis translate_on

                     end if;
                     
                     if (rec_texture = '1') then
                        
                  -- synthesis translate_off
                  work_expected_U <= work_expected_U + dxU;
                  -- synthesis translate_on

                        
                  -- synthesis translate_off
                  work_expected_V <= work_expected_V + dxV;
                  -- synthesis translate_on

                     end if;
                     
                     if (xPos + 1 >= xStop) then
                        if (decMode = 1) then
                           yCoord <= yCoord - 1;
                           xLong  <= xLongNext;   -- gpu-edge-role
                           xShort <= xShortNext;
                           state  <= PREPARELINE;
                        else
                           yCoord <= yCoord + 1;
                           xLong  <= xLongNext;   -- gpu-edge-role
                           xShort <= xShortNext;
                           state  <= PREPARELINE;
                        end if;
                     end if; 
                     
                     if (xPosInLeft = '1' and xPosInRight = '1') then
                        pipeline_new         <= '1';
                        pipeline_texture     <= rec_texture;
                        pipeline_transparent <= rec_transparency;
                        pipeline_rawTexture  <= rec_rawTexture;
                        pipeline_dithering   <= rec_dithering;
                        pipeline_x           <= unsigned(xPos(9 downto 0));
                        pipeline_y           <= unsigned(yPos(8 downto 0));
                        pipeline_cr          <= work_R(19 downto 12);
                        pipeline_cg          <= work_G(19 downto 12);
                        pipeline_cb          <= work_B(19 downto 12);
                        pipeline_u           <= work_U(19 downto 12);
                        pipeline_v           <= work_V(19 downto 12);
                        pipeline_u11         <= work_U(19 downto 12);
                        pipeline_v11         <= work_V(19 downto 12);
                        pipeline_uAcc        <= work_U(11 downto 4);
                        pipeline_vAcc        <= work_V(11 downto 4);
                        
                        if (filter_on = '1') then
                           pipeline_filter      <= '1';
                           
                           uFilter := resize(work_U(19 downto 10), 11) + filterStrength; 
                           vFilter := resize(work_V(19 downto 10), 11) + filterStrength;
                           if (uFilter(10 downto 2) <= ('0' & filter_maxU)) then pipeline_u11 <= uFilter(9 downto 2); end if;
                           if (vFilter(10 downto 2) <= ('0' & filter_maxV)) then pipeline_v11 <= vFilter(9 downto 2); end if;
                        end if;
                        
                     end if;
                  end if;
                      
               when WAITIMING =>
                  -- No reachable transition enters this state with the required control off.
                  -- synthesis translate_off
                  assert false report "Disabled polygon timing state reached" severity failure;
                  -- synthesis translate_on
                  state <= IDLE;
                  done <= '1';
                      
            end case;
         
         end if;
         
      end if;
   end process;


end architecture;


   