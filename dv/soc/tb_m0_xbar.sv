// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 WiSilicon. All rights reserved.
// Two AXI read masters contend for a single SRAM window.
module tb_m0_xbar(input logic clk, reset_n, output logic done = 0);
  localparam logic [31:0] I_ADDR = 32'h80000100, D_ADDR = 32'h80000040;
  logic [1:0] arvalid = 0;
  wire [1:0] arready, rid, rvalid, rlast;
  wire [3:0] rresp;
  wire [63:0] rdata;
  wire [31:0] mem_araddr;
  wire [1:0] mem_arid;
  wire mem_arvalid, mem_rready;
  logic allow_mem = 0, mem_rvalid = 0;
  logic [31:0] mem_rdata;
  logic [1:0] mem_rid;
  logic [1:0] accepted = 0, returned = 0;
  int requests = 0, stalled = 0, simultaneous = 0;
  wire mem_arready = allow_mem && !mem_rvalid;

  axi_xbar #(.NM(2), .NS(1), .IDW(1), .MAXO(1),
             .S_BASE(32'h80000000), .S_MASK(32'hffff0000)) dut (
    .clk(clk), .rst_n(reset_n),
    .s_axi_awid('0), .s_axi_awaddr('0), .s_axi_awlen('0), .s_axi_awsize('0),
    .s_axi_awburst('0), .s_axi_awlock('0), .s_axi_awcache('0), .s_axi_awprot('0),
    .s_axi_awvalid('0), .s_axi_wdata('0), .s_axi_wstrb('0), .s_axi_wlast('0),
    .s_axi_wvalid('0), .s_axi_bready('1),
    .s_axi_arid(2'b01), .s_axi_araddr({D_ADDR, I_ADDR}), .s_axi_arlen('0),
    .s_axi_arsize({3'd2, 3'd2}), .s_axi_arburst({2'd1, 2'd1}), .s_axi_arlock('0),
    .s_axi_arcache('0), .s_axi_arprot('0), .s_axi_arvalid(arvalid), .s_axi_arready(arready),
    .s_axi_rid(rid), .s_axi_rdata(rdata), .s_axi_rresp(rresp),
    .s_axi_rlast(rlast), .s_axi_rvalid(rvalid), .s_axi_rready('1),
    .m_axi_awready('0), .m_axi_wready('0), .m_axi_bid('0), .m_axi_bresp('0),
    .m_axi_bvalid('0),
    .m_axi_arid(mem_arid), .m_axi_araddr(mem_araddr), .m_axi_arvalid(mem_arvalid),
    .m_axi_arready(mem_arready), .m_axi_rid(mem_rid), .m_axi_rdata(mem_rdata),
    .m_axi_rresp('0), .m_axi_rlast(1'b1), .m_axi_rvalid(mem_rvalid), .m_axi_rready(mem_rready),
    .s_axi_awchk('0), .s_axi_wchk('0), .s_axi_archk('0), .m_axi_bchk('0), .m_axi_rchk('0),
    .s_axi_hchk_in('0), .m_axi_hchk_in('0), .par_inj_i('0)
  );

  always @(posedge clk) if (reset_n) begin
    if (&arvalid && arready != 2'b11) simultaneous <= simultaneous + 1;
    if (mem_arvalid && !mem_arready) stalled <= stalled + 1;
    if (mem_rvalid && mem_rready) mem_rvalid <= 0;
    if (mem_arvalid && mem_arready) begin
      mem_rvalid <= 1;
      mem_rid <= mem_arid;
      mem_rdata <= ~mem_araddr;
      requests <= requests + 1;
    end
    for (int master = 0; master < 2; master++) begin
      if (arvalid[master] && arready[master]) begin
        if (accepted[master]) $fatal(1, "duplicate master AR %0d", master);
        accepted[master] <= 1;
      end
      if (rvalid[master]) begin
        if (!accepted[master] || returned[master] || !rlast[master] ||
            rresp[2*master +: 2] != 0 || rid[master] != (master == 0) ||
            rdata[32*master +: 32] != ~(master == 0 ? I_ADDR : D_ADDR))
          $fatal(1, "invalid master R %0d", master);
        returned[master] <= 1;
      end
    end
  end

  initial begin
    wait (reset_n);
    @(negedge clk);
    arvalid = '1;
    repeat (4) begin
      @(negedge clk);
      arvalid = ~accepted;
    end
    allow_mem = 1;
    while (arvalid != 0) begin
      @(negedge clk);
      arvalid = ~accepted;
    end
    wait (&returned);
    repeat (4) @(negedge clk);
    if (requests != 2 || stalled < 3 || simultaneous == 0)
      $fatal(1, "crossbar scoreboard: requests=%0d stalled=%0d simultaneous=%0d",
             requests, stalled, simultaneous);
    $display("PASS AXI crossbar: two read masters contended, shared SRAM requests=%0d, target stalled=%0d cycles",
             requests, stalled);
    done = 1;
  end
endmodule
