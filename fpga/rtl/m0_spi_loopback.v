// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 WiSilicon. All rights reserved.
// Magpie_M0 SPI 環回模型

module m0_spi_loopback_simple (
    input  clk,
    input  rst_n,
    // SPI 主設備信號
    input  spi_clk,
    input  spi_mosi,
    input  spi_cs,
    output spi_miso
);

// 最簡單的環回：MOSI → MISO（無移位，無狀態機）
// 測試 1：檢查 MOSI 是否在 MISO 上看到

assign spi_miso = spi_mosi;

endmodule

// 更實用的版本：8 位移位寄存器
module m0_spi_loopback_shift (
    input  clk,
    input  rst_n,
    // SPI 主設備信號
    input  spi_clk,
    input  spi_mosi,
    input  spi_cs,
    output spi_miso,
    // 調試輸出
    output [7:0] tx_data,
    output [7:0] rx_data
);

reg [7:0] tx_shift = 8'h55;  // 傳輸數據 (0101_0101)
reg [7:0] rx_shift;
reg [2:0] bit_count;
reg spi_clk_r;

always @(posedge clk or negedge rst_n)
    if (!rst_n) begin
        bit_count <= 0;
        rx_shift <= 0;
        spi_clk_r <= 0;
    end else begin
        spi_clk_r <= spi_clk;

        if (spi_cs) begin
            bit_count <= 0;  // CS 高時復位
        end else if (spi_clk & ~spi_clk_r) begin  // SPI_CLK 上升邊緣
            rx_shift <= {rx_shift[6:0], spi_mosi};  // 收集 MOSI
            bit_count <= bit_count + 1;

            // 每 8 位重新載入傳輸數據
            if (bit_count == 7) begin
                tx_shift <= rx_shift;  // 環回：收到的作為下一個傳輸
            end
        end
    end

// MISO 輸出 (MSB 優先)
assign spi_miso = tx_shift[7];
assign tx_data = tx_shift;
assign rx_data = rx_shift;

endmodule

// SPI 完整環回從設備（可配置）
module m0_spi_loopback_slave (
    input  clk,
    input  rst_n,
    // SPI 介面
    input  spi_clk,
    input  spi_mosi,
    input  spi_cs,
    output spi_miso,
    // 配置
    input  [7:0] tx_data,
    output [7:0] rx_data,
    output rx_valid
);

reg [7:0] tx_shift;
reg [7:0] rx_shift;
reg [2:0] bit_count;
reg spi_clk_r;
reg spi_cs_r;

always @(posedge clk or negedge rst_n)
    if (!rst_n) begin
        bit_count <= 0;
        rx_shift <= 0;
        tx_shift <= 8'hA5;  // 默認傳輸值
        spi_clk_r <= 0;
        spi_cs_r <= 1;
    end else begin
        spi_clk_r <= spi_clk;
        spi_cs_r <= spi_cs;

        // CS 下降沿：準備傳輸
        if (spi_cs_r & ~spi_cs) begin
            bit_count <= 0;
            tx_shift <= tx_data;
        end

        // CS 上升沿：交易完成
        if (~spi_cs_r & spi_cs) begin
            bit_count <= 0;
        end

        // SPI_CLK 上升邊緣：移位
        if (~spi_cs & spi_clk & ~spi_clk_r) begin
            rx_shift <= {rx_shift[6:0], spi_mosi};
            tx_shift <= {tx_shift[6:0], 1'b0};
            bit_count <= bit_count + 1;
        end
    end

// 輸出
assign spi_miso = tx_shift[7];
assign rx_data = rx_shift;
assign rx_valid = ~spi_cs & spi_cs_r & (bit_count == 0);  // CS 上升邊緣

endmodule
