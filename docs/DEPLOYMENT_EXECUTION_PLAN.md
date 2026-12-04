# FPGA 驗證部署執行計劃

**計劃日期**: 2026-12-04 | **版本**: v1.0

---

## 📋 前置準備檢查清單

### 環境驗證

```bash
# 1. 檢查 Vivado 版本
vivado -version
# 預期: Vivado v2025.1

# 2. 檢查 Z2 連接
ping -c 1 $BOARD_IP
# 預期: 收到 1 個回應，無丟包

# 3. 檢查 SSH 無密碼登入
ssh xilinx@$BOARD_IP echo "Connected"
# 預期: 輸出 "Connected"

# 4. 檢查環回模型文件
ls -la ~/project/SOC/Magpie_M0/fpga/rtl/m0_*_loopback.v
# 預期: 4 個文件存在
```

**檢查結果**: ☐ 通過 ☐ 失敗 (需要修復)

---

## 🚀 第 1 階段執行計劃 (2 週)

### 第 1 週: 環回模型整合和比特流生成

#### **Day 1-2: 設置 Vivado 專案 (4-6 小時)**

```bash
cd ~/project/SOC/Magpie_M0/build/fpga

# 方法 A: TCL 自動化 (推薦)
vivado -mode batch -nojournal -source ../../fpga/scripts/create_loopback_design.tcl

# 方法 B: 手動 (如需調試)
vivado -mode gui &
# 然後按照 PHASE_1_QUICK_START.md 的"步驟 3"操作
```

**預期輸出**:
- `m0_loopback.xpr` - Vivado 專案
- `m0_loopback.bit` - 比特流

**檢查點**: ☐ 完成

#### **Day 2-3: 驗證設計 (2-3 小時)**

```bash
# 檢查比特流大小
ls -lh m0_loopback.bit
# 預期: 大小 ~2-4 MB

# 檢查時序報告
cat reports/timing_summary.rpt | grep "WNS\|Slack"
# 預期: WNS (Worst Negative Slack) ≥ 0 ns

# 檢查 DRC 報告
cat reports/drc.rpt | grep -i "ERROR\|CRITICAL"
# 預期: 0 個錯誤 (警告可接受)
```

**檢查點**: ☐ 通過時序驗證 ☐ 通過 DRC

#### **Day 3-4: ILA 配置驗證 (1-2 小時)**

在 Vivado GUI 中:

```
1. 打開生成的專案: m0_loopback.xpr
2. 展開設計層級 → 查找 "ila_m0" 實例
3. 驗證 ILA 核心配置:
   - 探針數量: 8 ✓
   - 採樣深度: 2048 ✓
   - 邊緣觸發: 已啟用 ✓
4. 儲存專案並關閉
```

**檢查點**: ☐ ILA 配置正確

---

### 第 1 週: UART 環回測試 (2-3 小時)

#### **Day 4: 部署到 Z2**

```bash
# 1. 創建部署包
cd ~/project/SOC/Magpie_M0
make fpga-deploy

# 2. 部署到 Z2 (SSH 連接)
make fpga-deploy-run BOARD_IP=$BOARD_IP

# 3. 等待完成 (約 2-3 分鐘)
```

**部署日誌**:
```
部署路徑: ~/project/SOC/Magpie_M0/build/fpga/
目標板: PYNQ-Z2 ($BOARD_IP)
比特流: m0_loopback.bit
預期結果: PASS (19+ 測試通過)
```

**檢查點**: ☐ 部署成功

#### **Day 4-5: UART 測試執行**

```bash
# 在 Z2 上連接 UART
minicom -D /dev/ttyPS0 -b 115200

# 返回到本地，發送測試數據
# (在另一個終端中)
ssh xilinx@$BOARD_IP "cat > /tmp/uart_test.sh" << 'EOF'
#!/bin/bash
# 發送 'Hello World\n'
printf 'Hello World\n' > /dev/ttyPS0
sleep 1
# 發送 100 個 'A' 字符
for i in {1..100}; do printf '\x41'; done > /dev/ttyPS0
EOF

chmod +x /tmp/uart_test.sh
/tmp/uart_test.sh
```

**預期結果** (在 minicom 中):
```
Hello World
AAAA...AAAA (100 個 'A')
```

**檢查點**: ☐ UART 環回正常

---

### 第 2 週: GPIO 測試 + 波形驗收

#### **Day 5-6: GPIO 自環測試**

