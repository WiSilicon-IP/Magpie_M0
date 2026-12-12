# M0 非管線化效能組態

SoC 每次只執行一條指令。完成目前指令時可以同拍送出下一筆取指，指令緩衝命中時可以直接更新指令暫存器。沒有分支預測，也不會在分支結果確定前推測執行。

## 三種組態

以具名參數選擇，例如 `magpie_m0_top #(.M0_CONFIG(2))`。單核與 DCLS 使用相同的設定。下表三組均為 `MUL_CYCLES=2`、`DIV_EARLY=0`、`ROM_FAST=1`，乘法 2 拍，除法與餘數固定 34 拍。

| 組態 | M0_CONFIG | FETCH_EARLY | LSU_EARLY | IBUF | 10 次迭代 cycles | CPI | CoreMark/MHz |
|---|---:|---:|---:|---|---:|---:|---:|
| Small | 1 | 1 | 0 | 關閉 | 7,241,765 | 2.660 | 1.381 |
| Balanced | 2 | 2 | 1 | 64 筆 | 4,779,745 | 1.756 | 2.092 |
| Performance | 3 | 2 | 1 | 128 筆 | 4,282,043 | 1.573 | 2.335 |

Verilator 的六次模擬均通過 CRC，單核和 DCLS 每組 cycle 數一致。每次執行 2,722,149 條退休指令。使用 2K CoreMark、GCC 16.1.0，程式位於零等待 Boot ROM，資料與堆疊位於 SRAM。未滿官方 10 秒規則。IBUF 僅緩衝 ROM 指令，程式移至 SRAM 時無法沿用表中增益。

保留 `M0_CONFIG=0` 作為原 SoC 相容設定。未指定組態時，`FPGA_TIMING=1` 選用 Small，其餘沿用相容設定。個別參數可覆寫組態。單獨使用 `rv32i` 或 `rv32i_dcls` 時按表指定各參數，開啟緩衝需設 `IBUF=1` 和 `IBUF_ENTRIES`。新增參數後，SoC 頂層建議使用具名參數。

## TSMC 28 nm 單核 DC 估算

Synopsys Design Compiler X-2025.06-SP3，`compile_ultra -no_autoungroup`，合成範圍為 RV32IMC `rv32i`，含 FF register file、CSR、除錯、非對齊存取、fast IRQ、RNMI 和各組態的 IBUF。只使用標準元件，IBUF 映射為暫存器及多工器。排除 DCLS、匯流排、ROM、SRAM 和周邊。使用 ZeroWireload、時脈不確定度 50 ps、輸入及輸出各預留週期的 30%、輸出負載 5 fF。未做 APR、CTS 或寄生參數擷取。

### LVT 最高頻率

慢角 SS 0.81 V 125 °C 分別以 1.50 和 1.00 ns 合成，快角 FF 0.99 V 0 °C 以 0.55 ns 合成。每份網表固定映射後，以 0.01 ns 二分搜尋最短 setup 合格週期。每一步同步調整 I/O 預算，檢查前一格 slack 為負。頻率為 1000 除以合格週期（ns）。快角代表樂觀條件，慢角也只涵蓋單一 PVT。

| 組態 | SS 週期 ns | SS MHz | SS 面積 µm² | FF 週期 ns | FF MHz | FF 面積 µm² |
|---|---:|---:|---:|---:|---:|---:|
| Small | 1.00 | 1,000.0 | 14,616 | 0.57 | 1,754.4 | 17,019 |
| Balanced | 1.13 | 885.0 | 28,877 | 0.73 | 1,369.9 | 28,560 |
| Performance | 1.18 | 847.5 | 42,116 | 0.73 | 1,369.9 | 41,002 |

慢角採兩次合成中較快的網表。較寬鬆的 1.50 ns 合成三組均達 666.7 MHz，面積依序為 12,246、24,595、36,307 µm²。表中慢角 Small 最差路徑為 PC 到取指位址，Balanced 與 Performance 均為指令暫存器到 `i_arvalid`。快角 Balanced 的最差路徑從 `d_rvalid` 到取指位址。這些路徑涉及核心邊界，系統整合時須另查記憶體與 crossbar 延遲。

