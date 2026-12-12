#!/usr/bin/env python3
# SPDX-License-Identifier: LicenseRef-WiSilicon-Proprietary
# Copyright (c) 2026 WiSilicon. All rights reserved.
# Magpie_M0 — see LICENSE for terms.
"""Magpie_M0 CPU core area in kGE (gate equivalents relative to NAND2).

dc     : Design Compiler + commercial 28 nm standard cells (SVT, SS 0.81 V 125 C), compile_ultra.
         The library setup comes from an external tech file (default: the single *_libs.tcl in Magpie_M1A tech/).
         No foundry library or cell name appears in this repository. Pass the reference NAND2 (X1/D1)
         cell name with --ref-cell. kGE = cell area / reference cell area.

The scope matches ibex's numbers: the core alone (no bus fabric, memories or peripherals), register file included.
  rv32i       single core, RV32IMC_Smrnmi_S (ZICSR M_EXT C_EXT MISALIGN FAST_IRQ RNMI DEBUG_STD = 1)
  rv32i_dcls  dual-core lockstep (2 × rv32i + delay lines + comparator + reset monitor, DELAY=2)

  --rf latch : replace rtl/rv32_rfu.v with dv/perf/area/rv32_rfu_latch.v (area comparison only, same structure as
               ibex's latch register file). Results go to <out>/dc_latch/.

  dv/perf/run_area.py dc --ref-cell <NAND2 D1 cell> [--period 2.0]   (needs dc_shell, a license, and the tech setup)
"""
import argparse
import json
import os
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
CPU_FILES = [ln.strip() for ln in (ROOT / 'dv/soc/files.f').read_text().splitlines()
             if ln.strip().startswith('rtl/') and 'axil2axi4' not in ln]
# magpie_m0_top 使用的組態（RV32IMC_Smrnmi_S：MISALIGN、FAST_IRQ、RNMI、DEBUG_STD；RNMI 向量同 SoC）
_CFG = {'RESET_PC': "32'h0", 'ZICSR': 1, 'M_EXT': 1, 'C_EXT': 1, 'MISALIGN': 1, 'FAST_IRQ': 1, 'RNMI': 1,
        'RNMI_VEC': "32'h0000ff00", 'RNMI_EXC_VEC': "32'h0000ff80", 'DEBUG_STD': 1, 'FETCH_EARLY': 2,
        'LSU_EARLY': 1, 'MUL_CYCLES': 2, 'DIV_EARLY': 1, 'ROM_FAST': 1, 'IBUF': 1}
TOPS = {
    'rv32i': dict(_CFG),
    'rv32i_dcls': dict(_CFG, DELAY=2),
}


def tech_tcl(m1a):
    """製程庫設定檔：Magpie_M1A tech/ 下唯一的 *_libs.tcl（檔名不寫進本 repo）。"""
    c = sorted((m1a / 'tech').glob('*_libs.tcl'))
    if len(c) != 1:
        sys.exit('expected exactly one *_libs.tcl in %s/tech, found %d' % (m1a, len(c)))
    return str(c[0])


def cpu_files(rf):
    if rf == 'ff':
        return CPU_FILES
    return [('dv/perf/area/rv32_rfu_latch.v' if f == 'rtl/rv32_rfu.v' else f) for f in CPU_FILES]


DC_TCL = r'''
source $::env(TECH_TCL)
set_host_options -max_cores 4
# alib 快取（含製程庫衍生資料）寫在 build/，不可留在 repo
set_app_var alib_library_analysis_path [file normalize $::env(OUT)/..]
set_app_var target_library    [phys_corner_dbs ss125 0]
set_app_var link_library      [concat * [phys_corner_dbs ss125 0] dw_foundation.sldb]
set_app_var synthetic_library dw_foundation.sldb
define_design_lib WORK -path ./work
cd $::env(M0_ROOT)
analyze -format verilog -vcs "+incdir+rtl $::env(CPU_FILES)"
# elaborate 會在目前目錄寫 moduleparamid：先回到輸出目錄，避免留在 repo
cd $::env(OUT)
elaborate $::env(TOP) -parameters $::env(PARAMS)
set d [get_object_name [index_collection [get_designs -quiet "$::env(TOP)*"] 0]]
current_design $d
link
uniquify
create_clock -name clk -period $::env(PERIOD) [get_ports clk]
set_clock_uncertainty 0.05 [get_clocks clk]
set _in [remove_from_collection [all_inputs] [get_ports clk]]
set_input_delay  [expr {0.3 * $::env(PERIOD)}] -clock clk $_in
set_output_delay [expr {0.3 * $::env(PERIOD)}] -clock clk [all_outputs]
set_driving_cell -lib_cell $PHYS(drive_cell) $_in
set_load 0.005 [all_outputs]
set_dont_use [get_lib_cells -quiet [join [lmap c $PHYS(dont_use) {format "*/%s" $c}]]]
set_dont_use [get_lib_cells -quiet [join [lmap c $PHYS(dont_use_syn) {format "*/%s" $c}]]]
compile_ultra -no_autoungroup
cd $::env(OUT)
report_area -nosplit > area.rpt
report_qor > qor.rpt
report_timing -max_paths 1 > timing.rpt
set nand2 [get_attribute [index_collection [get_lib_cells */$::env(REF_CELL)] 0] area]
set leaf [get_cells -hier -filter is_hierarchical==false]
set area 0.0; foreach_in_collection c $leaf { set area [expr {$area + [get_attribute $c area]}] }
set wns [get_attribute [get_timing_paths -delay_type max] slack]
set fh [open summary.txt w]
puts $fh "area_um2=[format %.1f $area] nand2_um2=$nand2 kge=[format %.2f [expr {$area/$nand2/1000.0}]] cells=[sizeof_collection $leaf] flops=[sizeof_collection [all_registers]] wns_ns=[format %.3f $wns]"
close $fh
quit
'''


