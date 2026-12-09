// Generated CE/read-address adaptation; original license follows.
/* ----------------------------------------------------------------------------------------------------------------------

PS-FPGA Licenses (DUAL License GPLv2 and commercial license)

This PS-FPGA source code is copyright (C) 2019 Romain PIQUOIS (Laxer3a) and licensed under the GNU General Public License v2.0, 
 and a commercial licensing option.
If you wish to use the source code from PS-FPGA, email laxer3a@hotmail.com for commercial licensing.

See LICENSE file.
---------------------------------------------------------------------------------------------------------------------- */

// ----------------------------------------------------------------------------------------------
//   Microcode RAM/ROM
// ----------------------------------------------------------------------------------------------
`include "GTEDefine.hv"

module PocketGTEMicroCode(
	input					i_clk,
    input i_ce,
	input                   isNewInstr,
	input [5:0]				Instruction,
	input [7:0]				i_PC,
	
	output gteWriteBack		o_writeBack,
	output gteComputeCtrl	o_ctrl,
	output o_lastInstr,
	output o_side   // gte-dpct-lane: DPCT red-subtract side lane
);
	gteComputeCtrl	cmptCtrl;
	gteWriteBack	wb;

	assign o_ctrl		= cmptCtrl;
	assign o_writeBack	= wb;
	
	MCodeEntry currentEntry;   // gte-microcode-narrow: wiring from narrowQ
	// gte-microcode-narrow: the 87-bit entries hold 66 distinct non-constant columns
	// (prepare_gte_microcode_narrow.py): two M10K, the entry rebuilt by wiring
	(* ramstyle = "M10K" *) reg [66:0] narrowROM[255:0];   // gte-dpct-lane: bit 66 = side lane
	reg [66:0] narrowQ;
	
	/*
	always @(*) begin
		currentEntry = microCodeROM[i_PC];
	end
	*/
	// [Only 300 entries in BRAM]
	// [Only 206:0] entries in BRAM if FAST ONLY + counter seperate.
	always @(posedge i_clk) if (i_ce) begin
		narrowQ <= narrowROM[i_PC];
	end
	// gte-tail-forward: last real step of SQR/GPF/GPL/DPCS/DPCL/INTPL/MVMVA cv=2/NCDT/DPCT
	reg lastEarly;
	always @(posedge i_clk) if (i_ce) lastEarly <= (i_PC == 8'd57) | (i_PC == 8'd158) | (i_PC == 8'd174) | (i_PC == 8'd184) | (i_PC == 8'd191) | (i_PC == 8'd234) | (i_PC == 8'd238) | (i_PC == 8'd242) | (i_PC == 8'd246);
	assign currentEntry = {narrowQ[50], narrowQ[49], narrowQ[45], narrowQ[65], narrowQ[64], narrowQ[63], narrowQ[62], narrowQ[61], narrowQ[60], narrowQ[59], narrowQ[41], narrowQ[58], narrowQ[50], narrowQ[49], narrowQ[45], narrowQ[57], narrowQ[56], narrowQ[55], narrowQ[54], narrowQ[53], narrowQ[52], narrowQ[51], narrowQ[41], narrowQ[40], narrowQ[50], narrowQ[49], narrowQ[45], narrowQ[48], narrowQ[47], narrowQ[46], narrowQ[45], narrowQ[44], narrowQ[43], narrowQ[42], narrowQ[41], narrowQ[40], narrowQ[39], narrowQ[38], narrowQ[37], narrowQ[36], narrowQ[35], narrowQ[34], narrowQ[33], narrowQ[32], narrowQ[31], narrowQ[30], narrowQ[29], narrowQ[28], narrowQ[27], 1'b0, narrowQ[26], narrowQ[25], narrowQ[24], narrowQ[23], narrowQ[22], narrowQ[21], narrowQ[17], narrowQ[17], narrowQ[20], narrowQ[8], narrowQ[19], narrowQ[3], narrowQ[18], narrowQ[12], narrowQ[17], narrowQ[16], narrowQ[15], narrowQ[1], narrowQ[14], narrowQ[13], narrowQ[2], narrowQ[11], narrowQ[10], narrowQ[9], narrowQ[12], narrowQ[11], narrowQ[10], narrowQ[9], narrowQ[8], narrowQ[7], narrowQ[6], narrowQ[5], narrowQ[4], narrowQ[3], narrowQ[2], narrowQ[1], narrowQ[0]};


	/*
	MCodeEntry microCodeROM[299:0];
	always @(posedge i_clk) if (i_ce) begin
		currentEntry <= microCodeROM[i_PC];
	end
	*/
	
	initial $readmemh("gte-microcode-narrow/gte_microcode_narrow.hex", narrowROM);
	
	reg isLastEntrySLOW;
	reg isLastEntryFAST;
	always @(*)
	begin
		// Output BRAM value
		cmptCtrl         = currentEntry.ctrlPath;
		wb               = currentEntry.wb;
		isLastEntryFAST  = currentEntry.lastInstrFAST;
	end
	
	assign o_side = narrowQ[66];   // gte-dpct-lane
	assign o_lastInstr = isLastEntryFAST | lastEarly;   // gte-tail-forward
endmodule
