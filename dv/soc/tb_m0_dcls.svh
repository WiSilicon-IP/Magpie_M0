// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 WiSilicon. All rights reserved.
// tb_m0_dcls.svh -- tb_m0 的 DCLS 驗證（只在 M0_DCLS 時 include 進 tb_m0 模組內）。
//
// 模式（plusargs）：
//   （無）                   無故障基準：整個 SoC 測試期間 dcls_err 不得拉高
//   +st=<N>                  比較器自測 N 次：每次 dcls_err 恰好 1 cycle 脈衝、dcls_st_ok=1，且不影響韌體
//   +fusa                    FuSa 外部判定（fusa/probe/fusa_dcls_probe.sv）：告警只記錄不判定，
//                            SoC 測試完成時輸出 PASS SoC test (fusa harness)，由 fusa/verify.py 依 FUSA_* 觀察判定
//   +fi_core=<c> +fi_tgt=<t> +fi_bit=<b> +fi_cycle=<k> [+fi_recover=1]
//                            在第 k cycle（negedge）翻轉一個暫存器位元（SEU），觀察 DCLS 是否告警
//     c = 0 main 核心、1 shadow 核心、2 DCLS 輸出延遲線（main→比較器）、3 DCLS 輸入延遲線（→shadow）
//     t（c=0/1）：0 pc_q、1 ir_q、2 state_q、3 maddr_q、4 mwdata_q、5 mwstrb_q、6 regfile（b/32+1 = xN）、
//                 7 mtvec、8 mepc、9 mcause、10 mscratch、11 mul/div acc_q
//     fi_recover=1：告警後 4 cycle 拉 dcls_err_clr_i，要求告警清除且韌體完成（只適用暫態故障，如延遲線）
//
// 每次執行輸出一行 FI_RESULT（故障注入）或 PASS DCLS（基準／自測），由 dv/soc/run_dcls.py 解析：
//   detected   告警（latency = 告警 cycle − 注入 cycle）
//   recovered  告警後清除成功，SoC 測試完成且告警不再出現
//   masked     無告警，SoC 測試通過，main/shadow 架構狀態一致（故障被遮蔽）
//   latent     無告警，SoC 測試通過，但 main/shadow 的 regfile/CSR 不一致（潛伏，尚未傳到輸出）
//   silent     無告警，但 SoC 功能失敗 —— DCLS 漏抓，必須為 0
//   false_alarm 注入前就告警

bit fusa_ext = 0;
int fi_core = -1, fi_tgt = 0, fi_bit = 0, fi_cycle = 0, st_n = 0, fi_recover = 0;
int alarm_cycle = -1, fail_cycle = -1, pass_cycle = -1, clr_cycle = -1;
int st_done = 0, st_pulses = 0, err_len = 0, err_max_len = 0;
bit fi_hit = 0, prev_err = 0, finished = 0;
string fail_msg = "";
event fi_ev;
localparam int FI_TIMEOUT = 40000;      // 正常約 3.7k cycles；故障可能讓韌體卡住
localparam int DLY = 2;                 // rv32i_dcls DELAY

function automatic bit dcls_fi_mode();
  return fi_core >= 0;
endfunction

initial begin
  void'($value$plusargs("fi_core=%d", fi_core));
  void'($value$plusargs("fi_tgt=%d", fi_tgt));
  void'($value$plusargs("fi_bit=%d", fi_bit));
  void'($value$plusargs("fi_cycle=%d", fi_cycle));
  void'($value$plusargs("fi_recover=%d", fi_recover));
  void'($value$plusargs("st=%d", st_n));
  fusa_ext = $test$plusargs("fusa");
  $display("DCLS_CONFIG delay=%0d fi_core=%0d fi_tgt=%0d fi_bit=%0d fi_cycle=%0d recover=%0d st=%0d",
           DLY, fi_core, fi_tgt, fi_bit, fi_cycle, fi_recover, st_n);
end

task automatic finish_with(input string line);
  if (finished) return;
  finished = 1;
  $display("%s", line);
  $finish;
endtask

