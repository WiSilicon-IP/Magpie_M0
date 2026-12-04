// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 WiSilicon. All rights reserved.
// Magpie_M0 GPIO 環回模型

module m0_gpio_loopback (
    input  clk,
    input  rst_n,
    input  [31:0] gpio_out,  // M0 GPIO 輸出
    input  [31:0] gpio_oe,   // M0 GPIO 輸出使能
    output [31:0] gpio_in    // M0 GPIO 輸入
);

// GPIO 環回映射
// 配對：gpio_out[i] → gpio_in[i+1] (當 gpio_oe[i] 為 1)
//
// 應用場景：
// gpio_out[0] → gpio_in[1]  (LED 0 → 測試點 1)
// gpio_out[2] → gpio_in[3]  (LED 2 → 測試點 3)
// gpio_out[4] → gpio_in[5]  (GPIO 4 → 測試點 5)
// gpio_out[6] → gpio_in[7]  (GPIO 6 → 測試點 7)

assign gpio_in[1]  = gpio_out[0] & gpio_oe[0];
assign gpio_in[3]  = gpio_out[2] & gpio_oe[2];
assign gpio_in[5]  = gpio_out[4] & gpio_oe[4];
assign gpio_in[7]  = gpio_out[6] & gpio_oe[6];
assign gpio_in[9]  = gpio_out[8] & gpio_oe[8];
assign gpio_in[11] = gpio_out[10] & gpio_oe[10];
assign gpio_in[13] = gpio_out[12] & gpio_oe[12];
assign gpio_in[15] = gpio_out[14] & gpio_oe[14];

// 其他 GPIO 輸入為 0 (或保持未使用)
assign gpio_in[0]  = 1'b0;
assign gpio_in[2]  = 1'b0;
assign gpio_in[4]  = 1'b0;
assign gpio_in[6]  = 1'b0;
assign gpio_in[8]  = 1'b0;
assign gpio_in[10] = 1'b0;
assign gpio_in[12] = 1'b0;
assign gpio_in[14] = 1'b0;
assign gpio_in[31:16] = 16'b0;  // 高位位元未使用

endmodule
