// ============================================================================
// ts_display : reads a picture from memory and sends it to the HDMI transmitter
//
//   registers (clock of the CPU) -> ts_dsp_dma (clock of the memory) -> FIFO -> ts_dsp_out (pixel clock)
//
// Registers, 32 bits:
//   0x00 CTRL    bit 0: on, bits 2:1: format (fmt_e in ts_pkg), bit 4: interrupt at the end of the picture,
//                bit 8: pixel clock, 0: 148.5 MHz, 1: 74.25 MHz (output pclk_sel; only change it while the display is off)
//   0x04 STATUS  bit 0: a picture has ended, bit 1: the memory was too slow, the rest of a picture was black.  Write 1: clear
//   0x08 FRAMES  pictures shown so far
//   0x10 ADDR    address of the first pixel, a multiple of 64.  Bit 31 is ignored, see ts_pkg
//   0x14 STRIDE  bytes from one row to the next, a multiple of 64
//   0x20 HRES  0x24 HFP  0x28 HSW  0x2C HBP    pixels: picture, front porch, sync pulse, back porch
//   0x30 VRES  0x34 VFP  0x38 VSW  0x3C VBP    rows
//   0x40 POL     bit 0: hsync, bit 1: vsync; 1: the pulse is high
// After reset the timing is 1920x1080 at 60 Hz.
//
// A new address, stride or format takes effect with the next picture.  STATUS bit 0 comes at the beginning of the blanking: what was
// written before it is used for the next picture, what is written after it for the one behind that, or already for the next one.
// ============================================================================
module ts_display
  import ts_pkg::*;
