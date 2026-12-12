// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 WiSilicon. All rights reserved.
// ALU 與下一個 PC 計算（X1：共用運算器）。
// 運算器配置：
//  * 一個 33 位元加減法器 sum = rs1 +/- opb：ADD/SUB/ADDI、SLT/SLTU(I)、所有分支比較
//    （BEQ/BNE 以差值為零判斷，BLT/BGE 看符號與溢位，BLTU/BGEU 看借位），以及 JALR 的 rs1+imm_i。
//  * 一個右移器（33 位元算術右移）：SRL/SRA 直接移；SLL 先把運算元位元反轉、右移、再反轉回來。
//  * 一個 pc+offset 加法器：JAL（imm_j）、分支目標（imm_b）、AUIPC（imm_u）共用。
//  * pc+2/4 遞增器維持獨立：JAL/JALR 的連結值與分支的循序位址必須與目標位址同拍產生。
// 同一拍內同時需要的只有「比較／JALR 目標」與「pc 相對目標」與「pc+2/4」，因此不增加週期。
module rv32_alu (
  input wire [31:0] rs1_val,
  input wire [31:0] rs2_val,
  input wire [31:0] imm_i,
  input wire [31:0] imm_j,
  input wire [31:0] imm_b,
  input wire [31:0] imm_u,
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
  output wire [31:0] pc_imm,      // pc + imm_u（AUIPC 寫回值）
  output reg [31:0] next_pc_base
);
  `include "rv32_defs.vh"

  // ---- 共用加減法器 ----
  // 第二運算元：OP 與分支用 rs2，OP-IMM 與 JALR 用 imm_i
  wire [31:0] opb    = (is_op || is_branch) ? rs2_val : imm_i;
  // 減法：SUB、SLT/SLTU(I)、所有分支；其餘（ADD/ADDI、JALR）為加法。
  // JALR 不看 f3，使任何 f3 的 JALR 目標都與基線相同（rs1+imm_i）。
  wire        do_sub = is_branch ||
                       (!is_jalr && ((f3 == 3'b010) || (f3 == 3'b011) || (is_op && f7[5])));
  wire [32:0] sum    = {1'b0, rs1_val} + {1'b0, opb ^ {32{do_sub}}} + {32'd0, do_sub};
  // 比較結果（僅在 do_sub=1 時有意義）
  wire        lt_u   = !sum[32];                                         // 借位
  wire        lt_s   = (rs1_val[31] ^ opb[31]) ? rs1_val[31] : sum[31];  // 符號不同看 rs1 符號
  wire        eq     = ~|sum[31:0];                                      // 差值為零

  // ---- 共用移位器 ----
  wire [4:0]  shamt  = opb[4:0];
  wire        sh_lft = (f3 == 3'b001);
  wire [31:0] sh_in;
  wire [31:0] sh_res;
  wire        sh_ext = f7[5] && !sh_lft && rs1_val[31];                  // SRA 的符號延伸位元
  wire [32:0] sh_tmp = $signed({sh_ext, sh_in}) >>> shamt;
  wire unused_sh_tmp = &{1'b0, sh_tmp[32]};
  genvar k;
  generate for (k = 0; k < 32; k = k + 1) begin : g_shift_bits
    assign sh_in[k]  = sh_lft ? rs1_val[31-k] : rs1_val[k];
    assign sh_res[k] = sh_lft ? sh_tmp[31-k] : sh_tmp[k];
  end endgenerate

  always @(*) begin
    case (f3)
      3'b000:  alu_res = sum[31:0];
      3'b001:  alu_res = sh_res;
      3'b010:  alu_res = {31'd0, lt_s};
      3'b011:  alu_res = {31'd0, lt_u};
      3'b100:  alu_res = rs1_val ^ opb;
      3'b101:  alu_res = sh_res;
      3'b110:  alu_res = rs1_val | opb;
      default: alu_res = rs1_val & opb;      // 3'b111: AND/ANDI
    endcase
  end

  // ---- 分支條件（rs1 與 rs2 比較，共用上面的減法器）----
  always @(*) begin
    case (f3)
      3'b000:  br_take = eq;
      3'b001:  br_take = !eq;
      3'b100:  br_take = lt_s;
      3'b101:  br_take = !lt_s;
      3'b110:  br_take = lt_u;
      3'b111:  br_take = !lt_u;
      default: br_take = 1'b0;
    endcase
  end

  // ---- 下一個 PC ----
  assign pc_plus4 = pc_q + (ir_c_q ? 32'd2 : 32'd4);
  wire [31:0] pc_off = is_jal ? imm_j : (is_branch ? imm_b : imm_u);
  assign pc_imm = pc_q + pc_off;           // JAL 目標／分支目標／AUIPC 結果

  always @(*) begin
    if (is_jal)
      next_pc_base = pc_imm;
    else if (is_jalr)
      next_pc_base = {sum[31:1], 1'b0};
    else if (is_branch && br_take)
      next_pc_base = pc_imm;
    else
      next_pc_base = pc_plus4;
  end
  wire unused_bits = &{1'b0, f7[6], f7[4:0]};
endmodule
