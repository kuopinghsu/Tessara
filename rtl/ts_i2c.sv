// ============================================================================
// ts_i2c : I2C master with the registers of the OpenCores core, one every 4 bytes
//
//   0x00 PRER low    0x04 PRER high    0x08 CTR: bit 7 enable, bit 6 interrupt    0x0C TXR (write), RXR (read)
//   0x10 CR (write): 7 START, 6 STOP, 5 READ, 4 WRITE, 3 answer to a byte read (1: NACK), 0 clear the interrupt
//        SR (read):  7 the slave gave no ACK, 6 bus busy, 5 arbitration lost, 1 transfer in progress, 0 interrupt
//
// SCL = clk / (5 * (PRER + 1)).  Device tree: compatible = "opencores,i2c-ocores", reg-shift = <2>, reg-io-width = <4>.
// scl_o, sda_o: 0 pulls the line low, 1 releases it.
// ============================================================================
module ts_i2c
  import ts_pkg::*;
(
    input  logic     clk,
    input  logic     rst_n,
    input  logic     sel,
    input  reg_req_t req,
    output reg_rsp_t rsp,
    output logic     irq,
    input  logic     scl_i,
    output logic     scl_o,
    input  logic     sda_i,
    output logic     sda_o
);
  logic [15:0] prer, cnt;
  logic en, ien, ifl, al, rxack, busy;
  logic [7:0] txr, sh, wd, q;
  logic wr;
  logic [2:0] a;
  assign wr = sel & req.valid & req.we;
  assign a  = req.addr[4:2];
  assign wd = req.addr[2] ? req.wdata[39:32] : req.wdata[7:0];

  // ------------------------------------------------------------ lines
  logic scl, sda, sda_q;
  ts_sync #(1'b1) u_scl (.clk, .rst_n, .d(scl_i), .q(scl));
  ts_sync #(1'b1) u_sda (.clk, .rst_n, .d(sda_i), .q(sda));

  // ------------------------------------------------------------ one step is a fifth of a bit
  typedef enum logic [2:0] { IDLE, START, BITS, ACK, STOP } st_e;
  st_e st;
  logic [2:0] ph, n;
  logic c_sto, c_rd, c_wr, c_nak, step;
  assign step = cnt == '0 && !(scl_o && !scl && ph inside {3'd2, 3'd3});  // a slave may hold SCL low
  always_ff @(posedge clk or negedge rst_n)
    if (!rst_n) begin
      prer  <= '1;
      cnt   <= '0;
      en    <= 1'b0;
      ien   <= 1'b0;
      ifl   <= 1'b0;
      al    <= 1'b0;
      rxack <= 1'b0;
      busy  <= 1'b0;
      txr   <= '0;
      sh    <= '0;
      sda_q <= 1'b1;
      st    <= IDLE;
      ph    <= '0;
      n     <= '0;
      {c_sto, c_rd, c_wr, c_nak} <= '0;
      scl_o <= 1'b1;
      sda_o <= 1'b1;
    end else begin
      sda_q <= sda;
      if (scl & sda_q & ~sda) busy <= 1'b1;
      if (scl & ~sda_q & sda) busy <= 1'b0;
      cnt <= (st == IDLE || cnt == '0) ? (step || st == IDLE ? prer : '0) : cnt - 1'b1;
      if (wr)
        unique case (a)
          3'd0: prer[7:0] <= wd;
          3'd1: prer[15:8] <= wd;
          3'd2: {en, ien} <= wd[7:6];
          3'd3: txr <= wd;
          3'd4: begin
            if (wd[0]) ifl <= 1'b0;
            if (en && st == IDLE && (|wd[7:4])) begin
              {c_sto, c_rd, c_wr, c_nak} <= {wd[6], wd[5], wd[4], wd[3]};
              sh <= wd[5] ? '0 : txr;
              n  <= 3'd7;
              ph <= '0;
              al <= 1'b0;
              st <= wd[7] ? START : (wd[5] | wd[4]) ? BITS : STOP;
            end
          end
          default: ;
        endcase
      if (st != IDLE && step) begin
        ph <= ph == 3'd4 ? '0 : ph + 1'b1;
        unique case (st)
          START: begin  // release both lines, then SDA falls while SCL is high
            unique case (ph)
              3'd0: sda_o <= 1'b1;
              3'd1: scl_o <= 1'b1;
              3'd3: sda_o <= 1'b0;
              3'd4: begin
                scl_o <= 1'b0;
                st    <= (c_rd | c_wr) ? BITS : c_sto ? STOP : IDLE;
                if (~(c_rd | c_wr | c_sto)) ifl <= 1'b1;
              end
              default: ;
            endcase
          end
          BITS: begin
            unique case (ph)
              3'd0: sda_o <= c_rd | sh[7];
              3'd1: scl_o <= 1'b1;
              3'd3: begin
                sh <= {sh[6:0], sda};
                if (c_wr & sda_o & ~sda) begin  // another master pulls
                  al    <= 1'b1;
                  ifl   <= 1'b1;
                  sda_o <= 1'b1;
                  scl_o <= 1'b1;
                  st    <= IDLE;
                end
              end
              3'd4: begin
                scl_o <= 1'b0;
                n     <= n - 1'b1;
                if (n == '0) st <= ACK;
              end
              default: ;
            endcase
          end
          ACK: begin
            unique case (ph)
              3'd0: sda_o <= c_rd ? c_nak : 1'b1;
              3'd1: scl_o <= 1'b1;
              3'd3: rxack <= sda;
              3'd4: begin
                scl_o <= 1'b0;
                st    <= c_sto ? STOP : IDLE;
                if (~c_sto) ifl <= 1'b1;
              end
              default: ;
            endcase
          end
          default: begin  // STOP: SDA rises while SCL is high
            unique case (ph)
              3'd0: sda_o <= 1'b0;
              3'd1: scl_o <= 1'b1;
              3'd3: sda_o <= 1'b1;
              3'd4: begin
                st  <= IDLE;
                ifl <= 1'b1;
              end
              default: ;
            endcase
          end
        endcase
      end
      if (~en) begin
        st    <= IDLE;
        scl_o <= 1'b1;
        sda_o <= 1'b1;
      end
    end
  assign irq = ifl & ien;
  always_comb begin
    unique case (a)
      3'd0:    q = prer[7:0];
      3'd1:    q = prer[15:8];
      3'd2:    q = {en, ien, 6'd0};
      3'd3:    q = sh;
      3'd4:    q = {rxack, busy, al, 3'd0, st != IDLE, ifl};
      default: q = '0;
    endcase
    rsp = '{ready: 1'b1, err: 1'b0, rdata: {2{24'd0, q}}};
  end
endmodule
