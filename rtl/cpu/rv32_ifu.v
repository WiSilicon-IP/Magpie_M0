// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 WiSilicon. All rights reserved.
module rv32_ifu #(parameter integer C_EXT = 0) (
  input wire clk,
  input wire rst_n,
  input wire [2:0] state_q,
  input wire [31:0] pc_q,
  input wire [31:0] ir_q,
  input wire [31:0] i_rdata,
  input wire [1:0] i_rresp,
  input wire i_rvalid,
  input wire i_arready,
  input wire is_store,
  input wire zc_flush,
  input wire bnd_ev,
  input wire halt_now,
  input wire dcsr_step_q,
  input wire is_jal,
  input wire is_jalr,
  input wire is_branch,
  input wire br_take,
  input wire in_debug,
  input wire resume_go,
  input wire ebreak_dbg,
  input wire ex_trap,
  input wire [31:0] bnd_pc,
  input wire [31:0] pc_plus4,
  output wire ir_c_q,
  output wire fetch_hi_q,
  output wire cbuf_hit,
  output wire [15:0] ir_raw16_q,
  output wire [15:0] fetch_low,
  output wire [15:0] c_parcel,
  output wire [31:0] c_expanded,
  output wire [31:0] i_araddr,
  output wire [2:0] i_arprot,
  output wire i_arvalid,
  output wire i_rready
);
  `include "rv32_defs.vh"


  generate
    if (C_EXT != 0) begin : g_compressed
      reg ir_c_r;
      reg [15:0] ir_raw16_r;
      reg [15:0] cbuf_q, fetch_low_q;
      reg cbuf_v_q, fetch_hi_r;
      reg [31:0] cbuf_addr_q;
      wire c_illegal;
      assign ir_c_q = ir_c_r;
      assign ir_raw16_q = ir_raw16_r;
      assign fetch_hi_q = fetch_hi_r;
      assign fetch_low = fetch_low_q;
      assign cbuf_hit = pc_q[1] && cbuf_v_q && (cbuf_addr_q == {pc_q[31:2], 2'b10});
      assign c_parcel = ((state_q == S_FETCH_AR) && cbuf_hit) ? cbuf_q :
                        (pc_q[1] ? i_rdata[31:16] : i_rdata[15:0]);
      rv32i_cdec u_cdec (.c_i(c_parcel), .i_o(c_expanded), .illegal_o(c_illegal));
      wire unused_c_illegal = &{1'b0, c_illegal};
      always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
          ir_c_r <= 1'b0;
          ir_raw16_r <= 16'd0;
          cbuf_q <= 16'd0;
          cbuf_v_q <= 1'b0;
          cbuf_addr_q <= 32'd0;
          fetch_hi_r <= 1'b0;
          fetch_low_q <= 16'd0;
        end else begin
          if ((state_q == S_FETCH_AR) && cbuf_hit && !fetch_hi_r) begin
            if (cbuf_q[1:0] != 2'b11) begin
              cbuf_v_q <= 1'b0;
              ir_c_r <= 1'b1;
              ir_raw16_r <= cbuf_q;
            end else if (i_arready) begin
              cbuf_v_q <= 1'b0;
              fetch_hi_r <= 1'b1;
              fetch_low_q <= cbuf_q;
            end
          end
          if ((state_q == S_FETCH_R) && i_rvalid && (i_rresp == 2'b00)) begin
            if (fetch_hi_r) begin
              ir_c_r <= 1'b0;
              ir_raw16_r <= fetch_low_q;
              fetch_hi_r <= 1'b0;
              cbuf_q <= i_rdata[31:16];
              cbuf_addr_q <= {pc_q[31:2] + 30'd1, 2'b10};
              cbuf_v_q <= 1'b1;
            end else if (c_parcel[1:0] != 2'b11) begin
              ir_c_r <= 1'b1;
              ir_raw16_r <= c_parcel;
              cbuf_q <= i_rdata[31:16];
              cbuf_addr_q <= {pc_q[31:2], 2'b10};
              cbuf_v_q <= !pc_q[1];
            end else if (pc_q[1]) begin
              fetch_low_q <= c_parcel;
              fetch_hi_r <= 1'b1;
              cbuf_v_q <= 1'b0;
            end else begin
              ir_c_r <= 1'b0;
              ir_raw16_r <= c_parcel;
              cbuf_v_q <= 1'b0;
            end
          end
          if (((state_q == S_EXEC) && is_store) || zc_flush ||
              (bnd_ev && (halt_now || dcsr_step_q)) ||
              (bnd_ev && (bnd_pc != pc_plus4)) ||
              ((state_q == S_EXEC) && (is_jal || is_jalr || (is_branch && br_take) ||
                                       (ir_q == 32'h3020_0073))) ||
              in_debug || resume_go || ebreak_dbg || ex_trap ||
              ((state_q == S_FETCH_R) && i_rvalid && (i_rresp != 2'b00))) begin
            cbuf_v_q <= 1'b0;
            fetch_hi_r <= 1'b0;
          end
        end
      end
    end else begin : g_no_compressed
      assign ir_c_q = 1'b0;
      assign ir_raw16_q = 16'd0;
      assign fetch_hi_q = 1'b0;
      assign fetch_low = 16'd0;
      assign cbuf_hit = 1'b0;
      assign c_parcel = 16'd0;
      assign c_expanded = 32'd0;
    end
  endgenerate

  assign i_araddr  = (C_EXT != 0) ?
                     ((fetch_hi_q || (cbuf_hit && (c_parcel[1:0] == 2'b11))) ?
                      {pc_q[31:2] + 30'd1, 2'b00} : {pc_q[31:2], 2'b00}) : pc_q;
  assign i_arprot  = 3'b101;
  assign i_arvalid = (state_q == S_FETCH_AR) && !(cbuf_hit && !fetch_hi_q && (c_parcel[1:0] != 2'b11));
  assign i_rready  = (state_q == S_FETCH_R);

  wire unused_inputs = &{1'b0, clk, rst_n, ir_q, i_rdata, i_rresp, i_rvalid, i_arready,
    is_store, zc_flush, bnd_ev, halt_now, dcsr_step_q, is_jal, is_jalr, is_branch,
    br_take, in_debug, resume_go, ebreak_dbg, ex_trap, bnd_pc, pc_plus4};
endmodule
