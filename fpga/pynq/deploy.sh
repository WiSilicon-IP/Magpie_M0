#!/usr/bin/env bash
# SPDX-License-Identifier: LicenseRef-WiSilicon-Proprietary
# Copyright (c) 2026 WiSilicon. All rights reserved.
# Magpie_M0 — see LICENSE for terms.
#
# 打包 PYNQ-Z2 overlay（PS7 + m0_pynq_ctrl + M0，沿用 Magpie_M1A 做法），並可經網路在板上執行。
#   fpga/pynq/deploy.sh package                     -> build/fpga/m0_pynq.tar.gz（+ 資料夾）
#   fpga/pynq/deploy.sh run <board-ip> [overlay...] -> scp 到板上 ~/m0_pynq、執行、取回 log
# 需要先 make fpga-ps-bit fpga-ps-dcls-bit（build/fpga/ps/{single,dcls}/*.bit + .hwh）。
# run 以 SSH key 登入 xilinx，板上使用 sudo -n（xilinx 需設定免密碼 sudo）。
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
PKG="$ROOT/build/fpga/m0_pynq"
STEP=${1:-package}; shift || true

package() {
  rm -rf "$PKG"; mkdir -p "$PKG/bit"
  local n=0
  for b in "$ROOT"/build/fpga/ps/single/m0_pynq_z2_ps.bit "$ROOT"/build/fpga/ps/dcls/m0_pynq_z2_ps_dcls.bit; do
    [ -f "$b" ] || continue
    [ -f "${b%.bit}.hwh" ] || { echo "ERROR: ${b%.bit}.hwh missing"; exit 1; }
    cp "$b" "${b%.bit}.hwh" "$PKG/bit/"; n=$((n + 1))
  done
  [ $n -gt 0 ] || { echo "ERROR: no PS overlay bitstreams; run 'make fpga-ps-bit fpga-ps-dcls-bit' first"; exit 1; }
  cp "$ROOT/fpga/pynq/m0_pynq_run.py" "$ROOT/fpga/pynq/run.sh" "$PKG/"
  (cd "$PKG/.." && tar czf m0_pynq.tar.gz m0_pynq)
  echo "$PKG ($n overlays), $(du -h "$PKG.tar.gz" | cut -f1) tarball"
}

case $STEP in
  package)
    package
    ;;
  run)
    IP=${1:?usage: $0 run <board-ip> [overlay...]}; shift
    package
    SSH="ssh -o StrictHostKeyChecking=accept-new -o ConnectTimeout=10 xilinx@$IP"
    SCP="scp -o StrictHostKeyChecking=accept-new -q"
    echo "Deploying to xilinx@$IP ..."
    $SCP "$PKG.tar.gz" "xilinx@$IP:/home/xilinx/"
    $SSH "cd /home/xilinx && rm -rf m0_pynq && tar xzf m0_pynq.tar.gz"
    echo "Running ..."
    $SSH "/home/xilinx/m0_pynq/run.sh $*" \
      | tee "$ROOT/build/fpga/m0_pynq_run.log"
    echo "Log saved to: $ROOT/build/fpga/m0_pynq_run.log"
    ;;
  *)
    echo "usage: $0 package | run <ip> [overlay...]"
    exit 2
    ;;
esac
