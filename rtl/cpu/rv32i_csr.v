// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 WiSilicon. All rights reserved.
// rv32i_csr.v -- Zicsr CSR file (with the cycle/instret subset of Zicntr) and M-mode trap
// state of rv32i (RV32I_Zicsr_S).
// Instantiated by rv32i.v only when its parameter ZICSR != 0; with ZICSR = 0 this module is
// not elaborated and the core is the RV32I_S v1.0 core.
//
// Implemented CSRs (M-mode only; any other address is illegal):
//   0x300 mstatus   MIE[3], MPIE[7] writable; MPP[12:11] reads 2'b11; other bits 0
//   0x310 mstatush  reads 0, writes ignored
//   0x301 misa      MISA_VAL (RV32 I), writes ignored
//   0x304 mie       MSIE[3], MTIE[7], MEIE[11]
//   0x344 mip       MSIP[3], MTIP[7], MEIP[11] = irq_m_soft_i / irq_m_timer_i / irq_m_ext_i;
//                   writes ignored
//   0x305 mtvec     BASE[31:2] and MODE[0] (0 direct, 1 vectored); MODE[1] reads 0
//   0x340 mscratch  32 bits
//   0x341 mepc      [31:2]; [1:0] read 0
//   0x342 mcause    32 bits
//   0x343 mtval     32 bits
//   0x320 mcountinhibit  CY[0], IR[2]
//   0xB00/0xB80 mcycle(h), 0xB02/0xB82 minstret(h): 64-bit counters, writable
//   0xC00/0xC80 cycle(h), 0xC02/0xC82 instret(h): read-only aliases
//   0x323-0x33F mhpmevent3-31, 0xB03-0xB1F / 0xB83-0xB9F mhpmcounter3-31(h): read 0,
//                   writes ignored
//   0xF11-0xF15 mvendorid, marchid, mimpid, mhartid, mconfigptr: read 0
// Not implemented (illegal): time/timeh (Zicntr is implemented only as its cycle/instret
// subset), hpmcounterN, mcounteren, menvcfg, debug/trigger CSRs
// (dcsr/dpc live in rv32i.v and are reached only through the debug access port).
// A CSR instruction that writes (csrrw/csrrwi always; csrrs/c(i) with rs1/uimm != 0) an
// address with [11:10] = 2'b11 is illegal.
//
// Counters: mcycle counts every clock unless mcountinhibit.CY; minstret counts every
// retirement (retire_i) unless mcountinhibit.IR. A write to a counter half sets that half and
// suppresses the increment in that cycle.
//
// Traps: trap_i (synchronous exception, from rv32i) and irq_take_o (interrupt at a retirement
// boundary) set mepc/mcause/mtval, MPIE <= MIE, MIE <= 0. An interrupt is taken when
// irq_ok_i, the MIE bit and a pending enabled interrupt hold, all evaluated with the values
// AFTER the retiring instruction (so csrw mstatus/mie and mret take effect at once).
// Priority MEI > MSI > MTI. trap_pc_o = mtvec BASE, plus 4*cause for an interrupt in vectored
// mode.
//
// Coding rules: Verilog-2005, all flops reset, no initial, no X, every case has a default.
module rv32i_csr #(
  parameter [31:0] MISA_VAL = 32'h4000_0100,
  parameter integer C_EXT = 0
) (
  input  wire        clk,
  input  wire        rst_n,
  // instruction in EXEC
  input  wire [31:0] ir_i,
  input  wire [31:0] rs1_val_i,
  input  wire        ex_ret_i,       // the EXEC instruction retires this cycle
  input  wire        retire_i,       // any instruction retires this cycle (minstret)
  output wire        sys_legal_o,    // ir_i is a legal csr* / mret / wfi
  output wire        is_csr_o,       // ir_i is a csr* instruction (rd gets the old value)
  output wire        is_mret_o,
  output wire [31:0] csr_rdata_o,    // value of the CSR addressed by ir_i
  output wire [31:0] mepc_o,
  // synchronous trap (exclusive with ex_ret_i / retire_i)
  input  wire        trap_i,
  input  wire [3:0]  trap_code_i,
  input  wire [31:0] trap_epc_i,
  input  wire [31:0] trap_tval_i,
  // interrupts
  input  wire        irq_m_soft_i,
  input  wire        irq_m_timer_i,
  input  wire        irq_m_ext_i,
  input  wire        irq_ok_i,       // retirement boundary at which an interrupt may be taken
  input  wire [31:0] irq_epc_i,      // pc of the next instruction
  output wire        irq_take_o,
  output wire [31:0] trap_pc_o,      // handler address for trap_i / irq_take_o
  // debug access port (rv32i qualifies with DEBUG/HALT and read-only)
  input  wire [11:0] dbg_addr_i,
  input  wire        dbg_we_i,
  input  wire [31:0] dbg_wdata_i,
  output wire        dbg_ok_o,       // implemented CSR
  output wire        dbg_ro_o,       // read-only address
  output wire [31:0] dbg_rdata_o,
  // current values (RVFI)
  output wire [31:0] mstatus_o,
  output wire [31:0] mtvec_o,
  output wire [31:0] mscratch_o,
  output wire [31:0] mcause_o,
  output wire [31:0] mtval_o,
  output wire [31:0] mie_o,
  output wire [31:0] mip_o,
  output wire [63:0] mcycle_o,
  output wire [63:0] minstret_o,
  // values after the retiring instruction, before an interrupt entry at its retirement
  // (RVFI wdata of the CSRs that an interrupt entry overwrites)
  output wire [31:0] mstatus_a_o,
  output wire [31:0] mepc_a_o,
  output wire [31:0] mcause_a_o,
  output wire [31:0] mtval_a_o
);
  `include "rv32_defs.vh"


  // ---------------------------------------------------------------- addresses




















  // ---------------------------------------------------------------- state
  reg         st_mie_q, st_mpie_q;          // mstatus
  reg         msie_q, mtie_q, meie_q;       // mie
  reg  [31:2] mtvec_base_q;
  reg         mtvec_mode_q;                 // mtvec[0]
  reg  [31:0] mscratch_q;
  reg  [31:2] mepc_q;
  reg         mepc_bit1_q;
  reg  [31:0] mcause_q;
  reg  [31:0] mtval_q;
  reg         inh_cy_q, inh_ir_q;           // mcountinhibit
  reg  [63:0] mcycle_q, minstret_q;

  wire [31:0] mstatus_v = {19'd0, 2'b11, 3'd0, st_mpie_q, 3'd0, st_mie_q, 3'd0};
  wire [31:0] mie_v     = {20'd0, meie_q, 3'd0, mtie_q, 3'd0, msie_q, 3'd0};
  wire [31:0] mip_v     = {20'd0, irq_m_ext_i, 3'd0, irq_m_timer_i, 3'd0, irq_m_soft_i, 3'd0};
  wire [31:0] mtvec_v   = {mtvec_base_q, 1'b0, mtvec_mode_q};
  wire [31:0] mepc_v    = {mepc_q, (C_EXT != 0) && mepc_bit1_q, 1'b0};
  wire [31:0] mcinh_v   = {29'd0, inh_ir_q, 1'b0, inh_cy_q};

  // ---------------------------------------------------------------- address decode
  function csr_exists;
    input [11:0] a;
    begin
      case (a)
        A_MSTATUS, A_MISA, A_MIE, A_MTVEC, A_MSTATUSH, A_MCINH, A_MSCRATCH, A_MEPC, A_MCAUSE,
        A_MTVAL, A_MIP, A_MCYCLE, A_MINSTRET, A_MCYCLEH, A_MINSTRETH, A_CYCLE, A_INSTRET,
        A_CYCLEH, A_INSTRETH, 12'hF11, 12'hF12, 12'hF13, 12'hF14, 12'hF15:
          csr_exists = 1'b1;
        default:
          // mhpmevent3-31 (0x323-0x33f), mhpmcounter3-31 (0xb03-0xb1f), mhpmcounter3-31h
          // (0xb83-0xb9f)
          csr_exists = ((a[11:5] == 7'b0011001) || (a[11:5] == 7'b1011000) ||
                        (a[11:5] == 7'b1011100)) && (a[4:0] >= 5'd3);
      endcase
    end
  endfunction

  function [31:0] csr_read;
    input [11:0] a;
    begin
      case (a)
        A_MSTATUS:              csr_read = mstatus_v;
        A_MISA:                 csr_read = MISA_VAL;
        A_MIE:                  csr_read = mie_v;
        A_MTVEC:                csr_read = mtvec_v;
        A_MCINH:                csr_read = mcinh_v;
        A_MSCRATCH:             csr_read = mscratch_q;
        A_MEPC:                 csr_read = mepc_v;
        A_MCAUSE:               csr_read = mcause_q;
        A_MTVAL:                csr_read = mtval_q;
        A_MIP:                  csr_read = mip_v;
        A_MCYCLE,   A_CYCLE:    csr_read = mcycle_q[31:0];
        A_MCYCLEH,  A_CYCLEH:   csr_read = mcycle_q[63:32];
        A_MINSTRET, A_INSTRET:  csr_read = minstret_q[31:0];
        A_MINSTRETH, A_INSTRETH: csr_read = minstret_q[63:32];
        default:                csr_read = 32'd0;    // mstatush, hpm*, id registers, unimplemented
      endcase
    end
  endfunction

  // ---------------------------------------------------------------- instruction decode
  wire [11:0] i_addr  = ir_i[31:20];
  wire [2:0]  i_f3    = ir_i[14:12];
  wire [4:0]  i_rs1f  = ir_i[19:15];          // rs1 or uimm
  wire        i_sys   = (ir_i[6:0] == 7'b1110011);
  wire        i_csr   = i_sys && (i_f3[1:0] != 2'b00);
  wire        i_wr    = (i_f3[1:0] == 2'b01) || (i_rs1f != 5'd0);
  wire        i_mret  = (ir_i == 32'h3020_0073);
  wire        i_wfi   = (ir_i == 32'h1050_0073);
  wire [31:0] i_old   = csr_read(i_addr);
  wire [31:0] i_src   = i_f3[2] ? {27'd0, i_rs1f} : rs1_val_i;
  reg  [31:0] i_new;
  always @(*) begin
    case (i_f3[1:0])
      2'b01:   i_new = i_src;               // csrrw(i)
      2'b10:   i_new = i_old | i_src;       // csrrs(i)
      default: i_new = i_old & ~i_src;      // csrrc(i) (2'b00 is not a CSR instruction)
    endcase
  end

  assign sys_legal_o = (i_csr && csr_exists(i_addr) && !(i_wr && (i_addr[11:10] == 2'b11))) ||
                       i_mret || i_wfi;
  assign is_csr_o    = i_csr;
  assign is_mret_o   = i_mret;
  assign csr_rdata_o = i_old;

  // ---------------------------------------------------------------- write port
  // Instruction writes happen in EXEC, debug writes only in DEBUG: never in the same cycle.
  wire        i_we  = ex_ret_i && i_csr && i_wr;
  wire        we    = i_we || dbg_we_i;
  wire [11:0] waddr = dbg_we_i ? dbg_addr_i  : i_addr;
  wire [31:0] wdata = dbg_we_i ? dbg_wdata_i : i_new;
  wire        mret  = ex_ret_i && i_mret;

  wire w_mstatus  = we && (waddr == A_MSTATUS);
  wire w_mie      = we && (waddr == A_MIE);
  wire w_mtvec    = we && (waddr == A_MTVEC);
  wire w_mcinh    = we && (waddr == A_MCINH);
  wire w_mscratch = we && (waddr == A_MSCRATCH);
  wire w_mepc     = we && (waddr == A_MEPC);
  wire w_mcause   = we && (waddr == A_MCAUSE);
  wire w_mtval    = we && (waddr == A_MTVAL);
  wire w_mcycle   = we && (waddr == A_MCYCLE);
  wire w_mcycleh  = we && (waddr == A_MCYCLEH);
  wire w_minstret = we && (waddr == A_MINSTRET);
  wire w_minstreth= we && (waddr == A_MINSTRETH);

  // values after the instruction (or debug write) of this cycle, before trap entry
  wire        st_mie_a  = w_mstatus ? wdata[3] : (mret ? st_mpie_q : st_mie_q);
  wire        st_mpie_a = w_mstatus ? wdata[7] : (mret ? 1'b1      : st_mpie_q);
  wire        msie_a    = w_mie ? wdata[3]  : msie_q;
  wire        mtie_a    = w_mie ? wdata[7]  : mtie_q;
  wire        meie_a    = w_mie ? wdata[11] : meie_q;
  wire [31:2] mtvec_base_a = w_mtvec ? wdata[31:2] : mtvec_base_q;
  wire        mtvec_mode_a = w_mtvec ? wdata[0]    : mtvec_mode_q;

  // ---------------------------------------------------------------- interrupts
  wire       p_mei = irq_m_ext_i   && meie_a;
  wire       p_msi = irq_m_soft_i  && msie_a;
  wire       p_mti = irq_m_timer_i && mtie_a;
  wire       irq_take = irq_ok_i && st_mie_a && (p_mei || p_msi || p_mti);
  wire [3:0] irq_code = p_mei ? 4'd11 : (p_msi ? 4'd3 : 4'd7);
  assign irq_take_o = irq_take;

  wire [31:0] tvec_base = {mtvec_base_a, 2'b00};
  assign trap_pc_o = (!trap_i && mtvec_mode_a) ? (tvec_base + {26'd0, irq_code, 2'b00}) : tvec_base;

  // ---------------------------------------------------------------- flops
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      st_mie_q     <= 1'b0;
      st_mpie_q    <= 1'b0;
      msie_q       <= 1'b0;
      mtie_q       <= 1'b0;
      meie_q       <= 1'b0;
      mtvec_base_q <= 30'd0;
      mtvec_mode_q <= 1'b0;
      mscratch_q   <= 32'd0;
      mepc_q       <= 30'd0;
      mepc_bit1_q  <= 1'b0;
      mcause_q     <= 32'd0;
      mtval_q      <= 32'd0;
      inh_cy_q     <= 1'b0;
      inh_ir_q     <= 1'b0;
      mcycle_q     <= 64'd0;
      minstret_q   <= 64'd0;
    end else begin
      msie_q       <= msie_a;
      mtie_q       <= mtie_a;
      meie_q       <= meie_a;
      mtvec_base_q <= mtvec_base_a;
      mtvec_mode_q <= mtvec_mode_a;
      if (w_mscratch)
        mscratch_q <= wdata;
      if (w_mcinh) begin
        inh_cy_q <= wdata[0];
        inh_ir_q <= wdata[2];
      end

      if (trap_i) begin
        mepc_q    <= trap_epc_i[31:2];
        mepc_bit1_q <= (C_EXT != 0) && trap_epc_i[1];
        mcause_q  <= {28'd0, trap_code_i};
        mtval_q   <= trap_tval_i;
        st_mpie_q <= st_mie_q;
        st_mie_q  <= 1'b0;
      end else if (irq_take) begin
        mepc_q    <= irq_epc_i[31:2];
        mepc_bit1_q <= (C_EXT != 0) && irq_epc_i[1];
        mcause_q  <= {1'b1, 27'd0, irq_code};
        mtval_q   <= 32'd0;
        st_mpie_q <= st_mie_a;
        st_mie_q  <= 1'b0;
      end else begin
        st_mie_q  <= st_mie_a;
        st_mpie_q <= st_mpie_a;
        if (w_mepc) begin
          mepc_q <= wdata[31:2];
          mepc_bit1_q <= (C_EXT != 0) && wdata[1];
        end
        if (w_mcause)
          mcause_q <= wdata;
        if (w_mtval)
          mtval_q <= wdata;
      end

      if (w_mcycle)
        mcycle_q <= {mcycle_q[63:32], wdata};
      else if (w_mcycleh)
        mcycle_q <= {wdata, mcycle_q[31:0]};
      else if (!inh_cy_q)
        mcycle_q <= mcycle_q + 64'd1;

      if (w_minstret)
        minstret_q <= {minstret_q[63:32], wdata};
      else if (w_minstreth)
        minstret_q <= {wdata, minstret_q[31:0]};
      else if (retire_i && !inh_ir_q)
        minstret_q <= minstret_q + 64'd1;
    end
  end

  // ---------------------------------------------------------------- outputs
  assign mepc_o      = mepc_v;
  assign dbg_ok_o    = csr_exists(dbg_addr_i);
  assign dbg_ro_o    = (dbg_addr_i[11:10] == 2'b11);
  assign dbg_rdata_o = csr_read(dbg_addr_i);
  assign mstatus_o   = mstatus_v;
  assign mtvec_o     = mtvec_v;
  assign mscratch_o  = mscratch_q;
  assign mcause_o    = mcause_q;
  assign mtval_o     = mtval_q;
  assign mie_o       = mie_v;
  assign mip_o       = mip_v;
  assign mcycle_o    = mcycle_q;
  assign minstret_o  = minstret_q;
  assign mstatus_a_o = {19'd0, 2'b11, 3'd0, st_mpie_a, 3'd0, st_mie_a, 3'd0};
  assign mepc_a_o    = w_mepc   ? {wdata[31:2], ((C_EXT != 0) && wdata[1]), 1'b0} : mepc_v;
  assign mcause_a_o  = w_mcause ? wdata : mcause_q;
  assign mtval_a_o   = w_mtval  ? wdata : mtval_q;

  // mepc keeps [31:2] only (IALIGN = 32)
  wire unused_ok = &{1'b0, trap_epc_i[1:0], irq_epc_i[1:0]};

endmodule
