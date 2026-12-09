library IEEE;
use IEEE.std_logic_1164.all;  
use IEEE.numeric_std.all; 

library mem;

entity gpu_pixelpipeline is
   port 
   (
      clk2x                : in  std_logic;
      clk2xIndex           : in  std_logic;
      ce                   : in  std_logic;
      reset                : in  std_logic;
      palHold              : in  std_logic := '0'; -- gpu-pal-drawclk: this clk2x pays no PS1 time
	        
      noTexture            : in  std_logic;
      render24             : in  std_logic;
      drawSlow             : in  std_logic;
      paceOn               : in  std_logic := '1'; -- gpu-pixel-pace
      paceActive           : in  std_logic := '1'; -- gpu-pixel-pace: a GP0 command is running
      paceScanSlot         : in  std_logic := '0';
      paceExtPix           : in  std_logic := '0'; -- gpu-v2v-pace: a copied pixel was written
      paceTexPoly          : in  std_logic := '0'; -- gpu-texel-floor: the textured primitive is a polygon
      paceQuad             : in  std_logic := '0';
      paceRectOp           : in  std_logic := '0'; -- gpu-rect-opk: the command is an opaque untextured rectangle
      paceScanHi           : in  std_logic := '0'; -- gpu-scan-weight: 480-line display (GPUSTAT bit 19)
      paceCommandStart     : in  std_logic := '0';
      paceExtLine          : in  std_logic := '0'; -- gpu-copy-line: a copied line ended
      paceExtCmd           : in  std_logic := '0'; -- gpu-copy-cmd: a copy command was dispatched
      paceIssue            : in  std_logic := '0'; -- gpu-cost-terms: a draw command is still reading its words
      paceKind             : in  std_logic_vector(1 downto 0) := "00"; -- gpu-cost-terms: 01 line, 10 untextured-gouraud polygon
      paceShallow          : in  std_logic := '0'; -- gpu-line-shallow: the line steps y on some pixels only
      paceSetup            : in  signed(17 downto 0) := (others => '0'); -- gpu-cost-terms: one-clk setup charge
      paceOverOut          : out std_logic; -- gpu-v2v-pace: shared debt above slack
      paceCapOut           : out std_logic; -- gpu-v2v-cap: debt at or above 256 clk2x
      
      drawMode_in          : in  unsigned(13 downto 0) := (others => '0');
      DrawPixelsMask_in    : in  std_logic;
      SetMask_in           : in  std_logic;
	  
	  oldGPU               : in  std_logic;
      
      clearCacheTexture    : in  std_logic;
      clearCachePalette    : in  std_logic;
      
      fifoOut_idle         : in  std_logic;
      pipeline_busy        : out std_logic;
      pipeline_stall       : out std_logic;
      pipeline_new         : in  std_logic;
      pipeline_texture     : in  std_logic;
      pipeline_transparent : in  std_logic;
      pipeline_rawTexture  : in  std_logic;
      pipeline_dithering   : in  std_logic;
      pipeline_x           : in  unsigned(9 downto 0);
      pipeline_y           : in  unsigned(8 downto 0);
      pipeline_cr          : in  unsigned(7 downto 0);
      pipeline_cg          : in  unsigned(7 downto 0);
      pipeline_cb          : in  unsigned(7 downto 0);
      pipeline_u           : in  unsigned(7 downto 0);
      pipeline_v           : in  unsigned(7 downto 0);
      pipeline_filter      : in  std_logic;   
      pipeline_u11         : in  unsigned(7 downto 0);
      pipeline_v11         : in  unsigned(7 downto 0);
      pipeline_uAcc        : in  unsigned(7 downto 0);
      pipeline_vAcc        : in  unsigned(7 downto 0);
      
      requestVRAMEnable    : out std_logic;
      requestVRAMXPos      : out unsigned(9 downto 0);
      requestVRAMYPos      : out unsigned(8 downto 0);
      requestVRAMSize      : out unsigned(10 downto 0);
      requestVRAMRaw       : out std_logic; -- gpu-req-hoist
      requestVRAMIdle      : in  std_logic;
      requestVRAMDone      : in  std_logic;
      vram_DOUT            : in  std_logic_vector(63 downto 0);
      vram_DOUT_READY      : in  std_logic;
      
      vramLineData         : in  std_logic_vector(15 downto 0);
      vramLineData2        : in  std_logic_vector(15 downto 0);
      
      textPalInNew         : in  std_logic;
      textPalInX           : in  unsigned(9 downto 0);   
      textPalInY           : in  unsigned(8 downto 0); 
      
      pixelStall           : in  std_logic;
      pixelColor           : out std_logic_vector(15 downto 0);
      pixelColor2          : out std_logic_vector(15 downto 0);
      pixelAddr            : out unsigned(19 downto 0);
      pixelWrite           : out std_logic
   );
end entity;

