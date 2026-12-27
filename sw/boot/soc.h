/* Tessara SoC: addresses of the devices, see rtl/ts_pkg.sv */
#ifndef SOC_H
#define SOC_H
#include <stdint.h>

#define R32(a)          (*(volatile uint32_t *)(uintptr_t)(a))
#define R64(a)          (*(volatile uint64_t *)(uintptr_t)(a))
#define R8(a)           (*(volatile uint8_t *)(uintptr_t)(a))

#define SYS_CTRL        0x00100000u     /* 0x5555 off, 0x7777 reset, 0x3333 error */
#define SYS_ID          0x00100100u
#define SYS_HZ          0x00100108u
#define SYS_DRAM_MIB    0x0010010Cu
#define SYS_FLAGS       0x00100110u     /* bit 0: simulation, 1: there is a GPU */

#define CLINT_MSIP      0x02000000u
#define CLINT_MTIMECMP  0x02004000u
#define CLINT_MTIME     0x0200BFF8u     /* 10 MHz */

#define PLIC_PRIO(n)    (0x0C000000u + 4 * (n))
#define PLIC_EN_M       0x0C002000u
#define PLIC_THR_M      0x0C200000u
#define PLIC_CLAIM_M    0x0C200004u
#define IRQ_GPU         1
#define IRQ_DISPLAY     2
#define IRQ_I2C         3
#define IRQ_HDMI        4
#define IRQ_UART        10

#define UART            0x10000000u     /* 16550A, byte registers */
#define DSP             0x10010000u
#define DSP_CTRL        (DSP + 0x00)    /* bit 0 on, 2:1 format, 4 interrupt, 8 pixel clock 74.25 MHz */
#define DSP_STATUS      (DSP + 0x04)    /* bit 0 end of a picture, 1 memory too slow; write 1 to clear */
#define DSP_FRAMES      (DSP + 0x08)
#define DSP_ADDR        (DSP + 0x10)
#define DSP_STRIDE      (DSP + 0x14)
#define DSP_H(n)        (DSP + 0x20 + 4 * (n))  /* picture, front porch, sync, back porch */
#define DSP_V(n)        (DSP + 0x30 + 4 * (n))
#define DSP_POL         (DSP + 0x40)
#define DSP_FMT_RGBA    (0u << 1)       /* VG_FMT_RGBA8888 */
#define DSP_FMT_BGRA    (1u << 1)       /* VG_FMT_BGRA8888 */
#define DSP_FMT_565     (2u << 1)       /* VG_FMT_RGB565 */
#define DSP_FMT_XRGB    (3u << 1)

#define I2C             0x10020000u     /* OpenCores registers, 4 bytes apart */
#define GPU             0x10100000u

/* Memory for CPU, GPU and display together: the CPU sees it here without its caches, all three with the same address. */
#define SHARED          0x40000000u
#endif
