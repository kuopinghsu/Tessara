// ============================================================================
// Clock domain crossings: bits, resets, words, streams
// ============================================================================

// one bit that may change at any time
module ts_sync #(
    parameter bit INIT = 1'b0
) (
    input  logic clk,
    input  logic rst_n,
    input  logic d,
    output logic q
);
  (* ASYNC_REG = "TRUE" *) logic [1:0] s;
  always_ff @(posedge clk or negedge rst_n)
    if (!rst_n) s <= {2{INIT}};
    else s <= {s[0], d};
  assign q = s[1];
endmodule

// reset: begins at once, ends with the clock
module ts_rst_sync (
    input  logic clk,
    input  logic arst_n,
    output logic rst_n
);
  (* ASYNC_REG = "TRUE" *) logic [2:0] s;
  always_ff @(posedge clk or negedge arst_n)
    if (!arst_n) s <= '0;
    else s <= {s[1:0], 1'b1};
  assign rst_n = s[2];
endmodule

// one clock pulse becomes one clock pulse.  Pulses closer than about three clocks of the slower side can get lost
module ts_pulse (
    input  logic s_clk,
    input  logic s_rst_n,
    input  logic s_p,
    input  logic d_clk,
    input  logic d_rst_n,
    output logic d_p
);
  logic t, q, q1;
  always_ff @(posedge s_clk or negedge s_rst_n)
    if (!s_rst_n) t <= 1'b0;
    else t <= t ^ s_p;
  ts_sync u_s (
      .clk  (d_clk),
      .rst_n(d_rst_n),
      .d    (t),
      .q
  );
  always_ff @(posedge d_clk or negedge d_rst_n)
    if (!d_rst_n) q1 <= 1'b0;
    else q1 <= q;
  assign d_p = q ^ q1;
endmodule

// A word that changes seldom: the other side always sees a consistent copy, the last one in the end.  hold only changes while
// the other side does not look at it.
module ts_word_cdc #(
    parameter int unsigned W = 8
) (
    input  logic         s_clk,
    input  logic         s_rst_n,
    input  logic [W-1:0] s_d,
    input  logic         d_clk,
    input  logic         d_rst_n,
    output logic [W-1:0] d_q
);
  logic [W-1:0] hold;
  logic req, ack, ack_s, req_d, first;
  always_ff @(posedge s_clk or negedge s_rst_n)
    if (!s_rst_n) begin
      hold  <= '0;
      req   <= 1'b0;
      first <= 1'b1;
    end else if (req == ack_s && (first || hold != s_d)) begin
      hold  <= s_d;
      req   <= ~req;
      first <= 1'b0;
    end
  ts_sync u_a (
      .clk  (s_clk),
      .rst_n(s_rst_n),
      .d    (ack),
      .q    (ack_s)
  );
  ts_sync u_r (
      .clk  (d_clk),
      .rst_n(d_rst_n),
      .d    (req),
      .q    (req_d)
  );
  always_ff @(posedge d_clk or negedge d_rst_n)
    if (!d_rst_n) begin
      d_q <= '0;
      ack <= 1'b0;
    end else begin
      ack <= req_d;
      if (req_d != ack) d_q <= hold;
    end
endmodule

// Stream between two clocks: a FIFO with Gray coded pointers and an output register.  Both resets have to be active together.
module ts_afifo #(
    parameter int unsigned W     = 8,
    parameter int unsigned D     = 16,            // words, a power of two, at least 4
    parameter              STYLE = "distributed"  // or "block"
) (
    input  logic              w_clk,
    input  logic              w_rst_n,
    input  logic              w_valid,
    output logic              w_ready,
    input  logic [     W-1:0] w_data,
    output logic [$clog2(D):0] w_free,   // free words, may be too low for some clocks
    input  logic              r_clk,
    input  logic              r_rst_n,
    output logic              r_valid,
    input  logic              r_ready,
    output logic [     W-1:0] r_data
);
  localparam int unsigned A = $clog2(D);
  (* ram_style = STYLE *) logic [W-1:0] mem[D];
  logic [A:0] wp, wg, rp, rg, wp_n, rp_n;
  (* ASYNC_REG = "TRUE" *) logic [A:0] rg1, rg2, wg1, wg2;
  function automatic logic [A:0] gray(input logic [A:0] b);
    return b ^ (b >> 1);
  endfunction
  function automatic logic [A:0] bin(input logic [A:0] g);
    for (int i = 0; i <= A; i++) bin[i] = ^(g >> i);
  endfunction

  // write side
  logic [A:0] rb;
  assign w_free  = (A + 1)'(D) - (wp - rb);
  assign w_ready = w_free != '0;
  assign wp_n    = wp + 1'b1;
  always_ff @(posedge w_clk or negedge w_rst_n)
    if (!w_rst_n) begin
      wp  <= '0;
      wg  <= '0;
      rg1 <= '0;
      rg2 <= '0;
      rb  <= '0;
    end else begin
      if (w_valid & w_ready) begin
        wp <= wp_n;
        wg <= gray(wp_n);
      end
      rg1 <= rg;
      rg2 <= rg1;
      rb  <= bin(rg2);
    end
  always_ff @(posedge w_clk) if (w_valid & w_ready) mem[wp[A-1:0]] <= w_data;

  // read side
  logic ce;
  assign ce   = (rg != wg2) & (~r_valid | r_ready);
  assign rp_n = rp + 1'b1;
  always_ff @(posedge r_clk or negedge r_rst_n)
    if (!r_rst_n) begin
      rp      <= '0;
      rg      <= '0;
      wg1     <= '0;
      wg2     <= '0;
      r_valid <= 1'b0;
    end else begin
      wg1 <= wg;
      wg2 <= wg1;
      if (ce) begin
        rp <= rp_n;
        rg <= gray(rp_n);
      end
      if (ce) r_valid <= 1'b1;
      else if (r_ready) r_valid <= 1'b0;
    end
  always_ff @(posedge r_clk) if (ce) r_data <= mem[rp[A-1:0]];
endmodule

// FIFO in one clock with an output register
module ts_fifo #(
    parameter int unsigned W = 8,
    parameter int unsigned D = 16   // a power of two
) (
    input  logic         clk,
    input  logic         rst_n,
    input  logic         w_valid,
    output logic         w_ready,
    input  logic [W-1:0] w_data,
    output logic         r_valid,
    input  logic         r_ready,
    output logic [W-1:0] r_data
);
  localparam int unsigned A = $clog2(D);
  (* ram_style = "distributed" *) logic [W-1:0] mem[D];
  logic [A:0] wp, rp;
  logic ce;
  assign w_ready = (wp - rp) != (A + 1)'(D);
  assign ce      = (wp != rp) & (~r_valid | r_ready);
  always_ff @(posedge clk or negedge rst_n)
    if (!rst_n) begin
      wp      <= '0;
      rp      <= '0;
      r_valid <= 1'b0;
    end else begin
      if (w_valid & w_ready) wp <= wp + 1'b1;
      if (ce) rp <= rp + 1'b1;
      if (ce) r_valid <= 1'b1;
      else if (r_ready) r_valid <= 1'b0;
    end
  always_ff @(posedge clk) if (w_valid & w_ready) mem[wp[A-1:0]] <= w_data;
  always_ff @(posedge clk) if (ce) r_data <= mem[rp[A-1:0]];
endmodule
