MAKEFILE_DIR := $(shell dirname $(realpath $(firstword $(MAKEFILE_LIST))))

RUN_TAG = $(shell ls librelane/runs/ | tail -n 1)
TOP = chip_top

PDK_ROOT ?= $(MAKEFILE_DIR)/gf180mcu
PDK ?= gf180mcuD
PDK_TAG ?= 1.8.0

AVAILABLE_SLOTS = 1x1 0p5x1 1x0p5 0p5x0p5
DEFAULT_SLOT = 1x1

# Slot can be any of AVAILABLE_SLOTS
SLOT ?= $(DEFAULT_SLOT)

ifeq ($(SLOT),default)        
    SLOT = $(DEFAULT_SLOT)
endif

ifeq ($(filter $(SLOT),$(AVAILABLE_SLOTS)),)
    $(error $(SLOT) does not exist in AVAILABLE_SLOTS: $(AVAILABLE_SLOTS))
endif

.DEFAULT_GOAL := help

help: ## Show this help message
	@echo 'Usage: make [target]'
	@echo ''
	@echo 'Available targets:'
	@grep -E '^[a-zA-Z_-]+:.*?## .*$$' $(MAKEFILE_LIST) | awk 'BEGIN {FS = ":.*?## "}; {printf "  %-20s %s\n", $$1, $$2}'
.PHONY: help

all: librelane ## Build the project (runs LibreLane)
.PHONY: all

clone-pdk: ## Clone the GF180MCU PDK repository
	rm -rf $(MAKEFILE_DIR)/gf180mcu
	git clone https://github.com/wafer-space/gf180mcu.git $(MAKEFILE_DIR)/gf180mcu --depth 1 --branch ${PDK_TAG}
.PHONY: clone-pdk

librelane: ## Run LibreLane flow (synthesis, PnR, verification)
	librelane librelane/slots/slot_${SLOT}.yaml librelane/config.yaml --save-views-to $(MAKEFILE_DIR)/final --pdk ${PDK} --pdk-root ${PDK_ROOT} --manual-pdk
.PHONY: librelane

librelane-nodrc: ## Run LibreLane flow without DRC checks
	librelane librelane/slots/slot_${SLOT}.yaml librelane/config.yaml --save-views-to $(MAKEFILE_DIR)/final --pdk ${PDK} --pdk-root ${PDK_ROOT} --manual-pdk --skip KLayout.Antenna --skip KLayout.DRC --skip Magic.DRC
.PHONY: librelane-nodrc

librelane-klayoutdrc: ## Run LibreLane flow without magic DRC checks
	librelane librelane/slots/slot_${SLOT}.yaml librelane/config.yaml --save-views-to $(MAKEFILE_DIR)/final --pdk ${PDK} --pdk-root ${PDK_ROOT} --manual-pdk --skip Magic.DRC
.PHONY: librelane-klayoutdrc

librelane-magicdrc: ## Run LibreLane flow without KLayout DRC checks
	librelane librelane/slots/slot_${SLOT}.yaml librelane/config.yaml --save-views-to $(MAKEFILE_DIR)/final --pdk ${PDK} --pdk-root ${PDK_ROOT} --manual-pdk --skip KLayout.DRC
.PHONY: librelane-magicdrc

librelane-openroad: ## Open the last run in OpenROAD
	librelane librelane/slots/slot_${SLOT}.yaml librelane/config.yaml --pdk ${PDK} --pdk-root ${PDK_ROOT} --manual-pdk --last-run --flow OpenInOpenROAD
.PHONY: librelane-openroad

librelane-klayout: ## Open the last run in KLayout
	librelane librelane/slots/slot_${SLOT}.yaml librelane/config.yaml --pdk ${PDK} --pdk-root ${PDK_ROOT} --manual-pdk --last-run --flow OpenInKLayout
.PHONY: librelane-klayout

librelane-padring: ## Only create the padring
	PDK_ROOT=${PDK_ROOT} PDK=${PDK} python3 scripts/padring.py librelane/slots/slot_${SLOT}.yaml librelane/config.yaml
.PHONY: librelane-padring

# Peripheral blocks that have real-but-uninstantiated RTL, sized against the
# ahb_stub_slave placeholders holding their fabric slots. See
# librelane/measure/README.md.
GE_BLOCKS ?= spi_s spi_m qspi

# Multiplier applied to each block's measured area to allow for the features it
# still has to grow. Rationale per block in librelane/measure/README.md.
GE_MULT_spi_s = 2.0
GE_MULT_spi_m = 1.3
GE_MULT_qspi  = 2.0

# Synthesis first, then every report together - a LibreLane run buries a few
# hundred lines of its own output between blocks.
measure-ge: ## Synthesize each peripheral block standalone and report its gate count
	@for b in ${GE_BLOCKS}; do \
	  librelane librelane/measure/$$b.yaml --to Yosys.Synthesis \
	    --pdk ${PDK} --pdk-root ${PDK_ROOT} --manual-pdk \
	    --run-tag ge_$$b --overwrite || exit 1; \
	done
	@$(MAKE) --no-print-directory report-ge
.PHONY: measure-ge

# Each summary is kept, in its own LibreLane-style timestamped run directory.
# Simply-expanded so every use inside one invocation gets the same timestamp.
GE_SUMMARY_TAG := RUN_$(shell date +%Y-%m-%d_%H-%M-%S)
GE_SUMMARY_DIR := librelane/measure/runs/$(GE_SUMMARY_TAG)

