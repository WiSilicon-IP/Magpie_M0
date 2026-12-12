// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 WiSilicon. All rights reserved.
// rv32i.v -- RV32I_S / RV32I_Zicsr_S / RV32IMC_S core (parameters ZICSR, M_EXT, C_EXT):
// single-issue multi-cycle (no pipeline),
// native AXI-Lite master ports (I: read-only, D: read/write), minimal debug
// interface, optional RVFI (`ifdef RV32_RVFI, NRET=1).
// RVFI lives in two headers next to this file, read only when RV32_RVFI is
// defined: rvfi_ports.svh (port list) and rvfi.svh (retirement record logic,
// included in the module body). They use no macros of their own.
//
// Control FSM (one instruction at a time):
//   BOOT -> FETCH_AR -> FETCH_R -> EXEC -> [MEM_RD | MEM_WR] -> FETCH_AR
//   plus DEBUG (debug mode) and HALT.
// Retirement (rd write, pc update, RVFI event, debug boundary check) happens in the
// last cycle of the instruction: the EXEC cycle for ALU/branch/jump/fence, the R
// response cycle for loads, the B response cycle for stores. There is no separate
// RETIRE state. Zero-wait cycle counts (slave gives arready with arvalid and the
// response one cycle after the address handshake): ALU/branch/jump/fence 3,
// (FETCH_EARLY = 1: the next fetch AR is issued in the retirement cycle, one cycle less each,
// except after JALR, SYSTEM instructions, traps and interrupts, and (FETCH_EARLY = 1) branches;
// a compressed instruction held in the residual buffer goes straight to EXEC, 1 cycle;
// i_arvalid / i_araddr are then combinational from the retirement logic)
// load 5, store 5; M_EXT: MUL* +3 (EXEC 4 cycles), DIV/REM +33 (EXEC 34 cycles).
// (The dv/tb SRAM model adds one cycle per fetch: ALU 4, MUL 7, DIV 37 there.) These figures assume the default CPU parameters.
// LSU_EARLY starts legal data transfers in EXEC. ROM_FAST is valid only
// for an immutable first 64 KiB. SoC overrides are in magpie_m0_top.v.
//
// Halt causes (halt_cause_o): 1 illegal, 2 ECALL, 3 EBREAK (dcsr.ebreakm=0),
// 4 instruction-address misaligned, 5 load misaligned, 6 store misaligned,
// 7 bus error (RRESP/BRESP != OKAY). A halting instruction changes no
// architectural state (cause 7 on a store: the slave decides whether it wrote).
// halt_o = 1 while in HALT. Without debug, HALT is left only by reset. A debug halt
// request moves HALT -> DEBUG (dpc = pc of the halting instruction, dcsr.cause =
// haltreq); halt_cause_o keeps its value through that DEBUG and is cleared to 0 on
// resume.
//
// Debug:
//  * dm_halt_req_i is latched as pending until the core enters DEBUG, so a one-cycle
//    pulse is never lost. Taken at instruction boundaries, in BOOT and in HALT.
//  * dm_resume_req_i is rising-edge detected: one resume per 0->1 transition, however
//    long it is held. A resume edge while dm_halt_req_i is high is ignored (debug
//    spec: resumereq is ignored while haltreq is set).
//  * Resume uses the dpc value written in the same cycle if a dpc write coincides.
//  * dm_acc_* is combinational: dm_acc_rdata_o / dm_acc_err_o are valid in the
//    same cycle as dm_acc_en_i; writes take effect at the clock edge. Reads are
//    accepted in DEBUG and HALT; writes only in DEBUG. regno 0x1000-0x101f x0-x31,
//    0x7b0 dcsr, 0x7b1 dpc, 0x301 misa (read-only; writes ignored without error).
//    In HALT, dpc reads the pc of the halting instruction.
//  * dm_hart_halted_o = DEBUG or HALT; debug_mode_o = DEBUG only.
//
// AXI-Lite: i_arprot = 3'b101 (privileged, instruction), d_arprot = d_awprot = 3'b001
// (privileged, data). Addresses are byte addresses; D writes use d_wstrb byte lanes.
//
// ZICSR (parameter, default 0):
//  * ZICSR = 0: RV32I_S. Everything above holds; irq_m_*_i are ignored (no logic reads them)
//    and rv32i_csr.v is not elaborated. The design is the RV32I_S v1.0 core
//    (dv/equiv/run_equiv_zicsr.sh proves it).
//  * ZICSR = 1: RV32I_Zicsr_S. Adds Zicsr (csrrw/s/c[i]), the cycle/instret[h] subset of
//    Zicntr (no time/timeh), mret,
//    wfi (executed as a NOP) and M-mode traps; the CSR file is rv32i_csr.v (u_csr in
//    g_zicsr). Every exception traps to mtvec instead of halting: instruction / load / store
//    access fault (mcause 1/5/7, mtval = address) for a bus error, illegal instruction (2,
//    mtval = instruction), ecall (11, mtval 0), ebreak with dcsr.ebreakm = 0 (3, mtval = pc),
//    instruction / load / store address misaligned (0/4/6, mtval = address); mepc = pc of the
//    instruction. HALT is never entered: halt_o stays 0 and halt_cause_o 0.
//    Interrupts irq_m_soft_i / irq_m_timer_i / irq_m_ext_i (level) are sampled when an
//    instruction retires (MEI > MSI > MTI, mie and mstatus.MIE as updated by that
//    instruction); the interrupt is taken instead of fetching the next instruction
//    (mepc = its pc). No interrupt is taken while a halt request is pending or dcsr.step = 1.
//    A trap or interrupt entry is an instruction boundary for debug: a halt request or
//    dcsr.step enters DEBUG with dpc = handler address.
//    dm_acc_* also reaches every implemented CSR at regno 0x0000-0x0fff (reads in
//    DEBUG/HALT, writes in DEBUG; a write to a read-only CSR errors).
//
// M_EXT (parameter, default 0; needs ZICSR = 1): MUL/MULH/MULHSU/MULHU/DIV/DIVU/REM/REMU in
//  rv32i_muldiv.v (g_muldiv). The instruction stays in EXEC until md_done (MUL_CYCLES for
//  multiply, up to XLEN+2 for divide with DIV_EARLY); ex_ret waits for md_done, so interrupts and debug
//  halt are taken only after it retires. No exceptions (divide by 0 / overflow per the M spec).
// C_EXT (parameter, default 0; needs ZICSR = 1): Zca (rv32i_cdec.v expands a 16-bit parcel in
//  FETCH_R; an illegal parcel expands to 0 and traps with mtval = the parcel). Fetches are word
//  aligned. A 16-bit residual buffer (cbuf_q/cbuf_v_q/cbuf_addr_q) keeps the upper half of the
//  last fetched word: a compressed instruction found there issues no AXI read (FETCH_AR -> EXEC),
//  a cross-word 32-bit instruction takes its low half from it and fetches one word. Without a
//  buffer hit a cross-word instruction fetches two words (fetch_hi_q, same FSM states). The
//  buffer is invalidated on every non-sequential pc (taken branch, jal/jalr, mret, trap,
//  interrupt, debug entry/resume) and on stores outside immutable ROM code. Other masters
//  writing instruction memory are not observed (FENCE.I stays illegal, D4). mepc/dpc keep bit 1;
//  the instruction-address-misaligned trap is removed. Fetch fault on the second word of a
//  cross-word instruction: mcause 1, mtval = pc+2. misa = 0x4000_0100 | M<<12 | C<<2.
//  ZICSR = 0 with M_EXT, C_EXT, or MISALIGN is unsupported: elaboration fails (rv32i_unsupported_config).
//
// Coding rules: Verilog-2005, reset control and valid bits, no initial, no X, every case has a
// default, no latches, single clock, only `ifdef RV32_RVFI (and RV32_ALTOPS in rv32i_muldiv.v,
// formal builds only).

