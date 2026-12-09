// gte-tail-forward (scripts/prepare_gte_tail_forward.py)
// Generated CE/read-address adaptation; original license follows.
/* ----------------------------------------------------------------------------------------------------------------------

PS-FPGA Licenses (DUAL License GPLv2 and commercial license)

This PS-FPGA source code is copyright (C) 2019 Romain PIQUOIS (Laxer3a) and licensed under the GNU General Public License v2.0, 
 and a commercial licensing option.
If you wish to use the source code from PS-FPGA, email laxer3a@hotmail.com for commercial licensing.

See LICENSE file.
---------------------------------------------------------------------------------------------------------------------- */

// -----------------------------------------------------------
//   Constants & Struct for feel good code.
// -----------------------------------------------------------
`include "GTEDefine.hv"

module PocketGTERegs (
	input         i_clk,
    input i_ce,
	input         i_nRst,


	input		  i_loadInstr,

	// Temp stuff
	input  gteWriteBack i_wb,
	input  gteCtrl  gteWR,
	input         i_sideWr,     // gte-dpct-lane: IR1 from the DPCT side lane
	input  [15:0] i_sideIR1,
	input  [2:0]  i_sideFlags,  // FLAG bits 30, 27, 24 (not forwarded: never pending in a last step)
	output SgteREG  gteREG,
	
	//   GTE PORT
	input  [1:0] i_macRead,
	output [31:0] o_macReadData,
	input  E_REG  i_regID,
    input E_REG i_readRegID,
	input         i_WritReg,
//	input         i_ReadReg,
	input  [31:0] i_dataIn,
	output [31:0] o_dataOut
);

// ----------------------------------------------------------------------------------------------
//   [REGISTERS] + Management.
// ----------------------------------------------------------------------------------------------

// Special Registers with GTE write back. + FIFO Style stuff.
COLOR CRGB0,CRGB1,CRGB2;
reg signed [15:0] SX0  ,SX1  ,SX2;
reg signed [15:0] SY0  ,SY1  ,SY2;
reg signed [15:0] SZ0  ,SZ1  ,SZ2 , SZ3;

// Write back from GTE & CPU
reg signed [15:0] IR0,IR1,IR2,IR3;
// MAC values have two read consumers: selected addend and CPU readback.
// Same accepted CPU edge; an independent colliding CPU write is forwarded
// immediately and stored on the non-enabled clk2x edge.
(* ramstyle = "M10K, no_rw_check" *) reg [31:0] macEngine [0:3];
(* ramstyle = "M10K, no_rw_check" *) reg [31:0] macCPU [0:3];
reg [31:0] macEngine_q, macCPU_q;
reg [3:0] macValid;
reg macPending;   // gte-mac-drain: the pending word is the live write port, held to the next (clk1x) edge
wire [1:0] macReadAddr = i_macRead == 0 ? 2'd1 : i_macRead == 1 ? 2'd2 : 2'd3;
wire [1:0] macCpuAddr = i_readRegID[1:0];
wire [31:0] macCpuValue =   // gte-valid-sweep: no valid gating (the reset sweep zeroes the RAM)
    (macPending && i_regID[1:0] == macCpuAddr) ? i_dataIn : macCPU_q;   // gte-mac-drain
// The pending CPU write drains before the next enabled engine edge.
assign o_macReadData = macEngine_q;   // gte-valid-sweep
wire signed [31:0] MAC0=macCpuValue, MAC1=macCpuValue, MAC2=macCpuValue, MAC3=macCpuValue;
always @(negedge i_clk) begin
    macEngine_q <= macEngine[macReadAddr];
    macCPU_q <= macCPU[macCpuAddr];
end
reg signed [15:0] OTZ;

// CPU Writable only registers.
COLOR CRGB;
reg signed [15:0] R11,R12,R13,R21,R22,R23,R31,R32,R33;
reg signed [15:0] L11,L12,L13,L21,L22,L23,L31,L32,L33;
reg signed [15:0] LR1,LR2,LR3,LG1,LG2,LG3,LB1,LB2,LB3;
reg signed [31:0] TRX,TRY,TRZ,RBK,GBK,BBK,RFC,GFC,BFC,RES1;
reg signed [15:0] H,DQA,ZSF3,ZSF4;
reg signed [31:0] OFX,OFY,DQB,REG_lzcs;

reg signed [15:0] VX0,VY0,VZ0,VX1,VY1,VZ1,VX2,VY2,VZ2;
/*
--  31   Error Flag (Bit30..23, and 18..13 ORed together) (Read only)
-------------------------------------------------------------------------------
18  30   MAC1 Result larger than 43 bits and positive
17  29   MAC2 Result larger than 43 bits and positive
16  28   MAC3 Result larger than 43 bits and positive
15  27   MAC1 Result larger than 43 bits and negative
14  26   MAC2 Result larger than 43 bits and negative
13  25   MAC3 Result larger than 43 bits and negative
12  24   IR1 saturated to +0000h..+7FFFh (lm=1) or to -8000h..+7FFFh (lm=0)
11  23   IR2 saturated to +0000h..+7FFFh (lm=1) or to -8000h..+7FFFh (lm=0)
-------------------------------------------------------------------------------
10  22   IR3 saturated to +0000h..+7FFFh (lm=1) or to -8000h..+7FFFh (lm=0)
 9  21   Color-FIFO-R saturated to +00h..+FFh
 8  20   Color-FIFO-G saturated to +00h..+FFh
 7  19   Color-FIFO-B saturated to +00h..+FFh
-------------------------------------------------------------------------------
 6  18   SZ3 or OTZ saturated to +0000h..+FFFFh
 5  17   Divide overflow. RTPS/RTPT division result saturated to max=1FFFFh
 4  16   MAC0 Result larger than 31 bits and positive
 3  15   MAC0 Result larger than 31 bits and negative
 2  14   SX2 saturated to -0400h..+03FFh
 1  13   SY2 saturated to -0400h..+03FFh
-------------------------------------------------------------------------------
 0  12   IR0 saturated to +0000h..+1000h
 */
reg        [18:0] FLAGS;
wire   FLAG_31 = (|FLAGS[18:11]) | (|FLAGS[6:1]); // 30~23 | 18~13

// ----------------------------------------------------------------------------------------------
//   Export for Compute Path
// ----------------------------------------------------------------------------------------------
assign gteREG.VX0 = VX0;
assign gteREG.VY0 = VY0;
assign gteREG.VZ0 = VZ0;

assign gteREG.VX1 = VX1;
assign gteREG.VY1 = VY1;
assign gteREG.VZ1 = VZ1;

assign gteREG.VX2 = VX2;
assign gteREG.VY2 = VY2;
assign gteREG.VZ2 = VZ2;

assign gteREG.IR0 = IR0;
assign gteREG.IR1 = IR1;
assign gteREG.IR2 = IR2;
assign gteREG.IR3 = IR3;

assign gteREG.MAC0 = 32'd0; // Dedicated selected MAC read replaces the parallel internal export.
assign gteREG.MAC1 = 32'd0; // Dedicated selected MAC read replaces the parallel internal export.
assign gteREG.MAC2 = 32'd0; // Dedicated selected MAC read replaces the parallel internal export.
assign gteREG.MAC3 = 32'd0; // Dedicated selected MAC read replaces the parallel internal export.

assign gteREG.R11 = R11; assign gteREG.L11 = L11; assign gteREG.LR1 = LR1;
assign gteREG.R12 = R12; assign gteREG.L12 = L12; assign gteREG.LR2 = LR2;
assign gteREG.R13 = R13; assign gteREG.L13 = L13; assign gteREG.LR3 = LR3;
assign gteREG.R21 = R21; assign gteREG.L21 = L21; assign gteREG.LG1 = LG1;
assign gteREG.R22 = R22; assign gteREG.L22 = L22; assign gteREG.LG2 = LG2;
assign gteREG.R23 = R23; assign gteREG.L23 = L23; assign gteREG.LG3 = LG3;
assign gteREG.R31 = R31; assign gteREG.L31 = L31; assign gteREG.LB1 = LB1;
assign gteREG.R32 = R32; assign gteREG.L32 = L32; assign gteREG.LB2 = LB2;
assign gteREG.R33 = R33; assign gteREG.L33 = L33; assign gteREG.LB3 = LB3;

assign gteREG.TRX = TRX; assign gteREG.TRY = TRY; assign gteREG.TRZ = TRZ;
assign gteREG.RBK = RBK; assign gteREG.GBK = GBK; assign gteREG.BBK = BBK;
assign gteREG.RFC = RFC; assign gteREG.GFC = GFC; assign gteREG.BFC = BFC;

assign gteREG.CRGB0 = CRGB0;
assign gteREG.CRGB1 = CRGB1;
assign gteREG.CRGB2 = CRGB2;
assign gteREG.CRGB  = CRGB ;

assign gteREG.SX0   = SX0; assign gteREG.SX1   = SX1; assign gteREG.SX2   = SX2;
assign gteREG.SY0   = SY0; assign gteREG.SY1   = SY1; assign gteREG.SY2   = SY2;
assign gteREG.SZ0   = SZ0; assign gteREG.SZ1   = SZ1; assign gteREG.SZ2   = SZ2; assign gteREG.SZ3 = SZ3;

assign gteREG.OTZ   = OTZ;
assign gteREG.H     = H;
assign gteREG.DQA   = DQA;
assign gteREG.ZSF3  = ZSF3;
assign gteREG.ZSF4  = ZSF4;

assign gteREG.OFX   = OFX;
assign gteREG.OFY   = OFY;
assign gteREG.DQB   = DQB;


// ---- SUPPORT FOR PIPELINING ------------------------------------------------------------------
gteWriteBack p_wb;
always @(posedge i_clk) if (i_ce)
	p_wb <= i_wb;
// ----------------------------------------------------------------------------------------------


// ----------------------------------------------------------------------------------------------
// ---- COLOR FIFO  -----------------------------------------------------------------------------
// ----------------------------------------------------------------------------------------------
//   From CPU write or internal GTE write.
// [Read / Write from CPU]

wire   accCRGB0= (i_regID == DR_RGB0);
wire   accCRGB1= (i_regID == DR_RGB1);
wire   accCRGB2= (i_regID == DR_RGB2);
wire   accCRGB = (i_regID == DR_RGBC);

wire [3:0] cpuWrtCRGB	= {4{i_WritReg}} & { accCRGB, accCRGB2, accCRGB1 , accCRGB0 };
// ---------------------------------------------------------------
// CPU can directly write to 0/1/2 but no FIFO.
// GTE can only push to the FIFO instead when writing.
// ---------------------------------------------------------------
always @(posedge i_clk) if (i_ce)
begin
	if (i_nRst == 1'b0) begin
		CRGB0.r <= 8'd0; CRGB1.r <= 8'd0; CRGB2.r <= 8'd0; CRGB.r <= 8'd0;
		CRGB0.g <= 8'd0; CRGB1.g <= 8'd0; CRGB2.g <= 8'd0; CRGB.g <= 8'd0;
		CRGB0.b <= 8'd0; CRGB1.b <= 8'd0; CRGB2.b <= 8'd0; CRGB.b <= 8'd0;
		CRGB0.c <= 8'd0; CRGB1.c <= 8'd0; CRGB2.c <= 8'd0; CRGB.c <= 8'd0;
	end else begin
		// R Fifo
		if (p_wb.pushR | cpuWrtCRGB[0]) CRGB0.r <= cpuWrtCRGB[0] ? i_dataIn[ 7: 0] : CRGB1.r;   /* gte-tail-forward */ // R
		if (p_wb.pushR | cpuWrtCRGB[1]) CRGB1.r <= cpuWrtCRGB[1] ? i_dataIn[ 7: 0] : CRGB2.r;   /* gte-tail-forward */ // R
		if (p_wb.pushR | cpuWrtCRGB[2]) CRGB2.r <= cpuWrtCRGB[2] ? i_dataIn[ 7: 0] : gteWR.colV;   /* gte-tail-forward */ // R
		// G Fifo
		if (p_wb.pushG | cpuWrtCRGB[0]) CRGB0.g <= cpuWrtCRGB[0] ? i_dataIn[15: 8] : CRGB1.g;   /* gte-tail-forward */ // G
		if (p_wb.pushG | cpuWrtCRGB[1]) CRGB1.g <= cpuWrtCRGB[1] ? i_dataIn[15: 8] : CRGB2.g;   /* gte-tail-forward */ // G
		if (p_wb.pushG | cpuWrtCRGB[2]) CRGB2.g <= cpuWrtCRGB[2] ? i_dataIn[15: 8] : gteWR.colV;   /* gte-tail-forward */ // G
		// B    Fifo
		// Code Fifo (Move on BLUE)
		if (p_wb.pushB | cpuWrtCRGB[0]) CRGB0.b <= cpuWrtCRGB[0] ? i_dataIn[23:16] : CRGB1.b;   /* gte-tail-forward */ // B
		if (p_wb.pushB | cpuWrtCRGB[1]) CRGB1.b <= cpuWrtCRGB[1] ? i_dataIn[23:16] : CRGB2.b;   /* gte-tail-forward */ // B
		if (p_wb.pushB | cpuWrtCRGB[2]) CRGB2.b <= cpuWrtCRGB[2] ? i_dataIn[23:16] : gteWR.colV;   /* gte-tail-forward */ // B
		if (p_wb.pushB | cpuWrtCRGB[0]) CRGB0.c <= cpuWrtCRGB[0] ? i_dataIn[31:24] : CRGB1.c;   /* gte-tail-forward */ // Code
		if (p_wb.pushB | cpuWrtCRGB[1]) CRGB1.c <= cpuWrtCRGB[1] ? i_dataIn[31:24] : CRGB2.c;   /* gte-tail-forward */ // Code
		if (p_wb.pushB | cpuWrtCRGB[2]) CRGB2.c <= cpuWrtCRGB[2] ? i_dataIn[31:24] : CRGB.c;   /* gte-tail-forward */ // Code
		
		// Cache codeReg
		if (cpuWrtCRGB[3]) begin
			CRGB.r <= i_dataIn[ 7: 0];
			CRGB.g <= i_dataIn[15: 8];
			CRGB.b <= i_dataIn[23:16];
			CRGB.c <= i_dataIn[31:24];
		end
	end
end
// ----------------------------------------------------------------------------------------------
// ---- XYZ FIFO    -----------------------------------------------------------------------------
// ----------------------------------------------------------------------------------------------
wire   accSXY0 = (i_regID == DR_SXY0);
wire   accSXY1 = (i_regID == DR_SXY1);
wire   accSXY2 = (i_regID == DR_SXY2);
wire   accSXYP = (i_regID == DR_SXYP);
wire   accSZ0  = (i_regID == DR_SZ0_);
wire   accSZ1  = (i_regID == DR_SZ1_);
wire   accSZ2  = (i_regID == DR_SZ2_);
wire   accSZP  = (i_regID == DR_SZP_);

wire [3:0] cpuWrtSXY	= {4{i_WritReg}} & { accSXYP, accSXY2, accSXY1, accSXY0 };
wire [3:0] cpuWrtSZ		= {4{i_WritReg}} & {  accSZP,  accSZ2,  accSZ1,  accSZ0 };

// FIFO Write, by CPU or GPU.
wire       wrtFSPX      = cpuWrtSXY[3] | p_wb.pushX;	// Write FIFO from CPU or GTE.
wire       wrtFSPY      = cpuWrtSXY[3] | p_wb.pushY;	// Write FIFO from CPU or GTE.
wire       wrtFSPZ      = p_wb.pushZ;					// Write FIFO from GTE ONLY.

// Data Value = CPU or GTE write ?
wire [15:0] dataPathSY	= i_WritReg ? i_dataIn[31:16] : gteWR.XYV;
wire [15:0] dataPathSX 	= i_WritReg ? i_dataIn[15: 0] : gteWR.XYV;
wire [15:0] dataPathSZ	= i_WritReg ? i_dataIn[15: 0] : gteWR.OTZV;

always @(posedge i_clk) if (i_ce)
begin
	if (i_nRst == 1'b0) begin
		SX0 <= 16'd0; SX1 <= 16'd0; SX2 <= 16'd0;
		SY0 <= 16'd0; SY1 <= 16'd0; SY2 <= 16'd0;
		SZ0 <= 16'd0; SZ1 <= 16'd0; SZ2 <= 16'd0; SZ3 <= 16'd0;
	end else begin
		// SX Fifo
		if (wrtFSPX | cpuWrtSXY[0]) SX0 <= wrtFSPX ? SX1 : i_dataIn[15: 0];
		if (wrtFSPX | cpuWrtSXY[1]) SX1 <= wrtFSPX ? SX2 : i_dataIn[15: 0];
		if (wrtFSPX | cpuWrtSXY[2]) SX2 <= dataPathSX;
		// SY Fifo
		if (wrtFSPY | cpuWrtSXY[0]) SY0 <= wrtFSPY ? SY1 : i_dataIn[31:16];
		if (wrtFSPY | cpuWrtSXY[1]) SY1 <= wrtFSPY ? SY2 : i_dataIn[31:16];
		if (wrtFSPY | cpuWrtSXY[2]) SY2 <= dataPathSY;
		// SZ Fifo : No$ spec wrong : GTE ONLY FIFO. Not CPU SIDE !
		if (wrtFSPZ | cpuWrtSZ [0]) SZ0 <= wrtFSPZ ? SZ1 : i_dataIn[15: 0];
		if (wrtFSPZ | cpuWrtSZ [1]) SZ1 <= wrtFSPZ ? SZ2 : i_dataIn[15: 0];
		if (wrtFSPZ | cpuWrtSZ [2]) SZ2 <= wrtFSPZ ? SZ3 : i_dataIn[15: 0];
		if (wrtFSPZ | cpuWrtSZ [3]) SZ3 <= dataPathSZ;
	end
end

// ----------------------------------------------------------------------------------------------
// ---- CPU & GTE WRITE REGISTERS ---------------------------------------------------------------
// ----------------------------------------------------------------------------------------------
wire wrIRGB = i_WritReg & (i_regID == DR_IRGB);
wire [15:0] R16 = { 4'd0 , i_dataIn[ 4: 0] , 7'd0 };
wire [15:0] G16 = { 4'd0 , i_dataIn[ 9: 5] , 7'd0 };
wire [15:0] B16 = { 4'd0 , i_dataIn[14:10] , 7'd0 };

always @(posedge i_clk) if (i_ce)
begin
	if (i_nRst == 1'b0) begin
		OTZ	  <= 16'd0;
		IR0   <= 16'd0; IR1 <= 16'd0; IR2 <= 16'd0; IR3 <= 16'd0;
		FLAGS <= 19'd0;
	end else begin
		// OTZ
		if (((i_regID == DR_OTZ_) & i_WritReg) | p_wb.wrOTZ  ) OTZ <= p_wb.wrOTZ   ? gteWR.OTZV : i_dataIn[15: 0];
		// IRO,IR1,IR2,IR3
		if (((i_regID == DR_IR0_) & i_WritReg) | p_wb.wrIR[0]) IR0 <= p_wb.wrIR[0] ? gteWR.IR0  : i_dataIn[15: 0];
		if (((i_regID == DR_IR1_) & i_WritReg) | wrIRGB | p_wb.wrIR[1] | i_sideWr) begin   // gte-dpct-lane
			if (wrIRGB) begin
				IR1 <= R16;
			end else begin
				IR1 <= ((i_regID == DR_IR1_) & i_WritReg) ? i_dataIn[15: 0] : p_wb.wrIR[1] ? gteWR.IR13 : i_sideIR1;   // gte-tail-forward: CPU write wins
			end
		end
		if (((i_regID == DR_IR2_) & i_WritReg) | wrIRGB | p_wb.wrIR[2]) begin
			if (wrIRGB) begin
				IR2 <= G16;
			end else begin
				IR2 <= ((i_regID == DR_IR2_) & i_WritReg) ? i_dataIn[15: 0] : gteWR.IR13;   // gte-tail-forward: CPU write wins
			end
		end
		if (((i_regID == DR_IR3_) & i_WritReg) | wrIRGB | p_wb.wrIR[3]) begin
			if (wrIRGB) begin
				IR3 <= B16;
			end else begin
				IR3 <= ((i_regID == DR_IR3_) & i_WritReg) ? i_dataIn[15: 0] : gteWR.IR13;   // gte-tail-forward: CPU write wins
			end
		end
		// MAC0,MAC1,MAC2,MAC3
		
		if ((i_regID == CR_FLAGS___) & i_WritReg) begin
			FLAGS <= i_dataIn[30:12];
		end else begin
			if (i_loadInstr) begin
				FLAGS <= 19'd0;   // gte-tail-forward: a pending update belongs to the finished command
			end else begin
				FLAGS <= FLAGS | gteWR.updateFlags | {i_sideFlags[2], 2'd0, i_sideFlags[1], 2'd0, i_sideFlags[0], 12'd0};   // gte-dpct-lane
			end
		end
	end
end

// The initialized microcode issues at most one MAC engine write per tick.
wire macCpuWe = i_WritReg && i_regID >= DR_MAC0 && i_regID <= DR_MAC3;
wire macEngineWe = |p_wb.wrMAC;
wire [1:0] macEngineAddr = p_wb.wrMAC[0] ? 2'd0 : p_wb.wrMAC[1] ? 2'd1 : p_wb.wrMAC[2] ? 2'd2 : 2'd3;
wire [31:0] macEngineData = p_wb.wrMAC[0] ? gteWR.MAC0 : gteWR.MAC13;
// Exactly one physical write site per RAM. The active edge arbitrates
// engine vs CPU; the inactive edge drains an independently pending CPU word.
wire macStore = i_ce ? (i_nRst && (macEngineWe || macCpuWe)) : macPending;
wire [1:0] macStoreAddr = (i_ce && macEngineWe) ? macEngineAddr : i_regID[1:0];   // gte-mac-drain
wire [31:0] macStoreData = (i_ce && macEngineWe) ? macEngineData : i_dataIn;
always @(posedge i_clk) if(macStore) begin
    macEngine[macStoreAddr] <= macStoreData;
    macCPU[macStoreAddr] <= macStoreData;
end
always @(posedge i_clk) begin
    if(i_ce) begin
        if(!i_nRst) begin macValid <= 4'd0; macPending <= 1'b0; end
        else begin
            macPending <= 1'b0;
            if(macEngineWe) begin
                macValid[macEngineAddr] <= 1'b1;
            end
            if(macCpuWe && (!macEngineWe || macEngineAddr != i_regID[1:0])) begin
                macValid[i_regID[1:0]] <= 1'b1;
                if(macEngineWe) begin
                    macPending <= 1'b1;   // gte-mac-drain
                end
            end
        end
    end else if(macPending) begin
        macPending <= 1'b0;
    end
end

// ----------------------------------------------------------------------------------------------
// ---- CPU WRITE ONLY REGISTERS ----------------------------------------------------------------
// ----------------------------------------------------------------------------------------------

always @(posedge i_clk) if (i_ce)
begin
	if (i_nRst == 1'b0) begin
		R11 <= 16'd0; R12 <= 16'd0; R13 <= 16'd0;
		R21 <= 16'd0; R22 <= 16'd0; R23 <= 16'd0;
		R31 <= 16'd0; R32 <= 16'd0; R33 <= 16'd0;
		L11 <= 16'd0; L12 <= 16'd0; L13 <= 16'd0;
		L21 <= 16'd0; L22 <= 16'd0; L23 <= 16'd0;
		L31 <= 16'd0; L32 <= 16'd0; L33 <= 16'd0;
		LR1 <= 16'd0; LR2 <= 16'd0; LR3 <= 16'd0;
		LG1 <= 16'd0; LG2 <= 16'd0; LG3 <= 16'd0;
		LB1 <= 16'd0; LB2 <= 16'd0; LB3 <= 16'd0;
				
		H   <= 16'd0; DQA <= 16'd0;
		ZSF3<= 16'd0; ZSF4<= 16'd0;
		
		TRX <= 32'd0; TRY <= 32'd0; TRZ <= 32'd0;
		RBK <= 32'd0; GBK <= 32'd0; BBK <= 32'd0;
		RFC <= 32'd0; GFC <= 32'd0; BFC <= 32'd0;
		
		OFX <= 32'd0; OFY <= 32'd0;
		DQB <= 32'd0;
		
		RES1 <= 32'd0;
		REG_lzcs <= 32'd0;
		
		VY0 <= 16'd0; VX0 <= 16'd0; VZ0 <= 16'd0;
		VY1 <= 16'd0; VX1 <= 16'd0; VZ1 <= 16'd0;
		VY2 <= 16'd0; VX2 <= 16'd0; VZ2 <= 16'd0;
		
	end else begin
		// VX0,VY0,VZ0
		if ((i_regID == DR_VXY0) & i_WritReg) VY0 <= i_dataIn[31:16];
		if ((i_regID == DR_VXY0) & i_WritReg) VX0 <= i_dataIn[15: 0];
		if ((i_regID == DR_VZ0_) & i_WritReg) VZ0 <= i_dataIn[15: 0];
		// VX1,VY1,VZ1
		if ((i_regID == DR_VXY1) & i_WritReg) VY1 <= i_dataIn[31:16];
		if ((i_regID == DR_VXY1) & i_WritReg) VX1 <= i_dataIn[15: 0];
		if ((i_regID == DR_VZ1_) & i_WritReg) VZ1 <= i_dataIn[15: 0];
		// VX2,VY2,VZ2
		if ((i_regID == DR_VXY2) & i_WritReg) VY2 <= i_dataIn[31:16];
		if ((i_regID == DR_VXY2) & i_WritReg) VX2 <= i_dataIn[15: 0];
		if ((i_regID == DR_VZ2_) & i_WritReg) VZ2 <= i_dataIn[15: 0];
		// ------------------------------------------------------
		if ((i_regID == CR_RT11RT12) & i_WritReg) begin
			R12 <= i_dataIn[31:16];
			R11 <= i_dataIn[15: 0];
		end
		if ((i_regID == CR_RT13RT21) & i_WritReg) begin
			R21 <= i_dataIn[31:16];
			R13 <= i_dataIn[15: 0];
		end
		if ((i_regID == CR_RT22RT23) & i_WritReg) begin
			R23 <= i_dataIn[31:16];
			R22 <= i_dataIn[15: 0];
		end
		if ((i_regID == CR_RT31RT32) & i_WritReg) begin
			R32 <= i_dataIn[31:16];
			R31 <= i_dataIn[15: 0];
		end
		if ((i_regID == CR_RT33____) & i_WritReg) begin
			R33 <= i_dataIn[15: 0];
		end
		// ------------------------------------------------------
		if ((i_regID == CR_L11L12__) & i_WritReg) begin
			L12 <= i_dataIn[31:16];
			L11 <= i_dataIn[15: 0];
		end
		if ((i_regID == CR_L13L21__) & i_WritReg) begin
			L21 <= i_dataIn[31:16];
			L13 <= i_dataIn[15: 0];
		end
		if ((i_regID == CR_L22L23__) & i_WritReg) begin
			L23 <= i_dataIn[31:16];
			L22 <= i_dataIn[15: 0];
		end
		if ((i_regID == CR_L31L32__) & i_WritReg) begin
			L32 <= i_dataIn[31:16];
			L31 <= i_dataIn[15: 0];
		end
		if ((i_regID == CR_L33_____) & i_WritReg) begin
			L33 <= i_dataIn[15: 0];
		end
		// ------------------------------------------------------
		if ((i_regID == CR_LR1LR2__) & i_WritReg) begin
			LR2 <= i_dataIn[31:16];
			LR1 <= i_dataIn[15: 0];
		end
		if ((i_regID == CR_LR3LG1__) & i_WritReg) begin
			LG1 <= i_dataIn[31:16];
			LR3 <= i_dataIn[15: 0];
		end
		if ((i_regID == CR_LG2LG3__) & i_WritReg) begin
			LG3 <= i_dataIn[31:16];
			LG2 <= i_dataIn[15: 0];
		end
		if ((i_regID == CR_LB1LB2__) & i_WritReg) begin
			LB2 <= i_dataIn[31:16];
			LB1 <= i_dataIn[15: 0];
		end
		if ((i_regID == CR_LB3_____) & i_WritReg) begin
			LB3 <= i_dataIn[15: 0];
		end
		// ------------------------------------------------------
		if ((i_regID == CR_H_______) & i_WritReg) H   <= i_dataIn[15:0];
		if ((i_regID == CR_DQA_____) & i_WritReg) DQA <= i_dataIn[15:0];
		if ((i_regID == CR_ZSF3____) & i_WritReg) ZSF3<= i_dataIn[15:0];
		if ((i_regID == CR_ZSF4____) & i_WritReg) ZSF4<= i_dataIn[15:0];
		
		if ((i_regID == CR_TRX_____) & i_WritReg) TRX <= i_dataIn;
		if ((i_regID == CR_TRY_____) & i_WritReg) TRY <= i_dataIn;
		if ((i_regID == CR_TRZ_____) & i_WritReg) TRZ <= i_dataIn;
		if ((i_regID == CR_RBK_____) & i_WritReg) RBK <= i_dataIn;
		if ((i_regID == CR_GBK_____) & i_WritReg) GBK <= i_dataIn;
		if ((i_regID == CR_BBK_____) & i_WritReg) BBK <= i_dataIn;
		if ((i_regID == CR_RFC_____) & i_WritReg) RFC <= i_dataIn;
		if ((i_regID == CR_GFC_____) & i_WritReg) GFC <= i_dataIn;
		if ((i_regID == CR_BFC_____) & i_WritReg) BFC <= i_dataIn;
		
		if ((i_regID == CR_OFX_____) & i_WritReg) OFX <= i_dataIn;
		if ((i_regID == CR_OFY_____) & i_WritReg) OFY <= i_dataIn;
		if ((i_regID == CR_DQB_____) & i_WritReg) DQB <= i_dataIn;

		if ((i_regID == DR_RES1    ) & i_WritReg) RES1 <= i_dataIn;
		if ((i_regID == DR_LZCS    ) & i_WritReg) REG_lzcs <= i_dataIn;
	end
end

`ifdef DEBUG_WRITEBACK
`ifdef verilator 
always @ (posedge i_clk) if (i_ce)
begin
	//------------------------------------------
	// RGB FIFO
	//------------------------------------------

	// R Fifo
	if (p_wb.pushR | cpuWrtCRGB[0]) $display(" [GTE_WRB] CRGB0 R %02x = %02x", DR_RGB0 , p_wb.pushR ? CRGB1.r   : i_dataIn[ 7: 0]); // R
	if (p_wb.pushR | cpuWrtCRGB[1]) $display(" [GTE_WRB] CRGB1 R %02x = %02x", DR_RGB1 , p_wb.pushR ? CRGB2.r   : i_dataIn[ 7: 0]); // R
	if (p_wb.pushR | cpuWrtCRGB[2]) $display(" [GTE_WRB] CRGB2 R %02x = %02x", DR_RGB2 , p_wb.pushR ? gteWR.colV: i_dataIn[ 7: 0]); // R
	// G Fifo
	if (p_wb.pushG | cpuWrtCRGB[0]) $display(" [GTE_WRB] CRGB0 G %02x = %02x", DR_RGB0 , p_wb.pushG ? CRGB1.g   : i_dataIn[15: 8]); // G
	if (p_wb.pushG | cpuWrtCRGB[1]) $display(" [GTE_WRB] CRGB1 G %02x = %02x", DR_RGB1 , p_wb.pushG ? CRGB2.g   : i_dataIn[15: 8]); // G
	if (p_wb.pushG | cpuWrtCRGB[2]) $display(" [GTE_WRB] CRGB2 G %02x = %02x", DR_RGB2 , p_wb.pushG ? gteWR.colV: i_dataIn[15: 8]); // G
	// B    Fifo
	// Code Fifo (Move on BLUE)
	if (p_wb.pushB | cpuWrtCRGB[0]) $display(" [GTE_WRB] CRGB0 B %02x = %02x", DR_RGB0 , p_wb.pushB ? CRGB1.b   : i_dataIn[23:16]); // B
	if (p_wb.pushB | cpuWrtCRGB[1]) $display(" [GTE_WRB] CRGB1 B %02x = %02x", DR_RGB1 , p_wb.pushB ? CRGB2.b   : i_dataIn[23:16]); // B
	if (p_wb.pushB | cpuWrtCRGB[2]) $display(" [GTE_WRB] CRGB2 B %02x = %02x", DR_RGB2 , p_wb.pushB ? gteWR.colV: i_dataIn[23:16]); // B
	if (p_wb.pushB | cpuWrtCRGB[0]) $display(" [GTE_WRB] CRGB0 C %02x = %02x", DR_RGB0 , p_wb.pushB ? CRGB1.c   : i_dataIn[31:24]); // Code
	if (p_wb.pushB | cpuWrtCRGB[1]) $display(" [GTE_WRB] CRGB1 C %02x = %02x", DR_RGB1 , p_wb.pushB ? CRGB2.c   : i_dataIn[31:24]); // Code
	if (p_wb.pushB | cpuWrtCRGB[2]) $display(" [GTE_WRB] CRGB2 C %02x = %02x", DR_RGB2 , p_wb.pushB ? CRGB.c    : i_dataIn[31:24]); // Code
	
	// Cache codeReg
	if (cpuWrtCRGB[3]) begin
		$display(" [GTE_WRB] CRGB R %02x = %02x", DR_RGBC, i_dataIn[ 7: 0]);
		$display(" [GTE_WRB] CRGB G %02x = %02x", DR_RGBC, i_dataIn[15: 8]);
		$display(" [GTE_WRB] CRGB B %02x = %02x", DR_RGBC, i_dataIn[23:16]);
		$display(" [GTE_WRB] CRGB C %02x = %02x", DR_RGBC, i_dataIn[31:24]);
	end

	//------------------------------------------
	// XYZ FIFO
	//------------------------------------------
	
	// SX Fifo
	if (wrtFSPX | cpuWrtSXY[0]) $display(" [GTE_WRB] SXY0 (X0) %02x-L = %04x", DR_SXY0,wrtFSPX ? SX1 : i_dataIn[15: 0]);
	if (wrtFSPX | cpuWrtSXY[1]) $display(" [GTE_WRB] SXY1 (X1) %02x-L = %04x", DR_SXY1,wrtFSPX ? SX2 : i_dataIn[15: 0]);
	if (wrtFSPX | cpuWrtSXY[2]) $display(" [GTE_WRB] SXY2 (X2) %02x-L = %04x", DR_SXY2,dataPathSX);
	// SY Fifo
	if (wrtFSPY | cpuWrtSXY[0]) $display(" [GTE_WRB] SXY0 (Y0) %02x-L = %04x", DR_SXY0,wrtFSPY ? SY1 : i_dataIn[31:16]);
	if (wrtFSPY | cpuWrtSXY[1]) $display(" [GTE_WRB] SXY1 (Y1) %02x-L = %04x", DR_SXY1,wrtFSPY ? SY2 : i_dataIn[31:16]);
	if (wrtFSPY | cpuWrtSXY[2]) $display(" [GTE_WRB] SXY2 (Y2) %02x-L = %04x", DR_SXY2,dataPathSY);
	
	// SZ Fifo : No$ spec wrong : GTE ONLY FIFO. Not CPU SIDE !
	if (wrtFSPZ | cpuWrtSZ [0]) $display(" [GTE_WRB] SZ0 %02x-L = %04x", DR_SZ0_,wrtFSPZ ? SZ1 : i_dataIn[15: 0]);
	if (wrtFSPZ | cpuWrtSZ [1]) $display(" [GTE_WRB] SZ1 %02x-L = %04x", DR_SZ1_,wrtFSPZ ? SZ2 : i_dataIn[15: 0]);
	if (wrtFSPZ | cpuWrtSZ [2]) $display(" [GTE_WRB] SZ2 %02x-L = %04x", DR_SZ2_,wrtFSPZ ? SZ3 : i_dataIn[15: 0]);
	if (wrtFSPZ | cpuWrtSZ [3]) $display(" [GTE_WRB] SZP %02x-L = %04x", DR_SZP_,dataPathSZ);

	//------------------------------------------
	// CPU & GTE INTERNAL WRITES
	//------------------------------------------
	
	// OTZ
	if (((i_regID == DR_OTZ_) & i_WritReg) | p_wb.wrOTZ  ) $display(" [GTE_WRB] OTZ %02x-L = %04x", DR_OTZ_, p_wb.wrOTZ ? gteWR.OTZV : i_dataIn[15: 0]);
	// IRO,IR1,IR2,IR3
	if (((i_regID == DR_IR0_) & i_WritReg) | p_wb.wrIR[0]) $display(" [GTE_WRB] IR0 %02x-L = %04x", DR_IR0_, p_wb.wrIR[0] ? gteWR.IR0  : i_dataIn[15: 0]);
	if (((i_regID == DR_IR1_) & i_WritReg) | wrIRGB | p_wb.wrIR[1]) begin
		if (wrIRGB) begin
			$display(" [GTE_WRB] IR1 %02x = %04x",DR_IR1_, R16);
		end else begin
			$display(" [GTE_WRB] IR1 %02x = %04x",DR_IR1_, p_wb.wrIR[1] ? gteWR.IR13 : i_dataIn[15: 0]);
		end
	end
	if (((i_regID == DR_IR2_) & i_WritReg) | wrIRGB | p_wb.wrIR[2]) begin
		if (wrIRGB) begin
			$display(" [GTE_WRB] IR2 %02x = %04x",DR_IR2_, G16);
		end else begin
			$display(" [GTE_WRB] IR2 %02x = %04x",DR_IR2_, p_wb.wrIR[2] ? gteWR.IR13 : i_dataIn[15: 0]);
		end
	end
	if (((i_regID == DR_IR3_) & i_WritReg) | wrIRGB | p_wb.wrIR[3]) begin
		if (wrIRGB) begin
			$display(" [GTE_WRB] IR3 %02x = %04x",DR_IR3_, B16);
		end else begin
			$display(" [GTE_WRB] IR3 %02x = %04x",DR_IR3_, p_wb.wrIR[3] ? gteWR.IR13 : i_dataIn[15: 0]);
		end
	end
	// MAC0,MAC1,MAC2,MAC3
	if (((i_regID == DR_MAC0) & i_WritReg) | p_wb.wrMAC[0]) $display(" [GTE_WRB] MAC0 %02x = %08x",DR_MAC0, p_wb.wrMAC[0] ? gteWR.MAC0  : i_dataIn);
	if (((i_regID == DR_MAC1) & i_WritReg) | p_wb.wrMAC[1]) $display(" [GTE_WRB] MAC1 %02x = %08x",DR_MAC1, p_wb.wrMAC[1] ? gteWR.MAC13 : i_dataIn);
	if (((i_regID == DR_MAC2) & i_WritReg) | p_wb.wrMAC[2]) $display(" [GTE_WRB] MAC2 %02x = %08x",DR_MAC2, p_wb.wrMAC[2] ? gteWR.MAC13 : i_dataIn);
	if (((i_regID == DR_MAC3) & i_WritReg) | p_wb.wrMAC[3]) $display(" [GTE_WRB] MAC3 %02x = %08x",DR_MAC3, p_wb.wrMAC[3] ? gteWR.MAC13 : i_dataIn);
	
	if ((i_regID == CR_FLAGS___) & i_WritReg) begin
		$display(" [GTE_WRB] FLAGS %02x = (18 bit) %06x",CR_FLAGS___, i_dataIn[30:12]);
	end else begin
		if (i_loadInstr) begin
			$display(" [GTE_WRB] FLAGS %02x = (18 bit) %06x",CR_FLAGS___, gteWR.updateFlags);
		end else begin
			$display(" [GTE_WRB] FLAGS %02x = (18 bit) %06x",CR_FLAGS___, FLAGS | gteWR.updateFlags);
		end
	end

	//------------------------------------------
	// CPU ONLY WRITES
	//------------------------------------------
	if ((i_regID == DR_VXY0) & i_WritReg) $display(" [GTE_WRB] VY0 %02x-H = %04x", i_regID, i_dataIn[31:16] );
	if ((i_regID == DR_VXY0) & i_WritReg) $display(" [GTE_WRB] VX0 %02x-L = %04x", i_regID, i_dataIn[15:0 ] );
	if ((i_regID == DR_VZ0_) & i_WritReg) $display(" [GTE_WRB] VZ0 %02x-L = %04x", i_regID, i_dataIn[15:0 ] );
	// VX1,VY1,VZ1
	if ((i_regID == DR_VXY1) & i_WritReg) $display(" [GTE_WRB] VY1 %02x-H = %04x", i_regID, i_dataIn[31:16] );
	if ((i_regID == DR_VXY1) & i_WritReg) $display(" [GTE_WRB] VX1 %02x-L = %04x", i_regID, i_dataIn[15:0 ] );
	if ((i_regID == DR_VZ1_) & i_WritReg) $display(" [GTE_WRB] VZ1 %02x-L = %04x", i_regID, i_dataIn[15:0 ] );
	// VX2,VY2,VZ2
	if ((i_regID == DR_VXY2) & i_WritReg) $display(" [GTE_WRB] VY2 %02x-H = %04x", i_regID, i_dataIn[31:16] );
	if ((i_regID == DR_VXY2) & i_WritReg) $display(" [GTE_WRB] VX2 %02x-L = %04x", i_regID, i_dataIn[15:0 ] );
	if ((i_regID == DR_VZ2_) & i_WritReg) $display(" [GTE_WRB] VZ2 %02x-L = %04x", i_regID, i_dataIn[15:0 ] );
	// ------------------------------------------------------
	if ((i_regID == CR_RT11RT12) & i_WritReg) begin
		$display(" [GTE_WRB] R12 %02x-H = %04x", i_regID, i_dataIn[31:16] );
		$display(" [GTE_WRB] R11 %02x-L = %04x", i_regID, i_dataIn[15:0]  );
	end
	if ((i_regID == CR_RT13RT21) & i_WritReg) begin
		$display(" [GTE_WRB] R21 %02x-H = %04x", i_regID, i_dataIn[31:16] );
		$display(" [GTE_WRB] R13 %02x-L = %04x", i_regID, i_dataIn[15:0]  );
	end
	if ((i_regID == CR_RT22RT23) & i_WritReg) begin
		$display(" [GTE_WRB] R23 %02x-H = %04x", i_regID, i_dataIn[31:16] );
		$display(" [GTE_WRB] R22 %02x-L = %04x", i_regID, i_dataIn[15:0]  );
	end
	if ((i_regID == CR_RT31RT32) & i_WritReg) begin
		$display(" [GTE_WRB] R32 %02x-H = %04x", i_regID, i_dataIn[31:16] );
		$display(" [GTE_WRB] R31 %02x-L = %04x", i_regID, i_dataIn[15:0]  );
	end
	if ((i_regID == CR_RT33____) & i_WritReg) begin
		$display(" [GTE_WRB] R33 %02x-L = %04x", i_regID, i_dataIn[15:0]  );
	end
	// ------------------------------------------------------
	if ((i_regID == CR_L11L12__) & i_WritReg) begin
		$display(" [GTE_WRB] L12 %02x-H = %04x", i_regID, i_dataIn[31:16] );
		$display(" [GTE_WRB] L11 %02x-L = %04x", i_regID, i_dataIn[15:0]  );
	end
	if ((i_regID == CR_L13L21__) & i_WritReg) begin
		$display(" [GTE_WRB] L21 %02x-H = %04x", i_regID, i_dataIn[31:16] );
		$display(" [GTE_WRB] L13 %02x-L = %04x", i_regID, i_dataIn[15:0]  );
	end
	if ((i_regID == CR_L22L23__) & i_WritReg) begin
		$display(" [GTE_WRB] L23 %02x-H = %04x", i_regID, i_dataIn[31:16] );
		$display(" [GTE_WRB] L22 %02x-L = %04x", i_regID, i_dataIn[15:0]  );
	end
	if ((i_regID == CR_L31L32__) & i_WritReg) begin
		$display(" [GTE_WRB] L32 %02x-H = %04x", i_regID, i_dataIn[31:16] );
		$display(" [GTE_WRB] L31 %02x-L = %04x", i_regID, i_dataIn[15:0]  );
	end
	if ((i_regID == CR_L33_____) & i_WritReg) begin
		$display(" [GTE_WRB] L33 %02x-L = %04x", i_regID, i_dataIn[15:0]  );
	end
	// ------------------------------------------------------
	if ((i_regID == CR_LR1LR2__) & i_WritReg) begin
		$display(" [GTE_WRB] LR2 %02x-H = %04x", i_regID, i_dataIn[31:16] );
		$display(" [GTE_WRB] LR1 %02x-L = %04x", i_regID, i_dataIn[15:0]  );
	end
	if ((i_regID == CR_LR3LG1__) & i_WritReg) begin
		$display(" [GTE_WRB] LG1 %02x-H = %04x", i_regID, i_dataIn[31:16] );
		$display(" [GTE_WRB] LR3 %02x-L = %04x", i_regID, i_dataIn[15:0]  );
	end
	if ((i_regID == CR_LG2LG3__) & i_WritReg) begin
		$display(" [GTE_WRB] LG3 %02x-H = %04x", i_regID, i_dataIn[31:16] );
		$display(" [GTE_WRB] LG2 %02x-L = %04x", i_regID, i_dataIn[15:0]  );
	end
	if ((i_regID == CR_LB1LB2__) & i_WritReg) begin
		$display(" [GTE_WRB] LB2 %02x-H = %04x", i_regID, i_dataIn[31:16] );
		$display(" [GTE_WRB] LB1 %02x-L = %04x", i_regID, i_dataIn[15:0]  );
	end
	if ((i_regID == CR_LB3_____) & i_WritReg) begin
		$display(" [GTE_WRB] LB3 %02x-L = %04x", i_regID, i_dataIn[15:0]  );
	end
	// ------------------------------------------------------
	if ((i_regID == CR_H_______) & i_WritReg) $display(" [GTE_WRB] H %02x-L = %04x", i_regID, i_dataIn[15:0]  );
	if ((i_regID == CR_DQA_____) & i_WritReg) $display(" [GTE_WRB] DQA %02x-L = %04x", i_regID, i_dataIn[15:0]  );
	if ((i_regID == CR_ZSF3____) & i_WritReg) $display(" [GTE_WRB] ZFS3 %02x-L = %04x", i_regID, i_dataIn[15:0]  );
	if ((i_regID == CR_ZSF4____) & i_WritReg) $display(" [GTE_WRB] ZFS4 %02x-L = %04x", i_regID, i_dataIn[15:0]  );
	
	if ((i_regID == CR_TRX_____) & i_WritReg) $display(" [GTE_WRB] TRX %02x = %08x", i_regID, i_dataIn );
	if ((i_regID == CR_TRY_____) & i_WritReg) $display(" [GTE_WRB] TRY %02x = %08x", i_regID, i_dataIn );
	if ((i_regID == CR_TRZ_____) & i_WritReg) $display(" [GTE_WRB] TRZ %02x = %08x", i_regID, i_dataIn );
	if ((i_regID == CR_RBK_____) & i_WritReg) $display(" [GTE_WRB] RBK %02x = %08x", i_regID, i_dataIn );
	if ((i_regID == CR_GBK_____) & i_WritReg) $display(" [GTE_WRB] GBK %02x = %08x", i_regID, i_dataIn );
	if ((i_regID == CR_BBK_____) & i_WritReg) $display(" [GTE_WRB] BBK %02x = %08x", i_regID, i_dataIn );
	if ((i_regID == CR_RFC_____) & i_WritReg) $display(" [GTE_WRB] RFC %02x = %08x", i_regID, i_dataIn );
	if ((i_regID == CR_GFC_____) & i_WritReg) $display(" [GTE_WRB] GFC %02x = %08x", i_regID, i_dataIn );
	if ((i_regID == CR_BFC_____) & i_WritReg) $display(" [GTE_WRB] BFC %02x = %08x", i_regID, i_dataIn );
	
	if ((i_regID == CR_OFX_____) & i_WritReg) $display(" [GTE_WRB] OFX %02x = %08x", i_regID, i_dataIn );
	if ((i_regID == CR_OFY_____) & i_WritReg) $display(" [GTE_WRB] OFY %02x = %08x", i_regID, i_dataIn );
	if ((i_regID == CR_DQB_____) & i_WritReg) $display(" [GTE_WRB] DQB %02x = %08x", i_regID, i_dataIn );

	if ((i_regID == DR_RES1    ) & i_WritReg) $display(" [GTE_WRB] RES1 %02x = %08x", i_regID, i_dataIn );
	if ((i_regID == DR_LZCS    ) & i_WritReg) $display(" [GTE_WRB] RESLCSZ %02x = %08x", i_regID, i_dataIn );

end
`endif
`endif

wire [5:0] cntLeadInput; // 1..32 Value output
LeadCountS32 instLeadCount(
	.value	(REG_lzcs),
	.result	(cntLeadInput)
);

// gte-shadow-merge: CFC2 (ID[5] = 1) and MFC2 (ID[5] = 0, CPU-only data registers) readback
// shadows in one M10K, falling-edge read (i_readRegID changes on rising edges only).
// The two writes are one CPU write split on ID[5]; valid bits and sign extension as before.
(* ramstyle = "M10K, no_rw_check" *) reg [31:0] shadow [0:63];
reg [31:0] shadow_q;
always @(negedge i_clk) shadow_q <= shadow[{i_readRegID[5], i_readRegID[4:0]}];
reg [31:0] ctrlValid;
reg [31:0] dataValid;
wire ctrlSignExtend = i_regID[4:0] == 5'h04 || i_regID[4:0] == 5'h0C || i_regID[4:0] == 5'h14 || i_regID[4:0] == 5'h1A || i_regID[4:0] == 5'h1B || i_regID[4:0] == 5'h1D || i_regID[4:0] == 5'h1E;
wire dataTracked = i_regID[4:0] == 5'h00 || i_regID[4:0] == 5'h01 || i_regID[4:0] == 5'h02 || i_regID[4:0] == 5'h03 || i_regID[4:0] == 5'h04 || i_regID[4:0] == 5'h05 || i_regID[4:0] == 5'h06 || i_regID[4:0] == 5'h17 || i_regID[4:0] == 5'h1E;
wire dataSignExtend = i_regID[4:0] == 5'h01 || i_regID[4:0] == 5'h03 || i_regID[4:0] == 5'h05;
wire shadowSignExtend = i_regID[5] ? ctrlSignExtend : dataSignExtend;
wire shadowWe = i_WritReg && (i_regID[5] ? (i_regID[4:0] != 5'h1F) : dataTracked);
always @(posedge i_clk) if (i_ce)
begin
	if (i_nRst == 1'b0) begin
		ctrlValid <= 32'd0;
		dataValid <= 32'd0;
	end else if (shadowWe) begin
		shadow[{i_regID[5], i_regID[4:0]}] <= shadowSignExtend ? {{16{i_dataIn[15]}}, i_dataIn[15:0]} : i_dataIn;
		if (i_regID[5]) ctrlValid[i_regID[4:0]] <= 1'b1;
		else            dataValid[i_regID[4:0]] <= 1'b1;
	end
end
wire [5:0] pRegID = i_readRegID;
// Shadow rows: every CFC2 ID but FLAG (1Fh), and the MFC2 IDs that read dataReadback below.
wire readDataRow = pRegID[4:0] == 5'h00 || pRegID[4:0] == 5'h01 || pRegID[4:0] == 5'h02 || pRegID[4:0] == 5'h03 || pRegID[4:0] == 5'h04 || pRegID[4:0] == 5'h05 || pRegID[4:0] == 5'h06 || pRegID[4:0] == 5'h17 || pRegID[4:0] == 5'h1E;
wire shadowRow = pRegID[5] ? (pRegID[4:0] != 5'h1F) : readDataRow;
(* keep = 1 *) wire shadowHit = shadowRow;   // gte-valid-sweep: no valid gating
// The shadow reaches o_dataOut last (one LUT after the RAM); inside vOut its rows read 0.
wire [31:0] dataReadback = 32'd0;
wire [31:0] ctrlReadback = 32'd0; // gte-shadow-merge: OR-ed in after vOut
reg [31:0] vOut;


// gte-tail-forward: the CPU read port sees the write p_wb is about to apply (the last
// microcode step no longer has an empty step after it to wait for it). Only
// on enabled edges: there the arithmetic launched on the previous enabled edge
// has two clk2x periods (pocket.sdc multicycle from sdc_text); a read on the
// other phase sees the registers, which that enabled edge has just written.
wire fwd = i_ce;
wire [15:0] IR1v = (fwd & p_wb.wrIR[1]) ? gteWR.IR13 : IR1;
wire [15:0] IR2v = (fwd & p_wb.wrIR[2]) ? gteWR.IR13 : IR2;
wire [15:0] IR3v = (fwd & p_wb.wrIR[3]) ? gteWR.IR13 : IR3;
wire fR = fwd & p_wb.pushR, fG = fwd & p_wb.pushG, fB = fwd & p_wb.pushB;
wire [31:0] RGB0v = { fB ? CRGB1.c : CRGB0.c, fB ? CRGB1.b : CRGB0.b, fG ? CRGB1.g : CRGB0.g, fR ? CRGB1.r : CRGB0.r };
wire [31:0] RGB1v = { fB ? CRGB2.c : CRGB1.c, fB ? CRGB2.b : CRGB1.b, fG ? CRGB2.g : CRGB1.g, fR ? CRGB2.r : CRGB1.r };
wire [31:0] RGB2v = { fB ? CRGB.c : CRGB2.c, fB ? gteWR.colV : CRGB2.b, fG ? gteWR.colV : CRGB2.g, fR ? gteWR.colV : CRGB2.r };
wire [18:0] FLAGSv = FLAGS | (fwd ? gteWR.updateFlags : 19'd0);
wire FLAG_31v = (|FLAGSv[18:11]) | (|FLAGSv[6:1]);
wire [31:0] macView = (fwd && macEngineWe && macEngineAddr == macCpuAddr) ? macEngineData : macCpuValue;
wire [4:0] R5,G5,B5;
M16TO5 M16TO5InstR( .i(IR1v), .o(R5) );
M16TO5 M16TO5InstG( .i(IR2v), .o(G5) );
M16TO5 M16TO5InstB( .i(IR3v), .o(B5) );

// gte-readback-factor: the case table's read function as one-hot register groups (pRegID[4:2]), each group's
// 4:1 pick on pRegID[1:0] with its sign / zero extension done once (shadow rows stay 0 here, as before).
wire [4:0] rbR = pRegID[4:0];
wire [1:0] rbS = pRegID[1:0];
wire [7:0] rbG = pRegID[5] ? 8'd0 : (8'd1 << rbR[4:2]);
wire [15:0] rbIR  = rbS[1] ? (rbS[0] ? IR3v : IR2v) : (rbS[0] ? IR1v : IR0);
wire [31:0] rbSXY = rbS[1] ? { SY2, SX2 } : (rbS[0] ? { SY1, SX1 } : { SY0, SX0 });
wire [15:0] rbSZ  = rbS[1] ? (rbS[0] ? SZ3 : SZ2) : (rbS[0] ? SZ1 : SZ0);
wire [31:0] rbRGB = rbS[1] ? (rbS[0] ? 32'd0 : RGB2v) : (rbS[0] ? RGB1v : RGB0v);
wire [31:0] rbG7  = rbS[1] ? (rbS[0] ? { 26'd0, cntLeadInput } : 32'd0) : { 17'd0, B5, G5, R5 };
always @(*)
	vOut = ({32{rbG[1] & (rbS == 2'd3)}} & { 16'd0, OTZ })
	     | ({32{rbG[2]}} & {{16{rbIR[15]}}, rbIR})
	     | ({32{rbG[3]}} & rbSXY)
	     | ({32{rbG[4]}} & { 16'd0, rbSZ })
	     | ({32{rbG[5]}} & rbRGB)
	     | ({32{rbG[6]}} & macView)
	     | ({32{rbG[7]}} & rbG7)
	     | ({32{pRegID[5] & (rbR == 5'h1F)}} & { FLAG_31v, FLAGSv, 12'd0 });

(* keep = 1 *) wire [31:0] vOutRest = vOut;
assign o_dataOut = vOutRest | (shadowHit ? shadow_q : 32'd0);   // gte-shadow-merge

// synthesis translate_off
// gte-mac-drain self-check: the held word, captured as before, against the live port at the drain edge
reg [1:0] macPendingAddrOld;
reg [31:0] macPendingDataOld;
always @(posedge i_clk) if (i_ce && i_nRst && macCpuWe && macEngineWe && macEngineAddr != i_regID[1:0]) begin
    macPendingAddrOld <= i_regID[1:0]; macPendingDataOld <= i_dataIn; $display("MAC-DRAIN pend %0t", $time);
end
always @(posedge i_clk) if (!i_ce && macPending && (macPendingAddrOld !== i_regID[1:0] || macPendingDataOld !== i_dataIn))
    $display("MAC-DRAIN differs %0t", $time);
// synthesis translate_on
endmodule
