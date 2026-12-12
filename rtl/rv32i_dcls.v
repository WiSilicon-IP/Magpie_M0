// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 WiSilicon. All rights reserved.
// rv32i_dcls.v -- RV32I_SD: dual-core lockstep (DCLS) top for RV32I_S (make DCLS=1).
//
// ZICSR selects the same CSR/trap configuration in both cores (default 0).
// Two copies of rv32i (u_main, u_shadow); rv32i.v itself has no DCLS logic.
//   * u_main drives every top-level output (AXI-Lite I/D master ports, debug, halt).
//   * u_shadow receives the same inputs (AXI-Lite responses, debug inputs) and the same
//     reset, all delayed by DELAY (= N) cycles: dcls_delay for the inputs, dcls_rst for the
//     reset (asserted together with main, released exactly DELAY edges after main).
//     rst_n: assertion may be asynchronous, deassertion must be synchronous to clk.
//   * main's outputs pass through a DELAY-cycle dcls_delay and are compared bit by bit with
//     the shadow's outputs in dcls_cmp. The compare enable comes from a second, independent
//     reset chain in dcls_rst; the two chains are cross-checked, so a stuck shadow reset (or a
//     stuck enable) sets dcls_err_o instead of silently disabling the check, and a release
//     watchdog requires both chains high DELAY+1 edges after rst_n is released (catches both
//     chains stuck low; a fault on rst_n or clk itself stops main too and is out of scope).
//     Any mismatch sets
//     dcls_err_o in the cycle after it reaches the comparator; it stays set until
//     dcls_err_clr_i (a mismatch in the clear cycle wins) or until rst_n (the error is not
//     kept across a reset). A main-output fault sampled at edge k raises dcls_err_o at edge
//     k+DELAY.
//   * dcls_selftest_i (rising edge) makes the comparator invert one bit of the shadow side for
//     one cycle (the bit walks through all 187 bits on successive requests). The difference must
//     go through the real error path (XOR, OR reduction, set condition, error latch, dcls_err_o):
//     the self-test passes (dcls_st_ok_o, sticky until the next self-test) only if dcls_err_o
//     rises in the following cycle. The latch is then restored to clear by hardware, unless it
//     was already set or a real error occurred during the self-test (a real error is never
//     erased or hidden; no software clear needed). So a passing self-test shows a ONE-CYCLE
//     PULSE on dcls_err_o. A failing self-test sets dcls_err_o and keeps it. A request that
//     cannot start within DELAY+64 cycles (comparator never enabled) also fails.
//   * dcls_st_ok_o is an addition to the plan's port list (pass and fail must be told apart).
//   * 1 <= DELAY <= 191 (outside: elaboration error; the self-test pending limit is DELAY+64).
//   * Functional only: no SPFM/LFM, no dual-rail error output.
//
// Compared output set (OW = 187 bits, cmp bit index in brackets, MSB first; RVFI not compared):
//   i_araddr[186:155] i_arprot[154:152] i_arvalid[151] i_rready[150]
//   d_araddr[149:118] d_arprot[117:115] d_arvalid[114] d_rready[113]
//   d_awaddr[112:81]  d_awprot[80:78]   d_awvalid[77]
//   d_wdata[76:45]    d_wstrb[44:41]    d_wvalid[40]   d_bready[39]
//   dm_hart_halted_o[38] debug_mode_o[37] dm_acc_rdata_o[36:5] dm_acc_err_o[4]
//   halt_o[3] halt_cause_o[2:0]
// Delayed shadow inputs (IW = 129 bits): i_arready i_rdata i_rresp i_rvalid d_arready d_rdata
//   d_rresp d_rvalid d_awready d_wready d_bresp d_bvalid dm_halt_req_i dm_resume_req_i
//   dm_acc_en_i dm_acc_write_i dm_acc_regno_i dm_acc_wdata_i, plus rst_n via dcls_rst.
//   irq_m_soft_i, irq_m_timer_i and irq_m_ext_i share this input delay: main sees
//   them directly, and shadow sees each one DELAY cycles later.
// RVFI (`RV32_RVFI): the main core's RVFI is passed through unchanged; the shadow's is unused.
//   The RVFI port list comes from rvfi_ports.svh (same header as rv32i.v; include dir
//   $RV32_RTL_INC = RV32I_S/rtl, read only with RV32_RVFI).
// Files: common/dcls/{dcls_delay,dcls_rst,dcls_cmp}.v + RV32I_S/rtl/rv32i.v.
module rv32i_dcls #(
  parameter [31:0]  RESET_PC = 32'h8000_0000,
  parameter integer ZICSR = 0,
  parameter integer M_EXT = 0,
  parameter integer C_EXT = 0,
  parameter integer DELAY    = 2,              // N: shadow lag in cycles (>= 1)
  parameter integer MISALIGN = 0,
  parameter integer FAST_IRQ = 0,
  parameter integer RNMI = 0,
  parameter [31:0] RNMI_VEC = 32'h8000_0100,
  parameter [31:0] RNMI_EXC_VEC = 32'h8000_0180,
  parameter integer DEBUG_STD = 0,
  parameter integer FETCH_EARLY = 0,
  parameter integer LSU_EARLY = 0,
  parameter integer MUL_CYCLES = 4,
  parameter integer DIV_EARLY = 0,
  parameter integer ROM_FAST = 0,
  parameter integer IBUF = 0,
  parameter integer IBUF_ENTRIES = 8
) (
  input  wire        clk,
  input  wire        rst_n,
  input wire irq_m_soft_i, irq_m_timer_i, irq_m_ext_i,
  // I port: AXI-Lite master, read-only
  output wire [31:0] i_araddr,
  output wire [2:0]  i_arprot,
  output wire        i_arvalid,
  input  wire        i_arready,
  input  wire [31:0] i_rdata,
  input  wire [1:0]  i_rresp,
  input  wire        i_rvalid,
  output wire        i_rready,
  // D port: AXI-Lite master, read/write
  output wire [31:0] d_araddr,
  output wire [2:0]  d_arprot,
  output wire        d_arvalid,
  input  wire        d_arready,
  input  wire [31:0] d_rdata,
  input  wire [1:0]  d_rresp,
  input  wire        d_rvalid,
  output wire        d_rready,
  output wire [31:0] d_awaddr,
  output wire [2:0]  d_awprot,
  output wire        d_awvalid,
  input  wire        d_awready,
  output wire [31:0] d_wdata,
  output wire [3:0]  d_wstrb,
  output wire        d_wvalid,
  input  wire        d_wready,
  input  wire [1:0]  d_bresp,
  input  wire        d_bvalid,
  output wire        d_bready,
  // minimal debug interface (tie all inputs to 0 when unused)
  input  wire        dm_halt_req_i,
  input  wire        dm_resume_req_i,
  output wire        dm_hart_halted_o,
  output wire        debug_mode_o,
  input  wire        dm_acc_en_i,
  input  wire        dm_acc_write_i,
  input  wire [15:0] dm_acc_regno_i,
  input  wire [31:0] dm_acc_wdata_i,
  output wire [31:0] dm_acc_rdata_o,
  output wire        dm_acc_err_o,
  output wire        halt_o,
  output wire [2:0]  halt_cause_o,
  // DCLS
  output wire        dcls_err_o,
  input  wire        dcls_selftest_i,
  input  wire        dcls_err_clr_i,
  output wire        dcls_st_ok_o
`ifdef DCLS_FI
  // 僅供驗證（FPGA／模擬故障注入）：上升沿後，在 shadow 下一次 I 埠 R 握手翻轉 i_rdata[1]
  , input wire       dcls_fi_i
`endif
`ifdef RV32_RVFI
`include "rvfi_ports.svh"
`endif
  , input wire [14:0] irq_fast_i,
    input wire        irq_nm_i
);
  localparam integer OW = 187;
  localparam integer IW = 129;

  // ---------------------------------------------------------------- main core
  rv32i #(.RESET_PC(RESET_PC), .ZICSR(ZICSR), .M_EXT(M_EXT), .C_EXT(C_EXT), .MISALIGN(MISALIGN),
            .FAST_IRQ(FAST_IRQ), .RNMI(RNMI), .RNMI_VEC(RNMI_VEC),
            .RNMI_EXC_VEC(RNMI_EXC_VEC), .DEBUG_STD(DEBUG_STD), .FETCH_EARLY(FETCH_EARLY),
            .LSU_EARLY(LSU_EARLY), .MUL_CYCLES(MUL_CYCLES), .DIV_EARLY(DIV_EARLY), .ROM_FAST(ROM_FAST), .IBUF(IBUF),
            .IBUF_ENTRIES(IBUF_ENTRIES)) u_main (
    .clk(clk), .rst_n(rst_n),
    .irq_m_soft_i(irq_m_soft_i), .irq_m_timer_i(irq_m_timer_i), .irq_m_ext_i(irq_m_ext_i),
    .irq_fast_i(irq_fast_i), .irq_nm_i(irq_nm_i),
    .i_araddr(i_araddr), .i_arprot(i_arprot), .i_arvalid(i_arvalid), .i_arready(i_arready),
    .i_rdata(i_rdata), .i_rresp(i_rresp), .i_rvalid(i_rvalid), .i_rready(i_rready),
    .d_araddr(d_araddr), .d_arprot(d_arprot), .d_arvalid(d_arvalid), .d_arready(d_arready),
    .d_rdata(d_rdata), .d_rresp(d_rresp), .d_rvalid(d_rvalid), .d_rready(d_rready),
    .d_awaddr(d_awaddr), .d_awprot(d_awprot), .d_awvalid(d_awvalid), .d_awready(d_awready),
    .d_wdata(d_wdata), .d_wstrb(d_wstrb), .d_wvalid(d_wvalid), .d_wready(d_wready),
    .d_bresp(d_bresp), .d_bvalid(d_bvalid), .d_bready(d_bready),
    .dm_halt_req_i(dm_halt_req_i), .dm_resume_req_i(dm_resume_req_i),
    .dm_hart_halted_o(dm_hart_halted_o), .debug_mode_o(debug_mode_o),
    .dm_acc_en_i(dm_acc_en_i), .dm_acc_write_i(dm_acc_write_i), .dm_acc_regno_i(dm_acc_regno_i),
    .dm_acc_wdata_i(dm_acc_wdata_i), .dm_acc_rdata_o(dm_acc_rdata_o), .dm_acc_err_o(dm_acc_err_o),
    .halt_o(halt_o), .halt_cause_o(halt_cause_o)
`ifdef RV32_RVFI
    , .rvfi_valid(rvfi_valid), .rvfi_order(rvfi_order), .rvfi_insn(rvfi_insn),
    .rvfi_trap(rvfi_trap), .rvfi_halt(rvfi_halt), .rvfi_intr(rvfi_intr),
    .rvfi_mode(rvfi_mode), .rvfi_ixl(rvfi_ixl),
    .rvfi_rs1_addr(rvfi_rs1_addr), .rvfi_rs2_addr(rvfi_rs2_addr), .rvfi_rd_addr(rvfi_rd_addr),
    .rvfi_rs1_rdata(rvfi_rs1_rdata), .rvfi_rs2_rdata(rvfi_rs2_rdata), .rvfi_rd_wdata(rvfi_rd_wdata),
    .rvfi_pc_rdata(rvfi_pc_rdata), .rvfi_pc_wdata(rvfi_pc_wdata),
    .rvfi_mem_addr(rvfi_mem_addr), .rvfi_mem_rdata(rvfi_mem_rdata), .rvfi_mem_wdata(rvfi_mem_wdata),
    .rvfi_mem_rmask(rvfi_mem_rmask), .rvfi_mem_wmask(rvfi_mem_wmask)
    , .rvfi_csr_mstatus_rmask(rvfi_csr_mstatus_rmask), .rvfi_csr_mstatus_wmask(rvfi_csr_mstatus_wmask), .rvfi_csr_mstatus_rdata(rvfi_csr_mstatus_rdata), .rvfi_csr_mstatus_wdata(rvfi_csr_mstatus_wdata), .rvfi_csr_mtvec_rmask(rvfi_csr_mtvec_rmask), .rvfi_csr_mtvec_wmask(rvfi_csr_mtvec_wmask), .rvfi_csr_mtvec_rdata(rvfi_csr_mtvec_rdata), .rvfi_csr_mtvec_wdata(rvfi_csr_mtvec_wdata), .rvfi_csr_mscratch_rmask(rvfi_csr_mscratch_rmask), .rvfi_csr_mscratch_wmask(rvfi_csr_mscratch_wmask), .rvfi_csr_mscratch_rdata(rvfi_csr_mscratch_rdata), .rvfi_csr_mscratch_wdata(rvfi_csr_mscratch_wdata), .rvfi_csr_mepc_rmask(rvfi_csr_mepc_rmask), .rvfi_csr_mepc_wmask(rvfi_csr_mepc_wmask), .rvfi_csr_mepc_rdata(rvfi_csr_mepc_rdata), .rvfi_csr_mepc_wdata(rvfi_csr_mepc_wdata), .rvfi_csr_mcause_rmask(rvfi_csr_mcause_rmask), .rvfi_csr_mcause_wmask(rvfi_csr_mcause_wmask), .rvfi_csr_mcause_rdata(rvfi_csr_mcause_rdata), .rvfi_csr_mcause_wdata(rvfi_csr_mcause_wdata), .rvfi_csr_mtval_rmask(rvfi_csr_mtval_rmask), .rvfi_csr_mtval_wmask(rvfi_csr_mtval_wmask), .rvfi_csr_mtval_rdata(rvfi_csr_mtval_rdata), .rvfi_csr_mtval_wdata(rvfi_csr_mtval_wdata), .rvfi_csr_mie_rmask(rvfi_csr_mie_rmask), .rvfi_csr_mie_wmask(rvfi_csr_mie_wmask), .rvfi_csr_mie_rdata(rvfi_csr_mie_rdata), .rvfi_csr_mie_wdata(rvfi_csr_mie_wdata), .rvfi_csr_mip_rmask(rvfi_csr_mip_rmask), .rvfi_csr_mip_wmask(rvfi_csr_mip_wmask), .rvfi_csr_mip_rdata(rvfi_csr_mip_rdata), .rvfi_csr_mip_wdata(rvfi_csr_mip_wdata), .rvfi_csr_mcycle_rmask(rvfi_csr_mcycle_rmask), .rvfi_csr_mcycle_wmask(rvfi_csr_mcycle_wmask), .rvfi_csr_mcycle_rdata(rvfi_csr_mcycle_rdata), .rvfi_csr_mcycle_wdata(rvfi_csr_mcycle_wdata), .rvfi_csr_minstret_rmask(rvfi_csr_minstret_rmask), .rvfi_csr_minstret_wmask(rvfi_csr_minstret_wmask), .rvfi_csr_minstret_rdata(rvfi_csr_minstret_rdata), .rvfi_csr_minstret_wdata(rvfi_csr_minstret_wdata)
`endif
  );

  // main outputs as one vector (the order above), compare side
  wire [OW-1:0] m_out = {
    i_araddr, i_arprot, i_arvalid, i_rready,
    d_araddr, d_arprot, d_arvalid, d_rready,
    d_awaddr, d_awprot, d_awvalid,
    d_wdata, d_wstrb, d_wvalid, d_bready,
    dm_hart_halted_o, debug_mode_o, dm_acc_rdata_o, dm_acc_err_o,
    halt_o, halt_cause_o};

  // ---------------------------------------------------------------- shadow reset and inputs
  wire s_rst_n, cmp_en, rst_xerr;
  dcls_rst #(.N(DELAY)) u_rst (
    .clk(clk), .rst_ni(rst_n), .rst_shadow_no(s_rst_n), .run_o(cmp_en), .err_o(rst_xerr));

  wire [IW-1:0] in_v = {
    i_arready, i_rdata, i_rresp, i_rvalid,
    d_arready, d_rdata, d_rresp, d_rvalid,
    d_awready, d_wready, d_bresp, d_bvalid,
    dm_halt_req_i, dm_resume_req_i, dm_acc_en_i, dm_acc_write_i, dm_acc_regno_i, dm_acc_wdata_i};
  wire [IW-1:0] s_in;
  dcls_delay #(.W(IW), .N(DELAY)) u_dly_in (.clk(clk), .rst_ni(rst_n), .d_i(in_v), .q_o(s_in));

  wire        s_i_arready, s_i_rvalid, s_d_arready, s_d_rvalid, s_d_awready, s_d_wready, s_d_bvalid;
  wire        s_halt_req, s_resume, s_acc_en, s_acc_wr;
  wire [31:0] s_i_rdata, s_d_rdata, s_acc_wdata;
  wire [1:0]  s_i_rresp, s_d_rresp, s_d_bresp;
  wire [15:0] s_acc_regno;
  assign {
    s_i_arready, s_i_rdata, s_i_rresp, s_i_rvalid,
    s_d_arready, s_d_rdata, s_d_rresp, s_d_rvalid,
    s_d_awready, s_d_wready, s_d_bresp, s_d_bvalid,
    s_halt_req, s_resume, s_acc_en, s_acc_wr, s_acc_regno, s_acc_wdata} = s_in;

  wire [18:0] s_irq;
  dcls_delay #(.W(19), .N(DELAY)) u_dly_irq (.clk(clk), .rst_ni(rst_n),
    .d_i({irq_nm_i, irq_fast_i, irq_m_ext_i, irq_m_timer_i, irq_m_soft_i}), .q_o(s_irq));

  // ---------------------------------------------------------------- shadow core
  wire [31:0] s_i_araddr, s_d_araddr, s_d_awaddr, s_d_wdata, s_acc_rdata;
  wire [2:0]  s_i_arprot, s_d_arprot, s_d_awprot, s_halt_cause;
  wire [3:0]  s_d_wstrb;
  wire        s_i_arvalid, s_i_rready, s_d_arvalid, s_d_rready, s_d_awvalid, s_d_wvalid, s_d_bready;
  wire        s_hart_halted, s_debug_mode, s_acc_err, s_halt;

`ifdef DCLS_FI
  // 故障注入（預設不編入）：模擬 shadow 取指路徑的單一位元翻轉。翻轉 bit 1 會把 32-bit 指令
  // 變成 16-bit（或改變壓縮指令的象限），shadow 的下一個取指位址或行為必然與 main 不同，
  // 比較器應在 DELAY 之後告警。只影響 shadow，main 與 SoC 功能不受影響。
  reg fi_q, fi_arm;
  always @(posedge clk or negedge rst_n)
    if (!rst_n) begin
      fi_q <= 1'b0; fi_arm <= 1'b0;
    end else begin
      fi_q <= dcls_fi_i;
      if (dcls_fi_i && !fi_q) fi_arm <= 1'b1;
      else if (fi_arm && s_i_rvalid && s_i_rready) fi_arm <= 1'b0;
    end
  wire [31:0] s_i_rdata_c = s_i_rdata ^ {30'd0, fi_arm & s_i_rvalid, 1'b0};
`else
  wire [31:0] s_i_rdata_c = s_i_rdata;
`endif

  rv32i #(.RESET_PC(RESET_PC), .ZICSR(ZICSR), .M_EXT(M_EXT), .C_EXT(C_EXT), .MISALIGN(MISALIGN),
            .FAST_IRQ(FAST_IRQ), .RNMI(RNMI), .RNMI_VEC(RNMI_VEC),
            .RNMI_EXC_VEC(RNMI_EXC_VEC), .DEBUG_STD(DEBUG_STD), .FETCH_EARLY(FETCH_EARLY),
            .LSU_EARLY(LSU_EARLY), .MUL_CYCLES(MUL_CYCLES), .DIV_EARLY(DIV_EARLY), .ROM_FAST(ROM_FAST), .IBUF(IBUF),
            .IBUF_ENTRIES(IBUF_ENTRIES)) u_shadow (
    .clk(clk), .rst_n(s_rst_n),
    .irq_m_soft_i(s_irq[0]), .irq_m_timer_i(s_irq[1]), .irq_m_ext_i(s_irq[2]),
    .irq_fast_i(s_irq[17:3]), .irq_nm_i(s_irq[18]),
    .i_araddr(s_i_araddr), .i_arprot(s_i_arprot), .i_arvalid(s_i_arvalid), .i_arready(s_i_arready),
    .i_rdata(s_i_rdata_c), .i_rresp(s_i_rresp), .i_rvalid(s_i_rvalid), .i_rready(s_i_rready),
    .d_araddr(s_d_araddr), .d_arprot(s_d_arprot), .d_arvalid(s_d_arvalid), .d_arready(s_d_arready),
    .d_rdata(s_d_rdata), .d_rresp(s_d_rresp), .d_rvalid(s_d_rvalid), .d_rready(s_d_rready),
    .d_awaddr(s_d_awaddr), .d_awprot(s_d_awprot), .d_awvalid(s_d_awvalid), .d_awready(s_d_awready),
    .d_wdata(s_d_wdata), .d_wstrb(s_d_wstrb), .d_wvalid(s_d_wvalid), .d_wready(s_d_wready),
    .d_bresp(s_d_bresp), .d_bvalid(s_d_bvalid), .d_bready(s_d_bready),
    .dm_halt_req_i(s_halt_req), .dm_resume_req_i(s_resume),
    .dm_hart_halted_o(s_hart_halted), .debug_mode_o(s_debug_mode),
    .dm_acc_en_i(s_acc_en), .dm_acc_write_i(s_acc_wr), .dm_acc_regno_i(s_acc_regno),
    .dm_acc_wdata_i(s_acc_wdata), .dm_acc_rdata_o(s_acc_rdata), .dm_acc_err_o(s_acc_err),
    .halt_o(s_halt), .halt_cause_o(s_halt_cause)
`ifdef RV32_RVFI
    /* verilator lint_off PINCONNECTEMPTY */
    , .rvfi_valid(), .rvfi_order(), .rvfi_insn(), .rvfi_trap(), .rvfi_halt(), .rvfi_intr(),
    .rvfi_mode(), .rvfi_ixl(), .rvfi_rs1_addr(), .rvfi_rs2_addr(), .rvfi_rd_addr(),
    .rvfi_rs1_rdata(), .rvfi_rs2_rdata(), .rvfi_rd_wdata(), .rvfi_pc_rdata(), .rvfi_pc_wdata(),
    .rvfi_mem_addr(), .rvfi_mem_rdata(), .rvfi_mem_wdata(), .rvfi_mem_rmask(), .rvfi_mem_wmask()
    , .rvfi_csr_mstatus_rmask(), .rvfi_csr_mstatus_wmask(), .rvfi_csr_mstatus_rdata(), .rvfi_csr_mstatus_wdata(), .rvfi_csr_mtvec_rmask(), .rvfi_csr_mtvec_wmask(), .rvfi_csr_mtvec_rdata(), .rvfi_csr_mtvec_wdata(), .rvfi_csr_mscratch_rmask(), .rvfi_csr_mscratch_wmask(), .rvfi_csr_mscratch_rdata(), .rvfi_csr_mscratch_wdata(), .rvfi_csr_mepc_rmask(), .rvfi_csr_mepc_wmask(), .rvfi_csr_mepc_rdata(), .rvfi_csr_mepc_wdata(), .rvfi_csr_mcause_rmask(), .rvfi_csr_mcause_wmask(), .rvfi_csr_mcause_rdata(), .rvfi_csr_mcause_wdata(), .rvfi_csr_mtval_rmask(), .rvfi_csr_mtval_wmask(), .rvfi_csr_mtval_rdata(), .rvfi_csr_mtval_wdata(), .rvfi_csr_mie_rmask(), .rvfi_csr_mie_wmask(), .rvfi_csr_mie_rdata(), .rvfi_csr_mie_wdata(), .rvfi_csr_mip_rmask(), .rvfi_csr_mip_wmask(), .rvfi_csr_mip_rdata(), .rvfi_csr_mip_wdata(), .rvfi_csr_mcycle_rmask(), .rvfi_csr_mcycle_wmask(), .rvfi_csr_mcycle_rdata(), .rvfi_csr_mcycle_wdata(), .rvfi_csr_minstret_rmask(), .rvfi_csr_minstret_wmask(), .rvfi_csr_minstret_rdata(), .rvfi_csr_minstret_wdata()
    /* verilator lint_on PINCONNECTEMPTY */
`endif
  );

  wire [OW-1:0] s_out = {
    s_i_araddr, s_i_arprot, s_i_arvalid, s_i_rready,
    s_d_araddr, s_d_arprot, s_d_arvalid, s_d_rready,
    s_d_awaddr, s_d_awprot, s_d_awvalid,
    s_d_wdata, s_d_wstrb, s_d_wvalid, s_d_bready,
    s_hart_halted, s_debug_mode, s_acc_rdata, s_acc_err,
    s_halt, s_halt_cause};

  // ---------------------------------------------------------------- delay + compare
  wire [OW-1:0] m_dly;
  dcls_delay #(.W(OW), .N(DELAY)) u_dly_out (.clk(clk), .rst_ni(rst_n), .d_i(m_out), .q_o(m_dly));

  wire [7:0] err_cnt;   // mismatch-cycle counter: observable in simulation, not a port
  wire unused_err_cnt = &{1'b0, err_cnt};
  localparam integer PEND_LIM = DELAY + 64;   // a request waits at most DELAY + 64 cycles
  generate
    if (DELAY < 1 || DELAY > 191) begin : g_DELAY_must_be_1_to_191
      DCLS_DELAY_MUST_BE_1_TO_191 u_bad_param ();
    end
  endgenerate
  dcls_cmp #(.W(OW), .CW(8), .ST_LIM(2), .PEND_LIM(PEND_LIM)) u_cmp (
    .clk(clk), .rst_ni(rst_n), .en_i(cmp_en), .a_i(m_dly), .b_i(s_out), .ext_err_i(rst_xerr),
    .selftest_i(dcls_selftest_i), .clr_i(dcls_err_clr_i),
    .err_o(dcls_err_o), .cnt_o(err_cnt), .st_ok_o(dcls_st_ok_o));
endmodule
