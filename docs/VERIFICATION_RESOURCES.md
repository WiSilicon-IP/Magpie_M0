# FPGA 波形驗證資源索引

**生成日期**: 2026-12-04 | **版本**: v1.0

此頁面為 M0 SOC FPGA 驗證框架的完整資源索引。所有文檔針對 **PYNQ-Z2 (Zynq-7000)** 上的第 1 階段驗證設計。

---

## 🎯 快速導航

### 👤 我是第一次接觸這個項目

**推薦閱讀順序**:

1. **[PHASE1_QUICK_START.md](PHASE1_QUICK_START.md)** (7 分鐘)
   - 5 步快速啟動指南
   - 包含完整的命令和預期結果
   - 最快了解 Phase 1 驗證流程

2. **[FPGA_WAVEFORM_VERIFICATION_GUIDE.html](FPGA_WAVEFORM_VERIFICATION_GUIDE.html)** (20 分鐘)
   - 交互式 HTML 文檔
   - 詳細的波形圖和監控點
   - 覆蓋所有 IP 模組 (UART/GPIO/I2C/SPI/AXI)

---

### 🛠️ 我需要執行驗證

**執行路徑**:

1. **[DEPLOYMENT_EXECUTION_PLAN.md](DEPLOYMENT_EXECUTION_PLAN.md)** (詳細計劃書)
   - 完整的 2 週執行時間表
   - Day-by-Day 任務分解
   - 包含故障排除指南

2. **[WAVEFORM_CAPTURE_LOG.md](WAVEFORM_CAPTURE_LOG.md)** (測試記錄表)
   - 逐項驗收清單
   - 標準化數據記錄表
   - CPU/UART/GPIO/I2C/SPI/AXI 測試日誌

3. **命令行工具**:
   ```bash
   # 生成比特流 (1-2 小時)
   cd ~/project/SOC/Magpie_M0/build/fpga
   vivado -mode batch -nojournal -source ../../fpga/scripts/create_loopback_design.tcl
   
   # 部署到 Z2 (5-10 分鐘)
   cd ~/project/SOC/Magpie_M0
   make fpga-deploy-run BOARD_IP=$BOARD_IP
   ```

---

### 📊 我需要分析波形

**波形分析工作流**:

1. 在 **FPGA_WAVEFORM_VERIFICATION_GUIDE.html** 中查看預期波形圖
2. 使用 Hardware Manager (Vivado) 擷取實際波形
3. 在 GTKWave 中打開並對比波形
4. 在 **WAVEFORM_CAPTURE_LOG.md** 中記錄結果

**關鍵波形位置**:

- **CPU 時鐘**: 50 MHz ± 1% (20 ns 周期)
- **UART TX**: 115200 bps (每位元 ~8.68 µs)
- **GPIO 環回延遲**: < 100 ns
- **I2C START/STOP**: SDA 在 SCL=1 時轉換
- **SPI MSB 優先**: 位元 7-0 順序
- **AXI 握手**: VALID 和 READY 同步上升

---

## 📚 完整文檔清單

### 1. 快速參考

| 文檔 | 大小 | 用途 | 時間 |
|------|------|------|------|
| [PHASE1_QUICK_START.md](PHASE1_QUICK_START.md) | 7 KB | 5 步快速啟動 | 5 分鐘 |
| [VERIFICATION_RESOURCES.md](VERIFICATION_RESOURCES.md) | 本文 | 資源索引 | 5 分鐘 |

### 2. 詳細指南

| 文檔 | 大小 | 覆蓋範圍 | 目標用戶 |
|------|------|---------|---------|
| [FPGA_WAVEFORM_VERIFICATION_GUIDE.html](FPGA_WAVEFORM_VERIFICATION_GUIDE.html) | 33 KB | 9 個章節：概述、CPU、UART、GPIO、I2C、SPI、AXI、波形擷取程序、驗收標準 | 驗證工程師、設計驗證 |
| [DEPLOYMENT_EXECUTION_PLAN.md](DEPLOYMENT_EXECUTION_PLAN.md) | 10 KB | 2 週執行計劃、Day-by-Day 任務、故障排除、24h 穩定性測試 | 項目經理、測試主管 |

### 3. 工作文檔

