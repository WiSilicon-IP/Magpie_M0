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

![Magpie_M0 SoC 頂層架構圖 — rv32i／rv32i_dcls → axil2axi4 ×2 → axi_xbar 2×5 → Boot ROM / SRAM / axi2apb（UART·TIMER·GPIO）/ CLINT / PLIC](docs/img/soc_toplevel.svg)

- **資料路徑**：CPU 的 I 埠（取指、唯讀）與 D 埠（load/store）都是 AXI-Lite，各經 `axil2axi4` 轉成 single-beat AXI4，成為 `axi_xbar` 的 M0／M1。
- **位址解碼**：xbar 依 `S_BASE/S_MASK` 分到 5 個 slave；`CONN=10'b11111_00101` 讓 I 埠只連 SRAM（S0）與 Boot ROM（S2），對周邊取指回 DECERR → instruction access fault。未映射位址由 xbar 內建 slave 回 DECERR。
- **記憶體**：Boot ROM 64 KiB（寫入回 SLVERR）；SRAM 64 KiB（FPGA 推成 BRAM，最後一字為 tohost）。
- **週邊**：`axi2apb` 把 S1 轉成 APB4，slot 0–2 為 UART／TIMER／GPIO，空 slot 回 DECERR；I²C 只在 `FPGA_I2C=1` 的互通設計接上。CLINT、PLIC 經 `axi4_to_reg` 轉成暫存器介面。
- **中斷**（橘色虛線）：MEIP ← PLIC（UART src1、GPIO src2）；MTIP ← APB TIMER ∨ CLINT mtip；MSIP ← CLINT msip。
- **時脈／重置**：單一時脈；`reset_n` 非同步拉低，經 2 級同步器同步釋放為 `rst_n`。
- **DCLS 埠**（藍色虛線框）：`dcls_err_o`、`dcls_st_ok_o`、`dcls_selftest_i`、`dcls_err_clr_i`；單核組態下輸出固定為 0。FPGA 頂層接到 GPIO bit 16–18，讓韌體觸發自測並讀回告警。

### CPU 微架構 — 多週期控制狀態機

![rv32i 控制狀態機：BOOT → FETCH_AR → FETCH_R → EXEC → MEM_RD / MEM_WR](docs/img/cpu_fsm.svg)

- **核心**：`rv32i`，RV32IMC_S（`ZICSR=1 M_EXT=1 C_EXT=1`），single-issue **單級、無管線的多週期 CPU**，一次只執行一條指令。
- **週期數**（零等待）：ALU／分支／CSR 3 cycles（FETCH_AR → FETCH_R → EXEC 即 retire）；load／store 5；MUL 的 EXEC 4、DIV／REM 34（波形實測 MUL 4、DIV 34）。
- **壓縮指令**：FETCH_R 展開 C 指令並處理跨字邊界的 32-bit 指令，`ir_q` 保存展開後的指令。
- **例外**：AXI 錯誤回應轉成 access fault（mcause 1/5/7，mtval＝位址），錯誤回應後 1 cycle 進入 mtvec。
- **除錯**：保留 DEBUG 狀態與 `halt_cause_o`；SoC 未接 Debug Module（輸入接 0）。

### DCLS 微架構 — 雙核 lockstep（`M0_DCLS`）

![rv32i_dcls：u_main 驅動 SoC 輸出；輸入延遲 2 cycle 送 u_shadow；main 輸出延遲 2 cycle 後與 shadow 輸出逐位元比對](docs/img/cpu_dcls.svg)

