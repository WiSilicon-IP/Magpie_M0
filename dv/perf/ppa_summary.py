# SPDX-License-Identifier: Apache-2.0
"""Validate DC and CoreMark runs and export a library-independent CSV."""
import csv
import json
import re
from run_ppa import CORNERS, DEPTH, ROOT

BUILD = ROOT / 'build'


def power(report, label):
    value, unit = re.search(label + r'\s*=\s*([\d.e+-]+)\s*(\w+)', report).groups()
    return float(value) * {'nW': 0.001, 'uW': 1, 'mW': 1000}[unit]


def rows():
    for profile in DEPTH:
        sim = json.loads((BUILD / 'perf' / profile / 'coremark.json').read_text())
        single, dual = (sim['results'][key] for key in ('single', 'dcls'))
        if single != dual or single['status'] != 'PASS' or sim['profile'] != profile:
            raise ValueError(f'CoreMark mismatch for {profile}')
        for run, (corner, _) in CORNERS.items():
            d = BUILD / 'ppa' / run / profile
            svt = run.startswith('svt')
            for name in (['dc.log', 'saif.log'] if svt else ['dc.log']):
                log = (d / name).read_text()
                if 'Error:' in log or 'PPA_DONE' not in log.splitlines():
                    raise ValueError(d / name)
            summary = (d / 'summary.txt').read_text().splitlines()
            period, mhz, slack = [float(item.split('=')[1]) for item in summary[-1].split()]
            if slack < 0 or (not svt and float(summary[0].split('slack=')[1]) >= 0):
                raise ValueError(d / 'summary.txt')
            area = float(re.search(r'Total cell area:\s+(\S+)', (d / 'area.rpt').read_text())[1])
            violations = int(re.search(r'Nets With Violations:\s+(\d+)', (d / 'qor.rpt').read_text())[1])
            row = dict(profile=profile, run=run, corner=corner, cycles=single['cycles'],
                       cm_mhz=single['coremark_per_mhz'], period_ns=period, MHz=round(mhz, 2),
                       slack_ns=slack, cell_um2=round(area, 2), drc_nets=violations,
                       dynamic_uW='', leakage_uW='', total_uW='', nJ_per_iteration='', annotated_nets_pct='')
            if svt:
                report = (d / 'saif_power.rpt').read_text()
                annotation = (d / 'annotation.rpt').read_text()
                if not re.search(r'Ports\s+\d+\(100.00%\)', annotation):
                    raise ValueError(d / 'annotation.rpt')
                dyn = power(report, 'Total Dynamic Power')
                leak = power(report, 'Cell Leakage Power')
                energy = (dyn + leak) * single['cycles'] / (mhz * 1000 * single['iterations'])
                row.update(dynamic_uW=dyn, leakage_uW=leak, total_uW=round(dyn+leak, 4),
                           nJ_per_iteration=round(energy, 2),
                           annotated_nets_pct=re.search(r'Nets\s+\d+\(([\d.]+)%', annotation)[1])
            yield row


if __name__ == '__main__':
    results = list(rows())
    output = BUILD / 'ppa/summary.csv'
    with output.open('w', newline='') as f:
        writer = csv.DictWriter(f, fieldnames=results[0], lineterminator='\n')
        writer.writeheader()
        writer.writerows(results)
    print(output.read_text())