以慢角週期和零等待模擬的 CoreMark/MHz 換算，Performance 的理想吞吐量約比 Balanced 高 6.9%，單核面積增加約 45.8%。建議一般 ROM 程式先評估 Balanced，面積或能量優先時選 Small，重視相同時脈下的吞吐量時選 Performance。

### SVT 最低運作功耗

固定 50 MHz，採 `-gate_clock` 分別合成 TT 0.90 V 25 °C 與 SS 0.81 V −40 °C。最低值限於本次兩個工作點、相同 CoreMark 工作負載，沒有搜尋最低可用電壓或待機功耗。不同電壓、溫度與製程角同時變化，差異不能單獨歸因於降壓。

| 組態 | 製程角 | 面積 µm² | 動態 µW | 漏電 µW | 總功耗 µW | nJ/迭代 | SAIF 直接標註網路 |
|---|---|---:|---:|---:|---:|---:|---:|
| Small | TT | 9,977 | 68.12 | 6.54 | 74.66 | 1,081 | 22.97% |
| Balanced | TT | 19,107 | 143.98 | 14.08 | 158.06 | 1,511 | 34.76% |
| Performance | TT | 27,831 | 220.77 | 21.41 | 242.18 | 2,074 | 40.38% |
| Small | SS | 9,936 | 50.96 | 0.41 | **51.37** | **744** | 23.09% |
| Balanced | SS | 19,077 | 107.78 | 0.80 | **108.58** | **1,038** | 34.82% |
| Performance | SS | 27,797 | 160.67 | 1.18 | **161.85** | **1,386** | 40.44% |

兩個角落的 337 個 CPU 連接埠皆有活動標註。Small、Balanced 和 Performance 的暫存器數分別為 1,723、5,499、9,147，時脈閘控覆蓋率分別為 98.78%、99.62%、99.77%。相同時脈下，Performance 較 Balanced 提高約 11.6% 吞吐量，低電壓角單次迭代耗能增加約 33.5%。以本次標準元件實作而言，Small 完成同樣工作所需的能量最低。

第一次合成依各組態的 149 個非時脈輸入位元注入靜態機率與切換率。最終功耗使用相同韌體另跑 Verilator RTL SAIF，以兩次 mcycle 讀取界定計時區間，對齊 20 ns 週期。DC 讀回各自的 mapped.ddc，透過 `read_saif -auto_map_names` 對應活動，其餘內部訊號由 DC 推算。RTL 活動無法反映實際佈線及閘級毛刺。單次能量（nJ）為總功耗（µW）乘每次迭代週期數再除以 50,000。LVT 頻率和 SVT 功耗來自不同網表，不可合併為同一工作點。

## 參數

| 參數 | CPU 獨立使用 | M0 SoC | 行為 |
|---|---:|---:|---|
| `FETCH_EARLY` | 0 | 2 | 0 關閉，1 提前送出循序與 JAL 取指，2 也處理條件分支。JALR、SYSTEM、例外、除錯與可能接受中斷的邊界仍走原路徑。 |
| `LSU_EARLY` | 0 | 1 | 在 EXEC 送出合法 load/store 的第一筆請求。AR、AW、W 分別記錄握手，停等時維持位址、資料和 byte enable。跨字第二筆在第一筆成功後送出。 |
| `MUL_CYCLES` | 4 | 2 | 支援 1、2、4 個 EXEC 週期，每拍分別處理 32、16、8 位乘數。 |
| `DIV_EARLY` | 0 | 1 | 除數為零、絕對值為 2 的冪或被除數絕對值較小時直接回傳。其他情形跳過被除數前導零。需要固定 34 拍時設 0。 |
| `ROM_FAST` | 0 | 1 | 僅限 0x00000000–0x0000FFFF 為不可修改 ROM 的系統。該區內執行 store 時保留剩餘半字。 |
| `IBUF` | 0 | 1 | 需要 C、ROM_FAST 和提前取指。預設 8 筆直接映射，以 PC[3:1] 索引，保存 tag、展開後指令及壓縮指令資訊。 |

