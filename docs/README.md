# Magpie_M0 — RISC-V SoC with Dual-Core Lockstep FuSa · 設計與驗證報告（docs/）

本資料夾彙整 Magpie_M0 的設計與驗證證據。下方擷取報告中的架構圖與關鍵流程波形並附解說；完整互動內容（可縮放波形、逐 cycle 讀值）請 clone 後以瀏覽器開啟 HTML 報告。

| 文件 | 內容 |
|---|---|
| [`design_report.html`](design_report.html) | 設計與驗證彙整報告：架構、位址、里程碑、波形索引、FPGA 時序與資源 |
| [`waveform.html`](waveform.html) | 26 個完整流程的真實 RTL 波形（Ctrl+滾輪縮放、框選放大、滑鼠讀值）與自動檢查 |
| [`waveform.json`](waveform.json) | 波形報告的機器可讀摘要（流程、cycle 範圍、檢查結果） |
| [`trial.html`](trial.html) | 工程試跑說明：重跑指令、RTL/DV 目錄 |
| [`../fpga/fpga_user_guide.html`](../fpga/fpga_user_guide.html) | FPGA 建構與 PYNQ-Z2 部署指南 |
| [`FPGA_WAVEFORM_VERIFICATION_GUIDE.html`](FPGA_WAVEFORM_VERIFICATION_GUIDE.html) | FPGA 波形驗證方法 |
| [`PHASE1_QUICK_START.md`](PHASE1_QUICK_START.md)、[`DEPLOYMENT_EXECUTION_PLAN.md`](DEPLOYMENT_EXECUTION_PLAN.md)、[`VERIFICATION_RESOURCES.md`](VERIFICATION_RESOURCES.md)、[`WAVEFORM_CAPTURE_LOG.md`](WAVEFORM_CAPTURE_LOG.md) | 實板部署計畫、驗證資源與波形擷取紀錄 |
| [`../LICENSE`](../LICENSE) | HDL 原始碼授權：Apache License 2.0 |
| [`LICENSE.M1A`](LICENSE.M1A) | 專有授權條款（適用標示 LicenseRef-WiSilicon-Proprietary 的非 HDL 檔） |

> GitHub 上 HTML 檔只顯示原始碼；本頁的圖片都是由這些報告產生的靜態版本。

## 1. 架構

### SoC 頂層

![SoC 頂層架構](img/soc_toplevel.svg)

CPU 的 I／D 兩個 AXI-Lite 埠經 `axil2axi4` 轉成 AXI4，進入 2 master × 5 slave 的 `axi_xbar`：I 埠只連 Boot ROM 與 SRAM；D 埠另可到 `axi2apb`（UART／TIMER／GPIO）與經 `axi4_to_reg` 的 CLINT、PLIC。未映射位址由 xbar 內建 slave 回 DECERR，APB 空 slot 也回 DECERR。

### CPU 結構

![CPU 結構](img/cpu_block.svg)

### CPU 控制狀態機

![CPU FSM](img/cpu_fsm.svg)

`rv32i` 是單級（無 pipeline）多週期 CPU：每條指令依序經 FETCH_AR → FETCH_R → EXEC，load/store 再進 MEM_RD / MEM_WR。下方波形中的 `cpu.state_q` 列即為此狀態機。

### DCLS 雙核 lockstep（`M0_DCLS`）

![DCLS 微架構](img/cpu_dcls.svg)

`u_main` 驅動 SoC 輸出；`u_shadow` 晚 2 cycle 執行同一程式；main 的 187 個輸出延遲 2 cycle 後與 shadow 輸出逐位元比對，不一致即 latch `dcls_err_o`。自測反相 1 bit 走真實錯誤路徑；紅色虛線 `DCLS_FI` 為驗證用故障注入（預設不編入）。

## 2. 驗證與實作結果


