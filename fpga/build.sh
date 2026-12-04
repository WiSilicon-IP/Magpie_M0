#!/usr/bin/env bash
# SPDX-License-Identifier: LicenseRef-WiSilicon-Proprietary
# Copyright (c) 2026 WiSilicon. All rights reserved.
# Magpie_M0 — see LICENSE for terms.
#
# Magpie M0 FPGA build driver (Vivado 2025.1, non-project batch mode).
#   fpga/build.sh [-b pynq_z2] [-d CLK_DIV] bit  -> one bitstream (50 MHz default)
#   fpga/build.sh [-b ...] [-d ...] all          -> bit/ with one bitstream
# Outputs: build/fpga/<board>_<MHz>/ (bit/*.bit, reports/)
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
BOARD=pynq_z2; DIV=20
while getopts "b:d:" o; do
  case $o in b) BOARD=$OPTARG ;; d) DIV=$OPTARG ;; *) exit 2 ;; esac
done
shift $((OPTIND - 1)); STEP=${1:-bit}; shift || true

# Calculate output frequency
VCO=$(sed -n 's/^set vco_mhz *//p' "$ROOT/fpga/boards/$BOARD/board.tcl")
HZ=$(awk -v v="$VCO" -v d="$DIV" 'BEGIN { printf "%d", v / d * 1e6 + 0.5 }')
OUT="$ROOT/build/fpga/${BOARD}_$((HZ / 1000000))mhz"
mkdir -p "$OUT/bit"

# Vivado 2025.1: either already on PATH, or XILINX_VIVADO_SETTINGS names its settings64.sh
if ! command -v vivado >/dev/null || ! command -v updatemem >/dev/null; then
  [ -n "${XILINX_VIVADO_SETTINGS:-}" ] || {
    echo "put Vivado 2025.1 on PATH or export XILINX_VIVADO_SETTINGS=<install>/2025.1/Vivado/settings64.sh"; exit 2; }
  set +u; source "$XILINX_VIVADO_SETTINGS"; set -u
fi

do_bit() {
  (cd "$OUT" && vivado -mode batch -nojournal -log "$OUT/vivado.log" \
      -source "$ROOT/fpga/scripts/build.tcl" -tclargs "$BOARD" "$OUT" "$DIV") \
      >"$OUT/vivado.stdout" 2>&1 || return $?
  cat "$OUT/reports/timing_summary.rpt" 2>/dev/null | tail -20 || tail -30 "$OUT/vivado.stdout"
  if [ -f "$OUT/m0_${BOARD}.bit" ]; then
    cp "$OUT/m0_${BOARD}.bit" "$OUT/bit/m0_${BOARD}.bit"
    echo "Bitstream: $OUT/bit/m0_${BOARD}.bit"
  fi
}

case $STEP in
  bit)  do_bit ;;
  all)  mkdir -p "$OUT/bit"; do_bit ;;
  *)    echo "usage: $0 [-b board] [-d clk_div] bit | all"; exit 2 ;;
esac
