// ============================================================================
// ts_lvram : the memories of the core for an FPGA
//
// Tessara-RV64 connects the core to SRAM macros in rtl/lv_top.sv.  These modules have the names and pins of the macros and are made of
// block RAM.  What the core expects of them is in lv_pkg.sv: inputs with the rising edge, data for the end of the next clock, no
// use of data that are read and written at the same time.  Enables are active low.
// ============================================================================

// one port; G: bits per write enable
module ts_ram_1rw #(
    parameter int unsigned D = 64,
    W = 128,
    G = 8
) (
    input  logic                 clk,
    csb,
    web,
    input  logic [      W/G-1:0] wmask,
    input  logic [$clog2(D)-1:0] addr,
    input  logic [        W-1:0] din,
    output logic [        W-1:0] dout
);
  if (G == 8) begin : g_byte  // byte enables of the block RAM
    (* ram_style = "block" *) logic [W-1:0] mem[D];
    always_ff @(posedge clk)
      if (~csb) begin
        if (~web) begin
          for (int i = 0; i < W / 8; i++) if (wmask[i]) mem[addr][i*8+:8] <= din[i*8+:8];
        end else dout <= mem[addr];
      end
  end else begin : g_grp  // a memory for every group
    for (genvar i = 0; i < W / G; i++) begin : g_m
      (* ram_style = "block" *) logic [G-1:0] mem[D];
      always_ff @(posedge clk)
        if (~csb) begin
          if (~web) begin
            if (wmask[i]) mem[addr] <= din[i*G+:G];
          end else dout[i*G+:G] <= mem[addr];
        end
    end
  end
endmodule

// port 0 writes, port 1 reads
module ts_ram_1r1w #(
    parameter int unsigned D = 512,
    W = 16,
    G = W
) (
    input  logic                 clk,
    csb0,
    csb1,
    input  logic [      W/G-1:0] wmask,
    input  logic [$clog2(D)-1:0] wa,
    ra,
    input  logic [        W-1:0] din,
    output logic [        W-1:0] dout
);
  for (genvar i = 0; i < W / G; i++) begin : g_m
    (* ram_style = "block" *) logic [G-1:0] mem[D];
    always_ff @(posedge clk) if (~csb0 & wmask[i]) mem[wa] <= din[i*G+:G];
    always_ff @(posedge clk) if (~csb1) dout[i*G+:G] <= mem[ra];
  end
endmodule

module lvram_ic_tag (
    input  logic         clk0, csb0, web0,
    input  logic [  7:0] wmask0,
    input  logic [  5:0] addr0,
    input  logic [223:0] din0,
    output logic [223:0] dout0
);
  ts_ram_1rw #(.D(64), .W(224), .G(28)) u (.clk(clk0), .csb(csb0), .web(web0), .wmask(wmask0), .addr(addr0), .din(din0), .dout(dout0));
endmodule

module lvram_dc_tag (
    input  logic        clk0, csb0, web0,
    input  logic [ 3:0] wmask0,
    input  logic [ 5:0] addr0,
    input  logic [79:0] din0,
    output logic [79:0] dout0
);
  ts_ram_1rw #(.D(64), .W(80), .G(20)) u (.clk(clk0), .csb(csb0), .web(web0), .wmask(wmask0), .addr(addr0), .din(din0), .dout(dout0));
endmodule

module lvram_dc_dat (
    input  logic         clk0, csb0, web0,
    input  logic [ 15:0] wmask0,
    input  logic [  7:0] addr0,
    input  logic [127:0] din0,
    output logic [127:0] dout0
);
  ts_ram_1rw #(.D(256), .W(128), .G(8)) u (.clk(clk0), .csb(csb0), .web(web0), .wmask(wmask0), .addr(addr0), .din(din0), .dout(dout0));
endmodule

module lvram_stlb (
    input  logic         clk0, csb0, web0,
    input  logic [  3:0] wmask0,
    input  logic [  6:0] addr0,
    input  logic [279:0] din0,
    output logic [279:0] dout0
);
  ts_ram_1rw #(.D(128), .W(280), .G(70)) u (.clk(clk0), .csb(csb0), .web(web0), .wmask(wmask0), .addr(addr0), .din(din0), .dout(dout0));
endmodule

module lvram_btb (
    input  logic        clk0, csb0,
    input  logic [ 8:0] addr0,
    input  logic [58:0] din0,
    input  logic        clk1, csb1,
    input  logic [ 8:0] addr1,
    output logic [58:0] dout1
);
  ts_ram_1r1w #(.D(512), .W(59)) u (.clk(clk0), .csb0, .csb1, .wmask(1'b1), .wa(addr0), .ra(addr1), .din(din0), .dout(dout1));
  wire unused = clk1;
endmodule

module lvram_bht (
    input  logic        clk0, csb0,
    input  logic [ 3:0] wmask0,
    input  logic [10:0] addr0,
    input  logic [ 7:0] din0,
    input  logic        clk1, csb1,
    input  logic [10:0] addr1,
    output logic [ 7:0] dout1
);
  ts_ram_1r1w #(.D(2048), .W(8), .G(2)) u (.clk(clk0), .csb0, .csb1, .wmask(wmask0), .wa(addr0), .ra(addr1), .din(din0), .dout(dout1));
  wire unused = clk1;
endmodule

module lvram_tage (
    input  logic        clk0, csb0,
    input  logic [ 8:0] addr0,
    input  logic [15:0] din0,
    input  logic        clk1, csb1,
    input  logic [ 8:0] addr1,
    output logic [15:0] dout1
);
  ts_ram_1r1w #(.D(512), .W(16)) u (.clk(clk0), .csb0, .csb1, .wmask(1'b1), .wa(addr0), .ra(addr1), .din(din0), .dout(dout1));
  wire unused = clk1;
endmodule
