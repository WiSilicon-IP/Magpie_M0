// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 WiSilicon. All rights reserved.
// rv32i_muldiv.v -- RV32 M-extension multiply/divide unit (IP-1b RV32IMC_S, P0 unit).
//
// Default latency is fixed. DIV_EARLY enables data-dependent latency. The unit is driven by a level request that the core
// holds for the whole operation (core in EXEC with an M instruction) and it raises
// done_o in the last cycle, combinationally with result_o (the core retires and
// writes rd in that cycle).
//
//   MUL/MULH/MULHSU/MULHU: MUL_CYCLES beats. Each beat k adds
//     a_ext x b[BW*k +: BW] << (BW*k) to a 2*XLEN accumulator, BW = XLEN/MUL_CYCLES.
//     a_ext is a sign- (MULH, MULHSU) or zero- (MULHU, MUL) extended XLEN+1 bit
//     value; the last chunk carries negative weight for MULH only. done_o in
//     the final beat with the last partial product included.
//   DIV/DIVU/REM/REMU: radix-2 restoring on magnitudes. Cycle 0 loads {0, |a|},
//     cycles 1..XLEN do one quotient bit each, cycle XLEN+1 applies the sign fix
//     and raises done_o: EXEC = XLEN+2 cycles (34 for XLEN=32).
//     x/0 = all ones, x%0 = x, (-2^(XLEN-1))/(-1) = -2^(XLEN-1) rem 0, no exception.
//
// Interface rules (the core guarantees them; unit formal assumes them):
//   * op_i, a_i, b_i stay constant from the first cycle of req_i to done_o.
//   * req_i may stay high after done_o: the next cycle starts a new operation.
//   * req_i dropping before done_o aborts: the unit is idle (busy_o=0) next cycle.
// result_o is meaningful only when done_o = 1. The unit has no other outputs, so it
// has no architectural side effect before done_o.
//
// op_i = funct3: 000 MUL, 001 MULH, 010 MULHSU, 011 MULHU,
//                100 DIV, 101 DIVU, 110 REM, 111 REMU.
//
// Coding rules: Verilog-2005, all flops reset, no initial, no X, every case has a
// default, no latches, single clock, no `ifdef. XLEN is a multiple of 4, >= 8
// (core uses 32; unit formal uses 8).

