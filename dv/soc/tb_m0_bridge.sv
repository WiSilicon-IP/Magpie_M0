// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 WiSilicon. All rights reserved.
// M0 uses three APB slots. Model waits and errors independently of the SoC IPs.
module tb_m0_bridge(input logic clk, reset_n, output logic done = 0);
  localparam logic [31:0] BASE = 32'h10000000;
  logic [31:0] awaddr, araddr;
  logic awvalid = 0, wvalid = 0, bready = 0, arvalid = 0, rready = 0;
  wire awready, wready, bvalid, arready, rvalid, rlast;
  wire [1:0] bid, rid, bresp, rresp;
  wire [31:0] rdata, paddr, pwdata;
  wire [3:0] pstrb;
  wire [2:0] psel, pprot;
  wire penable, pwrite;
  logic [31:0] storage = 32'h12345678;
  int completed = 0, wait_cycles = 0, apb_cycles = 0;
  logic waiting = 0;
  wire [75:0] apb_request = {psel, paddr, pwrite, pwdata, pstrb, pprot, penable};
  logic [75:0] held_apb_request;
  wire ready = apb_cycles == 3;
  wire error_response = paddr == BASE + 32'h20;

  axi2apb #(.IDW(2), .NSLV(3)) dut (
    .clk(clk), .rst_n(reset_n), .pclken(1'b1),
    .s_axi_awid(2'd1), .s_axi_awaddr(awaddr), .s_axi_awlen(8'd0),
    .s_axi_awsize(3'd2), .s_axi_awburst(2'd1), .s_axi_awprot(3'd0),
    .s_axi_awvalid(awvalid), .s_axi_awready(awready),
    .s_axi_wdata(32'h0000a500), .s_axi_wstrb(4'b0010), .s_axi_wlast(1'b1),
    .s_axi_wvalid(wvalid), .s_axi_wready(wready),
    .s_axi_bid(bid), .s_axi_bresp(bresp), .s_axi_bvalid(bvalid), .s_axi_bready(bready),
    .s_axi_arid(2'd2), .s_axi_araddr(araddr), .s_axi_arlen(8'd0),
    .s_axi_arsize(3'd2), .s_axi_arburst(2'd1), .s_axi_arprot(3'd0),
    .s_axi_arvalid(arvalid), .s_axi_arready(arready), .s_axi_rid(rid),
    .s_axi_rdata(rdata), .s_axi_rresp(rresp), .s_axi_rlast(rlast),
    .s_axi_rvalid(rvalid), .s_axi_rready(rready),
    .paddr(paddr), .psel(psel), .penable(penable), .pwrite(pwrite),
    .pwdata(pwdata), .pstrb(pstrb), .pprot(pprot),
    .prdata({64'b0, storage}), .pready({2'b0, ready}), .pslverr({2'b0, error_response}),
    .s_axi_awlock(1'b0), .s_axi_awcache(4'b0), .s_axi_arcache(4'b0), .s_axi_arlock(1'b0),
    .s_axi_awchk('0), .s_axi_wchk('0), .s_axi_archk('0), .s_axi_hchk_in('0),
    .s_axi_bchk(), .s_axi_rchk(), .s_axi_hchk_out(),
    .paddr_chk(), .pctrl_chk(), .pwdata_chk(), .pstrb_chk(), .prdata_chk('0)
  );

  always @(posedge clk) if (reset_n) begin
    if (waiting && apb_request !== held_apb_request)
      $fatal(1, "APB request changed during a wait");
    if (psel != 0 && psel != 3'b001)
      $fatal(1, "unexpected APB slot %b", psel);
    waiting <= psel[0] && penable && !ready;
    held_apb_request <= apb_request;
    if (!(psel[0] && penable)) apb_cycles <= 0;
    else if (!ready) begin
      apb_cycles <= apb_cycles + 1;
      wait_cycles <= wait_cycles + 1;
    end else begin
      completed <= completed + 1;
      apb_cycles <= 0;
      if (pwrite) begin
        if (paddr != BASE || pstrb != 4'b0010 || pwdata != 32'h0000a500)
          $fatal(1, "APB write payload or strobe was altered");
        storage[15:8] <= pwdata[15:8];
      end else if (pstrb != 0) $fatal(1, "APB read PSTRB must be zero");
    end
  end

  task automatic read_word(input logic [31:0] address,
                           input logic [1:0] response, input logic [31:0] value);
    araddr = address;
    arvalid = 1;
    do @(posedge clk); while (!arready);
    @(negedge clk);
    arvalid = 0;
    do @(negedge clk); while (!rvalid);
    repeat (5) begin
      if (!rvalid || rid != 2 || !rlast || rresp != response ||
          (response == 0 && rdata !== value))
        $fatal(1, "AXI R held response mismatch: addr=%h resp=%b data=%h", address, rresp, rdata);
      @(negedge clk);
    end
    rready = 1;
    @(negedge clk);
    rready = 0;
    if (rvalid) $fatal(1, "AXI R response repeated");
  endtask

  initial begin
    wait (reset_n);
    @(negedge clk);
    awaddr = BASE;
    awvalid = 1;
    do @(posedge clk); while (!awready);
    @(negedge clk);
    awvalid = 0;
    repeat (2) @(negedge clk);
    wvalid = 1;
    do @(posedge clk); while (!wready);
    @(negedge clk);
    wvalid = 0;
    do @(negedge clk); while (!bvalid);
    repeat (5) begin
      if (!bvalid || bid != 1 || bresp != 0) $fatal(1, "AXI B held response mismatch");
      @(negedge clk);
    end
    bready = 1;
    @(negedge clk);
    bready = 0;
    if (bvalid) $fatal(1, "AXI B response repeated");
    read_word(BASE, 2'b00, 32'h1234a578);
    read_word(BASE + 32'h20, 2'b10, 0);
    read_word(BASE + 32'h3000, 2'b11, 0);
    if (completed != 3 || wait_cycles != 9)
      $fatal(1, "APB scoreboard: completions=%0d wait_cycles=%0d", completed, wait_cycles);
    $display("PASS AXI/APB bridge: APB completions=%0d wait cycles=%0d, AXI B/R backpressure, SLVERR/DECERR",
             completed, wait_cycles);
    done = 1;
  end
endmodule
