-- Component instantiation of GPL-2.0 MiSTer PSX sources; preserve upstream notices.
-- Generated area target; virtual interfaces, no APF or deployment bitstream.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.pJoypad.all;
entity psx_mister_psx_top_resource is
port (
    fast_bios_en : in std_logic;  -- PSXEarly --fast-bios
    turbo_en : in std_logic;  -- PSXEarly --turbo-setting
    clk1x : in std_logic;
    clk2x : in std_logic;
    clk3x : in std_logic;
    clkvid : in std_logic;
    reset : in std_logic;
    isPaused : out std_logic;
      memory_service_ce : out std_logic;
    pause : in std_logic;
    hps_busy : in std_logic;
    biosregion : in std_logic_vector(1 downto 0);
    ram_refresh : out std_logic;
    ram_hint_req : out std_logic; -- ram-read-hint
    ram_hint_adr : out std_logic_vector(24 downto 0);
    ram_hint_x : out std_logic_vector(76 downto 0); -- hint-rowsel
    ram_dataWrite : out std_logic_vector(31 downto 0);
    ram_dataRead32 : in std_logic_vector(31 downto 0);
    ram_Adr : out std_logic_vector(24 downto 0);
    ram_cntDMA : out std_logic_vector(1 downto 0);
    ram_be : out std_logic_vector(3 downto 0);
    ram_rnw : out std_logic;
    ram_ena : out std_logic;
    ram_dma : out std_logic;
    ram_cache : out std_logic;
    ram_done : in std_logic;
    ram_dmafifo_adr : out std_logic_vector(22 downto 0);
    ram_dmafifo_data : out std_logic_vector(31 downto 0);
    ram_dmafifo_empty : out std_logic;
    ram_dmafifo_read : in std_logic;
    cache_wr : in std_logic_vector(3 downto 0);
    cache_data : in std_logic_vector(31 downto 0);
    cache_addr : in std_logic_vector(7 downto 0);
    dma_wr : in std_logic;
    dma_reqprocessed : in std_logic;
    dma_data : in std_logic_vector(31 downto 0);
    ddr3_BUSY : in std_logic;
    ddr3_DOUT : in std_logic_vector(63 downto 0);
    ddr3_DOUT_READY : in std_logic;
    ddr3_BURSTCNT : out std_logic_vector(7 downto 0);
    ddr3_ADDR : out std_logic_vector(27 downto 0);
    ddr3_DIN : out std_logic_vector(63 downto 0);
    ddr3_BE : out std_logic_vector(7 downto 0);
    ddr3_WE : out std_logic;
    ddr3_RD : out std_logic;
    region : in std_logic_vector(1 downto 0);
    region_out : out std_logic_vector(1 downto 0);
    hasCD : in std_logic;
    LIDopen : in std_logic;
    trackinfo_data : in std_logic_vector(31 downto 0);
    trackinfo_addr : in std_logic_vector(8 downto 0);
    trackinfo_write : in std_logic;
    resetFromCD : out std_logic;
    cd_hps_req : out std_logic;
    cd_hps_lba : out std_logic_vector(31 downto 0);
    cd_hps_lba_sim : out std_logic_vector(31 downto 0);
    cd_hps_hint : out std_logic_vector(20 downto 0);   -- cd-host-hint
    cd_hps_ack : in std_logic;
    cd_hps_write : in std_logic;
    cd_hps_data : in std_logic_vector(15 downto 0);
    spuram_dataWrite : out std_logic_vector(31 downto 0);
    spuram_Adr : out std_logic_vector(18 downto 0);
    spuram_be : out std_logic_vector(3 downto 0);
    spuram_rnw : out std_logic;
    spuram_ena : out std_logic;
    spuram_voice : out std_logic_vector(4 downto 0);   -- spu-voice-sets
    spuram_isvoice : out std_logic;   -- spu-voice-sets
    spuram_dataRead : in std_logic_vector(31 downto 0);
    spuram_done : in std_logic;
    memcard_changed : out std_logic;
    saving_memcard : out std_logic;
    memcard1_load : in std_logic;
    memcard2_load : in std_logic;
    memcard_save : in std_logic;
    memcard1_mounted : in std_logic;
    memcard1_available : in std_logic;
    memcard1_rd : out std_logic;
    memcard1_wr : out std_logic;
    memcard1_lba : out std_logic_vector(6 downto 0);
    memcard1_ack : in std_logic;
    memcard1_write : in std_logic;
    memcard1_addr : in std_logic_vector(8 downto 0);
    memcard1_dataIn : in std_logic_vector(15 downto 0);
    memcard1_dataOut : out std_logic_vector(15 downto 0);
    memcard2_mounted : in std_logic;
    memcard2_available : in std_logic;
    memcard2_rd : out std_logic;
    memcard2_wr : out std_logic;
    memcard2_lba : out std_logic_vector(6 downto 0);
    memcard2_ack : in std_logic;
    memcard2_write : in std_logic;
    memcard2_addr : in std_logic_vector(8 downto 0);
    memcard2_dataIn : in std_logic_vector(15 downto 0);
    memcard2_dataOut : out std_logic_vector(15 downto 0);
    isPal : in std_logic;
    hsync : out std_logic;
    vsync : out std_logic;
    hblank : out std_logic;
    vblank : out std_logic;
    dispblank : out std_logic;   -- PSXEarly fill display
    DisplayWidth : out unsigned(10 downto 0);
    DisplayHeight : out unsigned( 9 downto 0);
    DisplayOffsetX : out unsigned( 9 downto 0);
    DisplayOffsetY : out unsigned( 8 downto 0);
    video_ce : out std_logic;
    video_interlace : out std_logic;
    video_r : out std_logic_vector(7 downto 0);
    video_g : out std_logic_vector(7 downto 0);
    video_b : out std_logic_vector(7 downto 0);
    video_isPal : out std_logic;
    video_fbmode : out std_logic;
    video_fb24 : out std_logic;
    video_hResMode : out std_logic_vector(2 downto 0);
    video_frameindex : out std_logic_vector(3 downto 0);
    joypad1_KeyTriangle : in std_logic;
    joypad1_KeyCircle : in std_logic;
    joypad1_KeyCross : in std_logic;
    joypad1_KeySquare : in std_logic;
    joypad1_KeySelect : in std_logic;
    joypad1_KeyStart : in std_logic;
    joypad1_KeyRight : in std_logic;
    joypad1_KeyLeft : in std_logic;
    joypad1_KeyUp : in std_logic;
    joypad1_KeyDown : in std_logic;
    joypad1_KeyR1 : in std_logic;
    joypad1_KeyR2 : in std_logic;
    joypad1_KeyR3 : in std_logic;
    joypad1_KeyL1 : in std_logic;
    joypad1_KeyL2 : in std_logic;
    joypad1_KeyL3 : in std_logic;
    pad_dualshock : in std_logic;
    pad_sticks : in std_logic_vector(31 downto 0);
    pad2_buttons : in std_logic_vector(15 downto 0);
    pad2_present : in std_logic;
    pad2_sticks : in std_logic_vector(31 downto 0);
    joypad1_rumble : out std_logic_vector(15 downto 0);
    joypad2_rumble : out std_logic_vector(15 downto 0);
    joypad3_rumble : out std_logic_vector(15 downto 0);
    joypad4_rumble : out std_logic_vector(15 downto 0);
    padMode : out std_logic_vector(1 downto 0);
    transmitValueSnac : out std_logic_vector(7 downto 0);
    selectedPort1Snac : out std_logic;
    selectedPort2Snac : out std_logic;
    clk9Snac : out std_logic;
    beginTransferSnac : out std_logic;
    snac_port1 : in std_logic;
    snac_port2 : in std_logic;
    irq10Snac_in : in std_logic;
    actionNextSnac_in : in std_logic;
    receiveValidSnac_in : in std_logic;
    ackSnac_in : in std_logic;
    receiveBufferSnac_in : in std_logic_vector(7 downto 0);
    snac_mc : in std_logic := '0';   -- az-snac-full: real cards on SNAC
    sound_out_left : out std_logic_vector(15 downto 0);
    sound_out_right : out std_logic_vector(15 downto 0);
    sound_out_valid : out std_logic;
    sound_running : out std_logic;
    save_trap : in std_logic;
    save_trap_ctx : out std_logic; -- area061-exp1-gate
    save_mode : in std_logic;
    save_cd_freeze : in std_logic;
    save_exp1_addr : out unsigned(12 downto 0);
    save_exp1_write : out std_logic;
    save_exp1_dataWrite : out std_logic_vector(7 downto 0);
    save_exp1_dataRead : in std_logic_vector(7 downto 0);
    save_set_sel : in std_logic_vector(2 downto 0);
    save_set_data : in std_logic_vector(7 downto 0);
    save_timer_flags : out std_logic_vector(11 downto 0);
    save_gpu_ranges : out std_logic_vector(63 downto 0);   -- gp0-wait-bound
    save_cd_state : out std_logic_vector(63 downto 0);
    save_spu_hold : in std_logic;
    save_spu_quiet : out std_logic;
    save_spu_adr : in unsigned(8 downto 0);
    save_spu_wdata : in std_logic_vector(31 downto 0);
    save_spu_rden : in std_logic;
    save_spu_wren : in std_logic;
    save_spu_rdata : out std_logic_vector(31 downto 0);
    save_spuram_req : in std_logic;
    save_spuram_rnw : in std_logic;
    save_spuram_adr : in std_logic_vector(18 downto 0);
    save_spuram_wdata : in std_logic_vector(15 downto 0);
    save_spuram_rdata : out std_logic_vector(15 downto 0);
    save_spuram_done : out std_logic;
    save_mdec_tap : in std_logic;   -- save-mdec-tap
    save_mdec_q : out std_logic_vector(25 downto 0)
);
end entity;
architecture area of psx_mister_psx_top_resource is
    signal joypad1 : joypad_t;
    signal joypad2 : joypad_t;
    signal joypad3 : joypad_t;
    signal joypad4 : joypad_t;
