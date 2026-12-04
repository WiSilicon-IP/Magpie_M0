// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 WiSilicon. All rights reserved.
// Magpie_M0 I2C 環回模型 - 簡化版

module m0_i2c_loopback_simple (
    input  clk,
    input  rst_n,
    // I2C 介面（開集輸出）
    inout  scl_io,
    inout  sda_io,
    // 內部信號（調試用）
    output scl_in, scl_out,
    output sda_in, sda_out
);

// I2C 是開集輸出（Open Drain），只能拉低不能拉高
// 在環回配置中，我們假設有外部上拉電阻
// Master 寫入 → 這裡不進行任何操作（環回是被動的）
// 對於測試，可以將信號直接環回

// 簡化版本：直接連接 (無 I2C 狀態機)
assign scl_in = scl_io;
assign sda_in = sda_io;
assign scl_io = scl_out ? 1'bz : 1'b0;  // 開集輸出模擬
assign sda_io = sda_out ? 1'bz : 1'b0;

// 對於環回，SDA 和 SCL 應該由上拉電阻維持高電平
// Master 和 Slave 都寫入 0 時，線路為低
assign scl_out = 1'b1;  // 不拉低（允許 Master 控制）
assign sda_out = 1'b1;  // 不拉低（允許 Master 控制）

endmodule

// 更完整的版本（可選）：I2C 從設備環回
module m0_i2c_loopback_slave (
    input  clk,
    input  rst_n,
    inout  scl_io,
    inout  sda_io,
    // 狀態指示（調試用）
    output [7:0] slave_addr,
    output [7:0] data_rx,
    output data_valid
);

// 狀態機定義
localparam S_IDLE = 0, S_ADDR = 1, S_RW = 2, S_ACK_ADDR = 3;
localparam S_DATA = 4, S_ACK_DATA = 5, S_STOP = 6;

reg [2:0] state, next_state;
reg [2:0] bit_count;
reg [7:0] shift_reg;
reg scl_r, sda_r;
reg scl_prev, sda_prev;
wire scl_in = scl_io;
wire sda_in = sda_io;

// START 條件檢測：SDA 下降邊緣而 SCL 為高
wire start_cond = scl_in & ~sda_in & (sda_r & ~sda_in);

// STOP 條件檢測：SDA 上升邊緣而 SCL 為高
wire stop_cond = scl_in & sda_in & (~sda_r & sda_in);

always @(posedge clk or negedge rst_n)
    if (!rst_n) begin
        state <= S_IDLE;
        scl_r <= 1'b1;
        sda_r <= 1'b1;
    end else begin
        scl_r <= scl_in;
        sda_r <= sda_in;

        case (state)
            S_IDLE: begin
                if (start_cond) begin
                    state <= S_ADDR;
                    bit_count <= 0;
                end
            end

            S_ADDR: begin
                // 收集 7 位地址 + 1 位 R/W
                if (scl_in & ~scl_r) begin  // SCL 上升邊緣
                    shift_reg <= {shift_reg[6:0], sda_in};
                    bit_count <= bit_count + 1;
                    if (bit_count == 7) begin
                        state <= S_ACK_ADDR;
                    end
                end
            end

            S_ACK_ADDR: begin
                // 假設地址匹配，發送 ACK (拉低 SDA)
                if (scl_in & ~scl_r) begin
                    state <= S_DATA;
                    bit_count <= 0;
                end
            end

            S_DATA: begin
                // 收集 8 位數據
                if (scl_in & ~scl_r) begin
                    shift_reg <= {shift_reg[6:0], sda_in};
                    bit_count <= bit_count + 1;
                    if (bit_count == 7) begin
                        state <= S_ACK_DATA;
                    end
                end
            end

            S_ACK_DATA: begin
                // 發送 ACK (拉低 SDA)
                if (scl_in & ~scl_r) begin
                    state <= S_STOP;  // 等待 STOP
                end
            end

            S_STOP: begin
                if (stop_cond) begin
                    state <= S_IDLE;
                end
            end

            default:
                state <= S_IDLE;
        endcase
    end

// 輸出
assign slave_addr = shift_reg;
assign data_rx = shift_reg;
assign data_valid = (state == S_ACK_DATA);

// I2C 開集輸出模擬
// ACK 時拉低 SDA
assign scl_io = 1'bz;  // 一直高阻（由上拉和 Master 控制）
assign sda_io = (state == S_ACK_ADDR || state == S_ACK_DATA) ? 1'b0 : 1'bz;

endmodule
