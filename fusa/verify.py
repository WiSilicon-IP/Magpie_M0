#!/usr/bin/python3.12
# SPDX-License-Identifier: Apache-2.0
# Copyright (c) 2026 WiSilicon. All rights reserved.
"""verify.py -- Magpie_M0 DCLS FuSa 指定案例驗證（P1），產生可追溯的證據。

  verify.py run     [--rev REV | --worktree] [--out DIR] [--jobs N]
  verify.py publish --run DIR        把正式（--rev）結果複製到 fusa/evidence/dcls/ 並更新 fusa/evidence.yaml
  verify.py check                    核對 fusa/evidence.yaml 的雜湊，並確認設計自證據 commit 後未變更

run 流程：
  1. 匯出原始碼：--rev（預設 HEAD）以 git archive 匯出固定 commit 的 rtl/ ip/ soc/rtl/ dv/ fusa/（正式證據）；
     --worktree 複製工作目錄（開發用，formal=false，不可 publish）。
  2. 在匯出目錄內建 ROM（dv/soc/run_trial.py --rom-only），以 Verilator 建兩個模擬器：
     DCLS（+define+M0_DCLS）與單核，頂層皆為 fusa/probe/fusa_dcls_probe.sv 的 fusa_dcls_top。
  2b. fusa/hsr_check.py 檢查 HSR／DFMEA／AoU 的屬性與追溯；有 ERROR 即 BLOCKED。
  3. 執行 hsr.yaml 列出的案例與兩組對照組；probe 只輸出 FUSA_* 觀察，判定在本檔依 hsr.yaml params。
  4. 輸出 verify.json（commit、工具版本、所有輸入與 log 的 sha256、逐案觀察與判定、HSR 彙整）。

判定：PASS / FAIL（觀察到違反需求）/ BLOCKED（無法判定：建置失敗、故障未命中、觀察不完整）。
對照組（control）必須得到預期的 FAIL／BLOCKED，用來證明判定邏輯會拒絕錯誤的結果；對照組不作為需求證據。
離開碼：0 PASS、1 FAIL、2 BLOCKED。本工具不做安全認證或核准宣告。
"""
import argparse
import concurrent.futures as cf
import datetime
import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
import tarfile
from pathlib import Path

import yaml

ROOT = Path(__file__).resolve().parents[1]
PATHS = ['rtl', 'ip', 'soc/rtl', 'dv', 'fusa', 'docs/LICENSE.M1A']   # 匯出的設計範圍（LICENSE.M1A 供 IP manifest 檢查）
DESIGN_PATHS = ['rtl', 'ip', 'soc/rtl', 'dv/soc', 'dv/cpu', 'fusa/probe', 'fusa/verify.py', 'fusa/hsr_check.py', 'fusa/metrics.py',
                'fusa/hsr.yaml', 'fusa/dfmea.yaml', 'fusa/aou.yaml']   # check：證據 commit 之後不得變更
EVID_DIR = ROOT / 'fusa' / 'evidence' / 'dcls'
EVID_YAML = ROOT / 'fusa' / 'evidence.yaml'
BENCH = ['dv/soc/tb_m0.sv', 'dv/soc/tb_m0_bridge.sv', 'dv/soc/tb_m0_xbar.sv', 'fusa/probe/fusa_dcls_probe.sv']

# (案例 ID, 模擬器, plusargs, 判定類型)
CASES = [('baseline', 'dcls', ['+fusa_mode=baseline'], 'baseline')]
for side in ('a', 'b'):
    for b in (0, 93, 186):
        CASES.append(('cmp_%s_b%d' % (side, b), 'dcls', ['+fusa_mode=cmp_' + side, '+fusa_bit=%d' % b], 'cmp'))
CASES += [('core_pc_b3', 'dcls', ['+fusa_mode=core_pc', '+fusa_bit=3'], 'core'),
          ('selftest', 'dcls', ['+fusa_mode=selftest'], 'selftest'),
          ('rst_a', 'dcls', ['+fusa_mode=rst_a'], 'rst'),
          ('rst_b', 'dcls', ['+fusa_mode=rst_b'], 'rst'),
          ('rst_ab', 'dcls', ['+fusa_mode=rst_ab'], 'rst'),
          ('single_core', 'single', ['+fusa_mode=baseline'], 'single')]
