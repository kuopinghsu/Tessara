# ============================================================================
# Vivado build of the Tessara SoC for the XCKU15P
#
#   vivado -mode batch -source fpga/axku15/build.tcl                           project only
#   vivado -mode batch -source fpga/axku15/build.tcl -tclargs synth|impl|bit   .. up to this step
#
# Before: git submodule update --init, make boot
# CONFIG=name in the environment: options of core and GPU, fpga/config/name.cfg; default: full
# ============================================================================
set part     xcku15p-ffve1517-2-i
set here     [file dirname [file normalize [info script]]]
set root     [file dirname [file dirname $here]]
set target   [expr {[llength $argv] > 0 ? [lindex $argv 0] : "project"}]
set jobs     [expr {[info exists ::env(JOBS)] ? $::env(JOBS) : 8}]
set steps    {project synth impl bit}
if {[lsearch $steps $target] < 0} { puts "ERROR: target $target, not one of: $steps"; exit 1 }

proc env {n d} { return [expr {[info exists ::env($n)] && $::env($n) ne "" ? $::env($n) : $d}] }
set rv       $root/Tessara-RV64/rtl
set vg       $root/Tessara-VG/rtl
foreach f [list $rv/files.f $vg/files.f] {
    if {![file exists $f]} { puts "ERROR: $f is missing, run: git submodule update --init"; exit 1 }
}
if {![file exists $root/build/boot/boot.hex]} { puts "ERROR: build/boot/boot.hex is missing, run: make boot"; exit 1 }
proc lines {f} { set h [open $f]; set l [split [string trim [read $h]] "\n"]; close $h; return $l }

# ------------------------------------------------------------ configuration
set config   [env CONFIG full]
if {![file exists $root/fpga/config/$config.cfg]} { puts "ERROR: there is no fpga/config/$config.cfg"; exit 1 }
set out      $root/build/vivado_$config
set defines  {SYNTHESIS}
foreach l [lines $root/fpga/config/$config.cfg] {
    if {[regexp {^\s*([A-Z0-9_]+)\s*=\s*([0-9]+)} $l - n v]} { lappend defines $n=$v }
}
puts "configuration $config: $defines"

create_project tessara $out -part $part -force
set_property target_language Verilog [current_project]
# the files come in the order of the compilation; the automatic order loses the top module and disables every file
set_property source_mgmt_mode None [current_project]

# ------------------------------------------------------------ RTL, in the order of the compilation
set src {}
foreach f [lines $rv/files.f] { lappend src $rv/$f }
foreach f [lines $vg/files.f] { lappend src $vg/$f }
foreach f [lines $root/rtl/files.f] { lappend src $root/rtl/$f }
lappend src $rv/lv_top.sv $here/top.sv
add_files -norecurse $src
set_property file_type SystemVerilog [get_files *.sv]
add_files -norecurse $root/build/boot/boot.hex
set_property file_type {Memory Initialization Files} [get_files boot.hex]
set_property include_dirs $vg [current_fileset]
set_property verilog_define $defines [current_fileset]
set_property top top [current_fileset]
add_files -fileset constrs_1 -norecurse [list $here/ddr4.xdc $here/timing.xdc $here/board.xdc]
set_property used_in_synthesis false [get_files timing.xdc]

# ------------------------------------------------------------ DDR4: 4 x MT40A512M16, 64 bits, DDR4-2400, AXI4 with 128 bits
# The chips on the module are of the grade -062E.  They also keep the timing of the grade -075, which every Vivado has in its list.
create_ip -name ddr4 -vendor xilinx.com -library ip -module_name ddr4_0
set_property -dict [list \
    CONFIG.C0.DDR4_TimePeriod        {833} \
    CONFIG.C0.DDR4_InputClockPeriod  {4998} \
    CONFIG.C0.DDR4_MemoryType        {Components} \
    CONFIG.C0.DDR4_MemoryPart        {MT40A512M16LY-075} \
    CONFIG.C0.DDR4_DataWidth         {64} \
    CONFIG.C0.DDR4_DataMask          {DM_NO_DBI} \
    CONFIG.C0.DDR4_CasLatency        {17} \
    CONFIG.C0.DDR4_CasWriteLatency   {12} \
    CONFIG.C0.DDR4_AxiSelection      {true} \
    CONFIG.C0.DDR4_AxiDataWidth      {128} \
    CONFIG.C0.DDR4_AxiAddressWidth   {32} \
    CONFIG.C0.DDR4_AxiIDWidth        {7} \
    CONFIG.C0.DDR4_AxiArbitrationScheme {RD_PRI_REG} \
    CONFIG.C0.DDR4_Mem_Add_Map       {ROW_COLUMN_BANK} \
    CONFIG.System_Clock              {Differential} \
    CONFIG.Debug_Signal              {Disable} \
] [get_ips ddr4_0]
foreach {p want} {C0.DDR4_TimePeriod 833 C0.DDR4_AxiDataWidth 128 C0.DDR4_AxiIDWidth 7 C0.DDR4_AxiAddressWidth 32 C0.DDR4_DataWidth 64} {
    set is [get_property CONFIG.$p [get_ips ddr4_0]]
    if {$is ne $want} { puts "ERROR: ddr4_0 has $p = $is instead of $want"; exit 1 }
}
generate_target all [get_ips ddr4_0]
update_compile_order -fileset sources_1

# ------------------------------------------------------------ runs
set_property strategy Flow_AreaOptimized_high [get_runs synth_1]
set_property strategy Congestion_SpreadLogic_high [get_runs impl_1]
set rep $out/reports
file mkdir $rep
proc run {r step what} {
    global jobs
    if {$step eq ""} { launch_runs $r -jobs $jobs } else { launch_runs $r -to_step $step -jobs $jobs }
    wait_on_run $r
    if {[get_property PROGRESS [get_runs $r]] ne "100%"} { puts "ERROR: $what failed: [get_property STATUS [get_runs $r]]"; exit 1 }
}
set n [lsearch $steps $target]
if {$n >= 1} {
    run synth_1 "" synthesis
    open_run synth_1
    report_utilization -file $rep/synth_utilization.rpt
    report_utilization -hierarchical -hierarchical_depth 6 -file $rep/synth_hierarchy.rpt
    report_timing_summary -file $rep/synth_timing.rpt
    report_cdc -file $rep/synth_cdc.rpt
    close_design
}
if {$n >= 2} {
    run impl_1 route_design implementation
    open_run impl_1
    report_utilization -hierarchical -hierarchical_depth 6 -file $rep/impl_utilization.rpt
    report_timing_summary -report_unconstrained -file $rep/impl_timing.rpt
    report_cdc -details -file $rep/impl_cdc.rpt
    report_drc -file $rep/impl_drc.rpt
    report_power -file $rep/impl_power.rpt
    set wns [get_property SLACK [get_timing_paths -max_paths 1 -setup]]
    set whs [get_property SLACK [get_timing_paths -max_paths 1 -hold]]
    puts "worst slack: setup $wns ns, hold $whs ns"
    if {$wns < 0 || $whs < 0} { puts "CRITICAL WARNING: the timing is not met, see $rep/impl_timing.rpt" }
    close_design
}
if {$n >= 3} {
    run impl_1 write_bitstream bitstream
    file copy -force $out/tessara.runs/impl_1/top.bit $out/tessara.bit
    puts "bitstream: $out/tessara.bit"
}
puts "done: $target"
