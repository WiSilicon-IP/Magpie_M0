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