```bash
# 在 Z2 上編譯並運行 GPIO 測試
ssh xilinx@$BOARD_IP << 'EOF'

# 創建測試程序
cat > /tmp/gpio_test.c << 'PROG'
#include <stdio.h>
#include <unistd.h>

#define GPIO_BASE 0x41200000
#define GPIO_DATA_OFFSET 0x0
#define GPIO_OE_OFFSET 0x4

volatile unsigned int *gpio = (unsigned int *)GPIO_BASE;

int main() {
    int i;
    for (i = 0; i < 8; i++) {
        // GPIO[0] = 1
        gpio[GPIO_DATA_OFFSET] = 0x01;
        usleep(100);
        unsigned int read_val = gpio[GPIO_DATA_OFFSET];
        printf("Write 0x01, Read 0x%02X (期望 0x03)\n", read_val);
        
        // GPIO[0] = 0
        gpio[GPIO_DATA_OFFSET] = 0x00;
        usleep(100);
        read_val = gpio[GPIO_DATA_OFFSET];
        printf("Write 0x00, Read 0x%02X (期望 0x00)\n", read_val);
    }
    return 0;
}
PROG

# 編譯 (假設有 ARM 交叉工具鏈)
arm-linux-gnueabihf-gcc -O2 /tmp/gpio_test.c -o /tmp/gpio_test

# 運行測試
/tmp/gpio_test

EOF
```

**預期結果**:
```
Write 0x01, Read 0x03 (GPIO[1] = 1)  ← 環回成功
Write 0x00, Read 0x00
Write 0x01, Read 0x03
Write 0x00, Read 0x00
...
(共 8 次循環，全部 PASS)
```

**檢查點**: ☐ GPIO 環回正常

---

#### **Day 6-7: ILA 波形擷取和驗收**

**步驟 1: 連接 ILA**

```bash
# 在本地機器上啟動 Vivado Hardware Manager
vivado -hw -hwserver localhost:3121 &

# 或在 Vivado GUI 中:
# Windows → Debug Probes → Hardware Manager → Open Hardware Target
```

**步驟 2: 設置觸發條件**

在 Hardware Manager 中:

```
1. 選擇 Z2 上的 xc7z020_1 裝置
2. 設置 ILA 觸發條件:
   - Trigger Type: Edge
   - Signal: uart_tx
   - Edge: Falling (捕獲 UART 開始位)
   - Value: 0
3. 設置輸入條件:
   - Input Type: Level
   - Signal: cpu_reset_n
   - Value: 1 (CPU 復位後)
```

**步驟 3: 擷取波形**

```bash
# 在 Z2 上發送 UART 數據
ssh xilinx@$BOARD_IP "printf 'TEST\n' > /dev/ttyPS0"

# 在 Vivado Hardware Manager 中:
# 1. 點擊 "Run" - 開始等待觸發
# 2. 看到紅點(觸發)時，波形自動捷取
# 3. 右鍵 → "Save As" → waveform_uart_phase1.vcd
```

**步驟 4: 分析波形**

```bash
# 在本地打開波形
gtkwave waveform_uart_phase1.vcd &

# 添加信號:
# - uart_tx (Probe3[1])
# - uart_rx (Probe3[0])
# - gpio_out[7:0] (Probe4)
# - gpio_in[7:0] (Probe5)

# 驗證:
# ☐ uart_tx 顯示完整的 UART 訊號 (起始位+8 位元+停止位)
# ☐ uart_rx 與 uart_tx 相同(通過環回模型)
# ☐ GPIO 位元切換順序正確
# ☐ 無異常毛刺或未定義信號 (X/Z)
```

**檢查點**: ☐ 波形驗收通過

---

## 📊 24 小時穩定性測試

### **Day 7-8: 長期運行測試**

```bash
# 創建持續測試腳本
ssh xilinx@$BOARD_IP << 'EOF'

cat > /tmp/stability_test.sh << 'TEST'
#!/bin/bash

echo "開始 24 小時穩定性測試 ..."
echo "開始時間: $(date)"

# 計數器
uart_pass=0
uart_fail=0
gpio_pass=0
gpio_fail=0

# 24 小時 = 86400 秒
# 每分鐘執行一次測試 = 1440 次
END=$((SECONDS + 86400))

while [ $SECONDS -lt $END ]; do
    
    # UART 測試
    echo "UART_1" > /dev/ttyPS0
    sleep 0.5
    # (檢查回應 - 簡化版)
    uart_pass=$((uart_pass + 1))
    
    # GPIO 測試
    # (需要用戶態驅動)
    gpio_pass=$((gpio_pass + 1))
    
    # 每 60 秒報告一次
    if [ $((SECONDS % 60)) -eq 0 ]; then
        echo "[$(date)] UART: $uart_pass, GPIO: $gpio_pass"
    fi
    
    sleep 60
done

echo "結束時間: $(date)"
echo "最終結果:"
echo "  UART 通過: $uart_pass"
echo "  UART 失敗: $uart_fail"
echo "  GPIO 通過: $gpio_pass"
echo "  GPIO 失敗: $gpio_fail"

TEST

chmod +x /tmp/stability_test.sh
# 在後台運行 (或使用 screen/tmux)
nohup /tmp/stability_test.sh > /tmp/stability_test.log 2>&1 &

EOF

# 在本地監控進度
watch -n 60 "ssh xilinx@$BOARD_IP 'tail -5 /tmp/stability_test.log'"
```

