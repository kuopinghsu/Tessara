// ============================================================================
// Testbench of the SoC: four clocks without relation, DDR memory behind the AXI4 port, UART, I2C slave (HDMI transmitter), video
// capture, JTAG for a debugger.  See --help.
// ============================================================================
#include <arpa/inet.h>
#include <fcntl.h>
#include <netinet/tcp.h>
#include <sys/mman.h>
#include <sys/socket.h>
#include <unistd.h>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <deque>
#include <string>
#include <vector>
#include "Vtb_soc.h"
#include "verilated.h"
#ifdef TRACE
#include "verilated_fst_c.h"
#endif

static Vtb_soc* t;
static int errors = 0;
static double tps = 0;                                                         // time in ps
double sc_time_stamp() { return tps; }
#define ERR(...) do { printf("\n[%.3f us] TB: ", tps / 1e6); printf(__VA_ARGS__); printf("\n"); if (++errors > 20) { printf("too many errors\n"); exit(1); } } while (0)
static uint64_t rng = 88172645463325252ull;
static uint64_t rnd() { rng ^= rng << 13; rng ^= rng >> 7; rng ^= rng << 17; return rng; }

// ---------------------------------------------------------------- DDR memory: 4 GiB, answers in order like the controller of the FPGA
struct Mem {
  static constexpr uint64_t SIZE = 1ull << 32;
  uint8_t* m; int lat = 40, stall = 20;                                        // clocks; percent of clocks without ready or data
  struct Rd { uint64_t addr, due; unsigned len, id, burst, beat; };
  struct Wr { uint64_t addr; unsigned len, id, beat; };
  std::deque<Rd> rq; std::deque<Wr> wq; std::deque<std::pair<unsigned, uint64_t>> bq;
  struct W { uint32_t d[4]; uint16_t strb; bool last; }; std::deque<W> wd;
  uint64_t cyc = 0, bytes[4] = {}, wbytes[4] = {}, busy = 0, max_open = 0;
  Mem() { m = (uint8_t*)mmap(nullptr, SIZE, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON | MAP_NORESERVE, -1, 0); if (m == MAP_FAILED) { perror("mmap"); exit(2); } }
  static uint64_t beat(uint64_t a, unsigned len, unsigned burst, unsigned n) {
    if (burst != 2) return a + 16 * n;
    uint64_t sz = 16 * (len + 1), lo = a & ~(sz - 1); return lo | ((a + 16 * n) & (sz - 1));
  }
  void addr_ok(const char* w, uint64_t a, unsigned len, unsigned burst) {
    if (a & 15) ERR("%s address %llx is not aligned", w, (unsigned long long)a);
    if (a >= SIZE) ERR("%s address %llx is outside of the memory", w, (unsigned long long)a);
    if (burst != 1 && burst != 2) ERR("%s burst type %u", w, burst);
    if (burst == 2 && len != 1 && len != 3 && len != 7 && len != 15) ERR("%s wrapped burst of %u beats", w, len + 1);
    if (burst == 1 && (a >> 12) != ((a + 16 * len) >> 12)) ERR("%s burst crosses 4 KiB at %llx", w, (unsigned long long)a);
  }
  // values in front of the clock edge
  bool ar, aw, w, r, b; Rd nr; Wr nw; W nd;
  void before() {
    ar = t->m_arvalid && t->m_arready; aw = t->m_awvalid && t->m_awready; w = t->m_wvalid && t->m_wready; r = t->m_rvalid && t->m_rready; b = t->m_bvalid && t->m_bready;
    if (ar) nr = {t->m_araddr, cyc + lat + rnd() % 8, t->m_arlen, t->m_arid, t->m_arburst, 0};
    if (aw) nw = {t->m_awaddr, t->m_awlen, t->m_awid, 0};
    if (w) { for (int i = 0; i < 4; i++) nd.d[i] = t->m_wdata[i]; nd.strb = t->m_wstrb; nd.last = t->m_wlast; }
    if (aw && t->m_awburst != 1) ERR("write burst type %u", t->m_awburst);
  }
  void after() {
    cyc++;
    if (!t->mem_rst_n) { rq.clear(); wq.clear(); bq.clear(); wd.clear(); t->m_arready = t->m_awready = t->m_wready = 0; t->m_rvalid = t->m_bvalid = 0; return; }
    if (ar) { addr_ok("read", nr.addr, nr.len, nr.burst); rq.push_back(nr); bytes[nr.id >> 4 & 3] += 16 * (nr.len + 1); if (rq.size() > max_open) max_open = rq.size(); }
    if (aw) { addr_ok("write", nw.addr, nw.len, 1); wq.push_back(nw); }
    if (w) wd.push_back(nd);
    while (!wd.empty()) {                                                      // data may come in front of their address
      Wr* q = nullptr; for (auto& x : wq) if (x.beat <= x.len) { q = &x; break; }
      if (!q) break;
      W& d = wd.front(); uint64_t a = q->addr + 16 * q->beat;
      if (q->id & 0x40 && d.strb) ERR("write with an error has strobes");
      for (int i = 0; i < 16; i++) if (d.strb >> i & 1) { m[a + i] = (uint8_t)(d.d[i / 4] >> 8 * (i & 3)); wbytes[q->id >> 4 & 3]++; }
      if (d.last != (q->beat == q->len)) ERR("last is wrong in beat %u of %u", q->beat, q->len + 1);
      if (q->beat == q->len) bq.push_back({q->id, cyc + 10 + rnd() % 8});
      q->beat++; wd.pop_front();
      while (!wq.empty() && wq.front().beat > wq.front().len) wq.pop_front();
    }
    auto go = [&] { return (int)(rnd() % 100) >= stall; };
    if (r || !t->m_rvalid) {
      t->m_rvalid = 0;
      if (!rq.empty() && rq.front().due <= cyc && go()) {
        Rd& q = rq.front(); uint64_t a = beat(q.addr, q.len, q.burst, q.beat);
        memcpy(&t->m_rdata[0], m + a, 16); t->m_rid = q.id; t->m_rlast = q.beat == q.len; t->m_rvalid = 1; busy++;
        if (q.beat++ == q.len) rq.pop_front();
      }
    }
    if (b || !t->m_bvalid) {
      t->m_bvalid = 0;
      if (!bq.empty() && bq.front().second <= cyc && go()) { t->m_bvalid = 1; t->m_bid = bq.front().first; bq.pop_front(); }
    }
    t->m_arready = rq.size() < 32 && go(); t->m_awready = wq.size() < 16 && go(); t->m_wready = wd.size() < 16 && go();
  }
};
static Mem* mem;

