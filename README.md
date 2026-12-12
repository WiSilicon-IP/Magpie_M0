# Magpie_M0 — RISC-V SoC with Dual-Core Lockstep FuSa

<p align="center">
  <a href="#特色"><img alt="ISA: RV32IMC" src="https://img.shields.io/badge/ISA-RV32IMC-2f6fdf"></a>
  <a href="#驗證現況"><img alt="SoC trial: PASS" src="https://img.shields.io/badge/SoC%20trial-PASS-brightgreen"></a>
  <a href="docs/README.md"><img alt="waveforms: 26/26" src="https://img.shields.io/badge/waveforms-26%2F26-brightgreen"></a>
  <a href="#dcls雙核-lockstepsoc-驗證與故障注入"><img alt="DCLS SEU: 700 runs, 0 silent" src="https://img.shields.io/badge/DCLS%20SEU-700%20runs%2C%200%20silent-brightgreen"></a>
  <a href="fusa/README.md"><img alt="FuSa HSR: 6/6 PASS" src="https://img.shields.io/badge/FuSa%20HSR-6%2F6%20PASS-brightgreen"></a>
  <a href="#組態"><img alt="FPGA: PYNQ-Z2 50 MHz" src="https://img.shields.io/badge/FPGA-PYNQ--Z2%2050%20MHz-6f42c1"></a>
  <a href="LICENSE"><img alt="license: Apache-2.0" src="https://img.shields.io/badge/license-Apache--2.0-blue"></a>
</p>

<p align="center"><a href="docs/img/rv32_architecture.svg"><img src="docs/img/rv32_architecture.svg" width="960" alt="Magpie M0 RV32IMC datapath with IBUF lookup, fill, AXI-Lite fetch and clock cycles"></a></p>

Magpie_M0 是一顆可合成的 **RISC-V RV32IMC** 處理器與參考 SoC，並提供**雙核 lockstep（DCLS）**功能安全選項：
編譯時定義 `M0_DCLS`，CPU 就換成 main + shadow 兩顆核心逐 cycle 比對，任何不一致都以 `dcls_err_o` 告警。
[`fusa/`](fusa/) 依 ISO 26262 整理 DCLS 的工作產品，並以可重現的故障注入產生綁定 commit 的驗證證據。

> A synthesizable **RISC-V RV32IMC** SoC with an optional **dual-core lockstep (DCLS)** safety mechanism and
> ISO 26262-style FuSa work products backed by reproducible fault-injection evidence.
> RTL-verified with Verilator and implemented on PYNQ-Z2 (xc7z020) at 50 MHz.

<p align="center"><img src="docs/img/soc_toplevel.svg" width="820" alt="Magpie_M0 SoC 頂層架構圖 — rv32i／rv32i_dcls → axil2axi4 ×2 → axi_xbar 2×5 → Boot ROM / SRAM / axi2apb（UART·TIMER·GPIO）/ CLINT / PLIC"></p>

`rv32i` 是多週期 CPU，一次執行一條指令：控制 FSM 依序驅動**取指**（`rv32_ifu`，RV32C 由 `rv32i_cdec` 展開）、**解碼**（`rv32_idu`）、**執行**（`rv32_alu` 共用加減法器與移位器、`rv32i_muldiv`）與**存取**（`rv32_lsu`，跨字非對齊拆成兩筆）。`rv32i_csr`／`rv32_trap` 處理 M-mode trap、15 條 fast interrupt 與 Smrnmi，`rv32_dbg` 提供 Debug 0.13.2 的 dcsr 與 abstract 暫存器存取。

### CPU 架構與效能

