/* First program of the Tessara SoC: tests the devices, sets up the HDMI transmitter, lets the GPU draw a picture and shows it.
 * In the simulation (SYS_FLAGS bit 0) the picture is small, more is tested, and the system switches itself off at the end. */
#include <stddef.h>
#include <math.h>
#include "soc.h"
#include "vg_drv.h"

/* ---------------------------------------------------------------- library */
void *memcpy(void *d, const void *s, size_t n) { char *p = d; const char *q = s; while (n--) *p++ = *q++; return d; }
void *memset(void *d, int c, size_t n) { char *p = d; while (n--) *p++ = (char)c; return d; }
static uint64_t heap[64];               /* the driver allocates its context once */
void *calloc(size_t n, size_t s) { return n * s <= sizeof heap ? memset(heap, 0, sizeof heap) : NULL; }
void free(void *p) { (void)p; }
float sqrtf(float x) { __asm__("fsqrt.s %0, %0" : "+f"(x)); return x; }
double sqrt(double x) { __asm__("fsqrt.d %0, %0" : "+f"(x)); return x; }

static void putch(char c) { while (!(R8(UART + 5) & 0x20)) ; R8(UART) = (uint8_t)c; }
static void puts_(const char *s) { for (; *s; s++) { if (*s == '\n') putch('\r'); putch(*s); } }
static void dec(uint64_t v) { char b[21]; int i = 20; b[20] = 0; do b[--i] = (char)('0' + v % 10); while (v /= 10); puts_(b + i); }
static void hex(uint64_t v) { puts_("0x"); int i = 60; while (i && !(v >> i)) i -= 4; for (; i >= 0; i -= 4) putch("0123456789abcdef"[v >> i & 15]); }

static int sim, gpu, errors;                 /* sim: 1 all tests with a small picture, 2 (built with HD=1) only the picture, 1080p60 */
static void check(const char *what, int ok)
{
    puts_(ok ? "  ok    " : "  FAIL  "); puts_(what); puts_("\n");
    errors += !ok;
}

/* ---------------------------------------------------------------- traps */
static volatile uint64_t exc_cause, exc_tval, n_exc, n_timer, n_soft, n_ext;
static volatile uint32_t gpu_irq, uart_iir, last_src;

void trap(uint64_t cause, uint64_t tval)
{
    if (!(cause >> 63)) {                               /* a test: skip the instruction */
        uint64_t pc; __asm__("csrr %0, mepc" : "=r"(pc));
        pc += (*(uint16_t *)pc & 3) == 3 ? 4 : 2;
        __asm__("csrw mepc, %0" :: "r"(pc));
        exc_cause = cause; exc_tval = tval; n_exc++;
        return;
    }
    switch (cause & 63) {
    case 3: R32(CLINT_MSIP) = 0; n_soft++; break;
    case 7: R64(CLINT_MTIMECMP) = ~0ull; n_timer++; break;
    case 11: {
        uint32_t s = R32(PLIC_CLAIM_M);
        last_src = s;
        if (s == IRQ_GPU) { gpu_irq |= R32(GPU + VG_REG_IRQ_STATUS); R32(GPU + VG_REG_IRQ_STATUS) = ~0u; (void)R32(GPU + VG_REG_IRQ_STATUS); }
        if (s == IRQ_UART) { uart_iir = R8(UART + 2); R8(UART + 1) = 0; }
        if (s) R32(PLIC_CLAIM_M) = s;
        n_ext++;
        break; }
    }
}
static uint64_t now(void) { return R64(CLINT_MTIME); }
static int wait_for(volatile uint64_t *v, uint64_t old, uint64_t ticks)
{
    uint64_t t = now();
    while (*v == old) if (now() - t > ticks) return 0;
    return 1;
}

/* ---------------------------------------------------------------- tests */
static uint64_t rnd(uint64_t *s) { *s ^= *s << 13; *s ^= *s >> 7; *s ^= *s << 17; return *s; }

