#!/usr/bin/python3.12
# SPDX-License-Identifier: Apache-2.0
# Copyright (c) 2026 WiSilicon. All rights reserved.
"""run_dcls.py -- M0 DCLS（雙核 lockstep）SoC 驗證與故障注入。

步驟（全部 PASS 才算 PASS）：
  1. baseline   以 M0_DCLS 建置 SoC 模擬並跑完整 SoC 測試：dcls_err 不得出現，cycle 數須與單核相同
  2. self-test  比較器自測 8 次：每次 1-cycle 告警脈衝、st_ok=1、SoC 測試不受影響
  3. directed   定向故障：main/shadow PC 翻轉必須告警；DCLS 延遲線暫態故障須告警且可清除恢復
  4. campaign   隨機 SEU（main/shadow 各 12 類暫存器 + 兩條延遲線，固定亂數種子）：
                漏抓（silent：無告警但 SoC 功能失敗）與誤報必須為 0
  5. fpga       FPGA 板用 ROM（DCLS 韌體、DCLS_FI）模擬：韌體經 GPIO 觸發自測與故障注入並讀回告警

輸出：build/dcls/summary.json、build/dcls/campaign.csv、build/dcls/dcls.log
"""
import argparse
import collections
import concurrent.futures as cf
import csv
import json
import os
import random
import re
import statistics
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
OUT = ROOT / 'build' / 'dcls'
SIM = OUT / 'soc' / 'obj' / 'Vtb_m0'
PY = sys.executable

CORE_TARGETS = [  # (名稱, 位寬)；索引即 tb 的 fi_tgt
    ('pc_q', 32), ('ir_q', 32), ('state_q', 3), ('maddr_q', 32), ('mwdata_q', 32), ('mwstrb_q', 4),
    ('regfile', 31 * 32), ('mtvec', 30), ('mepc', 30), ('mcause', 32), ('mscratch', 32), ('muldiv acc', 64)]
CORES = {0: 'main', 1: 'shadow', 2: 'dly_out', 3: 'dly_in'}
LINE_WIDTH = {2: 187, 3: 129}
OK_RESULTS = {'detected', 'recovered', 'masked', 'latent'}


def sim(args, cwd=OUT / 'soc', timeout=120):
    r = subprocess.run([str(SIM), *args], cwd=cwd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                       universal_newlines=True, timeout=timeout)
    return r.returncode, r.stdout


def fi_run(spec):
    core, tgt, bit, cycle, recover = spec
    args = ['+fi_core=%d' % core, '+fi_tgt=%d' % tgt, '+fi_bit=%d' % bit, '+fi_cycle=%d' % cycle]
    if recover:
        args.append('+fi_recover=1')
    try:
        rc, out = sim(args)
    except subprocess.TimeoutExpired:
        return dict(core=core, tgt=tgt, bit=bit, cycle=cycle, result='error', detail='host timeout')
    m = re.search(r'^FI_RESULT (\w+)(.*)$', out, re.M)
    inj = re.search(r'^FI_INJECT .*before=(\w+)$', out, re.M)
    aft = re.search(r'^FI_AFTER after=(\w+)$', out, re.M)
    res = dict(core=core, tgt=tgt, bit=bit, cycle=cycle, result=m.group(1) if m else 'error',
               detail=(m.group(2).strip() if m else out.strip().splitlines()[-1:] and out.strip().splitlines()[-1]),
               before=inj.group(1) if inj else '', after=aft.group(1) if aft else '')
    lat = re.search(r'latency=(\d+)', res['detail'])
    res['latency'] = int(lat.group(1)) if lat else None
    if m and inj is None and res['result'] != 'not_injected':
        res['result'], res['detail'] = 'error', 'no FI_INJECT line'
    return res