`IBUF_ENTRIES` 支援 2 至 16,384 的二次方，索引為 PC[log₂(筆數):1]。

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

## PYNQ-Z2 先前實作檢查

Vivado 2025.1，xc7z020clg400-1，50 MHz，使用板用 ROM 和 `fpga/build.tcl` 的 PL 頂層與約束。分段合成、放置與繞線時直接指定與 `FPGA_TIMING=1` 等效的參數，DCLS 同時開啟 `DCLS_FI`。下表為繞線後結果。

| 板級組態 | Setup WNS | Hold WHS | LUT | FF | BRAM Tile | DSP |
|---|---:|---:|---:|---:|---:|---:|
| 單核 | +0.246 ns | +0.060 ns | 6,706 | 3,441 | 16 | 2 |
| DCLS | +0.288 ns | +0.065 ns | 10,827 | 5,962 | 16 | 4 |

板級組態的 CoreMark/MHz 比 baseline 提高 3.68%。以上時序只適用於此組態。全開版本在初次布局時出現負 slack，路徑包含除法提前完成、取指控制與 Boot ROM。後續已讓緩衝查詢地址獨立於退休訊號，最終全開版本尚未在 50 MHz 完成時序驗證。上述 FPGA 結果沿用先前版本，本次未重新上板。

## 重現

在 repo 根目錄執行。FuseSoC 2.4.7 已測試。直接使用 SoC 的 .core 前先執行 `make rom`，產生 `build/soc/generated/m0_boot_image.v`。原有 Verilator、Vivado 與 DC 流程仍讀取 `dv/soc/files.f`。

```sh
make fuse-lint
make cpu-opt-test trial soc-irq dcls
make perf-coremark
make perf-coremark PROFILE=small
make perf-coremark PROFILE=balanced
make perf-coremark PROFILE=performance
make perf-coremark PROFILE=baseline
make perf-coremark PROFILE=board
make perf-coremark PROFILE=no-ibuf
make perf-coremark PROFILE=mul1
```

`make perf-ppa-dc` 會依序執行三組 CoreMark、匯出 SAIF、合成、搜尋時序並產生 `build/ppa/summary.csv`。需要支援 SAIF 的 Verilator、DC 授權及外部 `../Magpie_M1A/tech` 製程設定。每次最多並行三個 DC 工作。單一工作可執行 `/usr/bin/python3.12 dv/perf/run_ppa.py lvt-tight --profile balanced`。各組報告位於 `build/ppa/<run>/<profile>/`，時序以搜尋後的 `summary.txt` 與 `timing.rpt` 為準，`qor.rpt` 保留原始合成目標。SVT 功耗採用 `saif_power.rpt`，對應率見 `annotation.rpt`。

`make fuse-lint` 依序驗證核心、DCLS 包裝、單核 SoC、DCLS SoC。可透過 `FUSESOC=/path/to/fusesoc` 指定工具。四個 VLNV 的版本皆為 1.0.0。

| FuseSoC 核心 | 來源 | 內容 |
|---|---|---|
| wisilicon:m0:core | [m0_core.core](../rtl/m0_core.core) | rv32i、功能單元與 RVFI 標頭 |
| wisilicon:m0:top | [m0_top.core](../rtl/m0_top.core) | rv32i_dcls、比較器、延遲線、重置與 AXI 橋 |
| wisilicon:m0:platform | [magpie_platform.core](../ip/magpie_platform.core) | 共用元件、匯流排、APB 周邊 |
| wisilicon:m0:soc | [magpie_m0_soc.core](../magpie_m0_soc.core) | SoC、記憶體、CLINT、PLIC、Debug Module 與 Boot ROM |

`make cpu-opt-test` 比對三個乘除法組態各 8,648 組向量，並測試 AXI 停等、AW/W 不同拍、跨字讀寫、ROM 迴圈命中與非法 store。另對 8、64、128 筆 IBUF 測試全索引、同索引替換、ROM 邊界與失效。正式 FuSa 證據需以新 commit 重建，工作區測試不覆寫已發佈的證據。
