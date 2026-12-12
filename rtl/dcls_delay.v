// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 WiSilicon. All rights reserved.
// copy of common/dcls/dcls_delay.v for the RV32I_S delivery -- do not edit here; edit common/dcls/dcls_delay.v and recopy (G6 checks that both are identical below this line)
// dcls_delay.v -- DCLS delay line: W-bit input delayed by N clock cycles (N >= 1).
//   q_o in the cycle after edge k equals d_i sampled at edge k-N+1 (N flop stages).
//   All stages reset to 0 asynchronously by rst_ni (active low). N = 0 fails elaboration.
// Used by dcls_wrap-style tops: shadow-core inputs and main-core outputs both pass
// through an N-cycle line so the comparator sees time-aligned values.
// Design rules: Verilog-2005, every flop has a reset value, no initial / X / latch.
module dcls_delay #(
  parameter integer W = 1,   // data width (>= 1)
  parameter integer N = 2    // delay in cycles (>= 1)
) (
  input  wire         clk,
  input  wire         rst_ni,
  input  wire [W-1:0] d_i,
  output wire [W-1:0] q_o
);
  wire [W-1:0] stage [0:N];
  assign stage[0] = d_i;

  genvar s;
  generate
    if (N < 1) begin : g_N_must_be_at_least_1
      DCLS_DELAY_N_MUST_BE_AT_LEAST_1 u_bad_param ();
    end
    for (s = 0; s < N; s = s + 1) begin : g_stage
      reg [W-1:0] q;
      always @(posedge clk or negedge rst_ni) begin
        if (!rst_ni) q <= {W{1'b0}};
        else         q <= stage[s];
      end
      assign stage[s+1] = q;
    end
  endgenerate

  assign q_o = stage[N];
endmodule