#(
    parameter logic [AW-1:0] DRAM_BYTES = 40'h1_0000_0000
) (
    // registers
    input  logic        clk,
    input  logic        rst_n,
    input  logic        sel,
    input  reg_req_t    req,
    output reg_rsp_t    rsp,
    output logic        irq,
    output logic        pclk_sel,
    // memory
    input  logic        m_clk,
    input  logic        m_rst_n,
    output logic        m_arvalid,
    input  logic        m_arready,
    output ax_t         m_ar,
    input  logic        m_rvalid,
    input  r_t          m_r,
    // pixels
    input  logic        p_clk,
    input  logic        p_rst_n,
    output logic        de,
    output logic        hsync,
    output logic        vsync,
    output logic [23:0] rgb
);
  localparam int unsigned FD = 1024;  // words of 16 bytes, two rows of 1920 pixels

  // ------------------------------------------------------------ registers
  tim_cfg_t t, t_p;
  dma_cfg_t d, d_m;
  logic ien, done, slow, p_done, p_slow, c_done, c_slow;
  logic [31:0] frames, wd, q, addr;
  logic [15:0] stride;
  logic wr;
  logic [4:0] a;
  assign wr = sel & req.valid & req.we;
  assign a  = req.addr[6:2];
  assign wd = req.addr[2] ? req.wdata[63:32] : req.wdata[31:0];
  always_ff @(posedge clk or negedge rst_n)
    if (!rst_n) begin
      t <= '{en: 1'b0, fmt: FMT_RGBA8888, hres: 13'd1920, hfp: 13'd88, hsw: 13'd44, hbp: 13'd148, vres: 13'd1080, vfp: 13'd4, vsw: 13'd5, vbp: 13'd36,
             hneg: 1'b0, vneg: 1'b0};
      addr     <= '0;
      stride   <= '0;
      ien      <= 1'b0;
      pclk_sel <= 1'b0;
      done     <= 1'b0;
      slow     <= 1'b0;
      frames   <= '0;
    end else begin
      if (c_done) begin
        done   <= 1'b1;
        frames <= frames + 1'b1;
      end
      if (c_slow) slow <= 1'b1;
      if (wr)
        unique case (a)
          5'h00: begin
            t.en     <= wd[0];
            t.fmt    <= fmt_e'(wd[2:1]);
            ien      <= wd[4];
            pclk_sel <= wd[8];
          end
          5'h01: begin
            if (wd[0]) done <= c_done;
            if (wd[1]) slow <= c_slow;
          end
          5'h04: addr <= {wd[31:6], 6'd0};
          5'h05: stride <= {wd[15:6], 6'd0};
          5'h08: t.hres <= wd[12:0];
          5'h09: t.hfp <= wd[12:0];
          5'h0a: t.hsw <= wd[12:0];
          5'h0b: t.hbp <= wd[12:0];
          5'h0c: t.vres <= wd[12:0];
          5'h0d: t.vfp <= wd[12:0];
          5'h0e: t.vsw <= wd[12:0];
          5'h0f: t.vbp <= wd[12:0];
          5'h10: {t.vneg, t.hneg} <= ~wd[1:0];
          default: ;
        endcase
    end
  assign d   = '{en: t.en, fmt: t.fmt, addr: addr, stride: stride, hres: t.hres, vres: t.vres};
  assign irq = done & ien;
  always_comb begin
    unique case (a)
      5'h00:   q = {23'd0, pclk_sel, 3'd0, ien, 1'b0, t.fmt, t.en};
      5'h01:   q = {30'd0, slow, done};
      5'h02:   q = frames;
      5'h04:   q = addr;
      5'h05:   q = 32'(stride);
      5'h08:   q = 32'(t.hres);
      5'h09:   q = 32'(t.hfp);
      5'h0a:   q = 32'(t.hsw);
      5'h0b:   q = 32'(t.hbp);
      5'h0c:   q = 32'(t.vres);
      5'h0d:   q = 32'(t.vfp);
      5'h0e:   q = 32'(t.vsw);
      5'h0f:   q = 32'(t.vbp);
      5'h10:   q = {30'd0, ~t.vneg, ~t.hneg};
      default: q = '0;
    endcase
    rsp = '{ready: 1'b1, err: 1'b0, rdata: {2{q}}};
  end

  // ------------------------------------------------------------ to the other clocks and back
  ts_word_cdc #(
      .W($bits(dma_cfg_t))
  ) u_cd (
      .s_clk  (clk),
      .s_rst_n(rst_n),
      .s_d    (d),
      .d_clk  (m_clk),
      .d_rst_n(m_rst_n),
      .d_q    (d_m)
  );
  ts_word_cdc #(
      .W($bits(tim_cfg_t))
  ) u_ct (
      .s_clk  (clk),
      .s_rst_n(rst_n),
      .s_d    (t),
      .d_clk  (p_clk),
      .d_rst_n(p_rst_n),
      .d_q    (t_p)
  );
  ts_pulse u_pd (
      .s_clk  (p_clk),
      .s_rst_n(p_rst_n),
      .s_p    (p_done),
      .d_clk  (clk),
      .d_rst_n(rst_n),
      .d_p    (c_done)
  );
  ts_pulse u_ps (
      .s_clk  (p_clk),
      .s_rst_n(p_rst_n),
      .s_p    (p_slow),
      .d_clk  (clk),
      .d_rst_n(rst_n),
      .d_p    (c_slow)
  );
  logic p_start, m_start;
  ts_pulse u_pm (
      .s_clk  (p_clk),
      .s_rst_n(p_rst_n),
      .s_p    (p_start),
      .d_clk  (m_clk),
      .d_rst_n(m_rst_n),
      .d_p    (m_start)
  );

  // ------------------------------------------------------------ data
  logic f_wv, f_rv, f_rr, f_wr, f_sof, p_sof;
  logic [DW-1:0] f_wd, p_wd;
  logic [$clog2(FD):0] f_free;
  ts_dsp_dma #(
      .FD        (FD),
      .DRAM_BYTES(DRAM_BYTES)
  ) u_dma (
      .clk    (m_clk),
      .rst_n  (m_rst_n),
      .cfg    (d_m),
      .start  (m_start),
      .arvalid(m_arvalid),
      .arready(m_arready),
      .ar     (m_ar),
      .rvalid (m_rvalid),
      .r      (m_r),
      .free   (f_free),
      .wvalid (f_wv),
      .sof    (f_sof),
      .wdata  (f_wd)
  );
  ts_afifo #(
      .W    (DW + 1),
      .D    (FD),
      .STYLE("block")
  ) u_f (
      .w_clk  (m_clk),
      .w_rst_n(m_rst_n),
      .w_valid(f_wv),
      .w_ready(f_wr),
      .w_data ({f_sof, f_wd}),
      .w_free (f_free),
      .r_clk  (p_clk),
      .r_rst_n(p_rst_n),
      .r_valid(f_rv),
      .r_ready(f_rr),
      .r_data ({p_sof, p_wd})
  );
  ts_dsp_out u_out (
      .clk  (p_clk),
      .rst_n(p_rst_n),
      .cfg  (t_p),
      .start(p_start),
      .done (p_done),
      .slow (p_slow),
      .valid(f_rv),
      .ready(f_rr),
      .sof  (p_sof),
      .data (p_wd),
      .de,
      .hsync,
      .vsync,
      .rgb
  );