report-ge: ## Reprint the GE summary for the last measure-ge runs (no resynthesis)
	@mkdir -p $(GE_SUMMARY_DIR)
	@{ \
	  echo "=================== gate-equivalent summary ==================="; \
	  echo "$(GE_SUMMARY_TAG)"; \
	  echo "The multiplied column is the TARGET_GE to set in hw/rtl/periph_ss.sv."; \
	  echo ""; \
	  $(foreach b,$(GE_BLOCKS),python3 scripts/report_ge.py librelane/measure/runs/ge_$(b) \
	     $(if $(GE_MULT_$(b)),--multiplier $(GE_MULT_$(b))) || exit 1; echo "";) \
	} > $(GE_SUMMARY_DIR)/summary
	@cat $(GE_SUMMARY_DIR)/summary
	@echo "summary written to $(GE_SUMMARY_DIR)/summary"
.PHONY: report-ge

# Defaults to the most recent classic run; override as
# `make report-stub-ge CLASSIC_RUN_TAG=<tag>`. Deliberately not the top-level
# RUN_TAG, which points at a librelane/runs/ directory that does not exist.
CLASSIC_RUN_TAG ?= $(shell ls -t librelane/classic/runs 2>/dev/null | head -n 1)

report-stub-ge: ## Report achieved GE of the sized stubs in a classic run
	python3 scripts/report_ge.py librelane/classic/runs/${CLASSIC_RUN_TAG} --match ahb_stub_slave
.PHONY: report-stub-ge

# Formal (SymbiYosys + yosys-slang). See hw/formal/README.md.
# FORMAL_TASKS must all pass; FORMAL_KNOWN_FAIL are the tasks that report the
# open protocol findings and are expected to fail until those are fixed.
FORMAL_TASKS      = gpio/ahb_gpio_ctrl.sby:soc \
                    interconnect/interconnect_ss.sby:ship_mapped \
                    interconnect/interconnect_ss.sby:debug_mapped \
                    interconnect/interconnect_ss.sby:ports_bmc \
                    cpu/cpu_ss.sby:cpu \
                    cpu/cpu_ss.sby:cover
FORMAL_KNOWN_FAIL = gpio/ahb_gpio_ctrl.sby:soc_spec \
                    gpio/ahb_gpio_ctrl.sby:generic \
                    interconnect/interconnect_ss.sby:ship \
                    interconnect/interconnect_ss.sby:debug \
                    cpu/cpu_ss.sby:dbg \
                    cpu/cpu_ss.sby:dbg_noovl \
                    cpu/cpu_ss.sby:cpu_fetch

# sby resolves [files] against its working directory, so each task runs from
# its .sby's own directory.
define run_sby
cd $(MAKEFILE_DIR)/hw/formal/$$(dirname $${t%%:*}) && \
  sby -f $$(basename $${t%%:*}) $${t##*:} > /dev/null; \
  rc=$$?; \
  grep -h -E 'DONE|failed assertion' $(MAKEFILE_DIR)/hw/formal/$$(dirname $${t%%:*})/$$(basename $${t%%:*} .sby)_$${t##*:}/logfile.txt; \
  [ $$rc -eq 0 ]
endef

formal: ## Run the formal proofs that must pass (sby on PATH)
	@fail=0; for t in $(FORMAL_TASKS); do ( $(run_sby) ) || fail=1; done; exit $$fail
.PHONY: formal

formal-all: formal ## Also run the formal tasks that track open findings (expected to fail)
	@for t in $(FORMAL_KNOWN_FAIL); do ( $(run_sby) ) || true; done
.PHONY: formal-all

# riscv-formal (YosysHQ) against picorv32 as cpu_ss builds it. formal-isa runs
# the main and interrupt configurations (about 155 checks, under an hour at
# JOBS=3). formal-isa-arith adds real-arithmetic MUL*/DIV/REM: hours to days
# per check with the open-source solvers, and some may never finish (see
# hw/formal/README.md). Needs the checkout described in
# hw/formal/cpu/riscv-formal/run.sh. JOBS overrides the parallelism.
formal-isa: ## Run riscv-formal on picorv32 (main + interrupt configs)
	$(MAKEFILE_DIR)/hw/formal/cpu/riscv-formal/run.sh
.PHONY: formal-isa

formal-isa-arith: ## formal-isa plus real MUL/DIV arithmetic (very long)
	ARITH=1 $(MAKEFILE_DIR)/hw/formal/cpu/riscv-formal/run.sh
.PHONY: formal-isa-arith

sim: ## Run RTL simulation with cocotb
	cd cocotb; PDK_ROOT=${PDK_ROOT} PDK=${PDK} SLOT=${SLOT} python3 chip_top_tb.py
.PHONY: sim

sim-gl: ## Run gate-level simulation with cocotb (after copy-final)
	cd cocotb; GL=1 PDK_ROOT=${PDK_ROOT} PDK=${PDK} SLOT=${SLOT} python3 chip_top_tb.py
.PHONY: sim-gl

sim-view: ## View simulation waveforms in GTKWave
	gtkwave cocotb/sim_build/chip_top.fst
.PHONY: sim-view

render-image: ## Render an image from the final layout (after copy-final)
	mkdir -p img/
	PDK_ROOT=${PDK_ROOT} PDK=${PDK} python3 scripts/lay2img.py final/gds/${TOP}.gds img/${TOP}.png --width 2048 --oversampling 4
.PHONY: copy-final
