source "../repo/references/MIRLO64/platform/pocket/apf_constraints.sdc"
derive_clock_uncertainty
# Handshake data is held through synchronized request/response toggles.
set_false_path -to [get_registers {*|request_sync[0] *|response_sync[0] *|mem_ready74[0] *|status_meta[*]}]
set_false_path -from [get_registers {*|power_reset_n}]
# Only the raw asynchronous assertion into reset synchronizers is exempt.
# Their local shift stages and all state/data recovery paths remain timed.
set_false_path -from [get_registers {*|sys_reset[2]}] -to [get_registers {*|src_reset_pipe[*] *|dst_reset_pipe[*]}]
# loader-cdc-direct: the request payload feeds the consumer's registers directly (held for >= 2 clk1x before d_valid)
set_max_delay 10 -from [get_registers {*|request_payload[*]}]
set_max_delay 10 -from [get_registers {*|response_payload[*]}] -to [get_registers {*|s_rsp_rdata[*] *|s_rsp_error}]
set_min_delay 0 -from [get_registers {*|request_payload[*]}]
set_min_delay 0 -from [get_registers {*|response_payload[*]}] -to [get_registers {*|s_rsp_rdata[*] *|s_rsp_error}]
# External memory timings are audited separately; STA exit is not hardware proof.
# GTE engine registers only change on alternate 2x edges (gte-multicycle).
set_multicycle_path -setup 2 -from [get_registers {*|gte:igte|psx_laxer_mister_adapter:engine|PocketGTEEngine:engine|*}] -to [get_registers {*|gte:igte|psx_laxer_mister_adapter:engine|PocketGTEEngine:engine|*}]
set_multicycle_path -hold 1 -from [get_registers {*|gte:igte|psx_laxer_mister_adapter:engine|PocketGTEEngine:engine|*}] -to [get_registers {*|gte:igte|psx_laxer_mister_adapter:engine|PocketGTEEngine:engine|*}]

# Atomic stereo audio stream; no whole-domain cuts
# Resolve Gray launch registers after legal register replication/merging.
# Gray MSB == binary MSB: both initialize/reset to zero and are assigned the
# same next-pointer bit on precisely the same enabled edges. Quartus may retain
# either name. Only that proven top-bit alias is accepted; losing any lower
# Gray bit, multiple instances or another geometry is an error.
proc pocket_audio_gray_bus {prefix pointer} {
    set gray_pattern [format {%s%s_gray[*]} $prefix $pointer]
    set gray [get_registers $gray_pattern]
    set bits {}
    set instances {}
    foreach_in_collection node $gray {
        set name [get_node_info -name $node]
        set expression [format {^(.*)\|%s_gray\[([0-6])\](~DUPLICATE[0-9]*)?$} $pointer]
        if {![regexp $expression $name ignored instance bit replica]} {
            error "Unrecognized physical audio Gray register: $name"
        }
        lappend bits $bit
        lappend instances $instance
    }
    if {[llength [lsort -unique $instances]] != 1} {error "Ambiguous audio Gray instance"}
    set bits [lsort -integer -unique $bits]
    if {$bits == {0 1 2 3 4 5 6}} {
        puts "AUDIO_GRAY_PHYSICAL $pointer [get_collection_size $gray] logical_bits_7"
        return $gray
    }
    if {$bits != {0 1 2 3 4 5}} {error "Missing audio $pointer Gray bits: $bits"}
    set high_gray [get_registers [format {%s%s_gray[6]} $prefix $pointer]]
    set high_binary [get_registers [format {%s%s_bin[6]} $prefix $pointer]]
    if {[get_collection_size $high_gray] != 0 || [get_collection_size $high_binary] < 1} {
        error "Unproven audio $pointer Gray register removal"
    }
    # Fitter may replicate the retained binary MSB after placement. Its Gray
    # value is still identical on every enabled/reset edge. Admit each copy
    # only after checking the exact register, bit and original instance.
    set expression [format {^(.*)\|%s_bin\[6\](~DUPLICATE[0-9]*)?$} $pointer]
    foreach_in_collection node $high_binary {
        set name [get_node_info -name $node]
        if {![regexp $expression $name ignored instance replica] ||
            $instance ne [lindex $instances 0]} {
            error "Unproven physical audio MSB replica: $name"
        }
    }
    set bus [get_registers [list $gray_pattern [format {%s%s_bin[6]} $prefix $pointer]]]
    if {[get_collection_size $bus] != [expr {[get_collection_size $gray]+[get_collection_size $high_binary]}]} {error "Audio $pointer MSB alias scope mismatch"}
    puts "AUDIO_GRAY_MSB_ALIAS $pointer binary_bit6 physical_copies_[get_collection_size $high_binary]"
    return $bus
}

