MAKEFILE_DIR := $(shell dirname $(realpath $(firstword $(MAKEFILE_LIST))))

TOP = chip_top

PDK_ROOT ?= $(MAKEFILE_DIR)/gf180mcu
PDK ?= gf180mcuD
# open_pdks gf180mcuD, installed with Ciel: the commit the wafer.space project template pins
# (its Makefile's PDK_COMMIT). wafer.space's own gf180mcu repo (tag 1.8.0) is retired upstream.
# Keep in step with hw/pd/pdk.sh, which the sign-off scripts use to find and check the PDK.
PDK_COMMIT ?= 354ca965b3ea7bc881dc849e27f00d1e1d7a2376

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

# Padring (chip_top) flow configs
CHIP_CONFIGS = librelane/chip/slots/slot_${SLOT}.yaml librelane/chip/config.yaml

.DEFAULT_GOAL := help

help: ## Show this help message
	@echo 'Usage: make [target]'
	@echo ''
	@echo 'Available targets:'
	@grep -E '^[a-zA-Z0-9_-]+:.*?## .*$$' $(MAKEFILE_LIST) | awk 'BEGIN {FS = ":.*?## "}; {printf "  %-20s %s\n", $$1, $$2}'
.PHONY: help

all: chip ## Build the project (runs the chip flow)
.PHONY: all

$(PDK_ROOT)/ciel/gf180mcu/versions/$(PDK_COMMIT)/$(PDK):
	ciel enable $(PDK_COMMIT) --pdk-root $(PDK_ROOT) --pdk $(PDK) --include-libraries all

clone-pdk: $(PDK_ROOT)/ciel/gf180mcu/versions/$(PDK_COMMIT)/$(PDK) ## Install the gf180mcu PDK with Ciel (needs ciel on PATH)
.PHONY: clone-pdk

chip: ## Padring (chip_top) flow (SLOT=1x1|0p5x1|1x0p5|0p5x0p5)
	./sw/scripts/build_bootloader.sh --no-disasm
	librelane ${CHIP_CONFIGS} $(CHIP_ARGS) --save-views-to $(MAKEFILE_DIR)/final_chip --pdk ${PDK} --pdk-root ${PDK_ROOT} --manual-pdk
.PHONY: chip

librelane: chip ## Same as chip
.PHONY: librelane

librelane-nodrc: ## Run LibreLane flow without DRC checks
	librelane ${CHIP_CONFIGS} --save-views-to $(MAKEFILE_DIR)/final_chip --pdk ${PDK} --pdk-root ${PDK_ROOT} --manual-pdk --skip KLayout.Antenna --skip KLayout.DRC --skip Magic.DRC
.PHONY: librelane-nodrc

librelane-klayoutdrc: ## Run LibreLane flow without magic DRC checks
	librelane ${CHIP_CONFIGS} --save-views-to $(MAKEFILE_DIR)/final_chip --pdk ${PDK} --pdk-root ${PDK_ROOT} --manual-pdk --skip Magic.DRC
.PHONY: librelane-klayoutdrc

librelane-magicdrc: ## Run LibreLane flow without KLayout DRC checks
	librelane ${CHIP_CONFIGS} --save-views-to $(MAKEFILE_DIR)/final_chip --pdk ${PDK} --pdk-root ${PDK_ROOT} --manual-pdk --skip KLayout.DRC
.PHONY: librelane-magicdrc

librelane-openroad: ## Open the last run in OpenROAD
	librelane ${CHIP_CONFIGS} --pdk ${PDK} --pdk-root ${PDK_ROOT} --manual-pdk --last-run --flow OpenInOpenROAD
.PHONY: librelane-openroad

librelane-klayout: ## Open the last run in KLayout
	librelane ${CHIP_CONFIGS} --pdk ${PDK} --pdk-root ${PDK_ROOT} --manual-pdk --last-run --flow OpenInKLayout
.PHONY: librelane-klayout

librelane-padring: ## Only create the padring
	PDK_ROOT=${PDK_ROOT} PDK=${PDK} python3 scripts/padring.py ${CHIP_CONFIGS}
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
# `make report-stub-ge CLASSIC_RUN_TAG=<tag>`.
CLASSIC_RUN_TAG ?= $(shell ls -t librelane/classic/runs 2>/dev/null | head -n 1)

report-stub-ge: ## Report achieved GE of the sized stubs in a classic run
	python3 scripts/report_ge.py librelane/classic/runs/${CLASSIC_RUN_TAG} --match ahb_stub_slave
.PHONY: report-stub-ge