// ---------------------------------------------------------------- UART: prints, and answers a question mark at the start of a line
struct Uart {
  int st = 0; int cnt = 0; unsigned sh = 0; std::string text, line; std::deque<uint8_t> in; int tst = 0, tcnt = 0; unsigned tsh = 0; bool echo = true;
  void clk() {
    int bit = 16 * (t->uart_div ? t->uart_div : 1);
    if (!t->rst_n) { st = 0; tst = 0; t->uart_rxd = 1; return; }
    if (st == 0) { if (!t->uart_txd) { st = 1; cnt = bit + bit / 2; sh = 0; } }
    else if (--cnt == 0) {
      if (st <= 8) { sh |= (unsigned)t->uart_txd << (st - 1); st++; cnt = bit; }
      else {
        if (!t->uart_txd) ERR("UART stop bit");
        st = 0; text.push_back((char)sh); if (echo) { putchar((int)sh); if (sh == '\n') fflush(stdout); }
        if (sh == '\n') { if (line.find("  ?") == 0) for (char c : std::string("Tessara")) in.push_back((uint8_t)c); line.clear(); } else if (sh != '\r') line.push_back((char)sh);
      }
    }
    if (tst == 0) { t->uart_rxd = 1; if (!in.empty()) { tsh = in.front() << 1 | 0x200; in.pop_front(); tst = 10; tcnt = bit; t->uart_rxd = 0; } }
    else if (--tcnt == 0) { tsh >>= 1; tcnt = bit; if (--tst) t->uart_rxd = tsh & 1; }
  }
} uart;

