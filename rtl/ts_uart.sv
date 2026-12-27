// ============================================================================
// ts_uart : serial port with the registers of a 16550A, one byte each, FIFOs of 16 bytes
//
// Bit rate = clk / (16 * divisor).  Device tree: compatible = "ns16550a", clock-frequency = clock of the CPU.
// The modem inputs read as connected (CTS, DSR, DCD), as nothing is on them.
// ============================================================================
module ts_uart
  import ts_pkg::*;
(
    input  logic     clk,
    input  logic     rst_n,
    input  logic     sel,
    input  reg_req_t req,
    output reg_rsp_t rsp,
    output logic     irq,
    output logic     txd,
    input  logic     rxd
);
  // ------------------------------------------------------------ registers
  logic [3:0] ier;
  logic [7:0] lcr, scr;
  logic [4:0] mcr;
  logic [15:0] dv;
  logic fen;
  logic [1:0] trg;
  logic wr, rd;
  logic [2:0] a;
  logic [7:0] wd, q;
  always_comb begin  // the byte of the access
    a = req.addr[2:0];
    if (req.strb[a] == 1'b0) a = {req.addr[2], 2'b00};
    wd = req.wdata[{a, 3'b000}+:8];
  end
  assign wr = sel & req.valid & req.we;
  assign rd = sel & req.valid & ~req.we;
  logic dlab;
  assign dlab = lcr[7];

  // ------------------------------------------------------------ clock enable, 16 per bit
  logic [15:0] dc;
  logic        ce;
  assign ce = dc == '0;
  always_ff @(posedge clk or negedge rst_n)
    if (!rst_n) dc <= '0;
    else dc <= (ce || (wr & dlab & (a[2:1] == 2'b00))) ? (dv == '0 ? '0 : dv - 1'b1) : dc - 1'b1;

  // ------------------------------------------------------------ transmitter
  logic [7:0] tf[16];
  logic [4:0] tw, tr, tn;
  logic t_full, t_empty, t_push, t_busy, t_out, thri;
  logic [3:0] t_ce;
  logic [3:0] t_bit;  // 0: start, 1 to 8: data, 9: parity, 10, 11: stop
  logic [7:0] t_sh;
  logic t_par, t_go;
  assign tn      = tw - tr;
  assign t_full  = fen ? tn == 5'd16 : tn != '0;
  assign t_empty = tn == '0;
  assign t_push  = wr & ~dlab & (a == 3'd0) & ~t_full;
  assign t_go    = ce & ~t_busy & ~t_empty;
  logic [3:0] last_data;
  assign last_data = 4'd5 + {2'd0, lcr[1:0]};
  always_ff @(posedge clk) if (t_push) tf[tw[3:0]] <= wd;
  always_ff @(posedge clk or negedge rst_n)
    if (!rst_n) begin
      tw     <= '0;
      tr     <= '0;
      t_busy <= 1'b0;
      t_ce   <= '0;
      t_bit  <= '0;
      t_sh   <= '0;
      t_par  <= 1'b0;
      t_out  <= 1'b1;
    end else begin
      if (t_push) tw <= tw + 1'b1;
      if (t_go) begin
        t_busy <= 1'b1;
        t_bit  <= '0;
        t_ce   <= '0;
        t_sh   <= tf[tr[3:0]];
        tr     <= tr + 1'b1;
        t_par  <= ~lcr[4];
        t_out  <= 1'b0;
      end else if (ce & t_busy) begin
        t_ce <= t_ce + 1'b1;
        if (&t_ce) begin
          if (t_bit < last_data) begin
            t_out <= t_sh[0];
            t_par <= t_par ^ t_sh[0];
            t_sh  <= t_sh >> 1;
            t_bit <= t_bit + 1'b1;
          end else if (t_bit < 4'd9 && lcr[3]) begin
            t_out <= lcr[5] ? ~lcr[4] : t_par;
            t_bit <= 4'd9;
          end else if (t_bit < 4'd10) begin
            t_out <= 1'b1;
            t_bit <= lcr[2] ? 4'd10 : 4'd11;
          end else if (t_bit == 4'd10) t_bit <= 4'd11;
          else t_busy <= 1'b0;
        end
      end
      if (wr & ~dlab & (a == 3'd2) & wd[2]) begin
        tw <= '0;
        tr <= '0;
      end
    end
  assign txd = (t_out | mcr[4]) & ~lcr[6];

  // ------------------------------------------------------------ receiver
  logic [10:0] rf[16];  // {break, framing, parity, data}
  logic [4:0] rw, rr, rn;
  logic [1:0] r_s;
  logic r_in, r_busy, r_par, r_push, r_full, r_ne, ovr, r_perr, r_any;
  logic [3:0] r_ce, r_bit;
  logic [7:0] r_sh;
  logic [10:0] r_word, r_head;
  logic [9:0] r_to;
  assign r_in   = mcr[4] ? t_out : r_s[1];
  assign rn     = rw - rr;
  assign r_ne   = rn != '0;
  assign r_full = fen ? rn == 5'd16 : r_ne;
  assign r_head = r_ne ? rf[rr[3:0]] : '0;
  always_ff @(posedge clk or negedge rst_n)
    if (!rst_n) r_s <= '1;
    else r_s <= {r_s[0], rxd};
  always_ff @(posedge clk) if (r_push & ~r_full) rf[rw[3:0]] <= r_word;
  always_ff @(posedge clk or negedge rst_n)
    if (!rst_n) begin
      r_busy <= 1'b0;
      r_ce   <= '0;
      r_bit  <= '0;
      r_sh   <= '0;
      r_par  <= 1'b0;
      r_perr <= 1'b0;
      r_any  <= 1'b0;
      r_push <= 1'b0;
      r_word <= '0;
      rw     <= '0;
      rr     <= '0;
      ovr    <= 1'b0;
      r_to   <= '0;
    end else begin
      r_push <= 1'b0;
      if (ce & ~r_busy) begin
        r_ce  <= '0;
        r_bit <= '0;
        if (~r_in & ~r_word[10]) begin
          r_busy <= 1'b1;
          r_sh   <= '0;
          r_par  <= ~lcr[4];
          r_perr <= 1'b0;
          r_any  <= 1'b0;
        end
        if (r_in) r_word[10] <= 1'b0;  // the line is idle again after a break
      end else if (ce) begin
        r_ce <= r_ce + 1'b1;
        if (r_ce == 4'd6) begin  // the middle of a bit
          r_any <= r_any | r_in;
          if (r_bit == '0) begin
            if (r_in) r_busy <= 1'b0;  // only a spike
          end else if (r_bit <= last_data) begin
            r_sh  <= r_sh | (8'(r_in) << (r_bit - 1'b1));
            r_par <= r_par ^ r_in;
          end else if (r_bit == 4'd9) r_perr <= r_in != (lcr[5] ? ~lcr[4] : r_par);
          else begin
            r_push <= 1'b1;
            r_word <= {~r_any & ~r_in, ~r_in, r_perr, r_sh};
            r_busy <= 1'b0;
          end
        end
        if (&r_ce) r_bit <= r_bit == last_data ? (lcr[3] ? 4'd9 : 4'd10) : r_bit + 1'b1;
      end
      if (r_push) begin
        if (r_full) ovr <= 1'b1;
        else rw <= rw + 1'b1;
      end
      if (rd & ~dlab & (a == 3'd0) & r_ne) rr <= rr + 1'b1;
      if (rd & (a == 3'd5)) ovr <= 1'b0;
      // four characters without anything new: interrupt although the trigger level is not reached
      if (r_push | (rd & ~dlab & (a == 3'd0)) | ~r_ne) r_to <= '0;
      else if (ce & ~(&r_to)) r_to <= r_to + 1'b1;
      if (wr & ~dlab & (a == 3'd2) & (wd[1] | (wd[0] != fen))) begin
        rw <= '0;
        rr <= '0;
      end
    end

  // ------------------------------------------------------------ interrupts
  logic i_line, i_rx, i_to;
  logic [3:0] iid;
  logic [4:0] lvl;
  always_comb begin
    unique case (trg)
      2'd0:    lvl = 5'd1;
      2'd1:    lvl = 5'd4;
      2'd2:    lvl = 5'd8;
      default: lvl = 5'd14;
    endcase
    i_line = ovr | (|r_head[10:8]);
    i_rx   = fen ? rn >= lvl : r_ne;
    i_to   = fen & r_ne & (r_to >= 10'd640);
    if (ier[2] & i_line) iid = 4'h6;
    else if (ier[0] & i_rx) iid = 4'h4;
    else if (ier[0] & i_to) iid = 4'hc;
    else if (ier[1] & thri) iid = 4'h2;
    else iid = 4'h1;
  end
  always_ff @(posedge clk or negedge rst_n)
    if (!rst_n) irq <= 1'b0;
    else irq <= ~iid[0];

  always_ff @(posedge clk or negedge rst_n)
    if (!rst_n) begin
      ier  <= '0;
      lcr  <= 8'h03;
      mcr  <= '0;
      scr  <= '0;
      dv   <= 16'd1;
      fen  <= 1'b0;
      trg  <= '0;
      thri <= 1'b0;
    end else begin
      if (t_go && tn == 5'd1) thri <= 1'b1;  // the holding register has become empty
      if (rd && a == 3'd2 && iid == 4'h2) thri <= 1'b0;
      if (wr)
        unique case (a)
          3'd0: if (dlab) dv[7:0] <= wd; else thri <= 1'b0;
          3'd1:
          if (dlab) dv[15:8] <= wd;
          else begin
            ier <= wd[3:0];
            if (wd[1] & ~ier[1] & t_empty) thri <= 1'b1;
          end
          3'd2: begin
            fen <= wd[0];
            trg <= wd[7:6];
          end
          3'd3: lcr <= wd;
          3'd4: mcr <= wd[4:0];
          3'd7: scr <= wd;
          default: ;
        endcase
    end
  always_comb begin
    unique case (a)
      3'd0:    q = dlab ? dv[7:0] : r_head[7:0];
      3'd1:    q = dlab ? dv[15:8] : {4'd0, ier};
      3'd2:    q = {{2{fen}}, 2'b00, iid};
      3'd3:    q = lcr;
      3'd4:    q = {3'd0, mcr};
      3'd5:    q = {fen & (|r_head[10:8]), t_empty & ~t_busy, t_empty, r_head[10:8], ovr, r_ne};
      3'd6:    q = mcr[4] ? {mcr[3], mcr[2], mcr[0], mcr[1], 4'd0} : 8'hb0;
      default: q = scr;
    endcase
    rsp = '{ready: 1'b1, err: 1'b0, rdata: {8{q}}};
  end
endmodule
