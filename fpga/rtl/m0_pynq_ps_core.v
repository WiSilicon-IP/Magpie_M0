// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 WiSilicon. All rights reserved.
// ---------------------------------------------------------------------------
// m0_pynq_ps_core.v -- PYNQ overlay 的板無關核心：m0_pynq_ctrl + magpie_m0_top。
// 與 PL-only 頂層（fpga/m0_pynq_z2_top.v）相同的 SoC 接線：GPIO[8]/[9] 為 PASS/FAIL LED，
// DCLS 控制／狀態經 GPIO：out[16] 自測、[17] 清除、[18] 故障注入；in[16] 告警、[17] 自測 OK。
// 單核建置時 dcls_err/dcls_st_ok 固定為 0。可直接以 Verilator 模擬（fpga/tb_fpga_ps.sv）。
// ---------------------------------------------------------------------------
`default_nettype none
module m0_pynq_ps_core #(
    parameter integer CLK_HZ = 50_000_000
) (
    input  wire        clk,
    input  wire        aresetn,          // PS peripheral reset（低有效）
    input  wire        btn_reset,        // BTN0：按下時保持 SoC reset
    // AXI4-Lite slave（PS M_AXI_GP0）
    input  wire [7:0]  s_axi_awaddr,
    input  wire        s_axi_awvalid,
    output wire        s_axi_awready,
    input  wire [31:0] s_axi_wdata,
    input  wire [3:0]  s_axi_wstrb,
    input  wire        s_axi_wvalid,
    output wire        s_axi_wready,
    output wire [1:0]  s_axi_bresp,
    output wire        s_axi_bvalid,
    input  wire        s_axi_bready,
    input  wire [7:0]  s_axi_araddr,
    input  wire        s_axi_arvalid,
    output wire        s_axi_arready,
    output wire [31:0] s_axi_rdata,
    output wire [1:0]  s_axi_rresp,
    output wire        s_axi_rvalid,
    input  wire        s_axi_rready,
    // 板上 I/O
    input  wire        uart_rx_pad,
    output wire        uart_tx,
    output wire [3:0]  led,
    output wire        pass_led,
    output wire        fail_led,
    output wire        dcls_err,
    output wire        soc_held,
    // JTAG 除錯與外部 NMI（PMOD JB，見 fpga/boards/pynq_z2_ps/pynq_z2_ps.xdc）
    input  wire        jtag_tck,
    input  wire        jtag_tms,
    input  wire        jtag_tdi,
    output wire        jtag_tdo,
    input  wire        nmi_pad
);
    wire run;
    wire [31:0] gpio_o, gpio_oe;
    wire [31:0] gpio_drv = gpio_o & gpio_oe;
    wire dcls_st_ok;
    wire soc_rst_n = aresetn & run & ~btn_reset;   // 非同步；magpie_m0_top 內部同步釋放

    m0_pynq_ctrl #(.CLK_HZ(CLK_HZ)) u_ctrl (
        .clk(clk), .rst_n(aresetn),
        .s_axi_awaddr(s_axi_awaddr), .s_axi_awvalid(s_axi_awvalid), .s_axi_awready(s_axi_awready),
        .s_axi_wdata(s_axi_wdata), .s_axi_wstrb(s_axi_wstrb), .s_axi_wvalid(s_axi_wvalid), .s_axi_wready(s_axi_wready),
        .s_axi_bresp(s_axi_bresp), .s_axi_bvalid(s_axi_bvalid), .s_axi_bready(s_axi_bready),
        .s_axi_araddr(s_axi_araddr), .s_axi_arvalid(s_axi_arvalid), .s_axi_arready(s_axi_arready),
        .s_axi_rdata(s_axi_rdata), .s_axi_rresp(s_axi_rresp), .s_axi_rvalid(s_axi_rvalid), .s_axi_rready(s_axi_rready),
        .soc_run(run), .soc_uart_tx(uart_tx), .pass_led(pass_led), .fail_led(fail_led),
        .dcls_err(dcls_err), .dcls_st_ok(dcls_st_ok), .leds(led));

    magpie_m0_top #(.FPGA_TIMING(1)) soc (
        .clk(clk), .reset_n(soc_rst_n),
        .uart_rx_i(uart_rx_pad), .uart_tx_o(uart_tx),
        .gpio_i({14'd0, dcls_st_ok, dcls_err, 16'h00a5}), .gpio_o(gpio_o), .gpio_oe(gpio_oe),
        .i2c_scl_i(1'b1), .i2c_sda_i(1'b1), .i2c_scl_pull(), .i2c_sda_pull(),
        .dcls_err_o(dcls_err), .dcls_st_ok_o(dcls_st_ok),
        .dcls_selftest_i(gpio_drv[16]), .dcls_err_clr_i(gpio_drv[17]), .dcls_fi_i(gpio_drv[18]),
        .tck_i(jtag_tck), .tms_i(jtag_tms), .tdi_i(jtag_tdi), .tdo_o(jtag_tdo), .nmi_i(nmi_pad));

    assign led      = gpio_drv[3:0];
    assign pass_led = gpio_drv[8];
    assign fail_led = gpio_drv[9];
    assign soc_held = ~soc_rst_n;
endmodule
`default_nettype wire
