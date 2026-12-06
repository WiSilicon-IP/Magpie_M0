#!/usr/bin/python3.12
# SPDX-License-Identifier: Apache-2.0
# Copyright (c) 2026 WiSilicon. All rights reserved.
"""run_jtag.py -- magpie_m0_top 的 JTAG 除錯 smoke（Verilator remote_bitbang + OpenOCD 0.12）。

流程（接法與 RV32IMC_S G8 相同）：組譯 dv/soc/fw/jtag_prog.S 成 Boot ROM → Verilator 建置 tb_m0_jtag ＋
dv/soc/jtag_main.cpp → 啟動模擬（remote_bitbang 伺服器）→ OpenOCD 以 Tcl 批次執行：
  IDCODE／examine、dmstatus、halt（dcsr.cause=haltreq）、讀 pc／s0、寫 s2 與 mscratch（抽象命令讀回）、
  讀 mnstatus（Smrnmi CSR 0x744）、SBA 讀 ROM／SRAM、SBA 寫讀 APB GPIO、SBA 寫 go_flag、resume →
  程式自我檢查後 tohost=1、reset run（ndmreset 併入系統 reset）→ 程式從頭執行（go_flag 被清除）。
  註：M1A 的 dm.v 在系統 reset 期間會清除 haltreq，所以不支援 OpenOCD 的 reset halt（halt-on-reset）。
輸出：build/soc_jtag/{summary.json, sim.log, openocd.log, openocd.cfg}。離開碼 0 PASS、1 FAIL、2 BLOCKED。
"""
import json
import os
import re
import socket
import subprocess
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
OUT = ROOT / 'build' / 'soc_jtag'
IDCODE = 0x10A98AD3
WALL = 240


def rom_image(binary, path):
    raw = binary.read_bytes()
    data = raw + b'\0' * (-len(raw) % 4)
    lines = ['// Generated from dv/soc/fw/jtag_prog.S by dv/soc/run_jtag.py.',
             'module m0_boot_image(input wire [13:0] word_addr, output reg [31:0] word_data);',
             '  always @* begin', '    case (word_addr)']
    for off in range(0, len(data), 4):
        v = int.from_bytes(data[off:off + 4], 'little')
        if v:
            lines.append(f"      14'd{off // 4}: word_data = 32'h{v:08x};")
    lines += ["      default: word_data = 32'h00000000;", '    endcase', '  end', 'endmodule']
    path.write_text('\n'.join(lines) + '\n')
    return int.from_bytes(data[0:4], 'little')


def free_port(start):
    for p in range(start, start + 100):
        with socket.socket() as s:
            try:
                s.bind(('127.0.0.1', p))
                return p
            except OSError:
                pass
    raise RuntimeError('no free port')


def wait_for(path, pat, proc, secs):
    t0 = time.time()
    while time.time() - t0 < secs:
        if path.exists():
            m = re.search(pat, path.read_text(errors='replace'))
            if m:
                return m
        if proc.poll() is not None:
            return None
        time.sleep(0.2)
    return None


def stop(p):
    if p is None or p.poll() is not None:
        return
    p.terminate()
    try:
        p.wait(timeout=10)
    except subprocess.TimeoutExpired:
        p.kill()
        p.wait()


