// SPDX-License-Identifier: Apache-2.0
// Probe every halfword index, then replace a line with the same index.
module ibuf_check #(parameter integer N = 64) (input bit clk, output bit done);
  `include "rv32_defs.vh"
  bit rst_n, flush, debug, trap, hit;
  bit [2:0] state;
  bit [31:0] pc, insn, lookup;
  wire [31:0] result;
  rv32_ifu #(.C_EXT(1), .FETCH_EARLY(2), .ROM_FAST(1), .IBUF(1), .IBUF_ENTRIES(N))
    dut (.clk, .rst_n, .state_q(state), .pc_q(pc), .ir_q(insn), .zc_flush(flush),
         .in_debug(debug), .ex_trap(trap), .early_seq(1'b1), .early_tgt(1'b0),
         .tgt_sel(1'b0), .pc_plus4(lookup), .ibuf_hit(hit), .ibuf_ir(result));

  task automatic fill(input int addr, input int value);
    pc = addr;
    insn = value;
    state = S_EXEC;
    @(negedge clk);
    state = S_FETCH_AR;
  endtask

  task automatic check(input int addr, input bit expected, input int value = 0);
    lookup = addr;
    #1;
    if (hit !== expected || (expected && result !== value))
      $fatal(1, "N=%0d addr=%h hit=%b data=%h", N, addr, hit, result);
  endtask

  initial begin
    @(negedge clk);
    rst_n = 1;
    check(0, 0);
    for (int i = 0; i < N; i++) fill(2*i, (i << 20) | 'h13);
    for (int i = 0; i < N; i++) check(2*i, 1, (i << 20) | 'h13);
    @(negedge clk);
    check(N*2, 0);
    fill(N*2, 'h12300013);
    check(0, 0);
    check(N*2, 1, 'h12300013);
    check(N*2+1, 0);
    check('h10000 + N*2, 0);
    fill('hfffe, 'h13);
    check('hfffe, 0);
    trap = 1;
    fill(0, 'h13);
    trap = 0;
    check(0, 0);
    fill(4, 'h100f); // fence.i
    check(N*2, 0);
    fill(0, 'h13);
    debug = 1;
    @(negedge clk);
    debug = 0;
    check(0, 0);
    fill(0, 'h13);
    flush = 1;
    @(negedge clk);
    flush = 0;
    check(0, 0);
    done = 1;
  end
endmodule

module tb_ibuf;
  bit clk;
  wire a, b, c;
  always #5 clk = !clk;
  ibuf_check #(8) legacy(clk, a);
  ibuf_check #(64) balanced(clk, b);
  ibuf_check #(128) performance(clk, c);
  initial begin
    wait(a && b && c);
    $display("PASS IBUF 8/64/128 indices, conflicts, ROM boundary and invalidation");
    $finish;
  end
  initial #5000 $fatal(1, "IBUF timeout");
endmodule
