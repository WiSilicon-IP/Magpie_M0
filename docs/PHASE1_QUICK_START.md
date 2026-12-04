# 第 1 階段快速啟動 - FPGA 波形驗證

**目標**: 在 2 週內驗證 M0 SOC 在 PYNQ-Z2 上的基本功能 (UART/GPIO 環回)

**工作文檔**:
- 完整指南: [FPGA_WAVEFORM_VERIFICATION_GUIDE.html](FPGA_WAVEFORM_VERIFICATION_GUIDE.html)
- 執行計劃: [DEPLOYMENT_EXECUTION_PLAN.md](DEPLOYMENT_EXECUTION_PLAN.md)
- 測試日誌: [WAVEFORM_CAPTURE_LOG.md](WAVEFORM_CAPTURE_LOG.md)

---

## 🎯 核心任務 (5 步)

### **Step 1: 生成比特流** (1-2 小時)

在 WSL 終端中執行:

```bash
cd ~/project/SOC/Magpie_M0/build/fpga

# 使用 TCL 自動化腳本 (推薦快速)
vivado -mode batch -nojournal -source ../../fpga/scripts/create_loopback_design.tcl

# 或使用 Makefile (更簡單)
cd ../..
make fpga-bit
```

**驗證成功**:
```bash
# 檢查比特流
ls -lh build/fpga/pynq_z2_50mhz/m0_loopback.bit
# 預期: 大小 ~2-4 MB

# 檢查時序
cat build/fpga/pynq_z2_50mhz/reports/timing_summary.rpt | grep "WNS"
# 預期: WNS ≥ 0 ns (通過)
```

✅ **檢查點**: 比特流生成成功

---

### **Step 2: 部署到 Z2** (5-10 分鐘)

```bash
# 部署 (SSH 自動化)
cd ~/project/SOC/Magpie_M0
make fpga-deploy-run BOARD_IP=$BOARD_IP

# 等待完成 (約 2-3 分鐘)
# 查看結果
cat build/fpga/m0_pynq_run.log | tail -20
```

**預期輸出**:
```
Test Summary:
  PASSED: 19/19
  FAILED: 0/19
```

✅ **檢查點**: Z2 收到比特流並運行測試

---

### **Step 3: 連接 UART 並測試** (5-10 分鐘)

**終端 1** (監控 UART):
```bash
# 連接到 Z2 的 UART
minicom -D /dev/ttyPS0 -b 115200
# 此後 minicom 將顯示所有 UART 輸出
```

**終端 2** (發送測試數據):
```bash
# 發送 'Hello World'
ssh xilinx@$BOARD_IP "printf 'Hello World\n' > /dev/ttyPS0"

# 發送 100 個 'A' 字符 (測試大量數據)
ssh xilinx@$BOARD_IP "for i in {1..100}; do printf '\x41'; done > /dev/ttyPS0"
```

**預期結果** (在 minicom 中):
```
Hello World
AAAA...AAAA (100 個 'A')
```

✅ **檢查點**: UART 環回正常

---

### **Step 4: 連接 ILA 並擷取波形** (10-15 分鐘)

**步驟 4a: 連接到 Hardware Manager**

```bash
# 在本地機器 (WSL) 啟動 Vivado Hardware Manager
vivado -hw -hwserver localhost:3121 &

# 或在已打開的 Vivado 中:
# Window → Debug Probes → Hardware Manager → Open Hardware Target
```

**步驟 4b: 在 Hardware Manager 中設置觸發**

```
1. 看到 xc7z020_1 裝置
2. 展開 ila_m0 → Trigger Setup
3. 設置觸發條件:
   - Signal: uart_tx (從 Probe3[1] 或直接搜索)
   - Condition: Edge (下降邊緣)
   - Value: 0 (下降到低)
4. 點擊 "Run" - 開始等待
```

**步驟 4c: 擷取波形**

```bash
# 在另一個終端發送數據 (觸發 ILA)
ssh xilinx@$BOARD_IP "printf 'TEST\n' > /dev/ttyPS0"

# 此時 Hardware Manager 應自動捕獲波形 (紅色觸發指示)
# 在 Hardware Manager 中:
# 右鍵 → "Save Waveform..." → 保存為 waveform_uart_phase1.vcd
```

**步驟 4d: 分析波形**

```bash
# 在本地打開波形
gtkwave waveform_uart_phase1.vcd &
```

**在 GTKWave 中驗證**:

- 點擊左側的信號樹 → 展開 "Top Module"
- 添加以下信號:
  - `uart_tx` (應看到完整的起始位+8 位元+停止位)
  - `uart_rx` (應與 uart_tx 相同)
  - `gpio_out[7:0]` (應看到 GPIO 切換)
  - `gpio_in[7:0]` (應與 gpio_out 相同)
- 驗證:
  - ☐ 波形無毛刺
  - ☐ 無未定義信號 (X/Z)
  - ☐ 時序符合預期