- **結構**：`rv32i_dcls` 內含兩顆相同的 `rv32i`。`u_main` 驅動所有 SoC 輸出；`u_shadow` 收到延遲 2 cycle 的同一組輸入（AXI 回應、IRQ、debug）與延後釋放的 reset，執行同一程式。
- **比對**：main 的 187 個輸出（I／D 埠位址與 valid/ready、寫資料、strobe、debug、halt）經 2 cycle 延遲線，與 shadow 輸出在 `dcls_cmp` 逐位元比對；不一致時下一 cycle `dcls_err_o` 拉高並 latch，直到 `dcls_err_clr_i` 或 reset。
- **自測**：`dcls_selftest_i` 上升沿把 shadow 側一個位元反相 1 cycle，走真實的比對與 latch 路徑；通過時 `dcls_err_o` 只出現 1-cycle 脈衝並由硬體還原，`dcls_st_ok_o` 置 1。
- **重置保護**：`dcls_rst` 以兩條獨立鏈產生 shadow reset 與比較致能並交叉檢查；任一條卡住都會告警，不會默默停止比對。
- **故障注入**（紅色虛線，`DCLS_FI`，預設不編入）：翻轉 shadow 下一次取指的 `i_rdata[1]`，用來在 FPGA 上證明告警路徑有效。
- **成本**：FPGA 上 LUT 4,834 → 8,290、FF 2,766 → 4,956、DSP 2 → 4，50 MHz WNS +0.409 ns；main 直接驅動匯流排，SoC 測試 cycle 數與單核相同。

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
| DCLS | 雙核 lockstep SoC：無故障基準、比較器自測、定向與隨機 SEU 故障注入、FPGA ROM 經 GPIO 觸發自測與注入 | ✅ 漏抓 **0**、誤報 **0**（700 次 SEU：偵測 388、遮蔽 238、潛伏 74） |
| DCLS bitstream | Vivado · `M0_DCLS` + `DCLS_FI` · 50 MHz | ✅ WNS +0.409 ns · WHS +0.047 ns |
| 🚩 實板 | PYNQ-Z2 實板 UART 輸出 `[magpie_m0] PASS`、LD4 綠燈 | ⏳ 未執行（bitstream 已備妥、板子可 SSH；但 M0 UART 在 PMOD JA，板上沒有 USB-UART 可讀，JTAG 在 WSL 不可見） |

### FPGA 實作（PYNQ-Z2 · 50 MHz）

| 設計 | Setup WNS | Hold WHS | Slice LUT | Register | BRAM Tile | DSP |
|---|---:|---:|---:|---:|---:|---:|
| 板上自測 `m0_pynq_z2` | +0.610 ns | +0.093 ns | 4834（9.09%） | 2766（2.60%） | 16（11.43%） | 2（0.91%） |
| DCLS `m0_pynq_z2_dcls` | +0.409 ns | +0.047 ns | 8290（15.58%） | 4956（4.66%） | 16（11.43%） | 4（1.82%） |
| Xilinx IP 互通 | +0.669 ns | +0.037 ns | 6173（11.60%） | 4045（3.80%） | 16（11.43%） | 2（0.91%） |

## 使用

工具：Verilator 5、RISC-V GCC、Python 3；FPGA 需 Vivado 2025.1。路徑可用 `PY`、`RISCV_BIN`、`VERILATOR_BIN`、`HOST_CXX_BIN`、`VIVADO` 覆寫。

```bash
# RTL：CPU/IP 展開檢查 + SoC 冷啟動整合
make cpu-link ip-link rom trial

# FPGA：板用 ROM 模擬 → bitstream
make fpga-trial fpga-bit
make fpga-reference-model fpga-reference      # Xilinx IP 互通設計

# DCLS：雙核 lockstep SoC 驗證與故障注入 → build/dcls/summary.json；DCLS bitstream
make dcls
make fpga-dcls-bit

# FuSa：DCLS 指定案例驗證與可追溯證據（fusa/README.md）
make fusa-verify
make fusa-check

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
  soc/                 SoC testbench（含 DCLS 故障注入 tb_m0_dcls.svh）、xbar/bridge BFM、韌體 fw/boot.S、files.f、run_trial.py、run_dcls.py
fpga/                  板級頂層、Xilinx IP 互通設計、Vivado 建構、PYNQ 部署、wave/
docs/                  README.md（圖文摘要）· design_report.html · waveform.html/json · img/ · 指南
```

## 驗證

- **SoC 整合（Verilator directed）**：UART TX/RX、PLIC 優先權與重觸發、SRAM 取指、AXI crossbar 競爭、AXI→APB 等待/背壓/錯誤、CPU 存取錯誤。
- **CPU 負載下 IRQ 延遲**（MEIP → claim，門檻 128）：35 / 57 / 39 / 43 cycles。
- **流程波形**：每個流程視窗 ≥ 48 cycles，附握手／trap 標記與回應碼、資料、延遲的自動檢查，見 [`docs/waveform.html`](docs/waveform.html)。
- **不在本次範圍**：SPI/I²C/CAN/WDT 的 CPU 整合、隨機化協定回歸、形式驗證、實板驗證、DCLS 的 SPFM/LFM 量化與共因故障分析。

### DCLS（雙核 lockstep）SoC 驗證與故障注入