| # | 項目 | 結果 |
|---|---|---|
| RTL | CPU 與 7 個 APB IP 獨立展開檢查 | ✅ **9/9** |
| SoC | Verilator 冷啟動整合（ROM 開機、SRAM、UART TX/RX、GPIO、TIMER、CLINT、PLIC 優先權、IRQ 延遲、存取錯誤） | ✅ **5/5 步驟** · 3,694 cycles |
| 中斷／NMI | fast interrupt ×4、RNMI、RNMI 與同步例外同時發生（單核與 DCLS） | ✅ 單核與 DCLS 皆 PASS |
| JTAG 除錯 | Verilator remote_bitbang + OpenOCD：IDCODE、halt／resume、抽象暫存器讀寫、SBA 讀寫 ROM／SRAM／APB、reset | ✅ **21/21** |
| FPGA ROM | 板用 ROM 模擬（50 MHz、UART console、5 次 RX loopback、LED、tohost） | ✅ 113,943 cycles |
| 波形 | 26 個完整流程的 RTL 波形與自動檢查（AXI/APB 交易、例外、中斷、UART frame） | ✅ **26/26** |
| Bitstream | Vivado 2025.1 · xc7z020clg400-1 · 50 MHz | ✅ WNS +0.617 ns · WHS +0.058 ns |
| 互通 | Xilinx SmartConnect/APB4、AXI IIC、UARTLite ↔ M0（可攜式模型） | ✅ 模型通過 · ✅ XSim 原廠模型通過 |
| DCLS | 雙核 lockstep SoC：無故障基準、比較器自測、定向與隨機 SEU 故障注入、FPGA ROM 經 GPIO 觸發自測與注入 | ✅ 漏抓 **0**、誤報 **0**（700 次 SEU：偵測 382、遮蔽 243、潛伏 75） |
| DCLS bitstream | Vivado · `M0_DCLS` + `DCLS_FI` · 50 MHz | ✅ WNS +0.379 ns · WHS +0.041 ns |
| FuSa（DCLS） | ISO 26262 工作產品（HSR、AoU、DFMEA）、HSR 屬性與追溯檢查、指定故障案例與對照組、可追溯證據 | ✅ 已實作需求 **6/6** PASS · 對照組 2/2 · 證據 CURRENT |

<details><summary><b>FPGA 實作明細</b>（PYNQ-Z2 · 50 MHz，含 Xilinx IP 互通設計）</summary>

#### FPGA 實作（PYNQ-Z2 · 50 MHz）

| 設計 | Setup WNS | Hold WHS | Slice LUT | Register | BRAM Tile | DSP |
|---|---:|---:|---:|---:|---:|---:|
| 板上自測 `m0_pynq_z2` | +0.617 ns | +0.058 ns | 6470（12.16%） | 3431（3.22%） | 16（11.43%） | 2（0.91%） |
| DCLS `m0_pynq_z2_dcls` | +0.379 ns | +0.041 ns | 10457（19.66%） | 5958（5.60%） | 16（11.43%） | 4（1.82%） |
| Xilinx IP 互通 | +0.813 ns | +0.063 ns | 7744（14.56%） | 4719（4.44%） | 16（11.43%） | 2（0.91%） |
| PYNQ overlay `m0_pynq_z2_ps` | +0.251 ns | +0.030 ns | 7433（13.97%） | 4164（3.91%） | 16（11.43%） | 2（0.91%） |
| PYNQ overlay `m0_pynq_z2_ps_dcls` | +0.121 ns | +0.017 ns | 11383（21.40%） | 6681（6.28%） | 16（11.43%） | 4（1.82%） |

PYNQ overlay 版含 Zynq PS7、SmartConnect 與 `m0_pynq_ctrl`（50 MHz 由 PS FCLK0 提供），所以資源比 PL-only 版多。

</details>

- 驗證範圍：SoC 整合（UART TX/RX、PLIC 優先權與重觸發、SRAM 取指、AXI crossbar 競爭、AXI→APB 等待／背壓／錯誤、CPU 存取錯誤）；
  CPU 負載下 IRQ 延遲（MEIP → claim，門檻 128）35 / 57 / 39 / 43 cycles；每個波形流程 ≥ 48 cycles 並附自動檢查。
