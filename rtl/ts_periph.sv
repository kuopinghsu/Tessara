// ============================================================================
// Devices on the register bus (see ts_pkg): system control, CLINT, PLIC, and the way to the registers of the GPU
// ============================================================================

// ---------------------------------------------------------------- system control, 0x0010_0000
//   0x000  W   0x5555: power off (output halted), 0x7777: reset of the system, 0x3333: stopped with an error.
//              The same codes as in the simulation of Tessara-RV64 ("sifive,test1")
//   0x100  R   "TSRA"
//   0x104  R   version
//   0x108  R   clock of the CPU and the devices, Hz
//   0x10C  R   DDR memory, MiB
//   0x110  R   bit 0: simulation, bit 1: there is a GPU
module ts_sysctl
  import ts_pkg::*;
#(
    parameter int unsigned CORE_HZ  = 50_000_000,
    parameter int unsigned DRAM_MIB = 4096,
    parameter bit          SIM      = 1'b0,
    parameter bit          GPU      = 1'b1
) (
    input  logic     clk,
    input  logic     rst_n,
    input  logic     sel,
    input  reg_req_t req,
    output reg_rsp_t rsp,
    output logic     halted,
    output logic     failed,
    output logic     rst_req
);
  logic [31:0] q;
  always_comb begin
    unique case (req.addr[11:2])
      10'h040: q = 32'h4152_5354;  // "TSRA", first letter at the lowest address
      10'h041: q = 32'h0001_0000;
      10'h042: q = CORE_HZ;
      10'h043: q = DRAM_MIB;
      10'h044: q = {30'd0, GPU, SIM};
      default: q = '0;
    endcase
    rsp = '{ready: 1'b1, err: 1'b0, rdata: {2{q}}};
  end
  logic wr;
  assign wr = sel & req.valid & req.we & (req.addr[11:2] == '0) & req.strb[0];
  always_ff @(posedge clk or negedge rst_n)
    if (!rst_n) {halted, failed, rst_req} <= '0;
    else begin
      if (wr && req.wdata[15:0] == 16'h5555) halted <= 1'b1;
      if (wr && req.wdata[15:0] == 16'h3333) {halted, failed} <= 2'b11;
      if (wr && req.wdata[15:0] == 16'h7777) rst_req <= 1'b1;
    end
endmodule

// ---------------------------------------------------------------- CLINT, 0x0200_0000
//   0x0000  msip   0x4000  mtimecmp   0xBFF8  mtime
// The only device with accesses of 8 bytes: mtime is read in one piece.
module ts_clint
  import ts_pkg::*;
#(
    parameter int unsigned CORE_HZ = 50_000_000,
    parameter int unsigned TIME_HZ = 10_000_000   // at most CORE_HZ
) (
    input  logic        clk,
    input  logic        rst_n,
    input  logic        sel,
    input  reg_req_t    req,
    output reg_rsp_t    rsp,
    output logic [63:0] mtime,
    output logic        msip,
    output logic        mtip
);
  logic [63:0] cmp;
  logic [32:0] acc, acc_n;
  logic        tick;
  assign acc_n = acc + 33'(TIME_HZ);
  assign tick  = acc_n >= 33'(CORE_HZ);
  function automatic logic [63:0] put(input logic [63:0] o, input reg_req_t r);
    for (int i = 0; i < 8; i++) put[i*8+:8] = r.strb[i] ? r.wdata[i*8+:8] : o[i*8+:8];
  endfunction
  logic wr;
  logic [12:0] a;
  assign wr = sel & req.valid & req.we;
  assign a  = req.addr[15:3];
  always_ff @(posedge clk or negedge rst_n)
    if (!rst_n) begin
      acc   <= '0;
      mtime <= '0;
      cmp   <= '1;
      msip  <= 1'b0;
      mtip  <= 1'b0;
    end else begin
      acc <= tick ? acc_n - 33'(CORE_HZ) : acc_n;
      if (wr && a == 13'h17ff) mtime <= put(mtime, req);
      else if (tick) mtime <= mtime + 1'b1;
      if (wr && a == 13'h0800) cmp <= put(cmp, req);
      if (wr && a == 13'h0000 && req.strb[0]) msip <= req.wdata[0];
      mtip <= mtime >= cmp;
    end
  always_comb begin
    rsp = '{ready: 1'b1, err: 1'b0, rdata: '0};
    if (a == 13'h0000) rsp.rdata = {63'd0, msip};
    if (a == 13'h0800) rsp.rdata = cmp;
    if (a == 13'h17ff) rsp.rdata = mtime;
  end
endmodule

// ---------------------------------------------------------------- PLIC, 0x0C00_0000
// Sources 1 to 31, level triggered, priorities 0 to 7.  Context 0: M mode, context 1: S mode.
module ts_plic
  import ts_pkg::*;
(
    input  logic          clk,
    input  logic          rst_n,
    input  logic [NIRQ:1] irq,     // synchronous to clk
    input  logic          sel,
    input  reg_req_t      req,
    output reg_rsp_t      rsp,
    output logic          meip,
    output logic          seip
);
  logic [NIRQ:0][2:0] prio;
  logic [1:0][NIRQ:0] en;
  logic [1:0][2:0] thr;
  logic [NIRQ:0] pend, act;
  logic [1:0][4:0] best;
  logic [1:0][2:0] bpri;
  // the source with the highest priority, the lowest number among equals
  always_comb
    for (int c = 0; c < 2; c++) begin
      best[c] = '0;
      bpri[c] = '0;
      for (int i = 1; i <= NIRQ; i++)
        if (pend[i] && en[c][i] && prio[i] > bpri[c]) begin
          best[c] = 5'(i);
          bpri[c] = prio[i];
        end
    end
  logic acc, c;
  logic [23:0] off;
  logic [31:0] wd, q;
  assign acc = sel & req.valid;
  assign off = req.addr[25:2];
  assign wd  = req.addr[2] ? req.wdata[63:32] : req.wdata[31:0];
  logic s_prio, s_pend, s_en, s_thr, s_claim;
  assign s_prio  = off < 24'h20;
  assign s_pend  = off == 24'h400;
  assign s_en    = off == 24'h800 || off == 24'h820;  // 0x2000, 0x2080
  assign s_thr   = off == 24'h80000 || off == 24'h80400;  // 0x20_0000, 0x20_1000
  assign s_claim = off == 24'h80001 || off == 24'h80401;
  assign c       = s_en ? off[5] : off[10];
  always_comb begin
    q = '0;
    if (s_prio) q = 32'(prio[off[4:0]]);
    if (s_pend) q = pend;
    if (s_en) q = en[c];
    if (s_thr) q = 32'(thr[c]);
    if (s_claim) q = 32'(best[c]);
    rsp = '{ready: 1'b1, err: 1'b0, rdata: {2{q}}};
  end
  always_ff @(posedge clk or negedge rst_n)
    if (!rst_n) begin
      prio <= '0;
      en   <= '0;
      thr  <= '0;
      pend <= '0;
      act  <= '0;
      meip <= 1'b0;
      seip <= 1'b0;
    end else begin
      // a claimed source is quiet until its handler has finished; a level that goes away is no longer pending
      pend <= {irq, 1'b0} & ~act;
      if (acc & req.we) begin
        if (s_prio && off[4:0] != '0) prio[off[4:0]] <= wd[2:0];
        if (s_en) en[c] <= {wd[31:1], 1'b0};
        if (s_thr) thr[c] <= wd[2:0];
        if (s_claim && wd < 32'd32) act[wd[4:0]] <= 1'b0;
      end
      if (acc & ~req.we & s_claim && best[c] != '0) begin
        act[best[c]]  <= 1'b1;
        pend[best[c]] <= 1'b0;
      end
      meip <= bpri[0] > thr[0];
      seip <= bpri[1] > thr[1];
    end
endmodule

// ---------------------------------------------------------------- register bus -> AXI4-Lite in another clock
module ts_reg2lite
  import ts_pkg::*;
#(
    parameter int unsigned A = 15
) (
    input  logic         clk,
    input  logic         rst_n,
    input  logic         sel,
    input  reg_req_t     req,
    output reg_rsp_t     rsp,
    input  logic         m_clk,
    input  logic         m_rst_n,
    output logic         m_awvalid,
    input  logic         m_awready,
    output logic         m_wvalid,
    input  logic         m_wready,
    output logic [A-1:0] m_addr,     // for reads and writes
    output logic [ 31:0] m_wdata,
    input  logic         m_bvalid,
    input  logic [  1:0] m_bresp,
    output logic         m_arvalid,
    input  logic         m_arready,
    input  logic         m_rvalid,
    input  logic [ 31:0] m_rdata,
    input  logic [  1:0] m_rresp
);
  // req stays unchanged until ready, so only the two toggles need synchronisers
  logic t_req, t_ack, req_m, ack_c, busy;
  logic [31:0] rd;
  logic        er;
  always_ff @(posedge clk or negedge rst_n)
    if (!rst_n) begin
      t_req <= 1'b0;
      busy  <= 1'b0;
    end else if (!busy) begin
      if (sel & req.valid) begin
        t_req <= ~t_req;
        busy  <= 1'b1;
      end
    end else if (rsp.ready) busy <= 1'b0;
  ts_sync u_a (
      .clk,
      .rst_n,
      .d(t_ack),
      .q(ack_c)
  );
  assign rsp = '{ready: busy && ack_c == t_req, err: er, rdata: {2{rd}}};

  ts_sync u_r (
      .clk  (m_clk),
      .rst_n(m_rst_n),
      .d    (t_req),
      .q    (req_m)
  );
  logic run;
  always_ff @(posedge m_clk or negedge m_rst_n)
    if (!m_rst_n) begin
      run       <= 1'b0;
      t_ack     <= 1'b0;
      m_awvalid <= 1'b0;
      m_wvalid  <= 1'b0;
      m_arvalid <= 1'b0;
      m_addr    <= '0;
      m_wdata   <= '0;
      rd        <= '0;
      er        <= 1'b0;
    end else if (!run) begin
      if (req_m != t_ack) begin
        run       <= 1'b1;
        m_awvalid <= req.we;
        m_wvalid  <= req.we;
        m_arvalid <= ~req.we;
        m_addr    <= {req.addr[A-1:2], 2'b00};
        m_wdata   <= req.addr[2] ? req.wdata[63:32] : req.wdata[31:0];
      end
    end else begin
      if (m_awready) m_awvalid <= 1'b0;
      if (m_wready) m_wvalid <= 1'b0;
      if (m_arready) m_arvalid <= 1'b0;
      if (m_bvalid | m_rvalid) begin  // ready is always 1 on this side
        rd    <= m_rdata;
        er    <= m_bvalid ? m_bresp[1] : m_rresp[1];
        run   <= 1'b0;
        t_ack <= req_m;
      end
    end
endmodule