# --- LibreLane classic flow (grouper_soc_chip_core macro) -------------------
# Run inside nix-shell. pnr_slim.sh does synthesis, the clock-gate fix-ups and
# then place-and-route, so don't call librelane on these configs directly.
CONFIG ?= config_slim.yaml
# Run tag: config_slim.yaml -> slim, config_ace_hz.yaml -> ace_hz, config.yaml -> full
TAG ?= $(if $(filter config.yaml,$(CONFIG)),full,$(CONFIG:config_%.yaml=%))
CLASSIC_ENV = PDK_ROOT=$(PDK_ROOT)
CLASSIC_OPEN = cd librelane/classic && librelane $(CONFIG) --pdk gf180mcuD --pdk-root $(PDK_ROOT) --manual-pdk --run-tag $(TAG)

classic: ## Harden chip_core (CONFIG=<yaml in librelane/classic>, default config_slim.yaml)
	$(CLASSIC_ENV) bash librelane/classic/pnr_slim.sh $(CONFIG) $(TAG)
.PHONY: classic

classic-synth: ## Classic flow, synthesis only
	$(CLASSIC_ENV) SYNTH_ONLY=1 bash librelane/classic/pnr_slim.sh $(CONFIG) $(TAG)
.PHONY: classic-synth

classic-openroad: ## Open a classic run in OpenROAD (same CONFIG/TAG)
	$(CLASSIC_OPEN) --flow OpenInOpenROAD
.PHONY: classic-openroad

classic-klayout: ## Open a classic run in KLayout (same CONFIG/TAG)
	$(CLASSIC_OPEN) --flow OpenInKLayout
.PHONY: classic-klayout

# --- FuseSoC simulation targets ---------------------------------------------
# Activate the .env virtualenv first. Top-level targets need a RISC-V GCC.
FUSESOC ?= fusesoc
FW_TEST ?=
SIM_TARGET ?= default
BLOCK ?= uart
BLOCKS = uart uart_pyuvm gpio qspi spi_m spi_s

core_uart       = sharc:comms_ip:ahb_uart_directed
core_uart_pyuvm = sharc:comms_ip:ahb_uart_pyuvm
core_gpio       = sharc:comms_ip:ahb_gpio_ctrl_directed
core_qspi       = sharc:comms_ip:ahb_qspi_directed
core_spi_m      = sharc:comms_ip:ahb_spi_m_directed
core_spi_s      = sharc:comms_ip:ahb_spi_s_directed

fusesoc-setup: ## Fetch submodules and register this repo with FuseSoC
	git submodule update --init --recursive
	$(FUSESOC) library add grouper_soc .
.PHONY: fusesoc-setup

lint: ## Lint the whole SoC
	$(FUSESOC) run --no-export --target=lint --build sharc:soc_ip:grouper_soc
.PHONY: lint

tb-top: ## SystemVerilog top-level testbench (ends at "Bye!")
	$(FUSESOC) run --no-export --target=tb_top sharc:soc_ip:grouper_soc_tb
.PHONY: tb-top

sim-soc: ## cocotb top-level (FW_TEST=gpio_regs SIM_TARGET=default|lite|debug|trace)
	FW_TEST=$(FW_TEST) $(FUSESOC) run --no-export --target=$(SIM_TARGET) sharc:soc_ip:grouper_soc_directed
.PHONY: sim-soc

test-block: ## One peripheral suite (BLOCK=uart|uart_pyuvm|gpio|qspi|spi_m|spi_s)
	$(if $(core_$(BLOCK)),,$(error unknown BLOCK '$(BLOCK)', expected one of: $(BLOCKS)))
	$(FUSESOC) run --no-export $(core_$(BLOCK))
.PHONY: test-block

test-blocks: ## Every peripheral suite
	@for b in $(BLOCKS); do $(MAKE) test-block BLOCK=$$b || exit 1; done
.PHONY: test-blocks

