// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 WiSilicon. All rights reserved.
module rv32_ifu #(parameter integer C_EXT = 0, parameter integer FETCH_EARLY = 0,
                  parameter integer ROM_FAST = 0, parameter integer IBUF = 0,
                  parameter integer IBUF_ENTRIES = 8) (
  input wire clk,
  input wire rst_n,
  input wire [2:0] state_q,
  input wire [31:0] pc_q,
  input wire [31:0] ir_q,
  input wire [31:0] i_rdata,
  input wire [1:0] i_rresp,
  input wire i_rvalid,
  input wire i_arready,
  input wire is_store,
  input wire zc_flush,
  input wire bnd_ev,
  input wire halt_now,
  input wire dcsr_step_q,
  input wire is_jal,
  input wire is_jalr,
  input wire is_branch,
  input wire br_take,
  input wire in_debug,
  input wire resume_go,
  input wire ebreak_dbg,
  input wire ex_trap,
  input wire [31:0] bnd_pc,
  input wire [31:0] pc_plus4,
  input wire [31:0] pc_imm,
  input wire early_seq,
  input wire early_tgt,
  input wire tgt_sel,
  output wire ir_c_q,
  output wire fetch_hi_q,
  output wire cbuf_hit,
  output wire [15:0] ir_raw16_q,
  output wire [15:0] fetch_low,
  output wire [15:0] c_parcel,
  output wire [31:0] c_expanded,
  output wire ibuf_hit,
  output wire [31:0] ibuf_ir,
  output wire early_ar,
  output wire early_cexec,
  output wire [31:0] i_araddr,
  output wire [2:0] i_arprot,
  output wire i_arvalid,
  output wire i_rready
);
  `include "rv32_defs.vh"

  // M0 Boot ROM is immutable. Cache complete decoded instructions by
  // halfword PC, excluding a possible 32-bit fetch across the ROM limit.
  // Cache only executed instructions, never an errored bus response.
  wire rom_pc = (ROM_FAST != 0) && (pc_q[31:16] == 0);
  wire ibuf_c;
  wire [15:0] ibuf_raw;
  generate
    if ((IBUF != 0) && (ROM_FAST != 0) && (C_EXT != 0)) begin : g_ibuf
      localparam integer IW = $clog2(IBUF_ENTRIES);
      if ((IBUF_ENTRIES < 2) || (IBUF_ENTRIES > 16384) ||
          ((IBUF_ENTRIES & (IBUF_ENTRIES-1)) != 0)) begin : g_invalid
        rv32i_unsupported_config bad_depth ();
      end
      reg [IBUF_ENTRIES-1:0] valid;
      reg [14-IW:0] tag [0:IBUF_ENTRIES-1];
      reg [48:0] data [0:IBUF_ENTRIES-1];
      // Select the address independently of retire (including DIV early-out).
      // Only the hit enable below needs the completed instruction.
      wire [31:0] lookup = tgt_sel ? pc_imm : pc_plus4;
      wire [IW-1:0] idx = lookup[IW:1];
      wire fence = (ir_q[6:0] == 7'b0001111);
      assign ibuf_hit = (early_seq || early_tgt) && !fence &&
                        (lookup[31:16] == 0) && !lookup[0] && valid[idx] &&
                        (tag[idx] == lookup[15:IW+1]);
      assign {ibuf_c, ibuf_raw, ibuf_ir} = data[idx];
      wire flush = zc_flush || in_debug || ((state_q == S_EXEC) && fence);
      wire fill = !flush && (state_q == S_EXEC) && rom_pc && !ex_trap &&
                  !pc_q[0] && (pc_q[15:1] != 15'h7fff);
      always @(posedge clk or negedge rst_n) begin
        if (!rst_n)
          valid <= 0;
        else if (flush)
          valid <= 0;
        else if (fill)
          valid[pc_q[IW:1]] <= 1'b1;
      end
      // Unreset storage permits distributed RAM inference. Only valid lines hit.
      always @(posedge clk) begin
        if (fill) begin
          tag[pc_q[IW:1]] <= pc_q[15:IW+1];
          data[pc_q[IW:1]] <= {ir_c_q, ir_raw16_q, ir_q};
        end
      end
    end else begin : g_no_ibuf
      assign ibuf_hit = 1'b0;
      assign {ibuf_c, ibuf_raw, ibuf_ir} = 49'd0;
    end
  endgenerate

  // FETCH_EARLY（見檔尾）：retire 當拍就決定下一道指令的取指方式
  wire early_hit;     // 循序的下一個 pc 命中殘留緩衝
  wire early_hit32;   // 緩衝內是 32-bit 指令的低半
  wire seq_hit;       // early_hit 不含 early_seq 的部分（只由 flop 推得，供位址選擇）

  generate
    if (C_EXT != 0) begin : g_compressed
      reg ir_c_r;
      reg [15:0] ir_raw16_r;
      reg [15:0] cbuf_q, fetch_low_q;
      reg cbuf_v_q, fetch_hi_r;
      reg [31:0] cbuf_addr_q;
      wire c_illegal;
      wire cbuf_kill = ((state_q == S_EXEC) && is_store && !rom_pc) || zc_flush ||
              (bnd_ev && (halt_now || dcsr_step_q)) ||
              (bnd_ev && (bnd_pc != pc_plus4)) ||
              ((state_q == S_EXEC) && (is_jal || is_jalr || (is_branch && br_take) ||
                                       (ir_q == 32'h3020_0073))) ||
              in_debug || resume_go || ebreak_dbg || ex_trap ||
              ((state_q == S_FETCH_R) && i_rvalid && (i_rresp != 2'b00));
      // early_seq 成立時 cbuf_kill 必為 0（非 store 的 EXEC、非跳躍、無 trap／中斷／除錯），
      // cbuf_v_q 也不會在 retire 當拍被設為 1，所以 early_hit 等於下一拍的 cbuf_hit。
      // 比較只用 flop 推得的 pc_plus4，不經過 bnd_pc。
      assign seq_hit = cbuf_v_q && pc_plus4[1] && (cbuf_addr_q == {pc_plus4[31:2], 2'b10});
      assign early_hit = early_seq && seq_hit;
      assign early_hit32 = (cbuf_q[1:0] == 2'b11);
      assign ir_c_q = ir_c_r;
      assign ir_raw16_q = ir_raw16_r;
      assign fetch_hi_q = fetch_hi_r;
      assign fetch_low = fetch_low_q;
      assign cbuf_hit = pc_q[1] && cbuf_v_q && (cbuf_addr_q == {pc_q[31:2], 2'b10});
      assign c_parcel = (((state_q == S_FETCH_AR) && cbuf_hit) || early_cexec) ? cbuf_q :
                        (pc_q[1] ? i_rdata[31:16] : i_rdata[15:0]);
      rv32i_cdec u_cdec (.c_i(c_parcel), .i_o(c_expanded), .illegal_o(c_illegal));
      wire unused_c_illegal = &{1'b0, c_illegal};
      always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
          ir_c_r <= 1'b0;
          ir_raw16_r <= 16'd0;
          cbuf_q <= 16'd0;
          cbuf_v_q <= 1'b0;
          cbuf_addr_q <= 32'd0;
          fetch_hi_r <= 1'b0;
          fetch_low_q <= 16'd0;
        end else begin
          if ((state_q == S_FETCH_AR) && cbuf_hit && !fetch_hi_r) begin
            if (cbuf_q[1:0] != 2'b11) begin
              cbuf_v_q <= 1'b0;
              ir_c_r <= 1'b1;
              ir_raw16_r <= cbuf_q;
            end else if (i_arready) begin
              cbuf_v_q <= 1'b0;
              fetch_hi_r <= 1'b1;
              fetch_low_q <= cbuf_q;
            end
          end
          if ((state_q == S_FETCH_R) && i_rvalid && (i_rresp == 2'b00)) begin
            if (fetch_hi_r) begin
              ir_c_r <= 1'b0;
              ir_raw16_r <= fetch_low_q;
              fetch_hi_r <= 1'b0;
              cbuf_q <= i_rdata[31:16];
              cbuf_addr_q <= {pc_q[31:2] + 30'd1, 2'b10};
              cbuf_v_q <= 1'b1;
            end else if (c_parcel[1:0] != 2'b11) begin
              ir_c_r <= 1'b1;
              ir_raw16_r <= c_parcel;
              cbuf_q <= i_rdata[31:16];
              cbuf_addr_q <= {pc_q[31:2], 2'b10};
              cbuf_v_q <= !pc_q[1];
            end else if (pc_q[1]) begin
              fetch_low_q <= c_parcel;
              fetch_hi_r <= 1'b1;
              cbuf_v_q <= 1'b0;
            end else begin
              ir_c_r <= 1'b0;
              ir_raw16_r <= c_parcel;
              cbuf_v_q <= 1'b0;
            end
          end
          // FETCH_EARLY：邊界當拍命中緩衝時，做與 FETCH_AR 命中相同的記錄
          if (early_hit) begin
            if (!early_hit32) begin
              cbuf_v_q <= 1'b0;
              ir_c_r <= 1'b1;
              ir_raw16_r <= cbuf_q;
            end else if (i_arready) begin
              cbuf_v_q <= 1'b0;
              fetch_hi_r <= 1'b1;
              fetch_low_q <= cbuf_q;
            end
          end
          if (ibuf_hit) begin
            ir_c_r <= ibuf_c;
            ir_raw16_r <= ibuf_raw;
          end
          if (cbuf_kill || ibuf_hit) begin
            cbuf_v_q <= 1'b0;
            fetch_hi_r <= 1'b0;
          end
        end
      end
    end else begin : g_no_compressed
      assign ir_c_q = 1'b0;
      assign ir_raw16_q = 16'd0;
      assign fetch_hi_q = 1'b0;
      assign fetch_low = 16'd0;
      assign cbuf_hit = 1'b0;
      assign c_parcel = 16'd0;
      assign c_expanded = 32'd0;
      assign early_hit = 1'b0;
      assign seq_hit = 1'b0;
      assign early_hit32 = 1'b0;
    end
  endgenerate

  // FETCH_EARLY：指令 retire 當拍就送出下一道指令的 AR，i_arready 當拍為 1 時 FSM 直接進
  // FETCH_R，否則退回 FETCH_AR（位址不變，arvalid 保持）。位址只取自 flop 推得的加法器：
  //   early_seq（循序：pc_plus4）、early_tgt（JAL，FETCH_EARLY = 2 時含成立的分支：pc_imm）；兩者由 rv32i 給，
  //   只在下一個 pc 確定等於該位址時成立（無 trap、無可能被接受的中斷、無除錯停止）。
  //   JALR、SYSTEM 指令、trap、中斷（FETCH_EARLY = 1 時還有所有分支）不提前，走原本的 FETCH_AR。
  // 循序且命中殘留緩衝時：緩衝內是壓縮指令 -> 不取指，FSM 直接進 EXEC（early_cexec）；
  // 緩衝內是 32-bit 指令低半 -> 提前送下一個字的 AR。
  // retire 只發生在 EXEC、MEM_RD、MEM_WR，不會與 FETCH_AR 的 AR 重疊。
  assign early_cexec = early_hit && !early_hit32;
  assign early_ar = !ibuf_hit && (FETCH_EARLY != 0) && ((early_seq && !early_cexec) || early_tgt);
  // 位址多工：分支比較結果（tgt_sel，最晚到）只在最後一級選擇；其餘選擇都由 flop 決定。
  // tgt_sel = EXEC 且為 JAL／成立的分支；arvalid 為 0 時位址不被使用。
  wire [31:0] tgt_addr = (C_EXT == 0) ? pc_imm : {pc_imm[31:2], 2'b00};
  wire [31:0] seq_addr = (C_EXT == 0) ? pc_plus4 :
                         (seq_hit ? {pc_plus4[31:2] + 30'd1, 2'b00} : {pc_plus4[31:2], 2'b00});
  wire [31:0] fetch_addr = (C_EXT != 0) ?
                     ((fetch_hi_q || (cbuf_hit && (c_parcel[1:0] == 2'b11))) ?
                      {pc_q[31:2] + 30'd1, 2'b00} : {pc_q[31:2], 2'b00}) : pc_q;
  assign i_araddr  = tgt_sel ? tgt_addr : ((state_q == S_FETCH_AR) ? fetch_addr : seq_addr);
  assign i_arprot  = 3'b101;
  assign i_arvalid = early_ar ||
                     ((state_q == S_FETCH_AR) && !(cbuf_hit && !fetch_hi_q && (c_parcel[1:0] != 2'b11)));
  assign i_rready  = (state_q == S_FETCH_R);

  wire unused_inputs = &{1'b0, clk, rst_n, ir_q, i_rdata, i_rresp, i_rvalid, i_arready,
    is_store, zc_flush, bnd_ev, halt_now, dcsr_step_q, is_jal, is_jalr, is_branch,
    br_take, in_debug, resume_go, ebreak_dbg, ex_trap, bnd_pc, pc_plus4, pc_imm[1:0]};
endmodule