`ifndef SYNTHESIS
  a_room : assert property (@(posedge m_clk) disable iff (!m_rst_n) f_wv |-> f_wr)
  else $error("pixels without room");
`else
  wire unused = f_wr;
`endif
endmodule

// ---------------------------------------------------------------- reader
// One picture for every start pulse.  Each row starts with a new word.  The first word of a picture is marked.
module ts_dsp_dma
  import ts_pkg::*;
#(
    parameter int unsigned FD = 1024,
    parameter logic [AW-1:0] DRAM_BYTES = 40'h1_0000_0000
) (
    input  logic                clk,
    input  logic                rst_n,
    input  dma_cfg_t            cfg,
    input  logic                start,
    output logic                arvalid,
    input  logic                arready,
    output ax_t                 ar,
    input  logic                rvalid,
    input  r_t                  r,
    input  logic [$clog2(FD):0] free,
    output logic                wvalid,
    output logic                sof,
    output logic [      DW-1:0] wdata
);
  localparam int unsigned FA = $clog2(FD);
  typedef enum logic [2:0] { IDLE, WAIT, ROW, LEN, ASK, NEXT } st_e;
  st_e st;
  dma_cfg_t c;
  logic [30:0] row, a;
  logic [11:0] beats, left;
  logic [4:0] n, to_end;
  logic [12:0] y;
  logic [FA:0] due;
  logic room, again, first;
  assign to_end = 5'd16 - {1'b0, a[7:4]};  // a burst ends at a multiple of 256 bytes
  always_ff @(posedge clk or negedge rst_n)
    if (!rst_n) begin
      st      <= IDLE;
      c       <= '0;
      row     <= '0;
      a       <= '0;
      beats   <= '0;
      left    <= '0;
      n       <= '0;
      y       <= '0;
      due     <= '0;
      room    <= 1'b0;
      again   <= 1'b0;
      first   <= 1'b0;
      arvalid <= 1'b0;
      wvalid  <= 1'b0;
      sof     <= 1'b0;
    end else begin
      due  <= due + ((arvalid & arready) ? (FA + 1)'(n) : '0) - (FA + 1)'(rvalid);
      room <= {1'b0, free} >= {1'b0, due} + (FA + 2)'(48);
      if (start) again <= 1'b1;
      if (rvalid) first <= 1'b0;
      wvalid <= rvalid;
      sof    <= first;
      if (arready) arvalid <= 1'b0;
      unique case (st)
        IDLE: if (again) st <= WAIT;
        WAIT:  // nothing of an old picture is under way
        if (due == '0 && !rvalid) begin
          again <= start;
          c     <= cfg;
          row   <= cfg.addr[30:0];
          beats <= cfg.fmt == FMT_RGB565 ? 12'((14'(cfg.hres) + 14'd7) >> 3) : 12'((14'(cfg.hres) + 14'd3) >> 2);
          y     <= '0;
          first <= cfg.en;
          st    <= (cfg.en && cfg.hres != '0 && cfg.vres != '0) ? ROW : IDLE;
        end
        ROW: begin
          a    <= row;
          left <= beats;
          st   <= LEN;
        end
        LEN: begin
          n  <= left < 12'(to_end) ? left[4:0] : to_end;
          st <= again ? WAIT : ASK;
        end
        ASK:
        if (room) begin
          arvalid <= 1'b1;
          st      <= NEXT;
        end
        default:
        if (arready) begin
          a    <= a + {22'd0, n, 4'd0};
          left <= left - 12'(n);
          if (left != 12'(n)) st <= LEN;
          else begin
            row <= row + {15'd0, c.stride};
            y   <= y + 1'b1;
            st  <= y + 1'b1 == c.vres ? IDLE : ROW;
          end
        end
      endcase
    end
  always_ff @(posedge clk) wdata <= r.data;
  assign ar = '{err: {9'd0, a} >= DRAM_BYTES, addr: MAW'(a), id: '0, len: {3'd0, n - 5'd1}, burst: 2'b01};
  wire unused = &{1'b0, r, c};
endmodule

// ---------------------------------------------------------------- timing and pixels
// A row begins with its picture, a picture with its first row; the blanking follows.
// If a word is missing when it is needed, the rest of the picture is black and the next one starts in place again.
module ts_dsp_out
  import ts_pkg::*;
(
    input  logic          clk,
    input  logic          rst_n,
    input  tim_cfg_t      cfg,
    output logic          start,  // the reader can fetch the next picture
    output logic          done,   // a picture has ended
    output logic          slow,
    input  logic          valid,
    output logic          ready,
    input  logic          sof,
    input  logic [DW-1:0] data,
    output logic          de,
    output logic          hsync,
    output logic          vsync,
    output logic [  23:0] rgb
);
  tim_cfg_t c;
  logic on, was, lost;
  logic [12:0] x, y, h1, h2, h3, v1, v2, v3;  // last pixel or row of: picture and front porch, with sync, all
  logic h_last, v_last;
  assign h_last = x == h3;
  assign v_last = y == v3;
  // c only changes behind the last row, or while the display is off
  always_ff @(posedge clk or negedge rst_n)
    if (!rst_n) begin
      c     <= '0;
      on    <= 1'b0;
      was   <= 1'b0;
      x     <= '0;
      y     <= '0;
      {h1, h2, h3, v1, v2, v3} <= '0;
      start <= 1'b0;
      done  <= 1'b0;
    end else begin
      start <= 1'b0;
      done  <= 1'b0;
      if (!on || (h_last && v_last)) c <= cfg;
      h1 <= c.hres + c.hfp;
      h2 <= c.hres + c.hfp + c.hsw;
      h3 <= c.hres + c.hfp + c.hsw + c.hbp - 1'b1;
      v1 <= c.vres + c.vfp;
      v2 <= c.vres + c.vfp + c.vsw;
      v3 <= c.vres + c.vfp + c.vsw + c.vbp - 1'b1;
      was <= c.en;
      if (!on) begin  // begins with the blanking, so that the reader has time
        on <= c.en & was;
        x  <= '0;
        y  <= c.vres;
        start <= c.en & was;
      end else begin
        x <= h_last ? '0 : x + 1'b1;
        if (h_last) begin
          y <= v_last ? '0 : y + 1'b1;
          if (v_last && !cfg.en) on <= 1'b0;
          if (y + 1'b1 == c.vres) {start, done} <= 2'b11;
        end
      end
    end

  // ------------------------------------------------------------ first stage: take a word
  logic act, act1, hs1, vs1, new_w, good, black;
  logic [2:0] i, i1;
  logic [DW-1:0] w;
  assign act   = on && x < c.hres && y < c.vres;
  assign i     = c.fmt == FMT_RGB565 ? x[2:0] : {1'b0, x[1:0]};
  assign new_w = act && i == '0;
  assign good  = valid && sof == (x == '0 && y == '0);
  assign ready = (new_w & good & ~lost) | (~sof & (lost | ~on | y >= c.vres));  // words of an old picture are dropped
  always_ff @(posedge clk or negedge rst_n)
    if (!rst_n) begin
      act1  <= 1'b0;
      hs1   <= 1'b0;
      vs1   <= 1'b0;
      i1    <= '0;
      lost  <= 1'b0;
      black <= 1'b1;
      slow  <= 1'b0;
    end else begin
      act1 <= act;
      hs1  <= (on && x >= h1 && x < h2) != c.hneg;
      // vsync changes with the leading edge of hsync; a row of the standards begins there, one of ours with its picture
      if (!on) vs1 <= c.vneg;
      else if (x == h1) vs1 <= (y + 1'b1 >= v1 && y + 1'b1 < v2) != c.vneg;
      i1   <= i;
      slow <= 1'b0;
      if (new_w) black <= lost | ~good;
      if (new_w & ~good & ~lost) begin
        lost <= 1'b1;
        slow <= 1'b1;
      end else if (y >= c.vres || !on) lost <= 1'b0;
    end
  always_ff @(posedge clk) if (new_w) w <= data;

  // ------------------------------------------------------------ second stage: choose the pixel; third: colours
  logic act2, hs2, vs2;
  logic [31:0] p;
  logic [15:0] h;
  assign h = p[15:0];
  always_ff @(posedge clk or negedge rst_n)
    if (!rst_n) begin
      {act2, hs2, vs2} <= '0;
      {de, hsync, vsync} <= '0;
      p   <= '0;
      rgb <= '0;
    end else begin
      {act2, hs2, vs2} <= {act1, hs1, vs1};
      p <= black ? '0 : c.fmt == FMT_RGB565 ? {16'd0, w[i1*16+:16]} : w[i1[1:0]*32+:32];
      {de, hsync, vsync} <= {act2, hs2, vs2};
      if (!act2) rgb <= '0;
      else
        unique case (c.fmt)
          FMT_RGBA8888: rgb <= p[31:8];
          FMT_BGRA8888: rgb <= {p[15:8], p[23:16], p[31:24]};
          FMT_RGB565:   rgb <= {h[15:11], h[15:13], h[10:5], h[10:9], h[4:0], h[4:2]};
          default:      rgb <= p[23:0];
        endcase
    end
endmodule
