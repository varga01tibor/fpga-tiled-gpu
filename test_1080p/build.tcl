# Builds the FPGA file of the 1080p test for the PYNQ-Z1. In the project folder, type:
#   vivado -mode batch -source test_1080p/build.tcl
# The result is test_1080p.bin in the project folder. ("make fpga" in the folder test_1080p does the
# same for a Vivado that runs in Docker.)
cd [file dirname [file normalize [info script]]]/..
create_project -force test_1080p vivado -part xc7z020clg400-1

# Vivado says that two delays of the Arm's memory are below 0. They're AMD's own numbers for this
# board, so that's fine. Any other critical warning stops the build, see step 4.
set_msg_config -id {PSU-1} -new_severity WARNING
set_msg_config -id {PSU-2} -new_severity WARNING

# 1. The Arm processor. All we need is its 100 MHz clock, so there's no bridge to its bus here.
create_bd_design arm
source board/arm_settings.tcl
set ps7 [create_bd_cell -type ip -vlnv xilinx.com:ip:processing_system7:5.5 ps7]
set_property -dict $ps7_z1 $ps7
set_property -dict {CONFIG.PCW_USE_M_AXI_GP0 0 CONFIG.PCW_USE_FABRIC_INTERRUPT 0} $ps7
apply_bd_automation -rule xilinx.com:bd_rule:processing_system7 \
  -config {make_external "FIXED_IO, DDR" apply_board_preset 0 Master Disable Slave Disable} $ps7
create_bd_port -dir O -type clk clk_100
connect_bd_net [get_bd_pins ps7/FCLK_CLK0] [get_bd_ports clk_100]
validate_bd_design
save_bd_design
add_files -norecurse [make_wrapper -files [get_files arm.bd] -top]

# 2. The project's modules, only the ones that the board needs
add_files {rtl/tmds_encoder.sv board/serialiser.sv}
foreach file {font test_picture hdmi_1080p test_1080p clocks_1080p top_1080p} { add_files test_1080p/$file.sv }
add_files -fileset constrs_1 test_1080p/pins.xdc
set_property top top_1080p [current_fileset]

# 3. Build it
launch_runs impl_1 -to_step write_bitstream -jobs 4
wait_on_run impl_1
if {[get_property PROGRESS [get_runs impl_1]] ne "100%"} { error "Build failed: [get_property STATUS [get_runs impl_1]]" }
open_run impl_1
report_timing_summary -file timing.txt
report_clocks         -file clocks.txt
report_utilization    -file size.txt
report_cdc -details   -file crossings.txt
report_drc            -file rules.txt

# 4. Stop if anything is wrong, before there's a file that somebody could load.
# Setup and hold: does every signal arrive in time, and does it stay long enough? Pulse width: is
# any clock too fast for a part of the chip? The timing report has one line with all three numbers.
if {![regexp {WNS\(ns\)[^\n]*\n[^\n]*\n([^\n]*)} [report_timing_summary -no_header -return_string] -> numbers]} {
  error "Can't find the numbers in the timing report."
}
lassign $numbers setup - - - hold - - - pulse
foreach {name slack} [list setup $setup hold $hold "pulse width" $pulse] {
  if {![string is double -strict $slack] || $slack < 0} { error "The slack for $name is $slack ns. See timing.txt." }
}

# Are the clocks as fast as they should be? Vivado rounds their periods, so allow 0.1 MHz.
foreach {name mhz} {pixel 74.25 serial 371.25} {
  set is [expr {1000.0 / [get_property PERIOD [get_clocks $name]]}]
  if {abs($is - $mhz) > 0.1} { error "The clock $name runs at $is MHz, but it should be $mhz MHz." }
}

# Does the design break a rule of the chip, or did any part of the build give a critical warning?
set broken [get_drc_violations -quiet -filter {SEVERITY == "Error" || SEVERITY == "Critical Warning"}]
if {[llength $broken] > 0} { error "The design breaks [llength $broken] rules of the chip. See rules.txt." }
set critical [get_msg_config -severity {CRITICAL WARNING} -count]
foreach log [glob vivado/test_1080p.runs/*/runme.log] {
  set file [open $log]
  incr critical [regexp -all -line {^CRITICAL WARNING} [read $file]]
  close $file
}
if {$critical > 0} { error "There are $critical critical warnings. Look for them in vivado.log and vivado/test_1080p.runs." }

# 5. Linux on the board wants the file without its header and with the bytes of every word swapped
file copy -force vivado/test_1080p.runs/impl_1/top_1080p.bit test_1080p.bit
write_cfgmem -force -format BIN -interface SMAPx32 -disablebitswap -loadbit "up 0x0 test_1080p.bit" test_1080p.bin
puts "BUILD_OK test_1080p with $setup ns to spare for setup, $hold ns for hold and $pulse ns for the clocks"
