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
.PHONY: trial rom cpu-link ip-link fpga-rom fpga-trial fpga-wave design-report design-figs dcls fpga-dcls-rom fpga-dcls-bit fpga-bit fpga-probe fpga-reference fpga-reference-rom fpga-reference-trial fpga-reference-model fpga-deploy fpga-deploy-run fusa-verify fusa-verify-dev fusa-check fusa-lint fusa-test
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
	@$(call run_dv,bash "$(CURDIR)/fpga/build.sh" pynq_z2 bit)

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