set audio_wr_gray [pocket_audio_gray_bus {*audio_stream*|} wr]
set audio_wr_gray_meta [get_registers {*audio_stream*|wr_gray_meta[*]}]
if {[get_collection_size $audio_wr_gray_meta] != 7} {error "Missing audio wr_gray_meta bus"}
set audio_rd_gray [pocket_audio_gray_bus {*audio_stream*|} rd]
set audio_rd_gray_meta [get_registers {*audio_stream*|rd_gray_meta[*]}]
if {[get_collection_size $audio_rd_gray_meta] != 7} {error "Missing audio rd_gray_meta bus"}
set_max_delay -from $audio_wr_gray -to $audio_wr_gray_meta 20.0
set_min_delay -from $audio_wr_gray -to $audio_wr_gray_meta 0.0
set_net_delay -max -from $audio_wr_gray -to $audio_wr_gray_meta 20.0
set_max_skew -from $audio_wr_gray -to $audio_wr_gray_meta 20.0
set_max_delay -from $audio_rd_gray -to $audio_rd_gray_meta 20.0
set_min_delay -from $audio_rd_gray -to $audio_rd_gray_meta 0.0
set_net_delay -max -from $audio_rd_gray -to $audio_rd_gray_meta 20.0
set_max_skew -from $audio_rd_gray -to $audio_rd_gray_meta 20.0
set audio_running_meta [get_registers {*audio_stream*|running_meta}]
if {[get_collection_size $audio_running_meta] != 1} {error "Missing audio running_meta"}
set_false_path -to $audio_running_meta
set audio_overflow_meta [get_registers {*audio_stream*|overflow_meta}]
if {[get_collection_size $audio_overflow_meta] != 1} {error "Missing audio overflow_meta"}
set_false_path -to $audio_overflow_meta
set audio_reset_receivers [get_registers {*audio_stream*|src_reset_pipe[*] *audio_stream*|audio_reset_pipe[*]}]
if {[get_collection_size $audio_reset_receivers] != 6} {error "Missing audio reset synchronizers"}
set audio_reset_origin [get_registers {*|audio_guard|reset_async}]
if {[get_collection_size $audio_reset_origin] != 1} {error "Missing registered audio reset origin"}
set_false_path -from $audio_reset_origin -to $audio_reset_receivers
# Meta -> sync, local reset recovery/removal and all same-domain paths remain timed.
set_false_path -to [get_registers {*|audio_guard|lock_meta *|audio_guard|fatal_meta *|audio_fault_meta *|audio_diag_meta[*]}]

# Release boot single-bit synchronizers. Local chains and CPU reset output
# consumers stay timed. Only asynchronous origins into the reset pipe are cut.
set_false_path -to [get_registers {*|*boot_gate*|freeze_meta *|*boot_gate*|ack_meta *|*boot_gate*|lock_meta *|bios_ready_meta}]
set_false_path -from [get_registers {*|*bios_loader*|ready *|*commands*|reset_n *|power_reset_n}] -to [get_registers {*|*boot_gate*|reset_pipe[*]}]

# Independent digital levels: only the first per-button sampling stage is
# asynchronous. The second CPU stage remains timed. No numeric/service bus
# crosses through this exception.
set_false_path -to [get_registers {*|pad_input|keys_meta[*]}]

# New memory single-bit first synchronizer stages only. Numeric payload and
# Gray pointer physical bounds remain a separate timing-closure requirement.
set_false_path -to [get_registers {*|memory_fault_meta *|sys_reset[0] *|mem_reset[0] *|request_ack_sync[0] *|request_sync[0] *|response_sync[0] *|response_ack_sync[0]}]

# gte-m10k: compute-path tables are read on the falling clk2x edge after an
# enabled edge and consumed at the next enabled edge (two edges after the
# address changed), the engine's own multicycle budget.
set_multicycle_path -setup 2 -from [get_keepers {*|gte:igte|psx_laxer_mister_adapter:engine|PocketGTEEngine:engine|PocketGTEComputePath:*|*ram_block*}] -to [get_registers {*|gte:igte|psx_laxer_mister_adapter:engine|PocketGTEEngine:engine|*}]
set_multicycle_path -hold 1 -from [get_keepers {*|gte:igte|psx_laxer_mister_adapter:engine|PocketGTEEngine:engine|PocketGTEComputePath:*|*ram_block*}] -to [get_registers {*|gte:igte|psx_laxer_mister_adapter:engine|PocketGTEEngine:engine|*}]
set_false_path -to [get_registers {*|pad_analog|req_s[0] *|pad_analog|ack_s[0]}]
set_max_delay 13 -from [get_registers {*|pad_analog|hold[*]}]
set_min_delay -13 -from [get_registers {*|pad_analog|hold[*]}]
set_false_path -from [get_registers {*|native_init_count[*]}] -to [get_registers {*|mem_ready74[0] *io_bridge_peripheral:*|spis_word_tx[*]}]
set_false_path -to [get_registers {*|psx_vram_psram:vram|park_m}]

