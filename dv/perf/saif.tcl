# SPDX-License-Identifier: Apache-2.0
source $::env(TECH_TCL)
set db [phys_corner_dbs $::env(PPA_CORNER) 0]
set_app_var target_library $db
set_app_var link_library [concat * $db dw_foundation.sldb]
read_ddc mapped.ddc
link
read_saif -input $::env(SAIF) -instance_name tb_perf/dut/cpu -auto_map_names
report_saif -hierarchy > annotation.rpt
report_power > saif_power.rpt
report_power -hierarchy > saif_hier.rpt
puts PPA_DONE
quit
