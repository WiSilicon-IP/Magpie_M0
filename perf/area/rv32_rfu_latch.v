// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 WiSilicon. All rights reserved.
// 僅供面積比對：與 lowRISC ibex Yosys 面積數字相同基準的 latch 暫存器檔
// （ibex_register_file_latch：寫入資料先打一拍、每個字一個 clock gate、latch 不 reset）。
// 介面與 rtl/cpu/rv32_rfu.v 相同；perf/run_area.py --rf latch 以它取代正反器版。
// 不在 RTL 檔案清單內，不用於模擬、FPGA 或 DCLS（無 reset 會讓 main/shadow 初值不同）。
module rv32_rfu (
  input wire clk, input wire rst_n, input wire rf_we,
  input wire [4:0] rf_waddr, input wire [31:0] rf_wdata,
  input wire [4:0] rs1, input wire [4:0] rs2, input wire [4:0] dbg_addr,
  output wire [31:0] rs1_val, output wire [31:0] rs2_val, output wire [31:0] dbg_val
);
  reg [31:0] wdata_q;
  always @(posedge clk or negedge rst_n)
    if (!rst_n) wdata_q <= 32'd0;
    else if (rf_we) wdata_q <= rf_wdata;
  wire [31:0] rf [0:31];
  assign rf[0] = 32'd0;
  genvar gi;
  generate
    for (gi = 1; gi < 32; gi = gi + 1) begin : g_rf
      localparam [4:0] IDX = gi;
      wire en = rf_we && (rf_waddr == IDX);
      reg  en_l;                    // clock gate：latch + AND（同 ibex prim_clock_gating 行為模型）
      always @* if (!clk) en_l = en;
      wire gclk = clk & en_l;
      reg  [31:0] x_l;
      always @* if (gclk) x_l = wdata_q;
      assign rf[gi] = x_l;
    end
  endgenerate
  assign rs1_val = rf[rs1];
  assign rs2_val = rf[rs2];
  assign dbg_val = rf[dbg_addr];
endmodule