# (對照組 ID, 模擬器, plusargs, 判定類型, 預期判定)
CONTROLS = [('ctl_no_alarm', 'dcls', ['+fusa_mode=cmp_a', '+fusa_bit=5', '+fusa_ctl=no_alarm'], 'cmp', 'FAIL'),
            ('ctl_no_hit', 'dcls', ['+fusa_mode=cmp_a', '+fusa_bit=5', '+fusa_ctl=no_hit'], 'cmp', 'BLOCKED')]


def sha(path):
    return hashlib.sha256(Path(path).read_bytes()).hexdigest()


def git(*args, cwd=ROOT):
    r = subprocess.run(['git', '-C', str(cwd), *args], capture_output=True, text=True)
    if r.returncode:
        raise ValueError(r.stderr.strip() or 'git %s failed' % args[0])
    return r.stdout


def sh(cmd, cwd, log, timeout):
    with open(log, 'wb') as f:
        return subprocess.run(cmd, cwd=cwd, stdout=f, stderr=subprocess.STDOUT, timeout=timeout).returncode


def tool_version(cmd):
    try:
        out = subprocess.run(cmd, capture_output=True, text=True, timeout=30).stdout
        return out.strip().splitlines()[0] if out.strip() else 'unknown'
    except (OSError, subprocess.TimeoutExpired):
        return 'missing'


# ───────────────────────────── 觀察解析
def parse(text):
    obs = {}
    for m in re.finditer(r'(?m)^FUSA_(\w+)(.*)$', text):
        kv = dict(re.findall(r'(\w+)=(\S+)', m.group(2)))
        obs.setdefault(m.group(1), []).append(kv)
    tb = re.search(r'(?m)^PASS (SoC test \(fusa harness\)|ROM boot).*cycles=(\d+)\)?$', text)
    return obs, (int(tb.group(2)) if tb else None)


def cyc(obs, key, field='cycle'):
    return [int(x[field]) for x in obs.get(key, [])]


