// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 WiSilicon. All rights reserved.
// ---------------------------------------------------------------------------
// m0_pynq_ctrl.v -- 讓 PYNQ Linux（Zynq PS，M_AXI_GP0）控制 M0 SoC 並讀取其 UART 輸出。
// 架構沿用 Magpie_M1A 的 PYNQ overlay 做法：PS 與 SoC 同一個時脈。
//
// 暫存器（byte offset，32-bit）：
//   0x00 ID       RO  0x4D30_5059（"M0PY"）
//   0x04 CTRL     RW  [0] run：1 = 放開 SoC reset（reset 值 0 = 保持）
//                     [1] rx_clear：寫 1 清空 console FIFO（自動歸零）
//   0x08 STATUS   RO  [0] pass LED（GPIO[8]）  [1] fail LED（GPIO[9]）
//                     [2] dcls_err  [3] dcls_st_ok  [4] 結果已鎖定（pass 或 fail 出現過）
//                     [8] console FIFO 溢位  [15:12] GPIO[3:0]（LD0–LD3）
//   0x0C RXDATA   RO  讀一次取出一個 byte：[8] 有效、[7:0] 資料
//   0x10 RXCOUNT  RO  FIFO 內等待的 byte 數
//   0x14 CLK_HZ   RO  SoC／AXI 時脈頻率（參數）
//   0x18 CYCLES   RO  run 拉高到 pass/fail 第一次出現的 cycle 數（之後凍結；未出現則持續計數）
//   0x1C ALARMS   RO  run 期間 dcls_err 上升沿次數（飽和）
// Console：8N1、BAUD，接收 SoC uart_tx 存入 FIFO_BYTES 深的 FIFO。
// ---------------------------------------------------------------------------
`default_nettype none
module m0_pynq_ctrl #(
    parameter integer CLK_HZ     = 50_000_000,
    parameter integer BAUD       = 115_200,
    parameter integer FIFO_BYTES = 1024
) (
    input  wire        clk,
    input  wire        rst_n,
    // AXI4-Lite slave
    input  wire [7:0]  s_axi_awaddr,
    input  wire        s_axi_awvalid,
    output reg         s_axi_awready,
    input  wire [31:0] s_axi_wdata,
    input  wire [3:0]  s_axi_wstrb,
    input  wire        s_axi_wvalid,
    output reg         s_axi_wready,
    output wire [1:0]  s_axi_bresp,
    output reg         s_axi_bvalid,
    input  wire        s_axi_bready,
    input  wire [7:0]  s_axi_araddr,
    input  wire        s_axi_arvalid,
    output reg         s_axi_arready,
    output reg  [31:0] s_axi_rdata,
    output wire [1:0]  s_axi_rresp,
    output reg         s_axi_rvalid,
    input  wire        s_axi_rready,
    // SoC
    output wire        soc_run,
    input  wire        soc_uart_tx,
    input  wire        pass_led,
    input  wire        fail_led,
    input  wire        dcls_err,
    input  wire        dcls_st_ok,
    input  wire [3:0]  leds
);
    localparam integer DIV = (CLK_HZ + BAUD / 2) / BAUD;   // 每 bit 的 clock 數
    localparam integer FW  = $clog2(FIFO_BYTES);
    assign s_axi_bresp = 2'b00;
    assign s_axi_rresp = 2'b00;

    // ------------------------------------------------------------ SoC 狀態同步（SoC 與 AXI 同時脈，仍打一拍避免長路徑）
    reg pass_q, fail_q, err_q, err_d, ok_q;
    reg [3:0] led_q;
    always @(posedge clk) begin
        pass_q <= pass_led; fail_q <= fail_led; err_q <= dcls_err; err_d <= err_q; ok_q <= dcls_st_ok; led_q <= leds;
    end

    // ------------------------------------------------------------ console 接收（SoC TX）
    reg [2:0]  rx_sync;
    always @(posedge clk) rx_sync <= {rx_sync[1:0], soc_uart_tx};
    wire       rxd = rx_sync[2];
    reg [15:0] rx_cnt;
    reg [3:0]  rx_bit;
    reg [7:0]  rx_sh;
    reg        rx_busy, rx_stb;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            rx_busy <= 1'b0; rx_cnt <= 16'd0; rx_bit <= 4'd0; rx_sh <= 8'd0; rx_stb <= 1'b0;
        end else begin
            rx_stb <= 1'b0;
            if (!rx_busy) begin
                if (!rxd) begin rx_busy <= 1'b1; rx_cnt <= DIV / 2; rx_bit <= 4'd0; end
            end else if (rx_cnt != 16'd0) begin
                rx_cnt <= rx_cnt - 16'd1;
            end else begin
                rx_cnt <= DIV - 1;
                rx_bit <= rx_bit + 4'd1;
                if (rx_bit == 4'd0) begin
                    if (rxd) rx_busy <= 1'b0;                 // 假起始位元
                end else if (rx_bit <= 4'd8) begin
                    rx_sh <= {rxd, rx_sh[7:1]};
                end else begin                                // 停止位元
                    rx_busy <= 1'b0;
                    rx_stb  <= rxd;
                end
            end
        end
    end

    // ------------------------------------------------------------ console FIFO
    reg [7:0]  fifo [0:FIFO_BYTES-1];
    reg [FW:0] wp, rp;
    wire [FW:0] count = wp - rp;
    wire       full  = (count == FIFO_BYTES[FW:0]);
    wire       empty = (count == {(FW+1){1'b0}});
    always @(posedge clk) if (rx_stb && !full) fifo[wp[FW-1:0]] <= rx_sh;
    wire [7:0] fifo_head = fifo[rp[FW-1:0]];

    // ------------------------------------------------------------ 暫存器與 AXI4-Lite
    reg        run_q, ovf, done;
    reg [31:0] cycles, alarms;
    reg        aw_have, w_have;
    reg [7:0]  awaddr_q;
    reg [31:0] wdata_q;
    reg [3:0]  wstrb_q;
    assign soc_run = run_q;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            s_axi_awready <= 1'b0; s_axi_wready <= 1'b0; s_axi_bvalid <= 1'b0;
            s_axi_arready <= 1'b0; s_axi_rvalid <= 1'b0; s_axi_rdata <= 32'd0;
            aw_have <= 1'b0; w_have <= 1'b0; awaddr_q <= 8'd0; wdata_q <= 32'd0; wstrb_q <= 4'd0;
            run_q <= 1'b0; ovf <= 1'b0; done <= 1'b0; cycles <= 32'd0; alarms <= 32'd0;
            wp <= {(FW+1){1'b0}}; rp <= {(FW+1){1'b0}};
        end else begin
            // 量測：run 期間計數，pass/fail 第一次出現即凍結
            if (run_q && !done) begin
                if (pass_q || fail_q) done <= 1'b1;
                else if (cycles != 32'hFFFF_FFFF) cycles <= cycles + 32'd1;
            end
            if (run_q && err_q && !err_d && alarms != 32'hFFFF_FFFF) alarms <= alarms + 32'd1;
            if (rx_stb) begin
                if (full) ovf <= 1'b1; else wp <= wp + 1'b1;
            end
            // 寫入：位址與資料通道各自接收
            s_axi_awready <= !aw_have && s_axi_awvalid && !s_axi_awready;
            s_axi_wready  <= !w_have  && s_axi_wvalid  && !s_axi_wready;
            if (s_axi_awready && s_axi_awvalid) begin aw_have <= 1'b1; awaddr_q <= s_axi_awaddr; end
            if (s_axi_wready && s_axi_wvalid)   begin w_have <= 1'b1; wdata_q <= s_axi_wdata; wstrb_q <= s_axi_wstrb; end
            if (aw_have && w_have && !s_axi_bvalid) begin
                aw_have <= 1'b0; w_have <= 1'b0; s_axi_bvalid <= 1'b1;
                if (awaddr_q[7:2] == 6'h01 && wstrb_q[0]) begin
                    if (wdata_q[0] && !run_q) begin cycles <= 32'd0; alarms <= 32'd0; done <= 1'b0; end
                    run_q <= wdata_q[0];
                    if (wdata_q[1]) begin rp <= wp + {{FW{1'b0}}, rx_stb && !full}; ovf <= 1'b0; end
                end
            end
            if (s_axi_bvalid && s_axi_bready) s_axi_bvalid <= 1'b0;
            // 讀取
            s_axi_arready <= !s_axi_arready && !s_axi_rvalid && s_axi_arvalid;
            if (s_axi_arready && s_axi_arvalid) begin
                s_axi_rvalid <= 1'b1;
                case (s_axi_araddr[7:2])
                    6'h00: s_axi_rdata <= 32'h4D30_5059;
                    6'h01: s_axi_rdata <= {31'd0, run_q};
                    6'h02: s_axi_rdata <= {16'd0, led_q, 3'd0, ovf, 3'd0, done, ok_q, err_q, fail_q, pass_q};
                    6'h03: begin
                        s_axi_rdata <= {23'd0, !empty, empty ? 8'd0 : fifo_head};
                        if (!empty) rp <= rp + 1'b1;
                    end
                    6'h04: s_axi_rdata <= {{(31 - FW){1'b0}}, count};
                    6'h05: s_axi_rdata <= CLK_HZ;
                    6'h06: s_axi_rdata <= cycles;
                    6'h07: s_axi_rdata <= alarms;
                    default: s_axi_rdata <= 32'd0;
                endcase
            end
            if (s_axi_rvalid && s_axi_rready) s_axi_rvalid <= 1'b0;
        end
    end
endmodule
`default_nettype wire
