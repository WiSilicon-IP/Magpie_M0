SHELL := /bin/sh
PY ?= /usr/bin/python3.12
RISCV_BIN ?= /opt/riscv/bin
VERILATOR_BIN ?= $(HOME)/project/tools/oss/oss-cad-suite-20261126/bin
HOST_CXX_BIN ?= /opt/rh/gcc-toolset-15/root/usr/bin
VIVADO ?= /home/EDA/Xilinx/2025.1/Vivado/bin/vivado
HW_SERVER ?= localhost:3121

export PATH := $(if $(RISCV_BIN),$(RISCV_BIN):)$(if $(VERILATOR_BIN),$(VERILATOR_BIN):)$(if $(HOST_CXX_BIN),$(HOST_CXX_BIN):)$(PATH)

define run_dv
set -eu; \
mkdir -p build; \
dv_tmp=$$(mktemp -d "$(CURDIR)/build/dv-tmp.XXXXXX"); \
trap 'rm -rf -- "$$dv_tmp"' EXIT; \
export TMPDIR="$$dv_tmp" PYTHONDONTWRITEBYTECODE=1; \
$(1)
endef

.NOTPARALLEL:
.PHONY: trial soc-irq soc-jtag rom cpu-link ip-link fpga-rom fpga-trial fpga-wave design-report design-figs dcls fpga-dcls-rom fpga-dcls-bit fpga-bit fpga-probe fpga-reference fpga-reference-rom fpga-reference-trial fpga-reference-model fpga-deploy fpga-deploy-run fusa-verify fusa-verify-dev fusa-check fusa-lint fusa-test fpga-ps-sim fpga-ps-bit fpga-ps-dcls-bit fpga-board-run perf-coremark perf-area-dc
trial:
	@$(call run_dv,$(PY) dv/soc/run_trial.py)

rom:
	@$(call run_dv,$(PY) dv/soc/run_trial.py --rom-only)

cpu-link:
	@$(call run_dv,bash dv/cpu/check_link.sh)

ip-link:
	@$(call run_dv,bash dv/ip/check_links.sh)

fpga-rom:
	@$(call run_dv,$(PY) dv/soc/run_trial.py --fpga --rom-only)

fpga-trial:
	@$(call run_dv,$(PY) dv/soc/run_trial.py --fpga)
# fast interrupt／Smrnmi NMI 定向測試（dv/soc/fw/irq_nmi.S、tb_m0_irq），單核與 DCLS 各跑一次
soc-irq:
	@$(call run_dv,$(PY) dv/soc/run_trial.py --irq && $(PY) dv/soc/run_trial.py --irq --dcls)
# JTAG 除錯 smoke：Verilator remote_bitbang + OpenOCD 0.12（halt、讀寫暫存器、SBA、resume、ndmreset）
soc-jtag:
	@$(call run_dv,$(PY) dv/soc/run_jtag.py)
# DCLS（雙核 lockstep）SoC：無故障基準、比較器自測、定向與隨機 SEU 故障注入、FPGA ROM（GPIO 觸發自測與注入）
dcls:
	@$(call run_dv,$(PY) dv/soc/run_dcls.py)

fpga-wave:
	@bash fpga/wave/run_wave.sh

design-report:
	@$(PY) docs/gen_design_report.py

# 由 docs/waveform.html 擷取關鍵流程靜態 PNG（GitHub 用）；需 firefox 與 Pillow
design-figs:
	@python3 docs/snap_waveforms.py

fpga-bit: fpga-rom
	@$(call run_dv,bash "$(CURDIR)/fpga/build.sh" -b pynq_z2 bit)

# DCLS 板用 ROM（MAGPIE_DCLS 韌體）→ bitstream build/fpga/dcls/m0_pynq_z2_dcls.bit
fpga-dcls-rom:
	@$(call run_dv,$(PY) dv/soc/run_trial.py --fpga --dcls --rom-only)
fpga-dcls-bit: fpga-dcls-rom
	@$(call run_dv,mkdir -p build/fpga/dcls && cd build/fpga/dcls && "$(VIVADO)" -mode batch -nojournal -log vivado.log -source "$(CURDIR)/fpga/build.tcl" -tclargs dcls)
