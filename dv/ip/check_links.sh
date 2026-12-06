#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
out=build/ip
mkdir -p "$out"
for ip in apb_uart apb_gpio apb_timer apb_spi apb_i2c apb_can apb_wdt; do
    log="$out/$ip.link.log"
    if verilator --lint-only -Wno-fatal --Mdir "$out/$ip" --top-module "$ip" \
        rtl/ip/common/regs/rtl/*.v rtl/ip/periph/"$ip"/rtl/*.v >"$log" 2>&1; then
        echo "PASS standalone $ip link"
    else
        echo "FAIL $ip link ($log)" >&2
        exit 1
    fi
done
# 除錯子系統（rtl/ip/debug：dm.v、dtm.v 原檔不改，rv_debug_dtm.v 為 wrapper；MANIFEST 核對雜湊）
log="$out/debug.link.log"
if python3 - <<'PY' && verilator --lint-only -Wno-fatal --Mdir "$out/debug" --top-module rv_debug_dtm \
        rtl/ip/debug/dm.v rtl/ip/debug/dtm.v rtl/ip/debug/rv_debug_dtm.v >"$log" 2>&1; then
import hashlib, json, sys
m = json.load(open('rtl/ip/debug/MANIFEST.json'))
bad = [f for f, h in m['m0_copy']['sha256'].items()
       if hashlib.sha256(open('rtl/ip/debug/' + f, 'rb').read()).hexdigest() != h]
sys.exit(1 if bad else 0)
PY
    echo "PASS standalone rv_debug_dtm link (dm/dtm sha256 match MANIFEST)"
else
    echo "FAIL rv_debug_dtm link or MANIFEST ($log)" >&2
    exit 1
fi
