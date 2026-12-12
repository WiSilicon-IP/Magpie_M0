// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 WiSilicon. All rights reserved.
module rv32_trap (
  input wire [2:0] state_q,
  input wire i_rvalid,
  input wire [1:0] i_rresp,
  input wire rd_rsp,
  input wire [1:0] d_rresp,
  input wire wr_rsp,
  input wire [1:0] d_bresp,
  input wire fetch_hi_q,
  input wire legal,
  input wire ir_c_q,
  input wire is_ecall,
  input wire is_ebreak,
  input wire mis_insn,
  input wire is_load,
  input wire ex_trap,
  input wire [31:0] pc_q,
  input wire [31:0] maddr_q,
  input wire [31:0] ir_q,
  input wire [31:0] next_pc,
  input wire [31:0] ld_addr,
  input wire [31:0] st_addr,
  input wire [15:0] ir_raw16_q,
  output reg [3:0] zt_code,
  output reg [31:0] zt_tval,
  output wire zc_sync_trap
);
  `include "rv32_defs.vh"


      // exception events (each one ends the instruction instead of retiring it)
      wire zt_fetch = (state_q == S_FETCH_R) && i_rvalid && (i_rresp != 2'b00);
      wire zt_ld    = rd_rsp && (d_rresp != 2'b00);
      wire zt_st    = wr_rsp && (d_bresp != 2'b00);
      always @(*) begin
        if (zt_fetch) begin
          zt_code = 4'd1;  zt_tval = fetch_hi_q ? pc_q + 32'd2 : pc_q;
        end else if (zt_ld) begin
          zt_code = 4'd5;  zt_tval = maddr_q;      // load access fault
        end else if (zt_st) begin
          zt_code = 4'd7;  zt_tval = maddr_q;      // store/AMO access fault
        end else if (!legal) begin
          zt_code = 4'd2;  zt_tval = ir_c_q ? {16'd0, ir_raw16_q} : ir_q;
        end else if (is_ecall) begin
          zt_code = 4'd11; zt_tval = 32'd0;        // environment call from M-mode
        end else if (is_ebreak) begin
          zt_code = 4'd3;  zt_tval = pc_q;         // breakpoint (dcsr.ebreakm = 0)
        end else if (mis_insn) begin
          zt_code = 4'd0;  zt_tval = next_pc;      // instruction address misaligned
        end else if (is_load) begin
          zt_code = 4'd4;  zt_tval = ld_addr;      // load address misaligned
        end else begin
          zt_code = 4'd6;  zt_tval = st_addr;      // store address misaligned
        end
      end
      assign zc_sync_trap = zt_fetch || ex_trap || zt_ld || zt_st;

endmodule
