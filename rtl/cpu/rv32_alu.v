// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 WiSilicon. All rights reserved.
module rv32_alu (
  input wire [31:0] rs1_val,
  input wire [31:0] rs2_val,
  input wire [31:0] imm_i,
  input wire [31:0] imm_j,
  input wire [31:0] imm_b,
  input wire [31:0] pc_q,
  input wire [2:0] f3,
  input wire [6:0] f7,
  input wire is_op,
  input wire is_jal,
  input wire is_jalr,
  input wire is_branch,
  input wire ir_c_q,
  output reg [31:0] alu_res,
  output reg br_take,
  output wire [31:0] pc_plus4,
  output reg [31:0] next_pc_base
);
  `include "rv32_defs.vh"

  wire [31:0] alu_b   = is_op ? rs2_val : imm_i;
  wire        alu_sub = is_op && f7[5];
  wire [4:0]  shamt   = alu_b[4:0];
  wire [31:0] add_res = alu_sub ? (rs1_val - alu_b) : (rs1_val + alu_b);
  wire        lt_s    = ($signed(rs1_val) < $signed(alu_b));
  wire        lt_u    = (rs1_val < alu_b);
  wire [31:0] sra_res = $signed(rs1_val) >>> shamt;   // kept outside ?: (signedness)

  always @(*) begin
    case (f3)
      3'b000:  alu_res = add_res;
      3'b001:  alu_res = rs1_val << shamt;
      3'b010:  alu_res = {31'd0, lt_s};
      3'b011:  alu_res = {31'd0, lt_u};
      3'b100:  alu_res = rs1_val ^ alu_b;
      3'b101:  alu_res = f7[5] ? sra_res : (rs1_val >> shamt);
      3'b110:  alu_res = rs1_val | alu_b;
      default: alu_res = rs1_val & alu_b;      // 3'b111: AND/ANDI
    endcase
  end

  // branch condition (compares rs1 with rs2)
  wire br_eq  = (rs1_val == rs2_val);
  wire br_lt  = ($signed(rs1_val) < $signed(rs2_val));
  wire br_ltu = (rs1_val < rs2_val);

  always @(*) begin
    case (f3)
      3'b000:  br_take = br_eq;
      3'b001:  br_take = !br_eq;
      3'b100:  br_take = br_lt;
      3'b101:  br_take = !br_lt;
      3'b110:  br_take = br_ltu;
      3'b111:  br_take = !br_ltu;
      default: br_take = 1'b0;
    endcase
  end

  assign pc_plus4 = pc_q + (ir_c_q ? 32'd2 : 32'd4);
  wire [31:0] jalr_tgt   = (rs1_val + imm_i) & 32'hffff_fffe;

  always @(*) begin
    if (is_jal)
      next_pc_base = pc_q + imm_j;
    else if (is_jalr)
      next_pc_base = jalr_tgt;
    else if (is_branch && br_take)
      next_pc_base = pc_q + imm_b;
    else
      next_pc_base = pc_plus4;
  end
  wire unused_bits = &{1'b0, f7[6], f7[4:0]};
endmodule
