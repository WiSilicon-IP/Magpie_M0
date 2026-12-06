// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 WiSilicon. All rights reserved.
module rv32_dbg #(parameter [31:0] RESET_PC = 32'h8000_0000, parameter integer C_EXT = 0, parameter [31:0] MISA_VAL = 32'h4000_0100, parameter integer DEBUG_STD = 0) (
  input wire clk,
  input wire rst_n,
  input wire rnmi_pending_i,
  input wire dm_halt_req_i,
  input wire dm_resume_req_i,
  input wire dm_acc_en_i,
  input wire dm_acc_write_i,
  input wire acc_reg,
  input wire acc_wr_ok,
  input wire bnd_ev,
  input wire ebreak_dbg,
  input wire ex_trap,
  input wire rd_rsp,
  input wire wr_rsp,
  input wire i_rvalid,
  input wire [2:0] state_q,
  input wire [15:0] dm_acc_regno_i,
  input wire [31:0] dm_acc_wdata_i,
  input wire [31:0] pc_q,
  input wire [31:0] bnd_pc,
  input wire [31:0] dbg_rf_val,
  input wire [1:0] i_rresp,
  input wire [1:0] d_rresp,
  input wire [1:0] d_bresp,
  output wire in_debug,
  output wire in_halt,
  output wire acc_gpr,
  output wire acc_dcsr,
  output wire acc_dpc,
  output wire acc_misa,
  output wire acc_reg_base,
  output wire acc_rd_ok,
  output wire acc_wr,
  output wire halt_now,
  output wire resume_go,
  output reg dcsr_ebreakm_q,
  output reg dcsr_step_q,
  output reg [31:0] acc_rdata_base,
  output wire [31:1] resume_dpc,
  output wire dm_acc_err_o,
  output wire dm_hart_halted_o,
  output wire debug_mode_o
);
  `include "rv32_defs.vh"



  reg halt_pend_q, resume_q;
  reg [2:0] dcsr_cause_q;
  reg [31:2] dpc_q;
  reg dpc_bit1_q;
  assign in_debug = (state_q == S_DEBUG);
  assign in_halt = (state_q == S_HALT);
  assign acc_gpr = (dm_acc_regno_i[15:5] == 11'b0001_0000_000);   // 0x1000-0x101f
  assign acc_dcsr = (dm_acc_regno_i == 16'h07b0);
  assign acc_dpc = (dm_acc_regno_i == 16'h07b1);
  assign acc_misa = (dm_acc_regno_i == 16'h0301);
  assign acc_reg_base = acc_gpr || acc_dcsr || acc_dpc || acc_misa;
  assign acc_rd_ok = (in_debug || in_halt) && acc_reg;
  assign acc_wr = dm_acc_en_i && dm_acc_write_i && acc_wr_ok;
  wire [31:0] dcsr_val  = {4'd4, 12'd0, dcsr_ebreakm_q, 4'd0, (DEBUG_STD != 0), 1'b0,
                           dcsr_cause_q, 2'd0, ((DEBUG_STD != 0) && rnmi_pending_i),
                           dcsr_step_q, 2'b11};
  always @(*) begin
    if (!acc_rd_ok)
      acc_rdata_base = 32'd0;
    else if (acc_gpr)
      acc_rdata_base = dbg_rf_val;
    else if (acc_dcsr)
      acc_rdata_base = dcsr_val;
    else if (acc_dpc)
      acc_rdata_base = {dpc_q, ((C_EXT != 0) && dpc_bit1_q), 1'b0};
    else
      acc_rdata_base = MISA_VAL;
  end
  assign dm_acc_err_o     = dm_acc_en_i && (dm_acc_write_i ? !acc_wr_ok : !acc_rd_ok);
  assign dm_hart_halted_o = in_debug || in_halt;
  assign debug_mode_o     = in_debug;

  assign halt_now = halt_pend_q || dm_halt_req_i;
  assign resume_go = in_debug && dm_resume_req_i && !resume_q && !dm_halt_req_i;
  assign resume_dpc = (acc_wr && acc_dpc) ? {dm_acc_wdata_i[31:2], ((C_EXT != 0) && dm_acc_wdata_i[1])} : {dpc_q, ((C_EXT != 0) && dpc_bit1_q)};

  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      halt_pend_q <= 1'b0; resume_q <= 1'b0;
      dcsr_ebreakm_q <= 1'b0; dcsr_step_q <= 1'b0; dcsr_cause_q <= 3'd0;
      dpc_q <= RESET_PC[31:2]; dpc_bit1_q <= (C_EXT != 0) && RESET_PC[1];
    end else begin
      resume_q <= dm_resume_req_i;
      if (dm_halt_req_i && !in_debug) halt_pend_q <= 1'b1;
      if ((state_q == S_BOOT && halt_now) || (state_q == S_EXEC && ebreak_dbg) ||
          (state_q == S_HALT && halt_now) || in_debug)
        halt_pend_q <= 1'b0;
      if ((state_q == S_BOOT && halt_now) || (state_q == S_HALT && halt_now))
        dcsr_cause_q <= DC_HALTREQ;
      else if (state_q == S_EXEC && ebreak_dbg) dcsr_cause_q <= DC_EBREAK;
      if ((state_q == S_BOOT && halt_now) ||
          (state_q == S_FETCH_R && i_rvalid && i_rresp != 0) ||
          (state_q == S_EXEC && (ebreak_dbg || ex_trap)) ||
          (rd_rsp && d_rresp != 0) || (wr_rsp && d_bresp != 0)) begin
        dpc_q <= pc_q[31:2]; dpc_bit1_q <= (C_EXT != 0) && pc_q[1];
      end
      if (in_debug && acc_wr && acc_dcsr) begin
        dcsr_ebreakm_q <= dm_acc_wdata_i[15]; dcsr_step_q <= dm_acc_wdata_i[2];
      end
      if (in_debug && acc_wr && acc_dpc) begin
        dpc_q <= dm_acc_wdata_i[31:2]; dpc_bit1_q <= (C_EXT != 0) && dm_acc_wdata_i[1];
      end
      if (bnd_ev && (halt_now || dcsr_step_q)) begin
        if (halt_now) begin halt_pend_q <= 1'b0; dcsr_cause_q <= DC_HALTREQ; end
        else dcsr_cause_q <= DC_STEP;
        dpc_q <= bnd_pc[31:2]; dpc_bit1_q <= (C_EXT != 0) && bnd_pc[1];
      end
    end
  end
  wire unused_bits = &{1'b0, dm_acc_wdata_i[0], pc_q[0], bnd_pc[0]};
endmodule
