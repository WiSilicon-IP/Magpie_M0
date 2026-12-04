# SPDX-License-Identifier: Apache-2.0
# Copyright (c) 2026 WiSilicon. All rights reserved.
# 在 M0 頂層中添加環回模型

# 使用方法：在 build.tcl 中調用此腳本
# source fpga/scripts/add_loopback_models.tcl

# 添加環回模型源文件
read_verilog -sv fpga/rtl/m0_uart_loopback.v
read_verilog -sv fpga/rtl/m0_gpio_loopback.v
read_verilog -sv fpga/rtl/m0_i2c_loopback.v
read_verilog -sv fpga/rtl/m0_spi_loopback.v

puts "INFO: Added loopback models for UART, GPIO, I2C, SPI"