static int mem_cached(uint64_t base, uint64_t bytes, uint64_t step)
{
    uint64_t s = base | 1;
    for (uint64_t a = 0; a < bytes; a += step) R64(base + a) = rnd(&s);
    s = base | 1;
    for (uint64_t a = 0; a < bytes; a += step) if (R64(base + a) != rnd(&s)) return 0;
    return 1;
}

static void test_memory(uint64_t dram)
{
    uint64_t end = 0x80000000ull + dram, size = sim ? 24576 : 4 << 20;
    check("memory, first bytes", mem_cached(0x80000000ull, size, 8));       /* more than the D-cache: lines are written back */
    check("memory, last bytes", mem_cached(end - size, size, 8));
    int ok = 1;                                         /* every address line.  All of it is in one set of the D-cache */
    for (uint64_t b = 1 << 16; b < dram; b <<= 1) R64(0x80000000ull + b) = b ^ 0x5a5a;
    for (uint64_t b = 1; b <= 8; b++) (void)R64(0x80000000ull + b * 4096);
    for (uint64_t b = 1 << 16; b < dram; b <<= 1) ok &= R64(0x80000000ull + b) == (b ^ 0x5a5a);
    check("memory, address lines", ok);
    ok = 1;                                             /* lines that share a way of the D-cache: see sim/repro */
    for (uint64_t step = 1 << 16; step <= 1 << 24; step <<= 1)
        for (uint64_t n = 2; n <= 12; n += sim ? 5 : 1) {
            uint64_t a = 0x80200000ull + (step >> 10);
            for (uint64_t i = 0; i < n; i++) R64(a + i * step) = step + i;
            __asm__("fence");
            for (uint64_t i = 0; i < n; i++) ok &= R64(a + i * step) == step + i;
        }
    check("memory, lines in the same place of the cache", ok);

    /* the uncached window: all sizes, and the same memory as 0xC000_0000 */
    uint32_t w = SHARED + 0x3F00000;
    ok = 1;
    for (int i = 0; i < 32; i++) R8(w + i) = (uint8_t)(0xA0 + i);
    ok &= R64(w) == 0xA7A6A5A4A3A2A1A0ull && R64(w + 8) == 0xAFAEADACABAAA9A8ull && R32(w + 20) == 0xB7B6B5B4u;
    *(volatile uint16_t *)(uintptr_t)(w + 6) = 0x1234; R32(w + 12) = 0x89ABCDEF; R64(w + 16) = 0x0123456789ABCDEFull;
    ok &= R64(w) == 0x1234A5A4A3A2A1A0ull && R64(w + 8) == 0x89ABCDEFABAAA9A8ull && *(volatile uint16_t *)(uintptr_t)(w + 18) == 0x89AB;
    ok &= R64(w + 0x80000000ull) == 0x1234A5A4A3A2A1A0ull && R8(w + 0x80000000ull + 15) == 0x89;
    check("uncached window", ok);
}

static void test_faults(void)
{
    uint64_t n = n_exc;
    (void)R32(0x09000000);
    check("access fault: no device", n_exc == n + 1 && exc_cause == 5 && exc_tval == 0x09000000);
    (void)R32(0x20000000);
    check("access fault: device area", n_exc == n + 2 && exc_cause == 5);
    (void)R64(0x180010000ull);                          /* behind the boot memory: the core itself stops this one */
    check("access fault: behind the memory", n_exc == n + 3 && exc_cause == 5);
}

static void test_interrupts(void)
{
    __asm__("csrw mie, %0" :: "r"(1 << 3 | 1 << 7 | 1 << 11));
    __asm__("csrsi mstatus, 8");
    uint64_t n = n_soft;
    R32(CLINT_MSIP) = 1;
    check("software interrupt", wait_for(&n_soft, n, 10000));
    n = n_timer;
    uint64_t t = now();
    R64(CLINT_MTIMECMP) = t + 50;
    check("timer interrupt", wait_for(&n_timer, n, 10000) && now() - t >= 50);
    R32(PLIC_THR_M) = 0;
    for (int i = 1; i <= 31; i++) R32(PLIC_PRIO(i)) = 1;
    R32(PLIC_EN_M) = 1u << IRQ_UART | 1u << IRQ_GPU;
    while (!(R8(UART + 5) & 0x40)) ;                    /* the last text has gone: nothing else fires */
    n = n_ext;
    R8(UART + 1) = 2;
    int ok = wait_for(&n_ext, n, 10000);
    check("PLIC, UART interrupt", ok && last_src == IRQ_UART && (uart_iir & 15) == 2);
    if (sim) {                                          /* the testbench answers a question mark with "Tessara" */
        puts_("  ?\n");
        const char *want = "Tessara"; int i = 0; t = now();
        while (want[i] && now() - t < 1000000) if (R8(UART + 5) & 1) { if (R8(UART) != (uint8_t)want[i]) break; i++; }
        check("UART receiver", !want[i]);
    }
}

