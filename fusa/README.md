# Magpie_M0 FuSa（DCLS）

`fusa/` 收錄 Magpie_M0 雙核 lockstep（`M0_DCLS`）的功能安全工作產品與可重現的驗證流程。
資料格式沿用 Magpie_M1A 的 HSR／DFMEA／evidence 欄位；模擬器使用 Verilator，任何人都能重跑。

> 本目錄提供**工程驗證證據**。安全目標與 ASIL 為 SEooC 假設，S/O/D 評分、時間上限與 FTTI 尚待安全審核；
> 不構成 ISO 26262 認證或安全核准。

## 內容

| 檔案 | 內容 |
|---|---|
| `hsr.yaml` | 硬體安全需求 HSR-M0-DCLS-01…08（kind、ASIL、分配的 RTL 模組、驗證方法）、假設的安全目標、判定用的時間參數 `params` |
| `aou.yaml` | 使用前提 AOU-M0-1…6（告警由整合者處理、開機自測、共因故障、合成保留、`DCLS_FI` 不得量產） |
| `dfmea.yaml` | DFMEA-M0-DCLS-001…008：失效、原因、控制、對應 HSR、驗收方式、驗證案例 |
| `fault_model.yaml` | 統計式故障注入（P2 SPFM／P3 LFM）的分區、故障種類、抽樣與分類規則（規劃中） |
| `hsr_check.py` | HSR／DFMEA／AoU 屬性與追溯檢查 HC-01…12（ASIL 一致、模組存在、驗證方法、雙向追溯、門檻不低於 ISO） |
| `metrics.py` | ISO 26262-5 故障分類（S／SPF／RF／MPF_D／MPF_L）、SPFM／LFM／PMHF（第一階）、Clopper-Pearson 保守下限、ISO 門檻 |
| `tests/test_fusa.py` | `metrics.py` 手算案例與 `hsr_check.py` 各規則的變異測試 |
| `probe/fusa_dcls_probe.sv` | 驗證頂層 `fusa_dcls_top`：實例化 `tb_m0`，施加一個指定故障並輸出 `FUSA_*` 觀察行 |
| `verify.py` | runner：匯出固定 commit、建 ROM 與模擬器、執行案例、依 `hsr.yaml` 判定、輸出證據 |
| `evidence.yaml`、`evidence/dcls/` | 已發佈的正式證據（`verify.json` 與逐案 log）及其雜湊 |

## 使用

```bash
make fusa-verify          # 正式：以 git archive 匯出 HEAD（FUSA_REV=<commit> 可指定），輸出 build/fusa/verify/<時間>/
make fusa-verify-dev      # 開發：使用工作目錄（formal=false，不可發佈）
/usr/bin/python3.12 fusa/verify.py publish --run build/fusa/verify/<時間>   # 發佈正式結果到 fusa/evidence/
make fusa-lint            # HSR／DFMEA／AoU 屬性與追溯檢查（verify 也會先跑，有 ERROR 即 BLOCKED）
make fusa-test            # 單元測試
make fusa-check           # 核對已發佈證據的雜湊，並確認設計自證據 commit 後未變更（CURRENT／STALE）
```

需要 Verilator 5、RISC-V GCC（`riscv64-unknown-elf-gcc`）、Python 3.12 與 PyYAML；工具路徑由 `Makefile` 設定。
離開碼：0 PASS、1 FAIL（或 check 的 STALE）、2 BLOCKED。

## 驗證案例（P1）

