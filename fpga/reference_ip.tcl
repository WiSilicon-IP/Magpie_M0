# Vivado catalog IP. All generated files live in build/fpga/reference/.
proc reference_pin {name pin direction {width 1}} {
    if {$width > 1} {
        set port [create_bd_port -dir $direction -from [expr {$width-1}] -to 0 $name]
    } else {
        set port [create_bd_port -dir $direction $name]
    }
    connect_bd_net $port [get_bd_pins $pin]
}

proc m0_create_reference_ip {} {
    create_bd_design m0_reference_ip
    set bus [create_bd_cell -type ip -vlnv xilinx.com:ip:smartconnect:1.0 axi]
    set_property -dict {CONFIG.NUM_SI 1 CONFIG.NUM_MI 3} $bus
    set uart [create_bd_cell -type ip -vlnv xilinx.com:ip:axi_uartlite:2.0 uart]
    set_property CONFIG.C_BAUDRATE 115200 $uart
    set iic [create_bd_cell -type ip -vlnv xilinx.com:ip:axi_iic:2.1 iic]
    set apb [create_bd_cell -type ip -vlnv xilinx.com:ip:axi_apb_bridge:3.0 apb]
    set_property -dict {CONFIG.C_APB_NUM_SLAVES 1 CONFIG.C_M_APB_PROTOCOL apb4} $apb

    set master [create_bd_intf_port -mode Slave -vlnv xilinx.com:interface:aximm_rtl:1.0 S_AXI]
    set_property -dict {CONFIG.PROTOCOL AXI4LITE CONFIG.ADDR_WIDTH 32 CONFIG.DATA_WIDTH 32 CONFIG.FREQ_HZ 50000000} $master
    set clk [create_bd_port -dir I -type clk -freq_hz 50000000 clk]
    set_property -dict {CONFIG.FREQ_HZ 50000000 CONFIG.ASSOCIATED_BUSIF S_AXI CONFIG.ASSOCIATED_RESET reset_n} $clk
    set reset [create_bd_port -dir I -type rst reset_n]
    set_property CONFIG.POLARITY ACTIVE_LOW $reset
    connect_bd_net $clk [get_bd_pins {axi/aclk uart/s_axi_aclk iic/s_axi_aclk apb/s_axi_aclk}]
    connect_bd_net $reset [get_bd_pins {axi/aresetn uart/s_axi_aresetn iic/s_axi_aresetn apb/s_axi_aresetn}]
    connect_bd_intf_net $master [get_bd_intf_pins axi/S00_AXI]
    connect_bd_intf_net [get_bd_intf_pins axi/M00_AXI] [get_bd_intf_pins uart/S_AXI]
    connect_bd_intf_net [get_bd_intf_pins axi/M01_AXI] [get_bd_intf_pins iic/S_AXI]
    connect_bd_intf_net [get_bd_intf_pins axi/M02_AXI] [get_bd_intf_pins apb/AXI4_LITE]

    reference_pin uart_rx uart/rx I
    reference_pin uart_tx uart/tx O
    foreach pin {scl_i sda_i} { reference_pin $pin iic/$pin I }
    foreach pin {scl_o scl_t sda_o sda_t} { reference_pin $pin iic/$pin O }
    set apb_port [create_bd_intf_port -mode Master -vlnv xilinx.com:interface:apb_rtl:1.0 M_APB]
    connect_bd_intf_net $apb_port [get_bd_intf_pins apb/APB_M]

    foreach {intf base} {uart/S_AXI 0x40000000 iic/S_AXI 0x40010000} {
        set seg [get_bd_addr_segs -of_objects [get_bd_intf_pins $intf]]
        if {[llength $seg] != 1} { error "Expected one address segment on $intf: $seg" }
        assign_bd_address -offset $base -range 64K -target_address_space [get_bd_addr_spaces S_AXI] $seg
    }
    set apb_seg [get_bd_addr_segs -of_objects [get_bd_intf_ports M_APB]]
    if {[llength $apb_seg] != 1} { error "Expected one external APB segment: $apb_seg" }
    assign_bd_address -offset 0x40020000 -range 64K -target_address_space [get_bd_addr_spaces S_AXI] $apb_seg
    validate_bd_design
    save_bd_design
    set bd [get_files m0_reference_ip.bd]
    set_property synth_checkpoint_mode None $bd
    generate_target all $bd
    return [make_wrapper -files $bd -top]
}
