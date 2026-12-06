// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 WiSilicon. All rights reserved.
// tb_m0_irq.sv -- SoC 層 fast interrupt 與 NMI 定向測試（韌體 dv/soc/fw/irq_nmi.S，make soc-irq）。
// nmi_i 接 GPIO out[20]（韌體自行觸發／撤除）；tb 監看核心 pc 量測 NMI 進入延遲並確認進入 RNMI_VEC、
// mnret 後回到 mnepc。M0_DCLS 時另要求整段測試 dcls_err 不得拉高（新中斷輸入經 DCLS 輸入延遲線）。
`ifdef M0_DCLS
`define M0_CORE dut.cpu.u_main
`else
`define M0_CORE dut.cpu
`endif
module tb_m0_irq;
  localparam logic [31:0] RNMI_VEC = 32'h0000_ff00, RNMI_EXC_VEC = 32'h0000_ff80;
  reg clk = 0;
  reg reset_n = 0;
  wire tx;
  wire [31:0] gpio_o, gpio_oe;
  wire dcls_err, dcls_st_ok;
  /* verilator lint_off UNUSEDSIGNAL */
  wire jtag_tdo;
  /* verilator lint_on UNUSEDSIGNAL */
  wire nmi = gpio_o[20] & gpio_oe[20];
  int cycles = 0, nmi_rise = -1, nmi_entries = 0, exc_entries = 0, last_phase = 0;
  logic prev_nmi = 0;
  logic [31:0] prev_pc = 0;
  wire [31:0] phase = dut.sram.g_ram.words[16382];

  always #5 clk = ~clk;
  magpie_m0_top dut (
    .clk(clk), .reset_n(reset_n), .uart_rx_i(1'b1), .uart_tx_o(tx),
    .gpio_i(32'd0), .gpio_o(gpio_o), .gpio_oe(gpio_oe),
    .i2c_scl_i(1'b1), .i2c_sda_i(1'b1), .i2c_scl_pull(), .i2c_sda_pull(),
    .dcls_err_o(dcls_err), .dcls_st_ok_o(dcls_st_ok),
    .dcls_selftest_i(1'b0), .dcls_err_clr_i(1'b0), .dcls_fi_i(1'b0),
    .tck_i(1'b0), .tms_i(1'b1), .tdi_i(1'b0), .tdo_o(jtag_tdo), .nmi_i(nmi)
  );

  initial begin
    repeat (5) @(negedge clk);
    reset_n = 1;
  end

  always @(posedge clk) if (reset_n) begin
    cycles++;
    if (nmi && !prev_nmi) nmi_rise = cycles;
    prev_nmi = nmi;
    if (`M0_CORE.pc_q == RNMI_VEC && prev_pc != RNMI_VEC) begin
      nmi_entries++;
      if (nmi_rise < 0) $fatal(1, "RNMI entry without nmi_i");
      $display("PASS NMI entry: nmi_i rise to RNMI_VEC fetch = %0d cycles (2-FF sync + retire boundary)", cycles - nmi_rise);
    end
    if (`M0_CORE.pc_q == RNMI_EXC_VEC && prev_pc != RNMI_EXC_VEC) exc_entries++;
    prev_pc = `M0_CORE.pc_q;
`ifdef M0_DCLS
    if (dcls_err) $fatal(1, "DCLS false alarm at cycle %0d", cycles);
`endif
    if (phase != last_phase) begin
      case (phase)
        1: $display("PASS fast IRQ: APB timer -> irq_fast_i[2], direct mtvec, mcause=0x80000012, source cleared");
        2: $display("PASS fast IRQ: UART -> irq_fast_i[0], vectored mtvec base+4*16, mcause=0x80000010, mip[16] reflects input");
        3: $display("PASS fast IRQ priority: fast[0] (mcause 16) taken before fast[2] (mcause 18)");
        4: $display("PASS RNMI exception: ecall with NMIE=0 -> RNMI_EXC_VEC, mcause=11, mepc=ecall, NMIE stays 0");
        5: $display("PASS NMI: mncause=0x80000000, mnepc in the interrupted loop, mepc/mcause kept, mnret resumed, NMIE=1, one entry");
        default: ;
      endcase
      last_phase = phase;
    end
    if (dut.sram.have_aw && dut.sram.have_w && !dut.sram.bvalid && dut.sram.addr == 14'h3fff && dut.sram.strb == 4'hf) begin
      if (dut.sram.data !== 32'd1)
        $fatal(1, "irq_nmi firmware failed: tohost=%h phase=%0d pc=%h", dut.sram.data, phase, `M0_CORE.pc_q);
      if (phase != 5 || nmi_entries != 1 || exc_entries != 1)
        $fatal(1, "coverage: phase=%0d NMI entries=%0d RNMI exception entries=%0d", phase, nmi_entries, exc_entries);
      $display("PASS IRQ/NMI directed: fast IRQ x4, RNMI x1, RNMI exception x1 (cycles=%0d)", cycles);
      $finish;
    end
    if (cycles >= 50000) $fatal(1, "timeout phase=%0d pc=%h", phase, `M0_CORE.pc_q);
  end
endmodule
