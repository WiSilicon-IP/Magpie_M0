// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 WiSilicon. All rights reserved.
module rv32_idu #(parameter integer M_EXT = 0) (
  input wire [31:0] ir_q,
  output wire [6:0] opc,
  output wire [4:0] rd,
  output wire [2:0] f3,
  output wire [4:0] rs1,
  output wire [4:0] rs2,
  output wire [6:0] f7,
  output wire [31:0] imm_i,
  output wire [31:0] imm_s,
  output wire [31:0] imm_b,
  output wire [31:0] imm_u,
  output wire [31:0] imm_j,
  output wire is_lui,
  output wire is_auipc,
  output wire is_jal,
  output wire is_jalr,
  output wire is_branch,
  output wire is_load,
  output wire is_store,
  output wire is_opimm,
  output wire is_op,
  output wire is_ecall,
  output wire is_ebreak,
  output reg legal_base
);
  `include "rv32_defs.vh"













  // ---------------------------------------------------------------- decode (from ir_q)
  assign opc = ir_q[6:0];
  assign rd = ir_q[11:7];
  assign f3 = ir_q[14:12];
  assign rs1 = ir_q[19:15];
  assign rs2 = ir_q[24:20];
  assign f7 = ir_q[31:25];

  assign imm_i = {{20{ir_q[31]}}, ir_q[31:20]};
  assign imm_s = {{20{ir_q[31]}}, ir_q[31:25], ir_q[11:7]};
  assign imm_b = {{19{ir_q[31]}}, ir_q[31], ir_q[7], ir_q[30:25], ir_q[11:8], 1'b0};
  assign imm_u = {ir_q[31:12], 12'd0};
  assign imm_j = {{11{ir_q[31]}}, ir_q[31], ir_q[19:12], ir_q[20], ir_q[30:21], 1'b0};

  assign is_lui = (opc == OP_LUI);
  assign is_auipc = (opc == OP_AUIPC);
  assign is_jal = (opc == OP_JAL);
  assign is_jalr = (opc == OP_JALR);
  assign is_branch = (opc == OP_BRANCH);
  assign is_load = (opc == OP_LOAD);
  assign is_store = (opc == OP_STORE);
  assign is_opimm = (opc == OP_IMM);
  assign is_op = (opc == OP_OP);
  assign is_ecall = (ir_q == 32'h0000_0073);
  assign is_ebreak = (ir_q == 32'h0010_0073);

  always @(*) begin
    case (opc)
      OP_LUI, OP_AUIPC, OP_JAL: legal_base = 1'b1;
      OP_JALR:   legal_base = (f3 == 3'b000);
      OP_BRANCH: legal_base = (f3 != 3'b010) && (f3 != 3'b011);
      OP_LOAD:   legal_base = (f3 == 3'b000) || (f3 == 3'b001) || (f3 == 3'b010) ||
                         (f3 == 3'b100) || (f3 == 3'b101);
      OP_STORE:  legal_base = (f3 == 3'b000) || (f3 == 3'b001) || (f3 == 3'b010);
      OP_IMM:    legal_base = (f3 == 3'b001) ? (f7 == 7'b0000000) :
                         (f3 == 3'b101) ? ((f7 == 7'b0000000) || (f7 == 7'b0100000)) : 1'b1;
      OP_OP:     legal_base = (f7 == 7'b0000000) ||
                         ((f7 == 7'b0100000) && ((f3 == 3'b000) || (f3 == 3'b101)));
      OP_MISC:   legal_base = (f3 == 3'b000);            // FENCE; FENCE.I (Zifencei) is illegal
      OP_SYSTEM: legal_base = is_ecall || is_ebreak;
      default:   legal_base = 1'b0;
    endcase
    if ((M_EXT != 0) && is_op && (f7 == 7'b0000001))
      legal_base = 1'b1;
    if (ir_q[1:0] != 2'b11)
      legal_base = 1'b0;
  end

endmodule