fpga-probe:
	@$(call run_dv,mkdir -p build/fpga && cd build/fpga && "$(VIVADO)" -mode batch -nojournal -log jtag.log -source "$(CURDIR)/fpga/probe.tcl" -tclargs "$(HW_SERVER)")

fpga-reference-rom:
	@$(call run_dv,$(PY) dv/soc/run_trial.py --reference --rom-only)

fpga-reference: fpga-reference-rom
	@$(call run_dv,cd build/fpga/reference && "$(VIVADO)" -mode batch -nojournal -log vivado.log -source "$(CURDIR)/fpga/build.tcl" -tclargs reference)

fpga-reference-trial: fpga-reference-rom
	@$(call run_dv,mkdir -p build/fpga/reference/sim && cd build/fpga/reference/sim && "$(VIVADO)" -mode batch -nojournal -log vivado.log -source "$(CURDIR)/fpga/build.tcl" -tclargs reference-sim)

fpga-reference-model:
	@$(call run_dv,$(PY) dv/soc/run_trial.py --reference)

# PYNQ overlay（沿用 Magpie_M1A）：PS7 + m0_pynq_ctrl，Linux 經 AXI 放開 SoC reset 並讀其 UART 輸出
# fpga-ps-sim：Verilator 模擬 m0_pynq_ps_core（單核與 DCLS），上板前確認控制區塊與 console 擷取
fpga-ps-sim: fpga-rom fpga-dcls-rom
	@$(call run_dv,for v in single dcls; do \
	  if [ $$v = dcls ]; then img=build/dcls/fpga/generated/m0_boot_image.v; defs="+define+M0_DCLS +define+DCLS_FI"; \
	  else img=build/fpga/generated/m0_boot_image.v; defs=""; fi; \
	  d=build/fpga/ps_sim/$$v; mkdir -p $$d; \
	  grep -v '^build/soc/generated/m0_boot_image.v' dv/soc/files.f > $$d/files.f; echo $$img >> $$d/files.f; \
	  verilator --binary --timing -Wall -Wno-fatal --top-module tb_fpga_ps --Mdir $$d/obj -j 1 -Idv/soc $$defs \
	    -f $$d/files.f fpga/rtl/m0_pynq_ctrl.v fpga/rtl/m0_pynq_ps_core.v fpga/tb_fpga_ps.sv > $$d/build.log 2>&1; \
	  $$d/obj/Vtb_fpga_ps > $$d/sim.log 2>&1; grep '^PASS' $$d/sim.log || { tail -5 $$d/sim.log; exit 1; }; done)
fpga-ps-bit: fpga-rom
	@$(call run_dv,mkdir -p build/fpga/ps/single && cd build/fpga/ps/single && "$(VIVADO)" -mode batch -nojournal -log vivado.log -source "$(CURDIR)/fpga/build_ps.tcl" -tclargs single "$(CURDIR)/build/fpga/ps/single" > vivado.stdout)
fpga-ps-dcls-bit: fpga-dcls-rom
	@$(call run_dv,mkdir -p build/fpga/ps/dcls && cd build/fpga/ps/dcls && "$(VIVADO)" -mode batch -nojournal -log vivado.log -source "$(CURDIR)/fpga/build_ps.tcl" -tclargs dcls "$(CURDIR)/build/fpga/ps/dcls" > vivado.stdout)
# 上板：打包 PS overlay（.bit + .hwh）、SSH 部署到 PYNQ-Z2、執行並取回 build/fpga/m0_pynq_run.log
fpga-board-run:
	@if [ -z "$(BOARD_IP)" ]; then echo "usage: make fpga-board-run BOARD_IP=<ip>"; exit 1; fi
	@bash fpga/pynq/deploy.sh run $(BOARD_IP)

