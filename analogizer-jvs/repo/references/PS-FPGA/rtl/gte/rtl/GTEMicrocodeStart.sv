// Generated (gte-ps1-table): MicroCodeTiming.inl inlined with PS1 command counts; original license follows.
/* ----------------------------------------------------------------------------------------------------------------------

PS-FPGA Licenses (DUAL License GPLv2 and commercial license)

This PS-FPGA source code is copyright (C) 2019 Romain PIQUOIS (Laxer3a) and licensed under the GNU General Public License v2.0, 
 and a commercial licensing option.
If you wish to use the source code from PS-FPGA, email laxer3a@hotmail.com for commercial licensing.

See LICENSE file.
---------------------------------------------------------------------------------------------------------------------- */

module GTEMicrocodeStart(
	input			isBuggyMVMVA,
	input	[5:0]	Instruction,
	output	[7:0]	StartAddress
	,output  [5:0]   officialCycleCount
);	
	reg [7:0] retAdr;
	reg [5:0] retCount;
	
	// isBuggyMVMVA = FALSE : 2 -> Remap 3, else as is.
	// is
	/*	To simulate the buggy MVMVA instruction, we actually use a different instruction opcode.
		Then, we have a conflict between a "NOP" opcode and "BUGGY MVMVA" opcode slot.
		What we do, is re-route one "NOP" opcode to another opcode and free a slot to avoid conflict.
		
		For standard instruction, if Instruction is  2, it becomes 3 else normal.
		For Buggy MVMVA,             Instruction is 18, it becomes 2.
	 */
	wire       remapp3  = (!isBuggyMVMVA) && (Instruction == 6'd2);
	
	// If invalid MVMVA : 18 becomes 2.
	// If             2 :  2 becomes 3 else as is.
	wire [5:0] remapped = { Instruction[5], (Instruction[4] & (!isBuggyMVMVA)), Instruction[3:1] , Instruction[0] | remapp3 };
	always @(remapped) begin
		case (remapped)
		// Generated with C++ tool.
		`include "MicroCodeStart.inl"
		endcase
		
		case (remapped)
		// Generated with C++ tool.
		/* ----------------------------------------------------------------------------------------------------------------------

PS-FPGA Licenses (DUAL License GPLv2 and commercial license)

This PS-FPGA source code is copyright (C) 2019 Romain PIQUOIS (Laxer3a) and licensed under the GNU General Public License v2.0, 
 and a commercial licensing option.
If you wish to use the source code from PS-FPGA, email laxer3a@hotmail.com for commercial licensing.

See LICENSE file.
---------------------------------------------------------------------------------------------------------------------- */
6'h1 : retCount = 6'd13; // RTPS
6'h2 : retCount = 6'd6; // MVMVA_Buggy
6'h6 : retCount = 6'd6; // NCLIP
6'hc : retCount = 6'd4; // OP
6'h10 : retCount = 6'd6; // DPCS
6'h11 : retCount = 6'd6; // INTPL
6'h12 : retCount = 6'd6; // MVMVA
6'h13 : retCount = 6'd17; // NCDS
6'h14 : retCount = 6'd11; // CDP
6'h16 : retCount = 6'd42; // NCDT
6'h1b : retCount = 6'd15; // NCCS
6'h1c : retCount = 6'd9; // CC
6'h1e : retCount = 6'd12; // NCS
6'h20 : retCount = 6'd28; // NCT
6'h28 : retCount = 6'd3; // SQR
6'h29 : retCount = 6'd6; // DPCL
6'h2a : retCount = 6'd15; // DPCT
6'h2d : retCount = 6'd3; // AVSZ3
6'h2e : retCount = 6'd4; // AVSZ4
6'h30 : retCount = 6'd21; // RTPT
6'h3d : retCount = 6'd3; // GPF
6'h3e : retCount = 6'd3; // GPL
6'h3f : retCount = 6'd37; // NCCT
default: retCount = 6'd0; // UNDEF -> MAP TO NOP

		endcase
	end
	
	assign StartAddress			= retAdr;
	assign officialCycleCount	= retCount;
endmodule
