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
.PHONY: trial rom cpu-link ip-link fpga-rom fpga-trial fpga-wave design-report design-figs dcls fpga-dcls-rom fpga-dcls-bit fpga-bit fpga-probe fpga-reference fpga-reference-rom fpga-reference-trial fpga-reference-model fpga-deploy fpga-deploy-run fusa-verify fusa-verify-dev fusa-check fusa-lint fusa-test fpga-ps-sim fpga-ps-bit fpga-ps-dcls-bit fpga-board-run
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

