// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 WiSilicon. All rights reserved.
// fusa_dcls_probe.sv -- M0 DCLS FuSa 驗證的觀察／注入頂層（Verilator --top-module fusa_dcls_top）。
//
// 本模組把 tb_m0 實例化為 tb，只做兩件事：依 +fusa_mode 施加一個指定故障，並輸出 FUSA_* 觀察行。
// 是否 PASS 由 fusa/verify.py 依觀察行判定；probe 與 testbench 都不下 FuSa 結論。
//
// +fusa_mode=<m>（預設 baseline）
//   baseline        不注入，觀察整個 SoC 測試
//   cmp_a           比較邊界 a 側（main 經延遲後，u_dly_out 末級暫存器）翻轉 1 bit，暫態（到下一個 posedge 為止）
//   cmp_b           比較邊界 b 側（shadow 輸出 s_out）強制翻轉 1 bit，跨一個 posedge
//                   cmp_a / cmp_b：告警後保持 HOLD cycles 檢查 latch，再拉 dcls_err_clr_i 1 cycle，檢查清除
//   core_pc         shadow 核心 pc_q 翻轉 1 bit（核心內部故障傳到比較邊界）
//   selftest        拉 dcls_selftest_i 1 cycle，觀察 1-cycle 告警脈衝與 st_ok
//   rst_a / rst_b / rst_ab
//                   從 reset 起把 dcls_rst 的 chain A（shadow reset）／chain B（比較致能）／兩者末級卡 0
// +fusa_bit=<b>     cmp_a / cmp_b / core_pc 的位元（預設 0）
// +fusa_cycle=<k>   注入時間（tb.cycles，預設 600）
// +fusa_ctl=<c>     判定邏輯的對照組（結果不得作為正式證據）
//   no_alarm        注入同時把比較致能 cmp_en 強制為 0：故障不可能被偵測，verify.py 必須判 FAIL
//   no_hit          只輸出計畫，不施加故障：verify.py 必須判 BLOCKED
//
// 觀察行（cycle 皆為 tb.cycles）
//   FUSA_CONFIG dcls=<0|1> delay=<n> width=<n> mode=<m> bit=<b> cycle=<k> ctl=<c>
//   FUSA_RESET_RELEASE cycle=..   FUSA_CMP_EN cycle=..
//   FUSA_INJECT cycle=.. target=.. bit=.. before=.. after=..   FUSA_RELEASE cycle=..
//   FUSA_ALARM_RISE cycle=..   FUSA_ALARM_FALL cycle=..   FUSA_STOK cycle=.. value=..
//   FUSA_SELFTEST cycle=..   FUSA_CLEAR cycle=..   FUSA_WINDOW_END cycle=..
//   FUSA_END cycle=.. err=.. st_ok=..
`timescale 1ns/1ps
/* verilator lint_off DECLFILENAME */
/* verilator lint_off BLKSEQ */
module fusa_dcls_top;
  tb_m0 tb();

  localparam int HOLD   = 16;   // 告警後檢查 latch 的 cycle 數
  localparam int WINDOW = 24;   // 注入後的觀察窗（工程測試上限，非核准的 FTTI）
  localparam int POST   = 8;    // 清除後的觀察 cycle 數

  string mode = "baseline", ctl = "none";
  int    fbit = 0, fcycle = 600;
  int    inject_cycle = -1, end_cycle = -1, clr_at = -1;
  bit    prev_err = 0, prev_stok = 0, prev_en = 0, released = 0, done = 0;

`ifdef M0_DCLS
  localparam int DCLS = 1, DLY = 2, OW = 187;
`else
  localparam int DCLS = 0, DLY = 0, OW = 0;
`endif

  initial begin
    void'($value$plusargs("fusa_mode=%s", mode));
    void'($value$plusargs("fusa_bit=%d", fbit));
    void'($value$plusargs("fusa_cycle=%d", fcycle));
    void'($value$plusargs("fusa_ctl=%s", ctl));
    $display("FUSA_CONFIG dcls=%0d delay=%0d width=%0d mode=%s bit=%0d cycle=%0d ctl=%s",
             DCLS, DLY, OW, mode, fbit, fcycle, ctl);
    if (DCLS == 0 && mode != "baseline") $fatal(1, "fusa_mode=%s needs M0_DCLS", mode);
`ifdef M0_DCLS
    // reset 鏈卡 0：從時間 0 起強制（永久故障）
    if (mode == "rst_a" || mode == "rst_ab") force tb.dut.cpu.u_rst.g_a[1].q = 1'b0;
    if (mode == "rst_b" || mode == "rst_ab") force tb.dut.cpu.u_rst.g_b[1].q = 1'b0;
    if (mode == "rst_a" || mode == "rst_b" || mode == "rst_ab")
      $display("FUSA_INJECT cycle=0 target=%s bit=0 before=1 after=0", mode);
`endif
  end

  // ---------------------------------------------------------------- 觀察
  // posedge 後 #1 取樣（暫存器已更新），cycle 為該 posedge 當時的 tb.cycles（tb 在 negedge 遞增）。
  // 例：tb.cycles=k 的 negedge 注入，下一個 posedge 就鎖住告警 → FUSA_ALARM_RISE cycle=k（延遲 0 = 1 個時脈邊緣）。
  always @(posedge tb.clk) begin
    #1;
    if (tb.reset_n && !released) begin
      released = 1;
      $display("FUSA_RESET_RELEASE cycle=%0d", tb.cycles);
      if (mode == "rst_a" || mode == "rst_b" || mode == "rst_ab") inject_cycle = tb.cycles;
    end
    if (tb.dcls_err !== prev_err)
      $display("FUSA_ALARM_%s cycle=%0d", tb.dcls_err ? "RISE" : "FALL", tb.cycles);
    if (tb.dcls_st_ok !== prev_stok)
      $display("FUSA_STOK cycle=%0d value=%0d", tb.cycles, tb.dcls_st_ok);
