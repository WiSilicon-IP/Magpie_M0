# SPDX-License-Identifier: Apache-2.0
source $::env(TECH_TCL)
set_host_options -max_cores 4
set_app_var alib_library_analysis_path $::env(OUT)
set fast [expr {$::env(LIB_VT) eq "lvt"}]
set corner $::env(PPA_CORNER)
set db [phys_corner_dbs $corner 0]
set_app_var target_library $db
set_app_var link_library [concat * $db dw_foundation.sldb]
set_app_var synthetic_library dw_foundation.sldb
define_design_lib WORK -path ./work
cd $::env(M0_ROOT)
analyze -format verilog -vcs "+incdir+rtl $::env(CPU_FILES)"
cd $::env(OUT)
elaborate rv32i -parameters $::env(PARAMS)
link
uniquify
proc constrain {ns} {
    create_clock -name clk -period $ns [get_ports clk]
    set_clock_uncertainty 0.05 [get_clocks clk]
    set_input_delay [expr {0.3*$ns}] -clock clk [remove_from_collection [all_inputs] [get_ports clk]]
    set_output_delay [expr {0.3*$ns}] -clock clk [all_outputs]
}
proc slack {} {
    return [get_attribute [get_timing_paths -delay_type max] slack]
}
constrain $::env(PERIOD)
set drive $PHYS(drive_cell)
if {$fast} { append drive LVT }
set_driving_cell -lib_cell $drive [remove_from_collection [all_inputs] [get_ports clk]]
set_load 0.005 [all_outputs]
foreach group {dont_use dont_use_syn} {
    set_dont_use [get_lib_cells -quiet [join [lmap c $PHYS($group) {format "*/%s" $c}]]]
}
if {$fast} {
    compile_ultra -no_autoungroup
} else {
    source $::env(ACTIVITY)
    compile_ultra -no_autoungroup -gate_clock
}
write -format ddc -hierarchy -output mapped.ddc
report_area -nosplit > area.rpt
report_qor > qor.rpt
set f [open summary.txt w]
if {$fast} {
    # Search the mapped netlist, scaling both interface budgets at every step.
    set lo 10
    set hi 1000
    while {$hi-$lo > 1} {
        set mid [expr {($hi+$lo)/2}]
        constrain [expr {$mid/100.0}]
        if {[slack] >= 0} { set hi $mid } else { set lo $mid }
    }
    constrain [expr {$lo/100.0}]
    puts $f "fail_ns=[expr {$lo/100.0}] slack=[slack]"
    if {[slack] >= 0} { error "no failing bound" }
    set period [expr {$hi/100.0}]
    constrain $period
} else {
    set period 20.0
    report_clock_gating > gating.rpt
    report_power -hierarchy > power_hier.rpt
    report_power > power.rpt
}
puts $f "period_ns=$period MHz=[expr {1000.0/$period}] slack=[slack]"
close $f
report_timing -max_paths 5 -significant_digits 4 > timing.rpt
if {[slack] >= 0} { puts PPA_DONE }
quit