# psx_memcard_slot: synchroniser first stages and held request/response words.
set_false_path -to [get_registers {*|psx_memcard_slot:memcard_slot|s2x_req[0] *|psx_memcard_slot:memcard_slot|s2x_ready[0] *|psx_memcard_slot:memcard_slot|s2x_rack[0] *|psx_memcard_slot:memcard_slot|s74_rst[0] *|psx_memcard_slot:memcard_slot|s74_take[0] *|psx_memcard_slot:memcard_slot|s74_clr[0] *|mc_idle74[0]}]
set_false_path -from [get_registers {*|boot_ready_card}] -to [get_registers {*boot_gate*|reset_pipe[*]}]
set_max_delay 13 -from [get_registers {*|psx_memcard_slot:memcard_slot|req_we_74 *|psx_memcard_slot:memcard_slot|req_addr_74[*] *|psx_memcard_slot:memcard_slot|req_data_74[*] *|psx_memcard_slot:memcard_slot|ready_tgl_74*}] -to [get_registers {*|psx_memcard_slot:memcard_slot|aux_req *|psx_memcard_slot:memcard_slot|busy *|psx_memcard_slot:memcard_slot|checked *|psx_memcard_slot:memcard_slot|fmt_active *|psx_memcard_slot:memcard_slot|fmt_idx[*] *|psx_memcard_slot:memcard_slot|own *|psx_memcard_slot:memcard_slot|ready_seen *|psx_memcard_slot:memcard_slot|req_seen_2x *|psx_memcard_slot:memcard_slot|take_tgl_2x *|psx_memcard_slot:memcard_slot|w0_magic *|psx_memcard_slot:memcard_slot|w0_seen *|psx_vram_psram:vram|* *|psx_vram_x3:vram_x3|*}]
set_min_delay -13 -from [get_registers {*|psx_memcard_slot:memcard_slot|req_we_74 *|psx_memcard_slot:memcard_slot|req_addr_74[*] *|psx_memcard_slot:memcard_slot|req_data_74[*] *|psx_memcard_slot:memcard_slot|ready_tgl_74*}] -to [get_registers {*|psx_memcard_slot:memcard_slot|aux_req *|psx_memcard_slot:memcard_slot|busy *|psx_memcard_slot:memcard_slot|checked *|psx_memcard_slot:memcard_slot|fmt_active *|psx_memcard_slot:memcard_slot|fmt_idx[*] *|psx_memcard_slot:memcard_slot|own *|psx_memcard_slot:memcard_slot|ready_seen *|psx_memcard_slot:memcard_slot|req_seen_2x *|psx_memcard_slot:memcard_slot|take_tgl_2x *|psx_memcard_slot:memcard_slot|w0_magic *|psx_memcard_slot:memcard_slot|w0_seen *|psx_vram_psram:vram|* *|psx_vram_x3:vram_x3|*}]
set_max_delay 13 -from [get_registers {*|psx_vram_psram:vram|* *|psx_vram_x3:vram_x3|*}] -to [get_registers {*|psx_memcard_slot:memcard_slot|bridge_rd_data[*]}]
set_min_delay -13 -from [get_registers {*|psx_vram_psram:vram|* *|psx_vram_x3:vram_x3|*}] -to [get_registers {*|psx_memcard_slot:memcard_slot|bridge_rd_data[*]}]
set_max_delay 13 -from [get_registers {*|psx_vram_psram:vram|aux_dout[*]}] -to [get_registers {*|psx_memcard_slot:memcard_slot|aux_req *|psx_memcard_slot:memcard_slot|busy *|psx_memcard_slot:memcard_slot|checked *|psx_memcard_slot:memcard_slot|fmt_active *|psx_memcard_slot:memcard_slot|fmt_idx[*] *|psx_memcard_slot:memcard_slot|own *|psx_memcard_slot:memcard_slot|ready_seen *|psx_memcard_slot:memcard_slot|req_seen_2x *|psx_memcard_slot:memcard_slot|take_tgl_2x *|psx_memcard_slot:memcard_slot|w0_magic *|psx_memcard_slot:memcard_slot|w0_seen}]
set_min_delay -13 -from [get_registers {*|psx_vram_psram:vram|aux_dout[*]}] -to [get_registers {*|psx_memcard_slot:memcard_slot|aux_req *|psx_memcard_slot:memcard_slot|busy *|psx_memcard_slot:memcard_slot|checked *|psx_memcard_slot:memcard_slot|fmt_active *|psx_memcard_slot:memcard_slot|fmt_idx[*] *|psx_memcard_slot:memcard_slot|own *|psx_memcard_slot:memcard_slot|ready_seen *|psx_memcard_slot:memcard_slot|req_seen_2x *|psx_memcard_slot:memcard_slot|take_tgl_2x *|psx_memcard_slot:memcard_slot|w0_magic *|psx_memcard_slot:memcard_slot|w0_seen}]
set_max_delay 13 -from [get_registers {*|psx_memcard_slot:memcard_slot|*}] -to [get_registers {*|psx_vram_psram:vram|*}]
set_min_delay -13 -from [get_registers {*|psx_memcard_slot:memcard_slot|*}] -to [get_registers {*|psx_vram_psram:vram|*}]

