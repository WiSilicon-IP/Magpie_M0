#!/usr/bin/python3.12
# SPDX-License-Identifier: Apache-2.0
# Copyright (c) 2026 WiSilicon. All rights reserved.
"""hsr_check.py -- HSR／DFMEA／AoU 的屬性與追溯檢查（靜態，不跑模擬）。

  hsr_check.py [--root DIR]      離開碼：0 無 ERROR、1 有 ERROR

規則（ERROR 會讓 fusa/verify.py 判 BLOCKED；WARN 只列出）：
  HC-01 需求 ID 唯一，必要欄位齊全（id text block status kind asil methods）
  HC-02 安全目標有 ASIL；需求引用的安全目標存在
  HC-03 ASIL 一致：未宣告分解時，需求 ASIL 等於所屬安全目標的最高 ASIL；沒有安全目標時為 QM
  HC-04 分配元件：block 中每個名稱都是 rtl/、soc/rtl/、ip/ 內實際存在的 module
  HC-05 kind 合法；kind=metric 時 target 必須是 assumed_target 的鍵
  HC-06 驗證方法合法；ASIL ≥ B 的安全機制需求必須含 fault_injection，或以 fi_exempt 說明理由
  HC-07 狀態一致：implemented 必須有驗證案例；planned 不得列驗證案例
  HC-08 驗證案例存在於 fusa/verify.py
  HC-09 雙向追溯：每條需求至少被一列 DFMEA 引用；每列 DFMEA 至少引用一條需求或一條 AoU；引用都要存在
  HC-10 AoU 的 related 都是存在的需求
  HC-11 DFMEA 列的驗證案例應屬於它所引用需求的驗證案例（WARN）
  HC-12 assumed_target 不得低於 ISO 26262-5 對該 ASIL 的指標門檻（fusa/metrics.py ISO_TARGETS）
"""
import argparse
import re
import sys
from pathlib import Path

import yaml

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
from metrics import ASIL_ORDER, ISO_TARGETS  # noqa: E402

KINDS = {'mechanism', 'metric', 'config'}
METHODS = {'requirements_test', 'fault_injection', 'analysis', 'inspection', 'formal'}
REQUIRED = ('id', 'text', 'block', 'status', 'kind', 'asil', 'methods')


def rtl_modules(root):
    mods = set()
    for f in (path for folder in ('rtl', 'soc/rtl', 'ip') for path in (root / folder).rglob('*.v')):
        mods.update(re.findall(r'(?m)^\s*module\s+(\w+)', f.read_text(errors='replace')))
    return mods


