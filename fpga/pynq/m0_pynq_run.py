#!/usr/bin/env python3
# SPDX-License-Identifier: LicenseRef-WiSilicon-Proprietary
# Copyright (c) 2026 WiSilicon. All rights reserved.
# Magpie_M0 — see LICENSE for terms. 流程沿用 Magpie_M1A fpga/pynq/magpie_run.py。
"""m0_pynq_run.py -- 在 PYNQ-Z2（PYNQ Linux）上執行 Magpie M0 板用韌體。

每個 bit/<name>.bit + bit/<name>.hwh 是一個 PYNQ overlay：PS7 + m0_pynq_ctrl + M0 SoC，
Boot ROM 內為板用韌體（dv/soc/fw/boot.S，MAGPIE_FPGA）。對每個 overlay：
載入、保持 reset 並清 console、放開 SoC、經 AXI 讀 SoC 的 UART 輸出，直到 PASS／FAIL LED 亮起、
console 結束；再依期望的輸出與 STATUS 判定。DCLS 版另檢查硬體告警 latch、自測 OK 與告警次數。

  sudo -E python3 m0_pynq_run.py              # bit/ 內全部 overlay
  sudo -E python3 m0_pynq_run.py m0_pynq_z2_ps_dcls
  sudo -E python3 m0_pynq_run.py -l           # 列出
  sudo -E python3 m0_pynq_run.py -n 5         # 每個 overlay 重複 5 次
"""
import argparse
import glob
import os
import sys
import time

CTRL_BASE = 0x4000_0000          # m0_pynq_ctrl（M_AXI_GP0）
REG_ID, REG_CTRL, REG_STATUS, REG_RXDATA, REG_RXCOUNT, REG_CLK, REG_CYCLES, REG_ALARMS = range(0, 0x20, 4)
MAGIC = 0x4D30_5059              # "M0PY"
PASS_TEXT = "[magpie_m0] PASS\r\n"
DCLS_TEXT = "[magpie_m0] DCLS self-test OK, fault injection detected\r\n"

HERE = os.path.dirname(os.path.abspath(__file__))
BITDIR = os.path.join(HERE, "bit")


def overlays():
    return sorted(os.path.splitext(os.path.basename(b))[0] for b in glob.glob(os.path.join(BITDIR, "*.bit")))


class M0Board:
    def __init__(self, name):
        from pynq import MMIO, Overlay
        self.name = name
        self.ov = Overlay(os.path.join(BITDIR, name + ".bit"))
        self.mmio = MMIO(CTRL_BASE, 0x1000)
        ident = self.mmio.read(REG_ID)
        if ident != MAGIC:
            raise RuntimeError(f"control block ID 0x{ident:08x}, expected 0x{MAGIC:08x}")
        self.clk_hz = self.mmio.read(REG_CLK)

    def start(self):
        self.mmio.write(REG_CTRL, 0b10)        # 保持 reset、清 console
        time.sleep(0.01)
        self.mmio.write(REG_CTRL, 0b01)        # 放開

    def console(self):
        out = bytearray()
        while True:
            v = self.mmio.read(REG_RXDATA)
            if not v & 0x100:
                return out.decode("ascii", "replace")
            out.append(v & 0xFF)

    def status(self):
        s = self.mmio.read(REG_STATUS)
        return {"pass": s & 1, "fail": (s >> 1) & 1, "dcls_err": (s >> 2) & 1, "st_ok": (s >> 3) & 1,
                "done": (s >> 4) & 1, "overflow": (s >> 8) & 1, "led": (s >> 12) & 0xF}


def run_one(board, timeout, quiet):
    """放開 SoC 一次並判定；回傳 (result, cycles, detail)。"""
    dcls = board.name.endswith("_dcls")
    board.start()
    t0, text = time.time(), ""
    while time.time() - t0 < timeout and not board.status()["done"]:
        text += board.console()
        time.sleep(0.002)
    # 韌體先設 LED 再送字：等到 console 連續 50 ms 沒有新資料
    idle = time.time()
    while time.time() - idle < 0.05 and time.time() - t0 < timeout:
        chunk = board.console()
        if chunk:
            text += chunk
            idle = time.time()
        time.sleep(0.002)
    if not quiet:
        sys.stdout.write(text.replace("\r\n", "\n"))
    st = board.status()
    cycles = board.mmio.read(REG_CYCLES)
    alarms = board.mmio.read(REG_ALARMS)
    errs = []
    if not st["done"]:
        errs.append("timeout (no PASS/FAIL LED)")
    if st["fail"]:
        errs.append("FAIL LED")
    if st["overflow"]:
        errs.append("console overflow")
    expected = (DCLS_TEXT if dcls else "") + PASS_TEXT
    if not text.endswith(expected):
        errs.append("console tail %r" % text[-80:])
    if dcls:
        if not (st["dcls_err"] and st["st_ok"] and alarms >= 1):
            errs.append(f"DCLS status err={st['dcls_err']} st_ok={st['st_ok']} alarms={alarms}")
        detail = f"dcls_err latched, st_ok=1, alarm edges={alarms}"
    else:
        if st["dcls_err"] or st["st_ok"] or alarms:
            errs.append("single-core build shows DCLS activity")
        detail = "no DCLS activity (single core)"
    return ("FAIL" if errs else "PASS"), cycles, "; ".join(errs) if errs else detail


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("overlay", nargs="*", help="overlay names (default: all in bit/)")
    ap.add_argument("-l", "--list", action="store_true", help="list overlays")
    ap.add_argument("-n", "--repeat", type=int, default=3, help="runs per overlay (default 3)")
    ap.add_argument("-t", "--timeout", type=float, default=5.0, help="seconds per run (default 5)")
    ap.add_argument("-q", "--quiet", action="store_true", help="only print the summary")
    a = ap.parse_args()
    if a.list:
        print("\n".join(overlays()))
        return 0
    names = a.overlay or overlays()
    if not names:
        print(f"no bitstreams in {BITDIR}")
        return 2
    rows = []
    for n in names:
        print(f"\n===== {n} =====")
        try:
            board = M0Board(n)
            print(f"overlay loaded, ID OK, clock {board.clk_hz / 1e6:.1f} MHz")
        except Exception as e:                      # 繼續下一個 overlay
            rows.append((n, 0, "ERROR", 0, 0, str(e)))
            continue
        for i in range(a.repeat):
            print(f"--- run {i + 1}/{a.repeat} ---")
            res, cyc, detail = run_one(board, a.timeout, a.quiet or i > 0)
            print(f"{res}  cycles={cyc}  {detail}")
            rows.append((n, i + 1, res, cyc, board.clk_hz, detail))
    print("\n===== Magpie M0 on PYNQ-Z2: summary =====")
    for n, i, res, cyc, hz, detail in rows:
        t = f"{cyc / hz * 1e3:7.3f} ms" if hz else "       -"
        print(f"{n:22s} #{i}  {res:6s} {cyc:>9} cycles {t}  {detail}")
    npass = sum(r[2] == "PASS" for r in rows)
    print(f"{npass}/{len(rows)} PASS")
    return 0 if npass == len(rows) else 1


if __name__ == "__main__":
    sys.exit(main())