module rv32i #(
  parameter [31:0]  RESET_PC = 32'h8000_0000,
  parameter integer ZICSR    = 0,              // 1: RV32I_Zicsr_S (see above)
  parameter integer M_EXT    = 0,
  parameter integer C_EXT    = 0,
  parameter integer MISALIGN = 0,
  parameter integer FAST_IRQ = 0,
  parameter integer RNMI = 0,
  parameter [31:0] RNMI_VEC = 32'h8000_0100,
  parameter [31:0] RNMI_EXC_VEC = 32'h8000_0180,
  parameter integer DEBUG_STD = 0,
  parameter integer FETCH_EARLY = 0,             // 1: 下一道指令的取指 AR 併入 retire 當拍（見 rv32_ifu.v）；2: 分支也提前
  parameter integer LSU_EARLY = 0,
  parameter integer MUL_CYCLES = 4,
  parameter integer DIV_EARLY = 0,
  parameter integer ROM_FAST = 0,
  parameter integer IBUF = 0,
  parameter integer IBUF_ENTRIES = 8
) (
  input  wire        clk,
  input  wire        rst_n,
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
  // machine interrupts, level (ZICSR = 1; ignored when ZICSR = 0, tie to 0 when unused)
  // These inputs are unused when ZICSR = 0.
  /* verilator lint_off UNUSEDSIGNAL */
  input  wire        irq_m_soft_i,
  input  wire        irq_m_timer_i,
  input  wire        irq_m_ext_i,
  /* verilator lint_on UNUSEDSIGNAL */
  output wire        halt_o,
  output wire [2:0]  halt_cause_o
`ifdef RV32_RVFI
`include "rvfi_ports.svh"
`endif
  , input wire [14:0] irq_fast_i,
    input wire        irq_nm_i
);
  `include "rv32_defs.vh"


  generate
    if ((ZICSR == 0) && ((M_EXT != 0) || (C_EXT != 0) || (MISALIGN != 0) ||
                         (FAST_IRQ != 0) || (RNMI != 0) || (DEBUG_STD != 0))) begin : g_unsupported_config
      rv32i_unsupported_config unsupported ();
    end
  endgenerate

  // ---------------------------------------------------------------- constants
  // 8 states in 3 bits: every encoding is a legal state.
















  localparam [31:0] MISA_VAL = 32'h4000_0100 | (M_EXT << 12) | (C_EXT << 2);

  // ---------------------------------------------------------------- state
  reg  [2:0]  state_q;
  reg  [31:0] pc_q;
  reg  [31:0] ir_q;        // instruction register
  reg  [31:0] maddr_q;     // D-port byte address
  reg  [31:0] mwdata_q;    // D-port write data (lane-shifted)
  reg  [3:0]  mwstrb_q;    // D-port write strobes
  reg         ar_done_q;   // D AR accepted (MEM_RD)
  reg         aw_done_q;   // D AW accepted (MEM_WR)
  reg         w_done_q;    // D W accepted (MEM_WR)
  reg  [2:0]  halt_cause_q;

  wire ir_c_q;
  wire [15:0] ir_raw16_q;
  wire fetch_hi_q;
  wire [15:0] fetch_low;
  wire cbuf_hit;
  wire [15:0] c_parcel;
  wire [31:0] c_expanded;
  wire zc_flush;
  wire early_ar;
  wire early_cexec;
  // FETCH_EARLY：下一個 pc 在 retire 當拍就確定是 pc_plus4（early_seq）或 pc_imm（early_tgt）。
  // irq_maybe 是「本拍可能接受中斷」的保守判斷（只看輸入與 mie flop）；SYSTEM 指令
  // （csr*、mret、mnret、wfi、ecall、ebreak）一律不提前，所以 mie 在本拍不會被改寫。
  wire irq_maybe;
  wire early_seq, early_tgt;

  // ---------------------------------------------------------------- register file
  // 31 x 32 flops, reset to 0; x0 hard-wired to 0. 2 combinational reads, 1 write.
  wire        rf_we;
  wire [4:0]  rf_waddr;
  wire [31:0] rf_wdata;
  wire [4:0] rs1, rs2;
  wire [31:0] rs1_val, rs2_val, dbg_rf_val;
  rv32_rfu u_rfu (.clk(clk), .rst_n(rst_n), .rf_we(rf_we), .rf_waddr(rf_waddr),
    .rf_wdata(rf_wdata), .rs1(rs1), .rs2(rs2), .dbg_addr(dm_acc_regno_i[4:0]),
    .rs1_val(rs1_val), .rs2_val(rs2_val), .dbg_val(dbg_rf_val));

  wire [6:0] opc;
  wire [4:0] rd;
  wire [2:0] f3;
  wire [6:0] f7;
  wire [31:0] imm_i;
  wire [31:0] imm_s;
  wire [31:0] imm_b;
  wire [31:0] imm_u;
  wire [31:0] imm_j;
  wire is_lui;
  wire is_auipc;
  wire is_jal;
  wire is_jalr;
  wire is_branch;
  wire is_load;
  wire is_store;
  wire is_opimm;
  wire is_op;
  wire is_ecall;
  wire is_ebreak;
  wire legal_base;
  rv32_idu #(.M_EXT(M_EXT)) u_idu (.ir_q(ir_q), .opc(opc), .rd(rd), .f3(f3), .rs1(rs1), .rs2(rs2), .f7(f7), .imm_i(imm_i), .imm_s(imm_s), .imm_b(imm_b), .imm_u(imm_u), .imm_j(imm_j), .is_lui(is_lui), .is_auipc(is_auipc), .is_jal(is_jal), .is_jalr(is_jalr), .is_branch(is_branch), .is_load(is_load), .is_store(is_store), .is_opimm(is_opimm), .is_op(is_op), .is_ecall(is_ecall), .is_ebreak(is_ebreak), .legal_base(legal_base));

  wire legal;
  // ---------------------------------------------------------------- execute
  // rs1/rs2 are read from the register file; it is not written between EXEC and the
  // end of the instruction, so these values stay valid through MEM_RD / MEM_WR.
  wire is_m_op;
  wire md_done;
  wire [31:0] md_result;
  wire unused_optional_signals = &{1'b0, ir_raw16_q, c_parcel, md_result, zc_flush};
  generate
    if (M_EXT != 0) begin : g_muldiv
      wire md_busy;
      assign is_m_op = is_op && (f7 == 7'b0000001);
      rv32i_muldiv #(.XLEN(32), .MUL_CYCLES(MUL_CYCLES), .DIV_EARLY(DIV_EARLY)) u_md (
        .clk(clk), .rst_n(rst_n),
        .req_i((state_q == S_EXEC) && is_m_op && legal),
        .op_i(f3), .a_i(rs1_val), .b_i(rs2_val),
        .done_o(md_done), .busy_o(md_busy), .result_o(md_result));
      wire unused_md_busy = &{1'b0, md_busy};
    end else begin : g_no_muldiv
      assign is_m_op = 1'b0;
      assign md_done = 1'b1;
      assign md_result = 32'd0;
    end
  endgenerate

  wire [31:0] alu_res;
  wire br_take;
  wire [31:0] pc_plus4;
  wire [31:0] pc_imm;
  wire [31:0] next_pc_base;
  rv32_alu u_alu (.rs1_val(rs1_val), .rs2_val(rs2_val), .imm_i(imm_i), .imm_j(imm_j), .imm_b(imm_b), .imm_u(imm_u), .pc_q(pc_q), .f3(f3), .f7(f7), .is_op(is_op), .is_jal(is_jal), .is_jalr(is_jalr), .is_branch(is_branch), .ir_c_q(ir_c_q), .alu_res(alu_res), .br_take(br_take), .pc_plus4(pc_plus4), .pc_imm(pc_imm), .next_pc_base(next_pc_base));

  wire [31:0] next_pc;
  wire        ctl_xfer   = is_jal || is_jalr || (is_branch && br_take);
  wire        mis_insn   = (C_EXT == 0) && ctl_xfer && next_pc[1];

  // writeback value for non-load instructions
  reg [31:0] ex_wb_val_base;
  always @(*) begin
    if (is_lui)
      ex_wb_val_base = imm_u;
    else if (is_auipc)
      ex_wb_val_base = pc_imm;    // AUIPC：rv32_alu 的 pc+offset 加法器
    else if (is_jal || is_jalr)
      ex_wb_val_base = pc_plus4;
    else
      ex_wb_val_base = alu_res;
  end
  wire [31:0] ex_wb_val;
  wire wb_en_base = (rd != 5'd0) &&
               (is_lui || is_auipc || is_jal || is_jalr || is_opimm || is_op || is_load);
  wire wb_en;

  wire [31:0] ld_addr;
  wire [31:0] st_addr;
  wire mis_ld;
  wire mis_st;
  wire [3:0] st_strb;
  wire [31:0] st_data;
  wire [31:0] ld_val;
  wire [31:0] ld_raw;
  wire second_q;
  wire [31:0] first_data_q;
  wire cross_word;
  wire [31:0] second_st_data;
  wire [3:0] second_st_strb;
  rv32_lsu #(.MISALIGN(MISALIGN)) u_lsu (
    .rs1_val(rs1_val), .rs2_val(rs2_val), .imm_i(imm_i), .imm_s(imm_s), .f3(f3),
    .d_rdata(d_rdata), .maddr_q(maddr_q), .second_q(second_q), .first_data_q(first_data_q),
    .ld_raw(ld_raw), .cross_word(cross_word),
    .second_st_data(second_st_data), .second_st_strb(second_st_strb),
    .ld_addr(ld_addr), .st_addr(st_addr), .mis_ld(mis_ld), .mis_st(mis_st),
    .st_strb(st_strb), .st_data(st_data), .ld_val(ld_val)
  );
  wire unused_ld_raw = &{1'b0, ld_raw};

  wire dcsr_ebreakm_q;
  // ---------------------------------------------------------------- retire / trap events
  wire ebreak_dbg = (state_q == S_EXEC) && is_ebreak && dcsr_ebreakm_q;
  wire ex_trap    = (state_q == S_EXEC) &&
                    (!legal || is_ecall || (is_ebreak && !dcsr_ebreakm_q) || mis_insn ||
                     (is_load && mis_ld) || (is_store && mis_st));
  wire ex_ret     = (state_q == S_EXEC) && !ex_trap && !ebreak_dbg && !is_load && !is_store &&
                    (!is_m_op || md_done);
  wire rd_rsp     = (state_q == S_MEM_RD) && ar_done_q && d_rvalid;
  wire wr_rsp     = (state_q == S_MEM_WR) && aw_done_q && w_done_q && d_bvalid;
  wire more_mem   = cross_word && !second_q;
  wire rd_ok      = rd_rsp && (d_rresp == 2'b00);
  wire wr_ok      = wr_rsp && (d_bresp == 2'b00);
  wire ld_ret     = rd_ok && !more_mem;
  wire st_ret     = wr_ok && !more_mem;

  generate
    if (MISALIGN != 0) begin : g_misalign
      reg second;
      reg [31:0] first_data;
      assign second_q = second;
      assign first_data_q = first_data;
      always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
          second <= 1'b0;
          first_data <= 32'd0;
        end else if (state_q == S_EXEC) begin
          second <= 1'b0;
        end else if (more_mem && (rd_ok || wr_ok)) begin
          second <= 1'b1;
          if (rd_ok)
            first_data <= d_rdata;
        end
      end
    end else begin : g_aligned
      assign second_q = 1'b0;
      assign first_data_q = 32'd0;
    end
  endgenerate
  wire retire_ev  = ex_ret || ld_ret || st_ret;
  wire [31:0] ret_wdata = (state_q == S_MEM_RD) ? ld_val : ex_wb_val;
  wire core_we    = retire_ev && wb_en;

  reg [2:0] ex_cause;
  always @(*) begin
    if (!legal)
      ex_cause = HC_ILLEGAL;
    else if (is_ecall)
      ex_cause = HC_ECALL;
    else if (is_ebreak)
      ex_cause = HC_EBREAK;
    else if (mis_insn)
      ex_cause = HC_MIS_INSN;
    else if (is_load)
      ex_cause = HC_MIS_LD;
    else
      ex_cause = HC_MIS_ST;
  end

  // ---------------------------------------------------------------- debug access port
  wire in_debug;
  wire in_halt;
  wire acc_gpr;
  wire acc_dcsr;
  wire acc_dpc;
  wire acc_misa;
  wire acc_reg_base;
  wire acc_rd_ok;
  wire unused_split = &{1'b0, irq_fast_i, irq_nm_i, opc, acc_dcsr, acc_dpc, acc_misa, acc_rd_ok};
  wire acc_wr;
  wire halt_now;
  wire resume_go;
  wire dcsr_step_q;
  wire [31:0] acc_rdata_base;
  wire [31:1] resume_dpc;
  wire acc_reg, acc_wr_ok;
  wire [31:0] acc_rdata;
  wire bnd_ev;
  wire [31:0] bnd_pc;
  assign dm_acc_rdata_o = acc_rdata;
  rv32_dbg #(.RESET_PC(RESET_PC), .C_EXT(C_EXT), .MISA_VAL(MISA_VAL), .DEBUG_STD(DEBUG_STD)) u_dbg (.clk(clk), .rst_n(rst_n), .rnmi_pending_i((RNMI != 0) && irq_nm_i), .dm_halt_req_i(dm_halt_req_i), .dm_resume_req_i(dm_resume_req_i), .dm_acc_en_i(dm_acc_en_i), .dm_acc_write_i(dm_acc_write_i), .acc_reg(acc_reg), .acc_wr_ok(acc_wr_ok), .bnd_ev(bnd_ev), .ebreak_dbg(ebreak_dbg), .ex_trap(ex_trap), .rd_rsp(rd_rsp), .wr_rsp(wr_rsp), .i_rvalid(i_rvalid), .state_q(state_q), .dm_acc_regno_i(dm_acc_regno_i), .dm_acc_wdata_i(dm_acc_wdata_i), .pc_q(pc_q), .bnd_pc(bnd_pc), .dbg_rf_val(dbg_rf_val), .i_rresp(i_rresp), .d_rresp(d_rresp), .d_bresp(d_bresp), .in_debug(in_debug), .in_halt(in_halt), .acc_gpr(acc_gpr), .acc_dcsr(acc_dcsr), .acc_dpc(acc_dpc), .acc_misa(acc_misa), .acc_reg_base(acc_reg_base), .acc_rd_ok(acc_rd_ok), .acc_wr(acc_wr), .halt_now(halt_now), .resume_go(resume_go), .dcsr_ebreakm_q(dcsr_ebreakm_q), .dcsr_step_q(dcsr_step_q), .acc_rdata_base(acc_rdata_base), .resume_dpc(resume_dpc), .dm_acc_err_o(dm_acc_err_o), .dm_hart_halted_o(dm_hart_halted_o), .debug_mode_o(debug_mode_o));

  wire sync_preempted; // RNMI wins over a simultaneous synchronous exception.
  wire unused_sync_preempted = &{1'b0, sync_preempted};
  // ---------------------------------------------------------------- ZICSR = 1: CSRs, traps
  generate
    if (ZICSR != 0) begin : g_zicsr
      // ZICSR = 1 signals, driven by g_zicsr below; constant 0 when ZICSR = 0
      wire        zc_sys_legal;   // ir_q is a legal csr* / mret / wfi
      wire        zc_is_csr;      // ir_q is a csr* instruction: rd gets zc_csr_rdata
      wire        zc_is_mret, zc_is_mnret;
      wire [31:0] zc_mnepc;
      wire [31:0] zc_csr_rdata;
      wire [31:0] zc_mepc;
      wire        zc_trap_ev;     // trap or interrupt entry this cycle
      wire [31:0] zc_trap_pc;     // its handler address
      wire        zc_dbg_ok;      // dm_acc_regno_i[11:0] is an implemented CSR
      wire        zc_dbg_ro;      // ... with a read-only address
      wire [31:0] zc_dbg_rdata;

      // RVFI view of the CSR file (read only by rvfi.svh)
      wire [31:0] zc_mstatus, zc_mtvec, zc_mscratch, zc_mcause, zc_mtval, zc_mie, zc_mip;
      wire [63:0] zc_mcycle, zc_minstret;
      wire [31:0] zc_mstatus_a, zc_mepc_a, zc_mcause_a, zc_mtval_a;  // before irq entry
      wire        zc_irq_take;    // interrupt taken at this retirement
      wire        zc_sync_trap;   // synchronous exception this cycle
      wire acc_csr = (dm_acc_regno_i[15:12] == 4'd0) && zc_dbg_ok && !acc_misa;
      assign legal = legal_base || is_m_op || ((ir_q[1:0] == 2'b11) && zc_sys_legal);
      assign next_pc = zc_is_mret ? zc_mepc : (zc_is_mnret ? zc_mnepc : next_pc_base);
      assign ex_wb_val = zc_is_csr ? zc_csr_rdata : (is_m_op ? md_result : ex_wb_val_base);
      assign wb_en = wb_en_base || ((rd != 5'd0) && zc_is_csr);
      assign acc_reg = acc_reg_base || acc_csr;
      assign acc_wr_ok = in_debug && acc_reg && !(acc_csr && zc_dbg_ro);
      assign acc_rdata = (acc_rd_ok && acc_csr) ? zc_dbg_rdata : acc_rdata_base;
      assign bnd_ev = retire_ev || zc_trap_ev;
      assign bnd_pc = zc_trap_ev ? zc_trap_pc : next_pc;
      assign halt_cause_o = 3'd0;
      wire unused_halt_cause = &{1'b0, halt_cause_q};
      wire [3:0] zt_code;
      wire [31:0] zt_tval;
      rv32_trap u_trap (.state_q(state_q), .i_rvalid(i_rvalid), .i_rresp(i_rresp), .rd_rsp(rd_rsp), .d_rresp(d_rresp), .wr_rsp(wr_rsp), .d_bresp(d_bresp), .fetch_hi_q(fetch_hi_q), .legal(legal), .ir_c_q(ir_c_q), .is_ecall(is_ecall), .is_ebreak(is_ebreak), .mis_insn(mis_insn), .is_load(is_load), .ex_trap(ex_trap), .pc_q(pc_q), .maddr_q(maddr_q), .ir_q(ir_q), .next_pc(next_pc), .ld_addr(ld_addr), .st_addr(st_addr), .ir_raw16_q(ir_raw16_q), .zt_code(zt_code), .zt_tval(zt_tval), .zc_sync_trap(zc_sync_trap));

      rv32i_csr #(.MISA_VAL(MISA_VAL), .C_EXT(C_EXT),
                 .FAST_IRQ(FAST_IRQ), .RNMI(RNMI), .RNMI_VEC(RNMI_VEC),
            .RNMI_EXC_VEC(RNMI_EXC_VEC), .DEBUG_STD(DEBUG_STD)) u_csr (
        .clk(clk), .rst_n(rst_n),
        .ir_i(ir_q), .rs1_val_i(rs1_val), .ex_ret_i(ex_ret), .retire_i(retire_ev),
        .sys_legal_o(zc_sys_legal), .is_csr_o(zc_is_csr), .is_mret_o(zc_is_mret),
        .is_mnret_o(zc_is_mnret), .mnepc_o(zc_mnepc),
        .csr_rdata_o(zc_csr_rdata), .mepc_o(zc_mepc),
        .trap_i(zc_sync_trap), .trap_code_i(zt_code), .trap_epc_i(pc_q), .trap_tval_i(zt_tval),
        .irq_m_soft_i(irq_m_soft_i), .irq_m_timer_i(irq_m_timer_i), .irq_m_ext_i(irq_m_ext_i),
        .irq_ok_i(retire_ev && !halt_now && !dcsr_step_q), .irq_epc_i(next_pc),
        .irq_fast_i(irq_fast_i), .irq_nm_i(irq_nm_i), .in_debug_i(in_debug),
        .rnmi_sync_ok_i(!halt_now && !dcsr_step_q),
        .irq_take_o(zc_irq_take), .trap_pc_o(zc_trap_pc),
        .dbg_addr_i(dm_acc_regno_i[11:0]), .dbg_we_i(acc_wr && acc_csr), .dbg_wdata_i(dm_acc_wdata_i),
        .dbg_ok_o(zc_dbg_ok), .dbg_ro_o(zc_dbg_ro), .dbg_rdata_o(zc_dbg_rdata),
        .mstatus_o(zc_mstatus), .mtvec_o(zc_mtvec), .mscratch_o(zc_mscratch),
        .mcause_o(zc_mcause), .mtval_o(zc_mtval), .mie_o(zc_mie), .mip_o(zc_mip),
        .mcycle_o(zc_mcycle), .minstret_o(zc_minstret),
        .mstatus_a_o(zc_mstatus_a), .mepc_a_o(zc_mepc_a), .mcause_a_o(zc_mcause_a),
        .mtval_a_o(zc_mtval_a));
      assign sync_preempted = zc_sync_trap && zc_irq_take;
      assign irq_maybe = (|(zc_mip & zc_mie)) || ((RNMI != 0) && irq_nm_i);
      assign zc_trap_ev = zc_sync_trap || zc_irq_take;
      assign zc_flush = zc_trap_ev || (ex_ret && zc_is_mnret);
      // the CSR file's current values are read only by RVFI (rvfi.svh)
      wire unused_zc_observe = &{1'b0, zc_mstatus, zc_mtvec, zc_mscratch, zc_mcause, zc_mtval,
                              zc_mie, zc_mip, zc_mcycle, zc_minstret,
                              zc_mstatus_a, zc_mepc_a, zc_mcause_a, zc_mtval_a};
    end else begin : g_no_zicsr
      assign zc_flush = 1'b0;
      assign irq_maybe = 1'b0;
      assign sync_preempted = 1'b0;
      assign legal = legal_base;
      assign next_pc = next_pc_base;
      assign ex_wb_val = ex_wb_val_base;
      assign wb_en = wb_en_base;
      assign acc_reg = acc_reg_base;
      assign acc_wr_ok = in_debug && acc_reg;
      assign acc_rdata = acc_rdata_base;
      assign bnd_ev = retire_ev;
      assign bnd_pc = next_pc;
      assign halt_cause_o = halt_cause_q;
    end
  endgenerate

  wire early_base = (FETCH_EARLY != 0) && retire_ev && !halt_now && !dcsr_step_q &&
                    !irq_maybe && (opc != 7'b1110011);
  // FETCH_EARLY = 1：分支不提前（位址與 arvalid 都不依賴分支比較）；= 2：分支也提前。
  wire early_br = (FETCH_EARLY >= 2);
  assign early_tgt = early_base && (is_jal || (early_br && is_branch && br_take));
  assign early_seq = early_base && !is_jal && !is_jalr &&
                     (early_br ? !(is_branch && br_take) : !is_branch);
  wire tgt_sel = (FETCH_EARLY != 0) && (state_q == S_EXEC) &&
                 (is_jal || (early_br && is_branch && br_take));
  wire ibuf_hit;
  wire [31:0] ibuf_ir;
  rv32_ifu #(.C_EXT(C_EXT), .FETCH_EARLY(FETCH_EARLY), .ROM_FAST(ROM_FAST), .IBUF(IBUF),
            .IBUF_ENTRIES(IBUF_ENTRIES))
    u_ifu (.ibuf_hit(ibuf_hit), .ibuf_ir(ibuf_ir), .early_ar(early_ar), .early_cexec(early_cexec), .early_seq(early_seq), .early_tgt(early_tgt), .tgt_sel(tgt_sel), .pc_imm(pc_imm), .clk(clk), .rst_n(rst_n), .state_q(state_q), .pc_q(pc_q), .ir_q(ir_q), .i_rdata(i_rdata), .i_rresp(i_rresp), .i_rvalid(i_rvalid), .i_arready(i_arready), .is_store(is_store), .zc_flush(zc_flush), .bnd_ev(bnd_ev), .halt_now(halt_now), .dcsr_step_q(dcsr_step_q), .is_jal(is_jal), .is_jalr(is_jalr), .is_branch(is_branch), .br_take(br_take), .in_debug(in_debug), .resume_go(resume_go), .ebreak_dbg(ebreak_dbg), .ex_trap(ex_trap), .bnd_pc(bnd_pc), .pc_plus4(pc_plus4), .ir_c_q(ir_c_q), .fetch_hi_q(fetch_hi_q), .cbuf_hit(cbuf_hit), .ir_raw16_q(ir_raw16_q), .fetch_low(fetch_low), .c_parcel(c_parcel), .c_expanded(c_expanded), .i_araddr(i_araddr), .i_arprot(i_arprot), .i_arvalid(i_arvalid), .i_rready(i_rready));

  // ---------------------------------------------------------------- register file write
  wire dbg_gpr_wr = acc_wr && acc_gpr;
  assign rf_we    = core_we || dbg_gpr_wr;
  assign rf_waddr = core_we ? rd        : dm_acc_regno_i[4:0];
  assign rf_wdata = core_we ? ret_wdata : dm_acc_wdata_i;

  // ---------------------------------------------------------------- AXI-Lite outputs
  wire [31:0] bus_addr = (MISALIGN != 0) ?
                          {maddr_q[31:2] + {29'd0, second_q}, 2'b00} : maddr_q;
  // Only issue the first beat of a legal access. If a channel stalls,
  // the MEM state drives the same payload from its saved registers.
  wire issue = (LSU_EARLY != 0) && (state_q == S_EXEC) && !ex_trap && !ebreak_dbg;
  wire issue_ld = issue && is_load;
  wire issue_st = issue && is_store;
  wire [31:0] addr_mask = (MISALIGN != 0) ? 32'hffff_fffc : 32'hffff_ffff;
  assign d_araddr  = issue_ld ? (ld_addr & addr_mask) : bus_addr;
  assign d_arprot  = 3'b001;
  assign d_arvalid = issue_ld || ((state_q == S_MEM_RD) && !ar_done_q);
  assign d_rready  = (state_q == S_MEM_RD) &&  ar_done_q;
  assign d_awaddr  = issue_st ? (st_addr & addr_mask) : bus_addr;
  assign d_awprot  = 3'b001;
  assign d_awvalid = issue_st || ((state_q == S_MEM_WR) && !aw_done_q);
  assign d_wdata   = issue_st ? st_data : second_q ? second_st_data : mwdata_q;
  assign d_wstrb   = issue_st ? st_strb : second_q ? second_st_strb : mwstrb_q;
  assign d_wvalid  = issue_st || ((state_q == S_MEM_WR) && !w_done_q);
  assign d_bready  = (state_q == S_MEM_WR) && aw_done_q && w_done_q;

  assign halt_o       = in_halt;

  // ---------------------------------------------------------------- control FSM
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      state_q        <= S_BOOT;
      pc_q           <= RESET_PC;
      ir_q           <= 32'd0;
      maddr_q        <= 32'd0;
      mwdata_q       <= 32'd0;
      mwstrb_q       <= 4'd0;
      ar_done_q      <= 1'b0;
      aw_done_q      <= 1'b0;
      w_done_q       <= 1'b0;
      halt_cause_q   <= 3'd0;







    end else begin


      case (state_q)
        S_BOOT: begin
          if (halt_now) begin
            state_q      <= S_DEBUG;




          end else begin
            state_q      <= S_FETCH_AR;
          end
        end

        S_FETCH_AR: begin
          if (cbuf_hit && !fetch_hi_q && (c_parcel[1:0] != 2'b11)) begin
            ir_q <= c_expanded;
            state_q <= S_EXEC;
          end else if (i_arready)
            state_q <= S_FETCH_R;
        end

        S_FETCH_R: begin
          if (i_rvalid) begin
            if (C_EXT == 0)
              ir_q <= i_rdata;
            else if (fetch_hi_q)
              ir_q <= {i_rdata[15:0], fetch_low};
            else if (c_parcel[1:0] != 2'b11)
              ir_q <= c_expanded;
            else if (!pc_q[1])
              ir_q <= i_rdata;
            if (i_rresp != 2'b00) begin
              state_q      <= S_HALT;
              halt_cause_q <= HC_BUSERR;


            end else if ((C_EXT != 0) && !fetch_hi_q && pc_q[1] && (c_parcel[1:0] == 2'b11)) begin
              state_q <= S_FETCH_AR;
            end else begin
              state_q      <= S_EXEC;
            end
          end
        end

        S_EXEC: begin
          ar_done_q <= issue_ld && d_arready;
          aw_done_q <= issue_st && d_awready;
          w_done_q  <= issue_st && d_wready;
          if (ebreak_dbg) begin
            // software breakpoint into debug mode; dpc = address of the EBREAK
            state_q      <= S_DEBUG;




          end else if (ex_trap) begin
            state_q      <= S_HALT;
            halt_cause_q <= ex_cause;


          end else if (is_load) begin
            state_q  <= S_MEM_RD;
            maddr_q  <= ld_addr;
          end else if (is_store) begin
            state_q  <= S_MEM_WR;
            maddr_q  <= st_addr;
            mwdata_q <= st_data;
            mwstrb_q <= st_strb;
          end
          // ALU, branch, jump, fence: retire this cycle (see retire block below)
        end

        S_MEM_RD: begin
          if (!ar_done_q) begin
            if (d_arready)
              ar_done_q <= 1'b1;
          end else if (rd_ok && more_mem) begin
            ar_done_q <= 1'b0;
          end else if (rd_rsp && (d_rresp != 2'b00)) begin
            state_q      <= S_HALT;
            halt_cause_q <= HC_BUSERR;


          end
        end

        S_MEM_WR: begin
          if (d_awready)
            aw_done_q <= 1'b1;
          if (d_wready)
            w_done_q  <= 1'b1;
          if (wr_ok && more_mem) begin
            aw_done_q <= 1'b0;
            w_done_q <= 1'b0;
          end else if (wr_rsp && (d_bresp != 2'b00)) begin
            state_q      <= S_HALT;
            halt_cause_q <= HC_BUSERR;


          end
        end

        S_DEBUG: begin

          if (resume_go) begin
            state_q      <= S_FETCH_AR;
            pc_q         <= {resume_dpc, 1'b0};
            halt_cause_q <= 3'd0;
          end
        end

        default: begin
          // S_HALT (3'd7; the 3-bit state has no other unlisted encoding).
          // dpc already holds the pc of the halting instruction
          if (halt_now) begin
            state_q      <= S_DEBUG;


          end
        end

      endcase

      // ------------------------------------------------ retire + instruction boundary
      // On a ZICSR trap, an intermediate dpc write is unobservable: dpc is
      // readable only in DEBUG/HALT and entry to DEBUG rewrites it.
      if (bnd_ev) begin
        pc_q <= bnd_pc;
        if (halt_now) begin
          state_q      <= S_DEBUG;




        end else if (dcsr_step_q) begin
          state_q      <= S_DEBUG;



        end else begin
          if (early_cexec || ibuf_hit) begin
            ir_q         <= ibuf_hit ? ibuf_ir : c_expanded;
            state_q      <= S_EXEC;
          end else begin
            state_q      <= (early_ar && i_arready) ? S_FETCH_R : S_FETCH_AR;
          end
        end
      end

    end
  end

`ifdef RV32_RVFI
  // RVFI trace port logic (observation only, no effect on the core): see rvfi.svh
`include "rvfi.svh"
`endif

endmodule
