// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 WiSilicon. All rights reserved.
module tb_m0;
  reg clk = 0;
  reg reset_n = 0;
  wire tx;
  logic rx = 1;
  wire [31:0] gpio_o, gpio_oe;
  wire bridge_done, xbar_done;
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
    .i2c_scl_i(1'b1), .i2c_sda_i(1'b1), .i2c_scl_pull(), .i2c_sda_pull()
  );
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
      if (irq_start >= 0) $fatal(1, "MEIP rose before the previous claim");
      irq_start = cycles;
    end
    if (phase >= 2 && dut.plic_en && dut.plic_addr == 32'h0c200004 &&
        dut.plic_wstrb == 0) begin
      if (irq_start < 0 || cycles - irq_start > 128 || dut.plic_rdata != 1)
        $fatal(1, "phase %0d: missing or late UART PLIC claim", phase);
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
      if (tx !== 1'b1) $fatal(1, "UART stop bit");
      case (received)
        0: if (ch !== "M") $fatal(1, "UART byte 0=%h", ch);
        1: if (ch !== "0") $fatal(1, "UART byte 1=%h", ch);
        2: if (ch !== 8'h0a) $fatal(1, "UART byte 2=%h", ch);
        default: $fatal(1, "unexpected UART index");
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
        $fatal(1, "firmware failed: tohost=%h pc=%h", dut.sram.data, dut.cpu.pc_q);
    end
    if (bridge_done && xbar_done && received == 3 && phase_sent == 5 &&
        dut.sram.g_ram.words[16383] === 32'd1) begin
      if (gpio_o !== 32'h5a || gpio_oe !== 32'hff) $fatal(1, "GPIO pins");
      if (sram_fetches == 0 || sram_loads != 33 || data_decerr != 2 || data_slverr != 1 ||
          fetch_decerr == 0 || uart_apb_errors != 1 || latency_samples != 4)
        $fatal(1, "coverage: SRAM fetches=%0d loads=%0d data DECERR=%0d SLVERR=%0d fetch DECERR=%0d UART PSLVERR=%0d IRQ samples=%0d",
               sram_fetches, sram_loads, data_decerr, data_slverr, fetch_decerr, uart_apb_errors, latency_samples);
      $display("PASS SoC channels: SRAM fetches=%0d loads=%0d data DECERR=%0d SLVERR=%0d fetch DECERR=%0d UART PSLVERR=%0d",
               sram_fetches, sram_loads, data_decerr, data_slverr, fetch_decerr, uart_apb_errors);
      $display("PASS ROM boot, RV32IMC, SRAM, UART TX/RX, GPIO, APB timer, CLINT, PLIC priority/re-pending, IRQ latency, and access faults (cycles=%0d)", cycles);
      $finish;
    end
    if (cycles >= 200000) $fatal(1, "timeout pc=%h mcause=%h", dut.cpu.pc_q, dut.cpu.g_zicsr.zc_mcause);
  end
endmodule