def judge(kind, text, code, dcls, p):
    """回傳 (status, reason, measured)。"""
    obs, tb_cycles = parse(text)
    meas = {'tb_cycles': tb_cycles}
    cfg = obs.get('CONFIG', [])
    if not cfg or cfg[0].get('dcls') != str(dcls) or not obs.get('END'):
        return 'BLOCKED', '缺少 FUSA_CONFIG／FUSA_END 或組態不符（sim exit %d）' % code, meas
    end = obs['END'][-1]
    rise, fall = cyc(obs, 'ALARM_RISE'), cyc(obs, 'ALARM_FALL')
    rel = cyc(obs, 'RESET_RELEASE')

    if kind in ('baseline', 'single'):
        meas.update(alarm_rises=len(rise), cmp_en=cyc(obs, 'CMP_EN'))
        if code != 0 or tb_cycles is None:
            return 'FAIL', 'SoC 測試未完成（sim exit %d）' % code, meas
        if rise or end.get('err') != '0':
            return 'FAIL', '無故障時出現告警（cycle %s）' % rise[:3], meas
        if kind == 'baseline':
            if not obs.get('CMP_EN'):
                return 'FAIL', '比較致能未啟用', meas
            meas['cmp_en_after_release'] = cyc(obs, 'CMP_EN')[0] - rel[0]
        elif obs.get('STOK') or end.get('st_ok') != '0':
            return 'FAIL', '單核組態 st_ok 非 0', meas
        return 'PASS', '無告警、SoC 測試通過（%d cycles）' % tb_cycles, meas

    if kind == 'selftest':
        st = cyc(obs, 'SELFTEST')
        if not st:
            return 'BLOCKED', '自測請求未施加', meas
        s0 = st[0]
        meas.update(request=s0, rises=rise, falls=fall)
        if code != 0 or tb_cycles is None:
            return 'FAIL', 'SoC 測試未完成（sim exit %d）' % code, meas
        if len(rise) != 1 or rise[0] < s0:
            return 'FAIL', '告警脈衝數 %d（應為 1）' % len(rise), meas
        lat, width = rise[0] - s0, (fall[0] - rise[0]) if fall else None
        meas.update(latency=lat, pulse=width)
        if lat > p['t_selftest']:
            return 'FAIL', '自測告警延遲 %d > t_selftest %d' % (lat, p['t_selftest']), meas
        if width != 1:
            return 'FAIL', '告警脈衝寬度 %s（應為 1 cycle）' % width, meas
        if not any(x['value'] == '1' for x in obs.get('STOK', [])) or end.get('st_ok') != '1' or end.get('err') != '0':
            return 'FAIL', 'st_ok 未置 1 或結束時仍有告警', meas
        return 'PASS', '請求後 %d cycle 出現 1-cycle 脈衝，st_ok=1，SoC 測試通過' % lat, meas

    if kind == 'rst':
        if not obs.get('INJECT') or not rel:
            return 'BLOCKED', 'reset 鏈故障未施加', meas
        if not obs.get('WINDOW_END'):
            return 'BLOCKED', '觀察窗未完成', meas
        if not rise:
            return 'FAIL', 'reset 鏈卡 0 未告警', meas
        lat = rise[0] - rel[0]
        meas.update(latency_from_release=lat)
        if lat > p['t_rst']:
            return 'FAIL', '告警延遲 %d > t_rst %d' % (lat, p['t_rst']), meas
        if fall:
            return 'FAIL', '告警未保持', meas
        return 'PASS', 'reset 釋放後 %d cycle 告警並保持' % lat, meas

    # cmp / core：單一位元注入
    inj = obs.get('INJECT', [])
    if len(inj) != 1:
        return 'BLOCKED', '故障未命中（FUSA_INJECT ×%d）' % len(inj), meas
    i = inj[0]
    t0, bit = int(i['cycle']), int(i['bit'])
    flip = int(i['before'], 16) ^ int(i['after'], 16)
    meas.update(inject=t0, bit=bit, target=i['target'])
    if flip != 1 << bit:
        return 'BLOCKED', '注入不是預期的單一位元翻轉', meas
    if not obs.get('WINDOW_END'):
        return 'BLOCKED', '觀察窗未完成（sim exit %d）' % code, meas
    if any(r < t0 for r in rise):
        return 'FAIL', '注入前已告警', meas
    if not rise:
        return 'FAIL', '注入後未告警', meas
    lat = rise[0] - t0
    meas['latency'] = lat
    limit = p['t_cmp'] if kind == 'cmp' else p['t_core']
    if lat > limit:
        return 'FAIL', '告警延遲 %d > %d' % (lat, limit), meas
    if kind == 'core':
        return 'PASS', 'shadow 核心故障 %d cycle 後告警' % lat, meas
    clr = cyc(obs, 'CLEAR')
    if not clr:
        return 'BLOCKED', '未施加清除', meas
    c = clr[0]
    held = c - rise[0]
    meas.update(clear=c, held=held)
    if any(rise[0] <= f <= c for f in fall) or held < p['hold'] - p['t_cmp']:
        return 'FAIL', '告警在清除前消失（latch 失效）', meas
    after = [f for f in fall if f > c]
    if not after or after[0] - c > p['t_clear']:
        return 'FAIL', '清除後 %d cycle 內未回到 0' % p['t_clear'], meas
    meas['clear_latency'] = after[0] - c
    if any(r > after[0] for r in rise) or end.get('err') != '0':
        return 'FAIL', '清除後再次告警', meas
    return 'PASS', '%d cycle 告警、保持 %d cycle、清除後 %d cycle 回到 0' % (lat, held, after[0] - c), meas


# ───────────────────────────── run
def export_source(args, src):
    if args.worktree:
        commit = git('rev-parse', 'HEAD').strip()
        files = git('ls-files', '-co', '--exclude-standard', '--', *PATHS).splitlines()
        for f in files:
            if (ROOT / f).is_file():
                (src / f).parent.mkdir(parents=True, exist_ok=True)
                shutil.copy2(ROOT / f, src / f)
        dirty = bool(git('status', '--porcelain', '--', *PATHS).strip())
        return commit, dirty, False
    commit = git('rev-parse', '--verify', args.rev + '^{commit}').strip()
    # Historical releases kept both SoC and IP under rtl/.
    paths = git('ls-tree', '--name-only', commit, '--', *PATHS).splitlines()
    with subprocess.Popen(['git', '-C', str(ROOT), 'archive', commit, *paths], stdout=subprocess.PIPE) as p:
        with tarfile.open(fileobj=p.stdout, mode='r|') as t:
            t.extractall(src, filter='data')
        if p.wait():
            raise ValueError('git archive 失敗')
    if not (src / 'fusa' / 'probe' / 'fusa_dcls_probe.sv').is_file():
        raise ValueError('commit %s 沒有 fusa/probe（請先 commit fusa/）' % commit[:10])
    return commit, False, True


