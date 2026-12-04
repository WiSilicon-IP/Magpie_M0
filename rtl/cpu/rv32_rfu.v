// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 WiSilicon. All rights reserved.
module rv32_rfu (
  input wire clk, input wire rst_n, input wire rf_we,
  input wire [4:0] rf_waddr, input wire [31:0] rf_wdata,
  input wire [4:0] rs1, input wire [4:0] rs2, input wire [4:0] dbg_addr,
  output wire [31:0] rs1_val, output wire [31:0] rs2_val, output wire [31:0] dbg_val
);
  wire [31:0] rf [0:31];
  assign rf[0] = 32'd0;
  genvar gi;
  generate
    for (gi = 1; gi < 32; gi = gi + 1) begin : g_rf
      localparam [4:0] IDX = gi;
      reg [31:0] x_q;
      always @(posedge clk or negedge rst_n) begin
        if (!rst_n)
          x_q <= 32'd0;
        else if (rf_we && (rf_waddr == IDX))
          x_q <= rf_wdata;
      end
      assign rf[gi] = x_q;
    end
  endgenerate

  assign rs1_val = rf[rs1];
  assign rs2_val = rf[rs2];
  assign dbg_val = rf[dbg_addr];
endmodule