| 項目 | Small | Balanced | Performance |
|---|---:|---:|---:|
| ISA | RV32IMC | RV32IMC | RV32IMC |
| Pipeline | 無 | 無 | 無 |
| `M0_CONFIG` | 1 | 2 | 3 |
| `FETCH_EARLY` | 1 | 2 | 2 |
| `LSU_EARLY` | OFF | ON | ON |
| [IBUF](#ibuf-架構與分支取指) | OFF | 64 筆 | 128 筆 |
| MUL cycles | 2 | 2 | 2 |
| DIV cycles | 34 | 34 | 34 |
| CoreMark 週期數（10 次迭代） | 7,241,765 | 4,779,745 | 4,282,043 |
| CPI | 2.660 | 1.756 | 1.573 |
| **CoreMark/MHz** | 1.381 | 2.092 | 2.335 |
| 同頻效能（相對 Small） | 100.0% | 151.5% | 169.1% |

單核與 DCLS 使用相同的零等待 Boot ROM 韌體，各組週期數和 CRC 一致。模擬未滿 CoreMark 官方 10 秒規則。

### TSMC 28 nm LVT — 最高操作頻率

| 項目 | Small | Balanced | Performance |
|---|---:|---:|---:|
| SS 最短週期（ns） | 1.00 | 1.13 | 1.18 |
| **SS Fmax（MHz）** | 1,000.0 | 885.0 | 847.5 |
| SS 元件面積（µm²） | 14,616 | 28,877 | 42,116 |
| SS 理想 CoreMark（估算） | 1,380.9 | 1,851.5 | 1,979.1 |
| FF 最短週期（ns） | 0.57 | 0.73 | 0.73 |
| **FF Fmax（MHz）** | 1,754.4 | 1,369.9 | 1,369.9 |
| FF 元件面積（µm²） | 17,019 | 28,560 | 41,002 |
| FF 理想 CoreMark（估算） | 2,422.6 | 2,866.0 | 3,199.1 |

SS 慢角為 0.81 V、125 °C，FF 快角為 0.99 V、0 °C。理想 CoreMark 以零等待模擬的 CoreMark/MHz 乘上各角落的 Fmax，使用未四捨五入的數值計算。

### TSMC 28 nm SVT — 低功耗設計

| 項目 | Small | Balanced | Performance |
|---|---:|---:|---:|
| 暫存器數量 | 1,723 | 5,499 | 9,147 |
| Clock Gating 覆蓋率 | 98.78% | 99.62% | 99.77% |
| TT 元件面積（µm²） | 9,977 | 19,107 | 27,831 |
| TT 動態功耗（µW） | 68.12 | 143.98 | 220.77 |
| TT 漏電功耗（µW） | 6.54 | 14.08 | 21.41 |
| **TT 總功耗（µW）** | 74.66 | 158.06 | 242.18 |
| SS 元件面積（µm²） | 9,936 | 19,077 | 27,797 |
| SS 動態功耗（µW） | 50.96 | 107.78 | 160.67 |
| SS 漏電功耗（µW） | 0.41 | 0.80 | 1.18 |
| **SS 總功耗（µW）** | 51.37 | 108.58 | 161.85 |
| SS 每 MHz 功耗（µW/MHz） | 1.027 | 2.172 | 3.237 |
| SS 每次迭代能量（nJ） | 744 | 1,038 | 1,386 |

固定 50 MHz，啟用 Clock Gating，依 CoreMark RTL SAIF 估算功耗。TT 典型角為 0.90 V、25 °C，SS 低電壓角為 0.81 V、−40 °C。

LVT 和 SVT 各自使用 Design Compiler 合成單核 CPU，包含暫存器檔與 IBUF，未做 APR。最高頻率和最低功耗來自不同網表。

[完整量測條件與重現方法](docs/m0_performance.md) · [15 組 DC 結果 CSV](docs/ppa_summary.csv)

> 原 SoC 相容設定維持 1.747 CoreMark/MHz。PYNQ-Z2 採 Small，先前單核與 DCLS 均通過 50 MHz 繞線後時序檢查。下方 ibex 比較、FPGA 報告、波形與正式 FuSa 證據沿用先前版本。本次 ASIC 評估只到 DC。

## 特色

- **CPU**：RV32IMC_S（Zicsr / M / C），單 hart、M-mode，單級無管線的多週期 CPU；提前取指與資料存取、可配置的 ROM 指令緩衝、兩拍乘法與可選的除法提前完成機制；加減法與移位共用運算器；硬體非對齊 load／store（跨字拆成兩筆存取）
- **中斷與 NMI**：15 條 fast interrupt（`mie`／`mip` bit 16–30，SoC 接 [0] UART、[1] GPIO、[2] TIMER、[3] I²C），Smrnmi 1.0 可回復 NMI（`mnret`，外部 `nmi_i` 經 2-FF 同步）
- **除錯**：RISC-V Debug 0.13.2，JTAG DTM + Debug Module（abstract 暫存器存取、system bus access），可用 OpenOCD／gdb；沒有 program buffer 與硬體 trigger
- **互連**：CPU 的 I／D 兩個 AXI-Lite 埠與 Debug Module 的 system bus access → 3×5 AXI4 crossbar（SBA 可存取全部 slave）；AXI→APB4 橋；未映射位址回 DECERR、ROM 寫入回 SLVERR
- **記憶體與週邊**：64 KiB Boot ROM、64 KiB SRAM、UART、TIMER、GPIO、CLINT、PLIC（另有 SPI / I²C / CAN / WDT IP）
- **DCLS（`M0_DCLS`）**：shadow 晚 2 cycle、逐位元比對 187 個輸出、告警 latch 與清除、開機自測、reset 鏈交叉監控
- **FuSa**：8 條硬體安全需求、6 條使用前提、DFMEA；HSR 屬性與追溯檢查、指定故障案例、對照組、可追溯證據
- **FPGA**：PYNQ-Z2（xc7z020）50 MHz，單核與 DCLS 板級組態皆時序收斂；PYNQ overlay（PS 經 AXI 讀 SoC UART）：v1.0.0 已在實板執行，v1.1.0 以 Verilator 模擬驗證同一路徑、未重新上板

## 組態

[非管線化效能與 FuseSoC 使用說明](docs/m0_performance.md) 包含各組態的量測、記憶體限制和重現指令。


| 組態 | 單核 | DCLS |
|---|---|---|
| CPU 模組 | `rv32i` | `rv32i_dcls`（2 × `rv32i`） |
| 編譯開關 | （預設） | `M0_DCLS` |
| 安全機制 | — | 187 位元比對、告警 latch／清除、開機自測、reset 鏈監控 |
| SoC 測試（cycles） | 2,893 | 2,893（與單核相同） |
| FPGA LUT／FF／DSP | 6,706／3,441／2 | 10,827／5,962／4 |
| 50 MHz Setup WNS | +0.246 ns | +0.288 ns |
| SoC 預設（CoreMark/MHz） | 1.747 | 1.747 |
| PYNQ-Z2 組態（CoreMark/MHz，模擬） | 1.381 | 1.381 |
| 面積 — 商用 28 nm，500 MHz（kGE） | 30.53 | 67.12 |
| 故障注入 | — | 700 次隨機 SEU 漏抓 0、誤報 0 |
| FuSa 證據 | — | HSR 6/6 PASS · 對照組 2/2 · 歷史證據 ff99d52ae5 · ASIL B（假設） |
| PYNQ-Z2 overlay | 🟡 模擬 PASS（35,581 cycles；本版未上板） | 🟡 模擬 PASS（36,324 cycles；本版未上板） |
| 驗證狀態 | 🟢 Green | 🟢 Green（模擬、故障注入）· 🟡 Amber（SPFM／LFM 規劃中） |

- SoC 測試為同一套 directed 冷啟動整合測試（Verilator）。效能與面積的量測方法見[效能與面積](#效能與面積)。
- FPGA 數字取自 Vivado 2025.1、xc7z020clg400-1 的實作報告。
- 驗證狀態：🟢 主要驗證完成；🟡 部分完成，仍有規劃中項目；🔴 驗證很少。實際投產前請自行評估驗證完整度。

## 效能與面積

以下為原 SoC 相容設定及歷史面積比較。三種新組態的 DC 結果見[效能總覽](docs/m0_performance.md)。

量測方法比照 [lowRISC ibex](https://github.com/lowrisc/ibex) README 的組態表：效能為 CoreMark/MHz，面積只算 CPU 核心
（含暫存器檔，不含匯流排、記憶體、週邊），以 NAND2 等效閘數（kGE）表示。

| 項目 | `rv32i`（單核） | `rv32i_dcls`（DCLS） | 方法 |
|---|---:|---:|---|
| 效能（CoreMark/MHz） | 1.747 | 1.747 | Verilator cycle-accurate，10 次迭代，每次 572,522 cycles |
| CPI（CoreMark 計時區間） | 2.103 | 2.103 | `mcycle` ÷ `minstret` |
| 面積 — 商用 28 nm，500 MHz（kGE） | 30.53 | 67.12 | Design Compiler X-2025.06-SP3 · SVT · SS 0.81 V 125 °C · 2.0 ns · 除以 NAND2 D1（0.378 µm²） |
| 面積 — 商用 28 nm，100 MHz（kGE） | 27.54 | 61.10 | 同上，時脈放寬到 10 ns（接近最小面積） |
| 正反器數 | 1,724 | 4,232 | DC 合成後計數（2.0 ns） |

**與 ibex 同基準的比較**：ibex 以**同一套 DC 流程、同一製程庫與約束**實測（lowRISC ibex v2.1.0，頂層 `ibex_top`）。
ibex 預設使用 latch 暫存器檔，M0 的實際設計用正反器（帶 reset），所以兩種暫存器檔都量：M0 的 latch 版把暫存器檔換成只用於比對的
latch 模型（[`dv/perf/area/rv32_rfu_latch.v`](dv/perf/area/rv32_rfu_latch.v)，結構同 ibex：寫入資料先打一拍、每個字一個 clock gate、
latch 不 reset），其餘不變；這個模型不進 RTL，也不用於 FPGA 或 DCLS。ibex 的正反器版用其 `RegFile = RegFileFF`。

| 項目（kGE，2.0 ns／10 ns） | M0 `rv32i` | ibex small | M0 `rv32i_dcls` | ibex small + SecureIbex |
|---|---:|---:|---:|---:|
| 正反器暫存器檔 | 30.53／27.54 | 28.45／26.32 | 67.12／61.10 | 66.85／62.73 |
| latch 暫存器檔 | 25.50／23.20 | 23.58／22.05 | 57.17／52.44 | 60.33／57.42 |
| 效能（CoreMark/MHz） | 1.747 | 2.47 | 1.747 | — |

- ibex small 為 RV32IMC、3-cycle 乘法器，不含 PMP、icache。SecureIbex 除了 lockstep，還含暫存器檔 ECC、dummy instruction、
  硬化 PC 等安全措施，與 M0 DCLS 的保護範圍不完全相同。ibex 的 CoreMark/MHz 取自其 README。

- **效能**：CoreMark 取自 EEMBC 官方 repo，固定 commit，在執行時下載，不放進本 repo；編譯旗標與 ibex 相同
  （`-O3 -falign-functions=16 -funroll-all-loops -finline-functions -falign-jumps=4`，`-march=rv32imc_zicsr`）。
  程式放在零等待的 Boot ROM，資料放在 SRAM。2K performance run 的 CRC 全部正確。模擬無法滿足 CoreMark 要求的 ≥10 秒執行時間，
  ibex 在模擬中也有同樣限制；數字是 cycle-accurate 的，和實際時脈無關。DCLS 的 main 直接驅動匯流排，所以效能與單核相同。
- **面積**：Design Compiler `compile_ultra` 的合成結果，沒有經過 APR；I/O 各保留 30% 週期，製程庫與晶圓廠資料不在本 repo。
- **比較限制**：更換 CPU 組態後需重新合成，才能用同一版 RTL 比較面積與效能。

## 驗證現況

| # | 項目 | 結果 |
|---|---|---|
| RTL | CPU 與 7 個 APB IP 獨立展開檢查 | ✅ **9/9** |
| SoC | Verilator 冷啟動整合（ROM 開機、SRAM、UART TX/RX、GPIO、TIMER、CLINT、PLIC 優先權、IRQ 延遲、存取錯誤） | ✅ **5/5 步驟** · 2,893 cycles |
| 中斷／NMI | fast interrupt ×4、RNMI、RNMI 與同步例外同時發生（單核與 DCLS） | ✅ 單核與 DCLS 皆 PASS |
| JTAG 除錯 | Verilator remote_bitbang + OpenOCD：IDCODE、halt／resume、抽象暫存器讀寫、SBA 讀寫 ROM／SRAM／APB、reset | ✅ **21/21** |
| FPGA ROM | 板用 ROM 模擬（50 MHz、UART console、5 次 RX loopback、LED、tohost） | ✅ 113,700 cycles |
| 波形 | 26 個完整流程的 RTL 波形與自動檢查（AXI/APB 交易、例外、中斷、UART frame） | ✅ **26/26** |
| 板級繞線後時序 | Vivado 2025.1 · xc7z020clg400-1 · 50 MHz | ✅ WNS +0.246 ns · WHS +0.060 ns |
| 互通 | Xilinx SmartConnect/APB4、AXI IIC、UARTLite ↔ M0（可攜式模型） | ✅ 模型通過 · ✅ XSim 原廠模型通過 |
| DCLS | 雙核 lockstep SoC：無故障基準、比較器自測、定向與隨機 SEU 故障注入、FPGA ROM 經 GPIO 觸發自測與注入 | ✅ 漏抓 **0**、誤報 **0**（700 次 SEU：偵測 375、遮蔽 251、潛伏 74） |
| DCLS 繞線後時序 | Vivado · `M0_DCLS` + `DCLS_FI` · 50 MHz | ✅ WNS +0.288 ns · WHS +0.065 ns |
| FuSa（DCLS） | ISO 26262 工作產品（HSR、AoU、DFMEA）、HSR 屬性與追溯檢查、指定故障案例與對照組、可追溯證據 | ✅ 已實作需求 **6/6** PASS · 對照組 2/2 · 歷史證據 ff99d52ae5 |

<details><summary><b>FPGA 實作明細</b>（PYNQ-Z2 · 50 MHz，含 Xilinx IP 互通設計）</summary>

### FPGA 實作（PYNQ-Z2 · 50 MHz）

| 設計 | Setup WNS | Hold WHS | Slice LUT | Register | BRAM Tile | DSP |
|---|---:|---:|---:|---:|---:|---:|
| 板上自測 `m0_pynq_z2` | +0.246 ns | +0.060 ns | 6706（12.61%） | 3441（3.23%） | 16（11.43%） | 2（0.91%） |
| DCLS `m0_pynq_z2_dcls` | +0.288 ns | +0.065 ns | 10827（20.35%） | 5962（5.60%） | 16（11.43%） | 4（1.82%） |
| Xilinx IP 互通 | +0.813 ns | +0.063 ns | 7744（14.56%） | 4719（4.44%） | 16（11.43%） | 2（0.91%） |
| PYNQ overlay `m0_pynq_z2_ps` | +0.251 ns | +0.030 ns | 7433（13.97%） | 4164（3.91%） | 16（11.43%） | 2（0.91%） |
| PYNQ overlay `m0_pynq_z2_ps_dcls` | +0.121 ns | +0.017 ns | 11383（21.40%） | 6681（6.28%） | 16（11.43%） | 4（1.82%） |

PYNQ overlay 版含 Zynq PS7、SmartConnect 與 `m0_pynq_ctrl`（50 MHz 由 PS FCLK0 提供），所以資源比 PL-only 版多。

</details>

- 驗證範圍：SoC 整合（UART TX/RX、PLIC 優先權與重觸發、SRAM 取指、AXI crossbar 競爭、AXI→APB 等待／背壓／錯誤、CPU 存取錯誤）；
  CPU 負載下 IRQ 延遲（MEIP → claim，門檻 128）35 / 57 / 39 / 43 cycles；每個波形流程 ≥ 48 cycles 並附自動檢查。
- 不在本次範圍：SPI/I²C/CAN/WDT 的 CPU 整合、隨機化協定回歸、形式驗證、DCLS 的 SPFM/LFM 量化（FuSa P2/P3）與共因故障分析。

## 快速開始

需要 Verilator 5、RISC-V GCC、Python 3（FPGA 另需 Vivado 2025.1）。工具路徑可用 `RISCV_BIN`、`VERILATOR_BIN`、`VIVADO` 等變數覆寫。

```bash
make trial          # SoC 冷啟動整合（Verilator）
make dcls           # DCLS：無故障基準、自測、定向與 700 次隨機 SEU 故障注入
make fusa-verify    # FuSa：HSR 檢查 + 指定故障案例 + 對照組 → verify.json
make fusa-check     # 核對已發佈證據的雜湊，以及設計是否變更（CURRENT／STALE）
```

<details><summary><b>全部指令</b></summary>

```bash
# RTL：CPU/IP 展開檢查 + SoC 冷啟動整合
make cpu-link ip-link rom trial

# FPGA：板用 ROM 模擬 → bitstream
make fpga-trial fpga-bit
make fpga-reference-model fpga-reference      # Xilinx IP 互通設計

# DCLS：雙核 lockstep SoC 驗證與故障注入；DCLS bitstream
make dcls
make fpga-dcls-bit

# FuSa（fusa/README.md）
make fusa-lint fusa-test                      # HSR 屬性與追溯檢查、單元測試
make fusa-verify fusa-check

# 流程波形 → docs/waveform.html（需 Magpie_skill/wave，內部工具）
make fpga-wave

# 效能與面積（dv/perf/，方法同 ibex）
make perf-coremark                                         # CoreMark/MHz（Verilator）
make perf-area-dc REF_CELL=<NAND2 D1 cell>                 # 需 Design Compiler 與 28 nm 製程庫設定

# 由 build/ 與 fusa/evidence 重新產生 docs/design_report.html 與本 README
make design-report

# 實板：PYNQ overlay（PS 經 AXI 放開 SoC、讀 UART），需 SSH 與板上免密碼 sudo
make fpga-ps-sim                              # 上板前：Verilator 模擬控制區塊與 console 擷取
make fpga-ps-bit fpga-ps-dcls-bit             # 單核與 DCLS overlay（.bit + .hwh）
make fpga-board-run BOARD_IP=<board-ip>       # 部署、執行、取回 build/fpga/m0_pynq_run.log
```

</details>

## 架構

<p align="center"><img src="docs/img/cpu_block.svg" width="820" alt="RV32IMC CPU modules, control states, clock cycles, AXI-Lite ports, interrupts and debug"></p>

### CPU 微架構 — 多週期控制狀態機

<p align="center"><img src="docs/img/cpu_fsm.svg" width="820" alt="rv32i 控制狀態機：BOOT → FETCH_AR → FETCH_R → EXEC → MEM_RD / MEM_WR"></p>

CPU 一次執行一條指令。ALU 與分支可在退休時送出下一筆取指，緩衝命中時直接進入 EXEC。Load 和 store 可在 EXEC 送出請求，收到回應後才退休。

<details><summary><b>SoC 與 CPU 說明</b></summary>

- **資料路徑**：CPU 的 I 埠（取指、唯讀）與 D 埠（load/store）都是 AXI-Lite，各經 `axil2axi4` 轉成 single-beat AXI4，成為 `axi_xbar` 的 M0／M1。
- **位址解碼**：xbar 依 `S_BASE/S_MASK` 分到 5 個 slave；`CONN=10'b11111_00101` 讓 I 埠只連 SRAM（S0）與 Boot ROM（S2），對周邊取指回 DECERR → instruction access fault。未映射位址由 xbar 內建 slave 回 DECERR。
- **記憶體**：Boot ROM 64 KiB（寫入回 SLVERR）；SRAM 64 KiB（FPGA 推成 BRAM，最後一字為 tohost）。
- **週邊**：`axi2apb` 把 S1 轉成 APB4，slot 0–2 為 UART／TIMER／GPIO，空 slot 回 DECERR；I²C 只在 `FPGA_I2C=1` 的互通設計接上。CLINT、PLIC 經 `axi4_to_reg` 轉成暫存器介面。
- **中斷**（橘色虛線）：MEIP ← PLIC（UART src1、GPIO src2）；MTIP ← APB TIMER ∨ CLINT mtip；MSIP ← CLINT msip。
- **時脈／重置**：單一時脈；`reset_n` 非同步拉低，經 2 級同步器同步釋放為 `rst_n`。
- **DCLS 埠**（藍色虛線框）：`dcls_err_o`、`dcls_st_ok_o`、`dcls_selftest_i`、`dcls_err_clr_i`；單核組態下輸出固定為 0。FPGA 頂層接到 GPIO bit 16–18，讓韌體觸發自測並讀回告警。
- **核心**：`rv32i`，RV32IMC_S（`ZICSR=1 M_EXT=1 C_EXT=1`），single-issue **單級、無管線的多週期 CPU**，一次只執行一條指令。
- **週期數**取決於緩衝命中與 AXI 等待時間。SoC 預設 MUL 執行 2 拍，DIV／REM 執行 1 至 34 拍。
- **壓縮指令**：FETCH_R 展開 C 指令並處理跨字邊界的 32-bit 指令，`ir_q` 保存展開後的指令。
- **例外**：AXI 錯誤回應轉成 access fault（mcause 1/5/7，mtval＝位址），錯誤回應後 1 cycle 進入 mtvec。
- **除錯**：保留 DEBUG 狀態與 `halt_cause_o`；SoC 經 JTAG Debug Module 存取。

| 位址 | 用途 |
|---|---|
| `0x0000_0000` | Boot ROM 64 KiB（寫入 → SLVERR） |
| `0x8000_0000` | SRAM 64 KiB（最後一字為 tohost） |
| `0x1000_0000` / `_1000` / `_2000` | UART / APB TIMER / GPIO（APB slot 0–2） |
| `0x0200_0000` | CLINT（msip、mtimecmp、mtime） |
| `0x0C00_0000` | PLIC |
| 其他 | 未映射 → DECERR |

</details>

### IBUF 架構與分支取指

[![IBUF entry layout, tag comparison, fill path and conditional branch timing by configuration](docs/img/ibuf_architecture.svg)](docs/img/ibuf_architecture.svg)

**IBUF（Instruction Buffer）** 是以指令起始 PC 為索引的直接映射緩衝。它只保存不可改寫的 64 KiB Boot ROM 指令。CPU 在分支執行當拍算出實際的下一個 PC，再依該位址決定能否重用指令。沒有分支預測或推測執行，SRAM 程式也不使用 IBUF。

| 組態 | IBUF 筆數 | Index | Tag | 條件分支提前取指 |
|---|---:|---|---|---|
| Small | 關閉 | — | — | 否，`FETCH_EARLY=1` |
| Balanced | 64 | `PC[6:1]` | `PC[15:7]` | 是，`FETCH_EARLY=2` |
| Performance | 128 | `PC[7:1]` | `PC[15:8]` | 是，`FETCH_EARLY=2` |
| 原 SoC 相容設定 | 8 | `PC[3:1]` | `PC[15:4]` | 是，`FETCH_EARLY=2` |

- **查詢**　支援 RV32C，因此以 2 bytes 為單位索引。每筆包含有效位元、Tag 與 49 位資料（32 位指令、原始低 16 位、1 位壓縮指令標記）。壓縮指令以展開後的形式保存。有效位元為 1 且 Tag 相符才命中。
- **填入與替換**　處於 `EXEC` 且無例外或清除事件時，以目前 PC 寫入指令。同一索引只能保存一筆，例如 Balanced 的 `0x0014` 與 `0x0094` 會互相替換。排除 ROM 最後一個半字 `0xFFFE`，避免快取跨越 ROM 邊界的指令。
- **失效**　重置、進入除錯、執行 FENCE 類指令或 `zc_flush`（例外、中斷進入或 MNRET 退休）會清除全部有效位元。一般分支回跳保留 IBUF，只清除循序取指留下的半字緩衝（CBUF）。

#### 分支成立與未成立時的週期

條件分支本身執行 **1 拍**。下表以該拍為 `N`，列出下一條指令何時進入 `EXEC`。假設取指位址當拍被接受、下一拍回傳資料、一次讀取即可取得完整指令，且沒有中斷、例外、除錯或 CBUF 命中。

| 組態與分支結果 | 下一個 PC | IBUF 命中 | IBUF 未命中或關閉 |
|---|---|---|---|
| Balanced／Performance，成立（Taken） | 分支 PC + 分支位移 | N+1 執行目標指令 | N+2 執行目標指令 |
| Balanced／Performance，未成立（Not taken） | 分支 PC + 2（壓縮）或 + 4 | N+1 執行循序指令 | N+2 執行循序指令 |
| Small，成立或未成立 | 依比較結果選目標或循序位址 | — | N+3 執行下一條指令 |

- **命中**　分支退休時直接更新指令暫存器，跳過 `FETCH_AR` 和 `FETCH_R`，不送出取指請求。
- **未命中**　Balanced 和 Performance 在 N 拍送出取指位址，N+1 進入 `FETCH_R`。Small 在 N+1 才進入 `FETCH_AR`，N+2 進入 `FETCH_R`。
- **其他情況**　未成立時，若 CBUF 已有完整的下一條壓縮指令，Balanced／Performance 可在 N+1 執行，Small 可在 N+2 執行。跨字指令可能需要第二次讀取，AXI 停等也會增加週期。JAL 可提前送出目標位址，JALR 則走 `FETCH_AR`。

#### IBUF 時序圖

以下取自 [`tb_early.sv`](dv/cpu/tb_early.sv) 的 8 筆 IBUF 迴圈測試。x4 初值為 3，每次執行 `addi x4, x4, -1` 後，以 `bne x4, x0, -4` 判斷是否回跳。

每欄代表一拍，**看同一欄的兩個 PC** 即可分辨寫入與查詢。`IBUF write PC` 是本拍執行的指令位址，`Next PC lookup` 是下一條指令的查詢位址。每欄右側的時脈上升緣更新暫存器，橫線表示該欄位未使用。

[![IBUF loop timing from cycle 29 to 37, including four hits and a fall-through miss](docs/img/ibuf_loop.svg)](docs/img/ibuf_loop.svg)

1. **第 29–30 拍，首次填入。** 執行 `0x14` 的 ADDI 時寫入該指令，並查詢 `0x18`。BNE 尚未填入，因此第 29 拍送出位址，第 30 拍接收 ROM 資料。
2. **第 31–34 拍，連續命中。** 第 31 拍執行 BNE，寫入 `0x18`，同時回跳命中 `0x14`。第 32 拍 ADDI 又命中剛寫入的 `0x18`。這四拍 `ibuf_hit=1`、`i_arvalid=0`，每拍都在 `EXEC`。
3. **第 35–37 拍，離開迴圈。** 第 35 拍 BNE 未成立，改查 `0x1C`，未命中。第 36 拍接收資料，第 37 拍進入 `EXEC`。測試刻意在此放入非法 store，驗證例外處理。

**如果 ROM 暫時無法接受位址，會發生什麼事？** 下圖沿用同一測試，額外讓第 35 拍的 `i_arready` 為 0。原測試在偶數拍也不接受位址，因此請求延後兩拍。

[![AXI address held through cycles 35 to 37, data returned in cycle 38 and execution in cycle 39](docs/img/ibuf_stall.svg)](docs/img/ibuf_stall.svg)

第 35–37 拍，CPU 保持 `i_arvalid=1` 和 `i_araddr=0x1C`，直到第 37 拍 `i_arready=1` 才完成位址握手。第 38 拍 `i_rvalid` 與 `i_rready` 同時為 1，下一條指令從原本的第 37 拍延至**第 39 拍**執行。

RTL 參考 [取指與緩衝](rtl/rv32_ifu.v)、[分支控制與退休](rtl/rv32i.v)。[IBUF 定向測試](dv/cpu/tb_ibuf.sv) 涵蓋 8、64、128 筆的索引、衝突替換與失效行為。

### DCLS 微架構 — 雙核 lockstep（`M0_DCLS`）

<p align="center"><img src="docs/img/cpu_dcls.svg" width="820" alt="rv32i_dcls：u_main 驅動 SoC 輸出；輸入延遲 2 cycle 送 u_shadow；main 輸出延遲 2 cycle 後與 shadow 輸出逐位元比對"></p>

`u_main` 驅動 SoC；`u_shadow` 晚 2 cycle 執行同一程式。main 的 187 個輸出延遲 2 cycle 後與 shadow 輸出逐位元比對，不一致即 latch `dcls_err_o`。

<details><summary><b>DCLS 說明</b></summary>

- **結構**：`rv32i_dcls` 內含兩顆相同的 `rv32i`。`u_main` 驅動所有 SoC 輸出；`u_shadow` 收到延遲 2 cycle 的同一組輸入（AXI 回應、IRQ、debug）與延後釋放的 reset，執行同一程式。
- **比對**：main 的 187 個輸出（I／D 埠位址與 valid/ready、寫資料、strobe、debug、halt）經 2 cycle 延遲線，與 shadow 輸出在 `dcls_cmp` 逐位元比對；不一致時下一 cycle `dcls_err_o` 拉高並 latch，直到 `dcls_err_clr_i` 或 reset。
- **自測**：`dcls_selftest_i` 上升沿把 shadow 側一個位元反相 1 cycle，走真實的比對與 latch 路徑；通過時 `dcls_err_o` 只出現 1-cycle 脈衝並由硬體還原，`dcls_st_ok_o` 置 1。
- **重置保護**：`dcls_rst` 以兩條獨立鏈產生 shadow reset 與比較致能並交叉檢查；任一條卡住都會告警，不會默默停止比對。
- **故障注入**（紅色虛線，`DCLS_FI`，預設不編入）：翻轉 shadow 下一次取指的 `i_rdata[1]`，用來在 FPGA 上證明告警路徑有效。
- **成本**：FPGA 上 LUT 6,706 → 10,827、FF 3,441 → 5,962、DSP 2 → 4，50 MHz WNS +0.288 ns；main 直接驅動匯流排，SoC 測試 cycle 數與單核相同。

</details>

## DCLS 驗證與 FuSa

### DCLS（雙核 lockstep）SoC 驗證與故障注入

`make dcls`：以 `M0_DCLS` 把 CPU 換成 `rv32i_dcls`（main + shadow，DELAY=2，逐位元比對 187 個輸出），跑同一套 SoC 測試並做故障注入。

| 步驟 | 結果 |
|---|---|
| 無故障基準 | PASS DCLS no-fault: dcls_err never asserted, main/shadow state equal=1 (cycles=2893)；cycles DCLS=2893、單核=2893 |
| 比較器自測 | DCLS self-test: 8/8 one-cycle alarm pulses, st_ok=1, SoC test unaffected (cycles=2893) |
| 定向故障 | 6/6 符合預期 |
| 隨機 SEU（種子 20261204） | 700 次 SEU：detected 375、masked 251、latent 74、silent 0、false_alarm 0、error 0；偵測延遲 min/median/max = 2 / 4 / 581 cycles |
| FPGA ROM（GPIO 觸發） | FPGA DCLS: GPIO-driven self-test (1-cycle alarm, st_ok=1) and shadow fetch fault injection detected 5 cycles after trigger; firmware unaffected；FPGA ROM: 50 MHz UART console, five RX loopbacks, LED and tohost (cycles=362181) |

- **判定**：偵測＝`dcls_err` 告警；遮蔽＝無告警、SoC 測試通過、main/shadow 狀態一致；潛伏＝無告警、測試通過，但 regfile/CSR 不一致（尚未傳到輸出）；**漏抓＝無告警但 SoC 功能失敗，必須為 0**。
- 偵測延遲 min / median / max：2 / 4.0 / 581 cycles。延遲線（main→比較器）的暫態故障在告警後以 `dcls_err_clr_i` 清除，SoC 測試照常完成。
- FPGA：韌體經 GPIO（out[16] 自測、[18] 故障注入；in[16] 告警、[17] 自測 OK）觸發比較器自測與 shadow 取指位元翻轉（`DCLS_FI`，預設不編入），讀回告警後回報 `DCLS self-test OK, fault injection detected`。

<details><summary>各暫存器注入結果</summary>

| 目標 | 暫存器 | 注入 | 偵測 | 遮蔽 | 潛伏 |
|---|---|---:|---:|---:|---:|
| main | pc_q | 25 | 22 | 3 | 0 |
| main | ir_q | 25 | 6 | 19 | 0 |
| main | state_q | 25 | 25 | 0 | 0 |
| main | maddr_q | 25 | 22 | 3 | 0 |
| main | mwdata_q | 25 | 25 | 0 | 0 |
| main | mwstrb_q | 25 | 25 | 0 | 0 |
| main | regfile | 25 | 8 | 7 | 10 |
| main | mtvec | 25 | 25 | 0 | 0 |
| main | mepc | 25 | 6 | 19 | 0 |
| main | mcause | 25 | 0 | 25 | 0 |
| main | mscratch | 25 | 0 | 0 | 25 |
| main | muldiv acc | 25 | 2 | 23 | 0 |
| shadow | pc_q | 25 | 23 | 2 | 0 |
| shadow | ir_q | 25 | 6 | 18 | 1 |
| shadow | state_q | 25 | 25 | 0 | 0 |
| shadow | maddr_q | 25 | 22 | 3 | 0 |
| shadow | mwdata_q | 25 | 25 | 0 | 0 |
| shadow | mwstrb_q | 25 | 25 | 0 | 0 |
| shadow | regfile | 25 | 2 | 10 | 13 |
| shadow | mtvec | 25 | 25 | 0 | 0 |
| shadow | mepc | 25 | 6 | 19 | 0 |
| shadow | mcause | 25 | 0 | 24 | 1 |
| shadow | mscratch | 25 | 0 | 0 | 25 |
| shadow | muldiv acc | 25 | 2 | 23 | 0 |
| dly_out | main→cmp | 50 | 50 | 0 | 0 |
| dly_in | →shadow | 50 | 5 | 45 | 0 |

</details>


### DCLS FuSa（ISO 26262 工作產品與可追溯證據）

`fusa/` 以 SEooC（脫離情境的安全元件）方式整理 DCLS 的功能安全工作產品，並以 Verilator 重現驗證。
假設的安全目標 **SG-M0-1（ASIL B）**：CPU 的隨機硬體故障若可能改變匯流排存取或執行結果，必須在影響傳出前以 `dcls_err_o` 通報。
M0 只產生告警，安全反應由整合者負責（使用前提 AOU-M0-1）。

<p align="center"><img src="docs/img/fusa_flow.svg" width="820" alt="FuSa 驗證流程：工作產品 → hsr_check → 固定 commit 匯出 → probe 注入 → verify.py 判定 → verify.json → publish → fusa-check"></p>

| 工作產品 | 內容 |
|---|---|
| [`fusa/hsr.yaml`](fusa/hsr.yaml) | 硬體安全需求 HSR-M0-DCLS-01…08：類型、ASIL、分配的 RTL 模組、驗證方法、判定用的時間上限 |
| [`fusa/aou.yaml`](fusa/aou.yaml) | 使用前提 AOU-M0-1…6：告警處理、開機自測、共因故障、合成保留、`DCLS_FI` 不得量產 |
| [`fusa/dfmea.yaml`](fusa/dfmea.yaml) | DFMEA-M0-DCLS-001…008：失效、原因、控制、對應需求與 AoU、驗收方式 |
| [`fusa/fault_model.yaml`](fusa/fault_model.yaml) | 統計式故障注入的分區、故障種類（SEU、stuck-at）、ISO 26262-5 分類與指標公式 |
| [`fusa/evidence/`](fusa/evidence) | 已發佈證據：`verify.json`（commit、工具版本、所有輸入與 log 的 sha256、逐案量測）與逐案 log |

| ID | 需求 | 類型 | ASIL | 驗證方法 | 量測 | 結果 |
|---|---|---|---|---|---|---|
| HSR-M0-DCLS-01 | 比較不一致即告警 | mechanism | B | fault_injection、requirements_test | 告警延遲 ≤ 1 cycle（7 案） | ✅ PASS |
| HSR-M0-DCLS-02 | 告警保持與清除 | mechanism | B | fault_injection、requirements_test | 保持 15 cycle、清除後 1 cycle 回到 0 | ✅ PASS |
| HSR-M0-DCLS-03 | 比較器開機自測 | mechanism | B | fault_injection、requirements_test | 請求後 2 cycle、脈衝 1 cycle、st_ok=1 | ✅ PASS |
| HSR-M0-DCLS-04 | reset／比較致能鏈監控 | mechanism | B | fault_injection | reset 釋放後 4–5 cycle 告警 | ✅ PASS |
| HSR-M0-DCLS-05 | 無故障不誤報 | mechanism | B | requirements_test | SoC 測試 3694 cycles、無告警 | ✅ PASS |
| HSR-M0-DCLS-06 | 單核組態不受影響 | config | QM | requirements_test | SoC 測試 3694 cycles、無告警 | ✅ PASS |
| HSR-M0-DCLS-07 | 核心故障 SPFM | metric | B | fault_injection、analysis | — | ⏳ 規劃中 |
| HSR-M0-DCLS-08 | 安全機制 LFM | metric | B | fault_injection、analysis | — | ⏳ 規劃中 |

- **驗證流程**（`make fusa-verify`）：以 `git archive` 匯出固定 commit，先跑 HSR 屬性與追溯檢查（`fusa/hsr_check.py`，12 條規則，本次 0 ERROR），再建 DCLS 與單核模擬器，執行 13 個指定故障案例。獨立的 probe（`fusa/probe/fusa_dcls_probe.sv`）只注入與記錄，判定依 `hsr.yaml` 的時間上限。
- **對照組**：注入同時關閉比較致能必須判 FAIL；不施加故障必須判 BLOCKED。本次 2/2 符合預期，證明判定會拒絕錯誤結果。另以 RTL 變異確認（拿掉 reset watchdog、latch 不保持、自測不還原）都會被對應案例判 FAIL。
- **證據**：commit `ff99d52ae5`，[`fusa/evidence.yaml`](fusa/evidence.yaml) 記錄雜湊；`make fusa-check` 重算雜湊並確認設計自證據 commit 後未變更（新版需重新發佈）。
- **規劃中**：P2 以全部 flop 的 SEU 與 stuck-at 分層抽樣計算 SPFM（目標 ≥ 90%）、P3 對安全機制注入計算 LFM（目標 ≥ 60%），分類與公式已在 `fusa/metrics.py`；共因故障分析與形式驗證列為後續。
- 本節為工程驗證證據；安全目標與 ASIL 為假設值，時間上限與 S/O/D 評分待安全審核，不構成 ISO 26262 認證或安全核准。


## 文件

| 文件 | 內容 |
|---|---|
| [`docs/README.md`](docs/README.md) | 報告圖表與關鍵流程波形截圖（GitHub 可直接瀏覽） |
| [`docs/design_report.html`](docs/design_report.html) | 設計與驗證彙整報告：架構、位址、里程碑、波形索引、FPGA 時序與資源 |
| [`docs/waveform.html`](docs/waveform.html) | 26 個完整流程的 RTL 波形（可縮放、逐 cycle 讀值）與自動檢查 |
| [`fusa/README.md`](fusa/README.md) | FuSa 工作產品、驗證案例、HSR 檢查規則、證據格式 |
| [`fpga/fpga_user_guide.html`](fpga/fpga_user_guide.html) | FPGA 建構、部署與除錯指南 |

> HTML 文件在 GitHub 上只顯示原始碼，請 clone 後以瀏覽器開啟。

<details><summary><b>目錄結構</b></summary>

```
magpie_m0_soc.core      FuseSoC SoC 頂層
rtl/                    rv32i、RVFI、DCLS、axil2axi4、m0_core.core、m0_top.core
ip/                     magpie_platform.core、bus/、common/、periph/
soc/rtl/                magpie_m0_top、m0_axi_mem、CLINT、PLIC、JTAG Debug Module
dv/
  perf/                 CoreMark、效能測試、DC 面積量測
  cpu/  ip/            展開檢查與來源雜湊清單
  soc/                 SoC testbench（含 DCLS 故障注入 tb_m0_dcls.svh）、xbar/bridge BFM、韌體 fw/boot.S、files.f、run_trial.py、run_dcls.py
fpga/                  板級頂層、Xilinx IP 互通設計、Vivado 建構、PYNQ 部署、wave/
fusa/                  DCLS FuSa：HSR、AoU、DFMEA、故障模型、probe、verify.py、hsr_check.py、metrics.py、evidence/
docs/                  README.md（圖文摘要）· design_report.html · waveform.html/json · img/ · 指南
```

</details>

## 授權

HDL 原始碼（`rtl/`、`ip/`、`soc/rtl/`、`fpga/`、`dv/` 的 `.v/.sv/.vh/.svh`）以 **Apache License 2.0** 授權（`SPDX-License-Identifier: Apache-2.0`），全文見 [`LICENSE`](LICENSE)。Copyright (c) 2026 WiSilicon.\n\n其餘檔案依各檔標頭；標示 `LicenseRef-WiSilicon-Proprietary` 者（部分腳本與工具檔）適用 [`docs/LICENSE.M1A`](docs/LICENSE.M1A)。
