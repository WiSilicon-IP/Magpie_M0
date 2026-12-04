// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 WiSilicon. All rights reserved.
// Adapted from the RV32 repository AXI/APB SoC smoke platform.
module magpie_m0_top #(parameter integer FPGA_I2C = 0) (
  input  wire        clk, reset_n,
  input  wire        uart_rx_i,
  output wire        uart_tx_o,
  input  wire [31:0] gpio_i,
  output wire [31:0] gpio_o, gpio_oe,
  input  wire        i2c_scl_i, i2c_sda_i,
  output wire        i2c_scl_pull, i2c_sda_pull,
  // DCLS（編譯時定義 M0_DCLS 才有作用；否則 dcls_err_o/dcls_st_ok_o 固定為 0、輸入不使用）
  output wire        dcls_err_o,       // lockstep 比對不一致（latched，直到 dcls_err_clr_i 或 reset）
  output wire        dcls_st_ok_o,     // 比較器自測通過（sticky）
  input  wire        dcls_selftest_i,  // 上升沿啟動一次比較器自測
  input  wire        dcls_err_clr_i,   // 清除告警
  input  wire        dcls_fi_i         // 故障注入（僅在另定義 DCLS_FI 時編入，驗證用）
);
  reg [1:0] reset_sync;
  always @(posedge clk or negedge reset_n)
    if (!reset_n) reset_sync <= 2'b00; else reset_sync <= {reset_sync[0],1'b1};
  wire rst_n = reset_sync[1];
  localparam NM=2, NS=5, IDW=1, AW=32, DW=32, MIW=1, SIDW=2, SBW=4;
  localparam AXCK=8, SXCK=8, WCK=5, BCK=2, SBCK=2, RCK=6, SRCK=6;