/* ---------------------------------------------------------------- I2C, HDMI transmitter */
static int i2c_cmd(uint8_t c)                           /* 0: acknowledged */
{
    R32(I2C + 0x10) = c;
    uint64_t t = now();
    while (R32(I2C + 0x10) & 2) if (now() - t > 100000) return -1;
    return (int)(R32(I2C + 0x10) >> 7 & 1);
}
static int i2c_write(uint8_t dev, uint8_t reg, uint8_t v)
{
    R32(I2C + 0x0C) = (uint32_t)dev << 1; int r = i2c_cmd(0x90);
    if (!r) { R32(I2C + 0x0C) = reg; r = i2c_cmd(0x10); }
    if (!r) { R32(I2C + 0x0C) = v; r = i2c_cmd(0x50); } else i2c_cmd(0x40);
    return r;
}
static int i2c_read(uint8_t dev, uint8_t reg)
{
    R32(I2C + 0x0C) = (uint32_t)dev << 1; int r = i2c_cmd(0x90);
    if (!r) { R32(I2C + 0x0C) = reg; r = i2c_cmd(0x10); }
    if (!r) { R32(I2C + 0x0C) = (uint32_t)dev << 1 | 1; r = i2c_cmd(0x90); }
    if (r) { i2c_cmd(0x40); return -1; }
    i2c_cmd(0x68);
    return (int)R32(I2C + 0x0C);
}

/* ADV7511: 24 bits RGB 4:4:4 with separate syncs, HDMI, 16:9.  A board with another transmitter needs its own table. */
#define ADV7511 0x39
static const uint8_t adv[][2] = {
    { 0x41, 0x10 },                                     /* power up */
    { 0x98, 0x03 }, { 0x9A, 0xE0 }, { 0x9C, 0x30 }, { 0x9D, 0x61 }, { 0xA2, 0xA4 }, { 0xA3, 0xA4 }, { 0xE0, 0xD0 }, { 0xF9, 0x00 },     /* fixed values of its manual */
    { 0x15, 0x00 }, { 0x16, 0x30 }, { 0x17, 0x02 }, { 0x18, 0x46 }, { 0xAF, 0x06 },
};
static void setup_hdmi(void)
{
    uint32_t p = R32(SYS_HZ) / (5 * (sim ? 1000000 : 100000)) - 1;
    R32(I2C + 0x00) = p & 255; R32(I2C + 0x04) = p >> 8; R32(I2C + 0x08) = 0x80;
    int id = i2c_read(ADV7511, 0x00);
    if (id < 0) { puts_("  no ADV7511 answers on the I2C bus\n"); errors += sim; return; }
    int bad = 0;
    for (unsigned i = 0; i < sizeof adv / 2; i++) bad |= i2c_write(ADV7511, adv[i][0], adv[i][1]);
    bad |= i2c_read(ADV7511, 0x98) != 0x03;
    check("HDMI transmitter ADV7511", !bad);
}

