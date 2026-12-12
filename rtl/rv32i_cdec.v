// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 WiSilicon. All rights reserved.
// rv32i_cdec.v -- RV32 C (= Zca on RV32 without F/D) 16-bit -> 32-bit expander
// (IP-1b RV32IMC_S, P0 unit). Pure combinational.
//
// c_i   : a 16-bit parcel with c_i[1:0] != 2'b11 (a compressed instruction).
// i_o   : the equivalent RV32I encoding; 32'h0000_0000 when illegal_o = 1, so the
//         core's existing 32-bit legality check also rejects it.
// illegal_o: reserved / unsupported compressed encoding:
//   * c_i = 16'h0000 and C.ADDI4SPN with nzuimm = 0
//   * C.FLD/C.FLW/C.FSD/C.FSW/C.FLDSP/C.FLWSP/C.FSDSP/C.FSWSP (no F/D)
//   * quadrant 0 funct3 = 100 (reserved)
//   * C.ADDI16SP with nzimm = 0, C.LUI (rd != x2) with nzimm = 0
//   * C.SRLI/C.SRAI/C.SLLI with shamt[5] = 1 (RV32)
//   * C.SUBW/C.ADDW slots and the two reserved slots (c_i[12] = 1 in CA format)
//   * C.LWSP with rd = x0, C.JR with rs1 = x0
//   * c_i[1:0] = 2'b11 (not a compressed parcel; callers do not use this case)
// HINTs expand to their natural RV32I form (no trap, architecturally a no-op):
//   C.NOP imm!=0, C.ADDI rd!=0 imm=0, C.LI/C.LUI/C.MV/C.ADD/C.SLLI rd=x0,
//   C.SLLI/C.SRLI/C.SRAI shamt=0.
//
// Coding rules: Verilog-2005, no initial, no X, every case has a default,
// no latches, no `ifdef.

