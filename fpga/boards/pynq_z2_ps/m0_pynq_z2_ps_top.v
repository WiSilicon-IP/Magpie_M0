// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 WiSilicon. All rights reserved.
// ---------------------------------------------------------------------------
// m0_pynq_z2_ps_top.v -- Magpie M0 以 PYNQ overlay 形式在 PYNQ-Z2 上執行。
// 板子從 SD 開 PYNQ Linux（JP4 = SD）；pynq.Overlay 載入本 bitstream 時 PS 持續運作，
// Linux 經 M_AXI_GP0（0x4000_0000）操作 m0_pynq_ctrl：保持／放開 SoC reset、讀 SoC UART 輸出與結果。
// 時脈：PS FCLK_CLK0 50 MHz（SoC 與 AXI 共用）
// 重置：PS peripheral reset、CTRL.run（Linux）、BTN0
// LED ：LD0–3 = GPIO[3:0]；LD4 G/R/B = PASS/FAIL/DCLS 告警；LD5 R = SoC 保持在 reset
// ---------------------------------------------------------------------------
`default_nettype none
module m0_pynq_z2_ps_top (
    inout  wire [14:0] DDR_addr,
    inout  wire [2:0]  DDR_ba,
    inout  wire        DDR_cas_n,
    inout  wire        DDR_ck_n,
    inout  wire        DDR_ck_p,
    inout  wire        DDR_cke,
    inout  wire        DDR_cs_n,
    inout  wire [3:0]  DDR_dm,
    inout  wire [31:0] DDR_dq,
    inout  wire [3:0]  DDR_dqs_n,
    inout  wire [3:0]  DDR_dqs_p,
    inout  wire        DDR_odt,
    inout  wire        DDR_ras_n,
    inout  wire        DDR_reset_n,
    inout  wire        DDR_we_n,
    inout  wire        FIXED_IO_ddr_vrn,
    inout  wire        FIXED_IO_ddr_vrp,
    inout  wire [53:0] FIXED_IO_mio,
    inout  wire        FIXED_IO_ps_clk,
    inout  wire        FIXED_IO_ps_porb,
    inout  wire        FIXED_IO_ps_srstb,
    input  wire        btn_reset,
    output wire [3:0]  led,
    output wire        led4_g, led4_r, led4_b,
    output wire        led5_r,
    output wire        ja_uart_tx,
    input  wire        ja_uart_rx,
    // PMOD JB：JTAG 除錯（JB1 TCK、JB2 TMS、JB3 TDI、JB4 TDO）與外部 NMI（JB7）
    input  wire        jb_tck,
    input  wire        jb_tms,
    input  wire        jb_tdi,
    output wire        jb_tdo,
    input  wire        jb_nmi
);
    wire        clk, aresetn;
    wire [31:0] awaddr, araddr, wdata, rdata;
    wire [3:0]  wstrb;
    wire [2:0]  awprot, arprot;
    wire [1:0]  bresp, rresp;
    wire        awvalid, awready, wvalid, wready, bvalid, bready;
    wire        arvalid, arready, rvalid, rready;
    m0_ps_wrapper u_ps (
        .DDR_addr(DDR_addr), .DDR_ba(DDR_ba), .DDR_cas_n(DDR_cas_n), .DDR_ck_n(DDR_ck_n),
        .DDR_ck_p(DDR_ck_p), .DDR_cke(DDR_cke), .DDR_cs_n(DDR_cs_n), .DDR_dm(DDR_dm),
        .DDR_dq(DDR_dq), .DDR_dqs_n(DDR_dqs_n), .DDR_dqs_p(DDR_dqs_p), .DDR_odt(DDR_odt),
        .DDR_ras_n(DDR_ras_n), .DDR_reset_n(DDR_reset_n), .DDR_we_n(DDR_we_n),
        .FIXED_IO_ddr_vrn(FIXED_IO_ddr_vrn), .FIXED_IO_ddr_vrp(FIXED_IO_ddr_vrp),
        .FIXED_IO_mio(FIXED_IO_mio), .FIXED_IO_ps_clk(FIXED_IO_ps_clk),
        .FIXED_IO_ps_porb(FIXED_IO_ps_porb), .FIXED_IO_ps_srstb(FIXED_IO_ps_srstb),
        .FCLK(clk), .ARESETN(aresetn),
        .M_AXI_awaddr(awaddr), .M_AXI_awprot(awprot), .M_AXI_awvalid(awvalid), .M_AXI_awready(awready),
        .M_AXI_wdata(wdata), .M_AXI_wstrb(wstrb), .M_AXI_wvalid(wvalid), .M_AXI_wready(wready),
        .M_AXI_bresp(bresp), .M_AXI_bvalid(bvalid), .M_AXI_bready(bready),
        .M_AXI_araddr(araddr), .M_AXI_arprot(arprot), .M_AXI_arvalid(arvalid), .M_AXI_arready(arready),
        .M_AXI_rdata(rdata), .M_AXI_rresp(rresp), .M_AXI_rvalid(rvalid), .M_AXI_rready(rready));

    wire pass_led, fail_led, dcls_err, soc_held;
    m0_pynq_ps_core #(.CLK_HZ(50_000_000)) u_core (
        .clk(clk), .aresetn(aresetn), .btn_reset(btn_reset),
        .s_axi_awaddr(awaddr[7:0]), .s_axi_awvalid(awvalid), .s_axi_awready(awready),
        .s_axi_wdata(wdata), .s_axi_wstrb(wstrb), .s_axi_wvalid(wvalid), .s_axi_wready(wready),
        .s_axi_bresp(bresp), .s_axi_bvalid(bvalid), .s_axi_bready(bready),
        .s_axi_araddr(araddr[7:0]), .s_axi_arvalid(arvalid), .s_axi_arready(arready),
        .s_axi_rdata(rdata), .s_axi_rresp(rresp), .s_axi_rvalid(rvalid), .s_axi_rready(rready),
        .uart_rx_pad(ja_uart_rx), .uart_tx(ja_uart_tx), .led(led),
        .pass_led(pass_led), .fail_led(fail_led), .dcls_err(dcls_err), .soc_held(soc_held),
        .jtag_tck(jb_tck), .jtag_tms(jb_tms), .jtag_tdi(jb_tdi), .jtag_tdo(jb_tdo), .nmi_pad(jb_nmi));

    assign led4_g = pass_led;
    assign led4_r = fail_led;
    assign led4_b = dcls_err;
    assign led5_r = soc_held;
endmodule
`default_nettype wire
