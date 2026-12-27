# Vivado build for the XCKU15P: make synth, impl or bit; CONFIG=full or nogpu, see fpga/config
export CONFIG ?= full
ROOT   := $(abspath $(dir $(lastword $(MAKEFILE_LIST)))/../..)
VIVADO ?= vivado
.PHONY: project synth impl bit
project synth impl bit:
	@command -v $(VIVADO) > /dev/null || { echo "Vivado is not in the PATH"; exit 1; }
	@$(ROOT)/fpga/config/options.sh $(CONFIG)
	$(MAKE) -C $(ROOT) boot
	mkdir -p $(ROOT)/build
	cd $(ROOT)/build && $(VIVADO) -mode batch -notrace -source $(ROOT)/fpga/axku15/build.tcl -tclargs $@