# --- Formal (SymbiYosys + yosys-slang). See hw/formal/README.md. -------------
# FORMAL_TASKS must all pass. FORMAL_KNOWN_FAIL are the tasks that report open
# findings and are expected to fail until those are fixed.
FORMAL_TASKS      = gpio/ahb_gpio_ctrl.sby:soc \
                    gpio/ahb_gpio_ctrl.sby:generic \
                    spi_s/ahb_spi_s_regs.sby:soc \
                    spi_s/ahb_spi_s_regs.sby:generic \
                    spi_s/ahb_spi_s_regs.sby:cover \
                    interconnect/interconnect_ss.sby:ship \
                    interconnect/interconnect_ss.sby:debug \
                    interconnect/interconnect_ss.sby:ship_mapped \
                    interconnect/interconnect_ss.sby:debug_mapped \
                    interconnect/interconnect_ss.sby:ports_bmc \
                    cpu/cpu_ss.sby:no_reset \
                    cpu/cpu_ss.sby:no_dm_reset \
                    cpu/cpu_ss.sby:full \
                    cpu/cpu_ss.sby:cover \
                    soc/periph_ss.sby:soc_waived \
                    soc/periph_ss.sby:soc \
                    soc/periph_ss.sby:bmc \
                    soc/periph_ss.sby:cover \
                    soc/periph_ss.sby:qmem \
                    qspi/ahb_qspi.sby:prove \
                    qspi/ahb_qspi.sby:generic \
                    qspi/ahb_qspi.sby:tcem \
                    qspi/ahb_qspi.sby:live \
                    qspi/ahb_qspi.sby:cover \
                    qspi/ahb_qspi.sby:data \
                    qspi/ahb_qspi.sby:datacover \
                    spi_m/ahb_spi_m.sby:soc \
                    spi_m/ahb_spi_m.sby:generic \
                    spi_m/ahb_spi_m.sby:cover \
                    cdc/apb_bridge_cdc.sby:prove \
                    cdc/apb_bridge_cdc.sby:cover \
                    cdc/apb_bridge_cdc.sby:hr_cover \
                    uart/ahb_uart.sby:soc \
                    uart/ahb_uart.sby:generic \
                    uart/ahb_uart.sby:cover
FORMAL_KNOWN_FAIL =

# Bounded versions of what is still open unbounded, at fixed depths (hours):
# cpu_ss full at depth 40, and QSPI live/data as BMC. `make formal-deep`. Also the
# unbounded CDC hard-reset proof, which takes about 30 min.
FORMAL_DEEP_TASKS = cpu/cpu_ss.sby:deep \
                    qspi/ahb_qspi.sby:live_bmc \
                    qspi/ahb_qspi.sby:data_bmc \
                    cdc/apb_bridge_cdc.sby:hr_prove

# The subset CI runs on every push (sim-ci.yml's formal job): every task that
# finishes in about 5 minutes on one core. Left out: qspi tcem (~40 min),
# live and data (hours); run those with `make formal` or formal_job.sh.
FORMAL_CI_TASKS   = $(filter-out qspi/ahb_qspi.sby:tcem qspi/ahb_qspi.sby:live \
                                 qspi/ahb_qspi.sby:data,$(FORMAL_TASKS))

# sby resolves [files] against its working directory, so each task runs from
# its .sby's own directory.
define run_sby
cd $(MAKEFILE_DIR)/hw/formal/$$(dirname $${t%%:*}) && \
  sby -f $$(basename $${t%%:*}) $${t##*:} > /dev/null; \
  rc=$$?; \
  grep -h -E 'DONE|failed assertion' $(MAKEFILE_DIR)/hw/formal/$$(dirname $${t%%:*})/$$(basename $${t%%:*} .sby)_$${t##*:}/logfile.txt; \
  [ $$rc -eq 0 ]
endef

formal: ## Run the formal checks that must pass (sby on PATH)
	@fail=0; for t in $(FORMAL_TASKS); do ( $(run_sby) ) || fail=1; done; exit $$fail
.PHONY: formal

formal-ci: ## The fast formal subset CI runs, plus the HREADYOUT cone check
	@fail=0; $(MAKEFILE_DIR)/hw/formal/hready_cone.sh || fail=1; \
	  for t in $(FORMAL_CI_TASKS); do ( $(run_sby) ) || fail=1; done; exit $$fail
.PHONY: formal-ci

formal-deep: ## The slow bounded tasks (FORMAL_DEEP_TASKS)
	@fail=0; for t in $(FORMAL_DEEP_TASKS); do ( $(run_sby) ) || fail=1; done; exit $$fail
.PHONY: formal-deep

formal-all: formal ## Also run the formal tasks that track open findings (expected to fail)
	@for t in $(FORMAL_KNOWN_FAIL); do ( $(run_sby) ) || true; done
.PHONY: formal-all

# riscv-formal on Hazard3 as cpu_ss builds it, using Hazard3's own testbench
# and vendored riscv-formal (hw/formal/cpu/hazard3/run.sh). JOBS overrides the
# parallelism; the M-extension checks run to depth 45 and take longest.
formal-isa: ## Run riscv-formal on Hazard3 (Grouper configuration)
	$(MAKEFILE_DIR)/hw/formal/cpu/hazard3/run.sh
.PHONY: formal-isa

# --- chip_top template simulation (not yet adapted to this design) ----------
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
.PHONY: render-image
