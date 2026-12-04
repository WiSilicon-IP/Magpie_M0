# SPDX-License-Identifier: LicenseRef-WiSilicon-Proprietary
# Copyright (c) 2026 WiSilicon. All rights reserved.
# Magpie_M0 — see LICENSE for terms.
# PYNQ-Z2（xc7z020clg400-1）m0_pynq_z2_ps_top 腳位；PS7 腳位由板子預設產生。
# 腳位與 fpga/pynq_z2.xdc、Magpie_M1A fpga/boards/pynq_z2_ps 一致。
set_property -dict {PACKAGE_PIN D19 IOSTANDARD LVCMOS33} [get_ports btn_reset]
set_property -dict {PACKAGE_PIN R14 IOSTANDARD LVCMOS33} [get_ports {led[0]}]
set_property -dict {PACKAGE_PIN P14 IOSTANDARD LVCMOS33} [get_ports {led[1]}]
set_property -dict {PACKAGE_PIN N16 IOSTANDARD LVCMOS33} [get_ports {led[2]}]
set_property -dict {PACKAGE_PIN M14 IOSTANDARD LVCMOS33} [get_ports {led[3]}]
# LD4：G = PASS、R = FAIL、B = DCLS 告警；LD5：R = SoC 保持在 reset
set_property -dict {PACKAGE_PIN G17 IOSTANDARD LVCMOS33} [get_ports led4_g]
set_property -dict {PACKAGE_PIN N15 IOSTANDARD LVCMOS33} [get_ports led4_r]
set_property -dict {PACKAGE_PIN L15 IOSTANDARD LVCMOS33} [get_ports led4_b]
set_property -dict {PACKAGE_PIN M15 IOSTANDARD LVCMOS33} [get_ports led5_r]
# PMOD JA：SoC UART 同時送到 JA1，可另接外部 USB-UART 觀察；JA2 為 RX（板用韌體使用內部 loopback）
set_property -dict {PACKAGE_PIN Y18 IOSTANDARD LVCMOS33} [get_ports ja_uart_tx]
set_property -dict {PACKAGE_PIN Y19 IOSTANDARD LVCMOS33 PULLUP true} [get_ports ja_uart_rx]

# 板上 I/O 速度很慢且與 SoC 時脈非同步（按鈕、LED、UART 115200），不宣告 I/O 時序。
set_false_path -from [get_ports {btn_reset ja_uart_rx}]
set_false_path -to   [get_ports {led[*] led4_* led5_r ja_uart_tx}]
set_property CFGBVS VCCO [current_design]
set_property CONFIG_VOLTAGE 3.3 [current_design]
