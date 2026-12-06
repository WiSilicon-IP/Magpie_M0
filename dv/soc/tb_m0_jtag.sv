// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 WiSilicon. All rights reserved.
// tb_m0_jtag.sv -- JTAG 除錯 smoke 的 Verilator 頂層（C++ harness dv/soc/jtag_main.cpp 驅動時脈與 JTAG）。
// magpie_m0_top 的 JTAG 埠直接接 harness；tohost 取自 SRAM 寫入（0x8000_FFFC，word 0x3fff）。
module tb_m0_jtag (
  input  logic        clk,
  input  logic        reset_n,
  input  logic        tck, tms, tdi,
  output logic        tdo,
  output logic        tohost_we,
  output logic [31:0] tohost_data,
  output logic        hart_halted,
  output logic        sys_rst_n
);
  /* verilator lint_off UNUSEDSIGNAL */
  wire tx;
  wire [31:0] gpio_o, gpio_oe;
  /* verilator lint_on UNUSEDSIGNAL */
  magpie_m0_top dut (
    .clk(clk), .reset_n(reset_n), .uart_rx_i(1'b1), .uart_tx_o(tx),
    .gpio_i(32'd0), .gpio_o(gpio_o), .gpio_oe(gpio_oe),
    .i2c_scl_i(1'b1), .i2c_sda_i(1'b1), .i2c_scl_pull(), .i2c_sda_pull(),
    .dcls_err_o(), .dcls_st_ok_o(), .dcls_selftest_i(1'b0), .dcls_err_clr_i(1'b0), .dcls_fi_i(1'b0),
    .tck_i(tck), .tms_i(tms), .tdi_i(tdi), .tdo_o(tdo), .nmi_i(1'b0)
  );
  assign tohost_we   = dut.sram.have_aw && dut.sram.have_w && !dut.sram.bvalid &&
                       dut.sram.addr == 14'h3fff && dut.sram.strb == 4'hf;
  assign tohost_data = dut.sram.data;
  assign hart_halted = dut.dm_hart_halted;
  assign sys_rst_n   = dut.rst_n;
endmodule
