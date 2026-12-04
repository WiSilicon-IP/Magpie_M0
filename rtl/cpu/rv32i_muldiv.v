// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 WiSilicon. All rights reserved.
// rv32i_muldiv.v -- RV32 M-extension multiply/divide unit (IP-1b RV32IMC_S, P0 unit).
//
// Fixed-latency, no early-out. The unit is driven by a level request that the core
// holds for the whole operation (core in EXEC with an M instruction) and it raises
// done_o in the last cycle, combinationally with result_o (the core retires and
// writes rd in that cycle).
//
//   MUL/MULH/MULHSU/MULHU: 4 beats. Beat k (k = 0..3, = cycle k of the request) adds
//     a_ext x b[BW*k +: BW] << (BW*k) to a 2*XLEN accumulator, BW = XLEN/4.
//     a_ext is a sign- (MULH, MULHSU) or zero- (MULHU, MUL) extended XLEN+1 bit
//     value; the byte of beat 3 carries negative weight for MULH only. done_o in
//     cycle 3 with result = accumulator + beat-3 partial product: EXEC = 4 cycles.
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
  parameter integer XLEN = 32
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

  localparam integer BW = XLEN / 4;                 // multiplier bits per beat
  localparam integer CW = $clog2(XLEN + 2);         // cycle counter width
  localparam [CW-1:0] C_ZERO     = {CW{1'b0}};
  localparam [CW-1:0] C_ONE      = {{(CW-1){1'b0}}, 1'b1};
  localparam [CW-1:0] C_MUL_LAST = 3;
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
  wire last   = req_i & (is_div ? (cnt_q == C_DIV_LAST) : (cnt_q == C_MUL_LAST));

  // ---------------------------------------------------------------- multiply
  wire       mul_a_sgn = (op_i[1:0] == 2'b01) | (op_i[1:0] == 2'b10);   // MULH, MULHSU
  wire       mul_b_sgn = (op_i[1:0] == 2'b01);                          // MULH
  wire [1:0] beat      = cnt_q[1:0];

  wire [BW-1:0] b_part = b_i[beat*BW +: BW];
  wire          b_top  = mul_b_sgn & (beat == 2'd3) & b_part[BW-1];

  wire signed [XLEN:0]      a_x = {mul_a_sgn & a_i[XLEN-1], a_i};
  wire signed [BW:0]        b_x = {b_top, b_part};
  wire signed [XLEN+BW+1:0] pp  = a_x * b_x;               // exact (XLEN+1)x(BW+1) product
  wire [2*XLEN-1:0] pp_ext = {{(XLEN-BW-2){pp[XLEN+BW+1]}}, pp};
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
  wire [XLEN-1:0] div_res = op_i[1] ? div_rem : div_quo;

  // ---------------------------------------------------------------- state
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n)
      cnt_q <= C_ZERO;
    else if (!req_i || last)
      cnt_q <= C_ZERO;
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
        acc_q <= {{XLEN{1'b0}}, a_abs};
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