- 不在本次範圍：SPI/I²C/CAN/WDT 的 CPU 整合、隨機化協定回歸、形式驗證、DCLS 的 SPFM/LFM 量化（FuSa P2/P3）與共因故障分析。

#### DCLS（雙核 lockstep）SoC 驗證與故障注入

`make dcls`：以 `M0_DCLS` 把 CPU 換成 `rv32i_dcls`（main + shadow，DELAY=2，逐位元比對 187 個輸出），跑同一套 SoC 測試並做故障注入。

| 步驟 | 結果 |
|---|---|
| 無故障基準 | PASS DCLS no-fault: dcls_err never asserted, main/shadow state equal=1 (cycles=3694)；cycles DCLS=3694、單核=3694 |
| 比較器自測 | DCLS self-test: 8/8 one-cycle alarm pulses, st_ok=1, SoC test unaffected (cycles=3694) |
| 定向故障 | 6/6 符合預期 |
| 隨機 SEU（種子 20261204） | 700 次 SEU：detected 382、masked 243、latent 75、silent 0、false_alarm 0、error 0；偵測延遲 min/median/max = 2 / 4 / 931 cycles |
| FPGA ROM（GPIO 觸發） | FPGA DCLS: GPIO-driven self-test (1-cycle alarm, st_ok=1) and shadow fetch fault injection detected 7 cycles after trigger; firmware unaffected；FPGA ROM: 50 MHz UART console, five RX loopbacks, LED and tohost (cycles=362640) |

- **判定**：偵測＝`dcls_err` 告警；遮蔽＝無告警、SoC 測試通過、main/shadow 狀態一致；潛伏＝無告警、測試通過，但 regfile/CSR 不一致（尚未傳到輸出）；**漏抓＝無告警但 SoC 功能失敗，必須為 0**。
- 偵測延遲 min / median / max：2 / 4.0 / 931 cycles。延遲線（main→比較器）的暫態故障在告警後以 `dcls_err_clr_i` 清除，SoC 測試照常完成。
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


#### DCLS FuSa（ISO 26262 工作產品與可追溯證據）

`fusa/` 以 SEooC（脫離情境的安全元件）方式整理 DCLS 的功能安全工作產品，並以 Verilator 重現驗證。
假設的安全目標 **SG-M0-1（ASIL B）**：CPU 的隨機硬體故障若可能改變匯流排存取或執行結果，必須在影響傳出前以 `dcls_err_o` 通報。
M0 只產生告警，安全反應由整合者負責（使用前提 AOU-M0-1）。

<p align="center"><img src="img/fusa_flow.svg" width="820" alt="FuSa 驗證流程：工作產品 → hsr_check → 固定 commit 匯出 → probe 注入 → verify.py 判定 → verify.json → publish → fusa-check"></p>

| 工作產品 | 內容 |
|---|---|
| [`fusa/hsr.yaml`](../fusa/hsr.yaml) | 硬體安全需求 HSR-M0-DCLS-01…08：類型、ASIL、分配的 RTL 模組、驗證方法、判定用的時間上限 |
| [`fusa/aou.yaml`](../fusa/aou.yaml) | 使用前提 AOU-M0-1…6：告警處理、開機自測、共因故障、合成保留、`DCLS_FI` 不得量產 |
| [`fusa/dfmea.yaml`](../fusa/dfmea.yaml) | DFMEA-M0-DCLS-001…008：失效、原因、控制、對應需求與 AoU、驗收方式 |
| [`fusa/fault_model.yaml`](../fusa/fault_model.yaml) | 統計式故障注入的分區、故障種類（SEU、stuck-at）、ISO 26262-5 分類與指標公式 |
| [`fusa/evidence/`](../fusa/evidence) | 已發佈證據：`verify.json`（commit、工具版本、所有輸入與 log 的 sha256、逐案量測）與逐案 log |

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
- **證據**：commit `ff99d52ae5`，[`fusa/evidence.yaml`](../fusa/evidence.yaml) 記錄雜湊；`make fusa-check` 重算雜湊並確認設計自證據 commit 後未變更（目前 **CURRENT**）。
- **規劃中**：P2 以全部 flop 的 SEU 與 stuck-at 分層抽樣計算 SPFM（目標 ≥ 90%）、P3 對安全機制注入計算 LFM（目標 ≥ 60%），分類與公式已在 `fusa/metrics.py`；共因故障分析與形式驗證列為後續。
- 本節為工程驗證證據；安全目標與 ASIL 為假設值，時間上限與 S/O/D 評分待安全審核，不構成 ISO 26262 認證或安全核准。