OCD_TCL = """# run_jtag.py 產生：OpenOCD 0.12 批次 smoke
adapter driver remote_bitbang
remote_bitbang host 127.0.0.1
remote_bitbang port {port}
transport select jtag
jtag newtap riscv cpu -irlen 5 -expected-id {idcode:#010x}
target create riscv.cpu riscv -chain-position riscv.cpu
riscv set_mem_access sysbus
gdb_port disabled
telnet_port disabled
tcl_port disabled
init
proc V {{k v}} {{ echo "@@V $k=$v" }}
proc A {{regno}} {{ riscv dmi_write 0x17 [expr {{0x00220000 | $regno}}]; return [riscv dmi_read 0x04] }}
V dmstatus0 [riscv dmi_read 0x11]
halt
V dmstatus_halt [riscv dmi_read 0x11]
V pc [reg pc]
V dcsr [reg dcsr]
V s0 [reg fp]
reg s2 0x5a5a1234
V s2_dmi [A 0x1012]
reg mscratch 0xc0ffee00
V mscratch_dmi [A 0x340]
V mnstatus_dmi [A 0x744]
V abstractcs [riscv dmi_read 0x16]
V rom0 [read_memory 0x0 32 1]
V known [read_memory 0x80000104 32 1]
write_memory 0x10002004 32 0x5a
V gpio_out [read_memory 0x10002004 32 1]
write_memory 0x10002004 32 0
write_memory 0x80000100 32 0x600dcafe
V go_flag [read_memory 0x80000100 32 1]
resume
V dmstatus_run [riscv dmi_read 0x11]
sleep 300
V tohost [read_memory 0x8000fffc 32 1]
echo "@@STEP reset"
reset run
V dmstatus_reset [riscv dmi_read 0x11]
sleep 300
V go_flag_reset [read_memory 0x80000100 32 1]
halt
V s0_after [reg fp]
resume
echo "@@STEP done"
shutdown
"""


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    checks, status, detail = [], 'PASS', ''
    env = dict(os.environ)

    def chk(name, ok, info=''):
        checks.append(dict(check=name, ok=bool(ok), detail=info))

    sim = ocd = None
    try:
        elf, binf = OUT / 'jtag_prog.elf', OUT / 'jtag_prog.bin'
        subprocess.run(['riscv64-unknown-elf-gcc', '-march=rv32imc_zicsr', '-mabi=ilp32', '-nostdlib', '-Wl,--no-relax',
                        '-T', 'dv/soc/fw/link.ld', 'dv/soc/fw/jtag_prog.S', '-o', elf], cwd=ROOT, check=True, timeout=120)
        subprocess.run(['riscv64-unknown-elf-objcopy', '-O', 'binary', elf, binf], cwd=ROOT, check=True, timeout=60)
        gen = OUT / 'generated'
        gen.mkdir(exist_ok=True)
        rom0 = rom_image(binf, gen / 'm0_boot_image.v')
        nm = subprocess.run(['riscv64-unknown-elf-nm', elf], capture_output=True, text=True, timeout=60).stdout
        syms = {p[2]: int(p[0], 16) for p in (ln.split() for ln in nm.splitlines()) if len(p) == 3}
        files = [ln for ln in (ROOT / 'dv/soc/files.f').read_text().splitlines()
                 if ln.strip() and ln.strip() != 'build/soc/generated/m0_boot_image.v']
        (OUT / 'files.f').write_text('\n'.join(files + [str(gen / 'm0_boot_image.v')]) + '\n')
        with open(OUT / 'build.log', 'w') as log:
            r = subprocess.run(['verilator', '--cc', '--exe', '--build', '-O2', '-Wall', '-Wno-fatal', '--top-module', 'tb_m0_jtag',
                                '--Mdir', OUT / 'obj', '-j', '4', '-Idv/soc', 'dv/soc/lint_waiver.vlt', '-f', OUT / 'files.f',
                                'dv/soc/tb_m0_jtag.sv', 'dv/soc/jtag_main.cpp', '-o', 'Vtb_m0_jtag'],
                               cwd=ROOT, stdout=log, stderr=subprocess.STDOUT, timeout=1800)
        exe = OUT / 'obj' / 'Vtb_m0_jtag'
        if r.returncode or not exe.exists():
            raise RuntimeError(f'Verilator build failed ({OUT / "build.log"})')
        sim_log, ocd_log = OUT / 'sim.log', OUT / 'openocd.log'
        port0 = free_port(int(os.environ.get('JTAG_PORT', '9900')))
        with open(sim_log, 'w') as f:
            sim = subprocess.Popen(['timeout', str(WALL + 30), str(exe), f'+port={port0}', f'+wall={WALL}'],
                                   stdout=f, stderr=subprocess.STDOUT, cwd=OUT)
        m = wait_for(sim_log, r'LISTEN port=(\d+)', sim, 30)
        if not m:
            raise RuntimeError('simulator did not open the remote_bitbang port')
        cfg = OUT / 'openocd.cfg'
        cfg.write_text(OCD_TCL.format(port=int(m.group(1)), idcode=IDCODE))
        with open(ocd_log, 'w') as f:
            ocd = subprocess.Popen(['timeout', str(WALL), 'openocd', '-d2', '-f', str(cfg)],
                                   stdout=f, stderr=subprocess.STDOUT, cwd=OUT, env=env)
            ocd.wait(timeout=WALL + 10)
        try:
            sim.wait(timeout=60)
        except subprocess.TimeoutExpired:
            pass
        ocd_t = ocd_log.read_text(errors='replace')
        sim_t = sim_log.read_text(errors='replace')
        v = {}
        for k, x in re.findall(r'^@@V (\w+)=(.*)$', ocd_t, re.M):
            hx = re.findall(r'0x[0-9a-fA-F]+', x)
            v[k] = int(hx[-1], 16) if hx else None
        hx = lambda k: 'missing' if v.get(k) is None else f'{v[k]:#x}'
        g = lambda k: v.get(k) if v.get(k) is not None else -1
        idm = re.search(r'tap/device found: (0x[0-9a-f]+)', ocd_t)
        chk('IDCODE 0x10a98ad3', idm and int(idm.group(1), 16) == IDCODE, idm.group(1) if idm else 'no tap')
        chk('OpenOCD examine', 'Examined RISC-V core' in ocd_t or 'Examination succeed' in ocd_t,
            '; '.join(re.findall(r'^Error: (.*)$', ocd_t, re.M)[:2]))
        chk('dmstatus version 0.13, authenticated', (g('dmstatus0') & 0xf) == 2 and (g('dmstatus0') >> 7) & 1, hx('dmstatus0'))
        chk('halt: dmstatus.allhalted', g('dmstatus_halt') >= 0 and (g('dmstatus_halt') >> 9) & 1, hx('dmstatus_halt'))
        chk('halt: pc inside loop', syms['loop'] <= g('pc') < syms['fail'], hx('pc'))
        d = g('dcsr')
        chk('halt: dcsr xdebugver=4 cause=haltreq(3) prv=3 stopcount=1',
            d >= 0 and (d >> 28) == 4 and ((d >> 6) & 7) == 3 and (d & 3) == 3 and (d >> 10) & 1, hx('dcsr'))
        chk('GPR read: s0 (loop counter) > 0', g('s0') > 0, hx('s0'))
        chk('GPR write s2, abstract-command readback', g('s2_dmi') == 0x5A5A1234, hx('s2_dmi'))
        chk('CSR write mscratch, abstract-command readback', g('mscratch_dmi') == 0xC0FFEE00, hx('mscratch_dmi'))
        chk('CSR read mnstatus (0x744): NMIE=1 set by firmware', g('mnstatus_dmi') >= 0 and (g('mnstatus_dmi') >> 3) & 1,
            hx('mnstatus_dmi'))
        chk('abstractcs.cmderr == 0', g('abstractcs') >= 0 and ((g('abstractcs') >> 8) & 7) == 0, hx('abstractcs'))
        chk('SBA read Boot ROM word 0', g('rom0') == rom0, f"{hx('rom0')} (expect {rom0:#x})")
        chk('SBA read SRAM known word', g('known') == 0xDEADBEEF, hx('known'))
        chk('SBA write/read APB GPIO OUT', g('gpio_out') == 0x5A, hx('gpio_out'))
        chk('SBA write go_flag', g('go_flag') == 0x600DCAFE, hx('go_flag'))
        chk('resume: dmstatus.allresumeack', g('dmstatus_run') >= 0 and (g('dmstatus_run') >> 17) & 1, hx('dmstatus_run'))
        chk('program PASS after resume (tohost=1; checks s2, mscratch, go_flag)',
            g('tohost') == 1 and re.search(r'^TOHOST value=0x1 ', sim_t, re.M), hx('tohost'))
        chk('ndmreset: system reset asserted while DM stays up',
            re.search(r'^CONNECT.*\n(?:.*\n)*SYSRST asserted', sim_t, re.M), 'no SYSRST asserted after CONNECT')
        chk('reset run: dmstatus.allrunning (OpenOCD acknowledged havereset)',
            g('dmstatus_reset') >= 0 and (g('dmstatus_reset') >> 11) & 1, hx('dmstatus_reset'))
        chk('after reset: firmware restarted (go_flag cleared, loop running)',
            g('go_flag_reset') == 0 and g('s0_after') > 0, f"go_flag={hx('go_flag_reset')} s0={hx('s0_after')}")
        chk('OpenOCD batch completed', '@@STEP done' in ocd_t and ocd.returncode == 0, f'rc={ocd.returncode}')
        bad = [c for c in checks if not c['ok']]
        status = 'PASS' if not bad else 'FAIL'
        detail = f"{len(checks) - len(bad)}/{len(checks)} JTAG checks pass" + \
            (f"; first failure: {bad[0]['check']} ({bad[0]['detail']})" if bad else '')
    except (OSError, RuntimeError, subprocess.SubprocessError, KeyError) as e:
        status, detail = 'BLOCKED', str(e)
    finally:
        stop(ocd)
        stop(sim)
    res = dict(status=status, top='magpie_m0_top', scope='jtag-debug-smoke (remote_bitbang + OpenOCD)',
               detail=detail, checks=checks)
    (OUT / 'summary.json').write_text(json.dumps(res, indent=2) + '\n')
    for c in checks:
        print('%s %s %s' % ('PASS' if c['ok'] else 'FAIL', c['check'], '' if c['ok'] else c['detail']))
    print(f'{status} {detail} ({OUT / "summary.json"})')
    return {'PASS': 0, 'FAIL': 1}.get(status, 2)


if __name__ == '__main__':
    sys.exit(main())
