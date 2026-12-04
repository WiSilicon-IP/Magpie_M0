# Run in build/fpga via the M0 Makefile.
set root [file normalize [file join [file dirname [info script]] ..]]
set part xc7z020clg400-1
set top m0_pynq_z2_top
set image build/fpga/generated/m0_boot_image.v
set bitstream m0_pynq_z2.bit
set_param general.maxThreads 2
set mode [lindex $argv 0]
set reference [expr {$mode eq "reference" || $mode eq "reference-sim"}]
# dcls：雙核 lockstep CPU（M0_DCLS）＋驗證用故障注入點（DCLS_FI）＋DCLS 板用韌體
set defines {}
if {$mode eq "dcls"} {
    set image build/dcls/fpga/generated/m0_boot_image.v
    set bitstream m0_pynq_z2_dcls.bit
    set defines {-verilog_define M0_DCLS -verilog_define DCLS_FI}
}
if {$reference} {
    set top m0_pynq_z2_reference_top
    set image build/fpga/reference/generated/m0_boot_image.v
    set bitstream m0_pynq_z2_reference.bit
    create_project -force m0_z2_reference project -part $part
    source [file join $root fpga/reference_ip.tcl]
    add_files -norecurse [m0_create_reference_ip]
    read_verilog -sv [file join $root fpga/reference_driver.sv]
    read_verilog -sv [file join $root fpga/m0_pynq_z2_reference_top.sv]
}

set source_list [open [file join $root dv/soc/files.f] r]
foreach line [split [read $source_list] "\n"] {
    set line [string trim $line]
    if {$line eq "" || [string match {//*} $line] || [string match {+incdir+*} $line]} { continue }
    if {$line eq "build/soc/generated/m0_boot_image.v"} {
        set line $image
    }
    read_verilog [file join $root $line]
}
close $source_list
read_verilog [file join $root fpga/m0_pynq_z2_top.v]
read_xdc [file join $root fpga/pynq_z2.xdc]
if {!$reference} { read_xdc [file join $root fpga/pynq_z2_uart_rx.xdc] }

if {$mode eq "reference-sim"} {
    set_property include_dirs [file join $root rtl/cpu] [get_filesets sources_1]
    set_property top $top [get_filesets sources_1]
    add_files -fileset sim_1 [file join $root fpga/tb_fpga_reference.sv]
    set_property top tb_fpga_reference [get_filesets sim_1]
    launch_simulation -mode behavioral
    run all
    close_sim
    set evidence [open [file join project m0_z2_reference.sim sim_1 behav xsim simulate.log] r]
    set result [read $evidence]
    close $evidence
    if {![string match {*PASS Xilinx AXI SmartConnect*} $result]} {
        error "Xilinx IP interoperability simulation did not pass"
    }
    return
}

synth_design -top $top -part $part -include_dirs [file join $root rtl/cpu] {*}$defines
report_utilization -file post_synth_utilization.rpt
set ram_count [llength [get_cells -hier -filter {REF_NAME =~ RAMB*}]]
if {$ram_count == 0} { error "M0 SRAM did not infer block RAM" }
puts "M0 FPGA: synthesized $ram_count RAMB primitives"
opt_design
place_design
phys_opt_design
route_design
report_utilization -file utilization.rpt
report_timing_summary -file timing_summary.rpt
report_drc -file drc.rpt

foreach delay {max min} {
    set path [get_timing_paths -delay_type $delay -max_paths 1]
    if {[llength $path] == 0} { error "No $delay timing path" }
    set slack [get_property SLACK $path]
    puts "M0 FPGA: $delay slack $slack ns"
    if {$slack < 0} { error "50 MHz timing failed: $delay slack $slack ns" }
}
write_bitstream -force $bitstream
puts "PASS M0 FPGA bitstream: $bitstream"
