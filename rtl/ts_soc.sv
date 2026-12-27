// ============================================================================
// ts_soc : the Tessara SoC, without anything that belongs to one FPGA or board
//
//   Tessara-RV64 (4 issues) --128-- ts_cpu_bus --+-- boot memory
//                                                +-- devices: system control, CLINT, PLIC, UART, I2C, display, GPU registers
//                                                +-- ts_mem_cdc --+
//   Tessara-VG ------------128---- ts_mem_cdc --------------------+-- ts_mem_arb --128-- AXI4 port of the DDR controller
//   ts_display ------------128------------------------------------+
//
// Clocks: clk (CPU and devices), gpu_clk, mem_clk (from the DDR controller), pix_clk.  They need no relation to each other.
// Address map, and how CPU, GPU and display share memory: ts_pkg.sv.
//
// The sizes of CPU and GPU are macros of the two submodules, LV_* and VG_*, and TS_GPU: see docs/soc.md and fpga/config.
// This file has to be compiled with +define+LV_ISSUE=4, and says so if it is not.
// ============================================================================
module ts_soc
  import ts_pkg::*;
#(
    parameter int unsigned   CORE_HZ    = 50_000_000,
    parameter logic [AW-1:0] DRAM_BYTES = 40'h1_0000_0000,  // up to 16 GiB; GPU and display reach the first 2 GiB
    parameter int unsigned   BOOT_BYTES = 65536,
    parameter                BOOT_INIT  = "",
    parameter bit            SIM        = 1'b0,
    parameter bit            GPU        = OPT_GPU           // 0: without Tessara-VG, its registers answer with an error
) (
    input  logic            clk,
    input  logic            gpu_clk,
    input  logic            mem_clk,
    input  logic            pix_clk,
    output logic            pix_sel,     // 0: 148.5 MHz, 1: 74.25 MHz
    input  logic            por_n,       // asynchronous: high when all clocks run and the DDR memory is ready
    input  logic            mem_rst_n,   // reset of the DDR controller's AXI port, in mem_clk
    // DDR controller, mem_clk: INCR and WRAP bursts, always 16 bytes per beat
    output logic            m_arvalid,
    input  logic            m_arready,
    output logic [ MAW-1:0] m_araddr,
    output logic [ MIW-1:0] m_arid,
    output logic [     7:0] m_arlen,
    output logic [     1:0] m_arburst,
    input  logic            m_rvalid,
    output logic            m_rready,
    input  logic [  DW-1:0] m_rdata,
    input  logic [ MIW-1:0] m_rid,
    input  logic [     1:0] m_rresp,
    input  logic            m_rlast,
    output logic            m_awvalid,
    input  logic            m_awready,
    output logic [ MAW-1:0] m_awaddr,
    output logic [ MIW-1:0] m_awid,
    output logic [     7:0] m_awlen,
    output logic [     1:0] m_awburst,
    output logic            m_wvalid,
    input  logic            m_wready,
    output logic [  DW-1:0] m_wdata,
    output logic [DW/8-1:0] m_wstrb,
    output logic            m_wlast,
    input  logic            m_bvalid,
    output logic            m_bready,
    input  logic [ MIW-1:0] m_bid,
    input  logic [     1:0] m_bresp,
    // picture for the HDMI transmitter, pix_clk
    output logic            vid_de,
    output logic            vid_hsync,
    output logic            vid_vsync,
    output logic [    23:0] vid_rgb,     // red in 23:16
    // I2C of the HDMI transmitter; 0 pulls low
    input  logic            scl_i,
    output logic            scl_o,
    input  logic            sda_i,
    output logic            sda_o,
    input  logic            hdmi_irq,    // interrupt of the transmitter, active high, asynchronous
    output logic            uart_txd,
    input  logic            uart_rxd,
    // debugger; TCK at most a twentieth of clk
    input  logic            jtag_tck,
    input  logic            jtag_tms,
    input  logic            jtag_tdi,
    input  logic            jtag_trst_n,
    output logic            jtag_tdo,
    output logic            jtag_tdo_oe,
    output logic            halted,      // software has stopped the system
    output logic            failed,      // .. with an error
    output logic            cpu_idle     // the CPU waits for an interrupt
);
  localparam logic [AW-1:0] BOOT_BASE = 40'h8000_0000 + DRAM_BYTES;
  localparam logic [AW-1:0] CACHE_END = BOOT_BASE + AW'(BOOT_BYTES);
  if (lv_pkg::DW != 4) begin : g_issue
    $error("ts_soc: Tessara-RV64 is not built for 4 issues, compile with +define+LV_ISSUE=4");
  end
  if (lv_pkg::PAW != AW || lv_pkg::AXI_DW != DW || lv_pkg::AXI_IDW != IW) begin : g_bus
    $error("ts_soc: the bus of Tessara-RV64 has changed");
  end

  // ============================================================ resets
  logic sys_n, por_c_n, rst_n, gpu_rst_n, m_rst_n, p_rst_n, halt_c, halt_m, idle_m, ndmreset, sw_rst;
  ts_reset u_reset (
      .clk,
      .por_n,
      .req     (ndmreset | sw_rst),
      .mem_halt(halt_c),
      .mem_idle(idle_m),
      .por_c_n,
      .sys_n
  );
  // every clock leaves the reset on its own; the CPU is the last one, so its first request finds all others ready
  ts_rst_sync u_rg (.clk(gpu_clk), .arst_n(sys_n), .rst_n(gpu_rst_n));
  ts_rst_sync u_rm (.clk(mem_clk), .arst_n(sys_n), .rst_n(m_rst_n));
  ts_rst_sync u_rp (.clk(pix_clk), .arst_n(sys_n), .rst_n(p_rst_n));
  ts_rst_sync u_rc (.clk, .arst_n(sys_n), .rst_n);
  logic [4:0] late;
  logic cpu_rst_n;
  always_ff @(posedge clk or negedge rst_n)
    if (!rst_n) {cpu_rst_n, late} <= '0;
    else {cpu_rst_n, late} <= {cpu_rst_n | (&late), late + 5'(~(&late))};
  ts_sync #(1'b1) u_h (.clk(mem_clk), .rst_n(mem_rst_n), .d(halt_c), .q(halt_m));

  // ============================================================ CPU
  logic c_arv, c_arr, c_rv, c_rr, c_awv, c_awr, c_wv, c_wr, c_bv, c_br;
  logic [AW-1:0] c_ara, c_awa;
  logic [IW-1:0] c_arid, c_awid;
  logic [7:0] c_arl, c_awl;
  logic [2:0] c_ars, c_aws;
  logic [1:0] c_arb, c_awb;
  r_t c_r;
  w_t c_w;
  b_t c_b;
  logic [63:0] mtime;
  logic msip, mtip, meip, seip;
  lv_top u_cpu (
      .clk,
      .rst_n      (cpu_rst_n),
      .boot_pc    (BOOT_BASE),
      .dram_end   (CACHE_END),
      .mtime,
      .irq_msip   (msip),
      .irq_mtip   (mtip),
      .irq_meip   (meip),
      .irq_seip   (seip),
      .wfi_idle   (cpu_idle),
      .dbg_rst_n  (por_c_n),
      .jtag_tck,
      .jtag_tms,
      .jtag_tdi,
      .jtag_trst_n,
      .jtag_tdo,
      .jtag_tdo_oe,
      .ndmreset,
      .dbg_clk_req(),
      .m_arvalid  (c_arv),
      .m_arready  (c_arr),
      .m_araddr   (c_ara),
      .m_arid     (c_arid),
      .m_arlen    (c_arl),
      .m_arsize   (c_ars),
      .m_arburst  (c_arb),
      .m_rvalid   (c_rv),
      .m_rready   (c_rr),
      .m_rdata    (c_r.data),
      .m_rid      (c_r.id),
      .m_rresp    (c_r.resp),
      .m_rlast    (c_r.last),
      .m_awvalid  (c_awv),
      .m_awready  (c_awr),
      .m_awaddr   (c_awa),
      .m_awid     (c_awid),
      .m_awlen    (c_awl),
      .m_awsize   (c_aws),
      .m_awburst  (c_awb),
      .m_wvalid   (c_wv),
      .m_wready   (c_wr),
      .m_wdata    (c_w.data),
      .m_wstrb    (c_w.strb),
      .m_wlast    (c_w.last),
      .m_bvalid   (c_bv),
      .m_bready   (c_br),
      .m_bid      (c_b.id),
      .m_bresp    (c_b.resp)
  );

  // ============================================================ memory and boot memory
  logic [1:0] x_arv, x_arr, x_rv, x_rr, x_awv, x_awr, x_wv, x_wr, x_bv, x_br;
  ax_t x_ar, x_aw;
  r_t [1:0] x_r;
  w_t x_w;
  b_t [1:0] x_b;
  reg_req_t dev;
  logic [NS-1:0] dev_sel;
  reg_rsp_t [NS-1:0] dev_rsp;
  ts_cpu_bus #(
      .DRAM_BYTES(DRAM_BYTES),
      .BOOT_BASE (BOOT_BASE),
      .BOOT_BYTES(AW'(BOOT_BYTES))
  ) u_bus (
      .clk,
      .rst_n,
      .s_arvalid(c_arv),
      .s_arready(c_arr),
      .s_araddr (c_ara),
      .s_arid   (c_arid),
      .s_arlen  (c_arl),
      .s_arsize (c_ars),
      .s_arburst(c_arb),
      .s_rvalid (c_rv),
      .s_rready (c_rr),
      .s_r      (c_r),
      .s_awvalid(c_awv),
      .s_awready(c_awr),
      .s_awaddr (c_awa),
      .s_awid   (c_awid),
      .s_awlen  (c_awl),
      .s_awsize (c_aws),
      .s_awburst(c_awb),
      .s_wvalid (c_wv),
      .s_wready (c_wr),
      .s_w      (c_w),
      .s_bvalid (c_bv),
      .s_bready (c_br),
      .s_b      (c_b),
      .m_arvalid(x_arv),
      .m_arready(x_arr),
      .m_ar     (x_ar),
      .m_rvalid (x_rv),
      .m_rready (x_rr),
      .m_r      (x_r),
      .m_awvalid(x_awv),
      .m_awready(x_awr),
      .m_aw     (x_aw),
      .m_wvalid (x_wv),
      .m_wready (x_wr),
      .m_w      (x_w),
      .m_bvalid (x_bv),
      .m_bready (x_br),
      .m_b      (x_b),
      .dev,
      .dev_sel,
      .dev_rsp
  );
  ts_bootmem #(
      .BYTES(BOOT_BYTES),
      .INIT (BOOT_INIT)
  ) u_boot (
      .clk,
      .rst_n,
      .arvalid(x_arv[1]),
      .arready(x_arr[1]),
      .ar     (x_ar),
      .rvalid (x_rv[1]),
      .rready (x_rr[1]),
      .r      (x_r[1]),
      .awvalid(x_awv[1]),
      .awready(x_awr[1]),
      .aw     (x_aw),
      .wvalid (x_wv[1]),
      .wready (x_wr[1]),
      .w      (x_w),
      .bvalid (x_bv[1]),
      .bready (x_br[1]),
      .b      (x_b[1])
  );

  // the masters in the clock of the memory
  logic [NM-1:0] a_arv, a_arr, a_rv, a_awv, a_awr, a_wv, a_wr, a_bv, a_br;
  ax_t [NM-1:0] a_ar, a_aw;
  w_t [NM-1:0] a_w;
  r_t a_r;
  b_t a_b;
  ts_mem_cdc #(
      .RD  (64),
      .WD  (32),
      .BMAX(4)
  ) u_cc (
      .s_clk    (clk),
      .s_rst_n  (rst_n),
      .s_arvalid(x_arv[0]),
      .s_arready(x_arr[0]),
      .s_ar     (x_ar),
      .s_rvalid (x_rv[0]),
      .s_rready (x_rr[0]),
      .s_r      (x_r[0]),
      .s_awvalid(x_awv[0]),
      .s_awready(x_awr[0]),
      .s_aw     (x_aw),
      .s_wvalid (x_wv[0]),
      .s_wready (x_wr[0]),
      .s_w      (x_w),
      .s_bvalid (x_bv[0]),
      .s_bready (x_br[0]),
      .s_b      (x_b[0]),
      .m_clk    (mem_clk),
      .m_rst_n,
      .m_arvalid(a_arv[M_CPU]),
      .m_arready(a_arr[M_CPU]),
      .m_ar     (a_ar[M_CPU]),
      .m_rvalid (a_rv[M_CPU]),
      .m_r      (a_r),
      .m_awvalid(a_awv[M_CPU]),
      .m_awready(a_awr[M_CPU]),
      .m_aw     (a_aw[M_CPU]),
      .m_wvalid (a_wv[M_CPU]),
      .m_wready (a_wr[M_CPU]),
      .m_w      (a_w[M_CPU]),
      .m_bvalid (a_bv[M_CPU]),
      .m_bready (a_br[M_CPU]),
      .m_b      (a_b)
  );

  // ============================================================ GPU
  logic g_irq;  // from a flip-flop: it crosses to clk
  if (GPU) begin : g_gpu
    logic irq_g;
    always_ff @(posedge gpu_clk or negedge gpu_rst_n)
      if (!gpu_rst_n) g_irq <= 1'b0;
      else g_irq <= irq_g;
    logic g_awv, g_awr, g_wv, g_wr, g_bv, g_arv, g_arr, g_rv;
    logic [14:0] g_a;
    logic [31:0] g_wd, g_rd;
    logic [1:0] g_br, g_rr;
    ts_reg2lite u_gr (
        .clk,
        .rst_n,
        .sel      (dev_sel[S_GPU]),
        .req      (dev),
        .rsp      (dev_rsp[S_GPU]),
        .m_clk    (gpu_clk),
        .m_rst_n  (gpu_rst_n),
        .m_awvalid(g_awv),
        .m_awready(g_awr),
        .m_wvalid (g_wv),
        .m_wready (g_wr),
        .m_addr   (g_a),
        .m_wdata  (g_wd),
        .m_bvalid (g_bv),
        .m_bresp  (g_br),
        .m_arvalid(g_arv),
        .m_arready(g_arr),
        .m_rvalid (g_rv),
        .m_rdata  (g_rd),
        .m_rresp  (g_rr)
    );
    logic v_arv, v_arr, v_rv, v_rr, v_awv, v_awr, v_wv, v_wr, v_bv, v_br;
    logic [31:0] v_ara, v_awa;
    logic [3:0] v_arid, v_awid;
    logic [7:0] v_arl, v_awl;
    logic [1:0] v_arb, v_awb;
    r_t v_r;
    w_t v_w;
    b_t v_b;
    vg_top u_gpu (
        .clk      (gpu_clk),
        .rst_n    (gpu_rst_n),
        .s_awvalid(g_awv),
        .s_awready(g_awr),
        .s_awaddr (g_a),
        .s_wvalid (g_wv),
        .s_wready (g_wr),
        .s_wdata  (g_wd),
        .s_wstrb  ('1),
        .s_bvalid (g_bv),
        .s_bready (1'b1),
        .s_bresp  (g_br),
        .s_arvalid(g_arv),
        .s_arready(g_arr),
        .s_araddr (g_a),
        .s_rvalid (g_rv),
        .s_rready (1'b1),
        .s_rdata  (g_rd),
        .s_rresp  (g_rr),
        .irq      (irq_g),
        .m_arvalid(v_arv),
        .m_arready(v_arr),
        .m_araddr (v_ara),
        .m_arid   (v_arid),
        .m_arlen  (v_arl),
        .m_arsize (),
        .m_arburst(v_arb),
        .m_rvalid (v_rv),
        .m_rready (v_rr),
        .m_rdata  (v_r.data),
        .m_rid    (v_r.id),
        .m_rlast  (v_r.last),
        .m_rresp  (v_r.resp),
        .m_awvalid(v_awv),
        .m_awready(v_awr),
        .m_awaddr (v_awa),
        .m_awid   (v_awid),
        .m_awlen  (v_awl),
        .m_awsize (),
        .m_awburst(v_awb),
        .m_wvalid (v_wv),
        .m_wready (v_wr),
        .m_wdata  (v_w.data),
        .m_wstrb  (v_w.strb),
        .m_wlast  (v_w.last),
        .m_bvalid (v_bv),
        .m_bready (v_br),
        .m_bid    (v_b.id),
        .m_bresp  (v_b.resp)
    );
    // Bit 31 does not count.  Addresses below 0x4000_0000 are devices for the CPU, and most likely a pointer that was never set: the
    // GPU gets an error and stops instead of writing over the kernel.
    function automatic ax_t gpu_ax(input logic [31:0] a, input logic [3:0] id, input logic [7:0] len, input logic [1:0] burst);
      gpu_ax = '{err: a < 32'h4000_0000 || {9'd0, a[30:0]} >= DRAM_BYTES, addr: {3'd0, a[30:0]}, id: id, len: len, burst: burst};
    endfunction
    ts_mem_cdc #(
        .RD  (128),
        .WD  (32),
        .BMAX(8)
    ) u_cg (
        .s_clk    (gpu_clk),
        .s_rst_n  (gpu_rst_n),
        .s_arvalid(v_arv),
        .s_arready(v_arr),
        .s_ar     (gpu_ax(v_ara, v_arid, v_arl, v_arb)),
        .s_rvalid (v_rv),
        .s_rready (v_rr),
        .s_r      (v_r),
        .s_awvalid(v_awv),
        .s_awready(v_awr),
        .s_aw     (gpu_ax(v_awa, v_awid, v_awl, v_awb)),
        .s_wvalid (v_wv),
        .s_wready (v_wr),
        .s_w      (v_w),
        .s_bvalid (v_bv),
        .s_bready (v_br),
        .s_b      (v_b),
        .m_clk    (mem_clk),
        .m_rst_n,
        .m_arvalid(a_arv[M_GPU]),
        .m_arready(a_arr[M_GPU]),
        .m_ar     (a_ar[M_GPU]),
        .m_rvalid (a_rv[M_GPU]),
        .m_r      (a_r),
        .m_awvalid(a_awv[M_GPU]),
        .m_awready(a_awr[M_GPU]),
        .m_aw     (a_aw[M_GPU]),
        .m_wvalid (a_wv[M_GPU]),
        .m_wready (a_wr[M_GPU]),
        .m_w      (a_w[M_GPU]),
        .m_bvalid (a_bv[M_GPU]),
        .m_bready (a_br[M_GPU]),
        .m_b      (a_b)
    );
  end else begin : g_none
    assign dev_rsp[S_GPU] = '{ready: 1'b1, err: 1'b1, rdata: '0};
    assign g_irq          = 1'b0;
    assign a_arv[M_GPU]   = 1'b0;
    assign a_ar[M_GPU]    = '0;
    assign a_awv[M_GPU]   = 1'b0;
    assign a_aw[M_GPU]    = '0;
    assign a_wv[M_GPU]    = 1'b0;
    assign a_w[M_GPU]     = '0;
    assign a_br[M_GPU]    = 1'b1;
  end

  // ============================================================ display
  logic d_irq;
  ts_display #(
      .DRAM_BYTES(DRAM_BYTES)
  ) u_dsp (
      .clk,
      .rst_n,
      .sel      (dev_sel[S_DSP]),
      .req      (dev),
      .rsp      (dev_rsp[S_DSP]),
      .irq      (d_irq),
      .pclk_sel (pix_sel),
      .m_clk    (mem_clk),
      .m_rst_n,
      .m_arvalid(a_arv[M_DSP]),
      .m_arready(a_arr[M_DSP]),
      .m_ar     (a_ar[M_DSP]),
      .m_rvalid (a_rv[M_DSP]),
      .m_r      (a_r),
      .p_clk    (pix_clk),
      .p_rst_n,
      .de       (vid_de),
      .hsync    (vid_hsync),
      .vsync    (vid_vsync),
      .rgb      (vid_rgb)
  );
  assign a_awv[M_DSP] = 1'b0;
  assign a_aw[M_DSP]  = '0;
  assign a_wv[M_DSP]  = 1'b0;
  assign a_w[M_DSP]   = '0;
  assign a_br[M_DSP]  = 1'b1;

  // ============================================================ the port of the memory
  ts_mem_arb u_arb (
      .clk      (mem_clk),
      .rst_n    (mem_rst_n),
      .halt     (halt_m),
      .idle     (idle_m),
      .s_arvalid(a_arv),
      .s_arready(a_arr),
      .s_ar     (a_ar),
      .s_rvalid (a_rv),
      .s_r      (a_r),
      .s_awvalid(a_awv),
      .s_awready(a_awr),
      .s_aw     (a_aw),
      .s_wvalid (a_wv),
      .s_wready (a_wr),
      .s_w      (a_w),
      .s_bvalid (a_bv),
      .s_bready (a_br),
      .s_b      (a_b),
      .m_arvalid,
      .m_arready,
      .m_araddr,
      .m_arid,
      .m_arlen,
      .m_arburst,
      .m_rvalid,
      .m_rready,
      .m_rdata,
      .m_rid,
      .m_rresp,
      .m_rlast,
      .m_awvalid,
      .m_awready,
      .m_awaddr,
      .m_awid,
      .m_awlen,
      .m_awburst,
      .m_wvalid,
      .m_wready,
      .m_wdata,
      .m_wstrb,
      .m_wlast,
      .m_bvalid,
      .m_bready,
      .m_bid,
      .m_bresp
  );

  // ============================================================ devices
  ts_sysctl #(
      .GPU     (GPU),
      .CORE_HZ (CORE_HZ),
      .DRAM_MIB(int'(DRAM_BYTES >> 20)),
      .SIM     (SIM)
  ) u_sys (
      .clk,
      .rst_n,
      .sel    (dev_sel[S_SYS]),
      .req    (dev),
      .rsp    (dev_rsp[S_SYS]),
      .halted,
      .failed,
      .rst_req(sw_rst)
  );
  ts_clint #(
      .CORE_HZ(CORE_HZ)
  ) u_clint (
      .clk,
      .rst_n,
      .sel(dev_sel[S_CLINT]),
      .req(dev),
      .rsp(dev_rsp[S_CLINT]),
      .mtime,
      .msip,
      .mtip
  );
  logic [NIRQ:1] irq;
  logic g_irq_c, h_irq_c, u_irq, i_irq;
  ts_sync u_gi (.clk, .rst_n, .d(g_irq), .q(g_irq_c));
  ts_sync u_hi (.clk, .rst_n, .d(hdmi_irq), .q(h_irq_c));
  always_comb begin
    irq           = '0;
    irq[IRQ_GPU]  = g_irq_c;
    irq[IRQ_DSP]  = d_irq;
    irq[IRQ_I2C]  = i_irq;
    irq[IRQ_HDMI] = h_irq_c;
    irq[IRQ_UART] = u_irq;
  end
  ts_plic u_plic (
      .clk,
      .rst_n,
      .irq,
      .sel (dev_sel[S_PLIC]),
      .req (dev),
      .rsp (dev_rsp[S_PLIC]),
      .meip,
      .seip
  );
  ts_uart u_uart (
      .clk,
      .rst_n,
      .sel(dev_sel[S_UART]),
      .req(dev),
      .rsp(dev_rsp[S_UART]),
      .irq(u_irq),
      .txd(uart_txd),
      .rxd(uart_rxd)
  );
  ts_i2c u_i2c (
      .clk,
      .rst_n,
      .sel(dev_sel[S_I2C]),
      .req(dev),
      .rsp(dev_rsp[S_I2C]),
      .irq(i_irq),
      .scl_i,
      .scl_o,
      .sda_i,
      .sda_o
  );
endmodule
