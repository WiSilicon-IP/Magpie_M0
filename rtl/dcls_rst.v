// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 WiSilicon. All rights reserved.
// copy of common/dcls/dcls_rst.v for the RV32I_S delivery -- do not edit here; edit common/dcls/dcls_rst.v and recopy (G6 checks that both are identical below this line)
// dcls_rst.v -- DCLS shadow reset and comparator enable, released N cycles after main.
//   rst_ni        external active-low reset (the same net that resets the main core).
//                 Assertion may be asynchronous; DEASSERTION MUST BE SYNCHRONOUS to clk (the main
//                 core uses rst_n directly and this block counts clock edges from the release).
//   rst_shadow_no shadow-core reset: chain A, N flops of 1s cleared by rst_ni. Asserted together
//                 with rst_ni, released exactly N rising edges after rst_ni is released.
//   run_o         comparator enable: chain B, an independent copy of chain A (own flops), so a
//                 stuck shadow reset cannot also switch the comparison off.
//   err_o         (a) chain A and chain B disagree (a stuck or upset flop in either chain), or
//                 (b) release watchdog: N+1 edges after rst_ni was released, both chain outputs
//                 must be high. (b) catches the double fault "both chains stuck low", which (a)
//                 cannot see. The watchdog counter saturates at N+1 and only checks; it never
//                 drives the shadow reset or the enable.
//                 The comparator latches err_o into dcls_err_o (not gated by run_o).
// Known limit: a common-cause fault that holds rst_ni itself, or the clock, is outside this
// block's reach (main is held/stopped too). Faults are assumed single and independent per flop;
// the two chains and the watchdog must be kept apart by synthesis (keep / dont_touch).
// Deterministic: a reset pulse of any length or phase, including one that arrives while the
// shadow is still held, restarts both counts and the watchdog from 0. 1 <= N <= 254.
// Design rules: Verilog-2005, every flop has a reset value, no initial / X / latch.
module dcls_rst #(
  parameter integer N = 2    // shadow lag in cycles (1..254)
) (
  input  wire clk,
  input  wire rst_ni,
  output wire rst_shadow_no,
  output wire run_o,
  output wire err_o
);
  localparam integer WD_LASTI = N + 1;
  localparam [7:0]   WD_LAST  = WD_LASTI[7:0];

  wire ca [0:N];
  wire cb [0:N];
  assign ca[0] = 1'b1;
  assign cb[0] = 1'b1;

  genvar s;
  generate
    if (N < 1 || N > 254) begin : g_N_must_be_1_to_254
      DCLS_RST_N_MUST_BE_1_TO_254 u_bad_param ();
    end
    for (s = 0; s < N; s = s + 1) begin : g_a
      (* keep = "true" *) reg q;
      always @(posedge clk or negedge rst_ni) begin
        if (!rst_ni) q <= 1'b0;
        else         q <= ca[s];
      end
      assign ca[s+1] = q;
    end
    for (s = 0; s < N; s = s + 1) begin : g_b
      (* keep = "true" *) reg q;
      always @(posedge clk or negedge rst_ni) begin
        if (!rst_ni) q <= 1'b0;
        else         q <= cb[s];
      end
      assign cb[s+1] = q;
    end
  endgenerate

  (* keep = "true" *) reg [7:0] wd_q;   // edges since the release, saturating at N+1
  always @(posedge clk or negedge rst_ni) begin
    if (!rst_ni)              wd_q <= 8'd0;
    else if (wd_q != WD_LAST) wd_q <= wd_q + 8'd1;
  end
  wire wd_err = (wd_q == WD_LAST) & ~(ca[N] & cb[N]);   // MUT:no_wd

  assign rst_shadow_no = ca[N];
  assign run_o         = cb[N];                      // MUT:en_shared
  assign err_o         = (ca[N] ^ cb[N]) | wd_err;   // MUT:en_shared
endmodule
