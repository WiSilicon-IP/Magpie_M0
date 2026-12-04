# SPDX-License-Identifier: Apache-2.0
# 創建完整的 M0 環回驗證設計

# 設置項目
set project_name "m0_loopback"
set part "xc7z020clg400-1"

# 創建項目
create_project -force $project_name . -part $part

# 設置設計目錄
set_property ip_repo_paths [list fpga/boards/pynq_z2] [current_project]
update_ip_catalog

# 添加 M0 核心源文件
read_verilog -sv rtl/def.vh
read_verilog -sv rtl/rfu.v
read_verilog -sv rtl/alu.v
read_verilog -sv rtl/idu.v
read_verilog -sv rtl/ifu.v
read_verilog -sv rtl/lsu.v
read_verilog -sv rtl/csr.v
read_verilog -sv rtl/mul.v
read_verilog -sv rtl/div.v
read_verilog -sv rtl/forward.v
read_verilog -sv rtl/hazard.v
read_verilog -sv rtl/bp.v
read_verilog -sv rtl/ras.v
read_verilog -sv rtl/bp_fa.v
read_verilog -sv rtl/fetch.v
read_verilog -sv rtl/ibus_pipe2legacy.v
read_verilog -sv rtl/cdec.v
read_verilog -sv rtl/core.v
read_verilog -sv rtl/cpu_m1_top.v
read_verilog -sv rtl/axil_bridge.v
read_verilog -sv rtl/cpu_m1_axil_top.v

# 添加 SOC 文件
read_verilog -sv rtl/soc/axil_bootrom.v
read_verilog -sv rtl/soc/axil_dp_bram.v

# 添加 PYNQ-Z2 頂層
read_verilog -sv fpga/boards/pynq_z2/pynq_z2_top.v

# 添加環回模型
read_verilog -sv fpga/rtl/m0_uart_loopback.v
read_verilog -sv fpga/rtl/m0_gpio_loopback.v
read_verilog -sv fpga/rtl/m0_i2c_loopback.v
read_verilog -sv fpga/rtl/m0_spi_loopback.v

# 添加約束
read_xdc fpga/boards/pynq_z2/pynq_z2.xdc

# 設置頂層
set_property top m0_pynq_z2_top [current_fileset]

# 添加 ILA (邏輯分析)
source fpga/scripts/add_ila_probes.tcl

# 綜合
synth_design -top m0_pynq_z2_top -part $part -include_dirs rtl/cpu

# 優化
opt_design

# 佈局
place_design

# 物理優化
phys_opt_design

# 佈線
route_design

# 生成報告
report_utilization -file "post_route_utilization.rpt"
report_timing_summary -file "post_route_timing.rpt"
report_drc -file "post_route_drc.rpt"

# 寫入比特流
write_bitstream -force "m0_loopback.bit"

puts "INFO: Design complete!"
puts "Bitstream: m0_loopback.bit"
puts "Report: post_route_utilization.rpt, post_route_timing.rpt, post_route_drc.rpt"
