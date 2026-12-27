# Tessara SoC

## Structure

```
Tessara-RV64 --128-- ts_cpu_bus --+-- boot memory, 64 KiB
 (4 issues)                       +-- devices: system control, CLINT, PLIC, UART, I2C, display, GPU registers
                                  +-- ts_mem_cdc --+
Tessara-VG ------------128---- ts_mem_cdc ---------+-- ts_mem_arb --128-- AXI4, DDR4 controller
ts_display ------------128-------------------------+
     |
     +-- pixels, 24 bits, DE, HSYNC, VSYNC, clock -- HDMI transmitter
```

| Clock | On the FPGA | For |
|---|---|---|
| `clk` | 50 MHz | CPU, devices |
| `gpu_clk` | 100 MHz | GPU |
| `mem_clk` | 300 MHz, from the DDR4 controller | arbiter, reader of the display |
| `pix_clk` | 148.5 or 74.25 MHz | display output |

The clocks need no relation to each other. The display comes first at the memory; CPU and GPU take turns.

## Addresses

| Address | Size | |
|---|---|---|
| `0x0010_0000` | 4 KiB | system control: power off, reset, identification |
| `0x0200_0000` | 64 KiB | CLINT, 10 MHz |
| `0x0C00_0000` | 64 MiB | PLIC. 1: GPU, 2: display, 3: I2C, 4: HDMI transmitter, 10: UART |
| `0x1000_0000` | 256 B | UART, 16550 |
| `0x1001_0000` | 4 KiB | display, registers at the top of `rtl/ts_display.sv` |
| `0x1002_0000` | 4 KiB | I2C, registers as OpenCores I2C, 4 bytes apart |
| `0x1010_0000` | 32 KiB | GPU |
| `0x4000_0000` | 1 GiB | uncached window: the memory at `0xC000_0000` |
| `0x8000_0000` | 4 GiB | DDR4, cached |
| `0x1_8000_0000` | 64 KiB | boot memory, the CPU starts here |

**Memory that the CPU shares with GPU or display.** The caches of the CPU do not see what others write, and the others do not see what
is only in the cache. There are two ways to share a buffer:

* The uncached window. Nothing else is needed, but every access of the CPU goes to the memory. The first program does it this way.
* Cached memory, with the instructions of Zicbom for every line of 64 bytes. Before the GPU or the display reads what the CPU has
  written: `cbo.clean`, then `fence`. Before the GPU writes: `cbo.inval`, or `cbo.flush` if the lines may hold data that are still
  needed. After it has finished, and before the CPU reads: `fence`, then `cbo.inval` again, because the CPU may have read ahead
  meanwhile. Details: `Tessara-RV64/docs/architecture.md`.

GPU and display ignore address bit 31, so one pointer from `0x4000_0000` up is right for all of them; the CPU reaches the same memory
cached at `0x8000_0000` more. They reach the first 2 GiB of the memory. A GPU address below `0x4000_0000` gives an error instead of
overwriting memory.

## HDMI

The SoC sends parallel pixels to a transmitter chip on the board. `sw/boot/main.c` sets up an ADV7511 over I2C. A board that
connects HDMI to the transceivers of the FPGA (GTH, GTY) needs an HDMI PHY behind `ts_display` instead; that is not here.

## FPGA build

`fpga/axku15` is written for the module ALINX ACKU15 (XCKU15P-FFVE1517, 4 GiB DDR4 with 64 bits, 200 MHz clock). The board is an
assumption. For another one replace the part in `build.tcl`, `ddr4.xdc` and the settings of the DDR4 IP.

Open before a bitstream is possible: **the pins of HDMI, UART, JTAG, button and LEDs in `board.xdc`**. The manual of the module
does not contain them. Synthesis, placement and timing work without them.

## Options

One file sets everything: `fpga/config/NAME.cfg` has one `OPTION=number` per line. The simulator (`CONFIG=NAME`), the lint and Vivado
read the same file, and no other file has to be changed. A name that no RTL file knows stops the build, and so do most values that do
not work. For one build of the simulator: `make test OPTIONS="LV_ROB_N=64 VG_LANES=32" TAG=_name`.

| Options | For | Listed in |
|---|---|---|
| `LV_*` | CPU | `Tessara-RV64/docs/interfaces.md` |
| `VG_*` | GPU | `Tessara-VG/rtl/README.md` |
| `TS_GPU` | 0: a SoC without the GPU | |

`LV_ISSUE` has to be 4. The three files that are there:

