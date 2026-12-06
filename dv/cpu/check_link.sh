#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
out=build/cpu
mkdir -p "$out"
log="$out/dcls-link.log"
if verilator --lint-only -Wno-fatal --Mdir "$out/obj" --top-module rv32i_dcls \
    -GZICSR=1 -GM_EXT=1 -GC_EXT=1 -GMISALIGN=1 -GFAST_IRQ=1 -GRNMI=1 -GDEBUG_STD=1 -Irtl/cpu \
    rtl/cpu/*.v rtl/cpu/dcls/*.v >"$log" 2>&1; then
    echo "PASS standalone RV32IMC DCLS link"
else
    echo "FAIL RV32IMC DCLS link ($log)" >&2
    exit 1
fi
