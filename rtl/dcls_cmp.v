// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 WiSilicon. All rights reserved.
// copy of common/dcls/dcls_cmp.v for the RV32I_S delivery -- do not edit here; edit common/dcls/dcls_cmp.v and recopy (G6 checks that both are identical below this line)
// dcls_cmp.v -- DCLS comparator: bit-wise compare, latched error, error counter, self-test.
//
// Compare  diff = a_i ^ b_cmp, where b_cmp = b_i with the self-test bit inverted during the one
//          injection cycle (inj = one-hot mask, only in that cycle).
//          mis    = en_i & |diff                the error path (OR reduction of every bit)
//          mis_x  = en_i & |(diff & ~inj)       a real mismatch outside the injected bit
//          mis_st = en_i & |(diff &  inj)       the injected bit seen through the XOR
// Error    err_q (the latch behind err_o) is set in the cycle after its set condition
//          e_set = mis | ext_err_i (ext_err_i is NOT gated by en_i: dcls_rst cross-check and
//          release watchdog) or a self-test failure, and is held until clr_i. A mismatch in the
//          same cycle as clr_i wins (the error stays set). rst_ni (the main reset) clears it:
//          the error evidence does not survive a reset (functional scope).
// Counter  cnt_o counts cycles with a REAL error (mis_x in the injection cycle, else mis, or
//          ext_err_i), saturating at all-ones; clr_i clears it (to 1 on a same-cycle error).
//          A self-test never counts.
// Self-test (end to end through the real error path)
//          A rising edge of selftest_i makes a request; it starts as soon as en_i is high (a
//          request still pending after PEND_LIM cycles fails: the comparator is never enabled).
//          Start: one injection cycle inverts the b-side bit chosen by a rotating one-hot mask
//          (successive self-tests walk through all W bits). The injected difference must travel
//          XOR -> OR reduction (mis) -> set condition -> err_q -> err_o: the self-test passes
//          only if, in the cycle after the injection, err_o is high AND the injected bit was
//          seen (mis_st). Pass -> st_ok_o; no pass within ST_LIM cycles -> st_fail (sets err_q,
//          also ORed into err_o). Both sticky until the next start.
//          Restore: on a pass err_q is cleared again (the self-test leaves no error behind)
//          UNLESS it must be kept: err_q was already set at the start, or a real error (e_real)
//          occurred in the start, injection or check cycle, or occurs in the restore cycle. A
//          real error is therefore never erased or hidden by a self-test, and no clear by
//          software is needed. Visible effect: a passing self-test on a clear comparator raises
//          err_o for exactly one cycle (the proof that the whole path works); consumers of
//          dcls_err_o must tolerate that pulse while they run a self-test. If err_q is already
//          set at the start, the latch cannot be re-proven; the self-test then passes on the
//          injected-bit check alone (the latch has demonstrably reported an error).
//          If a real mismatch hits the injected bit in the injection cycle, the injected
//          difference is cancelled and the self-test fails: safe side, still reported.
// Reset    rst_ni is the main core's reset; everything clears on it.
// Design rules: Verilog-2005, every flop has a reset value, no initial / X / latch.
module dcls_cmp #(
  parameter integer W        = 2,    // compared width (>= 2)
  parameter integer CW       = 8,    // counter width
  parameter integer ST_LIM   = 2,    // self-test: cycles allowed for the flag (1..255)
  parameter integer PEND_LIM = 64    // self-test: cycles a request may wait for en_i (1..255)
) (
  input  wire          clk,
  input  wire          rst_ni,
  input  wire          en_i,        // compare enable (shadow out of reset)
  input  wire [W-1:0]  a_i,         // reference side (delayed main outputs)
  input  wire [W-1:0]  b_i,         // checked side (shadow outputs)
  input  wire          ext_err_i,   // other error source (reset-chain checks)
  input  wire          selftest_i,
  input  wire          clr_i,
  output wire          err_o,
  output wire [CW-1:0] cnt_o,
  output wire          st_ok_o
);
  localparam integer ST_LASTI = ST_LIM - 1;
  localparam [7:0]   ST_LAST  = ST_LASTI[7:0];
  localparam integer PD_LASTI = PEND_LIM - 1;
  localparam [7:0]   PD_LAST  = PD_LASTI[7:0];

  generate
    if (ST_LIM < 1 || ST_LIM > 255 || PEND_LIM < 1 || PEND_LIM > 255 || W < 2) begin : g_bad_param
      DCLS_CMP_PARAM_OUT_OF_RANGE u_bad_param ();
    end
  endgenerate

  reg  [W-1:0]  mask_q;     // one-hot self-test bit
  reg           st_in_q;    // selftest_i delayed (edge detect)
  reg           st_pend_q;  // request waiting for en_i
  reg  [7:0]    st_ptmr_q;  // pending time
  reg           st_inj_q;   // injection cycle
  reg           st_wait_q;  // check cycle(s)
  reg  [7:0]    st_tmr_q;
  reg           st_keep_q;  // err_q must not be restored at the end of this self-test
  reg           st_ok_q, st_fail_q;
  reg           mis_st_q;   // registered injected-bit flag
  reg           err_q;
  reg  [CW-1:0] cnt_q;

  wire [W-1:0] inj    = mask_q & {W{st_inj_q}};
  wire [W-1:0] b_eff  = b_i ^ inj;
  wire [W-1:0] b_cmp  = b_eff;
  wire [W-1:0] diff   = a_i ^ b_cmp;
  wire         mis    = en_i & (|diff);
  wire         mis_x  = en_i & (|(diff & ~inj));
  wire         mis_st = en_i & (|(diff & inj));
  wire         e_set  = mis | ext_err_i;
  wire         e_real = (st_inj_q ? mis_x : mis) | ext_err_i;

  wire st_rise  = selftest_i & ~st_in_q;
  wire st_start = (st_rise | st_pend_q) & en_i & ~st_inj_q & ~st_wait_q;
  wire st_pass  = mis_st_q & err_o;
  wire st_hit   = st_wait_q & st_pass;
  wire st_to    = st_wait_q & ~st_pass & (st_tmr_q >= ST_LAST);
  wire st_pto   = st_pend_q & ~st_start & (st_ptmr_q >= PD_LAST);
  wire st_bad   = st_to | st_pto;    // MUT:st_always_ok
  wire st_rest  = st_hit & ~st_keep_q;

  always @(posedge clk or negedge rst_ni) begin
    if (!rst_ni) begin
      mask_q    <= {{(W-1){1'b0}}, 1'b1};
      st_in_q   <= 1'b0;
      st_pend_q <= 1'b0;
      st_ptmr_q <= 8'd0;
      st_inj_q  <= 1'b0;
      st_wait_q <= 1'b0;
      st_tmr_q  <= 8'd0;
      st_keep_q <= 1'b0;
      st_ok_q   <= 1'b0;
      st_fail_q <= 1'b0;
      mis_st_q  <= 1'b0;
      err_q     <= 1'b0;
      cnt_q     <= {CW{1'b0}};
    end else begin
      st_in_q  <= selftest_i;
      mis_st_q <= mis_st;
      // self-test sequencer
      if (st_start) begin
        st_inj_q  <= 1'b1;
        st_pend_q <= 1'b0;
        st_ok_q   <= 1'b0;
        st_fail_q <= 1'b0;
        st_keep_q <= err_q | e_real;
      end else begin
        st_inj_q <= 1'b0;
        if (st_inj_q || st_wait_q) st_keep_q <= st_keep_q | e_real;
        if (st_pto) begin
          st_pend_q <= 1'b0;
          st_ok_q   <= 1'b0;
          st_fail_q <= 1'b1;
        end else if (st_rise && !st_pend_q) begin
          st_pend_q <= 1'b1;
          st_ptmr_q <= 8'd0;
        end else if (st_pend_q) begin
          st_ptmr_q <= st_ptmr_q + 8'd1;
        end
      end
      if (st_inj_q) begin
        st_wait_q <= 1'b1;
        st_tmr_q  <= 8'd0;
      end else if (st_hit || st_to) begin
        st_wait_q <= 1'b0;
        st_ok_q   <= st_hit;                          // MUT:st_always_ok
        st_fail_q <= st_to;                           // MUT:st_always_ok
        mask_q    <= {mask_q[W-2:0], mask_q[W-1]};    // MUT:mask_norot
      end else if (st_wait_q) begin
        st_tmr_q <= st_tmr_q + 8'd1;
      end
      // latched error and counter
      err_q <= e_set | st_bad | (err_q & ~clr_i & ~st_rest);           // MUT:clr_wins MUT:st_clears_err MUT:errq0
      if (clr_i)
        cnt_q <= e_real ? {{(CW-1){1'b0}}, 1'b1} : {CW{1'b0}};        // MUT:clr_cnt0
      else if (e_real && cnt_q != {CW{1'b1}})                         // MUT:cnt_nosat
        cnt_q <= cnt_q + {{(CW-1){1'b0}}, 1'b1};
    end
  end

  assign err_o   = err_q | st_fail_q;
  assign cnt_o   = cnt_q;
  assign st_ok_o = st_ok_q;
endmodule
