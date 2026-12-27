// ============================================================================
// top : the Tessara SoC on an XCKU15P-FFVE1517, module ALINX ACKU15 (board AXKU15)
//
//   DDR4      64 bits, 4 GiB, DDR4-2400: IP ddr4_0, made by build.tcl
//   clocks    200 MHz of the board -> DDR4 IP -> mem_clk 300 MHz -> 50 MHz CPU, 100 MHz GPU, 148.5 and 74.25 MHz pixels
//             (all 0.04 % faster, because the period of the memory is 833 ps)
//   HDMI      24 bits, DE, syncs and clock for a transmitter such as the ADV7511
//   JTAG      debugger of the CPU, not the JTAG of the FPGA; TCK up to 2.5 MHz
// ============================================================================
module top
  import ts_pkg::*;
(
    input  logic         sys_clk_p,        // 200 MHz
    input  logic         sys_clk_n,
    input  logic         sys_rst_n,        // button
    // DDR4
    output logic         c0_ddr4_act_n,
    output logic [ 16:0] c0_ddr4_adr,
    output logic [  1:0] c0_ddr4_ba,
    output logic [  0:0] c0_ddr4_bg,
    output logic [  0:0] c0_ddr4_cke,
    output logic [  0:0] c0_ddr4_odt,
    output logic [  0:0] c0_ddr4_cs_n,
    output logic [  0:0] c0_ddr4_ck_t,
    output logic [  0:0] c0_ddr4_ck_c,
    output logic         c0_ddr4_reset_n,
    inout  wire  [  7:0] c0_ddr4_dm_dbi_n,
    inout  wire  [ 63:0] c0_ddr4_dq,
    inout  wire  [  7:0] c0_ddr4_dqs_t,
    inout  wire  [  7:0] c0_ddr4_dqs_c,
    output logic         ddr4_par,         // parity is not used
    // HDMI transmitter
    output logic         hdmi_clk,
    output logic         hdmi_de,
    output logic         hdmi_hsync,
    output logic         hdmi_vsync,
    output logic [ 23:0] hdmi_d,           // red in 23:16, green, blue
    inout  wire          hdmi_scl,
    inout  wire          hdmi_sda,
    input  logic         hdmi_int_n,
    // others
    output logic         uart_txd,
    input  logic         uart_rxd,
    input  logic         jtag_tck,
    input  logic         jtag_tms,
    input  logic         jtag_tdi,
    input  logic         jtag_trst_n,
    output wire          jtag_tdo,
    output logic [  2:0] led               // memory ready, CPU active, software has reported an error
);
  // ============================================================ clocks
  logic mem_clk, mem_srst, calib;
  logic clk, clk_u, gpu_clk, gpu_u, fb1, lock1;
  logic pix_clk, p148, p74, fb2, lock2, pix_sel;
  MMCME4_BASE #(
      .CLKIN1_PERIOD   (3.332),
      .DIVCLK_DIVIDE   (1),
      .CLKFBOUT_MULT_F (4.0),   // 1200 MHz
      .CLKOUT0_DIVIDE_F(24.0),  // 50 MHz
      .CLKOUT1_DIVIDE  (12)     // 100 MHz
  ) u_mmcm_sys (
      .CLKIN1(mem_clk),
      .RST(mem_srst),
      .PWRDWN(1'b0),
      .CLKFBIN(fb1),
      .CLKFBOUT(fb1),
      .CLKFBOUTB(),
      .CLKOUT0(clk_u),
      .CLKOUT0B(),
      .CLKOUT1(gpu_u),
      .CLKOUT1B(),
      .CLKOUT2(),
      .CLKOUT2B(),
      .CLKOUT3(),
      .CLKOUT3B(),
      .CLKOUT4(),
      .CLKOUT5(),
      .CLKOUT6(),
      .LOCKED(lock1)
  );
  BUFG u_bufg_clk (.I(clk_u), .O(clk));
  BUFG u_bufg_gpu (.I(gpu_u), .O(gpu_clk));
  MMCME4_BASE #(
      .CLKIN1_PERIOD   (3.332),
      .DIVCLK_DIVIDE   (10),
      .CLKFBOUT_MULT_F (49.5),  // 1485 MHz
      .CLKOUT0_DIVIDE_F(10.0),  // 148.5 MHz
      .CLKOUT1_DIVIDE  (20)     // 74.25 MHz
  ) u_mmcm_pix (
      .CLKIN1(mem_clk),
      .RST(mem_srst),
      .PWRDWN(1'b0),
      .CLKFBIN(fb2),
      .CLKFBOUT(fb2),
      .CLKFBOUTB(),
      .CLKOUT0(p148),
      .CLKOUT0B(),
      .CLKOUT1(p74),
      .CLKOUT1B(),
      .CLKOUT2(),
      .CLKOUT2B(),
      .CLKOUT3(),
      .CLKOUT3B(),
      .CLKOUT4(),
      .CLKOUT5(),
      .CLKOUT6(),
      .LOCKED(lock2)
  );
  BUFGMUX_CTRL u_bufg_pix (.I0(p148), .I1(p74), .S(pix_sel), .O(pix_clk));

  // ============================================================ resets
  logic mem_rst_n, por_m;
  always_ff @(posedge mem_clk) begin
    mem_rst_n <= ~mem_srst;
    por_m     <= calib & ~mem_srst;
  end
  logic por_n;
  assign por_n = por_m & lock1 & lock2;  // asynchronous: ts_reset synchronizes its end

  // ============================================================ SoC
  logic m_arvalid, m_arready, m_rvalid, m_rready, m_rlast, m_awvalid, m_awready, m_wvalid, m_wready, m_wlast, m_bvalid, m_bready;
  logic [MAW-1:0] m_araddr, m_awaddr;
  logic [MIW-1:0] m_arid, m_awid, m_rid, m_bid;
  logic [7:0] m_arlen, m_awlen;
  logic [1:0] m_arburst, m_awburst, m_rresp, m_bresp;
  logic [DW-1:0] m_rdata, m_wdata;
  logic [DW/8-1:0] m_wstrb;
  logic vid_de, vid_hsync, vid_vsync;
  logic [23:0] vid_rgb;
  logic scl_i, scl_o, sda_i, sda_o, tdo, tdo_oe, halted, failed, cpu_idle;
  ts_soc #(
      .CORE_HZ   (50_000_000),
      .DRAM_BYTES(40'h1_0000_0000),
      .BOOT_INIT ("boot.hex")
  ) u_soc (
      .clk,
      .gpu_clk,
      .mem_clk,
      .pix_clk,
      .pix_sel,
      .por_n,
      .mem_rst_n,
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
      .m_bresp,
      .vid_de,
      .vid_hsync,
      .vid_vsync,
      .vid_rgb,
      .scl_i,
      .scl_o,
      .sda_i,
      .sda_o,
      .hdmi_irq   (~hdmi_int_n),
      .uart_txd,
      .uart_rxd,
      .jtag_tck,
      .jtag_tms,
      .jtag_tdi,
      .jtag_trst_n,
      .jtag_tdo   (tdo),
      .jtag_tdo_oe(tdo_oe),
      .halted,
      .failed,
      .cpu_idle
  );

  // ============================================================ DDR4
  ddr4_0 u_ddr4 (
      .c0_sys_clk_p             (sys_clk_p),
      .c0_sys_clk_n             (sys_clk_n),
      .sys_rst                  (~sys_rst_n),
      .c0_ddr4_act_n,
      .c0_ddr4_adr,
      .c0_ddr4_ba,
      .c0_ddr4_bg,
      .c0_ddr4_cke,
      .c0_ddr4_odt,
      .c0_ddr4_cs_n,
      .c0_ddr4_ck_t,
      .c0_ddr4_ck_c,
      .c0_ddr4_reset_n,
      .c0_ddr4_dm_dbi_n,
      .c0_ddr4_dq,
      .c0_ddr4_dqs_t,
      .c0_ddr4_dqs_c,
      .dbg_clk                  (),
      .dbg_bus                  (),
      .c0_ddr4_ui_clk           (mem_clk),
      .c0_ddr4_ui_clk_sync_rst  (mem_srst),
      .c0_init_calib_complete   (calib),
      .c0_ddr4_aresetn          (mem_rst_n),
      .c0_ddr4_s_axi_awid       (m_awid),
      .c0_ddr4_s_axi_awaddr     (m_awaddr[31:0]),
      .c0_ddr4_s_axi_awlen      (m_awlen),
      .c0_ddr4_s_axi_awsize     (3'd4),
      .c0_ddr4_s_axi_awburst    (m_awburst),
      .c0_ddr4_s_axi_awlock     (1'b0),
      .c0_ddr4_s_axi_awcache    (4'b0011),
      .c0_ddr4_s_axi_awprot     (3'b000),
      .c0_ddr4_s_axi_awqos      (4'd0),
      .c0_ddr4_s_axi_awvalid    (m_awvalid),
      .c0_ddr4_s_axi_awready    (m_awready),
      .c0_ddr4_s_axi_wdata      (m_wdata),
      .c0_ddr4_s_axi_wstrb      (m_wstrb),
      .c0_ddr4_s_axi_wlast      (m_wlast),
      .c0_ddr4_s_axi_wvalid     (m_wvalid),
      .c0_ddr4_s_axi_wready     (m_wready),
      .c0_ddr4_s_axi_bid        (m_bid),
      .c0_ddr4_s_axi_bresp      (m_bresp),
      .c0_ddr4_s_axi_bvalid     (m_bvalid),
      .c0_ddr4_s_axi_bready     (m_bready),
      .c0_ddr4_s_axi_arid       (m_arid),
      .c0_ddr4_s_axi_araddr     (m_araddr[31:0]),
      .c0_ddr4_s_axi_arlen      (m_arlen),
      .c0_ddr4_s_axi_arsize     (3'd4),
      .c0_ddr4_s_axi_arburst    (m_arburst),
      .c0_ddr4_s_axi_arlock     (1'b0),
      .c0_ddr4_s_axi_arcache    (4'b0011),
      .c0_ddr4_s_axi_arprot     (3'b000),
      .c0_ddr4_s_axi_arqos      (4'd0),
      .c0_ddr4_s_axi_arvalid    (m_arvalid),
      .c0_ddr4_s_axi_arready    (m_arready),
      .c0_ddr4_s_axi_rid        (m_rid),
      .c0_ddr4_s_axi_rdata      (m_rdata),
      .c0_ddr4_s_axi_rresp      (m_rresp),
      .c0_ddr4_s_axi_rlast      (m_rlast),
      .c0_ddr4_s_axi_rvalid     (m_rvalid),
      .c0_ddr4_s_axi_rready     (m_rready)
  );
  assign ddr4_par = 1'b0;

  // ============================================================ pins
  // One more register for the picture, in the output cells.  The clock is inverted: the transmitter samples in the middle.
  (* IOB = "TRUE" *) logic [26:0] vq;
  always_ff @(posedge pix_clk) vq <= {vid_de, vid_hsync, vid_vsync, vid_rgb};
  assign {hdmi_de, hdmi_hsync, hdmi_vsync, hdmi_d} = vq;
  ODDRE1 u_oddr (.C(pix_clk), .D1(1'b0), .D2(1'b1), .SR(1'b0), .Q(hdmi_clk));
  IOBUF u_scl (.IO(hdmi_scl), .I(1'b0), .O(scl_i), .T(scl_o));
  IOBUF u_sda (.IO(hdmi_sda), .I(1'b0), .O(sda_i), .T(sda_o));
  OBUFT u_tdo (.O(jtag_tdo), .I(tdo), .T(~tdo_oe));
  assign led = {failed, ~cpu_idle & ~halted, por_m};
endmodule
