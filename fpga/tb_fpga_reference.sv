// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 WiSilicon. All rights reserved.
`timescale 1ns/1ps
module tb_fpga_reference;
  logic sysclk = 0, reset_button = 1;
  wire ja_uart_tx, pass_led, fail_led;
  wire [3:0] led;
  m0_pynq_z2_reference_top dut (.*);
  always #4 sysclk = ~sysclk;

  initial begin
    repeat (32) @(negedge sysclk);
    reset_button = 0;
    wait (pass_led || fail_led);
    if (fail_led) $fatal(1, "Xilinx IP interoperability failed at step %0d", led);
    $display("PASS Xilinx AXI SmartConnect, APB4 byte strobes, IIC write and UART round trip");
    $finish;
  end

  initial begin
    #5_000_000;
    $fatal(1, "Xilinx IP interoperability timeout at step %0d, M0 PC=%h, M0 status=%h",
           led, dut.soc.cpu.pc_q, dut.gpio_o);
  end
endmodule
