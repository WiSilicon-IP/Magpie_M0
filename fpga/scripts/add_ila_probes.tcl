# SPDX-License-Identifier: Apache-2.0
# Copyright (c) 2026 WiSilicon. All rights reserved.
# 在設計中添加 ILA (Integrated Logic Analyzer)

# 使用方法：在 Vivado 中運行
# vivado -source fpga/scripts/add_ila_probes.tcl

# 創建 ILA 核心
set ila_ip [create_ip -name ila -vendor xilinx -library ip -version 6.2 -module_name ila_m0]

# ILA 配置
set_property CONFIG.C_NUM_OF_PROBES 8 $ila_ip
set_property CONFIG.C_INPUT_PIPE_STAGES 0 $ila_ip
set_property CONFIG.C_DATA_DEPTH 2048 $ila_ip
set_property CONFIG.C_ADV_TRIGGER 0 $ila_ip
set_property CONFIG.C_EN_STRG_QUAL 0 $ila_ip

# 設置每個探針的寬度
set_property CONFIG.C_PROBE0_WIDTH 12 $ila_ip   # APB addr
set_property CONFIG.C_PROBE1_WIDTH 32 $ila_ip   # APB write data
set_property CONFIG.C_PROBE2_WIDTH 32 $ila_ip   # APB read data
set_property CONFIG.C_PROBE3_WIDTH 8 $ila_ip    # APB control
set_property CONFIG.C_PROBE4_WIDTH 2 $ila_ip    # UART TX/RX
set_property CONFIG.C_PROBE5_WIDTH 32 $ila_ip   # GPIO out
set_property CONFIG.C_PROBE6_WIDTH 2 $ila_ip    # I2C SDA/SCL
set_property CONFIG.C_PROBE7_WIDTH 8 $ila_ip    # Interrupts

# 生成 IP
generate_target all $ila_ip

puts "INFO: Created ILA with 8 probes (2048 samples depth)"
puts "       Probe0: APB Address (12-bit)"
puts "       Probe1: APB Write Data (32-bit)"
puts "       Probe2: APB Read Data (32-bit)"
puts "       Probe3: APB Control (8-bit)"
puts "       Probe4: UART TX/RX (2-bit)"
puts "       Probe5: GPIO Output (32-bit)"
puts "       Probe6: I2C SDA/SCL (2-bit)"
puts "       Probe7: Interrupt Signals (8-bit)"
