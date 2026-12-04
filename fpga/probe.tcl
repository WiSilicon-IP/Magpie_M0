# Read-only Hardware Manager discovery. This script never programs a device.
set server [expr {[llength $argv] == 0 ? "localhost:3121" : [lindex $argv 0]}]
open_hw_manager
if {[catch {connect_hw_server -url $server} reason]} {
    puts stderr "BLOCKED JTAG hardware server $server: $reason"
    exit 2
}
set matched 0
foreach target [get_hw_targets -quiet] {
    current_hw_target $target
    if {[catch {open_hw_target} reason]} {
        puts stderr "JTAG target $target: $reason"
        continue
    }
    foreach device [get_hw_devices -quiet] {
        set part [get_property PART $device]
        puts "JTAG $target $device $part"
        if {[string match -nocase xc7z020* $part]} { set matched 1 }
    }
    close_hw_target
}
disconnect_hw_server
close_hw_manager
if {!$matched} {
    puts stderr "BLOCKED: no XC7Z020 device on $server"
    exit 2
}
puts "PASS JTAG XC7Z020 visible (verify physical board model separately)"
