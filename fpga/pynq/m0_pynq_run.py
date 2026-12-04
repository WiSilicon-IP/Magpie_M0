#!/usr/bin/env python3
# SPDX-License-Identifier: LicenseRef-WiSilicon-Proprietary
# Copyright (c) 2026 WiSilicon. All rights reserved.
# Magpie_M0 — see LICENSE for terms.
"""m0_pynq_run.py -- run Magpie M0 on a PYNQ-Z2 (PL-only design).

Load a M0 bitstream and monitor UART console for pass/fail markers.

  sudo -E python3 m0_pynq_run.py                 # all bitstreams in bit/
  sudo -E python3 m0_pynq_run.py m0_pynq_z2     # one by name
  sudo -E python3 m0_pynq_run.py -l              # list tests
On PYNQ v3 images run `source /etc/profile.d/pynq_venv.sh` first (or use the
pynq-venv python), since the pynq package lives in that environment.
"""
import argparse
import glob
import os
import serial
import sys
import time
from pathlib import Path

HERE = os.path.dirname(os.path.abspath(__file__))
BITDIR = os.path.join(HERE, "bit")


def examples():
    """List available bitstreams."""
    return sorted(os.path.splitext(os.path.basename(b))[0] for b in glob.glob(os.path.join(BITDIR, "*.bit")))


class M0PYNQ:
    def __init__(self, name):
        from pynq import Overlay
        self.name = name
        self.bitfile = os.path.join(BITDIR, name + ".bit")
        self.ov = Overlay(self.bitfile)
        print(f"Loaded overlay: {self.bitfile}")

    def run_uart_test(self, timeout=5):
        """Run test by monitoring UART console for pass/fail markers."""
        try:
            # M0 connects to ttyPS0 on PYNQ-Z2
            uart = serial.Serial("/dev/ttyPS0", 115200, timeout=timeout)
        except Exception as e:
            print(f"ERROR: Cannot open UART: {e}")
            return False

        start_time = time.time()
        output = ""
        pass_found = False
        fail_found = False

        try:
            while time.time() - start_time < timeout:
                try:
                    data = uart.read(1)
                    if data:
                        char = data.decode('utf-8', errors='ignore')
                        output += char
                        sys.stdout.write(char)
                        sys.stdout.flush()

                        # Look for test result markers
                        if "PASS" in output:
                            pass_found = True
                        if "FAIL" in output or "Error" in output:
                            fail_found = True
                except UnicodeDecodeError:
                    pass
        finally:
            uart.close()

        # Print captured output
        print("\n" + "="*60)
        if fail_found:
            print(f"[{self.name}] FAIL")
            return False
        elif pass_found and "dcls" in self.name and "DCLS self-test OK, fault injection detected" not in output:
            # DCLS bitstream：韌體必須回報比較器自測通過且故障注入被偵測
            print(f"[{self.name}] FAIL (missing DCLS self-test / fault-injection line)")
            return False
        elif pass_found:
            print(f"[{self.name}] PASS")
            return True
        else:
            print(f"[{self.name}] TIMEOUT (no PASS/FAIL marker)")
            print("Output:", repr(output))
            return False


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('tests', nargs='*', help='test names (default: all)')
    parser.add_argument('-l', '--list', action='store_true', help='list available tests')
    parser.add_argument('-i', '--interactive', action='store_true', help='interactive console')
    args = parser.parse_args()

    if args.list:
        for ex in examples():
            print(ex)
        return

    test_list = args.tests if args.tests else examples()
    if not test_list:
        print("ERROR: No bitstreams found in bit/")
        sys.exit(1)

    results = {}
    for test_name in test_list:
        try:
            m0 = M0PYNQ(test_name)
            results[test_name] = m0.run_uart_test(timeout=5)
        except Exception as e:
            print(f"ERROR [{test_name}]: {e}")
            results[test_name] = False

    # Summary
    print("\n" + "="*60)
    print("TEST SUMMARY")
    print("="*60)
    passed = sum(1 for v in results.values() if v)
    total = len(results)
    for test_name in test_list:
        status = "PASS" if results[test_name] else "FAIL"
        print(f"{test_name:40} {status}")
    print("="*60)
    print(f"Result: {passed}/{total} PASS")
    sys.exit(0 if passed == total else 1)


if __name__ == '__main__':
    main()