## 3. 關鍵流程波形

以下波形直接取自 RTL 模擬的 VCD（Verilator，板用 ROM 韌體），每張圖為一個完整流程、至少 48 cycles。橘色虛線是自動標記的事件（握手、狀態轉換、trap），標題下一行是自動檢查的量測值。點圖片可看原尺寸；互動版本在 `waveform.html`（需本機瀏覽器開啟）。

### 3.1 重置釋放 → 第一次取指（BootROM）

**為什麼看這張**：開機：reset 同步釋放後的第一次取指，確認 BootROM 路由與 FSM 起跑。

**流程**：reset_n 拉高後經 2 級同步器成為 rst_n，CPU 從 S_BOOT 進入 S_FETCH_AR，I-port 對 0x00000000 發出 AR，經 xbar 路由到 S2 BootROM，R 通道回傳第一個指令字。

**自動檢查**（✅ PASS，cycle 0–47）：第一個取指位址 0x0

![重置釋放 → 第一次取指（BootROM）](img/wave_reset_boot.png)

### 3.2 M 擴展：DIV 指令（多 cycle 除法器）

**為什麼看這張**：M 擴展：多週期除法器佔用 EXEC 的時間，對應 CPI 估算。

**流程**：DIV 為迭代式除法，state 在 EXEC 停留多個 cycle，md_done 後 retire。對照 MUL 的延遲即可看出兩者差異。

**自動檢查**（✅ PASS，cycle 22802–22853）：EXEC → retire 33 cycles

![M 擴展：DIV 指令（多 cycle 除法器）](img/wave_div.png)

### 3.3 SRAM 讀取 lw ← 0x80000040

**為什麼看這張**：D 埠 AXI 讀取 SRAM：AR/R 握手與零等待延遲。

**流程**：S_MEM_RD：D-port AR 經 xbar 到 S0 SRAM，R 通道回資料後 CPU 寫回目的暫存器並 retire。

**自動檢查**（✅ PASS，cycle 210–257）：回應 OKAY；延遲 2 cycles（valid → 回應握手）

![SRAM 讀取 lw ← 0x80000040](img/wave_sram_lw.png)

### 3.4 APB 寫入 GPIO_OUT → 0x10002004（data=0x5a）

**為什麼看這張**：AXI → APB 橋：SETUP/ACCESS 兩相與 GPIO 輸出更新。

**流程**：AW/W → axi2apb → APB 寫入（pwrite=1）。寫入完成後 gpio_o 輸出立即更新，B 通道回 OKAY。

**自動檢查**（✅ PASS，cycle 838–885）：回應 OKAY；延遲 5 cycles（valid → 回應握手）；gpio_o 更新 0x5a

![APB 寫入 GPIO_OUT → 0x10002004（data=0x5a）](img/wave_apb_gpio_wr.png)

### 3.5 存取未映射位址 0x40000000 → DECERR → load access fault

**為什麼看這張**：錯誤路徑：未映射位址 → DECERR → load access fault。

**流程**：xbar 找不到對應 slave，由內建 decerr slave 回 rresp=DECERR，CPU 不寫回暫存器，改以 mcause=5 進入 trap。

**自動檢查**（✅ PASS，cycle 931–978）：觸發 → PC → trap 1 cycles；回應 DECERR；延遲 2 cycles（valid → 回應握手）

![存取未映射位址 0x40000000 → DECERR → load access fault](img/wave_decerr.png)

