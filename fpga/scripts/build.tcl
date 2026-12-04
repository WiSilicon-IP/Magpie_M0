# SPDX-License-Identifier: LicenseRef-WiSilicon-Proprietary
# Copyright (c) 2026 WiSilicon. All rights reserved.
# Magpie_M0 — see LICENSE for terms.
#
# Non-project Vivado build of Magpie M0 for one board.
#   vivado -mode batch -source fpga/scripts/build.tcl -tclargs <board> <outdir> <clk_div>
# <board>      pynq_z2 (fpga/boards/<board>/<board>_top.v and <board>.xdc, board.tcl)
# <clk_div>    MMCM output divider (default 20 for 50 MHz)
# Products in <outdir>: m0_<board>.bit, routed.dcp
# reports/{timing_summary,utilization,clock_utilization,drc}.rpt, summary.txt
# Exit status 2 if timing is not met.

lassign $argv board outdir clk_div
if {$clk_div eq ""} { set clk_div 20 }
if {$outdir eq ""} { set outdir "build/fpga" }

set_param general.maxThreads [expr {[info exists ::env(VIVADO_THREADS)] ? $::env(VIVADO_THREADS) : 2}]
set root [file normalize [file join [file dirname [info script]] .. ..]]

# Load board configuration
source [file join $root fpga boards $board board.tcl]
file mkdir $outdir/reports

# Create in-memory project
create_project -in_memory -part $part
set_property target_language Verilog [current_project]

# Source file list (generic RTL + board-specific top)
source [file join $root fpga scripts filelist.tcl]
lassign [magpie_fpga_filelist $root] srcs incdirs

# Add RTL sources
foreach src $srcs {
  read_verilog -sv $src
}

# Add include directories
set_property include_dirs $incdirs [get_filesets sources_1]

# Add board-specific top module
read_verilog -sv [file join $root fpga boards $board ${board}_top.v]
read_xdc [file join $root fpga boards $board $board.xdc]

# Synthesis
synth_design -top $top -part $part -include_dirs $incdirs -generic CLK_DIV=$clk_div

# Synthesis reports
report_utilization -file $outdir/reports/synth_utilization.rpt
report_clock_utilization -file $outdir/reports/clock_utilization.rpt

# Optimize, place, and route
opt_design
place_design
phys_opt_design
route_design

# Post-implementation reports
report_utilization -file $outdir/reports/utilization.rpt
report_timing_summary -file $outdir/reports/timing_summary.rpt
report_drc -file $outdir/reports/drc.rpt

# Check timing
set timing_path [get_timing_paths -delay_type max -max_paths 1]
if {[llength $timing_path] == 0} {
  puts "ERROR: No timing path found"
  exit 2
}
set slack [get_property SLACK $timing_path]
puts "M0 FPGA max slack: $slack ns"
if {$slack < 0} {
  puts "TIMING FAILED: slack=$slack ns"
  exit 2
}

# Write outputs
write_checkpoint -force $outdir/routed.dcp
write_bitstream -force $outdir/m0_${board}.bit

puts "PASS: M0 FPGA bitstream: $outdir/m0_${board}.bit (slack=$slack ns)"