def check(root, case_ids=None):
    """回傳 [(rule, severity, where, message)]。case_ids=None 時從 fusa/verify.py 讀取。"""
    fusa = root / 'fusa'
    hsr = yaml.safe_load((fusa / 'hsr.yaml').read_text())
    dfmea = yaml.safe_load((fusa / 'dfmea.yaml').read_text())
    aou = yaml.safe_load((fusa / 'aou.yaml').read_text())
    if case_ids is None:
        import verify  # noqa: E402  只取案例清單（與本檔同目錄）
        case_ids = {c[0] for c in verify.CASES}
    out = []

    def f(rule, where, msg, sev='ERROR'):
        out.append((rule, sev, where, msg))

    sgs = {g['id']: g for g in hsr.get('safety_goals', [])}
    for g in sgs.values():
        if g.get('asil') not in ASIL_ORDER:
            f('HC-02', g['id'], '安全目標沒有合法的 ASIL')
    reqs, seen = hsr.get('requirements', []), set()
    modules = rtl_modules(root)
    target = hsr.get('assumed_target', {})
    for r in reqs:
        rid = r.get('id', '?')
        miss = [k for k in REQUIRED if k not in r or r[k] in (None, '')]
        if miss:
            f('HC-01', rid, '缺少欄位：' + ', '.join(miss))
        if rid in seen:
            f('HC-01', rid, '需求 ID 重複')
        seen.add(rid)
        bad_sg = [s for s in r.get('sg', []) if s not in sgs]
        if bad_sg:
            f('HC-02', rid, '引用不存在的安全目標：' + ', '.join(bad_sg))
        asil = r.get('asil')
        if asil not in ASIL_ORDER:
            f('HC-03', rid, 'ASIL %r 不合法' % asil)
        elif not r.get('decomposed'):
            want = max((sgs[s]['asil'] for s in r.get('sg', []) if s in sgs and sgs[s].get('asil') in ASIL_ORDER),
                       key=ASIL_ORDER.index, default='QM')
            if asil != want:
                f('HC-03', rid, 'ASIL %s 與安全目標的 %s 不一致（未宣告分解）' % (asil, want))
        for name in [x.strip() for x in str(r.get('block', '')).split('/') if x.strip()]:
            if name not in modules:
                f('HC-04', rid, 'block 的 %s 不是 rtl/、soc/rtl/、ip/ 內的 module' % name)
        kind = r.get('kind')
        if kind not in KINDS:
            f('HC-05', rid, 'kind %r 不合法' % kind)
        elif kind == 'metric' and r.get('target') not in target:
            f('HC-05', rid, 'metric 需求的 target %r 不在 assumed_target' % r.get('target'))
        methods = r.get('methods') or []
        if set(methods) - METHODS:
            f('HC-06', rid, '未知的驗證方法：' + ', '.join(sorted(set(methods) - METHODS)))
        if (kind == 'mechanism' and asil in ASIL_ORDER and ASIL_ORDER.index(asil) >= ASIL_ORDER.index('B')
                and 'fault_injection' not in methods and not r.get('fi_exempt')):
            f('HC-06', rid, 'ASIL %s 安全機制需求未含 fault_injection，也沒有 fi_exempt 理由' % asil)
        cases = r.get('verify') or []
        if r.get('status') == 'implemented' and not cases:
            f('HC-07', rid, 'implemented 但沒有驗證案例')
        if r.get('status') == 'planned' and cases:
            f('HC-07', rid, 'planned 卻列了驗證案例')
        for c in cases:
            if c not in case_ids:
                f('HC-08', rid, '驗證案例 %s 不存在' % c)
    req_ids = {r.get('id') for r in reqs}
    aou_ids = {a['id'] for a in aou.get('aou', [])}
    cited = set()
    case_of = {r.get('id'): set(r.get('verify') or []) for r in reqs}
    for row in dfmea.get('rows', []):
        h, a = row.get('hsr') or [], row.get('aou') or []
        cited.update(h)
        if not h and not a:
            f('HC-09', row['id'], 'DFMEA 列沒有引用任何需求或 AoU')
        for x in h:
            if x not in req_ids:
                f('HC-09', row['id'], '引用不存在的需求 %s' % x)
        for x in a:
            if x not in aou_ids:
                f('HC-09', row['id'], '引用不存在的 AoU %s' % x)
        allowed = set().union(*[case_of.get(x, set()) for x in h]) if h else set()
        for c in row.get('cases') or []:
            if c not in case_ids:
                f('HC-08', row['id'], '驗證案例 %s 不存在' % c)
            elif c not in allowed:
                f('HC-11', row['id'], '案例 %s 不屬於所引用需求的驗證案例' % c, 'WARN')
    for rid in sorted(req_ids - cited):
        f('HC-09', rid, '需求沒有被任何 DFMEA 列引用（孤兒）')
    for a in aou.get('aou', []):
        for x in a.get('related') or []:
            if x not in req_ids:
                f('HC-10', a['id'], 'related 引用不存在的需求 %s' % x)
    goal = target.get('asil')
    iso = ISO_TARGETS.get(goal)
    if goal not in ASIL_ORDER:
        f('HC-12', 'assumed_target', 'asil %r 不合法' % goal)
    elif iso:
        for key, iso_key in (('spfm_min', 'spfm'), ('lfm_min', 'lfm')):
            if key in target and target[key] < iso[iso_key]:
                f('HC-12', 'assumed_target', '%s=%s 低於 ISO 26262-5 ASIL %s 門檻 %s'
                  % (key, target[key], goal, iso[iso_key]))
        if 'pmhf_max_fit' in target and target['pmhf_max_fit'] > iso['pmhf_fit']:
            f('HC-12', 'assumed_target', 'pmhf_max_fit 高於 ISO 26262-5 ASIL %s 門檻 %s FIT' % (goal, iso['pmhf_fit']))
    return out


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument('--root', default=str(HERE.parent))
    a = ap.parse_args()
    res = check(Path(a.root))
    for rule, sev, where, msg in res:
        print('%-5s %s %-18s %s' % (sev, rule, where, msg))
    n = sum(1 for x in res if x[1] == 'ERROR')
    print('%s HSR 檢查：%d ERROR、%d WARN' % ('FAIL' if n else 'PASS', n, len(res) - n))
    return 1 if n else 0


if __name__ == '__main__':
    sys.exit(main())