# --vram-full-rate PSRAM VRAM pins
set vram_chip {ic|cpu_pll|general[3].gpll~PLL_OUTPUT_COUNTER|divclk}
create_generated_clock -name cram0_clk_out -source [get_pins $vram_chip] [get_ports {cram0_clk}]
set_output_delay -clock cram0_clk_out -max 2.5 -add_delay [get_ports {cram0_a[*] cram0_dq[*] cram0_adv_n cram0_cre cram0_ce0_n cram0_ce1_n cram0_oe_n cram0_we_n cram0_ub_n cram0_lb_n}]
set_output_delay -clock cram0_clk_out -min -1.5 -add_delay [get_ports {cram0_a[*] cram0_dq[*] cram0_adv_n cram0_cre cram0_ce0_n cram0_ce1_n cram0_oe_n cram0_we_n cram0_ub_n cram0_lb_n}]
set_input_delay -clock cram0_clk_out -max 6.5 -add_delay [get_ports {cram0_dq[*]}]
set_input_delay -clock cram0_clk_out -min 2.0 -add_delay [get_ports {cram0_dq[*]}]
set_multicycle_path -setup 2 -from [get_clocks cram0_clk_out] -to [get_registers {*|psx_vram_psram:vram|dq_r[*]}]
set_multicycle_path -hold 1 -from [get_clocks cram0_clk_out] -to [get_registers {*|psx_vram_psram:vram|dq_r[*]}]
create_generated_clock -name cram1_clk_out -source [get_pins $vram_chip] [get_ports {cram1_clk}]
set_output_delay -clock cram1_clk_out -max 2.5 -add_delay [get_ports {cram1_a[*] cram1_dq[*] cram1_adv_n cram1_cre cram1_ce0_n cram1_ce1_n cram1_oe_n cram1_we_n cram1_ub_n cram1_lb_n}]
set_output_delay -clock cram1_clk_out -min -1.5 -add_delay [get_ports {cram1_a[*] cram1_dq[*] cram1_adv_n cram1_cre cram1_ce0_n cram1_ce1_n cram1_oe_n cram1_we_n cram1_ub_n cram1_lb_n}]
set_input_delay -clock cram1_clk_out -max 6.5 -add_delay [get_ports {cram1_dq[*]}]
set_input_delay -clock cram1_clk_out -min 2.0 -add_delay [get_ports {cram1_dq[*]}]
set_multicycle_path -setup 2 -from [get_clocks cram1_clk_out] -to [get_registers {*|psx_vram_psram:vram|dq_r[*]}]
set_multicycle_path -hold 1 -from [get_clocks cram1_clk_out] -to [get_registers {*|psx_vram_psram:vram|dq_r[*]}]
if {$::TimeQuestInfo(nameofexecutable) eq "quartus_fit"} {
    set_max_delay 9.44 -to [get_registers {*|psx_sdram_ctrl:controller|a[*] *|psx_sdram_ctrl:controller|ba[*] *|psx_sdram_ctrl:controller|cmd[*] *|psx_sdram_ctrl:controller|ncs *|psx_sdram_ctrl:controller|st1[*] *|psx_sdram_ctrl:controller|st2[*] *|psx_sdram_ctrl:controller|st3[*] *|psx_sdram_ctrl:controller|stf[*]}]
    # psram-place-guide (integration): fitter-only; pad the PSRAM output-register hop (p_* -> IOE o_*) for hold
    set_min_delay 0.3 -from [get_registers {*|psx_vram_psram:vram|p_*}] -to [get_registers {*|psx_vram_psram:vram|o_*}]
    set_min_delay 0.3 -from [get_registers {*|psx_vram_x3:vram_x3|rtog *|psx_vram_x3:vram_x3|d_tog *|psx_vram_x3:vram_x3|w_tog}] -to [get_registers {*|psx_vram_x3:vram_x3|rtog_s *|psx_vram_x3:vram_x3|d_tog_s *|psx_vram_x3:vram_x3|w_tog_s}]
    # sdc-guide-irq (area-062): apf blend path bacc -> qb_pre (53.7 MHz setup) and the sdram -> memorymux
    # ch1_publish_word crossing (fast-corner hold) missed on irq1 fits
    set_max_delay 17.0 -from [get_registers {*|psx_apf_video_wide:apf_video|bacc[*]}] -to [get_registers {*|psx_apf_video_wide:apf_video|qb_pre[*]}]
    set_min_delay 0.3 -from [get_registers {*|psx_sdram_ctrl:controller|ch1_publish_word[*]}]
    set_min_delay 0.3 -from [get_registers {*|psx_sdram_ctrl:controller|x_dma_data[*]}]
    # sdc-hold-guide (area-062): vram_x3 read holds into the GPU RAM data-in ports and cd_top sector data into
    # its pack/XA RAMs missed fast-corner hold by up to 0.12 ns on full-chip fits
    set_min_delay 0.3 -from [get_registers {*|psx_vram_x3:vram_x3|rhold0[*] *|psx_vram_x3:vram_x3|rhold1[*]}]
    set_min_delay 0.3 -from [get_registers {*|cd_top:icd_top|sectorBuffers_DataA[*]}]
}