// ---------------------------------------------------------------- I2C slave with 256 registers at address 0x39
struct I2c {
  uint8_t reg[256] = {}, sh = 0, ptr = 0; bool scl = true, sda = true, drive = false; int n = -1; int phase = 0; bool rd = false, ack = false; int writes = 0;
  void clk() {
    bool c = t->scl_o, d = t->sda_o && !drive;
    if (scl && c && sda && !d) { n = 0; phase = 0; sh = 0; rd = false; ack = false; drive = false; }                 // START
    else if (scl && c && !sda && d) { n = -1; drive = false; }                                                        // STOP
    else if (n >= 0 && !scl && c) { if (n < 8) sh = (uint8_t)(sh << 1 | d); else if (rd && phase == 9 && d) n = -2; if (n >= 0) n++; }  // rising edge
    else if (n >= 0 && scl && !c) {                                                                                   // falling edge
      if (n == 8 && !(phase == 9)) {                                                                                  // a byte has come: answer
        bool ok = true;
        if (phase == 0) { ok = (sh >> 1) == 0x39; rd = sh & 1; phase = ok ? (rd ? 8 : 1) : -1; }
        else if (phase == 1) { ptr = sh; phase = 2; }
        else if (phase == 2) { reg[ptr++] = sh; writes++; }
        drive = ok;
      } else if (n == 8) drive = false;                                                                               // the master answers
      else if (n == 9) { drive = false; n = 0; sh = 0; if (phase == -1) n = -1; if (phase == 8) phase = 9; if (phase == 9) { drive = !(reg[ptr] >> 7); } }
      else if (phase == 9) drive = !(reg[ptr] >> (7 - n) & 1);
      if (phase == 9 && n == 8) ptr++;
    }
    scl = c; sda = t->sda_o && !drive; t->scl_i = c; t->sda_i = sda;
  }
} i2c;

// ---------------------------------------------------------------- video: measures the timing and keeps the last picture
struct Video {
  std::vector<uint32_t> cur, last; int x = 0, w = 0, rows = 0, lw = 0, lh = 0, frames = 0; bool de = false, hs = false, vs = false; long hp = 0, hw = 0, since_h = -1; int vl = -1, vw = 0;
  void clk() {
    if (!t->pix_rst_n) { cur.clear(); x = rows = 0; since_h = -1; vl = -1; de = hs = vs = false; return; }
    if (since_h >= 0) since_h++;
    bool h = t->vid_hsync, v = t->vid_vsync, d = t->vid_de;
    if (d) { cur.push_back(t->vid_rgb); x++; } else if (de) { if (rows && x != w) ERR("row %d has %d pixels, not %d", rows, x, w); w = x; x = 0; rows++; }
    if (!d && t->vid_rgb) ERR("colour in the blanking");
    if (h && !hs) {
      if (since_h > 0 && vl >= 0) { long want = t->tim[0] + t->tim[1] + t->tim[2] + t->tim[3]; if (since_h != want) ERR("hsync period %ld, not %ld", since_h, want); }
      since_h = 0; if (vl >= 0) vl++;
    }
    if (!h && hs && vl >= 0 && since_h != t->tim[2]) ERR("hsync width %ld", since_h);
    if (v != vs && !(h && !hs)) ERR("vsync changes without hsync");
    if (v && !vs) {
      int want = t->tim[4] + t->tim[5] + t->tim[6] + t->tim[7];
      if (vl >= 0) {
        if (vl != want) ERR("%d rows between two vsync, not %d", vl, want);
        if (rows != t->tim[4] || w != t->tim[0]) ERR("picture of %d x %d", w, rows);
        last.swap(cur); lw = w; lh = rows; frames++;
      }
      cur.clear(); rows = 0; vl = 0;
    }
    if (!v && vs && vl != t->tim[6]) ERR("vsync has %d rows", vl);
    de = d; hs = h; vs = v;
  }
  void compare() {                                                             // the last picture against the memory
    if (!frames) { ERR("no picture"); return; }
    long bad = 0, lit = 0;
    for (int y = 0; y < lh; y++) for (int i = 0; i < lw; i++) {
      int bpp = t->fb_fmt == 2 ? 2 : 4; uint32_t p = 0; memcpy(&p, mem->m + ((t->fb_addr & 0x7fffffff) + (uint64_t)y * t->fb_stride + i * bpp), bpp);
      auto x5 = [](uint32_t c) { return c << 3 | c >> 2; }; auto x6 = [](uint32_t c) { return c << 2 | c >> 4; };
      uint32_t c = t->fb_fmt == 0 ? p >> 8 : t->fb_fmt == 1 ? (p >> 8 & 255) << 16 | (p >> 16 & 255) << 8 | p >> 24 : t->fb_fmt == 2 ? x5(p >> 11) << 16 | x6(p >> 5 & 63) << 8 | x5(p & 31) : p & 0xffffff;
      bad += c != last[(size_t)y * lw + i]; lit += c != 0;
    }
    printf("TB: %d pictures of %d x %d, %ld pixels differ from the memory, %ld are not black\n", frames, lw, lh, bad, lit);
    if (bad || !lit) ERR("wrong picture");
  }
  void save(const char* f) { FILE* o = fopen(f, "wb"); if (!o) { perror(f); return; } fprintf(o, "P6 %d %d 255\n", lw, lh); for (uint32_t c : last) { fputc(c >> 16, o); fputc(c >> 8, o); fputc(c, o); } fclose(o); }
} video;