def consistency(src, case_ids):
    """HSR／DFMEA／AoU 屬性與追溯檢查（fusa/hsr_check.py，使用匯出的原始碼）。"""
    sys.path.insert(0, str(src / 'fusa'))
    try:
        import hsr_check
        return [dict(rule=r, severity=sv, where=w, message=m) for r, sv, w, m in hsr_check.check(src, case_ids)]
    finally:
        sys.path.pop(0)


def cmd_run(args):
    out = Path(args.out or ROOT / 'build' / 'fusa' / 'verify' /
               datetime.datetime.now().strftime('%Y%m%d-%H%M%S-%f')).resolve()
    if out.exists() and any(out.iterdir()):
        print('BLOCKED 輸出目錄已存在且非空：%s' % out)
        return 2
    src, logs = out / 'source', out / 'cases'
    for d in (src, logs):
        d.mkdir(parents=True, exist_ok=True)
    rel = lambda x: os.path.relpath(x, out)

    def blocked(reason, **extra):
        res = dict(status='BLOCKED', reason=reason, generated=now(), **extra)
        (out / 'verify.json').write_text(json.dumps(res, indent=2, ensure_ascii=False) + '\n')
        print('BLOCKED %s (%s)' % (reason, out / 'verify.json'))
        return 2

    try:
        commit, dirty, formal = export_source(args, src)
    except (ValueError, OSError) as e:
        return blocked(str(e))
    hsr = yaml.safe_load((src / 'fusa/hsr.yaml').read_text())
    dfmea = yaml.safe_load((src / 'fusa/dfmea.yaml').read_text())
    p = hsr['params']
    lint = consistency(src, {c[0] for c in CASES})
    meta = dict(commit=commit, worktree_dirty=dirty, formal=formal, source='rev' if formal else 'worktree')
    errors = [x for x in lint if x['severity'] == 'ERROR']
    if errors:
        for x in errors:
            print('  ERROR %s %s %s' % (x['rule'], x['where'], x['message']))
        return blocked('HSR 檢查有 %d 個 ERROR（fusa/hsr_check.py）' % len(errors), hsr_check=lint, **meta)

    env = dict(os.environ, PYTHONDONTWRITEBYTECODE='1')
    if sh([sys.executable, 'dv/soc/run_trial.py', '--rom-only'], src, out / 'rom.log', 300):
        return blocked('ROM 建置失敗（rom.log）', **meta)
    rom = src / 'build/soc/generated/m0_boot_image.v'
    builds = {}
    for name, defs in (('dcls', ['+define+M0_DCLS']), ('single', [])):
        obj = out / ('obj_' + name)
        cmd = ['verilator', '--binary', '--timing', '-Wall', '-Wno-fatal', '--top-module', 'fusa_dcls_top',
               '--Mdir', str(obj), '-j', str(args.jobs), '-Idv/soc', *defs, '-f', 'dv/soc/files.f', *BENCH]
        log = out / ('build_%s.log' % name)
        try:
            rc = sh(cmd, src, log, 1800)
        except (OSError, subprocess.TimeoutExpired) as e:
            return blocked('Verilator 建置失敗：%s' % e, **meta)
        if rc or not (obj / 'Vfusa_dcls_top').is_file():
            return blocked('Verilator 建置失敗（%s）' % log.name, **meta)
        builds[name] = obj / 'Vfusa_dcls_top'

    def run_case(spec):
        cid, sim, plus, kind = spec[:4]
        log = logs / (cid + '.log')
        try:
            code = sh([str(builds[sim]), '+fusa', *plus], src, log, 120)
        except subprocess.TimeoutExpired:
            code = -1
        text = log.read_text(errors='replace')
        status, reason, meas = judge(kind, text, code, 1 if sim == 'dcls' else 0, p)
        return cid, dict(status=status, reason=reason, measured=meas, sim=sim, plusargs=plus, kind=kind,
                         sim_exit=code, log=rel(log), sha256=sha(log))

    with cf.ThreadPoolExecutor(args.jobs) as ex:
        cases = dict(ex.map(run_case, CASES))
        ctrls = dict(ex.map(run_case, CONTROLS))
    # 跨案例：單核 cycle 數須與 DCLS 相同（HSR-M0-DCLS-06）
    b, s = cases['baseline']['measured'].get('tb_cycles'), cases['single_core']['measured'].get('tb_cycles')
    if cases['single_core']['status'] == 'PASS' and b != s:
        cases['single_core'].update(status='FAIL', reason='cycle 數不同：單核 %s、DCLS %s' % (s, b))
    for cid, _, _, _, want in CONTROLS:
        ctrls[cid]['expected'] = want
        ctrls[cid]['control_ok'] = ctrls[cid]['status'] == want

    req = []
    for r in hsr['requirements']:
        st = [cases[c]['status'] for c in r.get('verify', [])]
        status = ('NOT_RUN' if not st else 'BLOCKED' if 'BLOCKED' in st else 'FAIL' if 'FAIL' in st else 'PASS')
        req.append(dict(id=r['id'], status=status, hsr_status=r.get('status'), cases=r.get('verify', [])))
    rows = []
    for row in dfmea['rows']:
        st = [cases[c]['status'] for c in row.get('cases', [])]
        rows.append(dict(id=row['id'], status=('PENDING_VERIFICATION' if not st else 'BLOCKED' if 'BLOCKED' in st
                                               else 'FAIL' if 'FAIL' in st else 'PASS'), cases=row.get('cases', [])))
    allst = [c['status'] for c in cases.values()]
    ctl_ok = all(c['control_ok'] for c in ctrls.values())
    status = ('BLOCKED' if 'BLOCKED' in allst or not ctl_ok else 'FAIL' if 'FAIL' in allst else 'PASS')
    rtl_inputs = (['rtl/rv32i_dcls.v', 'soc/rtl/magpie_m0_top.v'] if (src / 'soc/rtl').is_dir()
                  else ['rtl/cpu/rv32i_dcls.v', 'rtl/soc/magpie_m0_top.v'])
    inputs = {f: sha(src / f) for f in ['fusa/verify.py', 'fusa/hsr_check.py', 'fusa/metrics.py',
                                        'fusa/probe/fusa_dcls_probe.sv', 'fusa/hsr.yaml',
                                        'fusa/dfmea.yaml', 'fusa/aou.yaml', 'dv/soc/tb_m0.sv',
                                        'dv/soc/tb_m0_dcls.svh', *rtl_inputs]}
    inputs['rom:build/soc/generated/m0_boot_image.v'] = sha(rom)
    res = dict(status=status, design='Magpie_M0', scope='DCLS 指定案例（P1）', generated=now(), **meta,
               config=hsr['config'], params=p,
               tools=dict(verilator=tool_version(['verilator', '--version']),
                          gcc=tool_version(['riscv64-unknown-elf-gcc', '--version']),
                          python=sys.version.split()[0]),
               inputs=inputs, builds={k: dict(log='build_%s.log' % k, sha256=sha(out / ('build_%s.log' % k)))
                                      for k in builds},
               hsr_check=dict(errors=0, warnings=len(lint), findings=lint),
               requirements=req, dfmea=rows, cases=cases, controls=ctrls,
               summary='%d/%d 案例 PASS、對照組 %d/%d 符合預期' % (allst.count('PASS'), len(allst),
                                                       sum(c['control_ok'] for c in ctrls.values()), len(ctrls)),
               note='工程驗證證據；不構成 ISO 26262 認證或安全核准。')
    (out / 'verify.json').write_text(json.dumps(res, indent=2, ensure_ascii=False) + '\n')
    for cid, c in list(cases.items()) + list(ctrls.items()):
        tag = ('control→%s' % ('OK' if c['control_ok'] else 'NG')) if 'expected' in c else ''
        print('  %-7s %-13s %s %s' % (c['status'], cid, c['reason'], tag))
    print('%s %s，commit %s%s (%s)' % (status, res['summary'], commit[:10], '' if formal else '，worktree（非正式）',
                                     out / 'verify.json'))
    return {'PASS': 0, 'FAIL': 1}.get(status, 2)


