# SPDX-License-Identifier: Apache-2.0
"""Generate RTL SAIF for the same firmware and timed interval as run_coremark."""
import json
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]


def trace(profile):
    src = ROOT / 'build/perf' / profile
    data = json.loads((src / 'coremark.json').read_text())['results']['single']
    if data['status'] != 'PASS':
        raise ValueError(profile)
    out = src / 'single'
    obj = out / 'trace'
    subprocess.run(['verilator', '--binary', '--timing', '--trace-saif', '--trace-depth', '5',
                    '--trace-max-array', '128', '--trace-max-width', '8192',
                    '-O3', '-Wno-fatal', '-Wno-lint', '-Wno-style', '--top-module', 'tb_perf',
                    '--Mdir', obj, '-j', '4', '-Idv/soc', '-Irtl', '+define+PERF_TRACE',
                    '+define+PERF_' + profile.upper(), '-f', out / 'files.f', 'dv/perf/tb_perf.sv'],
                   cwd=ROOT, check=True)
    sim = subprocess.run([obj / 'Vtb_perf'], cwd=out, check=True, text=True, capture_output=True)
    cycles = data['cycles']
    if f'SAMPLES {cycles}' not in sim.stdout.splitlines():
        raise ValueError('CoreMark window mismatch')
    normalize(out, cycles)


def normalize(out, cycles):
    # Verilator accrues the pre-dump interval as T0.
    raw = (out / 'core.saif').read_text()
    duration = int(re.search(r'\(DURATION (\d+)\)', raw)[1])
    window = 20 * cycles
    offset = duration - window
    if offset != min(map(int, re.findall(r'\(T0 (\d+)\)', raw))):
        raise ValueError('Unexpected SAIF time origin')
    raw = raw.replace(f'(DURATION {duration})', f'(DURATION {window})')
    raw = re.sub(r'\(T0 (\d+)\)', lambda m: f'(T0 {int(m[1]) - offset})', raw)
    # The testbench clock is 20 simulation ticks. DC uses a 20 ns period.
    raw = re.sub(r'\(TIMESCALE [^)]+\)', '(TIMESCALE 1 ns)', raw)
    raw = raw.replace('(PROGRAM_NAME "Verilator")', '''(DESIGN )
(DATE "")
(VENDOR "Verilator")
(PROGRAM_NAME "Verilator")
(VERSION "5")''')
    # DC requires escaping unpacked array subscripts as well as packed ones.
    raw = re.sub(r'(?<!\\)([\[\]])', r'\\\1', raw)
    (out / 'timed.saif').write_text(raw)


if __name__ == '__main__':
    trace(sys.argv[1])