| 文檔 | 大小 | 用途 | 更新頻率 |
|------|------|------|---------|
| [WAVEFORM_CAPTURE_LOG.md](WAVEFORM_CAPTURE_LOG.md) | 11 KB | 標準化測試日誌、驗收清單、異常記錄 | 每次測試更新 |

---

## 🏗️ 文檔結構

### FPGA_WAVEFORM_VERIFICATION_GUIDE.html (HTML 交互式)

章節:
```
1. 概述 → ILA 配置、探針分配
2. CPU 狀態監控 → 時鐘、復位、PC、AXI 活動
3. UART 驗證 → 波特率、位元寬度、環回測試
4. GPIO 驗證 → 環回映射、切換延遲、多位元測試
5. I2C 驗證 → START/STOP、ACK、時鐘速率
6. SPI 驗證 → CS 包圍、位元採樣、環回驗證
7. AXI 匯流排驗證 → 寫入握手、讀取握手、協議檢查
8. 波形擷取程序 → ILA 連接、觸發設置、GTKWave 分析
9. 驗收標準 → 第 1-4 階段檢查清單、失敗標準
```

**特點**:
- ✓ 專業的 HTML 佈局，支援側邊導航
- ✓ 大量波形圖 (經過尺寸優化)
- ✓ 顏色編碼的驗收標準
- ✓ 可複製的波形數據

---

### DEPLOYMENT_EXECUTION_PLAN.md (Markdown 計劃)

時間表:
```
第 1 週:
  Day 1-2: 設置 Vivado 專案 (4-6 小時)
  Day 2-3: 驗證設計 (時序/DRC) (2-3 小時)
  Day 3-4: ILA 配置驗證 (1-2 小時)
  Day 4-5: UART 測試執行 (2-3 小時)

第 2 週:
  Day 5-6: GPIO 自環測試 (2-3 小時)
  Day 6-7: ILA 波形擷取和驗收 (2-3 小時)
  Day 7-8: 24 小時穩定性測試 (後台運行)
```

**特點**:
- ✓ Day-by-Day 分解
- ✓ 具體命令和代碼示例
- ✓ 預期輸出和檢查點
- ✓ 故障排除快速參考

---

### WAVEFORM_CAPTURE_LOG.md (Markdown 表格)

內容:
```
1. 環境檢查清單
2. CPU 狀態監控 (3 個小節)
3. UART 環回驗證 (4 個測試)
4. GPIO 自環驗證 (3 個測試)
5. I2C 驗證 (後續)
6. SPI 驗證 (後續)
7. AXI 匯流排驗證
8. 錯誤和異常記錄
9. 最終驗收簽名
```

**特點**:
- ✓ 標準化測試表格
- ✓ 預期值與實測值對比
- ✓ 異常記錄和分析
- ✓ 測試人員簽名

---

## 🎓 學習路徑

### 路徑 A: 快速驗證 (1 天) ⚡

```
1. 閱讀 PHASE1_QUICK_START.md (5 分鐘)
   ↓
2. 執行 5 個步驟 (2-3 小時 + 後台運行)
   ↓
3. 查看 WAVEFORM_CAPTURE_LOG.md 記錄數據
   ↓
4. 完成 ✓
```

**適合**: 急於了解驗證流程的工程師

---

### 路徑 B: 完整學習 (2 天) 📚

```
1. 閱讀 FPGA_WAVEFORM_VERIFICATION_GUIDE.html (20 分鐘)
   ↓
2. 學習 DEPLOYMENT_EXECUTION_PLAN.md (30 分鐘)
   ↓
3. 執行 PHASE1_QUICK_START.md (2-3 小時)
   ↓
4. 分析 WAVEFORM_CAPTURE_LOG.md 結果 (1 小時)
   ↓
5. 通過完整驗收 ✓
```

**適合**: 需要深入理解驗證方法的設計驗證工程師

---

### 路徑 C: 管理和監控 (週期性) 📊

```
1. Day 1: 閱讀 DEPLOYMENT_EXECUTION_PLAN.md 的時間表
   ↓
2. 每日: 查看當天的具體任務
   ↓
3. 每週: 更新 WAVEFORM_CAPTURE_LOG.md 中的進度
   ↓
4. 週期: 檢查驗收清單進度
```

**適合**: 項目經理、測試主管

---

## 🔗 相關資源

### 在 `~/project/SOC/Magpie_M0/` 中:

