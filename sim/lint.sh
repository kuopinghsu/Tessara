#!/bin/bash
# Verilator lint of the SoC.  The two submodules have their own lint; only messages from rtl/ and fpga/ count here.
cd "$(dirname "$0")/.." || exit 2
mkdir -p build
RV=Tessara-RV64/rtl VG=Tessara-VG/rtl
SRC="$(sed "s|^|$RV/|" $RV/files.f) $RV/lv_top.sv $(sed "s|^|$VG/|" $VG/files.f) $(sed 's|^|rtl/|' rtl/files.f)"
printf '`verilator_config\nlint_off -file "*/Tessara-RV64/*"\nlint_off -file "*/Tessara-VG/*"\nlint_off -file "Tessara-*"\n' > build/lint.vlt
lint() { verilator --lint-only --timing -Wall -Wno-DECLFILENAME -Wno-UNUSEDPARAM -Wno-UNUSEDSIGNAL -Wno-PINCONNECTEMPTY -Wno-SYNCASYNCNET -Wno-VARHIDDEN -Wno-MULTITOP -I$VG "$@"; }
# the SoC, and the FPGA top with the ports of the Xilinx cells and of the DDR4 IP, in every configuration
r=0
for C in $(basename -s .cfg fpga/config/*.cfg); do
  O=$(fpga/config/options.sh $C) || { r=1; continue; }
  D=$(sed 's/^/+define+/' <<< "$O")
  lint $D --top-module ts_soc build/lint.vlt $SRC "$@" && lint $D --top-module top build/lint.vlt fpga/axku15/lint_stubs.sv $SRC fpga/axku15/top.sv "$@" &&
    echo "lint: SoC and FPGA top clean, $C" || r=1
done
exit $r