# --static-host-cuts. pause (0x11000018) is written only by the MiSTer-style
# host service, which the Pocket never drives, so it stays at its reset value.
# cd_top's HPS request/LBA/region/reset outputs
# and pausing reach the APF bridge only through the diagnostic service
# readback mux (0x12000xxx), which host tools poll and the core never reads.
set_false_path -from [get_registers {*core_top:ic|pause}] -to [get_registers {*|psx_top:component_core|pausing *|psx_top:component_core|pausing~DUPLICATE* *|psx_top:component_core|pausingSS *|psx_top:component_core|pausingSS~DUPLICATE* *|psx_top:component_core|ce *|psx_top:component_core|ce~DUPLICATE* *|psx_top:component_core|cpuPaused *|psx_top:component_core|cpuPaused~DUPLICATE*}]
# november-pal-cdc: source is host-clock APF state, not a proven static input.
# Only the first real synchronizer stage is asynchronous. Both clk1x stages
# run through guest reset/CE stalls; all later GPU runtime paths stay timed.
set pocket_pal_src [get_registers {*core_top:ic|isPal}]
set pocket_pal_meta [get_registers {*|gpu:igpu|consolePal_meta}]
set pocket_pal_sync [get_registers {*|gpu:igpu|consolePal_sync}]
# sdc-pal-dup: the fitter may duplicate isPal to split its fanout (#4355): check the one logical source; the
# false path below keeps every physical copy
set pocket_pal_original [get_registers -no_duplicates {*core_top:ic|isPal}]
if {[get_collection_size $pocket_pal_original] != 1 || [get_collection_size $pocket_pal_meta] != 1 || [get_collection_size $pocket_pal_sync] != 1} {
    error "November PAL CDC needs exactly one logical host source and unique meta and sync registers"
}
# The pacing duplicate must survive as a distinct same-edge register.
set pocket_pace_pair [get_registers -no_duplicates {*|gpu:igpu|proc_idle *|gpu:igpu|proc_idle_pace}]
if {[get_collection_size $pocket_pace_pair] != 2} {
    error "November pacing needs two distinct master and local-copy registers"
}
set_false_path -from $pocket_pal_src -to $pocket_pal_meta
# The bridge read word: io_bridge_peripheral latches pmp_addr with the last
# address byte and loads spis_word_tx from the read mux four clk_74a edges
# later (ST_READ_0, read_cnt 0..3), with pmp_addr unchanged in between.
set_multicycle_path -setup 4 -from [get_registers {*io_bridge_peripheral:ibs|pmp_addr[*] *io_bridge_peripheral:ibs|pmp_addr[*]~DUPLICATE*}] -to [get_registers {*io_bridge_peripheral:ibs|spis_word_tx[*]}]
set_multicycle_path -hold 3 -from [get_registers {*io_bridge_peripheral:ibs|pmp_addr[*] *io_bridge_peripheral:ibs|pmp_addr[*]~DUPLICATE*}] -to [get_registers {*io_bridge_peripheral:ibs|spis_word_tx[*]}]
set_false_path -from [get_registers {*|cd_top:icd_top|cd_hps_lba[*] *|cd_top:icd_top|cd_hps_lba[*]~DUPLICATE* *|cd_top:icd_top|cd_hps_req* *|cd_top:icd_top|region_out[*] *|cd_top:icd_top|region_out[*]~DUPLICATE* *|cd_top:icd_top|resetFromCD* *|psx_top:component_core|pausing*}] -to [get_registers {*io_bridge_peripheral:ibs|spis_word_tx[*]}]
set_false_path -to [get_registers {*|pad2_input|keys_meta[*]}]
set_false_path -to [get_registers {*|pad2_analog|req_s[0] *|pad2_analog|ack_s[0]}]
set_max_delay 13 -from [get_registers {*|pad2_analog|hold[*]}]
set_min_delay -13 -from [get_registers {*|pad2_analog|hold[*]}]
set_false_path -from [get_registers {*|bios_patch|bios_ready}] -to [get_registers {*|*boot_gate*|reset_pipe[*]}]
set_false_path -to [get_registers {*|disc_settled_sync[0]}]
set_false_path -from [get_registers {*|boot_disc_gate}] -to [get_registers {*|*boot_gate*|reset_pipe[*]}]
set_false_path -to [get_registers {*|disc_menu|disc_meta[*]}]