# 效能與面積（方法同 lowRISC ibex；dv/perf/）
# CoreMark/MHz：Verilator cycle-accurate，ibex 同款編譯旗標，CoreMark 原始碼於執行時下載（不進 repo）
PROFILE ?= soc
perf-coremark:
	@$(call run_dv,$(PY) dv/perf/run_coremark.py --profile $(PROFILE) --iterations $(or $(ITERATIONS),10))
# Design Compiler + 商用 28 nm（lib 設定取自 Magpie_M1A tech/）：REF_CELL=<NAND2 D1 元件名稱>
perf-area-dc:
	@if [ -z "$(REF_CELL)" ]; then echo "usage: make perf-area-dc REF_CELL=<NAND2 D1 cell>"; exit 1; fi
	@$(PY) dv/perf/run_area.py dc --ref-cell "$(REF_CELL)" --period 2.0
	@$(PY) dv/perf/run_area.py dc --ref-cell "$(REF_CELL)" --period 10.0 --out build/perf/area_relaxed

fpga-deploy:
	@bash fpga/pynq/deploy.sh package

fpga-deploy-run:
	@if [ -z "$(BOARD_IP)" ]; then echo "usage: make fpga-deploy-run BOARD_IP=<ip>"; exit 1; fi
	@bash fpga/pynq/deploy.sh run $(BOARD_IP)

# FuSa（fusa/README.md）：固定 commit 的 DCLS 指定案例驗證；-dev 用工作目錄（非正式證據）
FUSA_REV ?= HEAD
fusa-verify:
	@$(call run_dv,$(PY) fusa/verify.py run --rev $(FUSA_REV))

fusa-verify-dev:
	@$(call run_dv,$(PY) fusa/verify.py run --worktree)

fusa-check:
	@$(PY) fusa/verify.py check

fusa-lint:
	@PYTHONDONTWRITEBYTECODE=1 $(PY) fusa/hsr_check.py

fusa-test:
	@PYTHONDONTWRITEBYTECODE=1 $(PY) -m unittest discover -s fusa/tests


FUSESOC ?= $(or $(shell command -v fusesoc 2>/dev/null),$(wildcard ../Magpie_M1A/build/layout/env/bin/fusesoc),fusesoc)
.PHONY: fuse-lint cpu-opt-test
fuse-lint: rom
	@set -e; for unit in core top soc; do \
	  $(FUSESOC) --cores-root=. run --target=lint wisilicon:m0:$$unit; \
	done
	@$(FUSESOC) --cores-root=. run --target=lint_dcls wisilicon:m0:soc

cpu-opt-test: private export MAKEFLAGS += PYTHON3=$(PY)
cpu-opt-test:
	@$(call run_dv,verilator --binary --timing -j 4 --top-module tb_muldiv --Mdir build/cpu/muldiv rtl/rv32i_muldiv.v dv/cpu/tb_muldiv.sv && build/cpu/muldiv/Vtb_muldiv)
	@$(call run_dv,verilator --binary --assert --timing -Wno-PINMISSING -j 4 --top-module tb_early --Mdir build/cpu/early -Irtl rtl/*.v dv/cpu/tb_early.sv && build/cpu/early/Vtb_early)
	@$(call run_dv,verilator --binary --timing -Wno-PINMISSING -j 4 --top-module tb_ibuf --Mdir build/cpu/ibuf -Irtl rtl/rv32_ifu.v rtl/rv32i_cdec.v dv/cpu/tb_ibuf.sv && build/cpu/ibuf/Vtb_ibuf)

.PHONY: perf-ppa-dc
perf-ppa-dc:
	@set -e; for profile in small balanced performance; do \
	  ( $(call run_dv,$(PY) dv/perf/run_coremark.py --profile $$profile --iterations $(or $(ITERATIONS),10)) ); \
	  ( $(call run_dv,$(PY) dv/perf/trace_coremark.py $$profile) ); \
	done
	@set -e; for run in lvt lvt-tight lvt-ff0 svt svt-ssm40; do \
	  $(PY) dv/perf/run_ppa.py $$run; \
	done
	@$(PY) dv/perf/run_ppa.py svt --saif
	@$(PY) dv/perf/run_ppa.py svt-ssm40 --saif
	@$(PY) dv/perf/ppa_summary.py
