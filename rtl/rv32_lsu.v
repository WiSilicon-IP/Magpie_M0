// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 WiSilicon. All rights reserved.
module rv32_lsu #(parameter integer MISALIGN = 0) (
  input wire [31:0] rs1_val,
  input wire [31:0] rs2_val,
  input wire [31:0] imm_i,
  input wire [31:0] imm_s,
  input wire [2:0] f3,
  input wire [31:0] d_rdata,
  input wire [31:0] maddr_q,
  input wire second_q,
  input wire [31:0] first_data_q,
  output wire [31:0] ld_raw,
  output wire cross_word,
  output wire [31:0] second_st_data,
  output wire [3:0] second_st_strb,
  output wire [31:0] ld_addr,
  output wire [31:0] st_addr,
  output wire mis_ld,
  output wire mis_st,
  output reg [3:0] st_strb,
  output wire [31:0] st_data,
  output reg [31:0] ld_val
);
  `include "rv32_defs.vh"

  // data address and alignment
  assign ld_addr = rs1_val + imm_i;
  assign st_addr = rs1_val + imm_s;
  assign mis_ld = (MISALIGN == 0) && (((f3[1:0] == 2'b01) && ld_addr[0]) ||
                         ((f3[1:0] == 2'b10) && (ld_addr[1:0] != 2'b00)));
  assign mis_st = (MISALIGN == 0) && (((f3[1:0] == 2'b01) && st_addr[0]) ||
                         ((f3[1:0] == 2'b10) && (st_addr[1:0] != 2'b00)));

  always @(*) begin
    case (f3[1:0])
      2'b00:   st_strb = 4'b0001 << st_addr[1:0];
      2'b01:   st_strb = 4'b0011 << st_addr[1:0];
      default: st_strb = (MISALIGN != 0) ? (4'b1111 << st_addr[1:0]) : 4'b1111;
    endcase
  end
  assign st_data = rs2_val << {st_addr[1:0], 3'b000};

  // load data extraction (in MEM_RD, uses latched address)
  wire [31:0] ld_shift;
  generate
    if (MISALIGN != 0) begin : g_misalign
      wire [1:0] offset = maddr_q[1:0];
      wire [3:0] size_mask = (f3[1:0] == 2'b10) ? 4'b1111 :
                             (f3[1:0] == 2'b01) ? 4'b0011 : 4'b0001;
      wire [7:0] lanes = {4'd0, size_mask} << offset;
      wire [63:0] store_bytes = {32'd0, rs2_val} << {offset, 3'b000};
      wire [63:0] load_words = second_q ? {d_rdata, first_data_q} : {32'd0, d_rdata};
      wire [63:0] load_bytes = load_words >> {offset, 3'b000};
      assign cross_word = |lanes[7:4];
      assign second_st_strb = lanes[7:4];
      assign second_st_data = store_bytes[63:32];
      assign ld_shift = load_bytes[31:0];
      wire unused_lanes = &{1'b0, lanes[3:0], store_bytes[31:0], load_bytes[63:32]};
    end else begin : g_aligned
      assign cross_word = 1'b0;
      assign second_st_strb = 4'd0;
      assign second_st_data = 32'd0;
      assign ld_shift = d_rdata >> {maddr_q[1:0], 3'b000};
    end
  endgenerate
  assign ld_raw = ld_shift;

  always @(*) begin
    case (f3)
      3'b000:  ld_val = {{24{ld_shift[7]}},  ld_shift[7:0]};
      3'b001:  ld_val = {{16{ld_shift[15]}}, ld_shift[15:0]};
      3'b100:  ld_val = {24'd0, ld_shift[7:0]};
      3'b101:  ld_val = {16'd0, ld_shift[15:0]};
      default: ld_val = ld_shift;
    endcase
  end

  wire unused_bits = &{1'b0, maddr_q[31:2], second_q, first_data_q};
endmodule
