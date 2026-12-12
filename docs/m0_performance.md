# M0 非管線化效能組態

SoC 每次只執行一條指令。完成目前指令時可以同拍送出下一筆取指，指令緩衝命中時可以直接更新指令暫存器。沒有分支預測，也不會在分支結果確定前推測執行。

## 參數

| 參數 | CPU 獨立使用 | M0 SoC | 行為 |
|---|---:|---:|---|
| `FETCH_EARLY` | 0 | 2 | 0 關閉，1 提前送出循序與 JAL 取指，2 也處理條件分支。JALR、SYSTEM、例外、除錯與可能接受中斷的邊界仍走原路徑。 |
| `LSU_EARLY` | 0 | 1 | 在 EXEC 送出合法 load/store 的第一筆請求。AR、AW、W 分別記錄握手，停等時維持位址、資料和 byte enable。跨字第二筆在第一筆成功後送出。 |
| `MUL_CYCLES` | 4 | 2 | 支援 1、2、4 個 EXEC 週期，每拍分別處理 32、16、8 位乘數。 |
| `DIV_EARLY` | 0 | 1 | 除數為零、絕對值為 2 的冪或被除數絕對值較小時直接回傳。其他情形跳過被除數前導零。需要固定 34 拍時設 0。 |
| `ROM_FAST` | 0 | 1 | 僅限 0x00000000–0x0000FFFF 為不可修改 ROM 的系統。該區內執行 store 時保留剩餘半字。 |
| `IBUF` | 0 | 1 | 需要 C、ROM_FAST 和提前取指。8 筆直接映射，以 PC[3:1] 索引，保存 tag、展開後指令及壓縮指令資訊。 |

PYNQ-Z2 包裝層設 `FPGA_TIMING=1`，將 `FETCH_EARLY` 設為 1，關閉 `LSU_EARLY`、`DIV_EARLY` 和 `IBUF` 以縮短組合路徑，仍使用兩拍乘法並保留 ROM 殘留半字。一般 SoC 預設 `FPGA_TIMING=0`。

單核與 DCLS 的兩顆 CPU 使用相同設定。若更換記憶體映射、開放除錯器改寫開機程式或 ROM 可切換內容，應關閉 `ROM_FAST`。緩衝只接收進入 EXEC 的 ROM 指令，排除 ROM 最後一個半字。reset、flush、進入 debug 和 fence 會清除有效位元。SRAM 仍由原有取指路徑處理。

## 效能對照

Verilator，GCC 16.1.0，RV32IMC，2K CoreMark 10 次迭代，相同韌體與 2,722,149 條退休指令。每組單核及 DCLS 的週期數與 CRC 一致。模擬未達官方 10 秒規定，結果供架構比較。

| profile | 變更 | cycles | CPI | CoreMark/MHz |
|---|---|---:|---:|---:|
| baseline | 原工作區 FETCH_EARLY=1，保留新版 AXI SRAM | 7,508,362 | 2.758 | 1.3318 |
| board | PYNQ-Z2 使用 FPGA_TIMING=1 | 7,241,765 | 2.660 | 1.3809 |
| no-ibuf | SoC 關閉 8 筆緩衝 | 6,012,217 | 2.209 | 1.6633 |
| soc | SoC 預設，單核與 DCLS 相同 | 5,725,215 | 2.103 | 1.7467 |
| mul1 | SoC 改用單拍乘法 | 5,631,255 | 2.069 | 1.7758 |

相同頻率下，預設組態較 baseline 減少 23.75% 週期，吞吐量增加 31.15%。單拍乘法僅再提高約 1.67%，預設保留兩拍以限制乘法器寬度。實際每秒吞吐量還取決於實作時脈。這份程式的計時區間沒有 DIV/REM，除法加速另由單元測試驗證。

## PYNQ-Z2 實作檢查

Vivado 2025.1，xc7z020clg400-1，50 MHz，使用板用 ROM 和 `fpga/build.tcl` 的 PL 頂層與約束。分段合成、放置與繞線時直接指定與 `FPGA_TIMING=1` 等效的參數，DCLS 同時開啟 `DCLS_FI`。下表為繞線後結果。

| 板級組態 | Setup WNS | Hold WHS | LUT | FF | BRAM Tile | DSP |
|---|---:|---:|---:|---:|---:|---:|
| 單核 | +0.246 ns | +0.060 ns | 6,706 | 3,441 | 16 | 2 |
| DCLS | +0.288 ns | +0.065 ns | 10,827 | 5,962 | 16 | 4 |

板級組態的 CoreMark/MHz 比 baseline 提高 3.68%。以上時序只適用於此組態。全開版本在初次布局時出現負 slack，路徑包含除法提前完成、取指控制與 Boot ROM。後續已讓緩衝查詢地址獨立於退休訊號，最終全開版本尚未在 50 MHz 完成時序驗證。本次未重新上板或量測 ASIC 面積。

## 重現

在 repo 根目錄執行。FuseSoC 2.4.7 已測試。直接使用 SoC 的 .core 前先執行 `make rom`，產生 `build/soc/generated/m0_boot_image.v`。原有 Verilator、Vivado 與 DC 流程仍讀取 `dv/soc/files.f`。

```sh
make fuse-lint
make cpu-opt-test trial soc-irq dcls
make perf-coremark
make perf-coremark PROFILE=baseline
make perf-coremark PROFILE=board
make perf-coremark PROFILE=no-ibuf
make perf-coremark PROFILE=mul1
```

`make fuse-lint` 依序驗證核心、DCLS 包裝、單核 SoC、DCLS SoC。可透過 `FUSESOC=/path/to/fusesoc` 指定工具。四個 VLNV 的版本皆為 1.0.0。

| FuseSoC 核心 | 來源 | 內容 |
|---|---|---|
| wisilicon:m0:core | [m0_core.core](../rtl/m0_core.core) | rv32i、功能單元與 RVFI 標頭 |
| wisilicon:m0:top | [m0_top.core](../rtl/m0_top.core) | rv32i_dcls、比較器、延遲線、重置與 AXI 橋 |
| wisilicon:m0:platform | [magpie_platform.core](../ip/magpie_platform.core) | 共用元件、匯流排、APB 周邊 |
| wisilicon:m0:soc | [magpie_m0_soc.core](../magpie_m0_soc.core) | SoC、記憶體、CLINT、PLIC、Debug Module 與 Boot ROM |

`make cpu-opt-test` 比對三個乘除法組態各 8,648 組向量，並測試 AXI 停等、AW/W 不同拍、跨字讀寫、ROM 迴圈命中與非法 store。正式 FuSa 證據需以新 commit 重建，工作區測試不覆寫已發佈的證據。
