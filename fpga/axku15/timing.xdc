# Clocks.  The IP makes the one of the board (sys_clk_p) and mem_clk, Vivado those of the two MMCMs.
#
# The clocks cross only in ts_cdc.sv and ts_mem_cdc.sv: single bits and Gray codes with two flip-flops, and data that rest before the other
# side looks at them.  The delay has to stay below one period of the faster clock, so that the bits of a Gray code arrive
# in order and data arrive before their pointer.  -datapath_only leaves out the hold check and the skew of the clocks.
set c_cpu  [get_clocks -of_objects [get_pins u_mmcm_sys/CLKOUT0]]
set c_gpu  [get_clocks -of_objects [get_pins u_mmcm_sys/CLKOUT1]]
set c_mem  [get_clocks -of_objects [get_pins u_ddr4/c0_ddr4_ui_clk]]
set c_p148 [get_clocks -of_objects [get_pins u_mmcm_pix/CLKOUT0]]
set c_p74  [get_clocks -of_objects [get_pins u_mmcm_pix/CLKOUT1]]

set_max_delay -datapath_only -from $c_cpu  -to $c_mem  3.300
set_max_delay -datapath_only -from $c_mem  -to $c_cpu  3.300
set_max_delay -datapath_only -from $c_gpu  -to $c_mem  3.300
set_max_delay -datapath_only -from $c_mem  -to $c_gpu  3.300
set_max_delay -datapath_only -from $c_mem  -to $c_p148 3.300
set_max_delay -datapath_only -from $c_p148 -to $c_mem  3.300
set_max_delay -datapath_only -from $c_mem  -to $c_p74  3.300
set_max_delay -datapath_only -from $c_p74  -to $c_mem  3.300
set_max_delay -datapath_only -from $c_cpu  -to $c_gpu  9.900
set_max_delay -datapath_only -from $c_gpu  -to $c_cpu  9.900
set_max_delay -datapath_only -from $c_cpu  -to $c_p148 6.700
set_max_delay -datapath_only -from $c_p148 -to $c_cpu  6.700
set_max_delay -datapath_only -from $c_cpu  -to $c_p74  6.700
set_max_delay -datapath_only -from $c_p74  -to $c_cpu  6.700

# only one of the two pixel clocks runs behind u_bufg_pix
set_clock_groups -physically_exclusive -group $c_p148 -group $c_p74

# pins without a clock: synchronized inside
set_false_path -from [get_ports {sys_rst_n uart_rxd hdmi_int_n hdmi_scl hdmi_sda jtag_tck jtag_tms jtag_tdi jtag_trst_n}]
set_false_path -to   [get_ports {uart_txd hdmi_scl hdmi_sda jtag_tdo {led[*]}}]
# The picture leaves with its clock, both from flip-flops in the output cells, so they need no delay constraint.
set_false_path -to   [get_ports {hdmi_clk hdmi_de hdmi_hsync hdmi_vsync {hdmi_d[*]}}]