```
fpga/
├── boards/pynq_z2/
│   ├── board.tcl              ← PYNQ-Z2 配置
│   ├── pynq_z2_top.v          ← 頂層 RTL
│   └── pynq_z2.xdc            ← 引腳約束
├── rtl/
│   ├── m0_uart_loopback.v     ← UART 環回模型
│   ├── m0_gpio_loopback.v     ← GPIO 環回模型
│   ├── m0_i2c_loopback.v      ← I2C 環回模型
│   └── m0_spi_loopback.v      ← SPI 環回模型
└── scripts/
    ├── create_loopback_design.tcl
    ├── add_ila_probes.tcl
    └── add_loopback_models.tcl

.claude/
├── PHASE_1_QUICK_START.md     ← 舊版快速啟動 (參考)
└── FPGA_IP_VERIFICATION_STRATEGY.md ← 策略文檔
```

---

## 📋 驗收清單

在開始驗證前確保所有項目都已準備:

```
☐ Vivado 2025.1 已安裝
☐ PYNQ-Z2 連接到網路 ($BOARD_IP)
☐ SSH 無密碼登入已配置
☐ 環回模型文件存在 (4 個 Verilog 文件)
☐ TCL 腳本存在 (3 個文件)
☐ 本驗證文檔集已審核

✓ 準備完成，可以開始執行！
```

---

## ✉️ 文檔使用提示

### 打開 HTML 文檔

```bash
# 在瀏覽器中打開
firefox ~/project/SOC/Magpie_M0/docs/FPGA_WAVEFORM_VERIFICATION_GUIDE.html

# 或從 VS Code 中打開
code ~/project/SOC/Magpie_M0/docs/
```

### 編輯 Markdown 文檔

```bash
# 推薦使用 VS Code
code ~/project/SOC/Magpie_M0/docs/WAVEFORM_CAPTURE_LOG.md

# 或使用 vim
vim ~/project/SOC/Magpie_M0/docs/DEPLOYMENT_EXECUTION_PLAN.md
```

### 保存測試結果

```bash
# 在 WAVEFORM_CAPTURE_LOG.md 中記錄所有測試數據
# 確保日期和簽名已填寫
# 保存為版本控制
git add docs/WAVEFORM_CAPTURE_LOG.md
git commit -m "docs: Phase 1 test results - 2026-12-04"
```

---

## 🚀 下一步

### 完成第 1 階段後

1. ✓ 歸檔所有驗收文檔
2. → 準備 **第 2 階段**: I2C/SPI 詳細驗證
   - 新增文檔: `PHASE2_I2C_SPI_VERIFICATION.md`
   - 擴展的波形圖和協議檢查
   - 時間: 第 3-4 週

3. → 準備 **第 3 階段**: AXI 壓力測試
   - 新增文檔: `PHASE3_AXI_STRESS_TEST.md`
   - 並發訪問場景
   - 時間: 第 5-6 週

4. → 準備 **第 4 階段**: 系統級整合
   - 新增文檔: `PHASE4_SYSTEM_INTEGRATION.md`
   - 完整功能驗證
   - 時間: 第 7-8 週

---

## 📞 支持和反饋

如有問題或建議:

1. 查閱 FPGA_WAVEFORM_VERIFICATION_GUIDE.html 的**故障排除**章節
2. 參考 DEPLOYMENT_EXECUTION_PLAN.md 的**常見問題快速參考**
3. 檢查 WAVEFORM_CAPTURE_LOG.md 的**異常記錄**部分

---

## 📄 文檔版本歷史

| 版本 | 日期 | 內容 |
|------|------|------|
| v1.0 | 2026-12-04 | 初始版本：4 份核心文檔 |
| (待更新) | | |

---

**最後更新**: 2026-12-04 | **維護者**: Magpie Team | **狀態**: ✅ 準備就緒

---

## 🎯 核心指標

| 指標 | 目標 | 實現 |
|------|------|------|
| 比特流生成 | 成功 | ☐ |
| 時序驗證 | Slack ≥ 0 ns | ☐ |
| DRC 檢查 | 0 錯誤 | ☐ |
| UART 環回 | 100+ 字符無誤 | ☐ |
| GPIO 環回 | 8 個循環無誤 | ☐ |
| ILA 波形 | 清晰可讀 | ☐ |
| 穩定性測試 | 24 小時無故障 | ☐ |

**完成狀態**: 準備執行 (所有文檔已準備完成)
