// ============================================================================
// tb_soc : ts_soc with the signals that the testbench wants to see
// ============================================================================
module tb_soc
  import ts_pkg::*;
(
    input  logic            clk, gpu_clk, mem_clk, pix_clk, por_n, mem_rst_n,
    output logic            pix_sel,
    output logic            m_arvalid,
    input  logic            m_arready,
    output logic [    63:0] m_araddr,
    output logic [     7:0] m_arid,
    output logic [     7:0] m_arlen,
    output logic [     1:0] m_arburst,
    input  logic            m_rvalid,
    output logic            m_rready,
    input  logic [  DW-1:0] m_rdata,
    input  logic [     7:0] m_rid,
    input  logic            m_rlast,
    output logic            m_awvalid,
    input  logic            m_awready,
    output logic [    63:0] m_awaddr,
    output logic [     7:0] m_awid,
    output logic [     7:0] m_awlen,
    output logic [     1:0] m_awburst,
    output logic            m_wvalid,
    input  logic            m_wready,
    output logic [  DW-1:0] m_wdata,
    output logic [DW/8-1:0] m_wstrb,
    output logic            m_wlast,
    input  logic            m_bvalid,
    output logic            m_bready,
    input  logic [     7:0] m_bid,
    output logic            vid_de, vid_hsync, vid_vsync,
    output logic [    23:0] vid_rgb,
    input  logic            scl_i, sda_i,
    output logic            scl_o, sda_o,
    output logic            uart_txd,
    input  logic            uart_rxd,
    input  logic            jtag_tck, jtag_tms, jtag_tdi, jtag_trst_n,
    output logic            jtag_tdo,
    output logic            halted, failed,
    // state
    output logic            rst_n, pix_rst_n,
    output logic [    15:0] uart_div,
    output logic [    31:0] fb_addr,
    output logic [    15:0] fb_stride,
    output logic [     1:0] fb_fmt,
    output logic [    12:0] tim[0:7],
    output logic [    63:0] minst,
    output logic [     3:0] c_v,
    output logic [    63:0] c_pc[0:3],
    output logic [    31:0] c_inst[0:3],
    output logic            tr_v,
    output logic [     5:0] tr_cause,
    output logic [    63:0] tr_epc
);
  parameter string BOOT = "build/boot/boot.hex";
  logic [MAW-1:0] ara, awa;
  logic [MIW-1:0] arid, awid;
  assign m_araddr = 64'(ara);
  assign m_awaddr = 64'(awa);
  assign m_arid   = 8'(arid);
  assign m_awid   = 8'(awid);
  ts_soc #(
      .BOOT_INIT(BOOT),
      .SIM      (1'b1)
  ) dut (
      .m_araddr(ara),
      .m_arid  (arid),
      .m_awaddr(awa),
      .m_awid  (awid),
      .m_rid   (m_rid[MIW-1:0]),
      .m_bid   (m_bid[MIW-1:0]),
      .m_rresp (2'b00),
      .m_bresp (2'b00),
      .hdmi_irq(1'b0),
      .jtag_tdo_oe(),
      .cpu_idle(),
      .*
  );
  assign rst_n     = dut.rst_n;
  assign pix_rst_n = dut.p_rst_n;
  assign uart_div  = dut.u_uart.dv;
  assign fb_addr   = dut.u_dsp.addr;
  assign fb_stride = dut.u_dsp.stride;
  assign fb_fmt    = dut.u_dsp.t.fmt;
  assign tim       = '{dut.u_dsp.t.hres, dut.u_dsp.t.hfp, dut.u_dsp.t.hsw, dut.u_dsp.t.hbp, dut.u_dsp.t.vres, dut.u_dsp.t.vfp, dut.u_dsp.t.vsw, dut.u_dsp.t.vbp};
  assign minst     = dut.u_cpu.u_core.u_csr.minstret;
  lv_pkg::trace_t [3:0] tr;
  assign tr = dut.u_cpu.u_core.trace;
  always_comb
    for (int k = 0; k < 4; k++) begin
      c_v[k]    = tr[k].v;
      c_pc[k]   = tr[k].pc;
      c_inst[k] = tr[k].inst;
    end
  assign tr_v     = dut.u_cpu.u_core.trace_trap;
  assign tr_cause = {dut.u_cpu.u_core.trace_int, dut.u_cpu.u_core.trace_cause};
  assign tr_epc   = dut.u_cpu.u_core.trace_epc;
  // +axi: every address and answer at the core
  bit axi;
  initial axi = $test$plusargs("axi") != 0;
  always @(posedge clk)
    if (axi) begin
      if (dut.c_arv & dut.c_arr) $display("%0t AR  %h id %h len %0d burst %0d", $time, dut.c_ara, dut.c_arid, dut.c_arl, dut.c_arb);
      if (dut.c_awv & dut.c_awr) $display("%0t AW  %h id %h len %0d", $time, dut.c_awa, dut.c_awid, dut.c_awl);
      if (dut.c_wv & dut.c_wr & dut.c_w.last) $display("%0t W   last", $time);
      if (dut.c_rv & dut.c_rr & dut.c_r.last) $display("%0t R   id %h resp %0d", $time, dut.c_r.id, dut.c_r.resp);
      if (dut.c_bv & dut.c_br) $display("%0t B   id %h resp %0d", $time, dut.c_b.id, dut.c_b.resp);
    end
  initial if (lv_pkg::DW != 4) $error("not the core with 4 issues");
endmodule
