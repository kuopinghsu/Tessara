// ============================================================================
// ts_pkg : address map, AXI and register bus types of the Tessara SoC
//
//   0x0010_0000   4 KiB  system control: power off, reset, identification      ts_sysctl
//   0x0200_0000  64 KiB  CLINT: software interrupt, timer                      ts_clint
//   0x0C00_0000  64 MiB  PLIC: external interrupts, contexts M and S           ts_plic
//   0x1000_0000  256 B   UART, 16550                                           ts_uart
//   0x1001_0000   4 KiB  display controller                                    ts_display
//   0x1002_0000   4 KiB  I2C master, for the HDMI transmitter                  ts_i2c
//   0x1010_0000  32 KiB  Tessara-VG registers                                  vg_top
//   0x4000_0000   1 GiB  uncached window: the memory at 0xC000_0000
//   0x8000_0000          DDR4, DRAM_BYTES, cached
//   BOOT_BASE            boot memory on the chip, cached
//
// The core fetches instructions only from its cacheable range, which starts at 0x8000_0000 and has one end.  The boot
// memory therefore lies above the DDR4.  Everything below 0x8000_0000 is uncached and strongly ordered.
//
// The caches of the core are not coherent with the other masters.  fence.i writes every changed line of its D-cache back, but
// no instruction makes the core forget a line, so it could not see what the GPU has written.  Buffers that the CPU shares with
// the GPU or the display therefore belong into the second GiB of the memory, and the CPU reaches them through the uncached
// window.  The GPU and the display ignore address bit 31, so that one pointer, 0x4000_0000 and up, is right for all of them.
// ============================================================================
// TS_GPU=0: without Tessara-VG
`ifndef TS_GPU
`define TS_GPU 1
`endif
package ts_pkg;
  localparam bit OPT_GPU = (`TS_GPU) != 0;
  localparam int unsigned AW = 40;   // address of the CPU
  localparam int unsigned DW = 128;  // data of all AXI buses
  localparam int unsigned IW = 4;    // ID of a master
  localparam int unsigned MAW = 34;  // byte address inside the DDR memory: up to 16 GiB
  localparam int unsigned MIW = 7;   // ID at the memory: {error, master, ID}

  // masters of the memory
  localparam int unsigned NM = 3;
  localparam int unsigned M_CPU = 0, M_GPU = 1, M_DSP = 2;

  // interrupt sources of the PLIC; the UART has the number of the device tree in Tessara-RV64
  localparam int unsigned IRQ_GPU = 1, IRQ_DSP = 2, IRQ_I2C = 3, IRQ_HDMI = 4, IRQ_UART = 10;
  localparam int unsigned NIRQ = 31;

  // ---- AXI4: address, write data, read data and write response --------------
  typedef struct packed {
    logic           err;    // outside of the memory: answered with DECERR, nothing is written
    logic [MAW-1:0] addr;
    logic [IW-1:0]  id;
    logic [7:0]     len;
    logic [1:0]     burst;
  } ax_t;                   // always 16 bytes per beat
  typedef struct packed {
    logic [DW-1:0]   data;
    logic [DW/8-1:0] strb;
    logic            last;
  } w_t;
  typedef struct packed {
    logic [DW-1:0] data;
    logic [IW-1:0] id;
    logic [1:0]    resp;
    logic          last;
  } r_t;
  typedef struct packed {
    logic [IW-1:0] id;
    logic [1:0]    resp;
  } b_t;
  localparam logic [1:0] OKAY = 2'b00, SLVERR = 2'b10, DECERR = 2'b11;

  // ---- register bus ----------------------------------------------------------
  // valid, with everything else, stays until ready.  The access happens in the clock with valid and ready; rdata and err
  // belong to that clock.  Data are in their byte lanes, as on a 64-bit bus.  Only the CLINT sees accesses of 8 bytes, the
  // others get two of 4 bytes.
  typedef struct packed {
    logic        valid;
    logic        we;
    logic [31:0] addr;
    logic [63:0] wdata;
    logic [7:0]  strb;
  } reg_req_t;
  typedef struct packed {
    logic        ready;
    logic        err;
    logic [63:0] rdata;
  } reg_rsp_t;

  localparam int unsigned NS = 7;
  localparam int unsigned S_SYS = 0, S_CLINT = 1, S_PLIC = 2, S_UART = 3, S_DSP = 4, S_I2C = 5, S_GPU = 6;
  function automatic logic [NS-1:0] reg_sel(input logic [31:0] a);
    reg_sel = '0;
    reg_sel[S_SYS]   = a[31:12] == 20'h0_0100;
    reg_sel[S_CLINT] = a[31:16] == 16'h0200;
    reg_sel[S_PLIC]  = a[31:26] == 6'b0000_11;
    reg_sel[S_UART]  = a[31:8] == 24'h10_0000;
    reg_sel[S_DSP]   = a[31:12] == 20'h1_0010;
    reg_sel[S_I2C]   = a[31:12] == 20'h1_0020;
    reg_sel[S_GPU]   = a[31:15] == {16'h1010, 1'b0};
  endfunction

  // ---- display ----------------------------------------------------------------
  typedef enum logic [1:0] {
    FMT_RGBA8888 = 2'd0,  // red in bits 31:24, as VG_FMT_RGBA8888
    FMT_BGRA8888 = 2'd1,  // blue in bits 31:24, as VG_FMT_BGRA8888
    FMT_RGB565   = 2'd2,
    FMT_XRGB8888 = 2'd3   // red in bits 23:16, "x8r8g8b8" of Linux
  } fmt_e;
  typedef struct packed {   // for the reader in the memory clock
    logic        en;
    fmt_e        fmt;
    logic [31:0] addr;
    logic [15:0] stride;    // bytes, a multiple of 64
    logic [12:0] hres, vres;
  } dma_cfg_t;
  typedef struct packed {   // for the timing generator in the pixel clock
    logic        en;
    fmt_e        fmt;
    logic [12:0] hres, hfp, hsw, hbp;
    logic [12:0] vres, vfp, vsw, vbp;
    logic        hneg, vneg;  // 1: the pulse is low.  0, also during a reset: high
  } tim_cfg_t;
endpackage
