# SPDX-License-Identifier: Apache-2.0
"""DC-only single-core comparison. Keep all generated collateral under build/."""
import argparse
import json
import os
import re
import subprocess
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from run_area import ROOT, CPU_FILES, TOPS, tech_tcl

DEPTH = {'small': 0, 'balanced': 64, 'performance': 128}
CORNERS = {
    'lvt': ('ss125', 1.5),
    'lvt-tight': ('ss125', 1.0),
    'lvt-ff0': ('ff0', 0.55),
    'svt': ('tt25', 20.0),
    'svt-ssm40': ('ssm40', 20.0),
}


def activity(src, cycles, out):
    """Match the sampled packed vector to the non-clock input bits, MSB first."""
    rtl = (ROOT / 'rtl/rv32i.v').read_text()
    widths = {name: int(msb or 0) + 1 for msb, name in
              re.findall(r'input\s+wire\s+(?:\[(\d+):0\]\s+)?(\w+)', rtl)}
    tb = (ROOT / 'dv/perf/tb_perf.sv').read_text()
    names = re.findall(r'dut\.cpu\.(\w+)', tb.split('pins = {')[1].split('};')[0])
    if sorted(names) != sorted(set(widths) - {'clk'}):
        raise ValueError('Core input list changed')
    pins = [name if widths[name] == 1 else f'{name}[{i}]'
            for name in names for i in reversed(range(widths[name]))]
    log = (src / 'single/sim.log').read_text()
    counts = re.findall(r'^ACT (\d+) (\d+)$', log, re.M)
    if re.findall(r'^SAMPLES (\d+)$', log, re.M) != [str(cycles)]:
        raise ValueError('CoreMark activity window mismatch')
    with (out / 'activity.tcl').open('w') as f:
        for pin, (ones, flips) in zip(pins, counts, strict=True):
            print(f'set_switching_activity -period 20 -static_probability {int(ones)/cycles:.10f} '
                  f'-toggle_rate {int(flips)/cycles:.10f} [get_ports {{{pin}}}]', file=f)


def run(profile):
    depth = DEPTH[profile]
    params = dict(TOPS['rv32i'], FETCH_EARLY=2 if depth else 1, LSU_EARLY=int(bool(depth)),
                  DIV_EARLY=0, IBUF=int(bool(depth)), IBUF_ENTRIES=depth or 8)
    out = ROOT / 'build/ppa' / args.vt / profile
    out.mkdir(parents=True, exist_ok=True)
    corner, period = CORNERS[args.vt]
    env = dict(os.environ, TECH_TCL=tech_tcl(args.m1a), PPA_CORNER=corner,
               PERIOD=str(period), M0_ROOT=str(ROOT), OUT=str(out),
               CPU_FILES=' '.join(CPU_FILES), PARAMS=','.join(f'{k}=>{v}' for k, v in params.items()))
    if args.vt.startswith('svt'):
        src = ROOT / 'build/perf' / profile
        result = json.loads((src / 'coremark.json').read_text())['results']['single']
        if result['status'] != 'PASS':
            raise ValueError(profile)
        if args.saif:
            saif = src / 'single/timed.saif'
            raw = saif.read_text()
            if f"(DURATION {20 * result['cycles']})" not in raw:
                raise ValueError(f'Wrong trace duration for {profile}')
            if depth:
                ibuf = raw.split('(INSTANCE g_ibuf', 1)[1].split('(INSTANCE', 1)[0]
                if ibuf.count(r'(data\[') != depth * 49:
                    raise ValueError(f'Incomplete IBUF SAIF for {profile}')
            env['SAIF'] = str(saif)
        else:
            activity(src, result['cycles'], out)
        env['ACTIVITY'] = str(out / 'activity.tcl')
    script = Path(__file__).with_name('saif.tcl' if args.saif else 'ppa.tcl').resolve()
    cmd = ['bash', '-ec', 'set -a; source "$1"; export LIB_VT="$2"; exec dc_shell -f "$3"',
           'dc', args.m1a / 'tech/process.cfg', args.vt[:3], script]
    logfile = out / ('saif.log' if args.saif else 'dc.log')
    with logfile.open('w') as log:
        subprocess.run(cmd, cwd=out, env=env, stdout=log, stderr=subprocess.STDOUT, check=True)
    log = logfile.read_text()
    if 'Error:' in log or 'PPA_DONE' not in log.splitlines():
        raise RuntimeError(logfile)
    print(profile, (out / 'summary.txt').read_text().strip())


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('vt', choices=CORNERS)
    parser.add_argument('--m1a', type=Path, default=ROOT.parent / 'Magpie_M1A')
    parser.add_argument('--profile', choices=DEPTH)
    parser.add_argument('--saif', action='store_true', help='recalculate SVT power from mapped.ddc and RTL SAIF')
    args = parser.parse_args()
    if args.saif and not args.vt.startswith('svt'):
        parser.error('--saif requires SVT')
    args.m1a = args.m1a.resolve()
    with ThreadPoolExecutor(max_workers=3) as pool:
        list(pool.map(run, [args.profile] if args.profile else DEPTH))
