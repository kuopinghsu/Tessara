// ============================================================================
// ts_bootmem : memory on the chip, holds the first program after reset
//
// AXI4 slave, 16 bytes per beat, INCR and WRAP bursts, one transaction at a time.  INIT: file for $readmemh, one
// word of 32 hexadecimal digits for every 16 bytes.
// ============================================================================
module ts_bootmem
  import ts_pkg::*;
#(
    parameter int unsigned BYTES = 65536,
    parameter              INIT  = ""
) (
    input  logic clk,
    input  logic rst_n,
    input  logic arvalid,
    output logic arready,
    input  ax_t  ar,
    output logic rvalid,
    input  logic rready,
    output r_t   r,
    input  logic awvalid,
    output logic awready,
    input  ax_t  aw,
    input  logic wvalid,
    output logic wready,
    input  w_t   w,
    output logic bvalid,
    input  logic bready,
    output b_t   b
);
  localparam int unsigned A = $clog2(BYTES / 16);
  (* ram_style = "block" *) logic [DW-1:0] mem[BYTES/16];
  if (INIT != "") begin : g_init
    initial $readmemh(INIT, mem);
  end

  typedef enum logic [1:0] { IDLE, RD, WR, RESP } st_e;
  st_e st;
  logic [A-1:0] a, a_n;
  logic [7:0] len, n;
  logic wrap, go, r_can;
  logic [IW-1:0] id;
  always_comb begin  // the next beat; a wrapped burst has 2, 4, 8 or 16 beats
    a_n = a + 1'b1;
    if (wrap) a_n = (a & ~A'(len)) | (a_n & A'(len));
  end
  assign arready = st == IDLE;
  assign awready = st == IDLE & ~arvalid;
  assign wready  = st == WR;
  assign bvalid  = st == RESP;
  assign b       = '{id: id, resp: OKAY};
  assign r_can   = ~rvalid | rready;
  assign go      = st == RD & r_can;
  always_ff @(posedge clk or negedge rst_n)
    if (!rst_n) begin
      st     <= IDLE;
      rvalid <= 1'b0;
      a      <= '0;
      len    <= '0;
      n      <= '0;
      wrap   <= 1'b0;
      id     <= '0;
    end else begin
      if (r_can) rvalid <= go;
      unique case (st)
        IDLE:
        if (arvalid | awvalid) begin
          st   <= arvalid ? RD : WR;
          a    <= arvalid ? ar.addr[A+3:4] : aw.addr[A+3:4];
          len  <= arvalid ? ar.len : aw.len;
          wrap <= (arvalid ? ar.burst : aw.burst) == 2'b10;
          id   <= arvalid ? ar.id : aw.id;
          n    <= '0;
        end
        RD:
        if (go) begin
          a <= a_n;
          n <= n + 1'b1;
          if (n == len) st <= IDLE;
        end
        WR:
        if (wvalid) begin
          a <= a_n;
          if (w.last) st <= RESP;
        end
        default: if (bready) st <= IDLE;
      endcase
    end
  logic [DW-1:0] q;
  always_ff @(posedge clk) begin
    if (go) q <= mem[a];
    if (st == WR && wvalid) for (int i = 0; i < DW / 8; i++) if (w.strb[i]) mem[a][i*8+:8] <= w.data[i*8+:8];
  end
  logic [IW-1:0] q_id;
  logic q_last;
  always_ff @(posedge clk)
    if (go) begin
      q_id   <= id;
      q_last <= n == len;
    end
  assign r = '{data: q, id: q_id, resp: OKAY, last: q_last};
  wire unused = &{1'b0, ar, aw};
endmodule
