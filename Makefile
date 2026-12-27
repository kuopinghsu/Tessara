# Tessara SoC: simulation and FPGA build.  make help
SHELL     := /bin/bash
VERILATOR ?= verilator
JOBS      ?= $(shell sysctl -n hw.ncpu 2>/dev/null || nproc)
RV        := Tessara-RV64/rtl
VG        := Tessara-VG/rtl
RTL       := $(addprefix $(RV)/,$(shell cat $(RV)/files.f 2>/dev/null) lv_top.sv) $(addprefix $(VG)/,$(shell cat $(VG)/files.f 2>/dev/null)) \
             $(addprefix rtl/,$(shell cat rtl/files.f))
# CONFIG=name: the options of CPU and GPU in fpga/config/name.cfg.  OPTIONS="VG_LANES=32 ..." TAG=_name: others for one build
# CHECKS=0: without the assertions of core and GPU, about twice as fast; TRACE=1: waveforms, --wave file.fst
CONFIG    ?= default
CHECKS    ?= 1
OBJ       := build/obj_$(CONFIG)$(if $(filter 0,$(CHECKS)),_fast)$(if $(TRACE),_trace)$(TAG)
CFG        = $(addprefix +define+,$(or $(shell fpga/config/options.sh $(CONFIG) $(OPTIONS) || echo BAD),BAD))
SIM       := $(OBJ)/Vtb_soc
ifneq ($(OPTIONS),)
  $(if $(TAG),,$(error OPTIONS needs a TAG=_name for its own folder))
endif
VFLAGS     = --cc --exe --build -j $(JOBS) -O3 --timing --x-assign unique --x-initial unique -Wno-fatal -Wno-lint -Wno-style -Wno-SYNCASYNCNET -Wno-MULTIDRIVEN \
             $(if $(filter 0,$(CHECKS)),--no-assert,--assert +define+VG_ASSERT) $(if $(TRACE),--trace-fst -CFLAGS -DTRACE) \
             $(CFG) -I$(VG) -CFLAGS "-O2 -std=c++20" -MAKEFLAGS "OPT_FAST=-O2 OPT_SLOW=-O1" --top-module tb_soc

.PHONY: help boot sim test test-hd test-jtag lint clean
help:
	@echo "make boot       first program of the SoC (build/boot/boot.hex)"
	@echo "make lint       Verilator lint of the SoC"
	@echo "make sim        build the simulator; ARGS=... runs it with these options, see $(SIM) --help"
	@echo "make test       run the first program: memory, devices, GPU, display, reset"
	@echo "make test-hd    the picture with 1080p60; test-jtag: the debugger"
	@echo "                CONFIG=full or nogpu: with the options of the FPGA build, fpga/config; CHECKS=0: faster"
	@echo "                OPTIONS=\"LV_ROB_N=64 VG_LANES=16\" TAG=_name: other options for one build, see docs/soc.md"
	@echo "make -C fpga/axku15   Vivado build for the XCKU15P"
boot:
	@$(MAKE) -s -C sw/boot
lint:
	@sim/lint.sh
$(SIM): $(RTL) sim/tb_soc.sv sim/tb_soc.cpp Makefile fpga/config/$(CONFIG).cfg
	@mkdir -p $(OBJ)
	@$(if $(filter %BAD,$(CFG)),exit 1,true)
	@$(VERILATOR) $(VFLAGS) -Mdir $(OBJ) $(RTL) sim/tb_soc.sv sim/tb_soc.cpp > $(OBJ)/build.log 2>&1 || { grep -E 'rror' -A6 $(OBJ)/build.log | cut -c1-300 | head -60; exit 1; }
sim: $(SIM) boot
	$(if $(ARGS),$(SIM) $(ARGS))
test: $(SIM) boot
	$(SIM) --ppm build/screen.ppm $(ARGS)
# one picture with the real timing of 1080p60, some minutes; best with CHECKS=0
test-hd: $(SIM)
	@$(MAKE) -s -C sw/boot HD=1 OUT=$(CURDIR)/build/hd/build/boot
	cd build/hd && ../../$(SIM) --limit 200000 --ppm screen.ppm $(ARGS)
test-jtag: $(SIM) boot
	python3 sim/jtag_soc.py $(SIM)
clean:
	rm -rf build/obj* build/hd build/boot
