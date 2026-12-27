// Ports of the Xilinx cells and of the DDR4 IP, only for the lint
/* verilator lint_off DECLFILENAME */
/* verilator lint_off UNDRIVEN */
module MMCME4_BASE #(
    parameter real CLKIN1_PERIOD = 0.0, parameter int DIVCLK_DIVIDE = 1, parameter real CLKFBOUT_MULT_F = 5.0, parameter real CLKOUT0_DIVIDE_F = 1.0,
    parameter int CLKOUT1_DIVIDE = 1
) (
    input logic CLKIN1, RST, PWRDWN, CLKFBIN,
    output logic CLKFBOUT, CLKFBOUTB, CLKOUT0, CLKOUT0B, CLKOUT1, CLKOUT1B, CLKOUT2, CLKOUT2B, CLKOUT3, CLKOUT3B, CLKOUT4, CLKOUT5, CLKOUT6, LOCKED
);
endmodule
module BUFG (input logic I, output logic O); assign O = I; endmodule
module BUFGMUX_CTRL (input logic I0, I1, S, output logic O); assign O = S ? I1 : I0; endmodule
module ODDRE1 (input logic C, D1, D2, SR, output logic Q); endmodule
module IOBUF (inout wire IO, input logic I, T, output logic O); assign IO = T ? 1'bz : I; assign O = IO; endmodule
module OBUFT (output wire O, input logic I, T); assign O = T ? 1'bz : I; endmodule
module ddr4_0 (
    input logic c0_sys_clk_p, c0_sys_clk_n, sys_rst,
    output logic c0_ddr4_act_n, output logic [16:0] c0_ddr4_adr, output logic [1:0] c0_ddr4_ba, output logic [0:0] c0_ddr4_bg, c0_ddr4_cke, c0_ddr4_odt, c0_ddr4_cs_n,
    c0_ddr4_ck_t, c0_ddr4_ck_c, output logic c0_ddr4_reset_n, inout wire [7:0] c0_ddr4_dm_dbi_n, inout wire [63:0] c0_ddr4_dq, inout wire [7:0] c0_ddr4_dqs_t, c0_ddr4_dqs_c,
    output logic dbg_clk, output logic [511:0] dbg_bus, output logic c0_ddr4_ui_clk, c0_ddr4_ui_clk_sync_rst, c0_init_calib_complete, input logic c0_ddr4_aresetn,
    input logic [6:0] c0_ddr4_s_axi_awid, input logic [31:0] c0_ddr4_s_axi_awaddr, input logic [7:0] c0_ddr4_s_axi_awlen, input logic [2:0] c0_ddr4_s_axi_awsize,
    input logic [1:0] c0_ddr4_s_axi_awburst, input logic [0:0] c0_ddr4_s_axi_awlock, input logic [3:0] c0_ddr4_s_axi_awcache, input logic [2:0] c0_ddr4_s_axi_awprot,
    input logic [3:0] c0_ddr4_s_axi_awqos, input logic c0_ddr4_s_axi_awvalid, output logic c0_ddr4_s_axi_awready,
    input logic [127:0] c0_ddr4_s_axi_wdata, input logic [15:0] c0_ddr4_s_axi_wstrb, input logic c0_ddr4_s_axi_wlast, c0_ddr4_s_axi_wvalid, output logic c0_ddr4_s_axi_wready,
    output logic [6:0] c0_ddr4_s_axi_bid, output logic [1:0] c0_ddr4_s_axi_bresp, output logic c0_ddr4_s_axi_bvalid, input logic c0_ddr4_s_axi_bready,
    input logic [6:0] c0_ddr4_s_axi_arid, input logic [31:0] c0_ddr4_s_axi_araddr, input logic [7:0] c0_ddr4_s_axi_arlen, input logic [2:0] c0_ddr4_s_axi_arsize,
    input logic [1:0] c0_ddr4_s_axi_arburst, input logic [0:0] c0_ddr4_s_axi_arlock, input logic [3:0] c0_ddr4_s_axi_arcache, input logic [2:0] c0_ddr4_s_axi_arprot,
    input logic [3:0] c0_ddr4_s_axi_arqos, input logic c0_ddr4_s_axi_arvalid, output logic c0_ddr4_s_axi_arready,
    output logic [6:0] c0_ddr4_s_axi_rid, output logic [127:0] c0_ddr4_s_axi_rdata, output logic [1:0] c0_ddr4_s_axi_rresp, output logic c0_ddr4_s_axi_rlast, c0_ddr4_s_axi_rvalid,
    input logic c0_ddr4_s_axi_rready
);
endmodule
