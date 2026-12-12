// SPDX-License-Identifier: Apache-2.0
// Split SW/LW across two words. Accept W first on beat 0 and AW first
// on beat 1. Stall instruction and data reads, then exercise a ROM loop.
module tb_early;
  bit clk, rst_n;
  always #5 clk = !clk;
  wire [31:0] ia, da, wa, wd;
  wire [3:0] ws;
  wire iv, ir, av, rr, aw, w, br;
  bit iresp, rresp, bresp;
  logic [31:0] insn, rd;
  int cycles, writes, reads, hits, iterations;
  bit saw_aw, saw_w, loaded;
  wire accept_i = cycles[0];
  wire accept_a = cycles[1:0] == 3;
  wire accept_aw = (writes == 0) ? saw_w : 1'b1;
  wire accept_w = (writes == 0) ? 1'b1 : saw_aw;
  rv32i #(.RESET_PC(0), .ZICSR(1), .C_EXT(1), .MISALIGN(1), .FETCH_EARLY(2),
          .LSU_EARLY(1), .ROM_FAST(1), .IBUF(1)) dut (
    .clk, .rst_n, .i_araddr(ia), .i_arvalid(iv), .i_arready(accept_i),
    .i_rdata(insn), .i_rresp(2'b0), .i_rvalid(iresp), .i_rready(ir),
    .d_araddr(da), .d_arvalid(av), .d_arready(accept_a),
    .d_rdata(rd), .d_rresp(2'b0), .d_rvalid(rresp), .d_rready(rr),
    .d_awaddr(wa), .d_awvalid(aw), .d_awready(accept_aw),
    .d_wdata(wd), .d_wstrb(ws), .d_wvalid(w), .d_wready(accept_w),
    .d_bresp(2'b0), .d_bvalid(bresp), .d_bready(br),
    .dm_halt_req_i(1'b0), .dm_resume_req_i(1'b0), .dm_acc_en_i(1'b0),
    .dm_acc_write_i(1'b0), .dm_acc_regno_i(16'b0), .dm_acc_wdata_i(32'b0),
    .irq_m_soft_i(1'b0), .irq_m_timer_i(1'b0), .irq_m_ext_i(1'b0),
    .irq_fast_i(15'b0), .irq_nm_i(1'b0));
  initial begin
    repeat (3) @(negedge clk);
    rst_n = 1;
  end
  assert property (@(posedge clk) iv && !accept_i |=> iv && $stable(ia));
  assert property (@(posedge clk) av && !accept_a |=> av && $stable(da));
  assert property (@(posedge clk) aw && !accept_aw |=> aw && $stable(wa));
  assert property (@(posedge clk) w && !accept_w |=> w && $stable({wd,ws}));
  always @(posedge clk) if (rst_n) begin
    cycles <= cycles + 1;
    if (cycles > 150) $fatal(1,"timeout pc=%h",dut.pc_q);
    if (dut.ibuf_hit) hits <= hits + 1;
    if (iresp && ir) iresp <= 0;
    if (iv && accept_i) begin
      iresp <= 1;
      case (ia)
         0: insn <= 32'h800000b7; // lui x1,0x80000
         4: insn <= 32'h34500113; // addi x2,x0,0x345
         8: insn <= 32'h0020a1a3; // sw x2,3(x1)
        12: insn <= 32'h0030a183; // lw x3,3(x1)
        16: insn <= 32'h00300213; // addi x4,x0,3
        20: insn <= 32'hfff20213; // addi x4,x4,-1
        24: insn <= 32'hfe021ee3; // bne x4,x0,-4
        28: insn <= 32'h0020b023; // illegal store
        default: $fatal(1,"unexpected fetch %h",ia);
      endcase
    end
    if (aw && accept_aw) begin
      if (saw_aw || writes >= 2 || wa != 32'h80000000 + writes*4) $fatal(1,"AW");
      saw_aw <= 1;
    end
    if (w && accept_w) begin
      if (saw_w || writes >= 2 ||
          (writes == 0 ? {wd,ws} != 36'h450000008 : {wd,ws} != 36'h000000037))
        $fatal(1,"W %h %h",wd,ws);
      saw_w <= 1;
    end
    if (saw_aw && saw_w) begin
      saw_aw <= 0;
      saw_w <= 0;
      bresp <= 1;
      writes <= writes + 1;
    end
    if (br && bresp) bresp <= 0;
    if (av && accept_a) begin
      if (reads >= 2 || da != 32'h80000000 + reads*4) $fatal(1,"AR");
      rd <= reads == 0 ? 32'h45aaaaaa : 32'hbb000003;
      rresp <= 1;
      reads <= reads + 1;
    end
    if (rr && rresp) rresp <= 0;
    if (dut.rf_we && dut.rf_waddr == 3) begin
      if (dut.rf_wdata != 32'h345) $fatal(1,"split LW");
      loaded <= 1;
    end
    if (dut.retire_ev && dut.pc_q == 24) iterations <= iterations + 1;
    if (dut.ex_trap) begin
      if (aw || w || av || dut.pc_q != 28 || !loaded || iterations != 3 ||
          reads != 2 || writes != 2 || hits != 4) $fatal(1,"trap or loop");
      $display("PASS stalled early fetch, independent AW/W, split SW/LW, ROM hits and illegal store");
      $finish;
    end
  end
endmodule