`make dcls`：以 `M0_DCLS` 把 CPU 換成 `rv32i_dcls`（main + shadow，DELAY=2，逐位元比對 187 個輸出），跑同一套 SoC 測試並做故障注入。

| 步驟 | 結果 |
|---|---|
| 無故障基準 | PASS DCLS no-fault: dcls_err never asserted, main/shadow state equal=1 (cycles=3691)；cycles DCLS=3691、單核=3691 |
| 比較器自測 | DCLS self-test: 8/8 one-cycle alarm pulses, st_ok=1, SoC test unaffected (cycles=3691) |
| 定向故障 | 6/6 符合預期 |
| 隨機 SEU（種子 20261204） | 700 次 SEU：detected 388、masked 238、latent 74、silent 0、false_alarm 0、error 0；偵測延遲 min/median/max = 2 / 4 / 928 cycles |
| FPGA ROM（GPIO 觸發） | FPGA DCLS: GPIO-driven self-test (1-cycle alarm, st_ok=1) and shadow fetch fault injection detected 7 cycles after trigger; firmware unaffected；FPGA ROM: 50 MHz UART console, five RX loopbacks, LED and tohost (cycles=362613) |

- **判定**：偵測＝`dcls_err` 告警；遮蔽＝無告警、SoC 測試通過、main/shadow 狀態一致；潛伏＝無告警、測試通過，但 regfile/CSR 不一致（尚未傳到輸出）；**漏抓＝無告警但 SoC 功能失敗，必須為 0**。
- 偵測延遲 min / median / max：2 / 4.0 / 928 cycles。延遲線（main→比較器）的暫態故障在告警後以 `dcls_err_clr_i` 清除，SoC 測試照常完成。
- FPGA：韌體經 GPIO（out[16] 自測、[18] 故障注入；in[16] 告警、[17] 自測 OK）觸發比較器自測與 shadow 取指位元翻轉（`DCLS_FI`，預設不編入），讀回告警後回報 `DCLS self-test OK, fault injection detected`。

<details><summary>各暫存器注入結果</summary>

| 目標 | 暫存器 | 注入 | 偵測 | 遮蔽 | 潛伏 |
|---|---|---:|---:|---:|---:|
| main | pc_q | 25 | 22 | 3 | 0 |
| main | ir_q | 25 | 6 | 19 | 0 |
| main | state_q | 25 | 25 | 0 | 0 |
| main | maddr_q | 25 | 25 | 0 | 0 |
| main | mwdata_q | 25 | 25 | 0 | 0 |
| main | mwstrb_q | 25 | 25 | 0 | 0 |
| main | regfile | 25 | 7 | 8 | 10 |
| main | mtvec | 25 | 25 | 0 | 0 |
| main | mepc | 25 | 5 | 20 | 0 |
| main | mcause | 25 | 0 | 25 | 0 |
| main | mscratch | 25 | 0 | 0 | 25 |
| main | muldiv acc | 25 | 2 | 23 | 0 |
| shadow | pc_q | 25 | 23 | 2 | 0 |
| shadow | ir_q | 25 | 7 | 18 | 0 |
| shadow | state_q | 25 | 25 | 0 | 0 |
| shadow | maddr_q | 25 | 25 | 0 | 0 |
| shadow | mwdata_q | 25 | 25 | 0 | 0 |
| shadow | mwstrb_q | 25 | 25 | 0 | 0 |
| shadow | regfile | 25 | 5 | 7 | 13 |
| shadow | mtvec | 25 | 25 | 0 | 0 |
| shadow | mepc | 25 | 5 | 20 | 0 |
| shadow | mcause | 25 | 0 | 24 | 1 |
| shadow | mscratch | 25 | 0 | 0 | 25 |
| shadow | muldiv acc | 25 | 2 | 23 | 0 |
| dly_out | main→cmp | 50 | 50 | 0 | 0 |
| dly_in | →shadow | 50 | 4 | 46 | 0 |

</details>


## 授權

HDL 原始碼（`rtl/`、`fpga/`、`dv/` 的 `.v/.sv/.vh/.svh`）以 **Apache License 2.0** 授權（`SPDX-License-Identifier: Apache-2.0`），全文見 [`LICENSE`](LICENSE)。Copyright (c) 2026 WiSilicon.

其餘檔案依各檔標頭；標示 `LicenseRef-WiSilicon-Proprietary` 者（部分腳本與工具檔）適用 [`docs/LICENSE.M1A`](docs/LICENSE.M1A)。