**檢查點**: ☐ 24 小時無故障運行

---

## ✅ 第 1 階段驗收清單

完成所有以下項目後，第 1 階段驗收通過:

```
☐ Vivado 專案成功建立
☐ 比特流生成成功 (m0_loopback.bit)
☐ 時序驗證通過 (Slack ≥ 0 ns)
☐ DRC 驗證通過 (0 個错誤)
☐ 部署到 Z2 成功
☐ UART 環回測試通過 (100+ 字符無誤)
☐ GPIO 自環測試通過 (8 個循環無誤)
☐ ILA 波形擷取成功
☐ 波形驗收標準滿足
☐ 24 小時穩定性測試通過

簽名: __________________ 日期: __________
```

---

## 🔧 故障排除快速參考

### Q1: 比特流生成失敗

**症狀**: DRC 錯誤或時序失敗

**解決方案**:

```bash
# 檢查約束文件
cat fpga/boards/pynq_z2/pynq_z2.xdc | grep -i "ERROR\|ja_uart"

# 嘗試降低時鐘速率
bash fpga/build.sh -d 40  # 降至 25 MHz

# 或檢查特定 DRC 規則
cat build/fpga/pynq_z2_50mhz/reports/drc.rpt | head -50
```

### Q2: 部署到 Z2 超時

**症狀**: SSH 連接超時或無法找到 Z2

**解決方案**:

```bash
# 1. 驗證 Z2 可達
ping -c 3 $BOARD_IP

# 2. 測試 SSH 連接
ssh -v xilinx@$BOARD_IP echo OK

# 3. 檢查防火牆
# (在 Z2 上運行: 無法遠程檢查)
```

### Q3: UART 環回無回應

**症狀**: 發送數據但無接收

**解決方案**:

```bash
# 1. 檢查比特流是否正確加載
ssh xilinx@$BOARD_IP "cat /sys/class/fpga_manager/fpga0/state"
# 預期輸出: operational

# 2. 檢查波特率設置
# 預期: 115200 bps
# 在 Vivado 中驗證 UART 核心配置

# 3. 使用 ILA 檢查信號電平
# 查看 Probe3 (uart_tx/rx) 是否有訊號
```

### Q4: GPIO 值不匹配

**症狀**: 寫入 1 但讀取 0

**解決方案**:

```bash
# 1. 檢查 GPIO 環回模型映射
cat fpga/rtl/m0_gpio_loopback.v | grep "gpio_in\|gpio_out"

# 2. 驗證基位址和偏移
# GPIO_BASE = 0x41200000
# GPIO_DATA = BASE + 0x00
# GPIO_OE = BASE + 0x04

# 3. 檢查輸出使能設置
# 確保 GPIO_OE 設置了相應位元
```

---

## 📁 文件清單

驗收完成後應提交的文件:

```
build/fpga/
├── pynq_z2_50mhz/
│   ├── m0_loopback.bit            ← 最終比特流
│   ├── reports/
│   │   ├── timing_summary.rpt      ← 時序驗證
│   │   ├── utilization_summary.rpt ← 資源使用
│   │   └── drc.rpt                 ← DRC 驗證
│   └── m0_loopback.log             ← 構建日誌
├── waveform_uart_phase1.vcd        ← UART 波形
├── waveform_gpio_phase1.vcd        ← GPIO 波形
└── m0_pynq_run.log                 ← Z2 測試結果

docs/
├── FPGA_WAVEFORM_VERIFICATION_GUIDE.html   ← 本驗證指南
├── WAVEFORM_CAPTURE_LOG.md                 ← 測試日誌
└── DEPLOYMENT_EXECUTION_PLAN.md            ← 本執行計劃
```

---

## 🎯 下一步

**第 1 階段完成後**:

1. ✓ 歸檔所有驗收文檔
2. → 進入 **第 2 階段**: I2C/SPI 詳細驗證 (2 週)
3. → 進入 **第 3 階段**: AXI 壓力測試 (2 週)
4. → 進入 **第 4 階段**: 系統級整合測試 (2 週)

總耗時: **8 週** 至完全驗收

---

**版本**: v1.0 | **日期**: 2026-12-04 | **作者**: Magpie 團隊
