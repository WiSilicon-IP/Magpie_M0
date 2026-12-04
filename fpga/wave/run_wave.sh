#!/usr/bin/env bash
# SPDX-License-Identifier: LicenseRef-WiSilicon-Proprietary
# Copyright (c) 2026 WiSilicon. All rights reserved.
# 產生 FPGA 流程波形報告（docs/fpga_waveforms.html）。
# 實作在通用工具 Magpie_skill/wave（wavekit）；M0 的探針、匯流排與 26 個流程定義在
#   $MAGPIE_SKILL/wave/profiles/magpie_m0_fpga.yaml
# 用法：bash fpga/wave/run_wave.sh [wave run 的其他參數，例如 --only uart]
set -euo pipefail
MAGPIE_SKILL=${MAGPIE_SKILL:-$HOME/project/SOC/Magpie_skill}
exec "$MAGPIE_SKILL/wave/bin/wave" run "$MAGPIE_SKILL/wave/profiles/magpie_m0_fpga.yaml" "$@"