architecture arch of gpu_pixelpipeline is
  
   type tDitherMatrix is array(0 to 3, 0 to 3) of integer range -4 to 4;
   constant	DITHERMATRIX : tDitherMatrix := 
   (
		(-4, +0, -3, +1),
		(+2, -2, +3, -1),
		(-3, +1, -4, +0),
		(+3, -1, +2, -2)
	);
   
   type t_filterarray_u2  is array(0 to 3) of unsigned(1 downto 0);
   type t_filterarray_u8  is array(0 to 3) of unsigned(7 downto 0);
   type t_filterarray_u9  is array(0 to 3) of unsigned(8 downto 0);
   type t_filterarray_u10 is array(0 to 3) of unsigned(9 downto 0);
   type t_filterarray_u20 is array(0 to 3) of unsigned(19 downto 0);
   type t_filterarray_b8  is array(0 to 3) of std_logic_vector(7 downto 0);
   type t_filterarray_b10 is array(0 to 3) of std_logic_vector(9 downto 0);
   type t_filterarray_b18 is array(0 to 3) of std_logic_vector(17 downto 0);
   type t_filterarray_b16 is array(0 to 3) of std_logic_vector(15 downto 0);
   type t_filterarray_b64 is array(0 to 3) of std_logic_vector(63 downto 0);
   
   signal drawMode            : unsigned(13 downto 0) := (others => '0');
   signal DrawPixelsMask      : std_logic := '0';
   signal SetMask             : std_logic := '0';
   signal palette8bit         : std_logic := '0';
  
   signal tag_addr            : t_filterarray_u8;
   signal tag_data            : t_filterarray_u10;
      
   signal tag_address_a       : unsigned(7 downto 0) := (others => '0');
   signal tag_data_a          : std_logic_vector(17 downto 0) := (others => '0');
   signal tag_wren_a          : std_logic := '0';
   signal tag_q_b             : t_filterarray_b18;
      
   -- Tag generation: an entry is valid when its stored generation is current.
   signal tagGeneration       : unsigned(7 downto 0) := x"01";
   signal reqIdleSeen         : std_logic := '0'; -- gpu-state-margin: requestVRAMIdle seen in REQUESTTEXTURE / REQUESTPALETTE last clk
   signal clearAddress        : unsigned(7 downto 0) := (others => '0');
      
   signal cache_address_a     : unsigned(7 downto 0) := (others => '0');
   signal cache_wren_a        : std_logic := '0';
   signal cache_address_b     : t_filterarray_u8;
   signal tag_addr_1          : t_filterarray_u8;
   signal cache_q_b           : t_filterarray_b64;
   signal cachehit            : std_logic_vector(0 to 3);
      
   signal CLUTaddrA           : unsigned(5 downto 0) := (others => '0');
   signal CLUTwrenA           : std_logic;
   signal CLUTaddrB           : t_filterarray_b8;
   signal CLUTDataB           : t_filterarray_b16;
  
   signal clearCacheBuffer    : std_logic := '0';
   
   signal textPalReq          : std_logic := '0';
   signal textPalReqX         : unsigned(9 downto 0) := (others => '0');  
   signal textPalReqY         : unsigned(8 downto 0) := (others => '0'); 
  
   signal textPalFetched      : std_logic := '0';
   signal textPalX            : unsigned(9 downto 0) := (others => '0');   
   signal textPalY            : unsigned(8 downto 0) := (others => '0'); 
   signal textPalFetchNext    : integer range 0 to 3;
  
   type tState is
   (
      IDLE,
      CLEARTAGS,
      REQUESTTEXTURE,
      WAITTEXTURE,
      REQUESTPALETTE,
      WAITPALETTE
   );
   signal state : tState := IDLE;
   
   signal pipeline_stall_1    : std_logic := '0';
   
   signal slowdown            : std_logic := '0';
   signal paceDebt            : signed(17 downto 0) := (others => '0'); -- gpu-pixel-pace
   signal paceFloorOn, paceSelHi0, paceSelHi1, paceBorrow0, paceBorrow1 : std_logic; -- gpu-pace-floor-split
   signal paceOver0, paceOver1, paceHighOver : std_logic; -- gpu-pace-floor-split
   signal paceLow0, paceLow1, paceNext0, paceNext1 : signed(17 downto 0); -- gpu-pace-floor-split
   signal paceStall           : std_logic; -- gpu-pixel-pace
   signal paceNext            : signed(17 downto 0); -- gpu-pace-reg
   signal indexedTriangleMisses : unsigned(3 downto 0) := (others => '0');
   signal spriteHadMiss    : std_logic := '0';
   signal texPaceReq          : std_logic := '0'; -- gpu-tex-pace: REQUESTTEXTURE seen last clk
   signal texMissPend         : signed(17 downto 0) := (others => '0'); -- gpu-tex-pace: misses not yet charged
   signal texCharge           : signed(17 downto 0) := (others => '0'); -- gpu-tex-pace: cost of the texel that left stage 4
   signal texMissAdd          : signed(17 downto 0); -- gpu-tex-pace
   signal texZero             : std_logic; -- gpu-tex-pace
   signal kTexel, kTexelT     : signed(17 downto 0); -- gpu-texel-floor: PS1 time of the texel leaving stage 4 (opaque / transparent)
   signal paceOver            : std_logic := '0'; -- gpu-pace-reg: paceDebt > 512, registered
   signal rowLastY            : unsigned(9 downto 0) := (others => '0'); -- gpu-cost-terms
   signal rowEvt              : std_logic := '0'; -- gpu-cost-terms: the drawn line changed
   signal costAdd, costRow    : signed(17 downto 0); -- gpu-cost-terms: row and setup charges, into texCharge
   signal kOp, kSemi          : integer range 0 to 1023; -- gpu-cost-terms: per-pixel charge by command kind
   signal kChk                : integer range 0 to 1023; -- gpu-mask-x3: mask-checked untextured pixel
   signal semiPace            : std_logic; -- gpu-mask-term: semi or mask-checked command
   signal maskOwed            : unsigned(3 downto 0) := (others => '0'); -- gpu-mask-term: masked pixels not yet charged
   signal maskNow             : std_logic; -- gpu-mask-term: one owed pixel charged this clock
   signal semiPend            : std_logic := '0'; -- gpu-line-semi-setup: a long semi line's fixed cost, owed
   signal maskTex             : std_logic := '0'; -- gpu-mask-term: the masked pixels are textured
   signal kMask               : signed(17 downto 0); -- gpu-mask-term: semi-class time of a masked pixel
   signal paceK, paceCharge, paceHigh : signed(18 downto 0);
   signal paceTick            : signed(17 downto 0);
   signal extC, paceCost      : unsigned(10 downto 0);
   signal paceOverNext        : std_logic; -- gpu-pace-over
   
   signal reqVRAMXPos         : unsigned(9 downto 0)  := (others => '0');
   signal reqVRAMYPos         : unsigned(8 downto 0)  := (others => '0');
   signal reqVRAMSize         : unsigned(10 downto 0) := (others => '0');
  
   signal stageS_valid        : std_logic := '0';
   signal stageS_texture      : std_logic := '0';
   signal stageS_transparent  : std_logic := '0';
   signal stageS_rawTexture   : std_logic := '0';
   signal stageS_dithering    : std_logic := '0';
   signal stageS_x            : unsigned(9 downto 0) := (others => '0');
   signal stageS_y            : unsigned(8 downto 0) := (others => '0');
   signal stageS_cr           : unsigned(7 downto 0) := (others => '0');
   signal stageS_cg           : unsigned(7 downto 0) := (others => '0');
   signal stageS_cb           : unsigned(7 downto 0) := (others => '0');
   signal stageS_u            : unsigned(7 downto 0) := (others => '0');
   signal stageS_v            : unsigned(7 downto 0) := (others => '0');
   signal stageS_filter       : std_logic := '0';   
   signal stageS_u11          : unsigned(7 downto 0) := (others => '0');
   signal stageS_v11          : unsigned(7 downto 0) := (others => '0');   
   signal stageS_uAcc         : unsigned(7 downto 0) := (others => '0');
   signal stageS_vAcc         : unsigned(7 downto 0) := (others => '0');
   signal stageS_oldPixel     : std_logic_vector(15 downto 0) := (others => '0');
   signal stageS_oldPixel2    : std_logic_vector(15 downto 0) := (others => '0');

   signal stage0_valid        : std_logic := '0';
   signal stage0_texture      : std_logic := '0';
   signal stage0_transparent  : std_logic := '0';
   signal stage0_rawTexture   : std_logic := '0';
   signal stage0_dithering    : std_logic := '0';
   signal stage0_x            : unsigned(9 downto 0) := (others => '0');
   signal stage0_y            : unsigned(8 downto 0) := (others => '0');
   signal stage0_cr           : unsigned(7 downto 0) := (others => '0');
   signal stage0_cg           : unsigned(7 downto 0) := (others => '0');
   signal stage0_cb           : unsigned(7 downto 0) := (others => '0');
   signal stage0_u            : unsigned(7 downto 0) := (others => '0');
   signal stage0_v            : unsigned(7 downto 0) := (others => '0');
   signal stage0_filter       : std_logic := '0';   
   signal stage0_u11          : unsigned(7 downto 0) := (others => '0');
   signal stage0_v11          : unsigned(7 downto 0) := (others => '0');   
   signal stage0_uAcc         : unsigned(7 downto 0) := (others => '0');
   signal stage0_vAcc         : unsigned(7 downto 0) := (others => '0');
   signal stage0_oldPixel     : std_logic_vector(15 downto 0);
   signal stage0_oldPixel2    : std_logic_vector(15 downto 0);
   
   signal stage0_u_array      : t_filterarray_u8;
   signal stage0_v_array      : t_filterarray_u8;
   signal stage0_textaddr     : t_filterarray_u20;
   
   signal stage1_valid        : std_logic := '0';
   signal stage1_texture      : std_logic := '0';
   signal stage1_transparent  : std_logic := '0';
   signal stage1_rawTexture   : std_logic := '0';
   signal stage1_dithering    : std_logic := '0';
   signal stage1_x            : unsigned(9 downto 0) := (others => '0');
   signal stage1_y            : unsigned(8 downto 0) := (others => '0');
   signal stage1_cr           : unsigned(7 downto 0) := (others => '0');
   signal stage1_cg           : unsigned(7 downto 0) := (others => '0');
   signal stage1_cb           : unsigned(7 downto 0) := (others => '0');
   signal stage1_u            : t_filterarray_u8;
   signal stage1_filter       : std_logic := '0';   
   signal stage1_uAcc         : unsigned(7 downto 0) := (others => '0');
   signal stage1_vAcc         : unsigned(7 downto 0) := (others => '0');
   signal stage1_oldPixel     : std_logic_vector(15 downto 0);
   signal stage1_oldPixel2    : std_logic_vector(15 downto 0);
   
   signal stage1_u_mux        : t_filterarray_u2;
   signal texdata_raw         : t_filterarray_b16;
   
   signal stage2_valid        : std_logic := '0';
   signal stage2_texture      : std_logic := '0';
   signal stage2_transparent  : std_logic := '0';
   signal stage2_rawTexture   : std_logic := '0';
   signal stage2_dithering    : std_logic := '0';
   signal stage2_x            : unsigned(9 downto 0) := (others => '0');
   signal stage2_y            : unsigned(8 downto 0) := (others => '0');
   signal stage2_cr           : unsigned(7 downto 0) := (others => '0');
   signal stage2_cg           : unsigned(7 downto 0) := (others => '0');
   signal stage2_cb           : unsigned(7 downto 0) := (others => '0');
   signal stage2_filter       : std_logic := '0';   
   signal stage2_oldPixel     : std_logic_vector(15 downto 0) := (others => '0');
   signal stage2_oldPixel2    : std_logic_vector(15 downto 0) := (others => '0');
   signal stage2_texdata      : t_filterarray_b16;
   
   signal texdata_palette     : t_filterarray_b16;
   
   type ttexcolor is array(0 to 3, 0 to 2) of unsigned(4 downto 0); 
   signal texcolor            : ttexcolor;
   
   signal colorIgnore         : std_logic_vector(0 to 3);
   
   signal filtermults         : t_filterarray_u9;
   
   type tcolormults is array(0 to 3, 0 to 2) of unsigned(13 downto 0); 
   signal colormults          : tcolormults;   
   
   type tcolormultadds is array(0 to 2) of unsigned(14 downto 0); 
   signal colormultadds       : tcolormultadds;
   
   type tfiltercolors is array(0 to 2) of unsigned(7 downto 0);
   signal filtercolors        : tfiltercolors;
   
   signal filtercolor_alpha   : std_logic; 
   
   signal useFilter           : std_logic;
   signal texdata_r           : unsigned(7 downto 0);
   signal texdata_g           : unsigned(7 downto 0);
   signal texdata_b           : unsigned(7 downto 0);
   signal texdata_alpha       : std_logic; 
   
   signal stage3_valid        : std_logic := '0';
   signal stage3_texture      : std_logic := '0';
   signal stage3_transparent  : std_logic := '0';
   signal stage3_rawTexture   : std_logic := '0';
   signal stage3_dithering    : std_logic := '0';
   signal stage3_x            : unsigned(9 downto 0) := (others => '0');
   signal stage3_y            : unsigned(8 downto 0) := (others => '0');
   signal stage3_cr           : unsigned(7 downto 0) := (others => '0');
   signal stage3_cg           : unsigned(7 downto 0) := (others => '0');
   signal stage3_cb           : unsigned(7 downto 0) := (others => '0');
   signal stage3_oldPixel     : std_logic_vector(15 downto 0) := (others => '0');
   signal stage3_oldPixel2    : std_logic_vector(15 downto 0) := (others => '0');
   signal stage3_tex_r        : unsigned(4 downto 0) := (others => '0');
   signal stage3_tex_g        : unsigned(4 downto 0) := (others => '0');
   signal stage3_tex_b        : unsigned(4 downto 0) := (others => '0');
   signal stage3_tex_alpha    : std_logic := '0';
   signal stage3_useFilter    : std_logic := '0';
   
   signal stage4_valid        : std_logic := '0';
   signal stage4_texture      : std_logic := '0';
   signal stage4_transparent  : std_logic := '0';
   signal stage4_rawTexture   : std_logic := '0';
   signal stage4_dithering    : std_logic := '0';
   signal stage4_x            : unsigned(9 downto 0) := (others => '0');
   signal stage4_y            : unsigned(8 downto 0) := (others => '0');
   signal stage4_cr           : unsigned(7 downto 0) := (others => '0');
   signal stage4_cg           : unsigned(7 downto 0) := (others => '0');
   signal stage4_cb           : unsigned(7 downto 0) := (others => '0');
   signal pocket_hold_c3, pocket_hold_c4 : std_logic_vector(23 downto 0);
   signal pocket_hold_cr, pocket_hold_cg, pocket_hold_cb : unsigned(7 downto 0);
   signal pocket_hold_t3, pocket_hold_t4 : std_logic_vector(15 downto 0);
   signal pocket_hold_tex_r, pocket_hold_tex_g, pocket_hold_tex_b : unsigned(4 downto 0);
   signal pocket_hold_tex_alpha : std_logic;
   component psx_hold_cell is
      port (i : in std_logic; o : out std_logic);
   end component;
   signal stage4_oldPixel     : std_logic_vector(15 downto 0) := (others => '0');
   signal stage4_oldPixel2    : std_logic_vector(15 downto 0) := (others => '0');
   signal stage4_ditherAdd    : integer range -4 to 4;
   signal stage4_tex_r        : unsigned(7 downto 0) := (others => '0');
   signal stage4_tex_g        : unsigned(7 downto 0) := (others => '0');
   signal stage4_tex_b        : unsigned(7 downto 0) := (others => '0');
   signal stage4_tex_alpha    : std_logic := '0';
   signal stage4_useFilter    : std_logic := '0';
   
   signal stage5_valid        : std_logic := '0';
   signal stage5_transparent  : std_logic := '0';
   signal stage5_alphacheck   : std_logic := '0';
   signal stage5_alphabit     : std_logic := '0';
   signal stage5_x            : unsigned(9 downto 0) := (others => '0');
   signal stage5_y            : unsigned(8 downto 0) := (others => '0');
   signal stage5_cr           : unsigned(7 downto 0) := (others => '0');
   signal stage5_cg           : unsigned(7 downto 0) := (others => '0');
   signal stage5_cb           : unsigned(7 downto 0) := (others => '0');
   signal stage5_oldPixel     : std_logic_vector(15 downto 0) := (others => '0');
   signal stage5_oldPixel2    : std_logic_vector(15 downto 0) := (others => '0');
   
   signal stage6_valid        : std_logic := '0';
   -- gpu-pipe-dline: stage 0 -> 5 delay line for x, y, oldPixel(14..0), transparent
   type t_dline is array (0 to 7) of std_logic_vector(34 downto 0);
   signal dlMem : t_dline := (others => (others => '0'));
   attribute ramstyle : string;
   attribute ramstyle of dlMem : signal is "M10K, no_rw_check";
   signal dlWp  : unsigned(2 downto 0) := (others => '0');
   signal dlQ   : std_logic_vector(34 downto 0) := (others => '0');
   signal stage6_alphabit     : std_logic := '0';
   signal stage6_x            : unsigned(9 downto 0) := (others => '0');
   signal stage6_y            : unsigned(8 downto 0) := (others => '0');
   signal stage6_cr           : std_logic_vector(7 downto 0) := (others => '0');
   signal stage6_cg           : std_logic_vector(7 downto 0) := (others => '0');
   signal stage6_cb           : std_logic_vector(7 downto 0) := (others => '0');
  
   -- gpu-tag-lookahead: predict the stage0 value captured at this edge.
   signal tag_next_u, tag_next_v, tag_next_u11, tag_next_v11 : unsigned(7 downto 0);
   signal tag_next_mode : unsigned(13 downto 0);
   signal tag_next_u_array, tag_next_v_array : t_filterarray_u8;
   signal tag_read_address : t_filterarray_u8;
   signal tag_ram_q : t_filterarray_b18;
   signal tag_forward_valid : std_logic_vector(0 to 3) := (others => '0');
   signal tag_forward_word : std_logic_vector(17 downto 0) := (others => '0');

   function next_tag_index(u, v : unsigned(7 downto 0);
                           mode : unsigned(13 downto 0)) return unsigned is
   begin
      -- Page X is a multiple of64 halfwords, so it cannot affect these bits.
      if (mode(8) = '0') then
         if (mode(7) = '0') then return v(5 downto 0) & u(5 downto 4);
         else return v(5 downto 0) & u(4 downto 3); end if;
      else return v(4 downto 0) & u(4 downto 2); end if;
   end function;

   subtype pixel_channel is unsigned(7 downto 0);

   function shade_channel(base : unsigned(8 downto 0); dither : signed(3 downto 0)) return pixel_channel is
      variable sum : signed(10 downto 0);
   begin
      sum := signed(resize(base, 11)) + resize(dither, 11);
      if sum(10) = '1' then
         return x"00";
      elsif sum(9 downto 8) /= "00" then
         return x"FF";
      end if;
      return unsigned(sum(7 downto 0));
   end function;

   function blend_channel(background, foreground : pixel_channel; mode : unsigned(1 downto 0))
      return pixel_channel is
      variable operand, sum : unsigned(9 downto 0);
      variable carry : std_logic;
      variable extended_sum : unsigned(10 downto 0);
   begin
      operand := resize(foreground, operand'length);
      carry := '0';
      if mode = "11" then
         operand := resize(foreground(7 downto 2), operand'length);
      elsif mode = "10" then
         operand := not operand;
         carry := '1';
      end if;

      -- The extra low column injects the carry-in for two's complement.
      extended_sum := (resize(background, 10) & carry) + (operand & carry);
      sum := extended_sum(10 downto 1);
      if mode = "00" then
         return sum(8 downto 1);
      elsif sum(9) = '1' then
         return x"00";
      elsif sum(8) = '1' then
         return x"FF";
      end if;
      return sum(7 downto 0);
   end function;

begin 
   -- gpu-pipe-dline: written with stage 0 on every advance, read four advances later (= stage 5)
   process (clk2x)
   begin
      if rising_edge(clk2x) then
         if (reset = '0' and ce = '1' and pipeline_stall = '0') then
            dlMem(to_integer(dlWp)) <= stage0_transparent & stage0_oldPixel(14 downto 0) & std_logic_vector(stage0_y) & std_logic_vector(stage0_x);
            dlQ  <= dlMem(to_integer(dlWp + 4));
            dlWp <= dlWp + 1;
         end if;
      end if;
   end process;
   stage5_x           <= unsigned(dlQ(9 downto 0));
   stage5_y           <= unsigned(dlQ(18 downto 10));
   stage5_oldPixel    <= '0' & dlQ(33 downto 19);
   stage5_transparent <= dlQ(34);

   tag_next_u   <= stageS_u   when pipeline_stall_1 = '1' else pipeline_u;
   tag_next_v   <= stageS_v   when pipeline_stall_1 = '1' else pipeline_v;
   tag_next_u11 <= stageS_u11 when pipeline_stall_1 = '1' else pipeline_u11;
   tag_next_v11 <= stageS_v11 when pipeline_stall_1 = '1' else pipeline_v11;
   tag_next_mode <= drawMode_in when pipeline_busy = '0' else drawMode;
   tag_next_u_array(0) <= tag_next_u;   tag_next_v_array(0) <= tag_next_v;
   tag_next_u_array(1) <= tag_next_u;   tag_next_v_array(1) <= tag_next_v11;
   tag_next_u_array(2) <= tag_next_u11; tag_next_v_array(2) <= tag_next_v;
   tag_next_u_array(3) <= tag_next_u11; tag_next_v_array(3) <= tag_next_v11;

   process(clk2x)
   begin
      if rising_edge(clk2x) then
         if tag_wren_a = '1' then tag_forward_word <= tag_data_a; end if;
         for i in 0 to 3 loop
            tag_forward_valid(i) <= '0';
            if tag_wren_a = '1' and tag_address_a = tag_read_address(i) then
               tag_forward_valid(i) <= '1';
            end if;
         end loop;
      end if;
   end process;


   -- prepare_main_hold_cells.py: identity LUTs on stage3 -> stage4 colour
   pocket_hold_c3 <= std_logic_vector(stage3_cr) & std_logic_vector(stage3_cg) & std_logic_vector(stage3_cb);
   pocket_hold_colour : for b in 0 to 23 generate
      hold_cell : psx_hold_cell port map (i => pocket_hold_c3(b), o => pocket_hold_c4(b));
   end generate;
   pocket_hold_cr <= unsigned(pocket_hold_c4(23 downto 16));
   pocket_hold_cg <= unsigned(pocket_hold_c4(15 downto 8));
   pocket_hold_cb <= unsigned(pocket_hold_c4(7 downto 0));
   -- prepare_main_hold_cells.py --tex: identity LUTs on stage3 -> stage4 texture colour
   pocket_hold_t3 <= stage3_tex_alpha & std_logic_vector(stage3_tex_r) & std_logic_vector(stage3_tex_g) & std_logic_vector(stage3_tex_b);
   pocket_hold_texture : for b in 0 to 15 generate
      hold_cell : psx_hold_cell port map (i => pocket_hold_t3(b), o => pocket_hold_t4(b));
   end generate;
   pocket_hold_tex_alpha <= pocket_hold_t4(15);
   pocket_hold_tex_r <= unsigned(pocket_hold_t4(14 downto 10));
   pocket_hold_tex_g <= unsigned(pocket_hold_t4(9 downto 5));
   pocket_hold_tex_b <= unsigned(pocket_hold_t4(4 downto 0));

   -- gpu-pace-floor-split: paceFloor (0 or -130816) is folded into the two cases below
   kOp   <= 998 when (paceKind = "01" and paceShallow = '1') else 522 when paceKind = "01" else 515 when paceKind = "10" else 258 when paceRectOp = '1' else 274; -- gpu-cost-terms; gpu-rect-opk
   kSemi <= 1014 when (paceKind = "01" and paceShallow = '1') else 538 when paceKind = "01" else 654 when paceKind = "10" else 413; -- gpu-cost-terms
   kChk  <= 424 when paceKind = "00" else kSemi; -- gpu-mask-x3: the reference G7 rects on the chip's VRAM path
   -- gpu-tex-pace: misses wait in texMissPend; a transparent texel leaving stage 4 pays TEX and them, an opaque one
   -- clears them (only transparent texels have PS1 rows), so opaque textured drawing keeps today's speed
   texMissAdd <= to_signed(4736, 18) when (state = REQUESTTEXTURE and texPaceReq = '0' and
                                                  drawMode(8 downto 7) = "01" and paceTexPoly = '1' and paceQuad = '1' and
                                                  semiPace = '1') else
                 to_signed(4460, 18) when (state = REQUESTTEXTURE and texPaceReq = '0' and
                                                  drawMode(8 downto 7) = "01" and paceTexPoly = '1' and paceQuad = '1') else
                 to_signed(4839, 18) when (state = REQUESTTEXTURE and texPaceReq = '0' and drawMode(8) = '1' and paceTexPoly = '1') else -- gpu-texel-errfast: was 6656
                 to_signed(4712, 18) when (state = REQUESTTEXTURE and texPaceReq = '0' and drawMode(8) = '1') else -- gpu-tex-pace, gpu-texel-floor: 15-bit misses only (v3) -- gpu-texel-errfast: was 5636
                 to_signed(5963, 18) when (state = REQUESTTEXTURE and texPaceReq = '0' and drawMode(8 downto 7) = "00" and
                                                  paceTexPoly = '1' and paceQuad = '1' and semiPace = '1') else -- gpu-tex4-semi
                 to_signed(5264, 18) when (state = REQUESTTEXTURE and texPaceReq = '0' and drawMode(8 downto 7) = "01" and
                                                  paceTexPoly = '0' and semiPace = '0') else -- gpu-sprite8-refill: per 8-bit sprite refill
                 to_signed(5000, 18) when (state = REQUESTTEXTURE and texPaceReq = '0' and drawMode(8 downto 7) = "00" and
                                                  (paceTexPoly = '0' or paceQuad = '1')) else -- gpu-tex4-pace: 4-bit misses on quads and sprites
                 (others => '0');
   texZero    <= '1' when (stage4_valid = '1' and stage4_texture = '1' and stage4_tex_r(7 downto 3) = 0 and stage4_tex_g(7 downto 3) = 0 and stage4_tex_b(7 downto 3) = 0 and stage4_tex_alpha = '0' and stage4_useFilter = '0') else '0'; -- gpu-tex-pace
   costRow <= to_signed(2025, 18) when paceKind = "01" else to_signed(1100, 18); -- gpu-cost-terms: lines pay more per y step -- gpu-line-ystep: was 2150
   -- gpu-cost-slim: paceSetup is 0, 30720 (bit 14) or 76032 (bit 16): costRow + paceSetup as constants, no adder
   -- gpu-mask-term
   semiPace <= stage1_transparent or DrawPixelsMask;
   kMask <= to_signed(14080, 18) when (maskOwed = 0) else -- gpu-line-semi-setup: maskNow with nothing masked owed: the semi charge
            to_signed(0, 18) when (maskTex = '1' and paceTexPoly = '1' and drawMode(8 downto 7) = "00") else
            to_signed(0, 18) when (maskTex = '1' and paceTexPoly = '1' and drawMode(8 downto 7) = "01") else -- gpu-texel-poly8-off: was 1367
            to_signed(1916, 18) when (maskTex = '1' and paceTexPoly = '1') else -- gpu-texel-errfast: was 2103
            to_signed(431, 18) when (maskTex = '1' and paceTexPoly = '0' and drawMode(8 downto 7) = "00") else -- gpu-texel-errfast: was 482
            to_signed(0, 18) when (maskTex = '1' and paceTexPoly = '0' and drawMode(8 downto 7) = "01") else -- gpu-texel-errfast: was 1214
            to_signed(1758, 18) when (maskTex = '1' and paceTexPoly = '0') else -- gpu-texel-errfast: was 1867
            to_signed(kChk, 18); -- gpu-mask-x3
   maskNow <= '1' when ((maskOwed /= 0 or semiPend = '1') and rowEvt = '0' and paceSetup = 0 and paceExtLine = '0' and paceExtCmd = '0') else '0'; -- gpu-line-semi-setup: or the semi charge
   costAdd <= kMask when maskNow = '1' else -- gpu-mask-term: one masked pixel
              to_signed(43520, 18) when paceExtCmd = '1' else -- gpu-copy-cmd: copy command charge
              to_signed(10240, 18) when paceExtLine = '1' else -- gpu-copy-line: copy line charge
              to_signed(78057, 18) when (rowEvt = '1' and paceKind = "01" and paceSetup(16) = '1') else -- gpu-line-ystep: was 78182
              to_signed(77132, 18) when (rowEvt = '1' and paceSetup(16) = '1') else
              to_signed(76032, 18) when paceSetup(16) = '1' else
              to_signed(39145, 18) when (rowEvt = '1' and paceKind = "01" and paceSetup(14) = '1') else -- gpu-line-ystep, gpu-line-setup: gouraud line +6400
              to_signed(38220, 18) when (rowEvt = '1' and paceSetup(14) = '1') else
              to_signed(37120, 18) when paceSetup(14) = '1' else
              to_signed(12265, 18) when (rowEvt = '1' and paceSetup(13) = '1') else -- gpu-line-setup: flat line fixed cost
              to_signed(10240, 18) when paceSetup(13) = '1' else
              to_signed(1178, 18) when (rowEvt = '1' and paceKind = "01" and paceShallow = '1') else -- gpu-line-shallow
              to_signed(2025, 18) when (rowEvt = '1' and paceKind = "01") else -- gpu-line-ystep: was 2150
              to_signed(66124, 18) when (rowEvt = '1' and paceSetup(12) = '1') else -- gpu-tex-poly-setup
              to_signed(65024, 18) when paceSetup(12) = '1' else
              to_signed(58444, 18) when (rowEvt = '1' and paceSetup(11) = '1') else -- gpu-semi-tri-setup: was 37964
              to_signed(57344, 18) when paceSetup(11) = '1' else -- gpu-semi-tri-setup: was 36864
              to_signed(13388, 18) when (rowEvt = '1' and paceSetup(10) = '1') else -- gpu-rect-setup
              to_signed(12288, 18) when paceSetup(10) = '1' else
              to_signed(11340, 18) when (rowEvt = '1' and paceSetup(9) = '1') else
              to_signed(10240, 18) when paceSetup(9) = '1' else
              to_signed(1100, 18) when rowEvt = '1' else to_signed(0, 18);
   -- gpu-texel-floor: per texel by depth, sprite or polygon, transparent / opaque / semi command
   -- GPUDMAL on SCPH-5502: charge the command flag that accompanies the retiring texel.
   process(clk2x)
   begin
      if rising_edge(clk2x) then
         if reset = '1' then
            spriteHadMiss <= '0';
         elsif ce = '1' then
            if paceCommandStart = '1' then
               spriteHadMiss <= '0';
            elsif state = REQUESTTEXTURE and paceTexPoly = '0' and drawMode(8 downto 7) = "01" then
               spriteHadMiss <= '1';
            end if;
         end if;
      end if;
   end process;

   process(clk2x)
   begin
      if rising_edge(clk2x) then
         if reset = '1' then
            indexedTriangleMisses <= (others => '0');
         elsif ce = '1' then
            if paceCommandStart = '1' then
               indexedTriangleMisses <= (others => '0');
            elsif state = REQUESTTEXTURE and texPaceReq = '0' and paceTexPoly = '1' and paceQuad = '0' and
                  drawMode(8 downto 7) = "01" and indexedTriangleMisses(3) = '0' then
               indexedTriangleMisses <= indexedTriangleMisses + 1;
            end if;
         end if;
      end if;
   end process;

   kTexel <= to_signed(1170, 18) when (paceTexPoly = '1' and paceQuad = '0' and
                                      drawMode(8 downto 7) = "01" and indexedTriangleMisses(3) = '1' and
                                      semiPace = '1') else
             to_signed(1000, 18) when (paceTexPoly = '1' and paceQuad = '0' and
                                      drawMode(8 downto 7) = "01" and indexedTriangleMisses(3) = '1') else
             to_signed(795, 18) when (paceTexPoly = '1' and paceQuad = '1' and
                                      drawMode(8 downto 7) = "01" and semiPace = '1') else
             to_signed(640, 18) when (paceTexPoly = '1' and paceQuad = '1' and
                                      drawMode(8 downto 7) = "01") else
             to_signed(545, 18) when (paceTexPoly = '1' and paceQuad = '1' and drawMode(8 downto 7) = "00" and semiPace = '1') else -- gpu-tex4-pace, gpu-tex4-semi: was 674
             to_signed(503, 18) when (paceTexPoly = '1' and paceQuad = '1' and drawMode(8 downto 7) = "00") else -- gpu-tex4-pace
             to_signed(564, 18) when (paceTexPoly = '1' and paceQuad = '0' and
                                      drawMode(8 downto 7) = "00" and stage4_transparent = '1' and
                                      stage4_tex_alpha = '0' and DrawPixelsMask = '0') else
             to_signed(520, 18) when (paceTexPoly = '1' and drawMode(8) = '0' and
                                      stage4_transparent = '0' and DrawPixelsMask = '0') else
             to_signed(0, 18) when (paceTexPoly = '1' and drawMode(8) = '0') else
             to_signed(652, 18) when (paceTexPoly = '1' and semiPace = '1') else -- gpu-texel-errfast: was 385
             to_signed(402, 18) when (paceTexPoly = '1') else -- gpu-texel-errfast: was 140
             to_signed(431, 18) when (paceTexPoly = '0' and drawMode(8 downto 7) = "00" and semiPace = '1') else -- gpu-texel-errfast: was 482
             to_signed(254, 18) when (paceTexPoly = '0' and drawMode(8 downto 7) = "00") else -- gpu-texel-errfast: was 278
             to_signed(1214, 18) when (paceTexPoly = '0' and drawMode(8 downto 7) = "01" and spriteHadMiss = '1' and semiPace = '1') else -- gpu-texel-errfast: was 1214
             to_signed(280, 18) when (paceTexPoly = '0' and drawMode(8 downto 7) = "01" and semiPace = '0') else -- gpu-sprite8-refill: common cached rate; gpu-sprite8-texel: was 254
             to_signed(0, 18) when (paceTexPoly = '0' and drawMode(8 downto 7) = "01") else -- gpu-texel-errfast: was 978
             to_signed(589, 18) when (paceTexPoly = '0' and semiPace = '1') else
             to_signed(319, 18);
   kTexelT <= to_signed(0, 18) when (paceTexPoly = '1' and drawMode(8 downto 7) = "00") else
              to_signed(148, 18) when (paceTexPoly = '1' and drawMode(8 downto 7) = "01") else -- gpu-texel-poly8-off: was 1122 (0.5.10's 148)
              to_signed(261, 18) when (paceTexPoly = '1') else -- gpu-texel-errfast: was 0
              to_signed(230, 18) when (paceTexPoly = '0' and drawMode(8 downto 7) = "00") else -- gpu-texel-errfast: was 267
              to_signed(148, 18) when (paceTexPoly = '0' and drawMode(8 downto 7) = "01") else -- gpu-texel-errfast: was 848
              to_signed(122, 18);
   extC <= to_unsigned(656, 11) when paceExtPix = '1' else
           to_unsigned(307, 11) when (paceScanSlot = '1' and paceScanHi = '1') else -- gpu-scan-weight
           to_unsigned(474, 11) when paceScanSlot = '1' else (others => '0'); -- gpu-scan-weight: was 256
   paceK <= to_signed(kSemi, 19) when (stage1_valid = '1' and pipeline_stall = '0' and stage1_texture = '0' and stage1_transparent = '1') else
            to_signed(kChk, 19) when (stage1_valid = '1' and pipeline_stall = '0' and stage1_texture = '0' and semiPace = '1') else -- gpu-mask-x3
            to_signed(kOp, 19) when (stage1_valid = '1' and pipeline_stall = '0' and stage1_texture = '0') else to_signed(0, 19); -- gpu-cost-terms
   -- The largest pixel cost plus the copy charge is 654 + 656.
   paceCost <= unsigned(paceK(10 downto 0)) + extC;
   paceCharge <= resize(texCharge, 19) + signed(resize(paceCost, 19));
   paceTick <= paceDebt when palHold = '1' else paceDebt - 256; -- gpu-pal-drawclk: a held clock pays nothing
   -- gpu-pace-floor-split: floor 0 (suffix 0) and floor -130816 (suffix 1) in parallel; the request state selects last
   paceHigh <= resize(paceTick, 19) + paceCharge;
   paceHighOver <= '1' when (unsigned(paceHigh) > 512 and unsigned(paceHigh) < 131072) else '0';
   paceSelHi0 <= '1' when (paceDebt(17) = '0' and paceDebt(16 downto 8) /= 0) else palHold; -- gpu-pal-drawclk
   paceSelHi1 <= '1' when (paceDebt(17) = '0' or paceDebt(16 downto 9) /= 0) else palHold; -- gpu-pal-drawclk
   paceLow0 <= paceCharge(17 downto 0);
   paceLow1 <= paceCharge(17 downto 0) + to_signed(-130816, 18);
   -- The old high-path sign tests accept 513 through 131071 after the
   -- tick. Above that range the stored 18-bit positive debt wraps.
   -- With either floor, the unsigned borrow and old sign give the clamped sign.
   paceBorrow0 <= '1' when (paceCharge(17) = '0' and paceCharge(16 downto 10) = 0 and
                            (paceCharge(9) = '0' or paceCharge(8 downto 0) = 0)) else '0';
   paceBorrow1 <= '1' when (paceCharge(17) = '0' or
                            (paceCharge(16 downto 10) = 0 and paceCharge(9) = '0' and
                             (paceCharge(8) = '0' or paceCharge(7 downto 0) = 0))) else '0';
   paceNext0 <= paceHigh(17 downto 0) when paceSelHi0 = '1' else paceLow0;
   paceNext1 <= paceHigh(17 downto 0) when paceSelHi1 = '1' else paceLow1;
   paceOver0 <= paceHighOver when paceSelHi0 = '1' else (paceCharge(18) xnor paceBorrow0);
   paceOver1 <= paceHighOver when paceSelHi1 = '1' else (paceCharge(18) xnor paceBorrow1);
   paceFloorOn <= paceActive and not paceIssue;
   paceNext <= paceNext1 when paceFloorOn = '1' else paceNext0;
   paceOverNext <= paceOver1 when paceFloorOn = '1' else paceOver0;
   paceOverOut <= paceOver; -- gpu-v2v-pace
   paceCapOut  <= '1' when paceDebt(17 downto 16) = "01" else '0'; -- gpu-v2v-cap
   paceStall <= paceOn and paceOver; -- gpu-pace-reg (was: paceOn = '1' and paceDebt > 512)
   pipeline_stall <= '1' when (pixelStall = '1' or state /= IDLE or slowdown = '1' or paceStall = '1') else '0';

   requestVRAMEnable <= '1'         when (requestVRAMIdle = '1' and (state = REQUESTTEXTURE or (state = REQUESTPALETTE and fifoOut_idle = '1'))) else '0';
   requestVRAMXPos   <= reqVRAMXPos when ((state = REQUESTTEXTURE or (state = REQUESTPALETTE and fifoOut_idle = '1'))) else (others => '0'); -- gpu-req-hoist: idle applied in gpu.vhd
   requestVRAMYPos   <= reqVRAMYPos when ((state = REQUESTTEXTURE or (state = REQUESTPALETTE and fifoOut_idle = '1'))) else (others => '0'); -- gpu-req-hoist: idle applied in gpu.vhd
   requestVRAMSize   <= reqVRAMSize when ((state = REQUESTTEXTURE or (state = REQUESTPALETTE and fifoOut_idle = '1'))) else (others => '0'); -- gpu-req-hoist: idle applied in gpu.vhd
   requestVRAMRaw    <= '1'         when ((state = REQUESTTEXTURE or (state = REQUESTPALETTE and fifoOut_idle = '1'))) else '0'; -- gpu-req-hoist: the request without the idle input
   
   stage0_u_array(0) <= stage0_u; 
   stage0_u_array(1) <= stage0_u;
   stage0_u_array(2) <= stage0_u11;
   stage0_u_array(3) <= stage0_u11;
   
   stage0_v_array(0) <= stage0_v; 
   stage0_v_array(1) <= stage0_v11;
   stage0_v_array(2) <= stage0_v;
   stage0_v_array(3) <= stage0_v11;

   gfiltermemmult : for i in 0 to 3 generate
   begin
   
      -- Read the value stage0 will have after this rising edge.
      tag_read_address(i) <= next_tag_index(tag_next_u_array(i), tag_next_v_array(i), tag_next_mode)
         when reset = '0' and ce = '1' and pipeline_stall = '0' else tag_addr(i);
      itagram : entity work.pocket_dpram_sdp
      generic map (addr_width => 8, data_width => 18)
      port map (
         clock_a => clk2x, address_a => std_logic_vector(tag_address_a),
         data_a => tag_data_a, wren_a => tag_wren_a,
         clock_b => clk2x, address_b => std_logic_vector(tag_read_address(i)),
         data_b => (others => '0'), wren_b => '0', q_b => tag_ram_q(i)
      );
      -- Mixed-port same-address data is not relied on.
      tag_q_b(i) <= tag_forward_word when tag_forward_valid(i) = '1' else tag_ram_q(i);
      
      -- 64x64 pixel for 4bit mode, 32*64 for 8bit mode, 32*32 for 15 bit mode
      tag_addr(i) <= stage0_textaddr(i)(16 downto 11) & stage0_textaddr(i)(4 downto 3) when drawMode(8) = '0' else 
                  stage0_textaddr(i)(15 downto 11) & stage0_textaddr(i)(5 downto 3);
      
      
      tag_data(i) <= drawMode(8) & stage0_textaddr(i)(19 downto 17) & stage0_textaddr(i)(10 downto 5) when drawMode(8) = '0' else
                     drawMode(8) & stage0_textaddr(i)(19 downto 16) & stage0_textaddr(i)(10 downto 6);
      
      stage0_textaddr(i)(19 downto 11) <= drawMode(4) & stage0_v_array(i);
      stage0_textaddr(i)(0)            <= '0';
      stage0_textaddr(i)(10 downto 1)  <= (drawMode(3 downto 0) & "000000") + stage0_u_array(i)(7 downto 2) when drawMode(8 downto 7) = "00" else
                                          (drawMode(3 downto 0) & "000000") + stage0_u_array(i)(7 downto 1) when drawMode(8 downto 7) = "01" else
                                          (drawMode(3 downto 0) & "000000") + stage0_u_array(i);
      
      icache: entity work.pocket_dpram_sdp
      generic map ( addr_width => 8, data_width => 64)
      port map
      (
         clock_a     => clk2x,
         address_a   => std_logic_vector(cache_address_a),
         data_a      => vram_DOUT,
         wren_a      => cache_wren_a,
         
         clock_b     => clk2x,
         address_b   => std_logic_vector(cache_address_b(i)),
         data_b      => x"0000000000000000",
         wren_b      => '0',
         q_b         => cache_q_b(i)
      );
      
      cache_address_b(i) <= tag_addr_1(i) when (pipeline_stall = '1') else tag_addr(i);
   
      cachehit(i)        <= '1' when (unsigned(tag_q_b(i)(9 downto 0)) = tag_data(i) and unsigned(tag_q_b(i)(17 downto 10)) = tagGeneration) else '0';
   
      stage1_u_mux(i)    <= stage1_u(i)(3 downto 2) when drawMode(8 downto 7) = "00" else
                            stage1_u(i)(2 downto 1) when drawMode(8 downto 7) = "01" else
                            stage1_u(i)(1 downto 0);
   
      texdata_raw(i)     <= cache_q_b(i)(15 downto  0) when (stage1_u_mux(i) = "00") else
                            cache_q_b(i)(31 downto 16) when (stage1_u_mux(i) = "01") else
                            cache_q_b(i)(47 downto 32) when (stage1_u_mux(i) = "10") else
                            cache_q_b(i)(63 downto 48);
      
      -- The bulk CLUT port only writes, and the texel port only reads.
      iCLUTram: entity work.pocket_dpram_sdp
      generic map 
      ( 
         addr_width    => 6,
         data_width    => 64,
         narrow_bits   => 2
      )
      port map
      (
         clock_a     => clk2x,
         address_a   => std_logic_vector(CLUTaddrA),
         data_a      => vram_DOUT,
         wren_a      => CLUTwrenA,
         
         clock_b     => clk2x,
         clken_b     => (not pipeline_stall),
         address_b   => CLUTaddrB(i),
         data_b      => x"0000",
         wren_b      => '0',
         q_b         => CLUTDataB(i)
      );
      
      CLUTaddrB(i) <= x"0" & texdata_raw(i)( 3 downto  0) when (drawMode(7) = '0' and stage1_u(i)(1 downto 0) = "00") else
                      x"0" & texdata_raw(i)( 7 downto  4) when (drawMode(7) = '0' and stage1_u(i)(1 downto 0) = "01") else
                      x"0" & texdata_raw(i)(11 downto  8) when (drawMode(7) = '0' and stage1_u(i)(1 downto 0) = "10") else
                      x"0" & texdata_raw(i)(15 downto 12) when (drawMode(7) = '0' and stage1_u(i)(1 downto 0) = "11") else
                      texdata_raw(i)( 7 downto 0) when (drawMode(7) = '1' and stage1_u(i)(0) = '0') else
                      texdata_raw(i)(15 downto 8);

      texdata_palette(i) <= stage2_texdata(i) when (drawMode(8) = '1') else CLUTDataB(i);                     
          
      colorIgnore(i) <= '1' when (texdata_palette(i) = x"0000") else '0';
          
      texcolor(i,0) <= unsigned(texdata_palette(i)( 4 downto  0));
      texcolor(i,1) <= unsigned(texdata_palette(i)( 9 downto  5));
      texcolor(i,2) <= unsigned(texdata_palette(i)(14 downto 10));
          
   end generate;
   
   cache_wren_a      <= '1' when (vram_DOUT_READY = '1' and state = WAITTEXTURE) else '0';
                     
   CLUTwrenA         <= '1' when (vram_DOUT_READY = '1' and state = WAITPALETTE) else '0';

   filtercolor_alpha <= texdata_palette(0)(15) or texdata_palette(1)(15) or texdata_palette(2)(15) or texdata_palette(3)(15);
   
   useFilter         <= '1' when (stage2_filter = '1' and colorIgnore = "0000") else '0';

   gfilterColormult : for i in 0 to 2 generate
   begin
   
      colormultadds(i) <= resize(colormults(0,i), 15) + resize(colormults(1,i), 15) + resize(colormults(2,i), 15) + resize(colormults(3,i), 15);
      
      filtercolors(i) <= colormultadds(i)(14 downto 7);
      
   end generate;
   

   
   
   pipeline_busy <= pipeline_stall or stage0_valid or stage1_valid or stage2_valid or stage3_valid or stage4_valid or stage5_valid or stage6_valid;
   
   process (clk2x)
      variable selectIndex : integer range 0 to 3;
      variable colorTr     : unsigned(15 downto 0);
      variable colorTg     : unsigned(15 downto 0);
      variable colorTb     : unsigned(15 downto 0);      
      variable shadeBaseR, shadeBaseG, shadeBaseB : unsigned(8 downto 0);
      variable shadeR, shadeG, shadeB : pixel_channel;
      variable ditherOffset          : signed(3 downto 0);
      variable colorBGr    : unsigned(7 downto 0);
      variable colorBGg    : unsigned(7 downto 0);
      variable colorBGb    : unsigned(7 downto 0);
   begin
      if rising_edge(clk2x) then
         
         tag_wren_a    <= '0';
         
         -- must be done here, so it also is effected when ce is off = paused
         if (state = WAITTEXTURE) then
            if (requestVRAMDone = '1') then 
               state <= IDLE; -- gpu-nofilter: cacherequest is always "0000"
            end if;
            if (vram_DOUT_READY = '1') then
               tag_wren_a    <= '1';
            end if;
         end if;
               
         if (state = WAITPALETTE) then
            if (requestVRAMDone = '1') then
               textPalFetchNext <= 0;
               if (textPalFetchNext > 0) then
                  case (textPalFetchNext) is
                     when 3      => reqVRAMSize <= to_unsigned(192, 11);
                     when 2      => reqVRAMSize <= to_unsigned(128, 11);
                     when others => reqVRAMSize <= to_unsigned( 64, 11);
                  end case;
                  state          <= REQUESTPALETTE;
                  reqVRAMXPos    <= (others => '0');
               else
                  state <= IDLE;
               end if;
            end if;
            if (vram_DOUT_READY = '1') then
               CLUTaddrA <= CLUTaddrA + 1;
            end if;
         end if;
         
         
         if (reset = '1') then
         
            state          <= IDLE;
            stage0_valid   <= '0';
            stage1_valid   <= '0';
            stage3_valid   <= '0';
            stage4_valid   <= '0';
            stage5_valid   <= '0';
            stage6_valid   <= '0';
            textPalFetched <= '0';
         
         elsif (ce = '1') then
            
            stage6_valid    <= '0';
            stage6_alphabit <= '0';
            stage6_cb       <= (others => '0');
            stage6_cg       <= (others => '0');
            stage6_cr       <= (others => '0');
            stage6_y        <= (others => '0');
            stage6_x        <= (others => '0');
            
            pipeline_stall_1 <= pipeline_stall;
            
            -- fetch of texture and palette data
            case (state) is
               when IDLE =>
                  reqIdleSeen <= '0'; -- gpu-state-margin
                  if (clearCacheBuffer = '1' and pipeline_busy = '0') then
                     clearCacheBuffer <= '0';
                     if (tagGeneration = x"FF") then
                        tagGeneration <= x"01";
                        clearAddress  <= (others => '0');
                        state         <= CLEARTAGS;
                     else
                        tagGeneration <= tagGeneration + 1;
                     end if;
                  end if;
                  if (clearCacheBuffer = '1' and pipeline_busy = '0' and tagGeneration = x"FF") then
                     null; -- the tag clear runs first; other requests wait for IDLE
                  elsif (textPalReq = '1' and pipeline_busy = '0') then
                     textPalReq     <= '0';
                     state          <= REQUESTPALETTE;
                     CLUTaddrA      <= (others => '0');
                     textPalFetched <= '1';
                     textPalX       <= textPalReqX;
                     textPalY       <= textPalReqY;
                     reqVRAMXPos    <= textPalReqX;
                     reqVRAMYPos    <= textPalReqY;
                     if (drawMode_in(7) = '1') then
                        case to_integer(textPalReqX) is
                           when 960    => reqVRAMSize <= to_unsigned( 64, 11); textPalFetchNext <= 3;
                           when 896    => reqVRAMSize <= to_unsigned(128, 11); textPalFetchNext <= 2;
                           when 832    => reqVRAMSize <= to_unsigned(192, 11); textPalFetchNext <= 1;
                           when others => reqVRAMSize <= to_unsigned(256, 11); textPalFetchNext <= 0;
                        end case;
                     else
                        reqVRAMSize <= to_unsigned(16, 11);
                     end if;
                  -- gpu-nofilter: filter branch removed (stage0_filter is always 0)
                  elsif (stage0_valid = '1' and stage0_texture = '1' and cachehit(0) = '0' and
                         not (pipeline_stall = '1' and stage1_valid = '1' and stage1_texture = '1' and tag_addr_1(0) = tag_addr(0))) then -- gpu-tex-fill-guard
                     state           <= REQUESTTEXTURE;
                     tag_data_a      <= std_logic_vector(tagGeneration) & std_logic_vector(tag_data(0));
                     tag_address_a   <= tag_addr(0);
                     cache_address_a <= tag_addr(0);
                     
                     reqVRAMXPos <= stage0_textaddr(0)(10 downto 1);
                     reqVRAMYPos <= stage0_textaddr(0)(19 downto 11);
                     reqVRAMSize <= to_unsigned(1, 11);
                  end if;
               
               -- gpu-nofilter: REQUESTMORETEXTURE removed (texture filter tied off)
               when REQUESTTEXTURE =>
                  -- cannot wait for fifoOut_idle here as this would kill the performance completly 
                  -- also it's totally unclear what real hardware does when primitives draw into their own texture
                  reqIdleSeen <= requestVRAMIdle; -- gpu-state-margin
                  if (reqIdleSeen = '1') then
                     reqIdleSeen <= '0';
                     state       <= WAITTEXTURE;
                  end if;
               
               when WAITTEXTURE => null; -- handled outside due to ce

               when CLEARTAGS =>
                  tag_wren_a    <= '1';
                  tag_address_a <= clearAddress;
                  tag_data_a    <= (others => '0');
                  clearAddress  <= clearAddress + 1;
                  if (clearAddress = x"FF") then
                     state <= IDLE;
                  end if;
               
               when REQUESTPALETTE =>
                  if (fifoOut_idle = '1') then reqIdleSeen <= requestVRAMIdle; else reqIdleSeen <= '0'; end if; -- gpu-state-margin
                  if (reqIdleSeen = '1') then
                     reqIdleSeen <= '0';
                     state       <= WAITPALETTE;
                  end if;
 
               when WAITPALETTE => null; -- handled outside due to ce
               
            end case;
            
            -- new palette request 
            if (pipeline_busy = '0') then
               drawMode       <= drawMode_in;      
               DrawPixelsMask <= DrawPixelsMask_in;
               SetMask        <= SetMask_in; 
            end if;
            
            if (textPalInNew = '1' and drawMode_in(8) = '0' and (textPalFetched = '0' or textPalInX /= textPalX or textPalInY /= textPalY or palette8bit /= drawMode_in(7) or textPalReq = '1')) then
               textPalReq  <= not noTexture;
               textPalReqX <= textPalInX;
               textPalReqY <= textPalInY;
               palette8bit <= drawMode_in(7);
            end if;
            
            -- clear cache request
            if (clearCacheTexture = '1') then
               clearCacheBuffer <= '1';
            end if;
                        
            if (clearCachePalette = '1') then
               textPalFetched   <= '0';
            end if;
            
            -- gpu-pixel-pace: PS1 cost of each untextured pixel leaving stage 1, one clk2x paid per clk
            -- one clk paid per clk, down to -CREDIT: time spent waiting on memory counts toward the PS1 time
            paceDebt <= paceNext; -- gpu-pace-reg: same value as the pacer's update
            rowEvt <= '0'; -- gpu-cost-terms: the line of each untextured or textured pixel leaving stage 1
            if (stage1_valid = '1' and pipeline_stall = '0') then
               rowLastY <= ('0' & stage1_y);
               if (('0' & stage1_y) /= rowLastY) then rowEvt <= '1'; end if;
            end if;
            if (state = REQUESTTEXTURE) then texPaceReq <= '1'; else texPaceReq <= '0'; end if; -- gpu-tex-pace
            if (pipeline_stall = '0' and stage4_valid = '1' and stage4_texture = '1') then -- gpu-tex-pace
               if (texZero = '1') then texCharge <= kTexelT + texMissPend + costAdd; else texCharge <= kTexel + texMissPend + costAdd; end if; -- gpu-cost-terms, gpu-texel-floor: 15-bit misses (v3)
               texMissPend <= texMissAdd;
            else
               texCharge <= costAdd; -- gpu-cost-terms
               if (texMissPend < 98304) then texMissPend <= texMissPend + texMissAdd; end if; -- gpu-texel-floor: room for several misses

            end if;
            paceOver <= paceOverNext; -- gpu-pace-over (was: paceNext > 512)
            -- slowdown
            if (slowdown = '1') then
               slowdown <= '0';
            elsif (stage1_valid = '1' and drawSlow = '1') then
               slowdown <= '1';
            end if;
            
            -- gpu-mask-term: a pixel the mask drops owes its time; one is paid per free costAdd clock
            if (pipeline_stall_1 = '0' and pipeline_new = '1' and DrawPixelsMask = '1' and vramLineData(15) = '1') then
               maskTex <= pipeline_texture;
               if (maskNow = '0' or maskOwed = 0) then maskOwed <= maskOwed + 1; end if;
            elsif (maskNow = '1' and maskOwed /= 0) then
               maskOwed <= maskOwed - 1;
            end if;
            if (paceSetup(15) = '1') then semiPend <= '1'; elsif (maskNow = '1' and maskOwed = 0) then semiPend <= '0'; end if; -- gpu-line-semi-setup
            -- pixel pipeline
            if (pipeline_stall = '1' and pipeline_stall_1 = '0') then
               stageS_valid         <= pipeline_new and ((not DrawPixelsMask) or (not vramLineData(15)));
               stageS_texture       <= pipeline_texture;
               stageS_transparent   <= pipeline_transparent;
               stageS_rawTexture    <= pipeline_rawTexture; 
               stageS_dithering     <= pipeline_dithering; 
               stageS_x             <= pipeline_x; 
               stageS_y             <= pipeline_y; 
               stageS_cr            <= pipeline_cr;
               stageS_cg            <= pipeline_cg;
               stageS_cb            <= pipeline_cb;
               stageS_u             <= pipeline_u; 
               stageS_v             <= pipeline_v;
               stageS_filter        <= pipeline_filter;
               stageS_u11           <= pipeline_u11;   
               stageS_v11           <= pipeline_v11;                
               stageS_uAcc          <= pipeline_uAcc;   
               stageS_vAcc          <= pipeline_vAcc; 
               stageS_oldPixel      <= vramLineData;
               stageS_oldPixel2     <= vramLineData2;
            end if;
            
            if (pipeline_stall = '0') then
            
               -- stage 0 - receive
               if (pipeline_stall_1 = '1') then
                  stage0_valid         <= stageS_valid;      
                  stage0_texture       <= stageS_texture and (not noTexture);    
                  stage0_transparent   <= stageS_transparent;
                  stage0_rawTexture    <= stageS_rawTexture; 
                  stage0_dithering     <= stageS_dithering; 
                  stage0_x             <= stageS_x;          
                  stage0_y             <= stageS_y;          
                  stage0_cr            <= stageS_cr;         
                  stage0_cg            <= stageS_cg;         
                  stage0_cb            <= stageS_cb;         
                  stage0_u             <= tag_next_u;          
                  stage0_v             <= tag_next_v;   
                  stage0_filter        <= stageS_filter;
                  stage0_u11           <= tag_next_u11;   
                  stage0_v11           <= tag_next_v11;                     
                  stage0_uAcc          <= stageS_uAcc;   
                  stage0_vAcc          <= stageS_vAcc;                     
                  stage0_oldPixel      <= stageS_oldPixel;  
                  stage0_oldPixel2     <= stageS_oldPixel2;  
               else
                  stage0_valid         <= pipeline_new and ((not DrawPixelsMask) or (not vramLineData(15)));
                  stage0_texture       <= pipeline_texture and (not noTexture);    
                  stage0_transparent   <= pipeline_transparent;
                  stage0_rawTexture    <= pipeline_rawTexture; 
                  stage0_dithering     <= pipeline_dithering; 
                  stage0_x             <= pipeline_x; 
                  stage0_y             <= pipeline_y; 
                  stage0_cr            <= pipeline_cr;
                  stage0_cg            <= pipeline_cg;
                  stage0_cb            <= pipeline_cb;
                  stage0_u             <= tag_next_u; 
                  stage0_v             <= tag_next_v;
                  stage0_filter        <= pipeline_filter;
                  stage0_u11           <= tag_next_u11;   
                  stage0_v11           <= tag_next_v11;                   
                  stage0_uAcc          <= pipeline_uAcc;   
                  stage0_vAcc          <= pipeline_vAcc;   
                  stage0_oldPixel      <= vramLineData;
                  stage0_oldPixel2     <= vramLineData2;
               end if;

               -- stage1 - fetch texture
               stage1_valid       <= stage0_valid;      
               stage1_texture     <= stage0_texture;    
               stage1_transparent <= stage0_transparent;
               stage1_rawTexture  <= stage0_rawTexture; 
               stage1_dithering   <= stage0_dithering; 
               stage1_x           <= stage0_x;          
               stage1_y           <= stage0_y;          
               stage1_cr          <= stage0_cr;         
               stage1_cg          <= stage0_cg;         
               stage1_cb          <= stage0_cb; 
               stage1_filter      <= stage0_filter;
               stage1_uAcc        <= stage0_uAcc;
               stage1_vAcc        <= stage0_vAcc;
               stage1_oldPixel2   <= stage0_oldPixel2; 
               for i in 0 to 3 loop
                  stage1_u(i)          <= stage0_u_array(i);
                  tag_addr_1(i)        <= tag_addr(i);
                  -- gpu-nofilter: tag_data_1 / stage0_textaddr_1 copies removed
               end loop;
            
               -- stage 2 - texture palette reading
               stage2_valid       <= stage1_valid;      
               stage2_transparent <= stage1_transparent;
               stage2_texture     <= stage1_texture;    
               stage2_rawTexture  <= stage1_rawTexture; 
               stage2_dithering   <= stage1_dithering; 
               stage2_x           <= stage1_x;          
               stage2_y           <= stage1_y;          
               stage2_cr          <= stage1_cr;         
               stage2_cg          <= stage1_cg;         
               stage2_cb          <= stage1_cb; 
               stage2_filter      <= stage1_filter;
               stage2_oldPixel2   <= stage1_oldPixel2;
               for i in 0 to 3 loop
                  stage2_texdata(i) <= texdata_raw(i);
               end loop;
               
               filtermults(0)     <= (to_unsigned(16#FF#, 9) - resize(stage1_uAcc,9)) + (to_unsigned(16#FF#, 9) - resize(stage1_vAcc,9));
               filtermults(1)     <= (to_unsigned(16#FF#, 9) - resize(stage1_uAcc,9)) +                           resize(stage1_vAcc,9) ;
               filtermults(2)     <=                           resize(stage1_uAcc,9)  + (to_unsigned(16#FF#, 9) - resize(stage1_vAcc,9));
               filtermults(3)     <=                           resize(stage1_uAcc,9)  +                           resize(stage1_vAcc,9) ;
               
               -- stage 3 - calculate texture data from normal path or bilinear filtering
               stage3_valid       <= stage2_valid;      
               stage3_transparent <= stage2_transparent;
               stage3_texture     <= stage2_texture;    
               stage3_rawTexture  <= stage2_rawTexture; 
               stage3_dithering   <= stage2_dithering; 
               stage3_x           <= stage2_x;          
               stage3_y           <= stage2_y;          
               stage3_cr          <= stage2_cr;         
               stage3_cg          <= stage2_cg;         
               stage3_cb          <= stage2_cb; 
               stage3_oldPixel2   <= stage2_oldPixel2;
               stage3_useFilter   <= useFilter;
               stage3_tex_r       <= unsigned(texdata_palette(0)( 4 downto  0));
               stage3_tex_g       <= unsigned(texdata_palette(0)( 9 downto  5));
               stage3_tex_b       <= unsigned(texdata_palette(0)(14 downto 10));
               if (useFilter = '1') then
                  stage3_tex_alpha   <= filtercolor_alpha;
               else
                  stage3_tex_alpha   <= texdata_palette(0)(15);
               end if;
               for i in 0 to 3 loop
                  colormults(i,0) <= filtermults(i) * texcolor(i,0);
                  colormults(i,1) <= filtermults(i) * texcolor(i,1);
                  colormults(i,2) <= filtermults(i) * texcolor(i,2);
               end loop;
               
               -- stage 4 - one additional clock for filtering timing closure
               stage4_valid       <= stage3_valid;     
               stage4_transparent <= stage3_transparent;
               stage4_texture     <= stage3_texture;    
               stage4_rawTexture  <= stage3_rawTexture; 
               stage4_dithering   <= stage3_dithering; 
               -- oldGPU
			   if (oldGPU = '1' and stage3_texture = '1' and stage3_rawTexture = '0') then
			      stage4_cr          <= pocket_hold_cr(7 downto 3) & "000";
                  stage4_cg          <= pocket_hold_cg(7 downto 3) & "000";
                  stage4_cb          <= pocket_hold_cb(7 downto 3) & "000";
               else
                  stage4_cr <= pocket_hold_cr;
                  stage4_cg <= pocket_hold_cg;
                  stage4_cb <= pocket_hold_cb;
               end if;
               stage4_oldPixel2   <= stage3_oldPixel2;   
               stage4_ditherAdd   <= DITHERMATRIX(to_integer(stage3_y(1 downto 0)), to_integer(stage3_x(1 downto 0)));  
               stage4_useFilter   <= stage3_useFilter;
               stage4_tex_alpha   <= pocket_hold_tex_alpha;
               if (stage3_useFilter = '1') then
                  stage4_tex_r       <= filtercolors(0);
                  stage4_tex_g       <= filtercolors(1);
                  stage4_tex_b       <= filtercolors(2);
               else
                  stage4_tex_r       <= pocket_hold_tex_r & "000";      
                  stage4_tex_g       <= pocket_hold_tex_g & "000";      
                  stage4_tex_b       <= pocket_hold_tex_b & "000";      
               end if;           
               
               -- stage 5 - apply blending or raw color
               stage5_valid       <= stage4_valid; 
               stage5_oldPixel2   <= stage4_oldPixel2;               
               colorTr := stage4_tex_r * stage4_cr;
               colorTg := stage4_tex_g * stage4_cg;
               colorTb := stage4_tex_b * stage4_cb;
               if stage4_texture = '1' then
                  shadeBaseR := colorTr(15 downto 7);
                  shadeBaseG := colorTg(15 downto 7);
                  shadeBaseB := colorTb(15 downto 7);
               else
                  shadeBaseR := resize(stage4_cr, shadeBaseR'length);
                  shadeBaseG := resize(stage4_cg, shadeBaseG'length);
                  shadeBaseB := resize(stage4_cb, shadeBaseB'length);
               end if;
               ditherOffset := (others => '0');
               if stage4_dithering = '1' then
                  ditherOffset := to_signed(stage4_ditherAdd, ditherOffset'length);
               end if;
               shadeR := shade_channel(shadeBaseR, ditherOffset);
               shadeG := shade_channel(shadeBaseG, ditherOffset);
               shadeB := shade_channel(shadeBaseB, ditherOffset);
               if (stage4_texture = '1') then
                  stage5_alphacheck <= stage4_tex_alpha;
                  stage5_alphabit   <= stage4_tex_alpha;
                  if (stage4_tex_r(7 downto 3) = 0 and stage4_tex_g(7 downto 3) = 0 and stage4_tex_b(7 downto 3) = 0 and stage4_tex_alpha = '0' and stage4_useFilter = '0') then
                     stage5_valid <= '0';
                  end if;
                  if (stage4_rawTexture = '1') then
                     stage5_cr         <= stage4_tex_r;
                     stage5_cg         <= stage4_tex_g;
                     stage5_cb         <= stage4_tex_b;
                  else
                     stage5_cr <= shadeR;
                     stage5_cg <= shadeG;
                     stage5_cb <= shadeB;
                  end if;
                  if (stage4_useFilter = '0' and render24 = '0') then
                     stage5_cr(2 downto 0) <= "000";
                     stage5_cg(2 downto 0) <= "000";
                     stage5_cb(2 downto 0) <= "000";
                  end if;
               else
                  if (render24 = '1') then
                     stage5_cr         <= stage4_cr;
                     stage5_cg         <= stage4_cg;
                     stage5_cb         <= stage4_cb;
                  else
                     stage5_cr <= shadeR(7 downto 3) & "000";
                     stage5_cg <= shadeG(7 downto 3) & "000";
                     stage5_cb <= shadeB(7 downto 3) & "000";
                  end if;
                  stage5_alphacheck <= '1';
                  stage5_alphabit   <= '0';
               end if;
               
               -- stage 6 - apply alpha
               stage6_valid    <= stage5_valid;   
               stage6_alphabit <= stage5_alphabit or SetMask;
               stage6_x        <= stage5_x;       
               stage6_y        <= stage5_y;       

               if (stage5_transparent = '1' and stage5_alphacheck = '1') then
                  -- also check for mask bit
                  
                  colorBGr  := unsigned(stage5_oldPixel( 4 downto  0)) & "000";
                  colorBGg  := unsigned(stage5_oldPixel( 9 downto  5)) & "000";
                  colorBGb  := unsigned(stage5_oldPixel(14 downto 10)) & "000";
                  if (render24 = '1') then
                     colorBGr(2 downto 0) := unsigned(stage5_oldPixel2( 2 downto  0));
                     colorBGg(2 downto 0) := unsigned(stage5_oldPixel2( 5 downto  3));
                     colorBGb(2 downto 0) := unsigned(stage5_oldPixel2( 8 downto  6));
                  end if;
                  
                  stage6_cr <= std_logic_vector(blend_channel(colorBGr, stage5_cr, drawMode(6 downto 5)));
                  stage6_cg <= std_logic_vector(blend_channel(colorBGg, stage5_cg, drawMode(6 downto 5)));
                  stage6_cb <= std_logic_vector(blend_channel(colorBGb, stage5_cb, drawMode(6 downto 5)));
               else
                  stage6_cr       <= std_logic_vector(stage5_cr);      
                  stage6_cg       <= std_logic_vector(stage5_cg);      
                  stage6_cb       <= std_logic_vector(stage5_cb);     
               end if;
            
            end if; 
         
         end if;
         
      end if;
   end process; 
   
   pixelColor  <= stage6_alphabit & stage6_cb(7 downto 3) & stage6_cg(7 downto 3) & stage6_cr(7 downto 3);
   pixelColor2 <= "0000000" & stage6_cb(2 downto 0) & stage6_cg(2 downto 0) & stage6_cr(2 downto 0);
   pixelAddr   <= stage6_y & stage6_x & '0';
   pixelWrite  <= stage6_valid;


end architecture;





