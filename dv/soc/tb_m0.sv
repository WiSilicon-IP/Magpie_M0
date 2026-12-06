// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 WiSilicon. All rights reserved.
// M0_DCLS 時 CPU 為 rv32i_dcls，核心內部訊號在 u_main 之下
`ifdef M0_DCLS
`define M0_CORE dut.cpu.u_main
`else
`define M0_CORE dut.cpu
`endif
module tb_m0;
  reg clk = 0;
  reg reset_n = 0;
  wire tx;
  logic rx = 1;
  wire [31:0] gpio_o, gpio_oe;
  wire bridge_done, xbar_done;
  wire dcls_err, dcls_st_ok;
  /* verilator lint_off UNUSEDSIGNAL */
  wire jtag_tdo;   // 本測試不使用 JTAG（見 dv/soc/run_jtag.py）
  /* verilator lint_on UNUSEDSIGNAL */
  logic dcls_st_req = 0, dcls_clr = 0;
  bit tb_passed = 0;
  int cycles = 0;
  int received = 0;
  reg [7:0] ch;
  int phase_sent = 0;
  int sram_fetches = 0;
  int sram_loads = 0;
  int data_decerr = 0;
  int data_slverr = 0;
  int fetch_decerr = 0;
  int uart_apb_errors = 0;
  int latency_samples = 0;
  int irq_start = -1;
  logic previous_meip = 0;
  wire [31:0] phase = dut.sram.g_ram.words[16382];

  always #5 clk = ~clk;
  magpie_m0_top dut (
    .clk(clk), .reset_n(reset_n), .uart_rx_i(rx), .uart_tx_o(tx),
    .gpio_i(32'h000000a5), .gpio_o(gpio_o), .gpio_oe(gpio_oe),
    .i2c_scl_i(1'b1), .i2c_sda_i(1'b1), .i2c_scl_pull(), .i2c_sda_pull(),
    .dcls_err_o(dcls_err), .dcls_st_ok_o(dcls_st_ok),
    .dcls_selftest_i(dcls_st_req), .dcls_err_clr_i(dcls_clr), .dcls_fi_i(1'b0),
    .tck_i(1'b0), .tms_i(1'b1), .tdi_i(1'b0), .tdo_o(jtag_tdo), .nmi_i(1'b0)
  );

  // 失敗處理：一般模式直接 $fatal；DCLS 故障注入模式交給 tb_m0_dcls.svh 判定是否已被 DCLS 偵測
  task automatic tb_fail(input string msg);
`ifdef M0_DCLS
    if (dcls_fi_mode()) begin
      dcls_func_fail(msg);
      return;
    end
`endif
    $fatal(1, "%s", msg);
  endtask

  task automatic tb_done();
`ifdef M0_DCLS
    dcls_pass();