/* ---------------------------------------------------------------- picture */
static vg_ctx_t vg;
static uint32_t pool;                                   /* for the paths, behind the frame buffers */
static uint32_t path_at;
static volatile uint32_t *pp;
static void put_f(float f) { uint32_t u; __asm__("fmv.x.w %0, %1" : "=r"(u) : "f"(f)); *pp++ = u; }
static void path(void) { pool = (pool + 63) & ~63u; path_at = pool; pp = (volatile uint32_t *)(uintptr_t)pool; }
static void move(float x, float y) { *pp++ = VG_PATH_CMD_MOVE_TO; put_f(x); put_f(y); }
static void line(float x, float y) { *pp++ = VG_PATH_CMD_LINE_TO; put_f(x); put_f(y); }
static void cubic(float a, float b, float c, float d, float x, float y) { *pp++ = VG_PATH_CMD_CUBIC_TO; put_f(a); put_f(b); put_f(c); put_f(d); put_f(x); put_f(y); }
static void shut(void) { *pp++ = VG_PATH_CMD_CLOSE_PATH; }
static vg_draw_desc_t dd;
static vg_drv_err_t fill(vg_paint_desc_t *p)
{
    uint32_t end = (uint32_t)(uintptr_t)pp;
    dd.sx = dd.sy = 1.0f; dd.fill_rule = VG_REG_FILL_NON_ZERO; dd.blend_mode = VG_REG_BLEND_SRC_OVER; dd.aa_mode = VG_AA_8X;
    dd.path_bus_addr = path_at; dd.path_buf_size = end - path_at; dd.fill_paint = *p;
    pool = end;
    return vg_drv_draw_path(vg, &dd);
}
static vg_drv_err_t flat(uint32_t rgba) { vg_paint_desc_t p = { .type = VG_DRV_PAINT_FLAT, .flat_color = rgba }; return fill(&p); }

/* the stone of the Tessara logo: a hexagon of triangles, and the curve with its two points */
static int draw(int w, int h)
{
    static const uint32_t col[12] = { 0xC9D1D3FF, 0x9AA5A8FF, 0x0F8F63FF, 0x0B5D45FF, 0x14A874FF, 0x0A7A56FF, 0xB4BEC1FF, 0x7F8B8EFF, 0xDDE3E4FF, 0x8E999CFF, 0x0C6B4DFF, 0x19C489FF };
    static const float hx[6] = { 0.f, .866f, .866f, 0.f, -.866f, -.866f }, hy[6] = { -1.f, -.5f, .5f, 1.f, .5f, -.5f };
    float cx = 0.36f * w, cy = 0.5f * h, r = 0.40f * h;
    int e = 0;
    vg_paint_desc_t bg = { .type = VG_DRV_PAINT_LINEAR, .x0 = 0, .y0 = 0, .x1 = (float)w, .y1 = (float)h, .num_stops = 3 };
    bg.stops[0] = (vg_color_stop_t){ 0.0f, 0x02060EFF }; bg.stops[1] = (vg_color_stop_t){ 0.6f, 0x06202AFF }; bg.stops[2] = (vg_color_stop_t){ 1.0f, 0x0C4A3CFF };
    e |= vg_drv_clear(vg, 0, 0, w, h, 0x000000FF);
    path(); move(0, 0); line((float)w, 0); line((float)w, (float)h); line(0, (float)h); shut(); e |= fill(&bg);
    vg_paint_desc_t glow = { .type = VG_DRV_PAINT_RADIAL, .x0 = cx, .y0 = cy, .x1 = cx, .y1 = cy, .r = 1.45f * r, .num_stops = 2 };
    glow.stops[0] = (vg_color_stop_t){ 0.55f, 0x1FE0A890 }; glow.stops[1] = (vg_color_stop_t){ 1.0f, 0x1FE0A800 };
    path(); move(cx - 1.5f * r, cy - 1.5f * r); line(cx + 1.5f * r, cy - 1.5f * r); line(cx + 1.5f * r, cy + 1.5f * r); line(cx - 1.5f * r, cy + 1.5f * r); shut(); e |= fill(&glow);
    for (int k = 0; k < 6; k++) {                       /* each sixth: an inner triangle and an outer strip */
        float ax = cx + r * hx[k], ay = cy + r * hy[k], bx = cx + r * hx[(k + 1) % 6], by = cy + r * hy[(k + 1) % 6];
        float mx = .5f * (ax + cx), my = .5f * (ay + cy), nx = .5f * (bx + cx), ny = .5f * (by + cy);
        path(); move(cx, cy); line(mx, my); line(nx, ny); shut(); e |= flat(col[2 * k]);
        path(); move(mx, my); line(ax, ay); line(bx, by); line(nx, ny); shut(); e |= flat(col[2 * k + 1]);
    }
    float x0 = 0.62f * w, x1 = 0.93f * w, y0 = 0.70f * h, y1 = 0.35f * h, t = 0.012f * h + 0.5f;
    path(); move(x0, y0 - t); cubic(x0 + .12f * w, y0 - t, x1 - .16f * w, y1 - t, x1, y1 - t); line(x1, y1 + t);
    cubic(x1 - .16f * w, y1 + t, x0 + .12f * w, y0 + t, x0, y0 + t); shut(); e |= flat(0x35F0BCFF);
    for (int k = 0; k < 2; k++) {
        float x = k ? x1 : x0, y = k ? y1 : y0, q = 3.2f * t, c = .5523f * q;
        path(); move(x + q, y); cubic(x + q, y + c, x + c, y + q, x, y + q); cubic(x - c, y + q, x - q, y + c, x - q, y);
        cubic(x - q, y - c, x - c, y - q, x, y - q); cubic(x + c, y - q, x + q, y - c, x + q, y); shut(); e |= flat(0xF4FFFBFF);
    }
    return e;
}