| 案例 | 故障 | 判定（參數見 `hsr.yaml`） | HSR |
|---|---|---|---|
| `baseline` | 無 | 整個 SoC 測試無告警、比較致能啟用、測試通過 | 05 |
| `cmp_a_b{0,93,186}` | 比較邊界 a 側（main 延遲線末級）翻轉 1 bit | `t_cmp` 內告警、保持到清除、清除後 `t_clear` 內回到 0 且不再告警 | 01、02 |
| `cmp_b_b{0,93,186}` | 比較邊界 b 側（shadow 輸出）翻轉 1 bit | 同上 | 01、02 |
| `core_pc_b3` | shadow 核心 `pc_q[3]` 翻轉 | `t_core` 觀察窗內告警 | 01 |
| `selftest` | 拉 `dcls_selftest_i` | `t_selftest` 內恰好 1 cycle 脈衝、`st_ok=1`、SoC 測試通過 | 03 |
| `rst_a`／`rst_b`／`rst_ab` | `dcls_rst` chain A／B／兩者末級卡 0 | reset 釋放後 `t_rst` 內告警並保持 | 04 |
| `single_core` | 無（單核建置） | 告警與 `st_ok` 全程為 0，cycle 數與 DCLS 相同 | 06 |

對照組（證明判定邏輯會拒絕錯誤結果，不作為需求證據）：

| 對照組 | 做法 | 必須得到 |
|---|---|---|
| `ctl_no_alarm` | 注入同時強制比較致能為 0 | FAIL |
| `ctl_no_hit` | 只輸出計畫、不施加故障 | BLOCKED |

判定邏輯另以 RTL 變異確認（不發佈，開發時手動執行）：拿掉 `dcls_rst` watchdog → `rst_ab` FAIL；
比較器 latch 不保持 → `cmp_*` FAIL；自測不還原 → `selftest` FAIL。

## HSR 檢查規則

| 規則 | 內容 |
|---|---|
| HC-01 | 需求 ID 唯一，必要欄位齊全 |
| HC-02 | 安全目標有 ASIL，引用的安全目標存在 |
| HC-03 | 需求 ASIL 等於所屬安全目標的最高 ASIL（未宣告分解）；無安全目標為 QM |
| HC-04 | `block` 的每個名稱都是 `rtl/` 內存在的 module |
| HC-05 | `kind` 合法；metric 需求的 `target` 在 `assumed_target` 中 |
| HC-06 | 驗證方法合法；ASIL ≥ B 的安全機制需求含 `fault_injection`，否則須寫 `fi_exempt` 理由（專案規則） |
| HC-07 | implemented 必有驗證案例，planned 不得列案例 |
| HC-08 | 驗證案例存在於 `verify.py` |
| HC-09 | 每條需求被 DFMEA 引用；每列 DFMEA 引用需求或 AoU；引用都存在 |
| HC-10 | AoU 的 `related` 都存在 |
| HC-11 | DFMEA 列的案例屬於其需求的案例（WARN） |
| HC-12 | `assumed_target` 不低於 ISO 26262-5 該 ASIL 的門檻 |

## 證據

`verify.json` 記錄：
- 來源 commit、`formal`、工具版本；
- 所有輸入（runner、probe、HSR／DFMEA／AOU、testbench、DCLS RTL、ROM image）的 sha256；
- 每個案例的觀察量測、判定與 log 雜湊；
- HSR 與 DFMEA 各列的彙整。

`check` 依 `evidence.yaml` 重算雜湊，並以 `git diff <證據 commit> HEAD` 確認 `rtl/`、`soc/rtl/`、`ip/`、`dv/soc/`、`dv/cpu/`、`fusa/probe`、runner 與規格檔都沒有變更。

## 規劃

| 階段 | 內容 | 狀態 |
|---|---|---|
| P0 | HSR、AoU、DFMEA、故障模型 | 完成（待安全審核） |
| P1 | 指定案例 runner、對照組、可追溯證據 | 完成 |
| P2 | 全 flop 清單、SEU＋stuck-at 分層抽樣、ISO 26262 分類、SPFM 與 95% 信賴下限 | 規劃中 |
| P3 | 安全機制（比較器、延遲線、`dcls_rst`）注入、LFM | 規劃中 |
| P4 | `docs/` FuSa 報告與 README 段落 | 規劃中 |
| P5 | 形式驗證性質、共因故障（時脈毛刺）注入 | 選做 |