`else
    $finish;
`endif
  endtask
  tb_m0_bridge bridge_test(.clk(clk), .reset_n(reset_n), .done(bridge_done));
  tb_m0_xbar xbar_test(.clk(clk), .reset_n(reset_n), .done(xbar_done));

  task automatic send_uart(input logic [7:0] value);
    rx = 0;
    repeat (16) @(negedge clk);
    for (int bit_index = 0; bit_index < 8; bit_index++) begin
      rx = value[bit_index];
      repeat (16) @(negedge clk);
    end
    rx = 1;
    repeat (16) @(negedge clk);
  endtask

  initial begin
    for (int test_phase = 1; test_phase <= 5; test_phase++) begin
      wait (phase == test_phase);
      repeat (test_phase * 7) @(negedge clk);
      send_uart(8'h96);
      phase_sent++;
    end
  end

  always @(posedge clk) if (dut.rst_n) begin
    if (dut.c_i_arvalid && dut.c_i_arready && dut.c_i_araddr[31:16] == 16'h8000)
      sram_fetches++;
    if (dut.c_d_arvalid && dut.c_d_arready && dut.c_d_araddr == 32'h80000040 && phase == 0)
      sram_loads++;
    if (dut.c_d_rvalid && dut.c_d_rready) begin
      if (dut.c_d_rresp == 2'b11) data_decerr++;
      if (dut.c_d_rresp == 2'b10) data_slverr++;
    end
    if (dut.c_i_rvalid && dut.c_i_rready && dut.c_i_rresp == 2'b11) fetch_decerr++;
    if (dut.psel[0] && dut.penable && dut.pready[0] && dut.pslverr[0])
      uart_apb_errors++;
    if (phase >= 2 && dut.plic_meip && !previous_meip) begin
      if (irq_start >= 0) tb_fail($sformatf("MEIP rose before the previous claim"));
      irq_start = cycles;
    end
    if (phase >= 2 && dut.plic_en && dut.plic_addr == 32'h0c200004 &&
        dut.plic_wstrb == 0) begin
      if (irq_start < 0 || cycles - irq_start > 128 || dut.plic_rdata != 1)
        tb_fail($sformatf("phase %0d: missing or late UART PLIC claim", phase));
      $display("PASS IRQ phase=%0d MEIP-to-claim=%0d cycles", phase, cycles - irq_start);
      irq_start = -1;
      latency_samples++;
    end
    previous_meip = dut.plic_meip;
  end

  initial begin
    repeat (5) @(negedge clk);
    reset_n = 1;
    wait (reset_n);
    while (received < 3) begin
      @(negedge tx);
      repeat (24) @(negedge clk);
      for (int bit_index = 0; bit_index < 8; bit_index++) begin
        ch[bit_index] = tx;
        repeat (16) @(negedge clk);
      end
      if (tx !== 1'b1) tb_fail($sformatf("UART stop bit"));
      case (received)
        0: if (ch !== "M") tb_fail($sformatf("UART byte 0=%h", ch));
        1: if (ch !== "0") tb_fail($sformatf("UART byte 1=%h", ch));
        2: if (ch !== 8'h0a) tb_fail($sformatf("UART byte 2=%h", ch));
        default: tb_fail($sformatf("unexpected UART index"));
      endcase
      received++;
    end
  end

  always @(negedge clk) if (reset_n) begin
    cycles++;
    // Completion observes the CPU transaction; SRAM is never initialized by the testbench.
    if (dut.sram.have_aw && dut.sram.have_w && !dut.sram.bvalid
        && dut.sram.addr == 14'h3fff && dut.sram.strb == 4'hf) begin
      if (dut.sram.data !== 32'd1)
        tb_fail($sformatf("firmware failed: tohost=%h pc=%h", dut.sram.data, `M0_CORE.pc_q));
    end
    if (!tb_passed && bridge_done && xbar_done && received == 3 && phase_sent == 5 &&
        dut.sram.g_ram.words[16383] === 32'd1) begin
      if (gpio_o !== 32'h5a || gpio_oe !== 32'hff) tb_fail($sformatf("GPIO pins"));
      if (sram_fetches == 0 || sram_loads != 33 || data_decerr != 2 || data_slverr != 1 ||
          fetch_decerr == 0 || uart_apb_errors != 1 || latency_samples != 4)
        tb_fail($sformatf("coverage: SRAM fetches=%0d loads=%0d data DECERR=%0d SLVERR=%0d fetch DECERR=%0d UART PSLVERR=%0d IRQ samples=%0d",
               sram_fetches, sram_loads, data_decerr, data_slverr, fetch_decerr, uart_apb_errors, latency_samples));
      $display("PASS SoC channels: SRAM fetches=%0d loads=%0d data DECERR=%0d SLVERR=%0d fetch DECERR=%0d UART PSLVERR=%0d",
               sram_fetches, sram_loads, data_decerr, data_slverr, fetch_decerr, uart_apb_errors);
      $display("PASS ROM boot, RV32IMC, SRAM, UART TX/RX, GPIO, APB timer, CLINT, PLIC priority/re-pending, IRQ latency, and access faults (cycles=%0d)", cycles);
      tb_passed = 1;
      tb_done();
    end
    if (cycles >= 200000) tb_fail($sformatf("timeout pc=%h mcause=%h", `M0_CORE.pc_q, `M0_CORE.g_zicsr.zc_mcause));
  end
`ifdef M0_DCLS
`include "tb_m0_dcls.svh"
`endif
endmodule
