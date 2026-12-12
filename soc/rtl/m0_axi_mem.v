// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 WiSilicon. All rights reserved.
// Single-beat 32-bit AXI memory endpoint for the M0 I/D adapters.
// IDW：slave 端 AXI ID 寬度（crossbar 的 IDW + master index 位元數）
module m0_axi_mem #(parameter integer READ_ONLY = 0, parameter integer IDW = 2) (input wire clk,rst_n,
 input wire [IDW-1:0] awid, input wire [31:0] awaddr, input wire awvalid, output wire awready,
 input wire [31:0] wdata, input wire [3:0] wstrb, input wire wlast,wvalid, output wire wready,
 output reg [IDW-1:0] bid, output reg [1:0] bresp, output reg bvalid, input wire bready,
 input wire [IDW-1:0] arid, input wire [31:0] araddr, input wire arvalid, output wire arready,
 output reg [IDW-1:0] rid, output wire [31:0] rdata, output wire [1:0] rresp,
 output wire rlast, output reg rvalid, input wire rready);
 reg have_aw,have_w; reg [IDW-1:0] wid; reg [13:0] addr; reg [31:0] data; reg [3:0] strb;
 // 寫入在 AW 與 W 都到齊的那一拍完成（同拍到齊時不先暫存），B 回應在下一拍。
 wire aw_hs = awvalid && awready;
 wire w_hs = wvalid && wready;
 wire wr_fire = (have_aw || aw_hs) && (have_w || w_hs) && !bvalid;
 wire [13:0] wr_addr = have_aw ? addr : awaddr[15:2];
 wire [31:0] wr_data = have_w ? data : wdata;
 wire [3:0] wr_strb = have_w ? strb : wstrb;
 generate
  if (READ_ONLY != 0) begin : g_rom
   wire [31:0] read_word;
   reg [31:0] read_data;
   m0_boot_image image (.word_addr(araddr[15:2]), .word_data(read_word));
   always @(posedge clk or negedge rst_n)
    if (!rst_n) read_data <= 0;
    else if (arvalid && arready) read_data <= read_word;
   assign rdata = read_data;
  end else begin : g_ram
   // A synchronous read and byte-enabled write infer simple dual-port BRAM.
   reg [31:0] words [0:16383];
   reg [31:0] read_data;
   integer lane;
   always @(posedge clk)
    if (arvalid && arready) read_data <= words[araddr[15:2]];
   assign rdata = rvalid ? read_data : 32'b0;
   always @(posedge clk)
    if (rst_n && wr_fire)
     for (lane=0; lane<4; lane=lane+1)
      if (wr_strb[lane]) words[wr_addr][lane*8 +: 8] <= wr_data[lane*8 +: 8];
  end
 endgenerate
 assign awready = !have_aw && !bvalid; assign wready = !have_w && !bvalid;
 assign arready = !rvalid; assign rresp=0; assign rlast=1;
 always @(posedge clk or negedge rst_n) begin
  if (!rst_n) begin have_aw<=0;have_w<=0;wid<=0;addr<=0;data<=0;strb<=0;bid<=0;bresp<=0;bvalid<=0;rid<=0;rvalid<=0;end
  else begin
   if (aw_hs) begin have_aw<=1;wid<=awid;addr<=awaddr[15:2];end
   if (w_hs) begin have_w<=1;data<=wdata;strb<=wstrb;end
   if (wr_fire) begin
    have_aw<=0;have_w<=0;bid<=have_aw ? wid : awid;bresp<=(READ_ONLY != 0) ? 2'b10 : 2'b00;bvalid<=1;
   end
   if (bvalid && bready) bvalid<=0;
   if (arvalid && arready) begin rid<=arid;rvalid<=1;end
   if (rvalid && rready) rvalid<=0;
  end
 end
endmodule
