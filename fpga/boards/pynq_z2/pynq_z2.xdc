# PYNQ-Z2 locations cross-checked against Magpie_M1A fpga/boards/pynq_z2.
set_property -dict {PACKAGE_PIN H16 IOSTANDARD LVCMOS33} [get_ports sysclk]
create_clock -name sysclk -period 8.000 [get_ports sysclk]
set_property -dict {PACKAGE_PIN D19 IOSTANDARD LVCMOS33} [get_ports reset_button]
set_property -dict {PACKAGE_PIN Y19 IOSTANDARD LVCMOS33 PULLUP true} [get_ports ja_uart_rx]
set_property -dict {PACKAGE_PIN Y18 IOSTANDARD LVCMOS33} [get_ports ja_uart_tx]
set_property -dict {PACKAGE_PIN R14 IOSTANDARD LVCMOS33} [get_ports {led[0]}]
set_property -dict {PACKAGE_PIN P14 IOSTANDARD LVCMOS33} [get_ports {led[1]}]
set_property -dict {PACKAGE_PIN N16 IOSTANDARD LVCMOS33} [get_ports {led[2]}]
set_property -dict {PACKAGE_PIN M14 IOSTANDARD LVCMOS33} [get_ports {led[3]}]
set_property -dict {PACKAGE_PIN G17 IOSTANDARD LVCMOS33} [get_ports pass_led]
set_property -dict {PACKAGE_PIN N15 IOSTANDARD LVCMOS33} [get_ports fail_led]

set_false_path -from [get_ports reset_button]
set_false_path -from [get_ports ja_uart_rx]
set_false_path -to [get_ports {led[*] pass_led fail_led ja_uart_tx}]
# PMOD JB：JTAG 除錯埠與外部 NMI。腳位依 TUL PYNQ-Z2 官方 board file
# （Vivado XilinxBoardStore boards/TUL/pynq-z2/A.0/1.0/part0_pins.xml：JB1 W14、JB2 Y14、JB3 T11、JB4 T10、JB7 V16，
#  與 PYNQ-Z2 master XDC「Pmodb」段 jb[0..4] 相同）。JA 已用於 UART（Y18／Y19）。
# DTM 在 SoC 時脈域以 2-FF 取樣 TCK／TMS／TDI（f_clk 50 MHz → TCK 須 <= 6.25 MHz），TDO 由 clk 域暫存器輸出，
# 因此 JTAG 腳不是時脈，不宣告 I/O 時序。TMS／TDI 上拉、TCK 下拉（IEEE 1149.1 建議值），NMI 下拉（未接時不觸發）。
set_property -dict {PACKAGE_PIN W14 IOSTANDARD LVCMOS33 PULLDOWN true} [get_ports jb_tck]
set_property -dict {PACKAGE_PIN Y14 IOSTANDARD LVCMOS33 PULLUP true}   [get_ports jb_tms]
set_property -dict {PACKAGE_PIN T11 IOSTANDARD LVCMOS33 PULLUP true}   [get_ports jb_tdi]
set_property -dict {PACKAGE_PIN T10 IOSTANDARD LVCMOS33}               [get_ports jb_tdo]
set_property -dict {PACKAGE_PIN V16 IOSTANDARD LVCMOS33 PULLDOWN true} [get_ports jb_nmi]
set_false_path -from [get_ports {jb_tck jb_tms jb_tdi jb_nmi}]
set_false_path -to   [get_ports jb_tdo]

set_property CFGBVS VCCO [current_design]
set_property CONFIG_VOLTAGE 3.3 [current_design]