# The 480i and Screen menu settings cross into the video clock through two-flop synchronizers.
set_false_path -to [get_registers {*|weave_sync[0] *|swap_sync[0] *|video_test_meta[*] *|stretch_sync[0] *|overscan_sync[0] *|deint_sync[0]}]
# psx_cd_stream held payloads (one 74.25 MHz period) and toggle synchronizers.
set_max_delay 13 -from [get_registers {*|disc_stream|m_valid *|disc_stream|m_end[*] *|disc_stream|m_minutes[*] *|disc_stream|m_seconds[*] *|disc_stream|m_ntracks[*] *|disc_stream|m_slot[*] *|disc_stream|resp_buf* *|disc_stream|resp_kind[*] *|disc_stream|req_lba[*] *|disc_stream|sel_slot[*] *|disc_stream|m_present[*] *|disc_stream|m_tb}]
set_min_delay -13 -from [get_registers {*|disc_stream|m_valid *|disc_stream|m_end[*] *|disc_stream|m_minutes[*] *|disc_stream|m_seconds[*] *|disc_stream|m_ntracks[*] *|disc_stream|m_slot[*] *|disc_stream|resp_buf* *|disc_stream|resp_kind[*] *|disc_stream|req_lba[*] *|disc_stream|sel_slot[*] *|disc_stream|m_present[*] *|disc_stream|m_tb}]
set_false_path -to [get_registers {*|disc_stream|h_req_s[0] *|disc_stream|h_done_s[0] *|disc_stream|h_sel_s[0] *|disc_stream|h_mdone_s[0] *|disc_stream|c_resp_s[0] *|disc_stream|c_mount_s[0] *|disc_stream|c_selack_s[0] *|disc_stream|c_pending_s[0] *|disc_stream|h_hint_s[0]}]

# --turbo-setting: the Turbo setting reaches clk1x through two registers.
set_false_path -to [get_registers {*|turbo_sync[0]}]

# --fast-bios: the setting reaches clk1x through two registers.
set_false_path -to [get_registers {*|fast_bios_sync[0]}]

# gpu-poly-vt-multicycle: vt is written only in ISSUE_READ1-3 / SORT_READ1-3 and muldivResult1clk/2clk load only in
# CALCCOLOR2 / CALCTEXTURE2, at least four clk2x edges later (scripts/prepare_gpu_poly_vt_multicycle.py).
set_multicycle_path -setup 2 -from [get_registers {*|gpu_poly:igpu_poly|vt[*]*}] -to [get_registers {*|gpu_poly:igpu_poly|muldivResult1clk[*] *|gpu_poly:igpu_poly|muldivResult2clk[*]}]
set_multicycle_path -hold 1 -from [get_registers {*|gpu_poly:igpu_poly|vt[*]*}] -to [get_registers {*|gpu_poly:igpu_poly|muldivResult1clk[*] *|gpu_poly:igpu_poly|muldivResult2clk[*]}]

# --restart-game: the Restart Game hold reaches psx_boot_gate's reset pipe as reset_n does.
set_false_path -from [get_registers {*|restart_hold}] -to [get_registers {*|*boot_gate*|reset_pipe[*]}]