begin
    joypad1.PadPortEnable <= '1';
    joypad1.PadPortDigital <= '0';
    joypad1.PadPortAnalog <= '0';
    joypad1.PadPortMouse <= '0';
    joypad1.PadPortGunCon <= '0';
    joypad1.PadPortNeGcon <= '0';
    joypad1.PadPortJustif <= '0';
    joypad1.PadPortDS <= '1';
    joypad1.PadPortStick <= '0';
    joypad1.PadPortPopn <= '0';
    joypad1.WheelMap <= '0';
    joypad1.ToggleDS <= pad_dualshock;   -- --analog-setting: Digital / Analog level
    joypad1.KeyTriangle <= joypad1_KeyTriangle;
    joypad1.KeyCircle <= joypad1_KeyCircle;
    joypad1.KeyCross <= joypad1_KeyCross;
    joypad1.KeySquare <= joypad1_KeySquare;
    joypad1.KeySelect <= joypad1_KeySelect;
    joypad1.KeyStart <= joypad1_KeyStart;
    joypad1.KeyRight <= joypad1_KeyRight;
    joypad1.KeyLeft <= joypad1_KeyLeft;
    joypad1.KeyUp <= joypad1_KeyUp;
    joypad1.KeyDown <= joypad1_KeyDown;
    joypad1.KeyR1 <= joypad1_KeyR1;
    joypad1.KeyR2 <= joypad1_KeyR2;
    joypad1.KeyR3 <= joypad1_KeyR3;
    joypad1.KeyL1 <= joypad1_KeyL1;
    joypad1.KeyL2 <= joypad1_KeyL2;
    joypad1.KeyL3 <= joypad1_KeyL3;
    joypad1.Analog1X <= signed((not pad_sticks(7)) & pad_sticks(6 downto 0));
    joypad1.Analog1Y <= signed((not pad_sticks(15)) & pad_sticks(14 downto 8));
    joypad1.Analog2X <= signed((not pad_sticks(23)) & pad_sticks(22 downto 16));
    joypad1.Analog2Y <= signed((not pad_sticks(31)) & pad_sticks(30 downto 24));
    joypad2.PadPortEnable <= pad2_present;   -- --pad2: dock controller 2
    joypad2.PadPortDigital <= '0';
    joypad2.PadPortAnalog <= '0';
    joypad2.PadPortMouse <= '0';
    joypad2.PadPortGunCon <= '0';
    joypad2.PadPortNeGcon <= '0';
    joypad2.PadPortJustif <= '0';
    joypad2.PadPortDS <= '1';
    joypad2.PadPortStick <= '0';
    joypad2.PadPortPopn <= '0';
    joypad2.WheelMap <= '0';
    joypad2.ToggleDS <= pad_dualshock;   -- --analog-setting: the menu level, as pad 1
    joypad2.KeyTriangle <= pad2_buttons(6);
    joypad2.KeyCircle <= pad2_buttons(4);
    joypad2.KeyCross <= pad2_buttons(5);
    joypad2.KeySquare <= pad2_buttons(7);
    joypad2.KeySelect <= pad2_buttons(14);
    joypad2.KeyStart <= pad2_buttons(15);
    joypad2.KeyRight <= pad2_buttons(3);
    joypad2.KeyLeft <= pad2_buttons(2);
    joypad2.KeyUp <= pad2_buttons(0);
    joypad2.KeyDown <= pad2_buttons(1);
    joypad2.KeyR1 <= pad2_buttons(9);
    joypad2.KeyR2 <= pad2_buttons(11);
    joypad2.KeyR3 <= pad2_buttons(13);
    joypad2.KeyL1 <= pad2_buttons(8);
    joypad2.KeyL2 <= pad2_buttons(10);
    joypad2.KeyL3 <= pad2_buttons(12);
    joypad2.Analog1X <= signed((not pad2_sticks(7)) & pad2_sticks(6 downto 0));
    joypad2.Analog1Y <= signed((not pad2_sticks(15)) & pad2_sticks(14 downto 8));
    joypad2.Analog2X <= signed((not pad2_sticks(23)) & pad2_sticks(22 downto 16));
    joypad2.Analog2Y <= signed((not pad2_sticks(31)) & pad2_sticks(30 downto 24));
    joypad3.PadPortEnable <= '0';
    joypad3.PadPortDigital <= '0';
    joypad3.PadPortAnalog <= '0';
    joypad3.PadPortMouse <= '0';
    joypad3.PadPortGunCon <= '0';
    joypad3.PadPortNeGcon <= '0';
    joypad3.PadPortJustif <= '0';
    joypad3.PadPortDS <= '0';
    joypad3.PadPortStick <= '0';
    joypad3.PadPortPopn <= '0';
    joypad3.WheelMap <= '0';
    joypad3.ToggleDS <= '0';
    joypad3.KeyTriangle <= '0';
    joypad3.KeyCircle <= '0';
    joypad3.KeyCross <= '0';
    joypad3.KeySquare <= '0';
    joypad3.KeySelect <= '0';
    joypad3.KeyStart <= '0';
    joypad3.KeyRight <= '0';
    joypad3.KeyLeft <= '0';
    joypad3.KeyUp <= '0';
    joypad3.KeyDown <= '0';
    joypad3.KeyR1 <= '0';
    joypad3.KeyR2 <= '0';
    joypad3.KeyR3 <= '0';
    joypad3.KeyL1 <= '0';
    joypad3.KeyL2 <= '0';
    joypad3.KeyL3 <= '0';
    joypad3.Analog1X <= (others=>'0');
    joypad3.Analog1Y <= (others=>'0');
    joypad3.Analog2X <= (others=>'0');
    joypad3.Analog2Y <= (others=>'0');
    joypad4.PadPortEnable <= '0';
    joypad4.PadPortDigital <= '0';
    joypad4.PadPortAnalog <= '0';
    joypad4.PadPortMouse <= '0';
    joypad4.PadPortGunCon <= '0';
    joypad4.PadPortNeGcon <= '0';
    joypad4.PadPortJustif <= '0';
    joypad4.PadPortDS <= '0';
    joypad4.PadPortStick <= '0';
    joypad4.PadPortPopn <= '0';
    joypad4.WheelMap <= '0';
    joypad4.ToggleDS <= '0';
    joypad4.KeyTriangle <= '0';
    joypad4.KeyCircle <= '0';
    joypad4.KeyCross <= '0';
    joypad4.KeySquare <= '0';
    joypad4.KeySelect <= '0';
    joypad4.KeyStart <= '0';
    joypad4.KeyRight <= '0';
    joypad4.KeyLeft <= '0';
    joypad4.KeyUp <= '0';
    joypad4.KeyDown <= '0';
    joypad4.KeyR1 <= '0';
    joypad4.KeyR2 <= '0';
    joypad4.KeyR3 <= '0';
    joypad4.KeyL1 <= '0';
    joypad4.KeyL2 <= '0';
    joypad4.KeyL3 <= '0';
    joypad4.Analog1X <= (others=>'0');
    joypad4.Analog1Y <= (others=>'0');
    joypad4.Analog2X <= (others=>'0');
    joypad4.Analog2Y <= (others=>'0');
    component_core : entity work.psx_top
    port map (
        clk1x => clk1x,
        clk2x => clk2x,
        clk3x => clk3x,
        clkvid => clkvid,
        reset => reset,
        isPaused => isPaused,
        memory_service_ce => memory_service_ce,
        pause => pause,
        hps_busy => hps_busy,
        loadExe => '0',
        exe_initial_pc => (others=>'0'),
        exe_initial_gp => (others=>'0'),
        exe_load_address => (others=>'0'),
        exe_file_size => (others=>'0'),
        exe_stackpointer => (others=>'0'),
        fastboot => fast_bios_en,  -- PSXEarly --fast-bios
        ram8mb => '0',
        TURBO_MEM => turbo_en,  -- PSXEarly --turbo-setting
        TURBO_COMP => turbo_en,  -- PSXEarly --turbo-setting
        TURBO_CACHE => '0',
        TURBO_CACHE50 => '0',
        REPRODUCIBLEGPUTIMING => '0',
        INSTANTSEEK => '0',
        FORCECDSPEED => "000",
        LIMITREADSPEED => '0',
        IGNORECDDMATIMING => '0',
        ditherOff => '0',
        interlaced480pHack => '0',
        showGunCrosshairs => '0',
        enableNeGconRumble => '0',
        fpscountOn => '0',
        cdslowOn => '0',
        testSeek => '0',
        pauseOnCDSlow => '0',
        errorOn => '0',
        LBAOn => '0',
        PATCHSERIAL => '0',
        noTexture => '0',
        textureFilter => "00",
        textureFilterStrength => "00",
        textureFilter2DOff => '0',
        dither24 => '0',
        render24 => '0',
        drawSlow => '0',
        syncVideoOut => '0',
        syncInterlace => '0',
        rotate180 => '0',
        fixedVBlank => '1',  -- PSXEarly --ntsc-fixed-vblank (NTSC only, gpu.vhd)
        vCrop => "00",
        hCrop => '0',
        SPUon => '1',
        SPUIRQTrigger => '0',
        SPUSDRAM => '1',  -- PSXEarly --spu-cached
        REVERBOFF => '0',
        REPRODUCIBLESPUDMA => '0',
        WIDESCREEN => "00",
        oldGPU => '0',
        biosregion => biosregion,
        ram_refresh => ram_refresh,
        ram_hint_req => ram_hint_req,
        ram_hint_adr => ram_hint_adr,
        ram_hint_x => ram_hint_x, -- hint-rowsel
        ram_dataWrite => ram_dataWrite,
        ram_dataRead32 => ram_dataRead32,
        ram_Adr => ram_Adr,
        ram_cntDMA => ram_cntDMA,
        ram_be => ram_be,
        ram_rnw => ram_rnw,
        ram_ena => ram_ena,
        ram_dma => ram_dma,
        ram_cache => ram_cache,
        ram_done => ram_done,
        ram_dmafifo_adr => ram_dmafifo_adr,
        ram_dmafifo_data => ram_dmafifo_data,
        ram_dmafifo_empty => ram_dmafifo_empty,
        ram_dmafifo_read => ram_dmafifo_read,
        cache_wr => cache_wr,
        cache_data => cache_data,
        cache_addr => cache_addr,
        dma_wr => dma_wr,
        dma_reqprocessed => dma_reqprocessed,
        dma_data => dma_data,
        ddr3_BUSY => ddr3_BUSY,
        ddr3_DOUT => ddr3_DOUT,
        ddr3_DOUT_READY => ddr3_DOUT_READY,
        ddr3_BURSTCNT => ddr3_BURSTCNT,
        ddr3_ADDR => ddr3_ADDR,
        ddr3_DIN => ddr3_DIN,
        ddr3_BE => ddr3_BE,
        ddr3_WE => ddr3_WE,
        ddr3_RD => ddr3_RD,
        region => region,
        region_out => region_out,
        hasCD => hasCD,
        fastCD => '0',
        LIDopen => LIDopen,
        trackinfo_data => trackinfo_data,
        trackinfo_addr => trackinfo_addr,
        trackinfo_write => trackinfo_write,
        resetFromCD => resetFromCD,
        cd_hps_req => cd_hps_req,
        cd_hps_lba => cd_hps_lba,
        cd_hps_lba_sim => cd_hps_lba_sim,
        cd_hps_hint => cd_hps_hint,   -- cd-host-hint
        cd_hps_ack => cd_hps_ack,
        cd_hps_write => cd_hps_write,
        cd_hps_data => cd_hps_data,
        spuram_dataWrite => spuram_dataWrite,
        spuram_Adr => spuram_Adr,
        spuram_be => spuram_be,
        spuram_rnw => spuram_rnw,
        spuram_ena => spuram_ena,
        spuram_voice => spuram_voice,   -- spu-voice-sets
        spuram_isvoice => spuram_isvoice,   -- spu-voice-sets
        spuram_dataRead => spuram_dataRead,
        spuram_done => spuram_done,
        memcard_changed => memcard_changed,
        saving_memcard => saving_memcard,
        memcard1_load => memcard1_load,
        memcard2_load => memcard2_load,
        memcard_save => memcard_save,
        memcard1_mounted => memcard1_mounted,
        memcard1_available => memcard1_available,
        memcard1_rd => memcard1_rd,
        memcard1_wr => memcard1_wr,
        memcard1_lba => memcard1_lba,
        memcard1_ack => memcard1_ack,
        memcard1_write => memcard1_write,
        memcard1_addr => memcard1_addr,
        memcard1_dataIn => memcard1_dataIn,
        memcard1_dataOut => memcard1_dataOut,
        memcard2_mounted => memcard2_mounted,
        memcard2_available => memcard2_available,
        memcard2_rd => memcard2_rd,
        memcard2_wr => memcard2_wr,
        memcard2_lba => memcard2_lba,
        memcard2_ack => memcard2_ack,
        memcard2_write => memcard2_write,
        memcard2_addr => memcard2_addr,
        memcard2_dataIn => memcard2_dataIn,
        memcard2_dataOut => memcard2_dataOut,
        videoout_on => '1',
        isPal => isPal,
        pal60 => '0',
        hsync => hsync,
        vsync => vsync,
        hblank => hblank,
        vblank => vblank,
        dispblank => dispblank,
        DisplayWidth => DisplayWidth,
        DisplayHeight => DisplayHeight,
        DisplayOffsetX => DisplayOffsetX,
        DisplayOffsetY => DisplayOffsetY,
        video_ce => video_ce,
        video_interlace => video_interlace,
        video_r => video_r,
        video_g => video_g,
        video_b => video_b,
        video_isPal => video_isPal,
        video_fbmode => video_fbmode,
        video_fb24 => video_fb24,
        video_hResMode => video_hResMode,
        video_frameindex => video_frameindex,
        DSAltSwitchMode => '0',
        joypad1 => joypad1,
        joypad2 => joypad2,
        joypad3 => joypad3,
        joypad4 => joypad4,
        multitap => '0',
        multitapDigital => '0',
        multitapAnalog => '0',
        neGconRumble => '0',
        joypad1_rumble => joypad1_rumble,
        joypad2_rumble => joypad2_rumble,
        joypad3_rumble => joypad3_rumble,
        joypad4_rumble => joypad4_rumble,
        padMode => padMode,
        MouseEvent => '0',
        MouseLeft => '0',
        MouseRight => '0',
        MouseX => (others=>'0'),
        MouseY => (others=>'0'),
        snacPort1 => snac_port1,
        snacPort2 => snac_port2,
        irq10Snac => irq10Snac_in,
        actionNextSnac => actionNextSnac_in,
        receiveValidSnac => receiveValidSnac_in,
        ackSnac => ackSnac_in,
        snacMC => snac_mc,
        receiveBufferSnac => receiveBufferSnac_in,
        transmitValueSnac => transmitValueSnac,
        selectedPort1Snac => selectedPort1Snac,
        selectedPort2Snac => selectedPort2Snac,
        clk9Snac => clk9Snac,
        beginTransferSnac => beginTransferSnac,
        sound_out_left => sound_out_left,
        sound_out_right => sound_out_right,
        sound_out_valid => sound_out_valid,
        sound_running => sound_running,
        increaseSSHeaderCount => '0',
        save_state => '0',
        load_state => '0',
        savestate_number => 0,
        state_loaded => open,
        validSStates => open,
        rewind_on => '0',
        rewind_active => '0',
        cheat_clear => '1',
        cheats_enabled => '0',
        cheat_on => '0',
        cheat_in => (others=>'0'),
        cheats_active => open,
        Cheats_BusAddr => open,
        Cheats_BusRnW => open,
        Cheats_BusByteEnable => open,
        Cheats_BusWriteData => open,
        Cheats_Bus_ena => open,
        Cheats_BusReadData => (others=>'0'),
        Cheats_BusDone => '0',
        save_trap => save_trap,
        save_trap_ctx => save_trap_ctx, -- area061-exp1-gate
        save_mode => save_mode,
        save_cd_freeze => save_cd_freeze,
        save_exp1_addr => save_exp1_addr,
        save_exp1_write => save_exp1_write,
        save_exp1_dataWrite => save_exp1_dataWrite,
        save_exp1_dataRead => save_exp1_dataRead,
        save_set_sel => save_set_sel,
        save_set_data => save_set_data,
        save_timer_flags => save_timer_flags,
        save_gpu_ranges => save_gpu_ranges,
        save_cd_state => save_cd_state,
        save_spu_hold => save_spu_hold,
        save_spu_quiet => save_spu_quiet,
        save_spu_adr => save_spu_adr,
        save_spu_wdata => save_spu_wdata,
        save_spu_rden => save_spu_rden,
        save_spu_wren => save_spu_wren,
        save_spu_rdata => save_spu_rdata,
        save_spuram_req => save_spuram_req,
        save_spuram_rnw => save_spuram_rnw,
        save_spuram_adr => save_spuram_adr,
        save_spuram_wdata => save_spuram_wdata,
        save_spuram_rdata => save_spuram_rdata,
        save_spuram_done => save_spuram_done,
        save_mdec_tap => save_mdec_tap,
        save_mdec_q => save_mdec_q
    );
end architecture;