### 3.6 PLIC 外部中斷：GPIO → PLIC → meip → trap

**為什麼看這張**：中斷路徑：GPIO → PLIC → meip → trap。

**流程**：GPIO 中斷源經 PLIC：降低 threshold（寫 0x0c200000 = 0）後 GPIO（source 2）優先權高於 threshold，plic_meip 拉高，CPU 進入 external IRQ。

**自動檢查**（✅ PASS，cycle 1672–1774）：中斷 → trap 延遲 1 cycles

![PLIC 外部中斷：GPIO → PLIC → meip → trap](img/wave_plic_gpio.png)

### 3.7 UART TX 啟動細節：寫入 TXDATA = 0x4d ('M')

**為什麼看這張**：UART：寫入 TXDATA 到 start bit 的啟動延遲。

**流程**：APB 寫入 TXDATA → TX FIFO（txlvl +1）→ 發送器取出 → tx_line 拉低成為 start bit。此圖為前段細節，完整 frame 見下一張。

**自動檢查**（✅ PASS，cycle 884–967）：寫入 → start bit 57 cycles；回應 OKAY；延遲 5 cycles（valid → 回應握手）

![UART TX 啟動細節：寫入 TXDATA = 0x4d ('M')](img/wave_uart_tx_detail.png)

## 4. 全部流程索引（26/26 PASS）

