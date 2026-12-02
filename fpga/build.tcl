# Vivado non-project build of the TMC for AMD 7-series parts (Spartan-7 by default).
#
#   vivado -mode batch -source fpga/build.tcl -tclargs [options]
#   (or fpga/build_fpga.sh [options], which finds Vivado for you)
#
# Options:
#   -board <name>   ready-made board build; sets part, top and constraints:
#                     basys3      Digilent Basys 3 (xc7a35tcpg236-1), fpga/basys3.xdc
#                     zybo-z7-20  Digilent Zybo Z7-20 (xc7z020clg400-1), fpga/zybo_z7_20.xdc
#   -part <part>    target device (default xc7s25csga324-1, the Arty S7-25 part)
#   -pins <file>    board XDC with PACKAGE_PIN for every port; enables the bitstream
#   -out  <dir>     output directory (default fpga/build, or fpga/build/<board>)
#
# Without -pins or -board the flow stops after routing: Vivado places the I/Os
# itself, which is fine for resource and timing results but must never be
# loaded on a board, so no bitstream is written.
#
# Exit status is non-zero if synthesis/implementation fails, timing is not met,
# or the bitstream DRC fails.

set root [file normalize [file join [file dirname [info script]] ..]]

set board ""
set part  "xc7s25csga324-1"
set top   "tmc_fpga_top"
set xdc   [file join $root fpga tmc_timing.xdc]
set pins  ""
set out   ""

for {set i 0} {$i < [llength $argv]} {incr i} {
  set opt [lindex $argv $i]
  set val [lindex $argv [incr i]]
  switch -- $opt {
    -board  { set board $val }
    -part   { set part $val }
    -pins   { set pins [file normalize $val] }
    -out    { set out  [file normalize $val] }
    default { puts "ERROR: unknown option '$opt'"; exit 2 }
  }
}

switch -- $board {
  ""      { }
  basys3  {
    set part "xc7a35tcpg236-1"
    set top  "tmc_basys3_top"
    set xdc  [file join $root fpga basys3.xdc]   ;# clocks, timing and pins
  }
  zybo-z7-20 {
    set part "xc7z020clg400-1"
    set top  "tmc_zybo_z7_top"
    set xdc  [file join $root fpga zybo_z7_20.xdc]
  }
  default { puts "ERROR: unknown board '$board' (known: basys3, zybo-z7-20)"; exit 2 }
}
if {$out eq ""} {
  set out [file join $root fpga build]
  if {$board ne ""} { set out [file join $out $board] }
}

file mkdir $out
set rpt [file join $out reports]
file mkdir $rpt

puts "TMC build: board=[expr {$board eq "" ? "(none)" : $board}] part=$part top=$top out=$out pins=[expr {$pins eq "" ? "(none)" : $pins}]"

# ---------------- sources ----------------
set_part $part
read_verilog -sv [lsort [glob [file join $root rtl *.sv]]]
read_verilog -sv [lsort [glob [file join $root fpga *.sv]]]
read_xdc $xdc
if {$pins ne ""} {
  if {![file exists $pins]} { puts "ERROR: pin file not found: $pins"; exit 2 }
  read_xdc $pins
}

# ---------------- synthesis ----------------
synth_design -top $top -part $part \
  -include_dirs [list [file join $root rtl generated]]
write_checkpoint -force [file join $out post_synth.dcp]
report_utilization    -file [file join $rpt post_synth_util.rpt]

# ---------------- implementation ----------------
opt_design
place_design
phys_opt_design
route_design
write_checkpoint -force [file join $out post_route.dcp]

report_utilization       -file [file join $rpt util.rpt]
report_timing_summary    -file [file join $rpt timing_summary.rpt] -max_paths 10
report_cdc               -file [file join $rpt cdc.rpt]
report_methodology       -file [file join $rpt methodology.rpt]
report_drc               -file [file join $rpt drc.rpt]
report_io                -file [file join $rpt io.rpt]
report_power             -file [file join $rpt power.rpt]

# ---------------- checks ----------------
set wns [get_property SLACK [get_timing_paths -max_paths 1 -nworst 1 -setup]]
set whs [get_property SLACK [get_timing_paths -max_paths 1 -nworst 1 -hold]]
set luts [llength [get_cells -hier -filter {PRIMITIVE_GROUP == LUT}]]
set ffs  [llength [get_cells -hier -filter {PRIMITIVE_GROUP == FLOP_LATCH}]]

puts "TMC build summary: part=$part top=$top LUT_cells=$luts FFs=$ffs WNS=$wns ns WHS=$whs ns"

if {$wns eq "" || $wns < 0 || $whs < 0} {
  puts "ERROR: timing not met, see $rpt/timing_summary.rpt"
  exit 1
}

# ---------------- bitstream ----------------
if {$pins eq "" && $board eq ""} {
  puts "NOTE: no -pins or -board file, so no bitstream (I/O locations were chosen by the tool)."
  puts "TMC build: PASS (implementation only)"
  exit 0
}

write_bitstream -force [file join $out tmc.bit]
puts "TMC build: PASS, bitstream $out/tmc.bit"
exit 0
