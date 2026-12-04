set_property -dict {PACKAGE_PIN Y19 IOSTANDARD LVCMOS33 PULLUP true} [get_ports ja_uart_rx]
set_false_path -from [get_ports ja_uart_rx]