// ---------------------------------------------------------------- 單一位元翻轉（SEU）
`define M0_FLIP(path, w, off) \
  begin \
    if (fi_bit >= (w)) $fatal(1, "fi_bit %0d out of range for width %0d", fi_bit, (w)); \
    $display("FI_INJECT cycle=%0d core=%0d tgt=%0d bit=%0d before=%0h", cycles, fi_core, fi_tgt, fi_bit, path); \
    path[fi_bit + (off)] = ~path[fi_bit + (off)]; \
    $display("FI_AFTER after=%0h", path); \
  end

`define M0_FLIP_CORE(core) \
  case (fi_tgt) \
    0: `M0_FLIP(core.pc_q, 32, 0) \
    1: `M0_FLIP(core.ir_q, 32, 0) \
    2: `M0_FLIP(core.state_q, 3, 0) \
    3: `M0_FLIP(core.maddr_q, 32, 0) \
    4: `M0_FLIP(core.mwdata_q, 32, 0) \
    5: `M0_FLIP(core.mwstrb_q, 4, 0) \
    6: -> fi_ev; \
    7: `M0_FLIP(core.g_zicsr.u_csr.mtvec_base_q, 30, 2) \
    8: `M0_FLIP(core.g_zicsr.u_csr.mepc_q, 30, 2) \
    9: `M0_FLIP(core.g_zicsr.u_csr.mcause_q, 32, 0) \
    10: `M0_FLIP(core.g_zicsr.u_csr.mscratch_q, 32, 0) \
    11: `M0_FLIP(core.g_muldiv.u_md.acc_q, 64, 0) \
    default: $fatal(1, "unknown fi_tgt %0d", fi_tgt); \
  endcase

always @(negedge clk) if (reset_n && dcls_fi_mode() && !fi_hit && cycles == fi_cycle) begin
  fi_hit = 1;
  case (fi_core)
    0: `M0_FLIP_CORE(dut.cpu.u_main)
    1: `M0_FLIP_CORE(dut.cpu.u_shadow)
    2: `M0_FLIP(dut.cpu.u_dly_out.g_stage[0].q, 187, 0)
    3: `M0_FLIP(dut.cpu.u_dly_in.g_stage[0].q, 129, 0)
    default: $fatal(1, "unknown fi_core %0d", fi_core);
  endcase
end

// regfile 位於 generate 區塊內，索引須為常數：每個 xN 各一個 always
for (genvar r = 1; r < 32; r++) begin : g_fi_rf
  always @(fi_ev) if (fi_bit / 32 == r - 1) begin
    if (fi_core == 0) begin
      $display("FI_INJECT cycle=%0d core=0 tgt=6 bit=%0d x%0d before=%0h", cycles, fi_bit, r, dut.cpu.u_main.u_rfu.g_rf[r].x_q);
      dut.cpu.u_main.u_rfu.g_rf[r].x_q[fi_bit % 32] = ~dut.cpu.u_main.u_rfu.g_rf[r].x_q[fi_bit % 32];
      $display("FI_AFTER after=%0h", dut.cpu.u_main.u_rfu.g_rf[r].x_q);
    end else begin
      $display("FI_INJECT cycle=%0d core=1 tgt=6 bit=%0d x%0d before=%0h", cycles, fi_bit, r, dut.cpu.u_shadow.u_rfu.g_rf[r].x_q);
      dut.cpu.u_shadow.u_rfu.g_rf[r].x_q[fi_bit % 32] = ~dut.cpu.u_shadow.u_rfu.g_rf[r].x_q[fi_bit % 32];
      $display("FI_AFTER after=%0h", dut.cpu.u_shadow.u_rfu.g_rf[r].x_q);
    end
  end
end

// ---------------------------------------------------------------- main/shadow 架構狀態比較（判定 latent）
wire [31:0] rf_diff;
assign rf_diff[0] = 1'b0;
for (genvar r = 1; r < 32; r++) begin : g_cmp_rf
  assign rf_diff[r] = dut.cpu.u_main.u_rfu.g_rf[r].x_q != dut.cpu.u_shadow.u_rfu.g_rf[r].x_q;
end
wire csr_diff =
  dut.cpu.u_main.g_zicsr.u_csr.mtvec_base_q != dut.cpu.u_shadow.g_zicsr.u_csr.mtvec_base_q ||
  dut.cpu.u_main.g_zicsr.u_csr.mepc_q       != dut.cpu.u_shadow.g_zicsr.u_csr.mepc_q ||
  dut.cpu.u_main.g_zicsr.u_csr.mcause_q     != dut.cpu.u_shadow.g_zicsr.u_csr.mcause_q ||
  dut.cpu.u_main.g_zicsr.u_csr.mscratch_q   != dut.cpu.u_shadow.g_zicsr.u_csr.mscratch_q;
wire pc_diff = dut.cpu.u_main.pc_q != dut.cpu.u_shadow.pc_q;

// ---------------------------------------------------------------- 告警監看
always @(posedge clk) if (reset_n) begin
  if (dcls_err) err_len++; else err_len = 0;
  if (err_len > err_max_len) err_max_len = err_len;
  if (dcls_err && !prev_err) begin
    if (dcls_fi_mode()) begin
      if (!fi_hit) finish_with($sformatf("FI_RESULT false_alarm cycle=%0d", cycles));
      else if (alarm_cycle < 0) begin
        alarm_cycle = cycles;
        $display("DCLS_ALARM cycle=%0d latency=%0d", cycles, cycles - fi_cycle);
        if (!fi_recover)
          finish_with($sformatf("FI_RESULT detected latency=%0d inject=%0d alarm=%0d", cycles - fi_cycle, fi_cycle, cycles));
      end else if (clr_cycle >= 0)
        finish_with($sformatf("FI_RESULT realarm cycle=%0d (告警清除後再次出現)", cycles));
    end else if (fusa_ext) begin
      ;              // FuSa 外部判定：告警由 probe 記錄
    end else if (st_done > 0) begin
      st_pulses++;   // 自測脈衝
    end else begin
      $fatal(1, "DCLS false alarm at cycle %0d (no fault injected)", cycles);
    end
  end
  prev_err = dcls_err;
end

// 自測：每次 dcls_err 必須是 1 cycle 脈衝（自測通過後硬體還原告警）
always @(posedge clk) if (reset_n && !dcls_fi_mode() && !fusa_ext && st_n > 0 && err_len > 1)
  $fatal(1, "DCLS self-test left dcls_err asserted (len=%0d) at cycle %0d", err_len, cycles);

initial if (st_n > 0) begin
  wait (reset_n);
  for (int i = 0; i < st_n; i++) begin
    repeat (300) @(negedge clk);
    dcls_st_req = 1;
    @(negedge clk);
    dcls_st_req = 0;
    st_done++;
  end
end

// 告警後清除（暫態故障的恢復流程）
always @(negedge clk) if (reset_n && fi_recover && alarm_cycle >= 0 && clr_cycle < 0 && cycles == alarm_cycle + 4) begin
  dcls_clr = 1;
  clr_cycle = cycles;
end else if (dcls_clr && !fusa_ext) begin
  dcls_clr = 0;
  if (dcls_err) finish_with($sformatf("FI_RESULT clear_failed cycle=%0d", cycles));
end

// ---------------------------------------------------------------- 功能失敗、逾時、完成
task automatic dcls_func_fail(input string msg);
  if (fail_cycle >= 0 || finished) return;
  fail_cycle = cycles;
  fail_msg = msg;
  $display("FI_FUNC_FAIL cycle=%0d %s", cycles, msg);
endtask

task automatic dcls_pass();
  if (pass_cycle < 0) pass_cycle = cycles;
endtask

always @(negedge clk) if (reset_n && !finished) begin
  // 功能失敗後再等 DELAY+6 cycle：DCLS 比較有 DELAY 的延遲
  if (fail_cycle >= 0 && cycles >= fail_cycle + DLY + 6)
    finish_with($sformatf("FI_RESULT silent fail_cycle=%0d msg=%s", fail_cycle, fail_msg));
  if (dcls_fi_mode() && cycles >= FI_TIMEOUT)
    finish_with($sformatf("FI_RESULT silent fail_cycle=%0d msg=timeout", cycles));
  // SoC 測試完成後再跑 16 cycle（讓落後 DELAY 的 shadow 跟上），再比較狀態
  if (pass_cycle >= 0 && cycles >= pass_cycle + 16) begin
    if (fusa_ext) begin
      finish_with($sformatf("PASS SoC test (fusa harness) cycles=%0d", pass_cycle));
    end else if (!dcls_fi_mode()) begin
      if (dcls_err) $fatal(1, "dcls_err asserted at end of no-fault run");
      if (st_n > 0) begin
        if (st_pulses != st_n || !dcls_st_ok || err_max_len != 1)
          $fatal(1, "DCLS self-test: pulses=%0d/%0d st_ok=%0d max_len=%0d", st_pulses, st_n, dcls_st_ok, err_max_len);
        finish_with($sformatf("PASS DCLS self-test: %0d/%0d one-cycle alarm pulses, st_ok=1, SoC test unaffected (cycles=%0d)",
                              st_pulses, st_n, pass_cycle));
      end else
        finish_with($sformatf("PASS DCLS no-fault: dcls_err never asserted, main/shadow state equal=%0d (cycles=%0d)",
                              !(|rf_diff) && !csr_diff && !pc_diff, pass_cycle));
    end else if (fi_recover && clr_cycle >= 0) begin
      if (dcls_err) finish_with("FI_RESULT clear_failed at end");
      finish_with($sformatf("FI_RESULT recovered latency=%0d inject=%0d alarm=%0d clear=%0d", alarm_cycle - fi_cycle, fi_cycle, alarm_cycle, clr_cycle));
    end else if (!fi_hit) begin
      finish_with("FI_RESULT not_injected (fi_cycle 超過測試長度)");
    end else if ((|rf_diff) || csr_diff || pc_diff) begin
      finish_with($sformatf("FI_RESULT latent rf_diff=%h csr_diff=%0d pc_diff=%0d", rf_diff, csr_diff, pc_diff));
    end else
      finish_with("FI_RESULT masked");
  end
end
