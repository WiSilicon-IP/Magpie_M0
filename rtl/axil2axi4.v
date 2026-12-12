// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 WiSilicon. All rights reserved.
// AXI-Lite to single-beat AXI4, pure wiring. Assumes 32-bit transfers and
// a compliant slave returning the fixed request ID and RLAST on every response.
// Return ID and RLAST are intentionally not checked or exposed. AXI-Lite
// protection is passed through; lock, cache, QoS and region are zero.
module axil2axi4 #(
  parameter integer ID_WIDTH = 1,
  parameter [ID_WIDTH-1:0] ID = {ID_WIDTH{1'b0}}
) (
  input wire [31:0] s_axi_awaddr,
  output wire [31:0] m_axi_awaddr,
  input wire [2:0] s_axi_awprot,
  output wire [2:0] m_axi_awprot,
  input wire s_axi_awvalid,
  output wire m_axi_awvalid,
  output wire s_axi_awready,
  input wire m_axi_awready,
  input wire [31:0] s_axi_wdata,
  output wire [31:0] m_axi_wdata,
  input wire [3:0] s_axi_wstrb,
  output wire [3:0] m_axi_wstrb,
  input wire s_axi_wvalid,
  output wire m_axi_wvalid,
  output wire s_axi_wready,
  input wire m_axi_wready,
  output wire [1:0] s_axi_bresp,
  input wire [1:0] m_axi_bresp,
  output wire s_axi_bvalid,
  input wire m_axi_bvalid,
  input wire s_axi_bready,
  output wire m_axi_bready,
  input wire [31:0] s_axi_araddr,
  output wire [31:0] m_axi_araddr,
  input wire [2:0] s_axi_arprot,
  output wire [2:0] m_axi_arprot,
  input wire s_axi_arvalid,
  output wire m_axi_arvalid,
  output wire s_axi_arready,
  input wire m_axi_arready,
  output wire [31:0] s_axi_rdata,
  input wire [31:0] m_axi_rdata,
  output wire [1:0] s_axi_rresp,
  input wire [1:0] m_axi_rresp,
  output wire s_axi_rvalid,
  input wire m_axi_rvalid,
  input wire s_axi_rready,
  output wire m_axi_rready,
  output wire [ID_WIDTH-1:0] m_axi_awid,
  output wire [7:0] m_axi_awlen,
  output wire [2:0] m_axi_awsize,
  output wire [1:0] m_axi_awburst,
  output wire m_axi_awlock,
  output wire [3:0] m_axi_awcache,
  output wire [3:0] m_axi_awqos,
  output wire [3:0] m_axi_awregion,
  output wire m_axi_wlast,
  output wire [ID_WIDTH-1:0] m_axi_arid,
  output wire [7:0] m_axi_arlen,
  output wire [2:0] m_axi_arsize,
  output wire [1:0] m_axi_arburst,
  output wire m_axi_arlock,
  output wire [3:0] m_axi_arcache,
  output wire [3:0] m_axi_arqos,
  output wire [3:0] m_axi_arregion
);
  assign m_axi_awaddr = s_axi_awaddr;
  assign m_axi_awprot = s_axi_awprot;
  assign m_axi_awvalid = s_axi_awvalid;
  assign s_axi_awready = m_axi_awready;
  assign m_axi_wdata = s_axi_wdata;
  assign m_axi_wstrb = s_axi_wstrb;
  assign m_axi_wvalid = s_axi_wvalid;
  assign s_axi_wready = m_axi_wready;
  assign s_axi_bresp = m_axi_bresp;
  assign s_axi_bvalid = m_axi_bvalid;
  assign m_axi_bready = s_axi_bready;
  assign m_axi_araddr = s_axi_araddr;
  assign m_axi_arprot = s_axi_arprot;
  assign m_axi_arvalid = s_axi_arvalid;
  assign s_axi_arready = m_axi_arready;
  assign s_axi_rdata = m_axi_rdata;
  assign s_axi_rresp = m_axi_rresp;
  assign s_axi_rvalid = m_axi_rvalid;
  assign m_axi_rready = s_axi_rready;
  assign m_axi_awid = ID;
  assign m_axi_awlen = 8'd0;
  assign m_axi_awsize = 3'd2;
  assign m_axi_awburst = 2'b01;
  assign m_axi_awlock = 1'b0;
  assign m_axi_awcache = 4'b0;
  assign m_axi_awqos = 4'b0;
  assign m_axi_awregion = 4'b0;
  assign m_axi_wlast = 1'b1;
  assign m_axi_arid = ID;
  assign m_axi_arlen = 8'd0;
  assign m_axi_arsize = 3'd2;
  assign m_axi_arburst = 2'b01;
  assign m_axi_arlock = 1'b0;
  assign m_axi_arcache = 4'b0;
  assign m_axi_arqos = 4'b0;
  assign m_axi_arregion = 4'b0;
endmodule