def tname(core, tgt):
    return CORE_TARGETS[tgt][0] if core in (0, 1) else ('main→cmp' if core == 2 else '→shadow')


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument('--per-target', type=int, default=25, help='隨機 SEU：每個 (core, 暫存器) 的注入次數')
    ap.add_argument('--seed', type=int, default=20261204)
    ap.add_argument('--jobs', type=int, default=min(16, os.cpu_count() or 4))
    ap.add_argument('--skip-fpga', action='store_true')
    a = ap.parse_args()
    OUT.mkdir(parents=True, exist_ok=True)
    log = open(OUT / 'dcls.log', 'w', encoding='utf-8')
    steps, status = [], 'PASS'

    def step(name, ok, detail):
        nonlocal status
        steps.append(dict(name=name, status='PASS' if ok else 'FAIL', detail=detail))
        print('%s %-9s %s' % ('PASS' if ok else 'FAIL', name, detail), file=log, flush=True)
        print('%s %-9s %s' % ('PASS' if ok else 'FAIL', name, detail))
        if not ok:
            status = 'FAIL'

    # 1. baseline（同時建置模擬器）
    r = subprocess.run([PY, 'dv/soc/run_trial.py', '--dcls'], cwd=ROOT, stdout=subprocess.PIPE,
                       stderr=subprocess.STDOUT, universal_newlines=True)
    base = json.loads((OUT / 'soc' / 'summary.json').read_text())
    single = {}
    if (ROOT / 'build/soc/summary.json').exists():
        single = json.loads((ROOT / 'build/soc/summary.json').read_text())
    cy = lambda d: int(re.search(r'cycles=(\d+)', d.get('detail', '')).group(1)) if re.search(r'cycles=(\d+)', d.get('detail', '')) else None
    same = cy(base) is not None and (not single or cy(base) == cy(single))
    step('baseline', base['status'] == 'PASS' and same,
         '%s；cycles DCLS=%s、單核=%s' % (base.get('detail', r.stdout.strip()[-200:]), cy(base), cy(single) if single else '未執行'))
    if base['status'] != 'PASS' or not SIM.exists():
        return finish(status, steps, {}, [], log)

    # 2. self-test
    rc, out = sim(['+st=8'])
    m = re.search(r'^PASS DCLS self-test: .*$', out, re.M)
    step('self-test', rc == 0 and bool(m), m.group(0)[5:] if m else (out.strip().splitlines() or [''])[-1])

    # 3. directed
    directed = [
        ('main PC bit 3 @500', (0, 0, 3, 500, 0), {'detected'}),
        ('shadow PC bit 3 @500', (1, 0, 3, 500, 0), {'detected'}),
        ('main PC bit 12 @2500', (0, 0, 12, 2500, 0), {'detected'}),
        ('shadow PC bit 12 @2500', (1, 0, 12, 2500, 0), {'detected'}),
        ('延遲線暫態 i_araddr[0] @900，清除後恢復', (2, 0, 155, 900, 1), {'recovered'}),
        ('延遲線暫態 d_awvalid @1500，清除後恢復', (2, 0, 77, 1500, 1), {'recovered'}),
    ]
    dres = []
    for name, spec, want in directed:
        res = fi_run(spec)
        res['name'] = name
        dres.append(res)
        print('  directed %-36s %s %s' % (name, res['result'], res['detail']), file=log, flush=True)
    bad = [d for d, (_, _, want) in zip(dres, directed) if d['result'] not in want]
    step('directed', not bad, '%d/%d 符合預期%s' % (len(dres) - len(bad), len(dres),
                                               '；不符：' + '、'.join('%s=%s' % (d['name'], d['result']) for d in bad) if bad else ''))

    # 4. random campaign
    rng = random.Random(a.seed)
    base_cycles = cy(base) or 3691
    specs = []
    for core in (0, 1):
        for tgt, (_, w) in enumerate(CORE_TARGETS):
            for _ in range(a.per_target):
                specs.append((core, tgt, rng.randrange(w), rng.randrange(20, base_cycles - 50), 0))
    for core in (2, 3):
        for _ in range(a.per_target * 2):
            specs.append((core, 0, rng.randrange(LINE_WIDTH[core]), rng.randrange(20, base_cycles - 50), 0))
    with cf.ThreadPoolExecutor(a.jobs) as ex:
        runs = list(ex.map(fi_run, specs))
    with open(OUT / 'campaign.csv', 'w', newline='') as f:
        w = csv.DictWriter(f, ['core', 'target', 'bit', 'cycle', 'result', 'latency', 'before', 'after', 'detail'])
        w.writeheader()
        for r_ in runs:
            w.writerow(dict(core=CORES[r_['core']], target=tname(r_['core'], r_['tgt']), bit=r_['bit'],
                            cycle=r_['cycle'], result=r_['result'], latency=r_['latency'], before=r_['before'],
                            after=r_['after'], detail=r_['detail']))
    cnt = collections.Counter(r_['result'] for r_ in runs)
    table = collections.OrderedDict()
    for r_ in runs:
        k = (CORES[r_['core']], tname(r_['core'], r_['tgt']))
        t = table.setdefault(k, collections.Counter())
        t[r_['result']] += 1
        t['n'] += 1
    lat = [r_['latency'] for r_ in runs if r_['result'] == 'detected' and r_['latency'] is not None]
    lat_s = ('%d / %d / %d' % (min(lat), statistics.median(lat), max(lat))) if lat else '—'
    unexpected = {k: v for k, v in cnt.items() if k not in OK_RESULTS}
    for (c, t), v in table.items():
        print('  campaign %-8s %-12s n=%-3d detected=%-3d masked=%-3d latent=%-3d other=%d' % (
            c, t, v['n'], v['detected'], v['masked'], v['latent'],
            v['n'] - v['detected'] - v['masked'] - v['latent']), file=log)
    step('campaign', not unexpected and cnt['detected'] > 0,
         '%d 次 SEU：detected %d、masked %d、latent %d、silent %d、false_alarm %d、error %d；偵測延遲 min/median/max = %s cycles'
         % (len(runs), cnt['detected'], cnt['masked'], cnt['latent'], cnt['silent'], cnt['false_alarm'],
            cnt['error'] + cnt['not_injected'] + cnt['clear_failed'] + cnt['realarm'], lat_s))

    # 5. FPGA ROM（DCLS 韌體 + DCLS_FI）
    if not a.skip_fpga:
        subprocess.run([PY, 'dv/soc/run_trial.py', '--fpga', '--dcls'], cwd=ROOT,
                       stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        fs = json.loads((OUT / 'fpga' / 'summary.json').read_text())
        d = next((c for c in fs.get('checks', []) if c.startswith('PASS FPGA DCLS')), fs.get('detail', ''))
        rom = next((c for c in fs.get('checks', []) if c.startswith('PASS FPGA ROM')), '')
        step('fpga', fs['status'] == 'PASS', (d[5:] if d.startswith('PASS ') else d) +
             ('；' + rom[5:] if rom else ''))

    campaign = dict(seed=a.seed, per_target=a.per_target, runs=len(runs), counts=dict(cnt),
                    latency=dict(min=min(lat), median=statistics.median(lat), max=max(lat)) if lat else None,
                    by_target=[dict(core=c, target=t, n=v['n'], detected=v['detected'], masked=v['masked'],
                                    latent=v['latent'], other=v['n'] - v['detected'] - v['masked'] - v['latent'])
                               for (c, t), v in table.items()])
    return finish(status, steps, campaign, dres, log)


def finish(status, steps, campaign, directed, log):
    s = dict(status=status, top='magpie_m0_top (M0_DCLS)', config='RV32IMC_S rv32i_dcls DELAY=2, 187 compared outputs',
             steps=steps, campaign=campaign,
             directed=[dict(name=d['name'], result=d['result'], detail=d['detail']) for d in directed],
             detail='; '.join('%s %s' % (x['name'], x['status']) for x in steps))
    (OUT / 'summary.json').write_text(json.dumps(s, indent=2, ensure_ascii=False) + '\n')
    log.close()
    print('%s DCLS (%s)' % (status, OUT / 'summary.json'))
    return 0 if status == 'PASS' else 1


if __name__ == '__main__':
    sys.exit(main())
