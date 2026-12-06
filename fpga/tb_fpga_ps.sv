// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 WiSilicon. All rights reserved.
// PYNQ overlay 核心（m0_pynq_ps_core）的 Verilator 測試：以 AXI4-Lite 模擬 PS 端 m0_pynq_run.py 的操作
// （讀 ID、清 FIFO、放開 reset、輪詢 console 與 STATUS），確認上板前控制區塊與 console 擷取正確。
module tb_fpga_ps;
  logic clk = 0, aresetn = 0;
  always #10 clk = ~clk;   // 50 MHz

  logic [7:0]  awaddr = 0, araddr = 0;
  logic        awvalid = 0, wvalid = 0, bready = 0, arvalid = 0, rready = 0;
  logic [31:0] wdata = 0;
  wire         awready, wready, bvalid, arready, rvalid;
  wire  [1:0]  bresp, rresp;
  wire  [31:0] rdata;
  wire  [3:0]  led;
  wire         uart_tx, pass_led, fail_led, dcls_err, soc_held;

  m0_pynq_ps_core dut (
    .clk(clk), .aresetn(aresetn), .btn_reset(1'b0),
    .s_axi_awaddr(awaddr), .s_axi_awvalid(awvalid), .s_axi_awready(awready),
    .s_axi_wdata(wdata), .s_axi_wstrb(4'hf), .s_axi_wvalid(wvalid), .s_axi_wready(wready),
    .s_axi_bresp(bresp), .s_axi_bvalid(bvalid), .s_axi_bready(bready),
    .s_axi_araddr(araddr), .s_axi_arvalid(arvalid), .s_axi_arready(arready),
    .s_axi_rdata(rdata), .s_axi_rresp(rresp), .s_axi_rvalid(rvalid), .s_axi_rready(rready),
    .uart_rx_pad(1'b1), .uart_tx(uart_tx), .led(led), .pass_led(pass_led), .fail_led(fail_led),
    .dcls_err(dcls_err), .soc_held(soc_held),
    .jtag_tck(1'b0), .jtag_tms(1'b1), .jtag_tdi(1'b0), .jtag_tdo(), .nmi_pad(1'b0));

  task automatic axi_write(input logic [7:0] a, input logic [31:0] d);
    @(negedge clk); awaddr = a; wdata = d; awvalid = 1; wvalid = 1; bready = 1;
    fork
      begin do @(posedge clk); while (!awready); @(negedge clk); awvalid = 0; end
      begin do @(posedge clk); while (!wready);  @(negedge clk); wvalid = 0; end
    join
    do @(posedge clk); while (!bvalid);
    @(negedge clk); bready = 0;
  endtask

  task automatic axi_read(input logic [7:0] a, output logic [31:0] d);
    @(negedge clk); araddr = a; arvalid = 1; rready = 1;
    do @(posedge clk); while (!arready);
    @(negedge clk); arvalid = 0;
    while (!rvalid) @(posedge clk);
    d = rdata;
    @(negedge clk); rready = 0;
  endtask

  initial begin
    logic [31:0] v, st, cyc, alarms;
    string text = "";
    int polls = 0;
`ifdef M0_DCLS
    string expected = "[magpie_m0] DCLS self-test OK, fault injection detected\r\n[magpie_m0] PASS\r\n";
`else
    string expected = "[magpie_m0] PASS\r\n";
`endif
    repeat (5) @(posedge clk);
    aresetn = 1;
    axi_read(8'h00, v);
    if (v != 32'h4D30_5059) $fatal(1, "ID 0x%08h", v);
    axi_read(8'h14, v);
    if (v != 50_000_000) $fatal(1, "CLK_HZ %0d", v);
    if (!soc_held) $fatal(1, "SoC not held in reset after PS reset");
    axi_write(8'h04, 32'h2);          // 保持 reset、清 FIFO
    axi_write(8'h04, 32'h1);          // 放開
    forever begin
      axi_read(8'h0C, v);
      if (v[8]) begin
        text = {text, string'(v[7:0])};
        continue;
      end
      axi_read(8'h08, st);
      if (st[4]) begin                  // 結果已鎖定（韌體先設 LED 再送字）：連續 3 個字元時間沒有新資料才結束
        int idle = 0;
        while (idle < 3 * 10 * 16 * 27) begin
          axi_read(8'h0C, v);
          if (v[8]) begin text = {text, string'(v[7:0])}; idle = 0; end
          else begin repeat (50) @(posedge clk); idle += 56; end
        end
        break;
      end
      if (++polls > 200000) $fatal(1, "timeout: console '%s'", text);
      repeat (50) @(posedge clk);
    end
    axi_read(8'h08, st);
    axi_read(8'h18, cyc);
    axi_read(8'h1C, alarms);
    $display("console: %s", text);
    if (st[0] !== 1'b1 || st[1] !== 1'b0) $fatal(1, "STATUS 0x%08h: PASS LED not set", st);
    if (st[8]) $fatal(1, "console FIFO overflow");
    if (text.len() < expected.len() || text.substr(text.len() - expected.len(), text.len() - 1) != expected)
      $fatal(1, "console tail mismatch: '%s'", text);
`ifdef M0_DCLS
    if (st[3:2] !== 2'b11 || alarms < 1) $fatal(1, "DCLS status 0x%08h alarms=%0d", st, alarms);
    $display("PASS FPGA PS overlay DCLS: console via AXI, PASS LED, dcls_err latched, st_ok=1, alarm edges=%0d, cycles=%0d", alarms, cyc);
`else
    if (st[3:2] !== 2'b00 || alarms != 0) $fatal(1, "single-core DCLS status 0x%08h", st);
    $display("PASS FPGA PS overlay: console via AXI, PASS LED, cycles=%0d", cyc);
`endif
    $finish;
  end
endmodule