| | Default of the submodules | `full` | `nogpu` |
|---|--:|--:|--:|
| Issues | 4 | 4 | 4 |
| Reorder buffer | 128 | 32 | 64 |
| Integer registers | 128 | 64 | 96 |
| Checkpoints for branches | 32 | 8 | 16 |
| Issue queues: integer, memory, FP | 12, 24, 12 | 6, 8, 6 | 8, 12, 8 |
| Load queue, store queue, store buffer | 32, 16, 8 | 16, 8, 4 | 32, 16, 8 |
| Loads per cycle | 2 | 1 | 2 |
| Registers of the CPU (`LV_RF_LUTRAM`) | flip-flops | LUT RAM | LUT RAM |
| Multipliers of the CPU (`LV_MUL_DSP`) | LUTs | DSPs | DSPs |
| GPU lanes, tilers, texture cache | 16, 2, 16 KiB | 8, 1, 8 KiB | - |
| GPU colours (`VG_COLOR_DSP`) | dividers | DSPs | - |
| GPU dividers (`VG_*_UNITS`, `VG_EWA_ENGINES`) | all | few | - |

What `full` costs in speed, at the same clock:

| | Against the defaults |
|---|---|
| CPU, nine own small benchmarks, geometric mean | 13 % more cycles than with the default sizes |
| GPU: colours, gradients, images, masks, clear | the same |
| GPU: image in perspective | 8.0 instead of 2.0 clocks per pixel |
| GPU: image with best quality (EWA), rotated | 13.0 instead of 3.6 |

GPU compared with 8 lanes, 1 tiler and 8 KiB, but all dividers.

## Size

LUTs, counted by Yosys for UltraScale+. The XCKU15P has 522,720 LUTs, 1,968 DSPs and 984 block RAMs. The DDR4 controller is not
included; its size is known only after Vivado has built it.

| | Default sizes | `full` | `nogpu` |
|---|--:|--:|--:|
| CPU | 357,000 | 174,000 | 256,000 |
| GPU | 317,000 | 213,000 | - |
| Rest of the SoC | 4,000 | 4,000 | 4,000 |
| **Sum** | **678,000** | **391,000** | **260,000** |
| Part of the LUTs of the XCKU15P | 130 % | **75 %** | 50 % |
| DSPs | 1,056 | 975 | 30 |
| Block RAMs of CPU and GPU | | 163 | 72 |

The first column has the registers of the CPU in LUT RAM too (`LV_RF_LUTRAM=1`), and the GPU before its bus arbiter and its list of
clipping rectangles became smaller. Both changes are now in every size; the default sizes have not been measured again.

What makes `full` smaller, besides the registers in LUT RAM:

| Change | LUTs |
|---|--:|
| GPU: dividers of the colour pipelines as DSPs with a table | -17,000 |
| GPU: arbiter of the bus without a division | -24,000 |
| GPU: fewer dividers, one set-up engine for the filter | -24,000 |
| GPU: list of clipping rectangles in LUT RAM | -2,000 |
| CPU: multipliers in DSPs | -22,000 |
| CPU: one load per cycle, smaller queues | -38,000 |

Yosys counts every LUT for itself, but the FPGA can put two small ones into one place, so Vivado should need fewer. The clock
frequencies of 50 and 100 MHz are not checked: that needs Vivado as well.

If it is still too large or too slow: a core with 2 issues (about 187,000 LUTs before these changes, against 234,000 with 4), or
`nogpu`.

The registers in LUT RAM need about 29,000 LUTs instead of 140,000 with the default sizes.

## Tests

| Test | Result |
|---|---|
| SoC: first program and debugger, `default`, `full` and `nogpu` | passes |
| SoC: first program with `full`, memory latency 1 to 40, with and without stalls | passes |
| SoC: 1920x1080 at 60 Hz while the GPU draws, `full` | passes, the display never waited |
| CPU and GPU share cached memory with `cbo.clean` and `cbo.inval`, `default` and `full`, with a trial program that is not in this repository | works, and fails without these instructions |
| CPU: directed tests, debugger and random programs of Tessara-RV64, with 1, 2 and 4 issues and with the options of `full` and `nogpu` | pass |
| GPU: 2,607 operations against its C model, with the defaults and with the options of `full` | no difference |
| Vivado, timing, hardware | **not done** |

The memory in the simulation is a model with a set latency, not the DDR4 controller of Xilinx.

## Commits of the submodules

This SoC needs a Tessara-RV64 with the correction of its store buffer and with `LV_RF_LUTRAM` and `LV_MUL_DSP`, and a Tessara-VG with
`rtl/files.f` and the macros `VG_*`. Sharing cached memory needs a Tessara-RV64 with Zicbom, 906b245 or later. In Tessara-RV64 806e6c5 the store buffer can wait for ever, when three or more stores go to
lines that are a multiple of 1 MiB apart and the memory is fast: [sim/repro](../sim/repro/README.md).
