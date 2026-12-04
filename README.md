# Magpie_M0 — RV32IMC Embedded SoC

一顆可合成的 **RV32IMC_S** 處理器 IP 與其參考 SoC：單 hart、單時脈、M-mode 的**多週期 CPU**（Zicsr / M / C），
I／D 兩個 AXI-Lite 埠經 **2×5 AXI4 crossbar** 接到 Boot ROM、SRAM、**AXI→APB 橋**（UART / TIMER / GPIO）與
**CLINT / PLIC**。已在 Verilator 完成 SoC 冷啟動整合與 **26 個流程的波形驗證**，並以 Vivado 2025.1 產出
**PYNQ-Z2 50 MHz** bitstream（時序收斂，WNS +0.610 ns）。

> A synthesizable multi-cycle **RV32IMC** core IP + reference SoC (AXI4 crossbar, APB UART/TIMER/GPIO, CLINT/PLIC),
> RTL-verified with Verilator and implemented on PYNQ-Z2 (xc7z020) at 50 MHz.

設計報告：[`docs/design_report.html`](docs/design_report.html) · 流程波形：[`docs/waveform.html`](docs/waveform.html)（26 個流程，可縮放）·
FPGA 指南：[`fpga/fpga_user_guide.html`](fpga/fpga_user_guide.html)

> HTML 文件在 GitHub 上只顯示原始碼，請 clone 後以瀏覽器開啟。

---

## 架構

### SoC 頂層架構圖

![Magpie_M0 SoC 頂層架構圖 — rv32i → axil2axi4 ×2 → axi_xbar 2×5 → Boot ROM / SRAM / axi2apb（UART·TIMER·GPIO）/ CLINT / PLIC](docs/img/soc_toplevel.svg)

### CPU 微架構 — 多週期控制狀態機

![rv32i 控制狀態機：BOOT → FETCH_AR → FETCH_R → EXEC → MEM_RD / MEM_WR](docs/img/cpu_fsm.svg)

- **核心**：`rv32i`，RV32IMC_S（`ZICSR=1 M_EXT=1 C_EXT=1`），single-issue **多週期、無管線**，一次執行一條指令。
- **週期數**（零等待）：ALU/分支 3、load/store 5；MUL 的 EXEC 4、DIV/REM 34 cycles（波形實測 MUL 4、DIV 34）。
- **例外與中斷**：匯流排錯誤 → access fault（mcause 1/5/7）；MEIP ← PLIC（UART src1、GPIO src2）、MTIP ← APB TIMER ∨ CLINT、MSIP ← CLINT。
- **互連**：`axil2axi4` ×2 → `axi_xbar`（2M×5S、MAXO=1，I 埠只連 ROM/SRAM）；`axi2apb`（APB4，空 slot → DECERR）；`axi4_to_reg` → CLINT / PLIC。
- **週邊 IP**：UART · GPIO · TIMER 已整合；SPI · I²C · CAN · WDT 通過模組展開檢查（I²C 用於 FPGA 互通設計）；另有 DCLS（雙核鎖步）CPU 變體。

| 位址 | 用途 |
|---|---|
| `0x0000_0000` | Boot ROM 64 KiB（寫入 → SLVERR） |
| `0x8000_0000` | SRAM 64 KiB（最後一字為 tohost） |
| `0x1000_0000` / `_1000` / `_2000` | UART / APB TIMER / GPIO（APB slot 0–2） |
| `0x0200_0000` | CLINT（msip、mtimecmp、mtime） |
| `0x0C00_0000` | PLIC |
| 其他 | 未映射 → DECERR |

## 現況 · 里程碑

| # | 里程碑 | 狀態 |
|---|---|---|
| RTL | CPU 與 7 個 APB IP 獨立展開檢查 | ✅ **8/8** |
| SoC | Verilator 冷啟動整合（ROM 開機、SRAM、UART TX/RX、GPIO、TIMER、CLINT、PLIC 優先權、IRQ 延遲、存取錯誤） | ✅ **5/5 步驟** · 3,691 cycles |
| FPGA ROM | 板用 ROM 模擬（50 MHz、UART console、5 次 RX loopback、LED、tohost） | ✅ 113,943 cycles |
| 波形 | 26 個完整流程的 RTL 波形與自動檢查（AXI/APB 交易、例外、中斷、UART frame） | ✅ **26/26** |
| Bitstream | Vivado 2025.1 · xc7z020clg400-1 · 50 MHz | ✅ WNS +0.610 ns · WHS +0.093 ns |
| 互通 | Xilinx SmartConnect/APB4、AXI IIC、UARTLite ↔ M0（可攜式模型） | ✅ 模型通過 · ⚠️ XSim 原廠模型未執行 |
| 🚩 實板 | PYNQ-Z2 實板 UART 輸出 `[magpie_m0] PASS`、LD4 綠燈 | ⏳ 未執行（WSL 尚未接上 USB/JTAG；bitstream 已備妥） |

