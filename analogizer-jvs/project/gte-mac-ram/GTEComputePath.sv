// Generated CE/read-address adaptation; original license follows.
/* ----------------------------------------------------------------------------------------------------------------------

PS-FPGA Licenses (DUAL License GPLv2 and commercial license)

This PS-FPGA source code is copyright (C) 2019 Romain PIQUOIS and licensed under the GNU General Public License v2.0, 
 and a commercial licensing option.
If you wish to use the source code from PS-FPGA, email laxer3a [at] hotmail [dot] com for commercial licensing.

See LICENSE file.
---------------------------------------------------------------------------------------------------------------------- */

// ----------------------------------------------------------------------------------------------
//	 Compute Path
// ----------------------------------------------------------------------------------------------
`include "GTEDefine.hv"

module PocketGTEComputePath(
	input					i_clk,
    input i_ce,
	input					i_nRst,

	input					isMVMVA,
	input					WIDE,
	input	gteWriteBack	i_wb,
	input	CTRL			i_instrParam,
	input	gteComputeCtrl	i_computeCtrl,
	input					i_DIP_FIXWIDE,
	input [31:0] i_macReadData,
	input	SgteREG			i_registers,
	input					i_matWr,
	input	[5:0]			i_matWrID,
	input	[31:0]			i_matWrData,
	output	gteCtrl			o_RegCtrl,
	input					i_side,		// gte-dpct-lane: this step also runs the red subtract
	output					o_sideWr,
	output	[15:0]			o_sideIR1,
	output	[2:0]			o_sideFlags
);

// Matrix columns in LUT RAM: unit k reads matrix[mat][row][column k].
(* ramstyle = "M10K, no_rw_check" *) reg [15:0] matRam1 [0:15];
(* ramstyle = "M10K, no_rw_check" *) reg [15:0] matRam2 [0:15];
(* ramstyle = "M10K, no_rw_check" *) reg [15:0] matRam3 [0:15];
reg [15:0] matValid1, matValid2, matValid3;
reg matWe1, matWe2, matWe3;
reg [3:0] matWa1, matWa2, matWa3;
reg [15:0] matWd1, matWd2, matWd3;
always @(*) begin
	matWe1 = 1'b0; matWa1 = 4'd0; matWd1 = 16'd0;
	case (i_matWrID)
		6'h20: begin matWe1 = 1'b1; matWa1 = {2'd0, 2'd0}; matWd1 = i_matWrData[15:0]; end
		6'h21: begin matWe1 = 1'b1; matWa1 = {2'd0, 2'd1}; matWd1 = i_matWrData[31:16]; end
		6'h23: begin matWe1 = 1'b1; matWa1 = {2'd0, 2'd2}; matWd1 = i_matWrData[15:0]; end
		6'h28: begin matWe1 = 1'b1; matWa1 = {2'd1, 2'd0}; matWd1 = i_matWrData[15:0]; end
		6'h29: begin matWe1 = 1'b1; matWa1 = {2'd1, 2'd1}; matWd1 = i_matWrData[31:16]; end
		6'h2B: begin matWe1 = 1'b1; matWa1 = {2'd1, 2'd2}; matWd1 = i_matWrData[15:0]; end
		6'h30: begin matWe1 = 1'b1; matWa1 = {2'd2, 2'd0}; matWd1 = i_matWrData[15:0]; end
		6'h31: begin matWe1 = 1'b1; matWa1 = {2'd2, 2'd1}; matWd1 = i_matWrData[31:16]; end
		6'h33: begin matWe1 = 1'b1; matWa1 = {2'd2, 2'd2}; matWd1 = i_matWrData[15:0]; end
	default: ;
	endcase
	matWe2 = 1'b0; matWa2 = 4'd0; matWd2 = 16'd0;
	case (i_matWrID)
		6'h20: begin matWe2 = 1'b1; matWa2 = {2'd0, 2'd0}; matWd2 = i_matWrData[31:16]; end
		6'h22: begin matWe2 = 1'b1; matWa2 = {2'd0, 2'd1}; matWd2 = i_matWrData[15:0]; end
		6'h23: begin matWe2 = 1'b1; matWa2 = {2'd0, 2'd2}; matWd2 = i_matWrData[31:16]; end
		6'h28: begin matWe2 = 1'b1; matWa2 = {2'd1, 2'd0}; matWd2 = i_matWrData[31:16]; end
		6'h2A: begin matWe2 = 1'b1; matWa2 = {2'd1, 2'd1}; matWd2 = i_matWrData[15:0]; end
		6'h2B: begin matWe2 = 1'b1; matWa2 = {2'd1, 2'd2}; matWd2 = i_matWrData[31:16]; end
		6'h30: begin matWe2 = 1'b1; matWa2 = {2'd2, 2'd0}; matWd2 = i_matWrData[31:16]; end
		6'h32: begin matWe2 = 1'b1; matWa2 = {2'd2, 2'd1}; matWd2 = i_matWrData[15:0]; end
		6'h33: begin matWe2 = 1'b1; matWa2 = {2'd2, 2'd2}; matWd2 = i_matWrData[31:16]; end
	default: ;
	endcase
	matWe3 = 1'b0; matWa3 = 4'd0; matWd3 = 16'd0;
	case (i_matWrID)
		6'h21: begin matWe3 = 1'b1; matWa3 = {2'd0, 2'd0}; matWd3 = i_matWrData[15:0]; end
		6'h22: begin matWe3 = 1'b1; matWa3 = {2'd0, 2'd1}; matWd3 = i_matWrData[31:16]; end
		6'h24: begin matWe3 = 1'b1; matWa3 = {2'd0, 2'd2}; matWd3 = i_matWrData[15:0]; end
		6'h29: begin matWe3 = 1'b1; matWa3 = {2'd1, 2'd0}; matWd3 = i_matWrData[15:0]; end
		6'h2A: begin matWe3 = 1'b1; matWa3 = {2'd1, 2'd1}; matWd3 = i_matWrData[31:16]; end
		6'h2C: begin matWe3 = 1'b1; matWa3 = {2'd1, 2'd2}; matWd3 = i_matWrData[15:0]; end
		6'h31: begin matWe3 = 1'b1; matWa3 = {2'd2, 2'd0}; matWd3 = i_matWrData[15:0]; end
		6'h32: begin matWe3 = 1'b1; matWa3 = {2'd2, 2'd1}; matWd3 = i_matWrData[31:16]; end
		6'h34: begin matWe3 = 1'b1; matWa3 = {2'd2, 2'd2}; matWd3 = i_matWrData[15:0]; end
	default: ;
	endcase
end
always @(posedge i_clk) if (i_ce)
begin
	if (i_nRst == 1'b0) begin
		matValid1 <= 16'd0; matValid2 <= 16'd0; matValid3 <= 16'd0;
	end else if (i_matWr) begin
		if (matWe1) begin matRam1[matWa1] <= matWd1; matValid1[matWa1] <= 1'b1; end
		if (matWe2) begin matRam2[matWa2] <= matWd2; matValid2[matWa2] <= 1'b1; end
		if (matWe3) begin matRam3[matWa3] <= matWd3; matValid3[matWa3] <= 1'b1; end
	end
end
wire [1:0] matSel1 = isMVMVA ? i_instrParam.mx : i_computeCtrl.sel1.mat;
wire [1:0] matSel2 = isMVMVA ? i_instrParam.mx : i_computeCtrl.sel2.mat;
wire [1:0] matSel3 = isMVMVA ? i_instrParam.mx : i_computeCtrl.sel3.mat;
wire [3:0] matAddr1 = {matSel1, i_computeCtrl.sel1.selLeft[1:0]};
wire [3:0] matAddr2 = {matSel2, i_computeCtrl.sel2.selLeft[1:0]};
wire [3:0] matAddr3 = {matSel3, i_computeCtrl.sel3.selLeft[1:0]};
wire [15:0] matQ1 = matRam1_q;   // gte-valid-sweep
wire [15:0] matQ2 = matRam2_q;   // gte-valid-sweep
wire [15:0] matQ3 = matRam3_q;   // gte-valid-sweep

// Translation/background/far-colour/offset vectors in LUT RAM (gte-add-table).
(* ramstyle = "M10K, no_rw_check" *) reg [31:0] addRam [0:15];
reg [15:0] addValid;
reg addWe; reg [3:0] addWa;
always @(*) begin
	addWe = 1'b0; addWa = 4'd0;
	case (i_matWrID)
	6'h25: begin addWe = 1'b1; addWa = 4'd0; end
	6'h26: begin addWe = 1'b1; addWa = 4'd1; end
	6'h27: begin addWe = 1'b1; addWa = 4'd2; end
	6'h2D: begin addWe = 1'b1; addWa = 4'd4; end
	6'h2E: begin addWe = 1'b1; addWa = 4'd5; end
	6'h2F: begin addWe = 1'b1; addWa = 4'd6; end
	6'h35: begin addWe = 1'b1; addWa = 4'd8; end
	6'h36: begin addWe = 1'b1; addWa = 4'd9; end
	6'h37: begin addWe = 1'b1; addWa = 4'd10; end
	6'h38: begin addWe = 1'b1; addWa = 4'd12; end
	6'h39: begin addWe = 1'b1; addWa = 4'd13; end
	6'h3C: begin addWe = 1'b1; addWa = 4'd14; end
	default: ;
	endcase
end
always @(posedge i_clk) if (i_ce)
begin
	if (i_nRst == 1'b0) addValid <= 16'd0;
	else if (i_matWr && addWe) begin addRam[addWa] <= i_matWrData; addValid[addWa] <= 1'b1; end
end
wire [3:0] addSelEff = isMVMVA && (i_computeCtrl.addSel.sel != 4'd3) ? {2'd0, i_instrParam.cv} : i_computeCtrl.addSel.sel;
wire [1:0] addClass  = (addSelEff == 4'd8) ? 2'd3 : addSelEff[1:0];
wire [1:0] addComp   = (i_computeCtrl.addSel.id == 2'd0) ? 2'd0 : (i_computeCtrl.addSel.id == 2'd1) ? 2'd1 : 2'd2;
reg pside;   // gte-dpct-lane: the side step, one engine step later
wire [3:0] addAddr   = pside ? 4'b1000 : {addClass, addComp};   // gte-dpct-lane: RFC on the idle add-table port
wire [31:0] addQ     = addRam_q;   // gte-valid-sweep

// Input vectors V0-V2 in LUT RAM, one 4 x 16 table per SelPath unit (gte-vector-ram).
(* ramstyle = "M10K, no_rw_check" *) reg [15:0] vecRam1 [0:3];
(* ramstyle = "M10K, no_rw_check" *) reg [15:0] vecRam2 [0:3];
(* ramstyle = "M10K, no_rw_check" *) reg [15:0] vecRam3 [0:3];
reg [3:0] vecValid1, vecValid2, vecValid3;
// MTC2 0/2/4 write VXYn (X low, Y high), 1/3/5 write VZn.
wire       vecXY = i_matWr && (i_matWrID <= 6'h05) && !i_matWrID[0];
wire       vecZ  = i_matWr && (i_matWrID <= 6'h05) &&  i_matWrID[0];
wire [1:0] vecWa = i_matWrID[2:1];
always @(posedge i_clk) if (i_ce)
begin
	if (i_nRst == 1'b0) begin
		vecValid1 <= 4'd0; vecValid2 <= 4'd0; vecValid3 <= 4'd0;
	end else begin
		if (vecXY) begin vecRam1[vecWa] <= i_matWrData[15:0]; vecValid1[vecWa] <= 1'b1;
		                 vecRam2[vecWa] <= i_matWrData[31:16]; vecValid2[vecWa] <= 1'b1; end
		if (vecZ)  begin vecRam3[vecWa] <= i_matWrData[15:0]; vecValid3[vecWa] <= 1'b1; end
	end
end
wire [1:0] vecSel1 = isMVMVA ? i_instrParam.vec : i_computeCtrl.sel1.vcompo;
wire [1:0] vecSel2 = isMVMVA ? i_instrParam.vec : i_computeCtrl.sel2.vcompo;
wire [1:0] vecSel3 = isMVMVA ? i_instrParam.vec : i_computeCtrl.sel3.vcompo;
wire [15:0] vecQ1 = vecRam1_q;   // gte-valid-sweep
wire [15:0] vecQ2 = vecRam2_q;   // gte-valid-sweep
wire [15:0] vecQ3 = vecRam3_q;   // gte-valid-sweep

// Falling-edge block RAM reads (gte-m10k): the addresses only change on
// enabled (alternate) clk2x edges, so each read holds until the next one.
reg [15:0] matRam1_q;
always @(negedge i_clk) matRam1_q <= matRam1[matAddr1];
reg [15:0] matRam2_q;
always @(negedge i_clk) matRam2_q <= matRam2[matAddr2];
reg [15:0] matRam3_q;
always @(negedge i_clk) matRam3_q <= matRam3[matAddr3];
reg [31:0] addRam_q;
always @(negedge i_clk) addRam_q <= addRam[addAddr];
reg [15:0] vecRam1_q;
always @(negedge i_clk) vecRam1_q <= vecRam1[vecSel1];
reg [15:0] vecRam2_q;
always @(negedge i_clk) vecRam2_q <= vecRam2[vecSel2];
reg [15:0] vecRam3_q;
always @(negedge i_clk) vecRam3_q <= vecRam3[vecSel3];

wire signed [43:0]	outAddSel;
wire signed [34:0]	outSel1,outSel2,outSel3;

reg [15:0] TMP1,TMP2,TMP3;

wire [7:0] colR = i_computeCtrl.selCol0 ? i_registers.CRGB0.r : i_registers.CRGB.r;
wire [7:0] colG = i_computeCtrl.selCol0 ? i_registers.CRGB0.g : i_registers.CRGB.g;
wire [7:0] colB = i_computeCtrl.selCol0 ? i_registers.CRGB0.b : i_registers.CRGB.b;

wire [16:0] divRes;

// Handle special weird case of OP() instruction. Use IR0 path to inject IR in various order.
reg [15:0] selIR0_1,selIR0_2,selIR0_3;
always @(*) begin
	case (i_computeCtrl.selOpInstr)
	// Standard : IR0 is mapped to everybody.
	2'd0:	 begin selIR0_1 = i_registers.IR0;     selIR0_2 = i_registers.IR0;		selIR0_3 = i_registers.IR0; end
	// Step 1 OP() : IR3 to unit2, IR2 to unit3.
	2'd1:	 begin selIR0_1 = i_registers.IR0;     selIR0_2 = i_registers.IR3;		selIR0_3 = i_registers.IR2; end
	// Step 2 OP() : TMP3 to unit1, TMP1 to unit3 
	2'd2:	 begin selIR0_1 = TMP3;			       selIR0_2 = i_registers.IR0; 		selIR0_3 = TMP1;			end
	// Step 3 OP() : 
	default: begin selIR0_1 = TMP2;			       selIR0_2 = TMP1;					selIR0_3 = i_registers.IR0; end
	endcase
end

wire [15:0] minusR = {4'd15, ~i_registers.CRGB.r, 4'd15} + 16'd1;

GTESelPath SelMuxUnit1 (
  .ctrl	   (i_computeCtrl.sel1),

  .isMVMVA (isMVMVA),
  .vec	   (i_instrParam.vec),
  .mx	   (i_instrParam.mx),
  .WIDE	   (WIDE),

  .MAT0_C0 (matQ1),
  .MAT0_C1 (matQ1),
  .MAT0_C2 (matQ1),

  .MAT1_C0 (matQ1),
  .MAT1_C1 (matQ1),
  .MAT1_C2 (matQ1),
  
  .MAT2_C0 (matQ1),
  .MAT2_C1 (matQ1),
  .MAT2_C2 (matQ1),

  .MAT3_C0 (minusR),
  .MAT3_C1 (i_registers.R13),
  .MAT3_C2 (i_registers.R22),
  
  .SX	   (i_registers.SX0),
  .SYA	   (i_registers.SY1),
  .SYB	   (i_registers.SY2),
  
  .color   (colR),
  .IRn     (i_registers.IR1),
  .SZ      (i_registers.SZ1),
  .DQA     (i_registers.DQA),
  .HS3Z    (divRes),
  .V0c     (vecQ1),
  .V1c     (vecQ1),
  .V2c     (vecQ1),
  .tmpReg  (TMP1),
  .Z3      (i_registers.ZSF3),
  .Z4      (i_registers.ZSF4),
  .IR0     (selIR0_1),
  .outstuff(outSel1)
);

GTESelPath SelMuxUnit2 (
  .ctrl	   (i_computeCtrl.sel2),

  .isMVMVA (isMVMVA),
  .vec	   (i_instrParam.vec),
  .mx	   (i_instrParam.mx),
  .WIDE	   (WIDE),

  .MAT0_C0 (matQ2),
  .MAT0_C1 (matQ2),
  .MAT0_C2 (matQ2),
  
  .MAT1_C0 (matQ2),
  .MAT1_C1 (matQ2),
  .MAT1_C2 (matQ2),
  
  .MAT2_C0 (matQ2),
  .MAT2_C1 (matQ2),
  .MAT2_C2 (matQ2),
  
  .MAT3_C0 ({4'd0, i_registers.CRGB.r, 4'd0}),
  .MAT3_C1 (i_registers.R13),
  .MAT3_C2 (i_registers.R22),

  .SX	   (i_registers.SX1),
  .SYA	   (i_registers.SY2),
  .SYB	   (i_registers.SY0),
  
  .color   (colG),
  .IRn     (i_registers.IR2),
  .SZ      (i_registers.SZ2),
  .DQA     (16'd0), // DQA not used in SEL2.
  .HS3Z    (divRes),
  .V0c     (vecQ2),
  .V1c     (vecQ2),
  .V2c     (vecQ2),
  .tmpReg  (TMP2),
  .Z3      (i_registers.ZSF3),
  .Z4      (i_registers.ZSF4),
  .IR0     (selIR0_2),
  .outstuff(outSel2)
);

GTESelPath SelMuxUnit3 (
  .ctrl	   (i_computeCtrl.sel3),

  .isMVMVA (isMVMVA),
  .vec	   (i_instrParam.vec),
  .mx	   (i_instrParam.mx),
  .WIDE	   (1'b0),
  
  .MAT0_C0 (matQ3),
  .MAT0_C1 (matQ3),
  .MAT0_C2 (matQ3),
  
  .MAT1_C0 (matQ3),
  .MAT1_C1 (matQ3),
  .MAT1_C2 (matQ3),
  
  .MAT2_C0 (matQ3),
  .MAT2_C1 (matQ3),
  .MAT2_C2 (matQ3),
  
  .MAT3_C0 (i_registers.IR0),
  .MAT3_C1 (i_registers.R13),
  .MAT3_C2 (i_registers.R22),
  
  .SX	   (i_registers.SX2),
  .SYA	   (i_registers.SY0),
  .SYB	   (i_registers.SY1),
  
  .color   (colB),
  .IRn     (i_registers.IR3),
  .SZ      (i_registers.SZ3),
  .DQA     (16'd0), // DQA not used in SEL3.
  .HS3Z    (17'd0),
  .V0c     (vecQ3),
  .V1c     (vecQ3),
  .V2c     (vecQ3),
  .tmpReg  (TMP3),
  .Z3      (i_registers.ZSF3),
  .Z4      (i_registers.ZSF4),
  .IR0     (selIR0_3),
  .outstuff(outSel3)
);

reg signed [ 8:0] colSide;
reg signed [15:0] PrevSide;
always @(*) begin
	case (i_computeCtrl.addSel.id)
	2'd0	: begin PrevSide = TMP1; colSide = { 1'b0, i_registers.CRGB.r }; end
	2'd1	: begin PrevSide = TMP2; colSide = { 1'b0, i_registers.CRGB.g }; end
	default : begin PrevSide = TMP3; colSide = { 1'b0, i_registers.CRGB.b }; end
	endcase
end

wire signed [23:0] specialRGBMulTMP = PrevSide * colSide;

GTESelAddPath selAddInst (
	.ctrl		(i_computeCtrl.addSel),
	
	.i_SF		(i_instrParam.sf),
	.isMVMVA	(isMVMVA),
	.cv			(i_instrParam.cv),

	.TRX		(addQ),
	.TRY		(addQ),
	.TRZ		(addQ),

	.RBK		(addQ),
	.GBK		(addQ),
	.BBK		(addQ),

	.RFC		(addQ),
	.GFC		(addQ),
	.BFC		(addQ),

	.MAC1		(i_macReadData),
	.MAC2		(i_macReadData),
	.MAC3		(i_macReadData),

	.OF0		(addQ),
	.OF1		(addQ),
	.DQB		(addQ),
	
	.NCDS_CDP_DPCL_Special	(specialRGBMulTMP),

	.R			(colR),
	.G			(colG),
	.B			(colB),

	.TMP1		(TMP1),
	.TMP2		(TMP2),
	.TMP3		(TMP3),

	.SZ0		(i_registers.SZ0),
	.ZFS4		(i_registers.ZSF4),
	
	.outstuff(outAddSel)
);

// HW Timing TRICK :
// - Cycle 0 : Compute value to put to Z Stack (Z Component done first !)
// - Cycle 1 : Z Stack updated. (Div compute first part)
// - Cycle 2 : Fast Div Pipeline (Div pipeline to second part)
// - Cycle 3 : Value output of pipeline !!!!
// NOW : SZ3 and H won't change from Cycle 1+, so no need to save values !
wire		divOverflow;
PocketGTEFastDiv GTEFastDiv_Inst(
	.i_clk		(i_clk),
    .i_ce(i_ce),
	.h			(i_registers.H),	// Dividend
	.z3			(i_registers.SZ3),	// Divisor
	.divRes		(divRes),			// Result
	.overflow	(divOverflow)		// Overflow bit
);

// Seperate sum because we will have intermediate flag check.

//---------------------- If pipeline HERE, reaches 52.01 Mhz
// gte-product-fold: raw product (DSP output register) and its negate select
reg	 [2:0]			pnegSel;
reg	 [34:0]			outSel1_p;
reg	 [34:0]			outSel2_p;
reg	 [34:0]			outSel3_p;
reg	 signed [43:0]	outAddSel_p;

// All pipelined Control signals.
reg					pcheck44Local, puseStoreFull,pisIRnCheckUseLM,plmFalseForIR3Saturation,pcheck44Global,puseSFWrite32,pcheckIRn,pcheckColor,pcheckOTZ,pcheckDIV,pcheck32Global,pcheckXY,pX0_or_Y1,pcheckIR0,pwrTMP1,pwrTMP2,pwrTMP3,pstoreFull;
reg [1:0]			pmaskID;

// Trick, write that occurs at the beginning of the instruction, not after the pipeline. (BACKUP)
wire				assignIRtoTMP = i_computeCtrl.assignIRtoTMP;

always @(posedge i_clk) if (i_ce) begin
	outSel1_p					<= outSel1;
	outSel2_p					<= outSel2;
	outSel3_p					<= outSel3;
	pnegSel						<= i_computeCtrl.negSel;
	outAddSel_p					<= outAddSel;
	
	// Post Pipeline signal control.
	// MICROCODE Could perform the shift, but prefer now to have 'easy' hardware for debug.
	pcheck44Local				<= i_computeCtrl.check44Local;
	puseStoreFull				<= i_computeCtrl.useStoreFull;
	pisIRnCheckUseLM			<= i_computeCtrl.isIRnCheckUseLM;
	plmFalseForIR3Saturation	<= i_computeCtrl.lmFalseForIR3Saturation;
	pcheck44Global				<= i_computeCtrl.check44Global;
	puseSFWrite32				<= i_computeCtrl.useSFWrite32;
	pmaskID						<= i_computeCtrl.maskID;
	pcheckIRn					<= i_computeCtrl.checkIRn;
	pcheckColor					<= i_computeCtrl.checkColor;
	pcheckOTZ					<= i_computeCtrl.checkOTZ;
	pcheckDIV					<= i_computeCtrl.checkDIV;
	pcheck32Global				<= i_computeCtrl.check32Global;
	pcheckXY					<= i_computeCtrl.checkXY;
	pX0_or_Y1					<= i_computeCtrl.X0_or_Y1;
	pcheckIR0					<= i_computeCtrl.checkIR0;
	// passignIRtoTMP				<= i_computeCtrl.assignIRtoTMP;
	pwrTMP1						<= i_computeCtrl.wrTMP1;
	pwrTMP2						<= i_computeCtrl.wrTMP2;
	pwrTMP3						<= i_computeCtrl.wrTMP3;
	pstoreFull					<= i_computeCtrl.storeFull;
	pside						<= i_side;   // gte-dpct-lane
end

// gte-product-fold: (sext(P) ^ n) + n == sext(n ? -P : P); the extra LSB column is the carry-in
wire [45:0]	 part1SumC = {outAddSel_p[43],outAddSel_p,1'b1} + {({{10{outSel1_p[34]}},outSel1_p} ^ {45{pnegSel[0]}}),pnegSel[0]};
wire [44:0]	 part1Sum = part1SumC[45:1];

wire [3:0] isOverflowS44 ;
wire [3:0] isUnderflowS44;
wire	   isOverflowS32,isUnderflowS32;

/*
//---------------------- If pipeline HERE, reaches 43.04 Mhz
reg	 [44:0]	 part1Sum;
reg	 [34:0]	 outSel3P_p;
reg	 [34:0]	 outSel2P_p;
always @(posedge i_clk) if (i_ce) begin
	part1Sum   <= part1Sum_pre;
	outSel3P_p <= outSel3P;
	outSel2P_p <= outSel2P;
end
*/

FlagsS44 FlagS44Local1(
	.v			(part1Sum),
	.isOverflow	(isOverflowS44 [0]),
	.isUnderflow(isUnderflowS44[0])
);

wire [44:0]	 part1SumPostExt = { pcheck44Local ? part1Sum[43] : part1Sum[44] , part1Sum[43:0] };
wire [45:0]	 part2SumC = {part1SumPostExt,1'b1} + {({{10{outSel2_p[34]}},outSel2_p} ^ {45{pnegSel[1]}}),pnegSel[1]};
wire [44:0]	 part2Sum = part2SumC[45:1];

FlagsS44 FlagS44Local2(
	.v			(part2Sum),
	.isOverflow	(isOverflowS44 [1]),
	.isUnderflow(isUnderflowS44[1])
);

/*
//---------------------- If pipeline HERE, reaches 40.37 Mhz
reg	 [44:0]	 part2Sum;
reg	 [34:0]	 outSel3P_p;
always @(posedge i_clk) if (i_ce) begin
	part2Sum   <= part2Sum_pre;
	outSel3P_p <= outSel3P;
end
*/
reg	 [44:0]	 tempSumREG;
wire [44:0]	 part2SumPostExt = { pcheck44Local ? /*pipe_*/part2Sum[43] : /*pipe_*/part2Sum[44], /*pipe_*/part2Sum[43:0] };
wire [45:0]	 finalSumC = {part2SumPostExt,pnegSel[2]} + {({{10{outSel3_p[34]}},outSel3_p} ^ {45{pnegSel[2]}}),pnegSel[2]} + {(puseStoreFull ? tempSumREG : 45'd0),1'b0};
wire [44:0]	 finalSumBeforeExt = finalSumC[45:1];

FlagsS44 FlagS44Local3(
	.v			(finalSumBeforeExt),
	.isOverflow	(isOverflowS44 [2]),
	.isUnderflow(isUnderflowS44[2])
);

wire [44:0]	 finalSum = { pcheck44Local ? finalSumBeforeExt[43] : finalSumBeforeExt[44] , finalSumBeforeExt[43:0] };

/*
////------------------- 1 : FINAL SUM ----------------------------------  [34.03 Mhz]
reg	 [44:0]	 finalSum;
always @(posedge i_clk) if (i_ce) begin
	finalSum <= finalSumBefore;
end
*/


FlagsS44 FlagS44Global(
	.v			(finalSum),
	.isOverflow	(isOverflowS44 [3]),
	.isUnderflow(isUnderflowS44[3])
);

FlagsS32 FlagS32Global(
	.v			(finalSum),
	.isOverflow	(isOverflowS32 ),
	.isUnderflow(isUnderflowS32)
);

wire [15:0] otzValue;
wire [15:0] IR0Value;
wire isUO_OTZ;
wire isUO_IR0;

FlagClipOTZ FlagClipOTZ_inst(
	.i_overflowS32			(isOverflowS32),
	.i_underflowS32			(isUnderflowS32),
	.v						({finalSum[44],finalSum[31:12]}),	// Sign + 16 bit (27:12)
	
	.isUnderOrOverflow		(isUO_OTZ),
	.clampOut				(otzValue),			// 0..FFFFh

	.isUnderOrOverflowIR0	(isUO_IR0),
	.clampOutIR0			(IR0Value)			// 0..1000h (!!! Not FFFh !!!)
);

wire [15:0] xyValue;
wire isXY_UOFlow;
FlagClipXY FlagClipXY_inst(
	.v					({finalSum[44],finalSum[31:16]}),		// 11 bit (27:16)
	.i_overflowS32		(isOverflowS32),
	.i_underflowS32		(isUnderflowS32),
	
	.isUnderOrOverflow	(isXY_UOFlow),
	.clampOut			(xyValue)			// -400h..+3ffh as 16 bit.
);


// gte-dpct-lane: (RFC << 12) - (R << 16) on 45 bits, as lane A sums the subtract entries (160/166/172)
wire [44:0] sideSum = {addQ[31], addQ, 12'd0} - {21'd0, colR, 16'd0};
wire sideOv, sideUn, sideOU;
FlagsS44 FlagS44Side(.v(sideSum), .isOverflow(sideOv), .isUnderflow(sideUn));
FlagClipIRnColor FlagClipSide(.i_v44(sideSum), .i_sf(i_instrParam.sf), .i_LM(1'b0), .i_useFixedSFLM(1'b0),
	.o_OU_IRn(sideOU), .o_OU_Color(), .clampOut(o_sideIR1), .clampOutCol());
assign o_sideWr = pside;
assign o_sideFlags = {3{pside}} & {sideOv, sideUn, sideOU};   // bits 30, 27, 24

wire [7:0] colorPostClip;
wire [15:0] IRnPostClip;
wire ou_IRn;
wire ou_Color;

wire useLM = pisIRnCheckUseLM & i_instrParam.lm;

FlagClipIRnColor FlagClipIRnColor_Inst(
	.i_v44			(finalSum),
	.i_sf			(useSFWrite32),
	.i_LM			(useLM),
	.i_useFixedSFLM	(plmFalseForIR3Saturation),
	
	.o_OU_IRn		(ou_IRn),
	.o_OU_Color		(ou_Color),
	
	.clampOut		(IRnPostClip),
	.clampOutCol	(colorPostClip)
);

wire useSFWrite32	  = i_instrParam.sf & puseSFWrite32;

wire [31:0] valWriteBack32 = useSFWrite32 ? finalSum[43:12] : finalSum[31:0];

wire overFlow44		  = (( isOverflowS44[3] & pcheck44Global) || (( |isOverflowS44[2:0]) & pcheck44Local));
wire underFlow44	  = ((isUnderflowS44[3] & pcheck44Global) || ((|isUnderflowS44[2:0]) & pcheck44Local));

wire writeFlag30	  = (pmaskID == 2'd1) && overFlow44;
wire writeFlag29	  = (pmaskID == 2'd2) && overFlow44;
wire writeFlag28	  = (pmaskID == 2'd3) && overFlow44;
wire writeFlag27	  = (pmaskID == 2'd1) && underFlow44;
wire writeFlag26	  = (pmaskID == 2'd2) && underFlow44;
wire writeFlag25	  = (pmaskID == 2'd3) && underFlow44;
wire writeFlag24	  = (pmaskID == 2'd1) && pcheckIRn   && ou_IRn;
wire writeFlag23	  = (pmaskID == 2'd2) && pcheckIRn   && ou_IRn;
wire writeFlag22	  = (pmaskID == 2'd3) && pcheckIRn   && ou_IRn;
wire writeFlag21	  = (pmaskID == 2'd1) && pcheckColor && ou_Color;
wire writeFlag20	  = (pmaskID == 2'd2) && pcheckColor && ou_Color;
wire writeFlag19	  = (pmaskID == 2'd3) && pcheckColor && ou_Color;

wire writeFlag18	  = (	   isUO_OTZ & pcheckOTZ);
wire writeFlag17	  =		divOverflow & pcheckDIV ;
wire writeFlag16	  = (isOverflowS32	& pcheck32Global);
wire writeFlag15	  = (isUnderflowS32 & pcheck32Global);
wire writeFlag14	  = (	isXY_UOFlow & pcheckXY & (!pX0_or_Y1)); // X Selected.
wire writeFlag13	  = (	isXY_UOFlow & pcheckXY & ( pX0_or_Y1)); // Y Selected.
wire writeFlag12	  = (	   isUO_IR0 & pcheckIR0);

// -------------------------------------------------------------------------------
assign o_RegCtrl.updateFlags =	{
	writeFlag30,
	writeFlag29,
	writeFlag28,
	writeFlag27,
	writeFlag26,
	writeFlag25,
	writeFlag24,
	writeFlag23,
	writeFlag22,
	writeFlag21,
	writeFlag20,
	writeFlag19,
	writeFlag18,
	writeFlag17,
	writeFlag16,
	writeFlag15,
	writeFlag14,
	writeFlag13,
	writeFlag12
};

/*
	Generic write back :
	MAC0	Hard coded (can use same MAC1?)
	MAC1..3 same unit.
	IR 1..3 except that IR3 is Z in RTCP (Different path) => Same CLIP unit, with just different setup.
	IR0		Hard coded clip
	X/Y		Hard coded clip
	Color	Hard coded clip
 */
//CASE 0/1
// ir[i] = clip(value , 0x7fff, lm ? 0 : -0x8000, saturatedBits);
// ir[3] = clip(mac[3], 0x7fff, lm ? 0 : -0x8000);				 // RTP --> TAKE CARE OF mac[3] value there... shifted ???
// ===> THOSE REALLY NEED CARE -> RTP is weird, and clip(value, ...) depends a lot on who is doing the call.
//		Need to systematically log all the callers, and check one by one !
//
//CASE 2
//	 otz = clip(value >> 12, 0xffff, 0x0000, Flag::SZ3_OTZ_SATURATED); // AVZ3/4
//	 pushScreenZ((int32_t)(mac3 >> 12)); ==> clip(z, 0xffff, 0x0000, Flag::SZ3_OTZ_SATURATED); // PUSH Z, same as AVZ3/4
//CASE 3
//	 clip(x, 0x3ff, -0x400, Flag::SX2_SATURATED); // Push X,Y
assign o_RegCtrl.MAC0  = finalSum[31:0];
assign o_RegCtrl.MAC13 = valWriteBack32;
assign o_RegCtrl.colV  = colorPostClip;
assign o_RegCtrl.OTZV  = otzValue;
assign o_RegCtrl.XYV   = xyValue; // TODO : also for Z ? 
assign o_RegCtrl.IR0   = IR0Value;
assign o_RegCtrl.IR13  = IRnPostClip;

always @(posedge i_clk) if (i_ce) begin
	if (i_nRst == 0) begin
		TMP1		<= 16'd0;
		TMP2		<= 16'd0;
		TMP3		<= 16'd0;
		tempSumREG	<= 45'd0;
	end else begin
		if (assignIRtoTMP) begin
			TMP1 <= i_registers.IR1;
			TMP2 <= i_registers.IR2;
			TMP3 <= i_registers.IR3;
		end
		if (pwrTMP1)	begin TMP1 <= IRnPostClip; end
		if (pwrTMP2)	begin TMP2 <= IRnPostClip; end
		if (pwrTMP3)	begin TMP3 <= IRnPostClip; end
	//	if (pwrDivRes) begin divResREG = divRes; end NOT USED ANYMORE, BUT WANT TO KEEP ROM SIGNAL FOR NOW [TODO CLEAN AFTER DEBUG]
		if (pstoreFull) begin tempSumREG <= (~finalSum + 45'd1); end // Negative value. TODO OPTIMIZE : Move to NEG post REG ?
	end
end

endmodule
