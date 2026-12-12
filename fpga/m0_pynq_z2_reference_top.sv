// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 WiSilicon. All rights reserved.
module m0_pynq_z2_reference_top (
  input  wire       sysclk, reset_button,
  output wire       ja_uart_tx, pass_led, fail_led,
  output wire [3:0] led
);
  wire clk, locked;
  wire reset_async_n = locked && !reset_button;
  (* ASYNC_REG = "TRUE" *) logic [1:0] reset_pipe;
  always_ff @(posedge clk or negedge reset_async_n)
    if (!reset_async_n) reset_pipe <= 0;
    else reset_pipe <= {reset_pipe[0], 1'b1};
  wire reset_n = reset_pipe[1];
  m0_pynq_z2_clock board_clock(.sysclk(sysclk), .clk(clk), .locked(locked));
  wire [31:0] awaddr, wdata, araddr, rdata;
  wire [3:0] wstrb;
  wire [1:0] bresp, rresp;
  wire awvalid, awready, wvalid, wready, bvalid, bready;
  wire arvalid, arready, rvalid, rready;
  m0_reference_driver driver (
    .clk(clk), .reset_n(reset_n), .pass(pass_led), .fail(fail_led), .step(led),
    .awaddr(awaddr), .wdata(wdata), .araddr(araddr), .rdata(rdata), .wstrb(wstrb),
    .bresp(bresp), .rresp(rresp), .awvalid(awvalid), .awready(awready),
    .wvalid(wvalid), .wready(wready), .bvalid(bvalid), .bready(bready),
    .arvalid(arvalid), .arready(arready), .rvalid(rvalid), .rready(rready)
  );

  wire [31:0] paddr, pwdata, prdata, gpio_o, gpio_oe;
  wire [3:0] pstrb;
  wire psel, penable, pwrite;
  logic [31:0] mailbox;
  wire mailbox_data = paddr[11:0] == 0;
  wire mailbox_status = paddr[11:0] == 4;
  wire pslverr = psel && penable && !(mailbox_data || (mailbox_status && !pwrite));
  assign prdata = mailbox_data ? mailbox : gpio_o & gpio_oe;
  always_ff @(posedge clk or negedge reset_n)
    if (!reset_n) mailbox <= 0;
    else if (psel && penable && pwrite && mailbox_data)
      for (int lane = 0; lane < 4; lane++)
        if (pstrb[lane]) mailbox[8*lane +: 8] <= pwdata[8*lane +: 8];

  wire scl_o, scl_t, sda_o, sda_t, m0_scl_pull, m0_sda_pull;
  wire scl = (scl_t || scl_o) && !m0_scl_pull;
  wire sda = (sda_t || sda_o) && !m0_sda_pull;
  wire reference_tx;
  m0_reference_ip_wrapper ips (
    .clk(clk), .reset_n(reset_n),
    .S_AXI_awaddr(awaddr), .S_AXI_awprot(3'b0), .S_AXI_awvalid(awvalid), .S_AXI_awready(awready),
    .S_AXI_wdata(wdata), .S_AXI_wstrb(wstrb), .S_AXI_wvalid(wvalid), .S_AXI_wready(wready),
    .S_AXI_bresp(bresp), .S_AXI_bvalid(bvalid), .S_AXI_bready(bready),
    .S_AXI_araddr(araddr), .S_AXI_arprot(3'b0), .S_AXI_arvalid(arvalid), .S_AXI_arready(arready),
    .S_AXI_rdata(rdata), .S_AXI_rresp(rresp), .S_AXI_rvalid(rvalid), .S_AXI_rready(rready),
    .M_APB_paddr(paddr), .M_APB_pwdata(pwdata), .M_APB_prdata(prdata), .M_APB_pstrb(pstrb),
    .M_APB_psel(psel), .M_APB_penable(penable), .M_APB_pwrite(pwrite),
    .M_APB_pready(1'b1), .M_APB_pslverr(pslverr),
    .scl_i(scl), .scl_o(scl_o), .scl_t(scl_t), .sda_i(sda), .sda_o(sda_o), .sda_t(sda_t),
    .uart_tx(reference_tx), .uart_rx(ja_uart_tx)
  );
  magpie_m0_top #(.FPGA_I2C(1), .FPGA_TIMING(1)) soc (
    .clk(clk), .reset_n(reset_n), .uart_rx_i(reference_tx), .uart_tx_o(ja_uart_tx),
    .gpio_i(mailbox), .gpio_o(gpio_o), .gpio_oe(gpio_oe),
    .i2c_scl_i(scl), .i2c_sda_i(sda), .i2c_scl_pull(m0_scl_pull), .i2c_sda_pull(m0_sda_pull),
    .dcls_err_o(), .dcls_st_ok_o(), .dcls_selftest_i(1'b0), .dcls_err_clr_i(1'b0), .dcls_fi_i(1'b0),
    .tck_i(1'b0), .tms_i(1'b1), .tdi_i(1'b0), .tdo_o(), .nmi_i(1'b0)
  );
endmodule
