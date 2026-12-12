// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 WiSilicon. All rights reserved.
// Magpie_M0 — see LICENSE for terms.
//
// PYNQ-Z2 top-level wrapper for M0 (PL-only, 50 MHz default)
module m0_pynq_z2_top (
  input  wire       sysclk,
  input  wire       reset_button,
  input  wire       ja_uart_rx,
  output wire       ja_uart_tx,
  output wire [3:0] led,
  output wire       pass_led,
  output wire       fail_led,
  // PMOD JB：JTAG 除錯（JB1 TCK、JB2 TMS、JB3 TDI、JB4 TDO）與外部 NMI（JB7）
  input  wire       jb_tck,
  input  wire       jb_tms,
  input  wire       jb_tdi,
  output wire       jb_tdo,
  input  wire       jb_nmi
);
  parameter CLK_DIV = 20;  // 1000 MHz VCO / 20 = 50 MHz (default)

  wire clk, locked;
  wire [31:0] gpio_o, gpio_oe;
  wire dcls_err, dcls_st_ok;
  wire [31:0] gpio_drv = gpio_o & gpio_oe;

  m0_pynq_z2_clock #(.CLK_DIV(CLK_DIV)) board_clock(
    .sysclk(sysclk), .clk(clk), .locked(locked)
  );

  magpie_m0_top #(.FPGA_TIMING(1)) soc (
    .clk(clk), .reset_n(locked & ~reset_button),
    .uart_rx_i(ja_uart_rx), .uart_tx_o(ja_uart_tx),
    .gpio_i({14'd0, dcls_st_ok, dcls_err, 16'h00a5}), .gpio_o(gpio_o), .gpio_oe(gpio_oe),
    .i2c_scl_i(1'b1), .i2c_sda_i(1'b1), .i2c_scl_pull(), .i2c_sda_pull(),
    // DCLS 控制／狀態經 GPIO 交給韌體：out[16] 自測、[17] 清除、[18] 故障注入；in[16] 告警、[17] 自測 OK
    .dcls_err_o(dcls_err), .dcls_st_ok_o(dcls_st_ok),
    .dcls_selftest_i(gpio_drv[16]), .dcls_err_clr_i(gpio_drv[17]), .dcls_fi_i(gpio_drv[18]),
    .tck_i(jb_tck), .tms_i(jb_tms), .tdi_i(jb_tdi), .tdo_o(jb_tdo), .nmi_i(jb_nmi)
  );

  assign led = gpio_o[3:0] & gpio_oe[3:0];
  assign pass_led = gpio_o[8] & gpio_oe[8];
  assign fail_led = gpio_o[9] & gpio_oe[9];
endmodule

module m0_pynq_z2_clock #(parameter CLK_DIV = 20) (
  input  wire sysclk,
  output wire clk, locked
);
  wire clk_in, clk_fb, clk_fb_buf, clk_raw;

  IBUF clock_input(.I(sysclk), .O(clk_in));

  MMCME2_BASE #(
    .CLKIN1_PERIOD(8.0),
    .DIVCLK_DIVIDE(1),
    .CLKFBOUT_MULT_F(8.0),
    .CLKOUT0_DIVIDE_F(CLK_DIV * 1.0)
  ) u_mmcm (
    .CLKIN1(clk_in),
    .CLKFBIN(clk_fb_buf),
    .CLKFBOUT(clk_fb),
    .CLKOUT0(clk_raw),
    .LOCKED(locked),
    .PWRDWN(1'b0),
    .RST(1'b0)
  );

  BUFG feedback_buffer(.I(clk_fb), .O(clk_fb_buf));
  BUFG soc_clock_buffer(.I(clk_raw), .O(clk));
endmodule
