# First program of the SoC -> build/boot/boot.hex, the contents of the boot memory (ts_bootmem)
# HD=1: for the simulation of a picture with 1080p60, use it with another OUT
ROOT  := $(abspath ../..)
OUT   := $(ROOT)/build/boot
CROSS ?= $(HOME)/opt/riscv/bin/riscv64-unknown-elf-
VG    := $(ROOT)/Tessara-VG/sw/driver
CF    := -march=rv64gc_zba_zbb_zbs -mabi=lp64d -mcmodel=medany -O2 -Wall -Wextra -Wno-unused-function -ffreestanding -fno-math-errno -fno-tree-loop-distribute-patterns \
         -ffunction-sections -fdata-sections -mstrict-align -I$(VG) $(if $(HD),-DHD)
$(OUT)/boot.hex: $(OUT)/boot.elf bin2hex.py
	$(CROSS)objcopy -O binary $< $(OUT)/boot.bin
	python3 bin2hex.py $(OUT)/boot.bin 65536 > $@
$(OUT)/boot.elf: start.S main.c soc.h boot.ld $(VG)/vg_drv.c $(VG)/vg_drv.h $(VG)/vg_setup.h $(VG)/vg_reg.h Makefile
	@mkdir -p $(OUT)
	$(CROSS)gcc $(CF) -nostdlib -Wl,--gc-sections,--no-warn-rwx-segments -Wl,-T,boot.ld -o $@ start.S main.c $(VG)/vg_drv.c -lgcc
	@$(CROSS)size $@