`ifdef M0_DCLS
    if (tb.dut.cpu.cmp_en && !prev_en) $display("FUSA_CMP_EN cycle=%0d", tb.cycles);
    prev_en = tb.dut.cpu.cmp_en;
`endif
    prev_err = tb.dcls_err;
    prev_stok = tb.dcls_st_ok;
  end

  // ---------------------------------------------------------------- 注入（negedge，與 tb 的 SEU 注入同一相位）
`ifdef M0_DCLS
  logic [OW-1:0] before_v, after_v;
  always @(negedge tb.clk) if (tb.reset_n && inject_cycle < 0 && tb.cycles == fcycle &&
                               (mode == "cmp_a" || mode == "cmp_b" || mode == "core_pc" || mode == "selftest")) begin
    if (fbit < 0 || fbit >= ((mode == "core_pc") ? 32 : OW)) $fatal(1, "fusa_bit %0d out of range", fbit);
    inject_cycle = tb.cycles;
    if (ctl == "no_alarm") force tb.dut.cpu.cmp_en = 1'b0;
    if (ctl == "no_hit") begin
      $display("FUSA_PLAN cycle=%0d target=%s bit=%0d (not applied)", tb.cycles, mode, fbit);
    end else if (mode == "cmp_a") begin
      before_v = tb.dut.cpu.u_dly_out.g_stage[1].q;
      tb.dut.cpu.u_dly_out.g_stage[1].q[fbit] = ~tb.dut.cpu.u_dly_out.g_stage[1].q[fbit];
      after_v = tb.dut.cpu.u_dly_out.g_stage[1].q;
      $display("FUSA_INJECT cycle=%0d target=cmp_a bit=%0d before=%0h after=%0h", tb.cycles, fbit, before_v, after_v);
    end else if (mode == "cmp_b") begin
      before_v = tb.dut.cpu.s_out;
      after_v = before_v ^ ({{(OW-1){1'b0}}, 1'b1} << fbit);
      force tb.dut.cpu.s_out = after_v;
      $display("FUSA_INJECT cycle=%0d target=cmp_b bit=%0d before=%0h after=%0h", tb.cycles, fbit, before_v,
               tb.dut.cpu.s_out);
      @(posedge tb.clk);
      #1 release tb.dut.cpu.s_out;
      $display("FUSA_RELEASE cycle=%0d", tb.cycles);
    end else if (mode == "core_pc") begin
      before_v = {{(OW-32){1'b0}}, tb.dut.cpu.u_shadow.pc_q};
      tb.dut.cpu.u_shadow.pc_q[fbit] = ~tb.dut.cpu.u_shadow.pc_q[fbit];
      after_v = {{(OW-32){1'b0}}, tb.dut.cpu.u_shadow.pc_q};
      $display("FUSA_INJECT cycle=%0d target=core_pc bit=%0d before=%0h after=%0h", tb.cycles, fbit, before_v, after_v);
    end else begin  // selftest
      tb.dcls_st_req = 1;
      $display("FUSA_SELFTEST cycle=%0d", tb.cycles);
      @(negedge tb.clk);
      tb.dcls_st_req = 0;
    end
  end

  // cmp_a / cmp_b：告警後保持 HOLD cycles，再清除
  always @(negedge tb.clk) if (tb.reset_n && (mode == "cmp_a" || mode == "cmp_b") && ctl == "none" &&
                               inject_cycle >= 0 && clr_at < 0 && tb.cycles == inject_cycle + HOLD) begin
    clr_at = tb.cycles;
    tb.dcls_clr = 1;
    $display("FUSA_CLEAR cycle=%0d", tb.cycles);
    @(negedge tb.clk);
    tb.dcls_clr = 0;
  end
`endif

  // ---------------------------------------------------------------- 觀察窗結束
  always @(negedge tb.clk) if (!done && inject_cycle >= 0 && mode != "baseline" && mode != "selftest") begin
    if (end_cycle < 0) end_cycle = inject_cycle + ((clr_at >= 0 || mode == "cmp_a" || mode == "cmp_b") &&
                                                   ctl == "none" ? HOLD + POST : WINDOW);
    if (tb.cycles >= end_cycle) begin
      done = 1;
      $display("FUSA_WINDOW_END cycle=%0d", tb.cycles);
      $finish;
    end
  end

  final $display("FUSA_END cycle=%0d err=%0d st_ok=%0d", tb.cycles, tb.dcls_err, tb.dcls_st_ok);
endmodule