static void show(uint32_t fb, uint32_t stride)
{
    if (sim == 1) {
        static const uint16_t th[4] = { 320, 24, 32, 48 }, tv[4] = { 180, 3, 4, 12 };
        for (int i = 0; i < 4; i++) { R32(DSP_H(i)) = th[i]; R32(DSP_V(i)) = tv[i]; }
    }
    R32(DSP_ADDR) = fb; R32(DSP_STRIDE) = stride;
    R32(DSP_CTRL) = 1 | DSP_FMT_RGBA;
}

static void shown(void)
{
    uint32_t f = R32(DSP_FRAMES);
    uint64_t t = now();
    while (R32(DSP_FRAMES) - f < 2 && now() - t < 10000000) ;
    check("display: runs", R32(DSP_FRAMES) - f >= 2);
    check("display: memory fast enough", !(R32(DSP_STATUS) & 2));
}

static void picture(void)
{
    int w = sim == 1 ? 320 : 1920, h = sim == 1 ? 180 : 1080;
    uint32_t fb = SHARED, stride = (uint32_t)w * 4;
    pool = SHARED + 0x2000000;
    if (!gpu) {                                         /* without the GPU: eight bars, darker from top to bottom, drawn by the CPU */
        for (int y = 0; y < h; y++) {
            uint32_t v = 255 - (uint32_t)(y * 192 / h);
            volatile uint32_t *p = (volatile uint32_t *)(0x80000000ull + fb + (uint32_t)y * stride);  /* cached, fence.i below */
            for (int c = 7, x = 0; c >= 0; c--) {
                uint32_t rgba = (c & 2 ? v << 24 : 0) | (c & 4 ? v << 16 : 0) | (c & 1 ? v << 8 : 0) | 255;
                for (; x < (8 - c) * w / 8; x++) *p++ = rgba;
            }
        }
        __asm__("fence.i");
        show(fb, stride);
        shown();
        return;
    }
    vg = vg_drv_init((volatile uint32_t *)(uintptr_t)GPU);
    puts_("  GPU version "); hex(R32(GPU + VG_REG_VERSION)); puts_("\n");
    vg_surface_t s = { .bus_addr = fb, .stride = stride, .width = (uint32_t)w, .height = (uint32_t)h, .format = VG_DRV_FMT_RGBA8888 };
    uint32_t *list = (uint32_t *)(uintptr_t)(SHARED + 0x1F00000);
    uint64_t t = now(), n = n_ext;
    R32(GPU + VG_REG_IRQ_ENABLE) = VG_IRQ_LIST_DONE | VG_IRQ_ERROR;
    if (sim == 2) show(fb, stride);                     /* the GPU draws while the screen shows it */
    int e = vg_drv_list_begin(vg, list, (uintptr_t)list, 0x100000);
    e |= vg_drv_set_surface(vg, &s);
    e |= draw(w, h);
    __asm__("fence");
    e |= vg_drv_list_end(vg);
    int ok = wait_for(&n_ext, n, 10000000);
    check("GPU: command list, interrupt", !e && ok && last_src == IRQ_GPU && (gpu_irq & VG_IRQ_LIST_DONE) && !(gpu_irq & VG_IRQ_ERROR));
    check("GPU: idle, no error", vg_drv_finish(vg, 1000) == VG_DRV_OK);
    puts_("  drawn in "); dec((now() - t) / 10); puts_(" us, "); dec(R32(GPU + VG_REG_PERF_CYCLES)); puts_(" clocks of the GPU\n");
    check("GPU: pixels", R32(fb) != 0 && (R32(fb + (h / 2 * w + w * 36 / 100 + 4) * 4) >> 8) != 0);

    if (sim != 2) show(fb, stride);
    shown();
}