| 類別 | 流程 | cycle | 自動檢查 | 結果 |
|---|---|---|---|---|
| 開機與 CPU | [重置釋放 → 第一次取指（BootROM）](waveform.html#reset_boot) | 0–47 | 第一個取指位址 0x0 | ✅ |
| 開機與 CPU | [M 擴展：MUL 指令執行（_start 自我檢查 6×7）](waveform.html#mul) | 21–68 | EXEC → retire 3 cycles | ✅ |
| 開機與 CPU | [M 擴展：DIV 指令（多 cycle 除法器）](waveform.html#div) | 22802–22853 | EXEC → retire 33 cycles | ✅ |
| 開機與 CPU | [從 SRAM 執行程式（jalr → 0x80000100）](waveform.html#sram_exec) | 192–239 | 回應 OKAY；延遲 2 cycles（valid → 回應握手） | ✅ |
| AXI 記憶體存取 | [SRAM 字組寫入 sw → 0x80000100](waveform.html#sram_sw) | 64–111 | 回應 OKAY；延遲 3 cycles（valid → 回應握手） | ✅ |
| AXI 記憶體存取 | [SRAM 讀取 lw ← 0x80000040](waveform.html#sram_lw) | 210–257 | 回應 OKAY；延遲 2 cycles（valid → 回應握手） | ✅ |
| AXI 記憶體存取 | [SRAM 位元組寫入 sb → 0x80000001（wstrb=0010）](waveform.html#sram_sb) | 787–834 | 回應 OKAY；wstrb 0010；延遲 3 cycles（valid → 回應握手） | ✅ |
| AXI 記憶體存取 | [tohost 寫入 0x8000fffc（data=1）](waveform.html#tohost) | 40304–40351 | 回應 OKAY；資料 0x1；延遲 3 cycles（valid → 回應握手） | ✅ |
| AXI → APB 橋接 | [APB 讀取 GPIO_IN ← 0x10002000（gpio_i = 0xa5）](waveform.html#apb_gpio_rd) | 811–858 | 回應 OKAY；資料 0xa5；延遲 4 cycles（valid → 回應握手） | ✅ |
| AXI → APB 橋接 | [APB 寫入 GPIO_OUT → 0x10002004（data=0x5a）](waveform.html#apb_gpio_wr) | 838–885 | 回應 OKAY；延遲 5 cycles（valid → 回應握手）；gpio_o 更新 0x5a | ✅ |
| AXI → APB 橋接 | [APB 寫入 UART BAUD（div=26）](waveform.html#apb_uart_baud) | 862–909 | 回應 OKAY；資料 0x1a；延遲 5 cycles（valid → 回應握手） | ✅ |
| AXI → APB 橋接 | [PASS 結果：LED 0x15a 輸出（board_result）](waveform.html#pass_led) | 35844–35891 | 回應 OKAY；延遲 5 cycles（valid → 回應握手）；LED 0x15a | ✅ |
| 錯誤回應與例外 | [存取未映射位址 0x40000000 → DECERR → load access fault](waveform.html#decerr) | 931–978 | 觸發 → PC → trap 1 cycles；回應 DECERR；延遲 2 cycles（valid → 回應握手） | ✅ |
| 錯誤回應與例外 | [APB 空洞 0x10003000 → DECERR](waveform.html#apb_hole) | 997–1044 | 觸發 → PC → trap 1 cycles；回應 DECERR；延遲 2 cycles（valid → 回應握手） | ✅ |
| 錯誤回應與例外 | [UART 未定義暫存器 0x10000020 → pslverr](waveform.html#uart_err) | 1066–1113 | 觸發 → PC → trap 1 cycles；回應 SLVERR；延遲 4 cycles（valid → 回應握手） | ✅ |
| 錯誤回應與例外 | [寫入 BootROM（唯讀）→ SLVERR → store access fault](waveform.html#rom_write) | 1134–1181 | 觸發 → PC → trap 1 cycles；回應 SLVERR；延遲 3 cycles（valid → 回應握手） | ✅ |
| 錯誤回應與例外 | [從 APB 取指 0x10000000 → instruction access fault](waveform.html#ifetch_fault) | 1200–1247 | 觸發 → PC → trap 1 cycles；回應 DECERR；延遲 2 cycles（valid → 回應握手） | ✅ |
| 中斷 | [APB Timer 中斷 → trap 進入](waveform.html#timer_irq) | 1291–1373 | 中斷 → trap 延遲 1 cycles | ✅ |
| 中斷 | [CLINT 軟體中斷 msip（sb 0x02000000）→ trap](waveform.html#clint_msip) | 1421–1468 | 中斷 → trap 延遲 1 cycles | ✅ |
| 中斷 | [CLINT mtime 讀取（0x0200bff8，連續兩次須遞增）](waveform.html#clint_mtime) | 1496–1543 | 回應 OKAY；延遲 3 cycles（valid → 回應握手） | ✅ |
| 中斷 | [CLINT mtimecmp 計時中斷 mtip → trap](waveform.html#clint_mtip) | 1529–1611 | 中斷 → trap 延遲 2 cycles | ✅ |
| 中斷 | [PLIC 外部中斷：GPIO → PLIC → meip → trap](waveform.html#plic_gpio) | 1672–1774 | 中斷 → trap 延遲 1 cycles | ✅ |
| UART | [UART TX 啟動細節：寫入 TXDATA = 0x4d ('M')](waveform.html#uart_tx_detail) | 884–967 | 寫入 → start bit 57 cycles；回應 OKAY；延遲 5 cycles（valid → 回應握手） | ✅ |
| UART | [UART TX 完整 frame（8N1，0x4d）](waveform.html#uart_tx_frame) | 852–5446 | 解碼結果 0x4d；延遲 5 cycles（valid → 回應握手） | ✅ |
| UART | [UART 內部 loopback：TX 0x96 → RX FIFO → 讀回 RXDATA](waveform.html#uart_loop) | 13956–18299 | TX 寫入 → RXDATA 讀回 4239 cycles；延遲 5 cycles（valid → 回應握手）；結束交易 資料 0x96 | ✅ |
| UART | [UART RXDATA 讀取細節（APB read 0x10000004）](waveform.html#uart_rxread) | 18228–18275 | 回應 OKAY；資料 0x96；延遲 4 cycles（valid → 回應握手） | ✅ |

## 5. 重新產生

```bash
make fpga-wave        # 模擬並擷取流程波形 → docs/waveform.html、waveform.json
make design-figs      # 由 waveform.html 擷取關鍵流程 PNG → docs/img/wave_*.png（需 firefox、Pillow）
make design-report    # 產生 design_report.html、本頁、根目錄 README.md 與 img/*.svg
```