// ---------------------------------------------------------------- JTAG: remote bitbang protocol of OpenOCD
struct Jtag {
  static const int DIV = 12;                                                   // clocks for each character: TCK = clk / 24
  int lfd = -1, fd = -1; std::string in; size_t at = 0; bool quit = false;
  void open(int port) {
    sockaddr_in a{}; a.sin_family = AF_INET; a.sin_port = htons((uint16_t)port); a.sin_addr.s_addr = htonl(INADDR_LOOPBACK); socklen_t n = sizeof a; int one = 1;
    lfd = socket(AF_INET, SOCK_STREAM, 0); setsockopt(lfd, SOL_SOCKET, SO_REUSEADDR, &one, sizeof one);
    if (lfd < 0 || bind(lfd, (sockaddr*)&a, sizeof a) || listen(lfd, 1)) { perror("jtag"); exit(2); }
    getsockname(lfd, (sockaddr*)&a, &n); printf("jtag: remote bitbang on port %d\n", ntohs(a.sin_port)); fflush(stdout);
  }
  void step() {                                                                // time stands still until the next character comes
    if (lfd < 0 || quit) return;
    if (fd < 0) { fd = accept(lfd, nullptr, nullptr); if (fd < 0) return; int one = 1; setsockopt(fd, IPPROTO_TCP, TCP_NODELAY, &one, sizeof one); }
    if (at == in.size()) { char b[4096]; ssize_t n = read(fd, b, sizeof b); if (n <= 0) { quit = true; return; } in.assign(b, (size_t)n); at = 0; }
    char c = in[at++];
    if (c >= '0' && c <= '7') { int v = c - '0'; t->jtag_tck = v >> 2 & 1; t->jtag_tms = v >> 1 & 1; t->jtag_tdi = v & 1; }
    else if (c == 'R') { char o = t->jtag_tdo ? '1' : '0'; if (write(fd, &o, 1) != 1) quit = true; }
    else if (c >= 'r' && c <= 'u') t->jtag_trst_n = !((c - 'r') >> 1 & 1);
    else if (c == 'Q') quit = true;
  }
} jtag;

