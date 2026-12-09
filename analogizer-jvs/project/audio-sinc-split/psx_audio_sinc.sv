// psx_audio_sinc.sv with each channel's product and running sum in one
// multiply-accumulate (prepare --audio-sinc-mac): acc <= (first ? 0 : acc)
// + sample * coefficient, the form Quartus maps into a DSP block's
// accumulator, instead of fabric product and sum registers and two 41-bit
// adders. The 19-bit coefficient takes +1.0 directly (no unity case).
// Results, their clock and every other output are unchanged
// (run_pocket_audio_sinc.py vectors; run_pocket_audio_sinc_mac.py lockstep).
// Pocket output-rate converter. Guest SPU arithmetic/timing is upstream.
// 128 source taps, 160 phases + endpoint, fine interpolation between phases.
// One stereo result uses 132 clocks; the 48 kHz sink supplies 256 clocks.
// Coefficients: scripts/generate_pocket_audio_coeffs.py, Q17 in 18 bits.
module psx_audio_sinc #(
    parameter COEFFICIENT_FILE = ""
) (
    input wire clk,
    input wire reset,
    input wire append_valid,
    input wire [31:0] append_frame, // {right,left}, signed 16-bit samples
    input wire start,
    input wire [7:0] phase_coarse,  // 0..159
    input wire [15:0] phase_fine,
    output wire ready,
    output reg busy = 1'b0,
    output reg result_valid = 1'b0,
    output reg [31:0] result_frame = 32'b0
);
    // Adjacent phases have opposite parity, so each bank needs one read.
    // Phase 80 keeps its original tap direction and asymmetric rounding.
    (* ramstyle = "M10K", max_depth = 2048 *) reg [17:0] even_table [0:5247];
    (* ramstyle = "M10K", max_depth = 2048 *) reg [17:0] odd_table [0:5119];
    (* ramstyle = "M10K" *) reg [31:0] history [0:127];
    initial $readmemh("audio-sinc-split/coefficient-even.hex18", even_table);
    initial $readmemh("audio-sinc-split/coefficient-odd.hex18", odd_table);

    reg clearing = 1'b1;
    reg [6:0] clear_index = 0;
    // Initially newest==127, so the first append goes into entry 0.
    reg [6:0] newest = 7'd127;
    reg [7:0] phase = 0;
    reg [15:0] fraction = 0;
    reg [7:0] issued = 0;
    wire issue = busy && issued < 8'd128;
    wire reflected = phase >= 8'd80;
    wire [5:0] odd_phase = reflected ? 6'(7'd79 - phase[7:1]) : phase[6:1];
    wire [5:0] even_phase = odd_phase + {5'b0, phase[0] ^ reflected};
    wire [6:0] tap_odd = reflected ? ~issued[6:0] : issued[6:0];
    wire [6:0] tap_even = phase > 8'd80 ? ~issued[6:0] : issued[6:0];
    wire [6:0] history_address = newest - issued[6:0];
    assign ready = !clearing && !busy;

    reg [17:0] even_q, odd_q;
    reg a_is_odd = 1'b0;
    wire [17:0] coefficient_a = a_is_odd ? odd_q : even_q;
    wire [17:0] coefficient_b = a_is_odd ? even_q : odd_q;
    reg [31:0] history_3;
    reg [6:0] tap = 0;   // lab-sinc: issued value of the tap now at valid_2
    reg [6:0] rd = 0;    // audio-sinc-lean: newest - tap (newest is fixed while busy)
    reg valid_1 = 0, valid_2 = 0, valid_3 = 0, valid_4 = 0;
    reg last_1, last_2, last_3, last_4;
    reg first_1, first_2, first_3;
    reg signed [18:0] base_2, coefficient_3;
    reg signed [29:0] interpolation_2;
    reg signed [34:0] acc_left = 0, acc_right = 0;

    // 0x20000 denotes +1.0, never -1.0. It is otherwise unused by this bank.
    function automatic signed [18:0] decode(input [17:0] value);
        decode = value == 18'h20000 ? 19'sd131072 : {value[17], value};
    endfunction
    wire signed [18:0] delta_full = decode(coefficient_b) - decode(coefficient_a);
    wire signed [12:0] delta = delta_full[12:0];
    wire signed [16:0] fraction_signed = {1'b0, fraction};
    function automatic [15:0] quantize(input signed [40:0] value);
        reg signed [40:0] rounded;
        begin
            rounded = value >>> 17;   // audio-sinc-lean: the accumulator starts at 65536
            if (rounded > 41'sd32767) quantize = 16'h7fff;
            else if (rounded < -41'sd32768) quantize = 16'h8000;
            else quantize = rounded[15:0];
        end
    endfunction

    // RAM ports have no asynchronous reset; clearing writes one history word
    // each clock. Appending is forbidden while a result reads the ring.
    always @(posedge clk) begin
        if (clearing) history[clear_index] <= 0;
        else if (append_valid && ready) history[newest + 7'd1] <= append_frame;
        if (valid_2) history_3 <= history[rd];   // lab-sinc: read two clocks after the issue; audio-sinc-lean: rd
        if (issue) begin
            even_q <= even_table[{even_phase, tap_even}];
            odd_q <= odd_table[{odd_phase, tap_odd}];
            a_is_odd <= phase[0];
        end
    end

    always @(posedge clk) begin
        result_valid <= 0;
        if (reset) begin
            clearing <= 1;
            clear_index <= 0;
            newest <= 7'd127;
            busy <= 0;
            issued <= 0;
            valid_1 <= 0;
            valid_2 <= 0;
            valid_3 <= 0;
            valid_4 <= 0;
            result_frame <= 0;
        end else if (clearing) begin
            if (clear_index == 7'd127) clearing <= 0;
            else clear_index <= clear_index + 7'd1;
        end else begin
            if (append_valid && ready) newest <= newest + 7'd1;
            if (start && ready && !append_valid) begin
                busy <= 1;
                phase <= phase_coarse;
                fraction <= phase_fine;
                issued <= 0;
                tap <= 0;
                rd <= newest;   // audio-sinc-lean
            end
            if (issue) issued <= issued + 8'd1;
            if (valid_2) begin tap <= tap + 7'd1; rd <= rd - 7'd1; end   // lab-sinc; audio-sinc-lean
            valid_1 <= issue;
            last_1 <= issued == 8'd127;
            first_1 <= issued == 8'd0;
            first_2 <= first_1;
            first_3 <= first_2;
            valid_2 <= valid_1;
            last_2 <= last_1;
            valid_3 <= valid_2;
            last_3 <= last_2;
            valid_4 <= valid_3;
            last_4 <= last_3;
            if (valid_1) begin
                base_2 <= decode(coefficient_a);
                interpolation_2 <= delta * fraction_signed;
            end
            if (valid_2) begin
                coefficient_3 <= base_2 + ((interpolation_2 + 30'sd32768) >>> 16);
            end
            if (valid_3) begin
                acc_left <= (first_3 ? 41'sd65536 : acc_left) + $signed(history_3[15:0]) * coefficient_3;   // audio-sinc-lean
                acc_right <= (first_3 ? 41'sd65536 : acc_right) + $signed(history_3[31:16]) * coefficient_3;
            end
            if (valid_4) begin
                if (last_4) begin
                    result_frame <= {quantize(acc_right), quantize(acc_left)};
                    result_valid <= 1;
                    busy <= 0;
                end
            end
        end
    end
`ifndef SYNTHESIS
    always @(posedge clk) if (!reset && !clearing) begin
        if (append_valid && !ready) $fatal(1, "Audio history append while busy");
        if (start && (!ready || append_valid || phase_coarse >= 160))
            $fatal(1, "Audio FIR start contract");
        if (valid_1 && delta_full != {{6{delta[12]}}, delta})
            $fatal(1, "Audio coefficient delta overflow");
    end
`endif
endmodule
