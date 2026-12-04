#!/usr/bin/env bash
# SPDX-License-Identifier: LicenseRef-WiSilicon-Proprietary
# Copyright (c) 2026 WiSilicon. All rights reserved.
# Magpie_M0 — see LICENSE for terms.
#
# Package the PYNQ-Z2 overlay and (optionally) run on a board over the network.
#   fpga/pynq/deploy.sh package                   -> build/fpga/m0_pynq.tar.gz (+ folder)
#   fpga/pynq/deploy.sh run <board-ip> [tests...] -> scp, run, fetch log
# Needs `fpga/build.sh pynq_z2 all` first. `run` logs in as xilinx with SSH key
# and uses `sudo -n` on the board (passwordless sudo set up once by the user).
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
SRC="$ROOT/build/fpga/pynq_z2_50mhz/bit"
PKG="$ROOT/build/fpga/m0_pynq"
STEP=${1:-package}; shift || true

package() {
  if [ ! -d "$SRC" ] || ! ls "$SRC"/*.bit >/dev/null 2>&1; then
    echo "ERROR: No bitstreams found in $SRC"
    echo "Run 'fpga/build.sh pynq_z2 all' first"
    exit 1
  fi
  rm -rf "$PKG"; mkdir -p "$PKG/bit"
  for b in "$SRC"/*.bit; do
    cp "$b" "$PKG/bit/"
  done
  # DCLS 版（make fpga-dcls-bit）存在時一起部署
  DCLS_BIT="$ROOT/build/fpga/dcls/m0_pynq_z2_dcls.bit"
  if [ -f "$DCLS_BIT" ]; then cp "$DCLS_BIT" "$PKG/bit/"; fi
  cp "$ROOT/fpga/pynq/m0_pynq_run.py" "$ROOT/fpga/pynq/run.sh" "$PKG/"
  (cd "$PKG/.." && tar czf m0_pynq.tar.gz m0_pynq)
  echo "$PKG ($(ls "$PKG/bit"/*.bit | wc -l) bitstreams), $(du -h "$PKG.tar.gz" | cut -f1) tarball"
}

case $STEP in
  package)
    package
    ;;
  run)
    IP=$1; shift || { echo "usage: $0 run <board-ip> [tests...]"; exit 2; }
    package
    SSH="ssh -o StrictHostKeyChecking=accept-new -o ConnectTimeout=10 xilinx@$IP"
    SCP="scp -o StrictHostKeyChecking=accept-new -q"
    echo "Deploying to xilinx@$IP ..."
    $SCP "$PKG.tar.gz" "xilinx@$IP:/home/xilinx/"
    $SSH "cd /home/xilinx && rm -rf m0_pynq && tar xzf m0_pynq.tar.gz"
    # Run tests (requires passwordless sudo for xilinx on the board)
    echo "Running tests ..."
    $SSH "/home/xilinx/m0_pynq/run.sh $*" \
      | tee "$ROOT/build/fpga/m0_pynq_run.log"
    echo "Log saved to: $ROOT/build/fpga/m0_pynq_run.log"
    ;;
  *)
    echo "usage: $0 package | run <ip> [tests...]"
    exit 2
    ;;
esac