int main(int argc, char** argv) {
  VerilatedContext ctx; ctx.commandArgs(argc, argv);
  double T[4] = {20000, 10000, 3333, 6734}; double limit_us = 200000; std::string ppm, wave; int port = -1; int lat = 40, stall = 20; double wf = 0; bool nopic = false; long pcs = 0; std::deque<std::string> ring;
  for (int i = 1; i < argc; i++) {
    std::string a = argv[i]; auto nx = [&] { return i + 1 < argc ? argv[++i] : (char*)"0"; };
    if (a == "--clk") T[0] = 1e6 / atof(nx()); else if (a == "--gpu") T[1] = 1e6 / atof(nx()); else if (a == "--mem") T[2] = 1e6 / atof(nx()); else if (a == "--pix") T[3] = 1e6 / atof(nx());
    else if (a == "--lat") lat = atoi(nx()); else if (a == "--stall") stall = atoi(nx()); else if (a == "--seed") rng ^= strtoull(nx(), nullptr, 0) * 0x9E3779B97F4A7C15ull; else if (a == "--limit") limit_us = atof(nx());
    else if (a == "--ppm") ppm = nx(); else if (a == "--jtag") port = atoi(nx()); else if (a == "--wave") wave = nx(); else if (a == "--wave-from") wf = atof(nx()); else if (a == "--no-picture") nopic = true; else if (a == "--pc") pcs = atol(nx()); else if (a[0] == '+') ;
    else { printf("options: --clk --gpu --mem --pix MHz  --lat clocks  --stall percent  --seed n  --limit us  --ppm file  --jtag port  --wave file.fst  --wave-from us  --no-picture  --pc n (last n instructions)  +verilator+...\n"); return a == "--help" ? 0 : 2; }
  }
  t = new Vtb_soc{&ctx}; mem = new Mem; mem->lat = lat; mem->stall = stall;
#ifdef TRACE
  VerilatedFstC* f = nullptr; if (!wave.empty()) { ctx.traceEverOn(true); f = new VerilatedFstC; t->trace(f, 99); f->open(wave.c_str()); }
#endif
  t->por_n = 0; t->mem_rst_n = 0; t->uart_rxd = 1; t->scl_i = t->sda_i = 1; t->jtag_trst_n = 1; t->jtag_tms = 1; t->jtag_tck = t->jtag_tdi = 0;
  if (port >= 0) jtag.open(port);
  double nx[4]; bool v[4] = {}; for (int i = 0; i < 4; i++) nx[i] = T[i] * (0.5 + 0.1 * i);
  uint64_t cyc = 0; double t0 = -1; int jdiv = 0;
  while (!ctx.gotFinish() && !t->halted && tps < limit_us * 1e6 && !(jtag.quit)) {
    int k = 0; for (int i = 1; i < 4; i++) if (nx[i] < nx[k]) k = i;
    tps = nx[k]; ctx.time((uint64_t)tps); nx[k] += T[k] / 2; v[k] = !v[k];
    bool up = v[k];
    if (k == 2 && up) mem->before();
    (k == 0 ? t->clk : k == 1 ? t->gpu_clk : k == 2 ? t->mem_clk : t->pix_clk) = v[k];
    t->eval();
    if (up) {
      if (k == 0 && pcs) {
        char b[96];
        for (int i = 0; i < 4; i++) if (t->c_v >> i & 1) { snprintf(b, sizeof b, "%10.3f us  %010llx  %08x", tps / 1e6, (unsigned long long)t->c_pc[i], t->c_inst[i]); ring.push_back(b); }
        if (t->tr_v) { snprintf(b, sizeof b, "%10.3f us  trap %x at %010llx", tps / 1e6, t->tr_cause, (unsigned long long)t->tr_epc); ring.push_back(b); }
        while ((long)ring.size() > pcs) ring.pop_front();
      }
      if (k == 0) { cyc++; uart.clk(); i2c.clk(); if (port >= 0 && ++jdiv == Jtag::DIV) { jdiv = 0; if (t->por_n) jtag.step(); } }
      if (k == 2) { mem->after(); if (mem->cyc == 30) t->mem_rst_n = 1; if (mem->cyc == 60) t->por_n = 1; }
      if (k == 3) video.clk();
      if (t0 < 0 && t->rst_n) t0 = tps;
      t->eval();
    }
#ifdef TRACE
    if (f && tps >= wf * 1e6) f->dump((uint64_t)tps);
#endif
  }
  t->final();
#ifdef TRACE
  if (f) f->close();
#endif
  for (auto& x : ring) puts(x.c_str());
  printf("\nTB: %.1f us, %llu clocks of the CPU, %llu instructions since the last reset; memory reads CPU %llu, GPU %llu, display %llu KiB; writes CPU %llu, GPU %llu KiB; %llu reads open at once\n", tps / 1e6, (unsigned long long)cyc,
         (unsigned long long)t->minst, (unsigned long long)mem->bytes[0] >> 10, (unsigned long long)mem->bytes[1] >> 10, (unsigned long long)mem->bytes[2] >> 10, (unsigned long long)mem->wbytes[0] >> 10, (unsigned long long)mem->wbytes[1] >> 10, (unsigned long long)mem->max_open);
  if (port < 0) {
    if (!t->halted) ERR("the program has not ended");
    if (t->failed) ERR("the program reports an error");
    if (uart.text.find("READY") == std::string::npos) ERR("no READY");
    if (!nopic) { video.compare(); if (i2c.reg[0x41] != 0x10 || i2c.reg[0xAF] != 0x06) ERR("HDMI transmitter is not set up (%d writes)", i2c.writes); }
    if (!ppm.empty()) video.save(ppm.c_str());
  }
  printf(errors ? "FAIL\n" : "PASS\n");
  return errors != 0;
}
