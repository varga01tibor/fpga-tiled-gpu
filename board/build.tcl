# Builds the FPGA file for the PYNQ-Z1 with Vivado 2025.2. In the project folder, type:
#   vivado -mode batch -source board/build.tcl -tclargs tile_gpu2
# The other two versions are called gpu and tile_gpu. With _dram behind the name, the pictures are in the board's
# DRAM instead of block RAM. The result is gpu.bin in the project folder.
# ("make fpga" does the same for a Vivado that runs in Docker.)
cd [file dirname [file normalize [info script]]]/..
file delete gpu.bin        ;# so that an old one can't look like a new one if something goes wrong
create_project -force gpu vivado -part xc7z020clg400-1

# Which GPU? The number is VERSION in rtl/gpu_system.sv, or in board/top_dram.sv.
set name [lindex $argv 0]
set dram [string match *_dram $name]
switch $name {
  gpu            { set version 0; set gpu_files {gpu_system gpu} }
  tile_gpu       { set version 1; set gpu_files {gpu_system tile_gpu} }
  tile_gpu2      { set version 2; set gpu_files {gpu_system tile_gpu2 sort_gpu} }
  gpu_dram       { set version 0; set gpu_files {gpu_system_dram_basic gpu_dram dram_writer_basic queue dram_reader} }
  tile_gpu_dram  { set version 1; set gpu_files {gpu_system_dram tile_gpu dram_writer queue dram_reader} }
  tile_gpu2_dram { set version 2; set gpu_files {gpu_system_dram tile_gpu2 sort_gpu dram_writer queue dram_reader} }
  default        { error "There is no GPU called $name. Use gpu, tile_gpu or tile_gpu2, or one of them with _dram." }
}
set top [expr {$dram ? "top_dram" : "top"}]

# 1. The Arm processor, and a bridge that turns its bus into a simple memory port
create_bd_design arm
source board/arm_settings.tcl
set ps7 [create_bd_cell -type ip -vlnv xilinx.com:ip:processing_system7:5.5 ps7]
set_property -dict $ps7_z1 $ps7
set_property -dict {CONFIG.PCW_USE_M_AXI_GP0 1 CONFIG.PCW_USE_FABRIC_INTERRUPT 0} $ps7
if {$dram} {
  # Two ports to the DRAM: the GPU has HP0, on its own clock. HP1 only answers reads, on the monitor's clock.
  set_property -dict {CONFIG.PCW_USE_S_AXI_HP0 1 CONFIG.PCW_S_AXI_HP0_DATA_WIDTH 64
                      CONFIG.PCW_USE_S_AXI_HP1 1 CONFIG.PCW_S_AXI_HP1_DATA_WIDTH 64} $ps7
}
apply_bd_automation -rule xilinx.com:bd_rule:processing_system7 \
  -config {make_external "FIXED_IO, DDR" apply_board_preset 0 Master Disable Slave Disable} $ps7

set bridge      [create_bd_cell -type ip -vlnv xilinx.com:ip:axi_protocol_converter:2.1 bridge]
set memory_port [create_bd_cell -type ip -vlnv xilinx.com:ip:axi_bram_ctrl:4.1 memory_port]
set_property -dict {CONFIG.PROTOCOL AXI4LITE CONFIG.DATA_WIDTH 32 CONFIG.SINGLE_PORT_BRAM 1} $memory_port

create_bd_port -dir O -type clk clk_100
create_bd_port -dir I -type clk -freq_hz 52500000 clk_gpu
create_bd_port -dir I -type rst rst_gpu_n
connect_bd_net [get_bd_pins ps7/FCLK_CLK0] [get_bd_ports clk_100]
connect_bd_net [get_bd_ports clk_gpu]   [get_bd_pins ps7/M_AXI_GP0_ACLK] [get_bd_pins bridge/aclk] [get_bd_pins memory_port/s_axi_aclk]
connect_bd_net [get_bd_ports rst_gpu_n] [get_bd_pins bridge/aresetn] [get_bd_pins memory_port/s_axi_aresetn]
connect_bd_intf_net [get_bd_intf_pins ps7/M_AXI_GP0] [get_bd_intf_pins bridge/S_AXI]
connect_bd_intf_net [get_bd_intf_pins bridge/M_AXI]  [get_bd_intf_pins memory_port/S_AXI]
make_bd_intf_pins_external -name cpu [get_bd_intf_pins memory_port/BRAM_PORTA]
if {$dram} {
  create_bd_port -dir I -type clk -freq_hz 25200000 clk_pixel
  connect_bd_net [get_bd_ports clk_gpu]   [get_bd_pins ps7/S_AXI_HP0_ACLK]
  connect_bd_net [get_bd_ports clk_pixel] [get_bd_pins ps7/S_AXI_HP1_ACLK]
  make_bd_intf_pins_external -name dram_write [get_bd_intf_pins ps7/S_AXI_HP0]
  make_bd_intf_pins_external -name dram_read  [get_bd_intf_pins ps7/S_AXI_HP1]
  set_property -dict {CONFIG.FREQ_HZ 52500000 CONFIG.READ_WRITE_MODE READ_WRITE} [get_bd_intf_ports dram_write]
  set_property -dict {CONFIG.FREQ_HZ 25200000 CONFIG.READ_WRITE_MODE READ_ONLY}  [get_bd_intf_ports dram_read]
  set_property CONFIG.ASSOCIATED_BUSIF dram_write [get_bd_ports clk_gpu]
  set_property CONFIG.ASSOCIATED_BUSIF dram_read  [get_bd_ports clk_pixel]
}
assign_bd_address -offset 0x40000000 -range 64K [get_bd_addr_segs memory_port/S_AXI/Mem0]
if {$dram} {
  assign_bd_address -offset 0x00000000 -range 512M [get_bd_addr_segs ps7/S_AXI_HP0/HP0_DDR_LOWOCM]
  assign_bd_address -offset 0x00000000 -range 512M [get_bd_addr_segs ps7/S_AXI_HP1/HP1_DDR_LOWOCM]
}
validate_bd_design
save_bd_design
add_files -norecurse [make_wrapper -files [get_files arm.bd] -top]

# 2. The project's modules, only the ones that the board needs
foreach file [concat {memory two_port_memory cpu_port tmds_encoder hdmi} $gpu_files] { add_files rtl/$file.sv }
add_files [list board/clocks.sv board/serialiser.sv board/$top.sv]
add_files -fileset constrs_1 board/pins.xdc
set_property top $top [current_fileset]
set_property generic VERSION=$version [current_fileset]

# 3. Build it, and stop if something went wrong or a signal arrives too late
launch_runs impl_1 -to_step write_bitstream -jobs 6
wait_on_run impl_1
if {[get_property PROGRESS [get_runs impl_1]] ne "100%"} { error "Build failed: [get_property STATUS [get_runs impl_1]]" }
open_run impl_1
report_timing_summary -file timing.txt
report_utilization    -file size.txt
report_cdc            -file crossings.txt
set slack [get_property STATS.WNS [get_runs impl_1]]
if {$slack < 0 || [get_property STATS.WHS [get_runs impl_1]] < 0} { error "Too slow: a signal arrives $slack ns too late. See timing.txt." }

# 4. Linux on the board wants the file without its header and with the bytes of every word swapped
file copy -force vivado/gpu.runs/impl_1/$top.bit gpu.bit
write_cfgmem -force -format BIN -interface SMAPx32 -disablebitswap -loadbit "up 0x0 gpu.bit" gpu.bin
puts "BUILD_OK $name with $slack ns to spare"
