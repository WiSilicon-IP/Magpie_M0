// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 WiSilicon. All rights reserved.
// rvfi.svh -- RVFI retirement record logic of rv32i (NRET=1).
// Textually included inside the rv32i module body (rv32i.v) under `ifdef RV32_RVFI.
// Uses core signals (state_q, pc_q, ir_q, retire_ev, core_we, ret_wdata, ...) and
// only drives the rvfi_* outputs; it adds no state the core reads.
// Not a standalone file.

  // ---------------------------------------------------------------- RVFI (NRET=1)
  // Registered: rvfi_valid pulses for one cycle after the retiring cycle, or after
  // the trapping instruction enters HALT (rvfi_trap=rvfi_halt=1, reported once).
  // rs1/rs2 values are sampled before the same-edge rd write, so they are pre-state.
  // MISALIGN=0: rvfi_mem_addr is word aligned and the masks select byte lanes.
  // MISALIGN=1: rvfi_mem_addr is the original effective address, the masks
  // start at bit 0, and the data is right aligned.
  wire fetch_err = (state_q == S_FETCH_R) && i_rvalid && (i_rresp != 2'b00);
  wire bus_err   = (rd_rsp && (d_rresp != 2'b00)) || (wr_rsp && (d_bresp != 2'b00));
  wire trap_ev   = (fetch_err || ex_trap || bus_err) && !sync_preempted;
  wire rv_fire   = retire_ev || trap_ev;
  wire rv_rs_ok  = !fetch_err;                  // ir_q not yet valid on fetch error
  wire rv_intr;                                 // ZICSR = 1 (see the end of this file)

  wire        uses_rs1 = !(is_lui || is_auipc || is_jal);
  wire        uses_rs2 = is_branch || is_store || is_op;
  wire [31:0] rv_insn  = (state_q == S_FETCH_R) ? i_rdata :
                         (ir_c_q ? {16'd0, ir_raw16_q} : ir_q);
  wire [1:0] rv_offset = (MISALIGN != 0) ? 2'd0 : maddr_q[1:0];
  wire [3:0] rv_size_mask = (f3[1:0] == 2'b00) ? 4'b0001 :
                            (f3[1:0] == 2'b01) ? 4'b0011 : 4'b1111;
  reg  [3:0]  rv_rmask;
  always @(*) begin
    if (!is_load)
      rv_rmask = 4'd0;
    else if (f3[1:0] == 2'b00)
      rv_rmask = 4'b0001 << rv_offset;
    else if (f3[1:0] == 2'b01)
      rv_rmask = 4'b0011 << rv_offset;
    else
      rv_rmask = 4'b1111;
  end
  wire [3:0]  rv_wmask = is_store ? ((MISALIGN != 0) ? rv_size_mask : mwstrb_q) : 4'd0;
  wire [31:0] rv_wdata = ((MISALIGN != 0) ? rs2_val : mwdata_q) & {{8{rv_wmask[3]}}, {8{rv_wmask[2]}},
                                     {8{rv_wmask[1]}}, {8{rv_wmask[0]}}};
  wire [31:0] rv_rdata = ((MISALIGN != 0) ? ld_raw : d_rdata) & {{8{rv_rmask[3]}}, {8{rv_rmask[2]}},
                                     {8{rv_rmask[1]}}, {8{rv_rmask[0]}}};
  wire [31:0] rv_maddr = (is_load || is_store) ?
                         ((MISALIGN != 0) ? maddr_q : {maddr_q[31:2], 2'b00}) : 32'd0;

  reg         rv_valid_q, rv_trap_q;
  reg  [63:0] rv_order_q;
  reg  [31:0] rv_insn_q, rv_pc_r_q, rv_pc_w_q;
  reg  [4:0]  rv_rs1_a_q, rv_rs2_a_q, rv_rd_a_q;
  reg  [31:0] rv_rs1_d_q, rv_rs2_d_q, rv_rd_d_q;
  reg  [31:0] rv_maddr_q, rv_mrdata_q, rv_mwdata_q;
  reg  [3:0]  rv_mrmask_q, rv_mwmask_q;

  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      rv_valid_q  <= 1'b0;
      rv_trap_q   <= 1'b0;
      rv_order_q  <= 64'd0;
      rv_insn_q   <= 32'd0;
      rv_pc_r_q   <= 32'd0;
      rv_pc_w_q   <= 32'd0;
      rv_rs1_a_q  <= 5'd0;
      rv_rs2_a_q  <= 5'd0;
      rv_rd_a_q   <= 5'd0;
      rv_rs1_d_q  <= 32'd0;
      rv_rs2_d_q  <= 32'd0;
      rv_rd_d_q   <= 32'd0;
      rv_maddr_q  <= 32'd0;
      rv_mrdata_q <= 32'd0;
      rv_mwdata_q <= 32'd0;
      rv_mrmask_q <= 4'd0;
      rv_mwmask_q <= 4'd0;
    end else begin
      rv_valid_q <= rv_fire;
      if (rv_valid_q)
        rv_order_q <= rv_order_q + 64'd1;      // order of the next reported instruction
      if (rv_fire) begin
        rv_trap_q   <= trap_ev;
        rv_insn_q   <= rv_insn;
        rv_pc_r_q   <= pc_q;
        rv_pc_w_q   <= trap_ev ? ((ZICSR != 0) ? bnd_pc : pc_q) : next_pc;
        rv_rs1_a_q  <= (rv_rs_ok && uses_rs1) ? rs1 : 5'd0;
        rv_rs2_a_q  <= (rv_rs_ok && uses_rs2) ? rs2 : 5'd0;
        rv_rs1_d_q  <= (rv_rs_ok && uses_rs1) ? rs1_val : 32'd0;
        rv_rs2_d_q  <= (rv_rs_ok && uses_rs2) ? rs2_val : 32'd0;
        rv_rd_a_q   <= core_we ? rd        : 5'd0;
        rv_rd_d_q   <= core_we ? ret_wdata : 32'd0;
        rv_maddr_q  <= trap_ev ? 32'd0 : rv_maddr;
        rv_mrmask_q <= trap_ev ? 4'd0  : rv_rmask;
        rv_mrdata_q <= trap_ev ? 32'd0 : rv_rdata;
        rv_mwmask_q <= trap_ev ? 4'd0  : rv_wmask;
        rv_mwdata_q <= trap_ev ? 32'd0 : rv_wdata;
      end
    end
  end

  assign rvfi_valid     = rv_valid_q;
  assign rvfi_order     = rv_order_q;
  assign rvfi_insn      = rv_insn_q;
  assign rvfi_trap      = rv_trap_q;
  assign rvfi_halt      = (ZICSR == 0) ? rv_trap_q : 1'b0;   // ZICSR = 1: traps do not halt
  assign rvfi_intr      = rv_intr;
  assign rvfi_mode      = 2'd3;
  assign rvfi_ixl       = 2'd1;
  assign rvfi_rs1_addr  = rv_rs1_a_q;
  assign rvfi_rs2_addr  = rv_rs2_a_q;
  assign rvfi_rd_addr   = rv_rd_a_q;
  assign rvfi_rs1_rdata = rv_rs1_d_q;
  assign rvfi_rs2_rdata = rv_rs2_d_q;
  assign rvfi_rd_wdata  = rv_rd_d_q;
  assign rvfi_pc_rdata  = rv_pc_r_q;
  assign rvfi_pc_wdata  = rv_pc_w_q;
  assign rvfi_mem_addr  = rv_maddr_q;
  assign rvfi_mem_rdata = rv_mrdata_q;
  assign rvfi_mem_wdata = rv_mwdata_q;
  assign rvfi_mem_rmask = rv_mrmask_q;
  assign rvfi_mem_wmask = rv_mwmask_q;

  // ---------------------------------------------------------------- ZICSR = 1 fields
  // rvfi_intr: first record after a trap or interrupt entry (its pc_rdata is the handler).
  // A trapping instruction is reported with rvfi_trap = 1 and pc_wdata = handler address;
  // an instruction at whose retirement an interrupt is taken is reported normally
  // (pc_wdata = next pc); the next record (the handler's first instruction) has rvfi_intr.
  // rvfi_csr_<csr>_*: rmask/wmask all ones (per 32-bit half for mcycle/minstret) when the
  // reported instruction reads/writes that CSR: csr* instructions (the read is always
  // reported; the write when csrrw(i) or rs1/uimm != 0), mret (mstatus r/w, mepc r), a trap
  // (mstatus r/w, mtvec r, mepc/mcause/mtval w). rdata = value before the instruction
  // (captured with the record), wdata = value after it (the CSR in the rvfi_valid cycle);
  // when an interrupt is taken at its retirement, mstatus/mepc/mcause/mtval wdata are the
  // values after the instruction, before the interrupt entry overwrote them.
  // Implicit counter increments are not reported. With ZICSR = 0 all fields are 0.
  generate
    if (ZICSR != 0) begin : g_rvfi_zicsr
      wire [11:0] ca    = ir_q[31:20];
      wire        c_csr = ex_ret && g_zicsr.zc_is_csr;
      wire        c_wr  = c_csr && ((f3[1:0] == 2'b01) || (rs1 != 5'd0));
      wire        c_ret = ex_ret && g_zicsr.zc_is_mret;
      // flags {read, write}; counters {read hi, read lo, write hi, write lo}
      wire [1:0]  f_mstatus  = {(c_csr && ca == 12'h300) || c_ret || trap_ev,
                                (c_wr  && ca == 12'h300) || c_ret || trap_ev};
      wire [1:0]  f_mtvec    = {(c_csr && ca == 12'h305) || trap_ev, c_wr && ca == 12'h305};
      wire [1:0]  f_mscratch = {c_csr && ca == 12'h340, c_wr && ca == 12'h340};
      wire [1:0]  f_mepc     = {(c_csr && ca == 12'h341) || c_ret,
                                (c_wr  && ca == 12'h341) || trap_ev};
      wire [1:0]  f_mcause   = {c_csr && ca == 12'h342, (c_wr && ca == 12'h342) || trap_ev};
      wire [1:0]  f_mtval    = {c_csr && ca == 12'h343, (c_wr && ca == 12'h343) || trap_ev};
      wire [1:0]  f_mie      = {c_csr && ca == 12'h304, c_wr && ca == 12'h304};
      wire [1:0]  f_mip      = {c_csr && ca == 12'h344, 1'b0};   // no writable mip bits
      wire [3:0]  f_mcycle   = {c_csr && (ca == 12'hB80 || ca == 12'hC80),
                                c_csr && (ca == 12'hB00 || ca == 12'hC00),
                                c_wr && ca == 12'hB80, c_wr && ca == 12'hB00};
      wire [3:0]  f_minstret = {c_csr && (ca == 12'hB82 || ca == 12'hC82),
                                c_csr && (ca == 12'hB02 || ca == 12'hC02),
                                c_wr && ca == 12'hB82, c_wr && ca == 12'hB02};

      reg         intr_pend_q, intr_q;
      reg  [1:0]  f_mstatus_q, f_mtvec_q, f_mscratch_q, f_mepc_q, f_mcause_q, f_mtval_q,
                  f_mie_q, f_mip_q;
      reg  [3:0]  f_mcycle_q, f_minstret_q;
      reg  [31:0] d_mstatus_q, d_mtvec_q, d_mscratch_q, d_mepc_q, d_mcause_q, d_mtval_q,
                  d_mie_q, d_mip_q;
      reg  [63:0] d_mcycle_q, d_minstret_q;
      reg         irqt_q;     // an interrupt was taken at this record's retirement
      reg  [31:0] a_mstatus_q, a_mepc_q, a_mcause_q, a_mtval_q;
      always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
          intr_pend_q  <= 1'b0;  intr_q       <= 1'b0;
          f_mstatus_q  <= 2'd0;  f_mtvec_q    <= 2'd0;  f_mscratch_q <= 2'd0;
          f_mepc_q     <= 2'd0;  f_mcause_q   <= 2'd0;  f_mtval_q    <= 2'd0;
          f_mie_q      <= 2'd0;  f_mip_q      <= 2'd0;
          f_mcycle_q   <= 4'd0;  f_minstret_q <= 4'd0;
          d_mstatus_q  <= 32'd0; d_mtvec_q    <= 32'd0; d_mscratch_q <= 32'd0;
          d_mepc_q     <= 32'd0; d_mcause_q   <= 32'd0; d_mtval_q    <= 32'd0;
          d_mie_q      <= 32'd0; d_mip_q      <= 32'd0;
          d_mcycle_q   <= 64'd0; d_minstret_q <= 64'd0;
          irqt_q       <= 1'b0;
          a_mstatus_q  <= 32'd0; a_mepc_q     <= 32'd0; a_mcause_q   <= 32'd0;
          a_mtval_q    <= 32'd0;
        end else if (rv_fire) begin
          irqt_q       <= g_zicsr.zc_irq_take;
          a_mstatus_q  <= g_zicsr.zc_mstatus_a; a_mepc_q   <= g_zicsr.zc_mepc_a;
          a_mcause_q   <= g_zicsr.zc_mcause_a;  a_mtval_q  <= g_zicsr.zc_mtval_a;
          intr_q       <= intr_pend_q;
          intr_pend_q  <= trap_ev || g_zicsr.zc_irq_take;
          f_mstatus_q  <= f_mstatus;  f_mtvec_q    <= f_mtvec;   f_mscratch_q <= f_mscratch;
          f_mepc_q     <= f_mepc;     f_mcause_q   <= f_mcause;  f_mtval_q    <= f_mtval;
          f_mie_q      <= f_mie;      f_mip_q      <= f_mip;
          f_mcycle_q   <= f_mcycle;   f_minstret_q <= f_minstret;
          d_mstatus_q  <= g_zicsr.zc_mstatus; d_mtvec_q    <= g_zicsr.zc_mtvec;  d_mscratch_q <= g_zicsr.zc_mscratch;
          d_mepc_q     <= g_zicsr.zc_mepc;    d_mcause_q   <= g_zicsr.zc_mcause; d_mtval_q    <= g_zicsr.zc_mtval;
          d_mie_q      <= g_zicsr.zc_mie;     d_mip_q      <= g_zicsr.zc_mip;
          d_mcycle_q   <= g_zicsr.zc_mcycle;  d_minstret_q <= g_zicsr.zc_minstret;
        end else if (sync_preempted) begin
          intr_pend_q <= 1'b1;
        end
      end
      assign rv_intr = intr_q;
      assign rvfi_csr_mstatus_rmask  = {32{f_mstatus_q[1]}};
      assign rvfi_csr_mstatus_wmask  = {32{f_mstatus_q[0]}};
      assign rvfi_csr_mstatus_rdata  = f_mstatus_q[1] ? d_mstatus_q : 32'd0;
      assign rvfi_csr_mstatus_wdata  = f_mstatus_q[0] ? (irqt_q ? a_mstatus_q : g_zicsr.zc_mstatus) : 32'd0;
      assign rvfi_csr_mtvec_rmask    = {32{f_mtvec_q[1]}};
      assign rvfi_csr_mtvec_wmask    = {32{f_mtvec_q[0]}};
      assign rvfi_csr_mtvec_rdata    = f_mtvec_q[1] ? d_mtvec_q : 32'd0;
      assign rvfi_csr_mtvec_wdata    = f_mtvec_q[0] ? g_zicsr.zc_mtvec  : 32'd0;
      assign rvfi_csr_mscratch_rmask = {32{f_mscratch_q[1]}};
      assign rvfi_csr_mscratch_wmask = {32{f_mscratch_q[0]}};
      assign rvfi_csr_mscratch_rdata = f_mscratch_q[1] ? d_mscratch_q : 32'd0;
      assign rvfi_csr_mscratch_wdata = f_mscratch_q[0] ? g_zicsr.zc_mscratch  : 32'd0;
      assign rvfi_csr_mepc_rmask     = {32{f_mepc_q[1]}};
      assign rvfi_csr_mepc_wmask     = {32{f_mepc_q[0]}};
      assign rvfi_csr_mepc_rdata     = f_mepc_q[1] ? d_mepc_q : 32'd0;
      assign rvfi_csr_mepc_wdata     = f_mepc_q[0] ? (irqt_q ? a_mepc_q : g_zicsr.zc_mepc) : 32'd0;
      assign rvfi_csr_mcause_rmask   = {32{f_mcause_q[1]}};
      assign rvfi_csr_mcause_wmask   = {32{f_mcause_q[0]}};
      assign rvfi_csr_mcause_rdata   = f_mcause_q[1] ? d_mcause_q : 32'd0;
      assign rvfi_csr_mcause_wdata   = f_mcause_q[0] ? (irqt_q ? a_mcause_q : g_zicsr.zc_mcause) : 32'd0;
      assign rvfi_csr_mtval_rmask    = {32{f_mtval_q[1]}};
      assign rvfi_csr_mtval_wmask    = {32{f_mtval_q[0]}};
      assign rvfi_csr_mtval_rdata    = f_mtval_q[1] ? d_mtval_q : 32'd0;
      assign rvfi_csr_mtval_wdata    = f_mtval_q[0] ? (irqt_q ? a_mtval_q : g_zicsr.zc_mtval) : 32'd0;
      assign rvfi_csr_mie_rmask      = {32{f_mie_q[1]}};
      assign rvfi_csr_mie_wmask      = {32{f_mie_q[0]}};
      assign rvfi_csr_mie_rdata      = f_mie_q[1] ? d_mie_q : 32'd0;
      assign rvfi_csr_mie_wdata      = f_mie_q[0] ? g_zicsr.zc_mie  : 32'd0;
      assign rvfi_csr_mip_rmask      = {32{f_mip_q[1]}};
      assign rvfi_csr_mip_wmask      = {32{f_mip_q[0]}};
      assign rvfi_csr_mip_rdata      = f_mip_q[1] ? d_mip_q : 32'd0;
      assign rvfi_csr_mip_wdata      = f_mip_q[0] ? g_zicsr.zc_mip  : 32'd0;
      assign rvfi_csr_mcycle_rmask   = {{32{f_mcycle_q[3]}}, {32{f_mcycle_q[2]}}};
      assign rvfi_csr_mcycle_wmask   = {{32{f_mcycle_q[1]}}, {32{f_mcycle_q[0]}}};
      assign rvfi_csr_mcycle_rdata   = d_mcycle_q & rvfi_csr_mcycle_rmask;
      assign rvfi_csr_mcycle_wdata   = g_zicsr.zc_mcycle  & rvfi_csr_mcycle_wmask;
      assign rvfi_csr_minstret_rmask = {{32{f_minstret_q[3]}}, {32{f_minstret_q[2]}}};
      assign rvfi_csr_minstret_wmask = {{32{f_minstret_q[1]}}, {32{f_minstret_q[0]}}};
      assign rvfi_csr_minstret_rdata = d_minstret_q & rvfi_csr_minstret_rmask;
      assign rvfi_csr_minstret_wdata = g_zicsr.zc_minstret  & rvfi_csr_minstret_wmask;
    end else begin : g_rvfi_no_zicsr
      assign rv_intr = 1'b0;
      assign rvfi_csr_mstatus_rmask  = 32'd0;  assign rvfi_csr_mstatus_wmask  = 32'd0;
      assign rvfi_csr_mstatus_rdata  = 32'd0;  assign rvfi_csr_mstatus_wdata  = 32'd0;
      assign rvfi_csr_mtvec_rmask    = 32'd0;  assign rvfi_csr_mtvec_wmask    = 32'd0;
      assign rvfi_csr_mtvec_rdata    = 32'd0;  assign rvfi_csr_mtvec_wdata    = 32'd0;
      assign rvfi_csr_mscratch_rmask = 32'd0;  assign rvfi_csr_mscratch_wmask = 32'd0;
      assign rvfi_csr_mscratch_rdata = 32'd0;  assign rvfi_csr_mscratch_wdata = 32'd0;
      assign rvfi_csr_mepc_rmask     = 32'd0;  assign rvfi_csr_mepc_wmask     = 32'd0;
      assign rvfi_csr_mepc_rdata     = 32'd0;  assign rvfi_csr_mepc_wdata     = 32'd0;
      assign rvfi_csr_mcause_rmask   = 32'd0;  assign rvfi_csr_mcause_wmask   = 32'd0;
      assign rvfi_csr_mcause_rdata   = 32'd0;  assign rvfi_csr_mcause_wdata   = 32'd0;
      assign rvfi_csr_mtval_rmask    = 32'd0;  assign rvfi_csr_mtval_wmask    = 32'd0;
      assign rvfi_csr_mtval_rdata    = 32'd0;  assign rvfi_csr_mtval_wdata    = 32'd0;
      assign rvfi_csr_mie_rmask      = 32'd0;  assign rvfi_csr_mie_wmask      = 32'd0;
      assign rvfi_csr_mie_rdata      = 32'd0;  assign rvfi_csr_mie_wdata      = 32'd0;
      assign rvfi_csr_mip_rmask      = 32'd0;  assign rvfi_csr_mip_wmask      = 32'd0;
      assign rvfi_csr_mip_rdata      = 32'd0;  assign rvfi_csr_mip_wdata      = 32'd0;
      assign rvfi_csr_mcycle_rmask   = 64'd0;  assign rvfi_csr_mcycle_wmask   = 64'd0;
      assign rvfi_csr_mcycle_rdata   = 64'd0;  assign rvfi_csr_mcycle_wdata   = 64'd0;
      assign rvfi_csr_minstret_rmask = 64'd0;  assign rvfi_csr_minstret_wmask = 64'd0;
      assign rvfi_csr_minstret_rdata = 64'd0;  assign rvfi_csr_minstret_wdata = 64'd0;
    end
  endgenerate
