# SPDX-License-Identifier: LicenseRef-WiSilicon-Proprietary
# Copyright (c) 2026 WiSilicon. All rights reserved.
# Magpie_M0 — see LICENSE for terms.
#
# Return {srcs incdirs} for Vivado synthesis
proc magpie_fpga_filelist {root} {
  set srcs [list]
  set incdirs [list]

  # RTL sources from dv/soc/files.f
  set source_list [open [file join $root dv/soc/files.f] r]
  foreach line [split [read $source_list] "\n"] {
    set line [string trim $line]
    if {$line eq "" || [string match {//*} $line]} { continue }
    if {[string match {+incdir+*} $line]} {
      lappend incdirs [file join $root [string range $line 8 end]]
    } else {
      if {$line eq "build/soc/generated/m0_boot_image.v"} {
        set line build/fpga/generated/m0_boot_image.v
      }
      lappend srcs [file join $root $line]
    }
  }
  close $source_list

  return [list $srcs $incdirs]
}
