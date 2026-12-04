// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 WiSilicon. All rights reserved.
// Exercise the board ROM at its board UART divisor without vendor primitives.
module tb_fpga_fw;
  localparam int BIT_CYCLES = 16 * 27;
  logic clk = 0, reset_n = 0;
  wire tx;
  wire [31:0] gpio_o, gpio_oe;
  int cycles = 0;
  int loopback_reads = 0;
  magpie_m0_top dut (
    .clk(clk), .reset_n(reset_n), .uart_rx_i(1'b1), .uart_tx_o(tx),
    .gpio_i(32'h000000a5), .gpio_o(gpio_o), .gpio_oe(gpio_oe),
    .i2c_scl_i(1'b1), .i2c_sda_i(1'b1), .i2c_scl_pull(), .i2c_sda_pull()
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
    string expected = "[magpie_m0] PASS\r\n";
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
    $display("PASS FPGA ROM: 50 MHz UART console, five RX loopbacks, LED and tohost (cycles=%0d)", cycles);
    $finish;
  end

  always @(posedge clk) if (dut.rst_n && dut.psel[0] && dut.penable &&
      dut.pready[0] && !dut.pwrite && dut.paddr[11:0] == 12'h004) begin
    if (dut.prdata[31:0] !== 32'h96) $fatal(1, "bad board loopback RXDATA");
    loopback_reads++;
  end

  always @(posedge clk) if (reset_n) begin
    cycles++;
    if (gpio_o[9] && gpio_oe[9]) $fatal(1, "FPGA firmware FAIL LED");
    if (cycles >= 200000) $fatal(1, "FPGA firmware timeout pc=%h", dut.cpu.pc_q);
  end
endmodule
