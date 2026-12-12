// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 WiSilicon. All rights reserved.
// Exercise the board ROM at its board UART divisor without vendor primitives.
`ifdef M0_DCLS
`define M0_CORE dut.cpu.u_main
`else
`define M0_CORE dut.cpu
`endif
module tb_fpga_fw;
  localparam int BIT_CYCLES = 16 * 27;
  logic clk = 0, reset_n = 0;
  wire tx;
  wire [31:0] gpio_o, gpio_oe;
  wire dcls_err, dcls_st_ok;
  wire [31:0] gpio_drv = gpio_o & gpio_oe;
  int cycles = 0;
  int loopback_reads = 0;
`ifdef M0_DCLS
  int alarm_edges = 0, st_pulse_len = 0, fi_rise = -1, fi_alarm = -1, st_rise = -1;
  logic prev_err = 0, prev_fi = 0, prev_st = 0, prev_ok = 0;
`endif
  magpie_m0_top #(.FPGA_TIMING(1)) dut (
    .clk(clk), .reset_n(reset_n), .uart_rx_i(1'b1), .uart_tx_o(tx),
    .gpio_i({14'd0, dcls_st_ok, dcls_err, 16'h00a5}), .gpio_o(gpio_o), .gpio_oe(gpio_oe),
    .i2c_scl_i(1'b1), .i2c_sda_i(1'b1), .i2c_scl_pull(), .i2c_sda_pull(),
    // DCLS 控制／狀態經 GPIO 交給韌體：out[16] 自測、[17] 清除、[18] 故障注入；in[16] 告警、[17] 自測 OK
    .dcls_err_o(dcls_err), .dcls_st_ok_o(dcls_st_ok),
    .dcls_selftest_i(gpio_drv[16]), .dcls_err_clr_i(gpio_drv[17]), .dcls_fi_i(gpio_drv[18]),
    .tck_i(1'b0), .tms_i(1'b1), .tdi_i(1'b0), .tdo_o(), .nmi_i(1'b0)
  );
  always #10 clk = ~clk;

  task automatic recv_uart(output logic [7:0] value);
    @(negedge tx);
    repeat (BIT_CYCLES + BIT_CYCLES / 2) @(negedge clk);
    for (int i = 0; i < 8; i++) begin
      value[i] = tx;
      repeat (BIT_CYCLES) @(negedge clk);
    end
    if (tx !== 1'b1) $fatal(1, "board UART stop bit");
  endtask

  initial begin
    logic [7:0] value;
`ifdef M0_DCLS
    string expected = "[magpie_m0] DCLS self-test OK, fault injection detected\r\n[magpie_m0] PASS\r\n";
`else
    string expected = "[magpie_m0] PASS\r\n";
`endif
    repeat (5) @(negedge clk);
    reset_n = 1;
    for (int i = 0; i < 3; i++) begin
      recv_uart(value);
      case (i)
        0: if (value !== "M") $fatal(1, "board UART banner");
        1: if (value !== "0") $fatal(1, "board UART banner");
        2: if (value !== 8'h0a) $fatal(1, "board UART banner");
        default: $fatal(1, "unexpected banner index");
      endcase
    end
    for (int i = 0; i < expected.len(); i++) begin
      recv_uart(value);
      if (value !== expected[i]) $fatal(1, "board UART result byte %0d: %h", i, value);
    end
    if ((gpio_o[9:0] & gpio_oe[9:0]) !== 10'h15a)
      $fatal(1, "board PASS LED or GPIO state");
    if (dut.sram.g_ram.words[16383] !== 32'd1) $fatal(1, "board tohost");
    if (loopback_reads != 5) $fatal(1, "board RX reads: %0d", loopback_reads);
`ifdef M0_DCLS
    // 告警：自測 1 次 1-cycle 脈衝 + 故障注入後 latched；不得有其他告警
    if (!dcls_err || !dcls_st_ok) $fatal(1, "DCLS end state err=%0d st_ok=%0d", dcls_err, dcls_st_ok);
    if (alarm_edges != 2 || st_pulse_len != 1 || fi_rise < 0 || fi_alarm < 0)
      $fatal(1, "DCLS alarms edges=%0d st_pulse_len=%0d fi_rise=%0d fi_alarm=%0d", alarm_edges, st_pulse_len, fi_rise, fi_alarm);
    $display("PASS FPGA DCLS: GPIO-driven self-test (1-cycle alarm, st_ok=1) and shadow fetch fault injection detected %0d cycles after trigger; firmware unaffected", fi_alarm - fi_rise);
`endif
    $display("PASS FPGA ROM: 50 MHz UART console, five RX loopbacks, LED and tohost (cycles=%0d)", cycles);
    $finish;
  end

  always @(posedge clk) if (dut.rst_n && dut.psel[0] && dut.penable &&
      dut.pready[0] && !dut.pwrite && dut.paddr[11:0] == 12'h004) begin
    if (dut.prdata[31:0] !== 32'h96) $fatal(1, "bad board loopback RXDATA");
    loopback_reads++;
  end

`ifdef M0_DCLS
  always @(posedge clk) if (reset_n) begin
    if (gpio_drv[16] && !prev_st) begin st_rise = cycles; $display("DCLS_EVENT selftest cycle=%0d", cycles); end
    if (gpio_drv[18] && !prev_fi) begin fi_rise = cycles; $display("DCLS_EVENT inject cycle=%0d", cycles); end
    if (dcls_st_ok && !prev_ok) $display("DCLS_EVENT st_ok cycle=%0d", cycles);
    if (!dcls_err && prev_err) $display("DCLS_EVENT alarm_clear cycle=%0d", cycles);
    if (dut.psel[2] && dut.penable && !dut.pwrite && dut.paddr[11:0] == 12'h000)
      $display("DCLS_EVENT gpio_in_read cycle=%0d value=%h", cycles, dut.prdata[64 +: 32]);
    prev_ok = dcls_st_ok;
    if (dcls_err && !prev_err) begin
      $display("DCLS_EVENT alarm cycle=%0d", cycles);
      alarm_edges++;
      if (alarm_edges == 1 && st_rise < 0) $fatal(1, "DCLS false alarm before self-test at %0d", cycles);
      if (alarm_edges == 2) begin
        if (fi_rise < 0) $fatal(1, "DCLS false alarm before fault injection at %0d", cycles);
        fi_alarm = cycles;
      end
      if (alarm_edges > 2) $fatal(1, "unexpected DCLS alarm at %0d", cycles);
    end
    if (alarm_edges == 1 && dcls_err) st_pulse_len++;
    prev_err = dcls_err; prev_fi = gpio_drv[18]; prev_st = gpio_drv[16];
  end
`endif

  always @(posedge clk) if (reset_n) begin
    cycles++;
    if (gpio_o[9] && gpio_oe[9]) $fatal(1, "FPGA firmware FAIL LED");
`ifdef M0_DCLS
    if (cycles >= 600000) $fatal(1, "FPGA firmware timeout pc=%h", `M0_CORE.pc_q);  // DCLS 版多一行 UART 訊息
`else
    if (cycles >= 200000) $fatal(1, "FPGA firmware timeout pc=%h", `M0_CORE.pc_q);
`endif
  end
endmodule
