// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 WiSilicon. All rights reserved.
// Adapted from the RV32 repository AXI/APB SoC smoke platform.
module magpie_m0_top #(
  parameter integer FPGA_I2C = 0,
  // Shorten paths into the crossbar and register file on PYNQ-Z2.
  // Individual overrides still take precedence over the preset.
  parameter integer FPGA_TIMING = 0,
  // 0 preserves the original SoC defaults. 1 Small, 2 Balanced, 3 Performance.
  parameter integer M0_CONFIG = (FPGA_TIMING != 0) ? 1 : 0,
  parameter integer LSU_EARLY = (M0_CONFIG == 1) ? 0 : 1,
  parameter integer MUL_CYCLES = 2,
  parameter integer DIV_EARLY = (M0_CONFIG == 0) ? 1 : 0,
  parameter integer ROM_FAST = 1,
  parameter integer IBUF = (M0_CONFIG == 1) ? 0 : 1,
  parameter integer FETCH_EARLY = (M0_CONFIG == 1) ? 1 : 2,
  parameter integer IBUF_ENTRIES = (M0_CONFIG == 3) ? 128 : (M0_CONFIG == 2) ? 64 : 8
) (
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
  input  wire        dcls_fi_i,        // 故障注入（僅在另定義 DCLS_FI 時編入，驗證用）
  // JTAG 除錯埠（RISC-V Debug 0.13.2，soc/rtl）：DTM 以 clk 取樣 TCK，f_clk 須 >= 8 × f_TCK
  input  wire        tck_i,
  input  wire        tms_i,
  input  wire        tdi_i,
  output wire        tdo_o,
  // 外部 NMI（level，非同步輸入，內部 2-FF 同步）→ 核心 irq_nm_i（Smrnmi RNMI；使用者 2026-12-05 確認：SoC 無 WDT 預警訊號，採外部腳）
  input  wire        nmi_i
);
  generate
    if ((M0_CONFIG < 0) || (M0_CONFIG > 3)) begin : g_invalid_config
      rv32i_unsupported_config bad_profile ();
    end
  endgenerate
  // Boot ROM 0x0000_0000–0x0000_FFFF 的最後 256 B 保留給 RNMI 向量（dv/soc/fw/link.ld 的 .rnmi／.rnmi_exc）
  localparam [31:0] RNMI_VEC     = 32'h0000_FF00;  // RNMI 中斷進入點
  localparam [31:0] RNMI_EXC_VEC = 32'h0000_FF80;  // mnstatus.NMIE=0 期間發生的例外
  reg [1:0] reset_sync;
  always @(posedge clk or negedge reset_n)
    if (!reset_n) reset_sync <= 2'b00; else reset_sync <= {reset_sync[0],1'b1};
  wire por_rst_n = reset_sync[1];   // power-on reset：DM／DTM 使用，不受 ndmreset 影響
  // 系統 reset：power-on 或除錯器的 ndmreset（dmcontrol.ndmreset）。與 power-on 同步器並行的第二條 2-FF 鏈：
  // reset_n 非同步清除；ndmreset（DM 時脈域）同步清除兩級。power-on 釋放時序與原本相同（2 cycle），
  // ndmreset 拉高後下一拍進入 reset、放開後 2 cycle 釋放。核心、匯流排與周邊都用這個 reset。
  wire ndmreset;
  reg [1:0] sys_sync;
  always @(posedge clk or negedge reset_n)
    if (!reset_n) sys_sync <= 2'b00;
    else if (ndmreset) sys_sync <= 2'b00;
    else sys_sync <= {sys_sync[0],1'b1};
  wire rst_n = sys_sync[1];
  // master：0 = CPU I、1 = CPU D、2 = DM system bus access（SBA）
  localparam NM=3, NS=5, IDW=1, AW=32, DW=32, MIW=2, SIDW=3, SBW=4;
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
wire timer_irq, uart_irq, gpio_irq, i2c_irq, clint_mtip, clint_msip, plic_meip;
// fast interrupt（使用者 2026-12-05 確認）：mcause = 16 + index，index 0 優先權最高；PLIC→MEI、CLINT→MTI/MSI 不變
//   [0] UART、[1] GPIO、[2] APB timer、[3] I2C（FPGA_I2C=1 時才有），其餘 tie 0
wire [14:0] irq_fast = {11'd0, i2c_irq, timer_irq, gpio_irq, uart_irq};
wire nmi_sync;
magpie_sync2 u_nmi_sync (.clk(clk), .rst_n(rst_n), .d(nmi_i), .q(nmi_sync));
// 除錯模組 ↔ 核心
wire dm_halt_req, dm_resume_req, dm_hart_halted, dm_acc_en, dm_acc_write, dm_acc_err;
wire [15:0] dm_acc_regno;
wire [31:0] dm_acc_wdata, dm_acc_rdata;
`ifdef M0_DCLS
// 雙核 lockstep：main 驅動所有輸出，shadow 延遲 DELAY cycle 執行並逐位元比對 187 個輸出
rv32i_dcls #(.RESET_PC(32'h0), .ZICSR(1), .M_EXT(1), .C_EXT(1), .DELAY(2),
             .MISALIGN(1), .FAST_IRQ(1), .RNMI(1), .RNMI_VEC(RNMI_VEC), .RNMI_EXC_VEC(RNMI_EXC_VEC),
             .DEBUG_STD(1), .FETCH_EARLY(FETCH_EARLY),
        .LSU_EARLY(LSU_EARLY), .MUL_CYCLES(MUL_CYCLES), .DIV_EARLY(DIV_EARLY), .ROM_FAST(ROM_FAST), .IBUF(IBUF),
            .IBUF_ENTRIES(IBUF_ENTRIES)) cpu (
.dcls_err_o(dcls_err_o),
.dcls_st_ok_o(dcls_st_ok_o),
.dcls_selftest_i(dcls_selftest_i),
.dcls_err_clr_i(dcls_err_clr_i),
`ifdef DCLS_FI
.dcls_fi_i(dcls_fi_i),
`endif
`else
rv32i #(.RESET_PC(32'h0), .ZICSR(1), .M_EXT(1), .C_EXT(1),
        .MISALIGN(1), .FAST_IRQ(1), .RNMI(1), .RNMI_VEC(RNMI_VEC), .RNMI_EXC_VEC(RNMI_EXC_VEC),
        .DEBUG_STD(1), .FETCH_EARLY(FETCH_EARLY),
        .LSU_EARLY(LSU_EARLY), .MUL_CYCLES(MUL_CYCLES), .DIV_EARLY(DIV_EARLY), .ROM_FAST(ROM_FAST), .IBUF(IBUF),
            .IBUF_ENTRIES(IBUF_ENTRIES)) cpu (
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
.dm_halt_req_i(dm_halt_req),
.dm_resume_req_i(dm_resume_req),
.dm_hart_halted_o(dm_hart_halted),
.debug_mode_o(),
.dm_acc_en_i(dm_acc_en),
.dm_acc_write_i(dm_acc_write),
.dm_acc_regno_i(dm_acc_regno),
.dm_acc_wdata_i(dm_acc_wdata),
.dm_acc_rdata_o(dm_acc_rdata),
.dm_acc_err_o(dm_acc_err),
.irq_m_soft_i(clint_msip),
.irq_m_timer_i(timer_irq | clint_mtip),
.irq_m_ext_i(plic_meip),
.irq_fast_i(irq_fast),
.irq_nm_i(nmi_sync),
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
// RISC-V Debug Module＋JTAG DTM（Magpie_M1A 第一方程式，soc/rtl，原檔不改）
wire [31:0] sba_awaddr, sba_wdata, sba_araddr, sba_rdata;
wire [3:0]  sba_wstrb;
wire [1:0]  sba_bresp, sba_rresp;
wire sba_awvalid, sba_awready, sba_wvalid, sba_wready, sba_bvalid, sba_bready;
wire sba_arvalid, sba_arready, sba_rvalid, sba_rready;
/* verilator lint_off UNUSEDSIGNAL */
wire sba_busy;
/* verilator lint_on UNUSEDSIGNAL */
rv_debug_dtm u_dbg (
.clk(clk), .rst(~por_rst_n), .sys_rst_n(rst_n),
.tck(tck_i), .tms(tms_i), .tdi(tdi_i), .tdo(tdo_o),
.halt_req(dm_halt_req), .resume_req(dm_resume_req), .ndmreset(ndmreset),
.hart_halted(dm_hart_halted), .hart_havereset(1'b0),
.acc_en(dm_acc_en), .acc_write(dm_acc_write), .acc_regno(dm_acc_regno),
.acc_wdata(dm_acc_wdata), .acc_rdata(dm_acc_rdata), .acc_err(dm_acc_err),
.sba_awaddr(sba_awaddr), .sba_awvalid(sba_awvalid), .sba_awready(sba_awready),
.sba_wdata(sba_wdata), .sba_wstrb(sba_wstrb), .sba_wvalid(sba_wvalid), .sba_wready(sba_wready),
.sba_bresp(sba_bresp), .sba_bvalid(sba_bvalid), .sba_bready(sba_bready),
.sba_araddr(sba_araddr), .sba_arvalid(sba_arvalid), .sba_arready(sba_arready),
.sba_rdata(sba_rdata), .sba_rresp(sba_rresp), .sba_rvalid(sba_rvalid), .sba_rready(sba_rready),
.sba_busy(sba_busy));
// SBA 是 crossbar 的 master 2（AXI-Lite → AXI4 單筆），可存取全部 slave；prot = 特權資料存取
axil2axi4 adapter_sba (
.s_axi_awaddr(sba_awaddr),
.m_axi_awaddr(s_axi_awaddr[64 +: 32]),
.s_axi_awprot(3'b001),
.m_axi_awprot(s_axi_awprot[6 +: 3]),
.s_axi_awvalid(sba_awvalid),
.m_axi_awvalid(s_axi_awvalid[2 +: 1]),
.s_axi_awready(sba_awready),
.m_axi_awready(s_axi_awready[2 +: 1]),
.s_axi_wdata(sba_wdata),
.m_axi_wdata(s_axi_wdata[64 +: 32]),
.s_axi_wstrb(sba_wstrb),
.m_axi_wstrb(s_axi_wstrb[8 +: 4]),
.s_axi_wvalid(sba_wvalid),
.m_axi_wvalid(s_axi_wvalid[2 +: 1]),
.s_axi_wready(sba_wready),
.m_axi_wready(s_axi_wready[2 +: 1]),
.s_axi_bresp(sba_bresp),
.m_axi_bresp(s_axi_bresp[4 +: 2]),
.s_axi_bvalid(sba_bvalid),
.m_axi_bvalid(s_axi_bvalid[2 +: 1]),
.s_axi_bready(sba_bready),
.m_axi_bready(s_axi_bready[2 +: 1]),
.s_axi_araddr(sba_araddr),
.m_axi_araddr(s_axi_araddr[64 +: 32]),
.s_axi_arprot(3'b001),
.m_axi_arprot(s_axi_arprot[6 +: 3]),
.s_axi_arvalid(sba_arvalid),
.m_axi_arvalid(s_axi_arvalid[2 +: 1]),
.s_axi_arready(sba_arready),
.m_axi_arready(s_axi_arready[2 +: 1]),
.s_axi_rdata(sba_rdata),
.m_axi_rdata(s_axi_rdata[64 +: 32]),
.s_axi_rresp(sba_rresp),
.m_axi_rresp(s_axi_rresp[4 +: 2]),
.s_axi_rvalid(sba_rvalid),
.m_axi_rvalid(s_axi_rvalid[2 +: 1]),
.s_axi_rready(sba_rready),
.m_axi_rready(s_axi_rready[2 +: 1]),
.m_axi_awid(s_axi_awid[2 +: 1]),
.m_axi_awlen(s_axi_awlen[16 +: 8]),
.m_axi_awsize(s_axi_awsize[6 +: 3]),
.m_axi_awburst(s_axi_awburst[4 +: 2]),
.m_axi_awlock(s_axi_awlock[2 +: 1]),
.m_axi_awcache(s_axi_awcache[8 +: 4]),
.m_axi_awqos(),
.m_axi_awregion(),
.m_axi_wlast(s_axi_wlast[2 +: 1]),
.m_axi_arid(s_axi_arid[2 +: 1]),
.m_axi_arlen(s_axi_arlen[16 +: 8]),
.m_axi_arsize(s_axi_arsize[6 +: 3]),
.m_axi_arburst(s_axi_arburst[4 +: 2]),
.m_axi_arlock(s_axi_arlock[2 +: 1]),
.m_axi_arcache(s_axi_arcache[8 +: 4]),
.m_axi_arqos(),.m_axi_arregion());
assign s_axi_awchk = 'b0;
assign s_axi_wchk = 'b0;
assign s_axi_archk = 'b0;
assign m_axi_bchk = 'b0;
assign m_axi_rchk = 'b0;
assign s_axi_hchk_in = 'b0;
assign m_axi_hchk_in = 'b0;
axi_xbar #(.NM(NM),.NS(NS),.IDW(IDW),.MAXO(1), .CONN(15'b11111_11111_00101),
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
localparam APB_SLOTS = (FPGA_I2C != 0) ? 4 : 3;
wire [31:0] paddr,pwdata; wire [APB_SLOTS-1:0] psel,pready,pslverr;
wire penable,pwrite; wire [3:0] pstrb; wire [2:0] pprot; wire [32*APB_SLOTS-1:0] prdata;
axi2apb #(.IDW(SIDW),.NSLV(APB_SLOTS)) bridge (
.clk(clk),
.rst_n(rst_n),
.pclken(1'b1),
.s_axi_awid(m_axi_awid[3 +: SIDW]),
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
.s_axi_bid(m_axi_bid[3 +: SIDW]),
.s_axi_bresp(m_axi_bresp[2 +: 2]),
.s_axi_bvalid(m_axi_bvalid[1 +: 1]),
.s_axi_bready(m_axi_bready[1 +: 1]),
.s_axi_arid(m_axi_arid[3 +: SIDW]),
.s_axi_araddr(m_axi_araddr[32 +: 32]),
.s_axi_arlen(m_axi_arlen[8 +: 8]),
.s_axi_arsize(m_axi_arsize[3 +: 3]),
.s_axi_arburst(m_axi_arburst[2 +: 2]),
.s_axi_arprot(m_axi_arprot[3 +: 3]),
.s_axi_arvalid(m_axi_arvalid[1 +: 1]),
.s_axi_arready(m_axi_arready[1 +: 1]),
.s_axi_rid(m_axi_rid[3 +: SIDW]),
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
      .pready(pready[3]), .pslverr(pslverr[3]), .irq_o(i2c_irq),
      .scl_o(), .scl_oe(i2c_scl_pull), .scl_i(i2c_scl_i),
      .sda_o(), .sda_oe(i2c_sda_pull), .sda_i(i2c_sda_i));
  end else begin : g_no_i2c
    assign i2c_scl_pull = 1'b0;
    assign i2c_sda_pull = 1'b0;
    assign i2c_irq = 1'b0;
  end
endgenerate
m0_axi_mem #(.IDW(SIDW)) sram (.clk(clk),.rst_n(rst_n),.awid(m_axi_awid[0 +: SIDW]),.awaddr(m_axi_awaddr[0 +: 32]),.awvalid(m_axi_awvalid[0 +: 1]),.awready(m_axi_awready[0 +: 1]),.wdata(m_axi_wdata[0 +: 32]),.wstrb(m_axi_wstrb[0 +: 4]),.wlast(m_axi_wlast[0 +: 1]),.wvalid(m_axi_wvalid[0 +: 1]),.wready(m_axi_wready[0 +: 1]),.bid(m_axi_bid[0 +: SIDW]),.bresp(m_axi_bresp[0 +: 2]),.bvalid(m_axi_bvalid[0 +: 1]),.bready(m_axi_bready[0 +: 1]),.arid(m_axi_arid[0 +: SIDW]),.araddr(m_axi_araddr[0 +: 32]),.arvalid(m_axi_arvalid[0 +: 1]),.arready(m_axi_arready[0 +: 1]),.rid(m_axi_rid[0 +: SIDW]),.rdata(m_axi_rdata[0 +: 32]),.rresp(m_axi_rresp[0 +: 2]),.rlast(m_axi_rlast[0 +: 1]),.rvalid(m_axi_rvalid[0 +: 1]),.rready(m_axi_rready[0 +: 1]));
m0_axi_mem #(.READ_ONLY(1), .IDW(SIDW)) bootrom (.clk(clk),.rst_n(rst_n),.awid(m_axi_awid[6 +: SIDW]),.awaddr(m_axi_awaddr[64 +: 32]),.awvalid(m_axi_awvalid[2 +: 1]),.awready(m_axi_awready[2 +: 1]),.wdata(m_axi_wdata[64 +: 32]),.wstrb(m_axi_wstrb[8 +: 4]),.wlast(m_axi_wlast[2 +: 1]),.wvalid(m_axi_wvalid[2 +: 1]),.wready(m_axi_wready[2 +: 1]),.bid(m_axi_bid[6 +: SIDW]),.bresp(m_axi_bresp[4 +: 2]),.bvalid(m_axi_bvalid[2 +: 1]),.bready(m_axi_bready[2 +: 1]),.arid(m_axi_arid[6 +: SIDW]),.araddr(m_axi_araddr[64 +: 32]),.arvalid(m_axi_arvalid[2 +: 1]),.arready(m_axi_arready[2 +: 1]),.rid(m_axi_rid[6 +: SIDW]),.rdata(m_axi_rdata[64 +: 32]),.rresp(m_axi_rresp[4 +: 2]),.rlast(m_axi_rlast[2 +: 1]),.rvalid(m_axi_rvalid[2 +: 1]),.rready(m_axi_rready[2 +: 1]));
wire clint_en;
wire [31:0] clint_addr, clint_wdata, clint_rdata;
wire [3:0] clint_wstrb;
axi4_to_reg #(.IDW(SIDW), .READ_LATENCY(0)) clint_bus (
.clk(clk), .rst_n(rst_n),
.s_axi_awid(m_axi_awid[9 +: SIDW]),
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
.s_axi_bid(m_axi_bid[9 +: SIDW]),
.s_axi_bresp(m_axi_bresp[6 +: 2]),
.s_axi_bvalid(m_axi_bvalid[3 +: 1]),
.s_axi_bready(m_axi_bready[3 +: 1]),
.s_axi_arid(m_axi_arid[9 +: SIDW]),
.s_axi_araddr(m_axi_araddr[96 +: 32]),
.s_axi_arlen(m_axi_arlen[24 +: 8]),
.s_axi_arsize(m_axi_arsize[9 +: 3]),
.s_axi_arburst(m_axi_arburst[6 +: 2]),
.s_axi_arvalid(m_axi_arvalid[3 +: 1]),
.s_axi_arready(m_axi_arready[3 +: 1]),
.s_axi_rid(m_axi_rid[9 +: SIDW]),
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
.s_axi_awid(m_axi_awid[12 +: SIDW]),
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
.s_axi_bid(m_axi_bid[12 +: SIDW]),
.s_axi_bresp(m_axi_bresp[8 +: 2]),
.s_axi_bvalid(m_axi_bvalid[4 +: 1]),
.s_axi_bready(m_axi_bready[4 +: 1]),
.s_axi_arid(m_axi_arid[12 +: SIDW]),
.s_axi_araddr(m_axi_araddr[128 +: 32]),
.s_axi_arlen(m_axi_arlen[32 +: 8]),
.s_axi_arsize(m_axi_arsize[12 +: 3]),
.s_axi_arburst(m_axi_arburst[8 +: 2]),
.s_axi_arvalid(m_axi_arvalid[4 +: 1]),
.s_axi_arready(m_axi_arready[4 +: 1]),
.s_axi_rid(m_axi_rid[12 +: SIDW]),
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
