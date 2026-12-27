# ==> TO DO: the pins between the module and your board <==
#
# The manual of the module gives only the memory pins (ddr4.xdc).  Where HDMI, UART, JTAG, button and LEDs are depends on the board:
# take the pins and the voltage from its schematic, remove the # and fill in <PIN>.  Until then build.tcl stops in front of the
# bitstream (NSTD-1, UCIO-1); synthesis, placement and timing work without them.
#
# HDMI here means a transmitter chip with a parallel input (ADV7511, or SiI9134 with its own table in sw/boot/main.c).  If the
# connector goes to transceivers (GTH/GTY) through a retimer, this interface does not fit: that needs an HDMI PHY behind ts_display.
#
# set_property -dict {PACKAGE_PIN <PIN> IOSTANDARD LVCMOS18} [get_ports sys_rst_n]
#
# set_property -dict {PACKAGE_PIN <PIN> IOSTANDARD LVCMOS18} [get_ports uart_txd]
# set_property -dict {PACKAGE_PIN <PIN> IOSTANDARD LVCMOS18} [get_ports uart_rxd]
#
# set_property -dict {PACKAGE_PIN <PIN> IOSTANDARD LVCMOS18 SLEW FAST DRIVE 8} [get_ports hdmi_clk]
# set_property -dict {PACKAGE_PIN <PIN> IOSTANDARD LVCMOS18 SLEW FAST DRIVE 8} [get_ports hdmi_de]
# set_property -dict {PACKAGE_PIN <PIN> IOSTANDARD LVCMOS18 SLEW FAST DRIVE 8} [get_ports hdmi_hsync]
# set_property -dict {PACKAGE_PIN <PIN> IOSTANDARD LVCMOS18 SLEW FAST DRIVE 8} [get_ports hdmi_vsync]
# set_property -dict {PACKAGE_PIN <PIN> IOSTANDARD LVCMOS18 SLEW FAST DRIVE 8} [get_ports {hdmi_d[0]}]     ;# .. hdmi_d[23], blue in 7:0
# set_property -dict {PACKAGE_PIN <PIN> IOSTANDARD LVCMOS18} [get_ports hdmi_int_n]
# set_property -dict {PACKAGE_PIN <PIN> IOSTANDARD LVCMOS18} [get_ports hdmi_scl]
# set_property -dict {PACKAGE_PIN <PIN> IOSTANDARD LVCMOS18} [get_ports hdmi_sda]
#
# set_property -dict {PACKAGE_PIN <PIN> IOSTANDARD LVCMOS18} [get_ports jtag_tck]
# set_property -dict {PACKAGE_PIN <PIN> IOSTANDARD LVCMOS18} [get_ports jtag_tms]
# set_property -dict {PACKAGE_PIN <PIN> IOSTANDARD LVCMOS18} [get_ports jtag_tdi]
# set_property -dict {PACKAGE_PIN <PIN> IOSTANDARD LVCMOS18} [get_ports jtag_tdo]
# set_property -dict {PACKAGE_PIN <PIN> IOSTANDARD LVCMOS18} [get_ports jtag_trst_n]
#
# set_property -dict {PACKAGE_PIN <PIN> IOSTANDARD LVCMOS18} [get_ports {led[0]}]                          ;# .. led[2]

# pins that may stay open
set_property PULLTYPE PULLUP   [get_ports {sys_rst_n uart_rxd hdmi_int_n hdmi_scl hdmi_sda jtag_tms jtag_tdi jtag_trst_n}]
set_property PULLTYPE PULLDOWN [get_ports jtag_tck]