static void test_gpu_error(void)                        /* a pointer that is not set must not write over the first bytes of the memory */
{
    R64(0x80000000ull) = 0x1122334455667788ull;
    vg_surface_t s = { .bus_addr = 0, .stride = 256, .width = 64, .height = 8, .format = VG_DRV_FMT_RGBA8888 };
    gpu_irq = 0;
    uint64_t n = n_ext;
    vg_drv_set_surface(vg, &s);
    vg_drv_clear(vg, 0, 0, 64, 8, 0xFFFFFFFF);
    check("GPU: error for a bad address", wait_for(&n_ext, n, 1000000) && (gpu_irq & VG_IRQ_BUS_ERROR));
    (void)vg_drv_finish(vg, 1000);
}

#define AGAIN 0x4F4C444E45573432ull                     /* left in the memory for the program after the reset */
#define NOTE  0xBFFFF000ull                             /* and behind it the errors so far */

int main(void)
{
    sim = (int)(R32(SYS_FLAGS) & 1); gpu = (int)(R32(SYS_FLAGS) >> 1 & 1);
#ifdef HD
    sim *= 2;
#endif
    uint32_t hz = R32(SYS_HZ), div = sim ? 1 : (hz + 8 * 115200) / (16 * 115200);
    R8(UART + 3) = 0x83; R8(UART) = (uint8_t)div; R8(UART + 1) = (uint8_t)(div >> 8); R8(UART + 3) = 0x03; R8(UART + 2) = 0x07;
    uint64_t dram = (uint64_t)R32(SYS_DRAM_MIB) << 20;
    int again = sim == 1 && R64(NOTE) == AGAIN;
    if (again) errors = (int)R64(NOTE + 8);
    puts_(again ? "\nTessara SoC, after the reset\n" : "\nTessara SoC\n  CPU ");
    if (!again) { dec(hz / 1000000); puts_(" MHz, memory "); dec(dram >> 20); puts_(" MiB\n"); }
    if (!again && sim != 2) {
        test_memory(dram);
        test_faults();
    }
    test_interrupts();
    if (!again) setup_hdmi();
    picture();
    if (sim == 1 && !again) {                           /* reset while the display reads and the GPU draws */
        R64(NOTE) = AGAIN;
        R64(NOTE + 8) = (uint64_t)errors;
        __asm__("fence.i");                             /* writes the changed lines of the D-cache back */
        if (gpu) vg_drv_draw_path(vg, &dd);
        puts_("  reset\n");
        while (!(R8(UART + 5) & 0x40)) ;
        if (gpu) vg_drv_draw_path(vg, &dd);
        R32(SYS_CTRL) = 0x7777;
        for (;;) ;
    }
    if (sim == 1 && gpu) test_gpu_error();
    puts_(errors ? "FAILED\n" : "READY\n");
    while (!(R8(UART + 5) & 0x40)) ;
    if (sim) {
        uint32_t f = R32(DSP_FRAMES) - (sim == 2);      /* one more picture, for the testbench */
        while (R32(DSP_FRAMES) - f < 2) ;
        R32(SYS_CTRL) = errors ? 0x3333 : 0x5555;
    }
    return 0;                                           /* waits for interrupts, or for a program through the debugger */
}
