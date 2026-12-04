# SPDX-License-Identifier: LicenseRef-WiSilicon-Proprietary
# Copyright (c) 2026 WiSilicon. All rights reserved.
# Magpie_M0 — see LICENSE for terms. PS block design 流程改寫自 Magpie_M1A fpga/scripts/build.tcl（docs/LICENSE.M1A）。
#
# PYNQ-Z2 PS overlay 建置：PS7 block design + m0_pynq_ctrl + magpie_m0_top。
#   vivado -mode batch -source fpga/build_ps.tcl -tclargs <single|dcls> <outdir>
# 產出（<outdir>）：m0_pynq_z2_ps[_dcls].bit 與同名 .hwh（pynq.Overlay 需要）、reports/、summary.txt。
# 時序未收斂時離開碼 2。
lassign $argv mode outdir
set root [file normalize [file join [file dirname [info script]] ..]]
set part xc7z020clg400-1
set board_part tul.com.tw:pynq-z2:part0:1.0
set top m0_pynq_z2_ps_top
set_param general.maxThreads [expr {[info exists ::env(VIVADO_THREADS)] ? $::env(VIVADO_THREADS) : 2}]
if {$mode eq "dcls"} {
    set image build/dcls/fpga/generated/m0_boot_image.v
    set name m0_pynq_z2_ps_dcls
    set defines {-verilog_define M0_DCLS -verilog_define DCLS_FI}
} elseif {$mode eq "single"} {
    set image build/fpga/generated/m0_boot_image.v
    set name m0_pynq_z2_ps
    set defines {}
} else {
    error "usage: build_ps.tcl single|dcls <outdir>"
}
if {![file exists [file join $root $image]]} { error "board ROM $image missing (make fpga-rom / fpga-dcls-rom)" }
file mkdir $outdir/reports

# ---------------------------------------------------------------- PS block design（in-memory project、global synthesis）
create_project -in_memory -part $part
set_property board_part $board_part [current_project]
set_property target_language Verilog [current_project]
source [file join $root fpga boards pynq_z2_ps bd.tcl]
file delete -force $outdir/bd
set bd [m0_ps_bd $outdir/bd]
set_property synth_checkpoint_mode None $bd
generate_target all $bd
read_verilog [make_wrapper -files $bd -top]

# ---------------------------------------------------------------- M0 sources（dv/soc/files.f，ROM 換成板用韌體）
set fh [open [file join $root dv/soc/files.f] r]
foreach line [split [read $fh] "\n"] {
    set line [string trim $line]
    if {$line eq "" || [string match {//*} $line] || [string match {+incdir+*} $line]} continue
    if {$line eq "build/soc/generated/m0_boot_image.v"} { set line $image }
    read_verilog [file join $root $line]
}
close $fh
read_verilog [list [file join $root fpga rtl m0_pynq_ctrl.v] [file join $root fpga rtl m0_pynq_ps_core.v] \
    [file join $root fpga boards pynq_z2_ps m0_pynq_z2_ps_top.v]]
read_xdc [file join $root fpga boards pynq_z2_ps pynq_z2_ps.xdc]

# ---------------------------------------------------------------- implement
synth_design -top $top -part $part -include_dirs [file join $root rtl/cpu] {*}$defines
if {[llength [get_cells -hier -filter {REF_NAME =~ RAMB*}]] == 0} { error "M0 SRAM did not infer block RAM" }
opt_design
place_design
phys_opt_design
route_design
report_timing_summary -file $outdir/reports/timing_summary.rpt
report_utilization -file $outdir/reports/utilization.rpt
report_drc -file $outdir/reports/drc.rpt

set wns  [get_property SLACK [get_timing_paths -max_paths 1 -setup]]
set whs  [get_property SLACK [get_timing_paths -max_paths 1 -hold]]
set fail [llength [get_timing_paths -max_paths 1 -slack_lesser_than 0 -setup -hold]]
write_bitstream -force $outdir/$name.bit

# PYNQ 的 hwh 解析要求每個位址段都屬於某個 block：移除外部 M_AXI 埠的位址段
# （m0_pynq_run.py 直接以位址 0x4000_0000 對應）。
set hwh [glob -nocomplain $outdir/bd/m0_ps/hw_handoff/*.hwh $outdir/bd/*/hw_handoff/*.hwh]
if {[llength $hwh] == 0} { error "no .hwh produced by the block design" }
set fh [open [lindex $hwh 0]]; set txt [read $fh]; close $fh
set out {}
foreach line [split $txt \n] {
    if {[string match {*<MEMRANGE *INSTANCE="M_AXI"*} $line]} continue
    lappend out $line
}
set fh [open $outdir/$name.hwh w]; puts -nonewline $fh [join $out \n]; close $fh

set f [open $outdir/summary.txt w]
puts $f "design     $name ($mode)"
puts $f "part       $part"
puts $f "WNS        $wns ns"
puts $f "WHS        $whs ns"
puts $f "timing     [expr {$fail ? {VIOLATED} : {MET}}]"
foreach line [split [report_utilization -return_string] \n] {
    if {[regexp {^\|\s*(Slice LUTs|Slice Registers|Block RAM Tile|DSPs)\s*\|} $line]} { puts $f "util       $line" }
}
close $f
puts [read [open $outdir/summary.txt]]
if {$fail} { exit 2 }