def now():
    return datetime.datetime.now().astimezone().isoformat(timespec='seconds')


# ───────────────────────────── publish / check
def cmd_publish(args):
    run = Path(args.run).resolve()
    res = json.loads((run / 'verify.json').read_text())
    if not res.get('formal'):
        print('BLOCKED 只有 --rev 的正式結果可以 publish（此結果來自 worktree）')
        return 2
    if res['status'] == 'BLOCKED':
        print('BLOCKED 結果為 BLOCKED，不發佈')
        return 2
    if EVID_DIR.exists():
        shutil.rmtree(EVID_DIR)
    (EVID_DIR / 'cases').mkdir(parents=True)
    for c in list(res['cases'].values()) + list(res['controls'].values()):
        shutil.copyfile(run / c['log'], EVID_DIR / c['log'])
    shutil.copyfile(run / 'verify.json', EVID_DIR / 'verify.json')
    ev = dict(profile=dict(path='fusa/dfmea.yaml', sha256=sha(ROOT / 'fusa/dfmea.yaml')),
              evidence={'dcls': dict(path=os.path.relpath(EVID_DIR / 'verify.json', ROOT),
                                     sha256=sha(EVID_DIR / 'verify.json'), status=res['status'],
                                     rtl_commit=res['commit'], generated=res['generated'], summary=res['summary'])})
    EVID_YAML.write_text('# 由 fusa/verify.py publish 產生；以 fusa/verify.py check 核對。\n' +
                         yaml.safe_dump(ev, allow_unicode=True, sort_keys=False))
    print('%s 已發佈 → %s' % (res['status'], os.path.relpath(EVID_YAML, ROOT)))
    return 0