module rv32i_cdec (
  input  wire [15:0] c_i,
  output reg  [31:0] i_o,
  output reg         illegal_o
);
  `include "rv32_defs.vh"


  // RV32I major opcodes are shared in rv32_defs.vh.

  localparam [4:0] X0 = 5'd0;
  localparam [4:0] X1 = 5'd1;
  localparam [4:0] X2 = 5'd2;

  // register fields
  wire [4:0] r_full  = c_i[11:7];               // rd / rs1 (CR, CI)
  wire [4:0] r2_full = c_i[6:2];                // rs2 (CR, CSS)
  wire [4:0] r_hi_p  = {2'b01, c_i[9:7]};       // rs1' / rd' (CL, CS, CA, CB)
  wire [4:0] r_lo_p  = {2'b01, c_i[4:2]};       // rd' / rs2' (CIW, CL, CS, CA)

  // immediates (sign-extended to 12 bits where signed)
  wire [11:0] imm_ci     = {{6{c_i[12]}}, c_i[12], c_i[6:2]};                 // C.ADDI/LI/ANDI
  wire [5:0]  shamt      = {c_i[12], c_i[6:2]};
  wire [11:0] imm_4spn   = {2'b00, c_i[10:7], c_i[12:11], c_i[5], c_i[6], 2'b00};
  wire [11:0] imm_lw     = {5'b00000, c_i[5], c_i[12:10], c_i[6], 2'b00};
  wire [11:0] imm_16sp   = {{3{c_i[12]}}, c_i[4:3], c_i[5], c_i[2], c_i[6], 4'b0000};
  wire [19:0] imm_lui    = {{14{c_i[12]}}, c_i[12], c_i[6:2]};
  wire [11:0] imm_lwsp   = {4'b0000, c_i[3:2], c_i[12], c_i[6:4], 2'b00};
  wire [11:0] imm_swsp   = {4'b0000, c_i[8:7], c_i[12:9], 2'b00};
  // C.J / C.JAL offset[11:1] -> JAL offset[20:1] (bit 0 is always 0)
  wire [20:1] imm_j      = {{10{c_i[12]}}, c_i[8], c_i[10:9], c_i[6], c_i[7], c_i[2], c_i[11],
                            c_i[5:3]};
  // C.BEQZ / C.BNEZ offset[8:1] -> branch offset[12:1]
  wire [12:1] imm_b      = {{5{c_i[12]}}, c_i[6:5], c_i[2], c_i[11:10], c_i[4:3]};

  // encoders
  function [31:0] enc_i(input [11:0] imm, input [4:0] rs1, input [2:0] f3, input [4:0] rd,
                        input [6:0] opc);
    enc_i = {imm, rs1, f3, rd, opc};
  endfunction
  function [31:0] enc_s(input [11:0] imm, input [4:0] rs2, input [4:0] rs1, input [2:0] f3);
    enc_s = {imm[11:5], rs2, rs1, f3, imm[4:0], OP_STORE};
  endfunction
  function [31:0] enc_r(input [6:0] f7, input [4:0] rs2, input [4:0] rs1, input [2:0] f3,
                        input [4:0] rd, input [6:0] opc);
    enc_r = {f7, rs2, rs1, f3, rd, opc};
  endfunction
  function [31:0] enc_b(input [12:1] imm, input [4:0] rs1, input [2:0] f3);
    enc_b = {imm[12], imm[10:5], X0, rs1, f3, imm[4:1], imm[11], OP_BR};
  endfunction
  function [31:0] enc_j(input [20:1] imm, input [4:0] rd);
    enc_j = {imm[20], imm[10:1], imm[11], imm[19:12], rd, OP_JAL};
  endfunction

  always @(*) begin
    i_o       = 32'h0000_0000;
    illegal_o = 1'b0;
    case ({c_i[15:13], c_i[1:0]})
      // ---------------------------------------------------------- quadrant 0
      5'b000_00: begin                                         // C.ADDI4SPN
        if (imm_4spn == 12'd0) illegal_o = 1'b1;
        else i_o = enc_i(imm_4spn, X2, 3'b000, r_lo_p, OP_IMM);
      end
      5'b010_00: i_o = enc_i(imm_lw, r_hi_p, 3'b010, r_lo_p, OP_LOAD);   // C.LW
      5'b110_00: i_o = enc_s(imm_lw, r_lo_p, r_hi_p, 3'b010);            // C.SW
      // ---------------------------------------------------------- quadrant 1
      5'b000_01: i_o = enc_i(imm_ci, r_full, 3'b000, r_full, OP_IMM);    // C.ADDI / C.NOP
      5'b001_01: i_o = enc_j(imm_j, X1);                                 // C.JAL
      5'b010_01: i_o = enc_i(imm_ci, X0, 3'b000, r_full, OP_IMM);        // C.LI
      5'b011_01: begin
        if (r_full == X2) begin                                // C.ADDI16SP
          if (imm_16sp == 12'd0) illegal_o = 1'b1;
          else i_o = enc_i(imm_16sp, X2, 3'b000, X2, OP_IMM);
        end else begin                                         // C.LUI
          if (shamt == 6'd0) illegal_o = 1'b1;
          else i_o = {imm_lui, r_full, OP_LUI};
        end
      end
      5'b100_01: begin
        case (c_i[11:10])
          2'b00: begin                                         // C.SRLI
            if (c_i[12]) illegal_o = 1'b1;
            else i_o = enc_r(7'b0000000, c_i[6:2], r_hi_p, 3'b101, r_hi_p, OP_IMM);
          end
          2'b01: begin                                         // C.SRAI
            if (c_i[12]) illegal_o = 1'b1;
            else i_o = enc_r(7'b0100000, c_i[6:2], r_hi_p, 3'b101, r_hi_p, OP_IMM);
          end
          2'b10: i_o = enc_i(imm_ci, r_hi_p, 3'b111, r_hi_p, OP_IMM);   // C.ANDI
          default: begin
            if (c_i[12]) illegal_o = 1'b1;                     // C.SUBW/C.ADDW/reserved
            else begin
              case (c_i[6:5])
                2'b00:   i_o = enc_r(7'b0100000, r_lo_p, r_hi_p, 3'b000, r_hi_p, OP_REG); // C.SUB
                2'b01:   i_o = enc_r(7'b0000000, r_lo_p, r_hi_p, 3'b100, r_hi_p, OP_REG); // C.XOR
                2'b10:   i_o = enc_r(7'b0000000, r_lo_p, r_hi_p, 3'b110, r_hi_p, OP_REG); // C.OR
                default: i_o = enc_r(7'b0000000, r_lo_p, r_hi_p, 3'b111, r_hi_p, OP_REG); // C.AND
              endcase
            end
          end
        endcase
      end
      5'b101_01: i_o = enc_j(imm_j, X0);                                 // C.J
      5'b110_01: i_o = enc_b(imm_b, r_hi_p, 3'b000);                     // C.BEQZ
      5'b111_01: i_o = enc_b(imm_b, r_hi_p, 3'b001);                     // C.BNEZ
      // ---------------------------------------------------------- quadrant 2
      5'b000_10: begin                                         // C.SLLI
        if (c_i[12]) illegal_o = 1'b1;
        else i_o = enc_r(7'b0000000, c_i[6:2], r_full, 3'b001, r_full, OP_IMM);
      end
      5'b010_10: begin                                         // C.LWSP
        if (r_full == X0) illegal_o = 1'b1;
        else i_o = enc_i(imm_lwsp, X2, 3'b010, r_full, OP_LOAD);
      end
      5'b100_10: begin
        if (!c_i[12]) begin
          if (r2_full == X0) begin                             // C.JR
            if (r_full == X0) illegal_o = 1'b1;
            else i_o = enc_i(12'd0, r_full, 3'b000, X0, OP_JALR);
          end else                                             // C.MV
            i_o = enc_r(7'b0000000, r2_full, X0, 3'b000, r_full, OP_REG);
        end else begin
          if (r2_full == X0) begin
            if (r_full == X0) i_o = 32'h0010_0073;             // C.EBREAK
            else i_o = enc_i(12'd0, r_full, 3'b000, X1, OP_JALR);   // C.JALR
          end else                                             // C.ADD
            i_o = enc_r(7'b0000000, r2_full, r_full, 3'b000, r_full, OP_REG);
        end
      end
      5'b110_10: i_o = enc_s(imm_swsp, r2_full, X2, 3'b010);             // C.SWSP
      // ---------------------------------------------------------- reserved / F / D
      default: illegal_o = 1'b1;
    endcase
  end

endmodule
