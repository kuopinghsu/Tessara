// ============================================================================
// ts_mem_cdc : AXI4 from the clock of a master (s_*) to the clock of the memory (m_*)
//
// The bus of the memory is shared, so no master may hold it up:
//   * A read is only passed on when the FIFO has room for its data: m_r is always taken.
//   * A write address is only passed on when all data of the burst have arrived.
// This also means that after the last write address nothing of the master is missing on the memory side, which
// the reset of the system relies on (ts_reset).
// ============================================================================
module ts_mem_cdc
  import ts_pkg::*;
#(
    parameter int unsigned RD = 64,   // beats of read data
    parameter int unsigned WD = 32,   // beats of write data, at least two bursts
    parameter int unsigned BMAX = 8   // beats of the longest burst; RD has to be at least 4 * BMAX
) (
    input  logic s_clk,
    input  logic s_rst_n,
    input  logic s_arvalid,
    output logic s_arready,
    input  ax_t  s_ar,
    output logic s_rvalid,
    input  logic s_rready,
    output r_t   s_r,
    input  logic s_awvalid,
    output logic s_awready,
    input  ax_t  s_aw,
    input  logic s_wvalid,
    output logic s_wready,
    input  w_t   s_w,
    output logic s_bvalid,
    input  logic s_bready,
    output b_t   s_b,

    input  logic m_clk,
    input  logic m_rst_n,
    output logic m_arvalid,
    input  logic m_arready,
    output ax_t  m_ar,
    input  logic m_rvalid,   // no ready: there is always room
    input  r_t   m_r,
    output logic m_awvalid,
    input  logic m_awready,
    output ax_t  m_aw,
    output logic m_wvalid,
    input  logic m_wready,
    output w_t   m_w,
    input  logic m_bvalid,
    output logic m_bready,
    input  b_t   m_b
);
  localparam int unsigned RA = $clog2(RD);
  if (RD < 4 * BMAX || WD < 2 * BMAX) begin : g_err
    $error("ts_mem_cdc: a FIFO is too small");
  end

  // ------------------------------------------------------------ reads
  logic ar_v, ar_take, r_rdy;
  logic [RA:0] r_free;
  ts_afifo #(
      .W($bits(ax_t)),
      .D(8)
  ) u_ar (
      .w_clk  (s_clk),
      .w_rst_n(s_rst_n),
      .w_valid(s_arvalid),
      .w_ready(s_arready),
      .w_data (s_ar),
      .w_free (),
      .r_clk  (m_clk),
      .r_rst_n(m_rst_n),
      .r_valid(ar_v),
      .r_ready(ar_take),
      .r_data (m_ar)
  );
  // beats that were asked for and have not come yet
  logic [RA:0] due;
  logic        room;
  assign m_arvalid = ar_v & room;
  assign ar_take   = m_arready & room;
  always_ff @(posedge m_clk or negedge m_rst_n)
    if (!m_rst_n) begin
      due  <= '0;
      room <= 1'b0;
    end else begin
      due <= due + ((m_arvalid & m_arready) ? (RA + 1)'(m_ar.len) + 1'b1 : '0) - (RA + 1)'(m_rvalid);
      // two more reads can start before room follows
      room <= {1'b0, r_free} >= {1'b0, due} + (RA + 2)'(3 * BMAX);
    end
  ts_afifo #(
      .W($bits(r_t)),
      .D(RD)
  ) u_r (
      .w_clk  (m_clk),
      .w_rst_n(m_rst_n),
      .w_valid(m_rvalid),
      .w_ready(r_rdy),
      .w_data (m_r),
      .w_free (r_free),
      .r_clk  (s_clk),
      .r_rst_n(s_rst_n),
      .r_valid(s_rvalid),
      .r_ready(s_rready),
      .r_data (s_r)
  );

  // ------------------------------------------------------------ writes
  logic aw_v, whole;
  ts_afifo #(
      .W($bits(ax_t)),
      .D(8)
  ) u_aw (
      .w_clk  (s_clk),
      .w_rst_n(s_rst_n),
      .w_valid(s_awvalid),
      .w_ready(s_awready),
      .w_data (s_aw),
      .w_free (),
      .r_clk  (m_clk),
      .r_rst_n(m_rst_n),
      .r_valid(aw_v),
      .r_ready(m_awready & whole),
      .r_data (m_aw)
  );
  ts_afifo #(
      .W($bits(w_t)),
      .D(WD)
  ) u_w (
      .w_clk  (s_clk),
      .w_rst_n(s_rst_n),
      .w_valid(s_wvalid),
      .w_ready(s_wready),
      .w_data (s_w),
      .w_free (),
      .r_clk  (m_clk),
      .r_rst_n(m_rst_n),
      .r_valid(m_wvalid),
      .r_ready(m_wready),
      .r_data (m_w)
  );
  // bursts whose last beat is in the FIFO, as a Gray code, against addresses that were passed on
  localparam int unsigned CW = $clog2(WD) + 1;
  logic [CW-1:0] lc, lg, lc_n, lb, an;
  (* ASYNC_REG = "TRUE" *) logic [CW-1:0] lg1, lg2;
  assign lc_n = lc + 1'b1;
  always_ff @(posedge s_clk or negedge s_rst_n)
    if (!s_rst_n) begin
      lc <= '0;
      lg <= '0;
    end else if (s_wvalid & s_wready & s_w.last) begin
      lc <= lc_n;
      lg <= lc_n ^ (lc_n >> 1);
    end
  always_ff @(posedge m_clk or negedge m_rst_n)
    if (!m_rst_n) begin
      lg1 <= '0;
      lg2 <= '0;
      lb  <= '0;
      an  <= '0;
    end else begin
      lg1 <= lg;
      lg2 <= lg1;
      for (int i = 0; i < CW; i++) lb[i] <= ^(lg2 >> i);
      if (m_awvalid & m_awready) an <= an + 1'b1;
    end
  assign whole     = lb != an;
  assign m_awvalid = aw_v & whole;

  ts_afifo #(
      .W($bits(b_t)),
      .D(16)
  ) u_b (
      .w_clk  (m_clk),
      .w_rst_n(m_rst_n),
      .w_valid(m_bvalid),
      .w_ready(m_bready),
      .w_data (m_b),
      .w_free (),
      .r_clk  (s_clk),
      .r_rst_n(s_rst_n),
      .r_valid(s_bvalid),
      .r_ready(s_bready),
      .r_data (s_b)
  );

`ifndef SYNTHESIS
  a_room : assert property (@(posedge m_clk) disable iff (!m_rst_n) m_rvalid |-> r_rdy)
  else $error("read data without room");
  a_rlen : assert property (@(posedge s_clk) disable iff (!s_rst_n) s_arvalid |-> int'(s_ar.len) < BMAX)
  else $error("read burst too long");
  a_wlen : assert property (@(posedge s_clk) disable iff (!s_rst_n) s_awvalid |-> int'(s_aw.len) < BMAX)
  else $error("write burst too long");
`else
  wire unused = r_rdy;
`endif
endmodule
