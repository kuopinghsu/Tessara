// ============================================================================
// ts_cpu_bus : the AXI4 master of the core to the memory, the boot memory and the devices
//
// The core has at most one uncached access at a time, and different IDs for all lines that are under way, so
// answers may come back in any order.  A line stays in one piece on the way back.
// ============================================================================
module ts_cpu_bus
  import ts_pkg::*;
#(
    parameter logic [AW-1:0] DRAM_BYTES = 40'h1_0000_0000,
    parameter logic [AW-1:0] BOOT_BASE  = 40'h1_8000_0000,
    parameter logic [AW-1:0] BOOT_BYTES = 40'h1_0000
) (
    input  logic            clk,
    input  logic            rst_n,
    // core
    input  logic            s_arvalid,
    output logic            s_arready,
    input  logic [  AW-1:0] s_araddr,
    input  logic [  IW-1:0] s_arid,
    input  logic [     7:0] s_arlen,
    input  logic [     2:0] s_arsize,
    input  logic [     1:0] s_arburst,
    output logic            s_rvalid,
    input  logic            s_rready,
    output r_t              s_r,
    input  logic            s_awvalid,
    output logic            s_awready,
    input  logic [  AW-1:0] s_awaddr,
    input  logic [  IW-1:0] s_awid,
    input  logic [     7:0] s_awlen,
    input  logic [     2:0] s_awsize,
    input  logic [     1:0] s_awburst,
    input  logic            s_wvalid,
    output logic            s_wready,
    input  w_t              s_w,
    output logic            s_bvalid,
    input  logic            s_bready,
    output b_t              s_b,
    // memory (0) and boot memory (1)
    output logic [1:0]      m_arvalid,
    input  logic [1:0]      m_arready,
    output ax_t             m_ar,
    input  logic [1:0]      m_rvalid,
    output logic [1:0]      m_rready,
    input  r_t   [1:0]      m_r,
    output logic [1:0]      m_awvalid,
    input  logic [1:0]      m_awready,
    output ax_t             m_aw,
    output logic [1:0]      m_wvalid,
    input  logic [1:0]      m_wready,
    output w_t              m_w,
    input  logic [1:0]      m_bvalid,
    output logic [1:0]      m_bready,
    input  b_t   [1:0]      m_b,
    // devices
    output reg_req_t        dev,
    output logic [NS-1:0]   dev_sel,
    input  reg_rsp_t [NS-1:0] dev_rsp
);
  localparam logic [1:0] T_MEM = 2'd0, T_BOOT = 2'd1, T_DEV = 2'd2;
  function automatic logic [1:0] target(input logic [AW-1:0] a);
    if (a >= BOOT_BASE && a < BOOT_BASE + BOOT_BYTES) return T_BOOT;
    if (a < 40'h4000_0000) return T_DEV;
    return T_MEM;
  endfunction
  // 16 bytes per beat.  An uncached access becomes a whole beat: the strobes, or the core, choose the bytes.
  function automatic ax_t conv(input logic [AW-1:0] a, input logic [IW-1:0] id, input logic [7:0] len, input logic [1:0] burst);
    logic [AW-1:0] o;
    o          = a < 40'h8000_0000 ? {8'd0, a[31:0]} : a - 40'h8000_0000;  // window: 0x4000_0000 is also the offset
    conv.err   = o >= DRAM_BYTES;
    conv.addr  = {o[MAW-1:4], 4'd0};
    conv.id    = id;
    conv.len   = len;
    conv.burst = burst;
  endfunction

  // ------------------------------------------------------------ addresses
  logic [1:0] ar_t, aw_t;
  logic d_arv, d_arr, d_awv, d_awr, tq_rdy;
  assign ar_t = target(s_araddr);
  assign aw_t = target(s_awaddr);
  assign m_ar = conv(s_araddr, s_arid, s_arlen, s_arburst);
  assign m_aw = conv(s_awaddr, s_awid, s_awlen, s_awburst);
  assign m_arvalid = {s_arvalid && ar_t == T_BOOT, s_arvalid && ar_t == T_MEM};
  assign m_awvalid = {s_awvalid && tq_rdy && aw_t == T_BOOT, s_awvalid && tq_rdy && aw_t == T_MEM};
  assign d_arv     = s_arvalid && ar_t == T_DEV;
  assign d_awv     = s_awvalid && tq_rdy && aw_t == T_DEV;
  always_comb
    unique case (ar_t)
      T_MEM:   s_arready = m_arready[0];
      T_BOOT:  s_arready = m_arready[1];
      default: s_arready = d_arr;
    endcase
  always_comb
    unique case (aw_t)
      T_MEM:   s_awready = m_awready[0] & tq_rdy;
      T_BOOT:  s_awready = m_awready[1] & tq_rdy;
      default: s_awready = d_awr & tq_rdy;
    endcase

  // ------------------------------------------------------------ write data follow the order of the addresses
  logic [1:0] w_tg;
  logic w_v, d_wv, d_wr;
  ts_fifo #(
      .W(2),
      .D(8)
  ) u_tq (
      .clk,
      .rst_n,
      .w_valid(s_awvalid & s_awready),
      .w_ready(tq_rdy),
      .w_data (aw_t),
      .r_valid(w_v),
      .r_ready(s_wvalid & s_wready & s_w.last),
      .r_data (w_tg)
  );
  assign m_w      = s_w;
  assign m_wvalid = {s_wvalid & w_v & (w_tg == T_BOOT), s_wvalid & w_v & (w_tg == T_MEM)};
  assign d_wv     = s_wvalid & w_v & (w_tg == T_DEV);
  assign s_wready = w_v & (w_tg == T_MEM ? m_wready[0] : w_tg == T_BOOT ? m_wready[1] : d_wr);

  // ------------------------------------------------------------ devices: one access of 1, 2, 4 or 8 bytes at a time
  typedef enum logic [2:0] { D_IDLE, D_DATA, D_LO, D_HI, D_R, D_B } dst_e;
  dst_e ds;
  logic d_we, d_err, wide, d_ready, d_bad;
  logic [31:0] d_a;
  logic [IW-1:0] d_id;
  logic [63:0] d_wd, d_rd;
  logic [7:0] d_st;
  logic [NS-1:0] sel;
  reg_rsp_t rsp;
  logic [2:0] r_v, r_g, r_lock, b_v, b_g;  // answers: memory, boot memory, devices
  function automatic logic [7:0] lanes(input logic [2:0] a, input logic [2:0] sz);
    unique case (sz)
      3'd0:    return 8'h01 << a;
      3'd1:    return 8'h03 << {a[2:1], 1'b0};
      3'd2:    return 8'h0f << {a[2], 2'b0};
      default: return 8'hff;
    endcase
  endfunction
  assign d_arr = ds == D_IDLE;
  assign d_awr = ds == D_IDLE && !d_arv;
  assign d_wr  = ds == D_DATA;
  assign wide  = sel[S_CLINT];
  always_comb begin
    rsp = '0;
    for (int i = 0; i < NS; i++) if (sel[i]) rsp |= dev_rsp[i];
  end
  assign d_ready = rsp.ready | ~(|sel);  // nothing at this address
  assign d_bad   = rsp.err | ~(|sel);
  always_comb begin
    dev       = '0;
    dev.valid = ds == D_LO || ds == D_HI;
    dev.we    = d_we;
    dev.addr  = ds == D_HI ? {d_a[31:3], 3'b100} : d_a;
    dev.wdata = d_wd;
    dev.strb  = wide ? d_st : ds == D_HI ? d_st & 8'hf0 : (|d_st[3:0]) ? d_st & 8'h0f : d_st;
    dev_sel   = sel & {NS{dev.valid}};
  end
  always_ff @(posedge clk or negedge rst_n)
    if (!rst_n) begin
      ds    <= D_IDLE;
      d_we  <= 1'b0;
      d_err <= 1'b0;
      d_a   <= '0;
      d_id  <= '0;
      d_wd  <= '0;
      d_rd  <= '0;
      d_st  <= '0;
      sel   <= '0;
    end else
      unique case (ds)
        D_IDLE: begin
          d_err <= 1'b0;
          if (d_arv | d_awv) begin
            d_we <= ~d_arv;
            d_a  <= d_arv ? s_araddr[31:0] : s_awaddr[31:0];
            d_id <= d_arv ? s_arid : s_awid;
            d_st <= d_arv ? lanes(s_araddr[2:0], s_arsize) : lanes(s_awaddr[2:0], s_awsize);
            sel  <= reg_sel(d_arv ? s_araddr[31:0] : s_awaddr[31:0]);
            ds   <= d_arv ? D_LO : D_DATA;
          end
        end
        D_DATA:
        if (d_wv) begin
          d_wd <= d_a[3] ? s_w.data[127:64] : s_w.data[63:0];
          d_st <= d_a[3] ? s_w.strb[15:8] : s_w.strb[7:0];
          ds   <= D_LO;
        end
        D_LO:
        if (d_ready) begin
          d_err <= d_bad;
          d_rd  <= rsp.rdata;
          ds    <= (~wide & (|d_st[3:0]) & (|d_st[7:4])) ? D_HI : d_we ? D_B : D_R;
        end
        D_HI:
        if (d_ready) begin
          d_err       <= d_err | d_bad;
          d_rd[63:32] <= rsp.rdata[63:32];
          ds          <= d_we ? D_B : D_R;
        end
        D_R:     if (r_g[2] & s_rready) ds <= D_IDLE;
        default: if (b_g[2] & s_bready) ds <= D_IDLE;
      endcase

  // ------------------------------------------------------------ answers
  r_t d_r;
  assign d_r = '{data: {2{d_rd}}, id: d_id, resp: d_err ? DECERR : OKAY, last: 1'b1};
  assign r_v = {ds == D_R, m_rvalid};
  assign r_g = (|r_lock) ? r_v & r_lock : r_v & (~r_v + 3'd1);  // the lowest one, until its burst is complete
  assign s_rvalid = |r_g;
  assign s_r      = r_g[0] ? m_r[0] : r_g[1] ? m_r[1] : d_r;
  assign m_rready = r_g[1:0] & {2{s_rready}};
  always_ff @(posedge clk or negedge rst_n)
    if (!rst_n) r_lock <= '0;
    else if (s_rvalid) r_lock <= (s_rready & s_r.last) ? '0 : r_g;

  assign b_v      = {ds == D_B, m_bvalid};
  assign b_g      = b_v & (~b_v + 3'd1);
  assign s_bvalid = |b_g;
  assign s_b      = b_g[0] ? m_b[0] : b_g[1] ? m_b[1] : '{id: d_id, resp: d_err ? DECERR : OKAY};
  assign m_bready = b_g[1:0] & {2{s_bready}};

`ifndef SYNTHESIS
  a_dev : assert property (@(posedge clk) disable iff (!rst_n) d_arv |-> s_arlen == 8'd0)
  else $error("burst to a device");
  a_full : assert property (@(posedge clk) disable iff (!rst_n) s_arvalid && s_arlen != 8'd0 |-> s_arsize == 3'd4 && s_araddr[3:0] == 4'd0)
  else $error("burst of narrow beats");
`endif
endmodule