✅ **檢查點**: 波形驗收通過

---

### **Step 5: 24 小時穩定性測試** (後台運行)

```bash
# 在 Z2 上啟動長期測試
ssh xilinx@$BOARD_IP << 'EOF'

# 創建並運行測試腳本
(
  for ((i=1; i<=1440; i++)); do  # 1440 分鐘 = 24 小時
    # UART 環回測試
    printf "UART_TEST_%d\n" $i > /dev/ttyPS0
    sleep 1
    
    # 每小時報告一次
    if [ $((i % 60)) -eq 0 ]; then
      echo "[$(date)] Running test #$i (已運行 $((i/60)) 小時)"
    fi
    
    sleep 59
  done
  echo "[$(date)] 24 小時測試完成"
) >> /tmp/stability_test.log 2>&1 &

EOF
```

在本地監控進度:

```bash
# 每 5 分鐘檢查一次進度
watch -n 300 "ssh xilinx@$BOARD_IP 'tail -3 /tmp/stability_test.log'"
```

✅ **檢查點**: 24 小時無故障運行

---

## 📊 驗收清單

完成上述 5 個步驟後，檢查所有項目是否 ✓ 通過:

```
☐ Step 1: 比特流生成成功 (時序通過, DRC 無错誤)
☐ Step 2: 部署到 Z2 成功 (收到比特流)
☐ Step 3: UART 環回: 100+ 字符無誤
☐ Step 4: GPIO 自環 + ILA 波形確認
☐ Step 5: 24 小時穩定性測試通過

簽名: ________________________  日期: __________
```

---

## 🆘 快速問題排查

| 問題 | 症狀 | 解決方案 |
|------|------|---------|
| **DRC 錯誤** | `ERROR: Unspecified I/O Standard` | 檢查 `fpga/boards/pynq_z2/pynq_z2.xdc` 中所有引腳是否有 IOSTANDARD |
| **時序失敗** | `ERROR: Slack < 0 ns` | 降低時鐘: `bash fpga/build.sh -d 40` (25 MHz) |
| **部署超時** | SSH 連接失敗 | 測試連接: `ping $BOARD_IP` 和 `ssh xilinx@$BOARD_IP echo OK` |
| **UART 無回應** | 發送但無接收 | 確認波特率 115200，使用 ILA 檢查信號電平 |
| **GPIO 值不匹配** | 寫 1 讀 0 | 檢查環回模型映射 (fpga/rtl/m0_gpio_loopback.v) 和 GPIO_OE 設置 |
| **ILA 無波形** | Hardware Manager 無觸發 | 驗證信號名稱正確，嘗試改變觸發條件 (level instead of edge) |

---

## 📁 文件位置

所有驗證文檔已放在 `~/project/SOC/Magpie_M0/docs/`:

```
docs/
├── FPGA_WAVEFORM_VERIFICATION_GUIDE.html   ← 完整驗證指南 (8 章節)
├── DEPLOYMENT_EXECUTION_PLAN.md            ← 2 週執行計劃 (詳細步驟)
├── WAVEFORM_CAPTURE_LOG.md                 ← 測試日誌表格 (記錄數據)
└── PHASE1_QUICK_START.md                   ← 本文 (5 步快速啟動)
```

---

## ⏱️ 預期時間表

| 步驟 | 任務 | 預計時間 | 實際時間 |
|------|------|---------|---------|
| 1 | 生成比特流 | 1-2 小時 | ________ |
| 2 | 部署到 Z2 | 5-10 分鐘 | ________ |
| 3 | UART 測試 | 5-10 分鐘 | ________ |
| 4 | ILA 波形擷取 | 10-15 分鐘 | ________ |
| 5 | 24h 穩定測試 | 後台運行 (1 天) | ________ |
| **總計** | | **~2 天密集工作 + 1 天後台運行** | ________ |

---

## 🎓 下一步

**第 1 階段通過後**:

✅ 進行 **第 2 階段**: I2C/SPI 詳細驗證
- 時間: 第 3-4 週
- 內容: 通信協議詳細測試、時序驗證
- 文檔: `PHASE2_I2C_SPI_VERIFICATION.md` (待創建)

✅ 進行 **第 3 階段**: AXI 壓力測試
- 時間: 第 5-6 週
- 內容: 併發訪問、時序分析、吞吐量測試

✅ 進行 **第 4 階段**: 系統級整合測試
- 時間: 第 7-8 週
- 內容: 完整系統功能驗證、溫度監控、功耗分析

---

## 🚀 立即開始

現在就執行第 1 步:

```bash
cd ~/project/SOC/Magpie_M0/build/fpga
vivado -mode batch -nojournal -source ../../fpga/scripts/create_loopback_design.tcl
```

預計 1-2 小時內看到比特流生成完成！

---

**Last Updated**: 2026-12-04 | **Version**: v1.0 | **Author**: Magpie Team
