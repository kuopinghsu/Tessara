<p align="center"><img src="imgs/Tessara-logo.png" alt="Tessara" width="320"></p>

# Tessara SoC

A system on a chip in SystemVerilog for the XCKU15P (Kintex UltraScale+): a 64-bit RISC-V processor with 4 issues, a GPU for
vector graphics, DDR4 memory and HDMI output.

| Part | Source |
|---|---|
| CPU: RV64GC, out of order, 4 issues, debugger over JTAG | submodule [Tessara-RV64](https://github.com/kuopinghsu/Tessara-RV64) |
| GPU: vector graphics | submodule [Tessara-VG](https://github.com/kuopinghsu/Tessara-VG) |
| Display controller, up to 1920x1080 at 60 Hz, 24 bits for an HDMI transmitter | `rtl/ts_display.sv` |
| Way to the DDR4 controller: clock crossings, arbiter | `rtl/ts_mem_*.sv` |
| Interrupts, timer, UART, I2C, boot memory, reset | `rtl/ts_*.sv` |

[docs/soc.md](docs/soc.md) describes the structure, the address map, the FPGA build and the limits.

**Not tried yet: Vivado and hardware.** Everything here is tested in simulation only. By the estimate in
[docs/soc.md](docs/soc.md#size), CPU and GPU together fill about 73 % of the LUTs of the XCKU15P, with the options in
`fpga/config/full.cfg`.

## Start

```bash
git submodule update --init
make lint
make test
```

`make test` needs Verilator 5 and a RISC-V GCC (`CROSS=`, default `~/opt/riscv/bin/riscv64-unknown-elf-`). It runs the first
program of the SoC (`sw/boot`), which checks memory, interrupts and devices, lets the GPU draw a picture, shows it and resets the
system. The testbench compares the picture at the HDMI pins with the memory. The picture is then in `build/screen.ppm`.

| Command | |
|---|---|
| `make test CONFIG=full` | the same with the options of the FPGA build, `fpga/config/full.cfg` |
| `make test-hd CHECKS=0` | a picture with 1920x1080 at 60 Hz, some minutes |
| `make test-jtag` | the debugger |
| `make test OPTIONS="LV_ROB_N=64 VG_LANES=32" TAG=_name` | with other options of CPU and GPU, see [docs/soc.md](docs/soc.md#options) |
| `make sim ARGS="--help"` | options of the simulator: clocks, latency, waveforms and others |
| `make -C fpga/axku15 synth` | Vivado; also `impl` and `bit`, `CONFIG=nogpu` |