wire [NM*IDW-1:0] s_axi_awid;
wire [NM*AW-1:0] s_axi_awaddr;
wire [NM*8-1:0] s_axi_awlen;
wire [NM*3-1:0] s_axi_awsize;
wire [NM*2-1:0] s_axi_awburst;
wire [NM-1:0] s_axi_awlock;
wire [NM*4-1:0] s_axi_awcache;
wire [NM*3-1:0] s_axi_awprot;
wire [NM-1:0] s_axi_awvalid;
wire [NM-1:0] s_axi_awready;
wire [NM*DW-1:0] s_axi_wdata;
wire [NM*SBW-1:0] s_axi_wstrb;
wire [NM-1:0] s_axi_wlast;
wire [NM-1:0] s_axi_wvalid;
wire [NM-1:0] s_axi_wready;
wire [NM*IDW-1:0] s_axi_bid;
wire [NM*2-1:0] s_axi_bresp;
wire [NM-1:0] s_axi_bvalid;
wire [NM-1:0] s_axi_bready;
wire [NM*IDW-1:0] s_axi_arid;
wire [NM*AW-1:0] s_axi_araddr;
wire [NM*8-1:0] s_axi_arlen;
wire [NM*3-1:0] s_axi_arsize;
wire [NM*2-1:0] s_axi_arburst;
wire [NM-1:0] s_axi_arlock;
wire [NM*4-1:0] s_axi_arcache;
wire [NM*3-1:0] s_axi_arprot;
wire [NM-1:0] s_axi_arvalid;
wire [NM-1:0] s_axi_arready;
wire [NM*IDW-1:0] s_axi_rid;
wire [NM*DW-1:0] s_axi_rdata;
wire [NM*2-1:0] s_axi_rresp;
wire [NM-1:0] s_axi_rlast;
wire [NM-1:0] s_axi_rvalid;
wire [NM-1:0] s_axi_rready;
wire [NS*SIDW-1:0] m_axi_awid;
wire [NS*AW-1:0] m_axi_awaddr;
wire [NS*8-1:0] m_axi_awlen;
wire [NS*3-1:0] m_axi_awsize;
wire [NS*2-1:0] m_axi_awburst;
wire [NS-1:0] m_axi_awlock;
wire [NS*4-1:0] m_axi_awcache;
wire [NS*3-1:0] m_axi_awprot;
wire [NS-1:0] m_axi_awvalid;
wire [NS-1:0] m_axi_awready;
wire [NS*DW-1:0] m_axi_wdata;
wire [NS*SBW-1:0] m_axi_wstrb;
wire [NS-1:0] m_axi_wlast;
wire [NS-1:0] m_axi_wvalid;
wire [NS-1:0] m_axi_wready;
wire [NS*SIDW-1:0] m_axi_bid;
wire [NS*2-1:0] m_axi_bresp;
wire [NS-1:0] m_axi_bvalid;
wire [NS-1:0] m_axi_bready;
wire [NS*SIDW-1:0] m_axi_arid;
wire [NS*AW-1:0] m_axi_araddr;
wire [NS*8-1:0] m_axi_arlen;
wire [NS*3-1:0] m_axi_arsize;
wire [NS*2-1:0] m_axi_arburst;
wire [NS-1:0] m_axi_arlock;
wire [NS*4-1:0] m_axi_arcache;
wire [NS*3-1:0] m_axi_arprot;
wire [NS-1:0] m_axi_arvalid;
wire [NS-1:0] m_axi_arready;
wire [NS*SIDW-1:0] m_axi_rid;
wire [NS*DW-1:0] m_axi_rdata;
wire [NS*2-1:0] m_axi_rresp;
wire [NS-1:0] m_axi_rlast;
wire [NS-1:0] m_axi_rvalid;
wire [NS-1:0] m_axi_rready;
wire [NM*AXCK-1:0] s_axi_awchk;
wire [NM*WCK-1:0] s_axi_wchk;
wire [NM*BCK-1:0] s_axi_bchk;
wire [NM*AXCK-1:0] s_axi_archk;
wire [NM*RCK-1:0] s_axi_rchk;
wire [NS*SXCK-1:0] m_axi_awchk;
wire [NS*WCK-1:0] m_axi_wchk;
wire [NS*SBCK-1:0] m_axi_bchk;
wire [NS*SXCK-1:0] m_axi_archk;
wire [NS*SRCK-1:0] m_axi_rchk;
wire [NM*5-1:0] s_axi_hchk_in;
wire [NM*5-1:0] s_axi_hchk_out;
wire [NS*5-1:0] m_axi_hchk_out;
wire [NS*5-1:0] m_axi_hchk_in;
wire [31:0] c_i_araddr;
wire [2:0] c_i_arprot;
wire  c_i_arvalid;
wire  c_i_arready;
wire [31:0] c_i_rdata;
wire [1:0] c_i_rresp;
wire  c_i_rvalid;
wire  c_i_rready;
wire [31:0] c_d_araddr;
wire [2:0] c_d_arprot;
wire  c_d_arvalid;
wire  c_d_arready;
wire [31:0] c_d_rdata;
wire [1:0] c_d_rresp;
wire  c_d_rvalid;
wire  c_d_rready;
wire [31:0] c_d_awaddr;
wire [2:0] c_d_awprot;
wire  c_d_awvalid;
wire  c_d_awready;
wire [31:0] c_d_wdata;
wire [3:0] c_d_wstrb;
wire  c_d_wvalid;
wire  c_d_wready;
wire [1:0] c_d_bresp;
wire  c_d_bvalid;
wire  c_d_bready;
wire timer_irq, uart_irq, gpio_irq, clint_mtip, clint_msip, plic_meip;
`ifdef M0_DCLS
// 雙核 lockstep：main 驅動所有輸出，shadow 延遲 DELAY cycle 執行並逐位元比對 187 個輸出
rv32i_dcls #(.RESET_PC(32'h0), .ZICSR(1), .M_EXT(1), .C_EXT(1), .DELAY(2)) cpu (
.dcls_err_o(dcls_err_o),
.dcls_st_ok_o(dcls_st_ok_o),
.dcls_selftest_i(dcls_selftest_i),
.dcls_err_clr_i(dcls_err_clr_i),
`ifdef DCLS_FI
.dcls_fi_i(dcls_fi_i),
`endif
`else
rv32i #(.RESET_PC(32'h0), .ZICSR(1), .M_EXT(1), .C_EXT(1)) cpu (
`endif
.clk(clk),
.rst_n(rst_n),
.i_araddr(c_i_araddr),
.i_arprot(c_i_arprot),
.i_arvalid(c_i_arvalid),
.i_arready(c_i_arready),
.i_rdata(c_i_rdata),
.i_rresp(c_i_rresp),
.i_rvalid(c_i_rvalid),
.i_rready(c_i_rready),
.d_araddr(c_d_araddr),
.d_arprot(c_d_arprot),
.d_arvalid(c_d_arvalid),
.d_arready(c_d_arready),
.d_rdata(c_d_rdata),
.d_rresp(c_d_rresp),
.d_rvalid(c_d_rvalid),
.d_rready(c_d_rready),
.d_awaddr(c_d_awaddr),
.d_awprot(c_d_awprot),
.d_awvalid(c_d_awvalid),
.d_awready(c_d_awready),
.d_wdata(c_d_wdata),
.d_wstrb(c_d_wstrb),
.d_wvalid(c_d_wvalid),
.d_wready(c_d_wready),
.d_bresp(c_d_bresp),
.d_bvalid(c_d_bvalid),
.d_bready(c_d_bready),
.dm_halt_req_i('b0),
.dm_resume_req_i('b0),
.dm_hart_halted_o(),
.debug_mode_o(),
.dm_acc_en_i('b0),
.dm_acc_write_i('b0),
.dm_acc_regno_i('b0),
.dm_acc_wdata_i('b0),
.dm_acc_rdata_o(),
.dm_acc_err_o(),
.irq_m_soft_i(clint_msip),
.irq_m_timer_i(timer_irq | clint_mtip),
.irq_m_ext_i(plic_meip),
.halt_o(),
.halt_cause_o());
`ifndef M0_DCLS
assign dcls_err_o = 1'b0;
assign dcls_st_ok_o = 1'b0;
`endif
`ifndef DCLS_FI
/* verilator lint_off UNUSEDSIGNAL */
wire unused_dcls_fi = dcls_fi_i;
/* verilator lint_on UNUSEDSIGNAL */
`endif
`ifndef M0_DCLS
/* verilator lint_off UNUSEDSIGNAL */
wire unused_dcls_ctl = dcls_selftest_i | dcls_err_clr_i;
/* verilator lint_on UNUSEDSIGNAL */
`endif
wire [31:0] c_i_awaddr = 'b0;
wire [2:0] c_i_awprot = 'b0;
wire  c_i_awvalid = 'b0;
wire [31:0] c_i_wdata = 'b0;
wire [3:0] c_i_wstrb = 'b0;
wire  c_i_wvalid = 'b0;
wire  c_i_bready = 'b0;
wire  c_i_awready;
wire  c_i_wready;
wire  c_i_bvalid;
wire [1:0] c_i_bresp;
axil2axi4 adapter_i (
.s_axi_awaddr(c_i_awaddr),
.m_axi_awaddr(s_axi_awaddr[0 +: 32]),
.s_axi_awprot(c_i_awprot),
.m_axi_awprot(s_axi_awprot[0 +: 3]),
.s_axi_awvalid(c_i_awvalid),
.m_axi_awvalid(s_axi_awvalid[0 +: 1]),
.s_axi_awready(c_i_awready),
.m_axi_awready(s_axi_awready[0 +: 1]),
.s_axi_wdata(c_i_wdata),
.m_axi_wdata(s_axi_wdata[0 +: 32]),
.s_axi_wstrb(c_i_wstrb),
.m_axi_wstrb(s_axi_wstrb[0 +: 4]),
.s_axi_wvalid(c_i_wvalid),
.m_axi_wvalid(s_axi_wvalid[0 +: 1]),
.s_axi_wready(c_i_wready),
.m_axi_wready(s_axi_wready[0 +: 1]),
.s_axi_bresp(c_i_bresp),
.m_axi_bresp(s_axi_bresp[0 +: 2]),
.s_axi_bvalid(c_i_bvalid),
.m_axi_bvalid(s_axi_bvalid[0 +: 1]),
.s_axi_bready(c_i_bready),
.m_axi_bready(s_axi_bready[0 +: 1]),
.s_axi_araddr(c_i_araddr),
.m_axi_araddr(s_axi_araddr[0 +: 32]),
.s_axi_arprot(c_i_arprot),
.m_axi_arprot(s_axi_arprot[0 +: 3]),
.s_axi_arvalid(c_i_arvalid),
.m_axi_arvalid(s_axi_arvalid[0 +: 1]),
.s_axi_arready(c_i_arready),
.m_axi_arready(s_axi_arready[0 +: 1]),
.s_axi_rdata(c_i_rdata),
.m_axi_rdata(s_axi_rdata[0 +: 32]),
.s_axi_rresp(c_i_rresp),
.m_axi_rresp(s_axi_rresp[0 +: 2]),
.s_axi_rvalid(c_i_rvalid),
.m_axi_rvalid(s_axi_rvalid[0 +: 1]),
.s_axi_rready(c_i_rready),
.m_axi_rready(s_axi_rready[0 +: 1]),
.m_axi_awid(s_axi_awid[0 +: 1]),
.m_axi_awlen(s_axi_awlen[0 +: 8]),
.m_axi_awsize(s_axi_awsize[0 +: 3]),
.m_axi_awburst(s_axi_awburst[0 +: 2]),
.m_axi_awlock(s_axi_awlock[0 +: 1]),
.m_axi_awcache(s_axi_awcache[0 +: 4]),
.m_axi_awqos(),
.m_axi_awregion(),
.m_axi_wlast(s_axi_wlast[0 +: 1]),
.m_axi_arid(s_axi_arid[0 +: 1]),
.m_axi_arlen(s_axi_arlen[0 +: 8]),
.m_axi_arsize(s_axi_arsize[0 +: 3]),
.m_axi_arburst(s_axi_arburst[0 +: 2]),
.m_axi_arlock(s_axi_arlock[0 +: 1]),
.m_axi_arcache(s_axi_arcache[0 +: 4]),
.m_axi_arqos(),.m_axi_arregion());
axil2axi4 adapter_d (
.s_axi_awaddr(c_d_awaddr),
.m_axi_awaddr(s_axi_awaddr[32 +: 32]),
.s_axi_awprot(c_d_awprot),
.m_axi_awprot(s_axi_awprot[3 +: 3]),
.s_axi_awvalid(c_d_awvalid),
.m_axi_awvalid(s_axi_awvalid[1 +: 1]),
.s_axi_awready(c_d_awready),
.m_axi_awready(s_axi_awready[1 +: 1]),
.s_axi_wdata(c_d_wdata),
.m_axi_wdata(s_axi_wdata[32 +: 32]),
.s_axi_wstrb(c_d_wstrb),
.m_axi_wstrb(s_axi_wstrb[4 +: 4]),
.s_axi_wvalid(c_d_wvalid),
.m_axi_wvalid(s_axi_wvalid[1 +: 1]),
.s_axi_wready(c_d_wready),
.m_axi_wready(s_axi_wready[1 +: 1]),
.s_axi_bresp(c_d_bresp),
.m_axi_bresp(s_axi_bresp[2 +: 2]),
.s_axi_bvalid(c_d_bvalid),
.m_axi_bvalid(s_axi_bvalid[1 +: 1]),
.s_axi_bready(c_d_bready),
.m_axi_bready(s_axi_bready[1 +: 1]),
.s_axi_araddr(c_d_araddr),
.m_axi_araddr(s_axi_araddr[32 +: 32]),
.s_axi_arprot(c_d_arprot),
.m_axi_arprot(s_axi_arprot[3 +: 3]),
.s_axi_arvalid(c_d_arvalid),
.m_axi_arvalid(s_axi_arvalid[1 +: 1]),
.s_axi_arready(c_d_arready),
.m_axi_arready(s_axi_arready[1 +: 1]),
.s_axi_rdata(c_d_rdata),
.m_axi_rdata(s_axi_rdata[32 +: 32]),
.s_axi_rresp(c_d_rresp),
.m_axi_rresp(s_axi_rresp[2 +: 2]),
.s_axi_rvalid(c_d_rvalid),
.m_axi_rvalid(s_axi_rvalid[1 +: 1]),
.s_axi_rready(c_d_rready),
.m_axi_rready(s_axi_rready[1 +: 1]),
.m_axi_awid(s_axi_awid[1 +: 1]),
.m_axi_awlen(s_axi_awlen[8 +: 8]),
.m_axi_awsize(s_axi_awsize[3 +: 3]),
.m_axi_awburst(s_axi_awburst[2 +: 2]),
.m_axi_awlock(s_axi_awlock[1 +: 1]),
.m_axi_awcache(s_axi_awcache[4 +: 4]),
.m_axi_awqos(),
.m_axi_awregion(),
.m_axi_wlast(s_axi_wlast[1 +: 1]),
.m_axi_arid(s_axi_arid[1 +: 1]),
.m_axi_arlen(s_axi_arlen[8 +: 8]),
.m_axi_arsize(s_axi_arsize[3 +: 3]),
.m_axi_arburst(s_axi_arburst[2 +: 2]),
.m_axi_arlock(s_axi_arlock[1 +: 1]),
.m_axi_arcache(s_axi_arcache[4 +: 4]),
.m_axi_arqos(),.m_axi_arregion());
assign s_axi_awchk = 'b0;
assign s_axi_wchk = 'b0;
assign s_axi_archk = 'b0;
assign m_axi_bchk = 'b0;
assign m_axi_rchk = 'b0;
assign s_axi_hchk_in = 'b0;
assign m_axi_hchk_in = 'b0;
axi_xbar #(.NM(NM),.NS(NS),.IDW(IDW),.MAXO(1), .CONN(10'b11111_00101),
           .S_BASE({32'h0c000000,32'h02000000,32'h00000000,32'h10000000,32'h80000000}),
           .S_MASK({32'hfc000000,32'hffff0000,32'hffff0000,32'hffff0000,32'hffff0000})) xbar (
.clk(clk),
.rst_n(rst_n),
.s_axi_awid(s_axi_awid),
.s_axi_awaddr(s_axi_awaddr),
.s_axi_awlen(s_axi_awlen),
.s_axi_awsize(s_axi_awsize),
.s_axi_awburst(s_axi_awburst),
.s_axi_awlock(s_axi_awlock),
.s_axi_awcache(s_axi_awcache),
.s_axi_awprot(s_axi_awprot),
.s_axi_awvalid(s_axi_awvalid),
.s_axi_awready(s_axi_awready),
.s_axi_wdata(s_axi_wdata),
.s_axi_wstrb(s_axi_wstrb),
.s_axi_wlast(s_axi_wlast),
.s_axi_wvalid(s_axi_wvalid),
.s_axi_wready(s_axi_wready),
.s_axi_bid(s_axi_bid),
.s_axi_bresp(s_axi_bresp),
.s_axi_bvalid(s_axi_bvalid),
.s_axi_bready(s_axi_bready),
.s_axi_arid(s_axi_arid),
.s_axi_araddr(s_axi_araddr),
.s_axi_arlen(s_axi_arlen),
.s_axi_arsize(s_axi_arsize),
.s_axi_arburst(s_axi_arburst),
.s_axi_arlock(s_axi_arlock),
.s_axi_arcache(s_axi_arcache),
.s_axi_arprot(s_axi_arprot),
.s_axi_arvalid(s_axi_arvalid),
.s_axi_arready(s_axi_arready),
.s_axi_rid(s_axi_rid),
.s_axi_rdata(s_axi_rdata),
.s_axi_rresp(s_axi_rresp),
.s_axi_rlast(s_axi_rlast),
.s_axi_rvalid(s_axi_rvalid),
.s_axi_rready(s_axi_rready),
.m_axi_awid(m_axi_awid),
.m_axi_awaddr(m_axi_awaddr),
.m_axi_awlen(m_axi_awlen),
.m_axi_awsize(m_axi_awsize),
.m_axi_awburst(m_axi_awburst),
.m_axi_awlock(m_axi_awlock),
.m_axi_awcache(m_axi_awcache),
.m_axi_awprot(m_axi_awprot),
.m_axi_awvalid(m_axi_awvalid),
.m_axi_awready(m_axi_awready),
.m_axi_wdata(m_axi_wdata),
.m_axi_wstrb(m_axi_wstrb),
.m_axi_wlast(m_axi_wlast),
.m_axi_wvalid(m_axi_wvalid),
.m_axi_wready(m_axi_wready),
.m_axi_bid(m_axi_bid),
.m_axi_bresp(m_axi_bresp),
.m_axi_bvalid(m_axi_bvalid),
.m_axi_bready(m_axi_bready),
.m_axi_arid(m_axi_arid),
.m_axi_araddr(m_axi_araddr),
.m_axi_arlen(m_axi_arlen),
.m_axi_arsize(m_axi_arsize),
.m_axi_arburst(m_axi_arburst),
.m_axi_arlock(m_axi_arlock),
.m_axi_arcache(m_axi_arcache),
.m_axi_arprot(m_axi_arprot),
.m_axi_arvalid(m_axi_arvalid),
.m_axi_arready(m_axi_arready),
.m_axi_rid(m_axi_rid),
.m_axi_rdata(m_axi_rdata),
.m_axi_rresp(m_axi_rresp),
.m_axi_rlast(m_axi_rlast),
.m_axi_rvalid(m_axi_rvalid),
.m_axi_rready(m_axi_rready),
.s_axi_awchk(s_axi_awchk),
.s_axi_wchk(s_axi_wchk),
.s_axi_bchk(s_axi_bchk),
.s_axi_archk(s_axi_archk),
.s_axi_rchk(s_axi_rchk),
.m_axi_awchk(m_axi_awchk),
.m_axi_wchk(m_axi_wchk),
.m_axi_bchk(m_axi_bchk),
.m_axi_archk(m_axi_archk),
.m_axi_rchk(m_axi_rchk),
.s_axi_hchk_in(s_axi_hchk_in),
.s_axi_hchk_out(s_axi_hchk_out),
.m_axi_hchk_out(m_axi_hchk_out),
.m_axi_hchk_in(m_axi_hchk_in),
.par_inj_i(2'b0),.par_err_o());
localparam APB_SLOTS = FPGA_I2C ? 4 : 3;
wire [31:0] paddr,pwdata; wire [APB_SLOTS-1:0] psel,pready,pslverr;
wire penable,pwrite; wire [3:0] pstrb; wire [2:0] pprot; wire [32*APB_SLOTS-1:0] prdata;
axi2apb #(.IDW(2),.NSLV(APB_SLOTS)) bridge (
.clk(clk),
.rst_n(rst_n),
.pclken(1'b1),
.s_axi_awid(m_axi_awid[2 +: 2]),
.s_axi_awaddr(m_axi_awaddr[32 +: 32]),
.s_axi_awlen(m_axi_awlen[8 +: 8]),
.s_axi_awsize(m_axi_awsize[3 +: 3]),
.s_axi_awburst(m_axi_awburst[2 +: 2]),
.s_axi_awprot(m_axi_awprot[3 +: 3]),
.s_axi_awvalid(m_axi_awvalid[1 +: 1]),
.s_axi_awready(m_axi_awready[1 +: 1]),
.s_axi_wdata(m_axi_wdata[32 +: 32]),
.s_axi_wstrb(m_axi_wstrb[4 +: 4]),
.s_axi_wlast(m_axi_wlast[1 +: 1]),
.s_axi_wvalid(m_axi_wvalid[1 +: 1]),
.s_axi_wready(m_axi_wready[1 +: 1]),
.s_axi_bid(m_axi_bid[2 +: 2]),
.s_axi_bresp(m_axi_bresp[2 +: 2]),
.s_axi_bvalid(m_axi_bvalid[1 +: 1]),
.s_axi_bready(m_axi_bready[1 +: 1]),
.s_axi_arid(m_axi_arid[2 +: 2]),
.s_axi_araddr(m_axi_araddr[32 +: 32]),
.s_axi_arlen(m_axi_arlen[8 +: 8]),
.s_axi_arsize(m_axi_arsize[3 +: 3]),
.s_axi_arburst(m_axi_arburst[2 +: 2]),
.s_axi_arprot(m_axi_arprot[3 +: 3]),
.s_axi_arvalid(m_axi_arvalid[1 +: 1]),
.s_axi_arready(m_axi_arready[1 +: 1]),
.s_axi_rid(m_axi_rid[2 +: 2]),
.s_axi_rdata(m_axi_rdata[32 +: 32]),
.s_axi_rresp(m_axi_rresp[2 +: 2]),
.s_axi_rlast(m_axi_rlast[1 +: 1]),
.s_axi_rvalid(m_axi_rvalid[1 +: 1]),
.s_axi_rready(m_axi_rready[1 +: 1]),
.paddr(paddr),
.psel(psel),
.penable(penable),
.pwrite(pwrite),
.pwdata(pwdata),
.pstrb(pstrb),
.pprot(pprot),
.prdata(prdata),
.pready(pready),
.pslverr(pslverr),
.s_axi_awlock(m_axi_awlock[1 +: 1]),
.s_axi_awcache(m_axi_awcache[4 +: 4]),
.s_axi_arlock(m_axi_arlock[1 +: 1]),
.s_axi_arcache(m_axi_arcache[4 +: 4]),
.s_axi_awchk('b0),
.s_axi_wchk('b0),
.s_axi_bchk(),
.s_axi_archk('b0),
.s_axi_rchk(),
.s_axi_hchk_in('b0),
.s_axi_hchk_out(),
.paddr_chk(),
.pctrl_chk(),
.pwdata_chk(),
.pstrb_chk(),
.prdata_chk('b0),
.presp_chk('b0),
.par_inj_i('b0),.par_err_o());
apb_uart uart (.pclk(clk),.presetn(rst_n),.pclken(1'b1),.psel(psel[0]),.penable(penable),.pwrite(pwrite),.paddr(paddr[11:0]),.pwdata(pwdata),.pstrb(pstrb),.pprot(pprot),.prdata(prdata[0 +: 32]),.pready(pready[0]),.pslverr(pslverr[0]),.uart_tx_o(uart_tx_o),.uart_rx_i(uart_rx_i),.irq_o(uart_irq));
apb_timer timer (.pclk(clk),.presetn(rst_n),.pclken(1'b1),.psel(psel[1]),.penable(penable),.pwrite(pwrite),.paddr(paddr[11:0]),.pwdata(pwdata),.pstrb(pstrb),.pprot(pprot),.prdata(prdata[32 +: 32]),.pready(pready[1]),.pslverr(pslverr[1]),.dbg_halt_i(1'b0),.irq_o(timer_irq),.safety_req_o());
apb_gpio gpio (.pclk(clk), .presetn(rst_n), .pclken(1'b1),
  .psel(psel[2]), .penable(penable), .pwrite(pwrite), .paddr(paddr[11:0]),
  .pwdata(pwdata), .pstrb(pstrb), .pprot(pprot), .prdata(prdata[64 +: 32]),
  .pready(pready[2]), .pslverr(pslverr[2]), .gpio_i(gpio_i), .gpio_o(gpio_o),
  .gpio_oe(gpio_oe), .irq_o(gpio_irq), .safety_err_i(1'b0), .safety_req_o());
generate
  if (FPGA_I2C != 0) begin : g_fpga_i2c
    apb_i2c i2c (.pclk(clk), .presetn(rst_n), .pclken(1'b1),
      .psel(psel[3]), .penable(penable), .pwrite(pwrite), .paddr(paddr[11:0]),
      .pwdata(pwdata), .pstrb(pstrb), .pprot(pprot), .prdata(prdata[96 +: 32]),
      .pready(pready[3]), .pslverr(pslverr[3]), .irq_o(),
      .scl_o(), .scl_oe(i2c_scl_pull), .scl_i(i2c_scl_i),
      .sda_o(), .sda_oe(i2c_sda_pull), .sda_i(i2c_sda_i));
  end else begin : g_no_i2c
    assign i2c_scl_pull = 1'b0;
    assign i2c_sda_pull = 1'b0;
  end
endgenerate
m0_axi_mem sram (.clk(clk),.rst_n(rst_n),.awid(m_axi_awid[0 +: 2]),.awaddr(m_axi_awaddr[0 +: 32]),.awvalid(m_axi_awvalid[0 +: 1]),.awready(m_axi_awready[0 +: 1]),.wdata(m_axi_wdata[0 +: 32]),.wstrb(m_axi_wstrb[0 +: 4]),.wlast(m_axi_wlast[0 +: 1]),.wvalid(m_axi_wvalid[0 +: 1]),.wready(m_axi_wready[0 +: 1]),.bid(m_axi_bid[0 +: 2]),.bresp(m_axi_bresp[0 +: 2]),.bvalid(m_axi_bvalid[0 +: 1]),.bready(m_axi_bready[0 +: 1]),.arid(m_axi_arid[0 +: 2]),.araddr(m_axi_araddr[0 +: 32]),.arvalid(m_axi_arvalid[0 +: 1]),.arready(m_axi_arready[0 +: 1]),.rid(m_axi_rid[0 +: 2]),.rdata(m_axi_rdata[0 +: 32]),.rresp(m_axi_rresp[0 +: 2]),.rlast(m_axi_rlast[0 +: 1]),.rvalid(m_axi_rvalid[0 +: 1]),.rready(m_axi_rready[0 +: 1]));
m0_axi_mem #(.READ_ONLY(1)) bootrom (.clk(clk),.rst_n(rst_n),.awid(m_axi_awid[4 +: 2]),.awaddr(m_axi_awaddr[64 +: 32]),.awvalid(m_axi_awvalid[2 +: 1]),.awready(m_axi_awready[2 +: 1]),.wdata(m_axi_wdata[64 +: 32]),.wstrb(m_axi_wstrb[8 +: 4]),.wlast(m_axi_wlast[2 +: 1]),.wvalid(m_axi_wvalid[2 +: 1]),.wready(m_axi_wready[2 +: 1]),.bid(m_axi_bid[4 +: 2]),.bresp(m_axi_bresp[4 +: 2]),.bvalid(m_axi_bvalid[2 +: 1]),.bready(m_axi_bready[2 +: 1]),.arid(m_axi_arid[4 +: 2]),.araddr(m_axi_araddr[64 +: 32]),.arvalid(m_axi_arvalid[2 +: 1]),.arready(m_axi_arready[2 +: 1]),.rid(m_axi_rid[4 +: 2]),.rdata(m_axi_rdata[64 +: 32]),.rresp(m_axi_rresp[4 +: 2]),.rlast(m_axi_rlast[2 +: 1]),.rvalid(m_axi_rvalid[2 +: 1]),.rready(m_axi_rready[2 +: 1]));
wire clint_en;
wire [31:0] clint_addr, clint_wdata, clint_rdata;
wire [3:0] clint_wstrb;
axi4_to_reg #(.IDW(SIDW), .READ_LATENCY(0)) clint_bus (
.clk(clk), .rst_n(rst_n),
.s_axi_awid(m_axi_awid[6 +: 2]),
.s_axi_awaddr(m_axi_awaddr[96 +: 32]),
.s_axi_awlen(m_axi_awlen[24 +: 8]),
.s_axi_awsize(m_axi_awsize[9 +: 3]),
.s_axi_awburst(m_axi_awburst[6 +: 2]),
.s_axi_awvalid(m_axi_awvalid[3 +: 1]),
.s_axi_awready(m_axi_awready[3 +: 1]),
.s_axi_wdata(m_axi_wdata[96 +: 32]),
.s_axi_wstrb(m_axi_wstrb[12 +: 4]),
.s_axi_wlast(m_axi_wlast[3 +: 1]),
.s_axi_wvalid(m_axi_wvalid[3 +: 1]),
.s_axi_wready(m_axi_wready[3 +: 1]),
.s_axi_bid(m_axi_bid[6 +: 2]),
.s_axi_bresp(m_axi_bresp[6 +: 2]),
.s_axi_bvalid(m_axi_bvalid[3 +: 1]),
.s_axi_bready(m_axi_bready[3 +: 1]),
.s_axi_arid(m_axi_arid[6 +: 2]),
.s_axi_araddr(m_axi_araddr[96 +: 32]),
.s_axi_arlen(m_axi_arlen[24 +: 8]),
.s_axi_arsize(m_axi_arsize[9 +: 3]),
.s_axi_arburst(m_axi_arburst[6 +: 2]),
.s_axi_arvalid(m_axi_arvalid[3 +: 1]),
.s_axi_arready(m_axi_arready[3 +: 1]),
.s_axi_rid(m_axi_rid[6 +: 2]),
.s_axi_rdata(m_axi_rdata[96 +: 32]),
.s_axi_rresp(m_axi_rresp[6 +: 2]),
.s_axi_rlast(m_axi_rlast[3 +: 1]),
.s_axi_rvalid(m_axi_rvalid[3 +: 1]),
.s_axi_rready(m_axi_rready[3 +: 1]),
.reg_en(clint_en), .reg_addr(clint_addr), .reg_wdata(clint_wdata),
.reg_wstrb(clint_wstrb), .reg_rdata(clint_rdata),
.reg_err(1'b0), .reg_busy(1'b0), .reg_rhold(1'b0), .reg_rerr(1'b0));

wire plic_en;
wire [31:0] plic_addr, plic_wdata, plic_rdata;
wire [3:0] plic_wstrb;
axi4_to_reg #(.IDW(SIDW), .READ_LATENCY(0)) plic_bus (
.clk(clk), .rst_n(rst_n),
.s_axi_awid(m_axi_awid[8 +: 2]),
.s_axi_awaddr(m_axi_awaddr[128 +: 32]),
.s_axi_awlen(m_axi_awlen[32 +: 8]),
.s_axi_awsize(m_axi_awsize[12 +: 3]),
.s_axi_awburst(m_axi_awburst[8 +: 2]),
.s_axi_awvalid(m_axi_awvalid[4 +: 1]),
.s_axi_awready(m_axi_awready[4 +: 1]),
.s_axi_wdata(m_axi_wdata[128 +: 32]),
.s_axi_wstrb(m_axi_wstrb[16 +: 4]),
.s_axi_wlast(m_axi_wlast[4 +: 1]),
.s_axi_wvalid(m_axi_wvalid[4 +: 1]),
.s_axi_wready(m_axi_wready[4 +: 1]),
.s_axi_bid(m_axi_bid[8 +: 2]),
.s_axi_bresp(m_axi_bresp[8 +: 2]),
.s_axi_bvalid(m_axi_bvalid[4 +: 1]),
.s_axi_bready(m_axi_bready[4 +: 1]),
.s_axi_arid(m_axi_arid[8 +: 2]),
.s_axi_araddr(m_axi_araddr[128 +: 32]),
.s_axi_arlen(m_axi_arlen[32 +: 8]),
.s_axi_arsize(m_axi_arsize[12 +: 3]),
.s_axi_arburst(m_axi_arburst[8 +: 2]),
.s_axi_arvalid(m_axi_arvalid[4 +: 1]),
.s_axi_arready(m_axi_arready[4 +: 1]),
.s_axi_rid(m_axi_rid[8 +: 2]),
.s_axi_rdata(m_axi_rdata[128 +: 32]),
.s_axi_rresp(m_axi_rresp[8 +: 2]),
.s_axi_rlast(m_axi_rlast[4 +: 1]),
.s_axi_rvalid(m_axi_rvalid[4 +: 1]),
.s_axi_rready(m_axi_rready[4 +: 1]),
.reg_en(plic_en), .reg_addr(plic_addr), .reg_wdata(plic_wdata),
.reg_wstrb(plic_wstrb), .reg_rdata(plic_rdata),
.reg_err(1'b0), .reg_busy(1'b0), .reg_rhold(1'b0), .reg_rerr(1'b0));

clint clint_regs (
  .clk(clk), .resetn(rst_n), .en(clint_en), .addr(clint_addr),
  .wdata(clint_wdata), .wstrb(clint_wstrb), .rdata(clint_rdata),
  .mtip(clint_mtip), .msip(clint_msip)
);
soc_plic #(.NSRC(2)) plic_regs (
  .clk(clk), .rst_n(rst_n), .src({gpio_irq, uart_irq}), .en(plic_en),
  .addr(plic_addr), .wdata(plic_wdata), .wstrb(plic_wstrb),
  .rdata(plic_rdata), .meip_o(plic_meip)
);
endmodule