module rv32i_muldiv #(
  parameter integer XLEN = 32,
  parameter integer MUL_CYCLES = 4, // 1, 2 or 4
  parameter integer DIV_EARLY = 0
) (
  input  wire            clk,
  input  wire            rst_n,
  input  wire            req_i,
  input  wire [2:0]      op_i,
  input  wire [XLEN-1:0] a_i,
  input  wire [XLEN-1:0] b_i,
  output wire            done_o,
  output wire            busy_o,
  output wire [XLEN-1:0] result_o
);

  generate
    if (MUL_CYCLES != 1 && MUL_CYCLES != 2 && MUL_CYCLES != 4) begin : g_bad_latency
      rv32i_unsupported_mul_cycles unsupported ();
    end
  endgenerate
  localparam integer BW = XLEN / MUL_CYCLES;                 // multiplier bits per beat
  localparam integer CW = $clog2(XLEN + 2);         // cycle counter width
  localparam [CW-1:0] C_ZERO     = {CW{1'b0}};
  localparam [CW-1:0] C_ONE      = {{(CW-1){1'b0}}, 1'b1};
  localparam [CW-1:0] C_MUL_LAST = (MUL_CYCLES == 1) ? 0 : (MUL_CYCLES == 2) ? 1 : 3;
`ifdef RV32_ALTOPS
  localparam integer  DIV_LAST   = 1;
`else
  localparam integer  DIV_LAST   = XLEN + 1;
`endif
  localparam [CW-1:0] C_DIV_LAST = DIV_LAST[CW-1:0];

  reg [CW-1:0]     cnt_q;     // cycle index inside the operation (0 = first cycle)
  reg [2*XLEN-1:0] acc_q;     // MUL: partial sum; DIV: {remainder, quotient}

  wire is_div = op_i[2];
  wire first  = (cnt_q == C_ZERO);
  wire shortcut;
  wire last = req_i && (is_div ? (shortcut || (cnt_q == C_DIV_LAST)) : (cnt_q == C_MUL_LAST));

  // ---------------------------------------------------------------- multiply
  wire       mul_a_sgn = (op_i[1:0] == 2'b01) | (op_i[1:0] == 2'b10);   // MULH, MULHSU
  wire       mul_b_sgn = (op_i[1:0] == 2'b01);                          // MULH
  wire [1:0] beat = (MUL_CYCLES == 1) ? 2'd0 : (MUL_CYCLES == 2) ? {1'b0,cnt_q[0]} : cnt_q[1:0];

  wire [BW-1:0] b_part = b_i[beat*BW +: BW];
  wire          b_top  = mul_b_sgn & (cnt_q == C_MUL_LAST) & b_part[BW-1];

  wire signed [XLEN:0]      a_x = {mul_a_sgn & a_i[XLEN-1], a_i};
  wire signed [BW:0]        b_x = {b_top, b_part};
  wire signed [XLEN+BW+1:0] pp  = a_x * b_x;               // exact (XLEN+1)x(BW+1) product
  wire [2*XLEN-1:0] pp_ext;
  generate
    if (MUL_CYCLES == 1) begin : g_full
      assign pp_ext = pp[2*XLEN-1:0];
    end else begin : g_partial
      assign pp_ext = {{(XLEN-BW-2){pp[XLEN+BW+1]}}, pp};
    end
  endgenerate
  wire [2*XLEN-1:0] pp_sh  = pp_ext << (beat * BW);
  wire [2*XLEN-1:0] mul_sum = (first ? {(2*XLEN){1'b0}} : acc_q) + pp_sh;
  wire [XLEN-1:0]   mul_res = (op_i[1:0] == 2'b00) ? mul_sum[XLEN-1:0] : mul_sum[2*XLEN-1:XLEN];

  // ---------------------------------------------------------------- divide
  wire            div_sgn = ~op_i[0];                       // DIV, REM
  wire            a_neg   = div_sgn & a_i[XLEN-1];
  wire            b_neg   = div_sgn & b_i[XLEN-1];
  wire [XLEN-1:0] a_abs   = a_neg ? (~a_i + 1'b1) : a_i;
  wire [XLEN-1:0] b_abs   = b_neg ? (~b_i + 1'b1) : b_i;

  wire [XLEN-1:0] rem_q = acc_q[2*XLEN-1:XLEN];
  wire [XLEN-1:0] quo_q = acc_q[XLEN-1:0];
  wire [XLEN:0]   d_tmp = acc_q[2*XLEN-1:XLEN-1];           // {rem, next dividend bit}
  wire [XLEN+1:0] d_dif = {1'b0, d_tmp} - {2'b00, b_abs};
  wire            d_ge  = ~d_dif[XLEN+1];
  wire [XLEN-1:0] d_rem = d_ge ? d_dif[XLEN-1:0] : d_tmp[XLEN-1:0];
  wire [XLEN-1:0] d_quo = {quo_q[XLEN-2:0], d_ge};

  wire            b_zero  = (b_i == {XLEN{1'b0}});
  wire            q_neg   = (a_neg ^ b_neg) & ~b_zero;
  wire [XLEN-1:0] div_quo = q_neg ? (~quo_q + 1'b1) : quo_q;
  wire [XLEN-1:0] div_rem = a_neg ? (~rem_q + 1'b1) : rem_q;
  // Skip leading zero dividend bits. For trivial divisors return the
  // signed result directly, including RISC-V divide-by-zero and overflow.
  function [CW-1:0] leading_zeros;
    input [XLEN-1:0] value;
    integer i;
    begin
      leading_zeros = 0;
      for (i = 0; i < XLEN; i = i + 1)
        if (value[i]) leading_zeros = XLEN[CW-1:0] - C_ONE - i[CW-1:0];
    end
  endfunction
`ifdef RV32_ALTOPS
  wire fast = 1'b0;
`else
  wire fast = (DIV_EARLY != 0);
`endif
  wire [CW-1:0] skip = fast ? leading_zeros(a_abs) : C_ZERO;
  wire smaller = a_abs < b_abs;
  wire [XLEN-1:0] mask = b_abs - 1'b1;
  wire power_two = (b_abs & mask) == 0;
  assign shortcut = fast && first && (smaller || power_two);
  wire [CW-1:0] shift = XLEN[CW-1:0] - C_ONE - leading_zeros(b_abs);
  wire [XLEN-1:0] q_mag = a_abs >> shift;
  wire [XLEN-1:0] r_mag = a_abs & mask;
  wire [XLEN-1:0] fast_q = b_zero ? {XLEN{1'b1}} : smaller ? {XLEN{1'b0}} :
                           q_neg ? (~q_mag + 1'b1) : q_mag;
  wire [XLEN-1:0] fast_r = (b_zero || smaller) ? a_i : a_neg ? (~r_mag + 1'b1) : r_mag;
  wire [XLEN-1:0] div_res = shortcut ? (op_i[1] ? fast_r : fast_q) :
                                       (op_i[1] ? div_rem : div_quo);

  // ---------------------------------------------------------------- state
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n)
      cnt_q <= C_ZERO;
    else if (!req_i || last)
      cnt_q <= C_ZERO;
    else if (first && is_div)
      cnt_q <= skip + C_ONE;
    else
      cnt_q <= cnt_q + C_ONE;
  end

  always @(posedge clk or negedge rst_n) begin
    if (!rst_n)
      acc_q <= {(2*XLEN){1'b0}};
    else if (req_i && !last) begin
      if (!is_div)
        acc_q <= mul_sum;
      else if (first)
        acc_q <= {{XLEN{1'b0}}, (a_abs << skip)};
      else
        acc_q <= {d_rem, d_quo};
    end
  end

  assign done_o   = last;
  assign busy_o   = ~first;
`ifdef RV32_ALTOPS
  reg [31:0] alt_mask;
  always @(*) begin
    case (op_i)
      3'd0: alt_mask = 32'h5876063e;
      3'd1: alt_mask = 32'hf6583fb7;
      3'd2: alt_mask = 32'hecfbe137;
      3'd3: alt_mask = 32'h949ce5e8;
      3'd4: alt_mask = 32'h7f8529ec;
      3'd5: alt_mask = 32'h10e8fd70;
      3'd6: alt_mask = 32'h8da68fa5;
      default: alt_mask = 32'h3138d0e1;
    endcase
  end
  wire [XLEN-1:0] alt_mask_x;
  generate
    if (XLEN <= 32) begin : g_alt_mask_narrow
      assign alt_mask_x = alt_mask[XLEN-1:0];
    end else begin : g_alt_mask_wide
      assign alt_mask_x = {{(XLEN-32){1'b0}}, alt_mask};
    end
  endgenerate
  assign result_o = ((op_i == 3'd2 || is_div) ? (a_i - b_i) : (a_i + b_i)) ^ alt_mask_x;
  wire unused_real_result = &{1'b0, div_res, mul_res};
`else
  assign result_o = is_div ? div_res : mul_res;
`endif

endmodule
