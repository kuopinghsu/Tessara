// ============================================================================
// ts_mem_arb : CPU, GPU and display on the AXI4 port of the DDR controller, all in the clock of the controller
//
//   reads    the display comes first: it asks only for what the screen needs.  CPU and GPU take turns.
//   writes   CPU and GPU take turns by bursts.  The data follow in the order of the addresses.
//
// The ID at the memory is {err, master, ID}.  An access outside of the memory goes to address 0 with all strobes off and comes
// back with DECERR, so that it keeps its place among the others.
//
// halt stops new transactions; idle tells that none is open.  Every output comes from a register.
// ============================================================================
module ts_mem_arb
  import ts_pkg::*;
(
    input  logic clk,
    input  logic rst_n,
    input  logic halt,
    output logic idle,

    input  logic [NM-1:0] s_arvalid,
    output logic [NM-1:0] s_arready,
    input  ax_t  [NM-1:0] s_ar,
    output logic [NM-1:0] s_rvalid,
    output r_t            s_r,        // for all masters
    input  logic [NM-1:0] s_awvalid,
    output logic [NM-1:0] s_awready,
    input  ax_t  [NM-1:0] s_aw,
    input  logic [NM-1:0] s_wvalid,
    output logic [NM-1:0] s_wready,
    input  w_t   [NM-1:0] s_w,
    output logic [NM-1:0] s_bvalid,
    input  logic [NM-1:0] s_bready,
    output b_t            s_b,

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
    input  logic [     1:0] m_bresp
);
  // ------------------------------------------------------------ grants
  logic ar_can, aw_can, ar_turn, aw_turn, oq_rdy, run;
  logic [NM-1:0] ar_g, aw_g;
  assign ar_can = (~m_arvalid | m_arready) & run;
  assign aw_can = (~m_awvalid | m_awready) & run & oq_rdy;
  always_comb begin
    ar_g        = '0;
    ar_g[M_DSP] = s_arvalid[M_DSP];
    ar_g[M_CPU] = s_arvalid[M_CPU] & ~s_arvalid[M_DSP] & (~s_arvalid[M_GPU] | ~ar_turn);
    ar_g[M_GPU] = s_arvalid[M_GPU] & ~s_arvalid[M_DSP] & (~s_arvalid[M_CPU] | ar_turn);
    aw_g        = '0;  // the display does not write
    aw_g[M_CPU] = s_awvalid[M_CPU] & (~s_awvalid[M_GPU] | ~aw_turn);
    aw_g[M_GPU] = s_awvalid[M_GPU] & (~s_awvalid[M_CPU] | aw_turn);
  end
  assign s_arready = ar_g & {NM{ar_can}};
  assign s_awready = aw_g & {NM{aw_can}};

  ax_t ar_x, aw_x;
  logic [1:0] ar_m, aw_m;
  always_comb begin
    ar_x = '0;
    aw_x = '0;
    ar_m = '0;
    aw_m = '0;
    for (int m = 0; m < NM; m++) begin
      ar_x |= s_ar[m] & {$bits(ax_t) {ar_g[m]}};
      aw_x |= s_aw[m] & {$bits(ax_t) {aw_g[m]}};
      ar_m |= 2'(m) & {2{ar_g[m]}};
      aw_m |= 2'(m) & {2{aw_g[m]}};
    end
  end
  always_ff @(posedge clk or negedge rst_n)
    if (!rst_n) begin
      m_arvalid <= 1'b0;
      m_awvalid <= 1'b0;
      ar_turn   <= 1'b0;
      aw_turn   <= 1'b0;
      run       <= 1'b0;
    end else begin
      run <= ~halt;
      if (ar_can) m_arvalid <= |ar_g;
      else if (m_arready) m_arvalid <= 1'b0;
      if (aw_can) m_awvalid <= |aw_g;
      else if (m_awready) m_awvalid <= 1'b0;
      if (s_arready[M_CPU]) ar_turn <= 1'b1;
      else if (s_arready[M_GPU]) ar_turn <= 1'b0;
      if (s_awready[M_CPU]) aw_turn <= 1'b1;
      else if (s_awready[M_GPU]) aw_turn <= 1'b0;
    end
  always_ff @(posedge clk) begin
    if (ar_can) begin
      m_araddr  <= ar_x.err ? '0 : ar_x.addr;
      m_arid    <= {ar_x.err, ar_m, ar_x.id};
      m_arlen   <= ar_x.len;
      m_arburst <= ar_x.burst;
    end
    if (aw_can) begin
      m_awaddr  <= aw_x.err ? '0 : aw_x.addr;
      m_awid    <= {aw_x.err, aw_m, aw_x.id};
      m_awlen   <= aw_x.len;
      m_awburst <= aw_x.burst;
    end
  end

  // ------------------------------------------------------------ write data, in the order of the addresses
  logic oq_v, oq_err, w_can, w_go;
  logic [1:0] oq_m;
  w_t w_x;
  ts_fifo #(
      .W(3),
      .D(16)
  ) u_oq (
      .clk,
      .rst_n,
      .w_valid(aw_can & (|aw_g)),
      .w_ready(oq_rdy),
      .w_data ({aw_x.err, aw_m}),
      .r_valid(oq_v),
      .r_ready(w_go & w_x.last),
      .r_data ({oq_err, oq_m})
  );
  assign w_can = ~m_wvalid | m_wready;
  always_comb begin
    w_x      = '0;
    w_go     = 1'b0;
    s_wready = '0;
    for (int m = 0; m < NM; m++)
      if (oq_v && oq_m == 2'(m)) begin
        w_x         = s_w[m];
        w_go        = s_wvalid[m] & w_can;
        s_wready[m] = w_can;
      end
  end
  always_ff @(posedge clk or negedge rst_n)
    if (!rst_n) m_wvalid <= 1'b0;
    else if (w_can) m_wvalid <= w_go;
  always_ff @(posedge clk)
    if (w_can) begin
      m_wdata <= w_x.data;
      m_wstrb <= oq_err ? '0 : w_x.strb;
      m_wlast <= w_x.last;
    end

  // ------------------------------------------------------------ answers
  logic rv;
  logic [1:0] rm;
  assign m_rready = 1'b1;  // the masters have room for all they have asked for
  always_ff @(posedge clk or negedge rst_n)
    if (!rst_n) rv <= 1'b0;
    else rv <= m_rvalid;
  always_ff @(posedge clk) begin
    s_r.data <= m_rdata;
    s_r.id   <= m_rid[IW-1:0];
    s_r.resp <= m_rid[MIW-1] ? DECERR : m_rresp;
    s_r.last <= m_rlast;
    rm       <= m_rid[IW+:2];
  end
  always_comb for (int m = 0; m < NM; m++) s_rvalid[m] = rv && rm == 2'(m);

  logic bv, b_take;
  logic [1:0] bm;
  always_comb begin
    b_take = 1'b0;
    for (int m = 0; m < NM; m++) begin
      s_bvalid[m] = bv && bm == 2'(m);
      b_take |= s_bvalid[m] & s_bready[m];
    end
  end
  assign m_bready = ~bv | b_take;
  always_ff @(posedge clk or negedge rst_n)
    if (!rst_n) bv <= 1'b0;
    else if (m_bready) bv <= m_bvalid;
  always_ff @(posedge clk)
    if (m_bready) begin
      s_b.id   <= m_bid[IW-1:0];
      s_b.resp <= m_bid[MIW-1] ? DECERR : m_bresp;
      bm       <= m_bid[IW+:2];
    end

  // ------------------------------------------------------------ open transactions
  logic [7:0] nr, nw;
  always_ff @(posedge clk or negedge rst_n)
    if (!rst_n) begin
      nr   <= '0;
      nw   <= '0;
      idle <= 1'b0;
    end else begin
      nr   <= nr + 8'(ar_can & (|ar_g)) - 8'(rv & s_r.last);
      nw   <= nw + 8'(aw_can & (|aw_g)) - 8'(bv & b_take);
      idle <= ~run & ~(|nr) & ~(|nw);
    end

`ifndef SYNTHESIS
  a_nr : assert property (@(posedge clk) disable iff (!rst_n) nr != 8'hff && nw != 8'hff)
  else $error("too many open transactions");
  a_ar : assert property (@(posedge clk) disable iff (!rst_n) m_arvalid & ~m_arready |=> m_arvalid & $stable({m_araddr, m_arid, m_arlen}))
  else $error("a waiting read address changes");
  a_aw : assert property (@(posedge clk) disable iff (!rst_n) m_awvalid & ~m_awready |=> m_awvalid & $stable({m_awaddr, m_awid, m_awlen}))
  else $error("a waiting write address changes");
  a_w : assert property (@(posedge clk) disable iff (!rst_n) m_wvalid & ~m_wready |=> m_wvalid & $stable({m_wdata, m_wstrb, m_wlast}))
  else $error("waiting write data change");
`endif
endmodule