# psx_save_exp1 (prepare_save_states.py): toggle synchroniser first stages,
# and the request kind / result bit, held from before their toggle until the
# far side has seen it.
set_false_path -to [get_registers {*|psx_save_exp1:save_exp1|s74_fin[0] *|psx_save_exp1:save_exp1|s2x_req[0]}]
set_max_delay 13 -from [get_registers {*|psx_save_exp1:save_exp1|req_load_74 *|psx_save_exp1:save_exp1|fin_ok_2x *|psx_save_exp1:save_exp1|size_pages[*]}]
set_min_delay -13 -from [get_registers {*|psx_save_exp1:save_exp1|req_load_74 *|psx_save_exp1:save_exp1|fin_ok_2x *|psx_save_exp1:save_exp1|size_pages[*]}]
# The copy engine's aux word into psx_vram_x3, as the card slot's (pocket.sdc):
# (vx3-aux-direct: psx_vram_x3 passes the word through; the paths end in psx_vram_psram)
# aux_we/addr/din are set a clk2x or more before own_req rises (cp_word moves
# only with own_req low, the page word cp_q is valid from the edge own_req
# rises on) and held until aux_done; c_aux_* load only after the request has
# crossed into the memory clock. get_keepers: the page RAM's port registers.
set_max_delay 13 -from [get_keepers {*|psx_save_exp1:save_exp1|*}] -to [get_registers {*|psx_vram_psram:vram|*}]
set_min_delay -13 -from [get_keepers {*|psx_save_exp1:save_exp1|*}] -to [get_registers {*|psx_vram_psram:vram|*}]

# save-disc-set: toggle into clk_74a through a synchroniser; the 3-bit value is held
set_false_path -to [get_registers {*|save_disc_set_sync[0]}]
set_false_path -to [get_registers {*|save_cue_grant_sync[0]}]
set_false_path -to [get_registers {*|save_disc_wrong_sync[0]}]
set_max_delay 13 -from [get_registers {*|psx_save_exp1:save_exp1|disc_set[*]}] -to [get_registers {*|disc_setting[*]}]
set_min_delay -13 -from [get_registers {*|psx_save_exp1:save_exp1|disc_set[*]}] -to [get_registers {*|disc_setting[*]}]
# POCKET_VIDEO_SYNC_BEGIN bound_ns=10.0
# scripts/prepare_video_sync_constraints.py: first stages of the video-out engine's register chains
# from the APF video clock into clk1x / clk2x. One-bit levels, the quasi-static fetch size and the
# line number the clk2x side takes four cycles after it changes: bounded instead of waived.
set_max_delay 10.0 -to [get_registers {*|gpu_videoout_async:igpu_videoout_async|videoout_reports_s1.* *|gpu_videoout_async:igpu_videoout_async|allowunpause_s1* *|gpu_videoout_async:igpu_videoout_async|videoout_request_s1.fetch* *|gpu_videoout_async:igpu_videoout_async|videoout_request_s1.lineInNext*}]
set_min_delay -10.0 -to [get_registers {*|gpu_videoout_async:igpu_videoout_async|videoout_reports_s1.* *|gpu_videoout_async:igpu_videoout_async|allowunpause_s1* *|gpu_videoout_async:igpu_videoout_async|videoout_request_s1.fetch* *|gpu_videoout_async:igpu_videoout_async|videoout_request_s1.lineInNext*}]
# POCKET_VIDEO_SYNC_END

# save-readout-hold: psx_memcard_slot's held request words into the save device's rd_seen, sampled
# only while the request is on the aux port (as the slot's own lines above)
set_max_delay 13 -from [get_registers {*|psx_memcard_slot:memcard_slot|req_we_74 *|psx_memcard_slot:memcard_slot|req_addr_74[20]}] -to [get_registers {*|psx_save_exp1:save_exp1|rd_seen}]
set_min_delay -13 -from [get_registers {*|psx_memcard_slot:memcard_slot|req_we_74 *|psx_memcard_slot:memcard_slot|req_addr_74[20]}] -to [get_registers {*|psx_save_exp1:save_exp1|rd_seen}]

# save-checksum: psx_memcard_slot's sticky overflow (clk_74a) into the save device's two-flop synchroniser
set_false_path -to [get_registers {*|psx_save_exp1:save_exp1|s2x_ovf[0]}]
# aux-return (integration): psx_vram_psram's aux_dout (clk3x) is held until the next aux read; psx_save_exp1 (clk2x) samples it
# only on the edge after its aux_done, which psx_vram_x3 returns by a toggle (c_aux_done -> d_tog, next clk3x; d_tog_s, then aux_done:
# two clk2x edges), so the data is stable >= 9.84 + 2 x 14.76 ns before it is used. Same bound as the save_exp1 -> c_aux_* direction.
set_max_delay 13 -from [get_registers {*|psx_vram_psram:vram|aux_dout[*]}] -to [get_keepers {*|psx_save_exp1:save_exp1|*}]
set_min_delay -13 -from [get_registers {*|psx_vram_psram:vram|aux_dout[*]}] -to [get_keepers {*|psx_save_exp1:save_exp1|*}]