def cmd_check(_args):
    if not EVID_YAML.is_file():
        print('BLOCKED 沒有 fusa/evidence.yaml')
        return 2
    ev = yaml.safe_load(EVID_YAML.read_text())
    bad = []
    for name, e in ev['evidence'].items():
        path = ROOT / e['path']
        if not path.is_file() or sha(path) != e['sha256']:
            bad.append('%s：verify.json 雜湊不符' % name)
            continue
        res = json.loads(path.read_text())
        for cid, c in list(res['cases'].items()) + list(res['controls'].items()):
            log = path.parent / c['log']
            if not log.is_file() or sha(log) != c['sha256']:
                bad.append('%s/%s：log 雜湊不符' % (name, cid))
        changed = git('diff', '--name-only', e['rtl_commit'], 'HEAD', '--', *DESIGN_PATHS).split()
        if changed:
            bad.append('%s：證據 commit %s 之後設計已變更：%s' % (name, e['rtl_commit'][:10], ', '.join(changed[:8])))
        print('  %-5s %s %s（commit %s）' % (e['status'], name, e.get('summary', ''), e['rtl_commit'][:10]))
    if bad:
        print('STALE\n  ' + '\n  '.join(bad))
        return 1
    print('CURRENT 證據雜湊相符，設計自證據 commit 後未變更')
    return 0


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = ap.add_subparsers(dest='cmd')
    r = sub.add_parser('run')
    g = r.add_mutually_exclusive_group()
    g.add_argument('--rev', default='HEAD')
    g.add_argument('--worktree', action='store_true', help='用工作目錄（開發用，非正式證據）')
    r.add_argument('--out')
    r.add_argument('--jobs', type=int, default=min(8, os.cpu_count() or 4))
    p = sub.add_parser('publish')
    p.add_argument('--run', required=True)
    sub.add_parser('check')
    a = ap.parse_args()
    fn = {'run': cmd_run, 'publish': cmd_publish, 'check': cmd_check}.get(a.cmd)
    if not fn:
        ap.print_help()
        return 2
    return fn(a)


if __name__ == '__main__':
    sys.exit(main())