### FPGA 實作（PYNQ-Z2 · 50 MHz）

| 設計 | Setup WNS | Hold WHS | Slice LUT | Register | BRAM Tile | DSP |
|---|---:|---:|---:|---:|---:|---:|
| 板上自測 `m0_pynq_z2` | +0.610 ns | +0.093 ns | 4834（9.09%） | 2766（2.60%） | 16（11.43%） | 2（0.91%） |
| Xilinx IP 互通 | +0.669 ns | +0.037 ns | 6173（11.60%） | 4045（3.80%） | 16（11.43%） | 2（0.91%） |

## 使用

工具：Verilator 5、RISC-V GCC、Python 3；FPGA 需 Vivado 2025.1。路徑可用 `PY`、`RISCV_BIN`、`VERILATOR_BIN`、`HOST_CXX_BIN`、`VIVADO` 覆寫。

```bash
# RTL：CPU/IP 展開檢查 + SoC 冷啟動整合
make cpu-link ip-link rom trial

# FPGA：板用 ROM 模擬 → bitstream
make fpga-trial fpga-bit
make fpga-reference-model fpga-reference      # Xilinx IP 互通設計

# 流程波形 → docs/waveform.html（需 Magpie_skill/wave，內部工具）
make fpga-wave

# 由 build/ 證據重新產生 docs/design_report.html 與本 README
make design-report

# 實板（需 JTAG / SSH）
make fpga-probe
make fpga-deploy-run BOARD_IP=<board-ip>
```

## 目錄結構

```
rtl/
  cpu/                 rv32i（RV32IMC_S）、RVFI、DCLS、axil2axi4
  ip/bus/              axi_xbar、axi2apb
  ip/periph/           UART · GPIO · TIMER · SPI · I²C · CAN · WDT
  ip/sys/              CLINT · PLIC · axi4_to_reg
  ip/common/           FIFO、同步器
  soc/                 magpie_m0_top、m0_axi_mem（ROM/SRAM）
dv/
  cpu/  ip/            展開檢查與來源雜湊清單
  soc/                 SoC testbench、xbar/bridge BFM、韌體 fw/boot.S、files.f、run_trial.py
fpga/                  板級頂層、Xilinx IP 互通設計、Vivado 建構、PYNQ 部署、wave/
docs/                  README.md（圖文摘要）· design_report.html · waveform.html/json · img/ · 指南
```

## 驗證

- **SoC 整合（Verilator directed）**：UART TX/RX、PLIC 優先權與重觸發、SRAM 取指、AXI crossbar 競爭、AXI→APB 等待/背壓/錯誤、CPU 存取錯誤。
- **CPU 負載下 IRQ 延遲**（MEIP → claim，門檻 128）：35 / 57 / 39 / 43 cycles。
- **流程波形**：每個流程視窗 ≥ 48 cycles，附握手／trap 標記與回應碼、資料、延遲的自動檢查，見 [`docs/waveform.html`](docs/waveform.html)。
- **不在本次範圍**：SPI/I²C/CAN/WDT 的 CPU 整合、隨機化協定回歸、架構 lockstep、形式驗證、實板驗證。

## 授權

HDL 原始碼（`rtl/`、`fpga/`、`dv/` 的 `.v/.sv/.vh/.svh`）以 **Apache License 2.0** 授權（`SPDX-License-Identifier: Apache-2.0`），全文見 [`LICENSE`](LICENSE)。Copyright (c) 2026 WiSilicon.

其餘檔案依各檔標頭；標示 `LicenseRef-WiSilicon-Proprietary` 者（部分腳本與工具檔）適用 [`docs/LICENSE.M1A`](docs/LICENSE.M1A)。