# save-readout-end: two-flop synchronisers (psx_cue_mount cmd_busy -> psx_save_exp1, psx_save_exp1 cd_freeze -> psx_cue_mount)
set_false_path -to [get_registers {*|psx_save_exp1:save_exp1|cue_busy_s[0] *|psx_cue_mount:cue_mount|save_hold_s[0]}]
# save-readout-end: psx_memcard_slot's held request words into rd_last, sampled only while the request is on the aux
# port (the same bounds as rd_seen's, save-readout-hold)
set_max_delay 13 -from [get_registers {*|psx_memcard_slot:memcard_slot|req_we_74 *|psx_memcard_slot:memcard_slot|req_addr_74[*]}] -to [get_registers {*|psx_save_exp1:save_exp1|rd_last}]
set_min_delay -13 -from [get_registers {*|psx_memcard_slot:memcard_slot|req_we_74 *|psx_memcard_slot:memcard_slot|req_addr_74[*]}] -to [get_registers {*|psx_save_exp1:save_exp1|rd_last}]

# save-disc-wrong: the cue reader's disc in the drive into clk1x (two flops)
set_false_path -to [get_registers {*|save_cue_disc_sync0[*]}]

# card-flush (#18): psx_memcard_flush level/toggle synchronizers
set_false_path -to [get_registers {*|memcard_flush|wsync[0] *|memcard_flush|en_s[0] *|memcard_flush|hold_s[0]}]

# gte-tail-forward: the GTE read port forwards the pending register write only on enabled
# (alternate) clk2x edges, so compute-path arithmetic reaching gte_readData has
# two clk2x periods, as inside the engine (gte-multicycle).
set_multicycle_path -setup 2 -from [get_registers {*|gte:igte|psx_laxer_mister_adapter:engine|PocketGTEEngine:engine|PocketGTEComputePath:GTEComputePath_inst|*}] -to [get_registers {*|gte:igte|psx_laxer_mister_adapter:engine|gte_readData[*]}]
set_multicycle_path -hold 1 -from [get_registers {*|gte:igte|psx_laxer_mister_adapter:engine|PocketGTEEngine:engine|PocketGTEComputePath:GTEComputePath_inst|*}] -to [get_registers {*|gte:igte|psx_laxer_mister_adapter:engine|gte_readData[*]}]

# vram-x3-rhold2: psx_vram_x3's read word is double-buffered (rhold0/rhold1 by word parity); clk2x samples the next unseen
# word's buffer, which is not written within two words of any edge whose sample is used: no hold requirement.
# vram-x3-dout-comb: ddr_dout is rhold[rtog_d] itself. rhold0/1 are written on the clk3x edge that toggles rtog;
# rtog -> rtog_s is timed to the next clk2x edge (E1) and the word is sampled on E2 = E1 + 1 clk2x: setup 2.
# At E1 the select still names the other buffer (word n-1's), so the hold check moves back one edge: hold 1.
set_multicycle_path -setup -end 2 -from [get_registers {*|psx_vram_x3:vram_x3|rhold0[*] *|psx_vram_x3:vram_x3|rhold1[*]}] -to [get_clocks {ic|cpu_pll|general[1].gpll~PLL_OUTPUT_COUNTER|divclk}]
set_multicycle_path -hold -end 1 -from [get_registers {*|psx_vram_x3:vram_x3|rhold0[*] *|psx_vram_x3:vram_x3|rhold1[*]}] -to [get_clocks {ic|cpu_pll|general[1].gpll~PLL_OUTPUT_COUNTER|divclk}]
# area061-cpu-fwd-mc: cache_data changes only on clk3x edges no cacheReadForwardWord load samples (proof: area-061 proofs-fwdmc)
set_multicycle_path -hold -start 1 -from [get_registers {*|psx_sdram_ctrl:controller|cache_data[*]}] -to [get_registers {*|cpu:icpu|cacheReadForwardWord[*]}]
# area061-analogizer (prepare_pocket_analogizer.SDC at 414019ea)
set_false_path -to [get_registers {*|az_vs_0[*] *|az_cs_0[*]}]
set_false_path -from [get_registers {*|az_video_set[*] *|az_snac_set[*]}]
set_false_path -to [get_registers {*|snac|USER_IN3_1 *|snac|USER_IN4_1 *|snac|USER_IN6_1 *|snac|csync}]
# cd-host-hint: h_hint_s[0] (area, b10 timing)