def run_dc(a, out):
    m1a = Path(a.m1a).resolve()
    tcl = out / 'dc_area.tcl'
    tcl.write_text(DC_TCL)
    res = {}
    for top, params in TOPS.items():
        d = out / top
        d.mkdir(parents=True, exist_ok=True)
        env = dict(os.environ, TECH_TCL=tech_tcl(m1a), REF_CELL=a.ref_cell,
                   M0_ROOT=str(ROOT), TOP=top, OUT=str(d), PERIOD=str(a.period),
                   CPU_FILES=' '.join(cpu_files(a.rf)),
                   PARAMS=','.join('%s=>%s' % (k, v) for k, v in params.items()))
        # 製程路徑設定在 Magpie_M1A tech/process.cfg（不在本 repo）
        cmd = 'set -a; . %s/tech/process.cfg; set +a; cd %s && dc_shell -f %s' % (m1a, d, tcl)
        with open(d / 'dc.log', 'w') as log:
            subprocess.run(['bash', '-c', cmd], env=env, stdout=log, stderr=subprocess.STDOUT)
        s = (d / 'summary.txt').read_text() if (d / 'summary.txt').exists() else ''
        kv = dict(x.split('=') for x in s.split())
        if 'kge' not in kv:
            res[top] = {'status': 'FAIL', 'log': str(d / 'dc.log')}
            continue
        res[top] = {'status': 'PASS', 'area_um2': float(kv['area_um2']), 'kge': float(kv['kge']),
                    'cells': int(kv['cells']), 'flops': int(kv['flops']), 'wns_ns': float(kv['wns_ns'])}
        nand2 = float(kv['nand2_um2'])
    first = out / next(iter(TOPS)) / 'dc.log'
    vm = re.search(r'Version\s+([A-Z]-\S+)', first.read_text(errors='replace')) if first.exists() else None
    return {'tool': 'dc', 'version': vm.group(1) if vm else '', 'library': 'commercial 28 nm SVT, SS 0.81 V 125 C',
            'reference_cell': 'NAND2 D1', 'reference_area_um2': locals().get('nand2'),
            'period_ns': a.period, 'results': res}


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument('flow', choices=['dc'])
    ap.add_argument('--period', type=float, default=2.0, help='DC clock period in ns')
    ap.add_argument('--m1a', default=str(ROOT.parent / 'Magpie_M1A'), help='Magpie_M1A checkout (tech/ library setup)')
    ap.add_argument('--ref-cell', help='reference NAND2 X1/D1 cell name in the target library (dc)')
    ap.add_argument('--rf', choices=['ff', 'latch'], default='ff', help='register file (latch: comparison only)')
    ap.add_argument('--out', default='build/perf/area')
    a = ap.parse_args()
    out = (ROOT / a.out / (a.flow + ('_latch' if a.rf == 'latch' else ''))).resolve()
    out.mkdir(parents=True, exist_ok=True)
    if not a.ref_cell:
        ap.error('--ref-cell is required for the dc flow')
    res = run_dc(a, out)
    res['register_file'] = a.rf
    (out / 'area.json').write_text(json.dumps(res, indent=2) + '\n')
    for top, r in res['results'].items():
        print(f"{a.flow:5s} {top:11s} {r['status']}  " + (f"{r['kge']:.2f} kGE  {r['area_um2']:.1f} um2  flops={r['flops']}"
              + (f"  WNS {r['wns_ns']} ns" if 'wns_ns' in r else '') if r['status'] == 'PASS' else r['log']))
    print(f'({out / "area.json"})')
    return 0 if all(r['status'] == 'PASS' for r in res['results'].values()) else 1


if __name__ == '__main__':
    sys.exit(main())
