// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 WiSilicon. All rights reserved.
// Magpie_M0 UART 環回模型

module m0_uart_loopback (
    input  clk,
    input  rst_n,
    input  uart_rx,
    output uart_tx
);

// 最簡單的環回：直接連接
// UART TX → UART RX (通過此模塊)

assign uart_tx = uart_rx;

endmodule

// 可選：增加 1 級管線以降低時鐘延遲
module m0_uart_loopback_pipelined (
    input  clk,
    input  rst_n,
    input  uart_rx,
    output uart_tx
);

reg uart_rx_q;

always @(posedge clk or negedge rst_n)
    if (!rst_n)
        uart_rx_q <= 1'b1;  // 空閒狀態
    else
        uart_rx_q <= uart_rx;

assign uart_tx = uart_rx_q;

endmodule
