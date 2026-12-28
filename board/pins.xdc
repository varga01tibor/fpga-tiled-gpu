# Which pin of the chip goes where on the PYNQ-Z1. The pins are from AMD's own design for this
# board: github.com/Xilinx/PYNQ, image_v3.1, boards/Pynq-Z1/base/vivado/constraints/base.xdc
# (Copyright (C) 2022 Xilinx, Inc, BSD-3-Clause. The licence is at the top of board/arm_settings.tcl.)

# The HDMI OUT port
set_property -dict {PACKAGE_PIN L16 IOSTANDARD TMDS_33} [get_ports hdmi_clk_p]
set_property -dict {PACKAGE_PIN L17 IOSTANDARD TMDS_33} [get_ports hdmi_clk_n]
set_property -dict {PACKAGE_PIN K17 IOSTANDARD TMDS_33} [get_ports {hdmi_p[0]}]
set_property -dict {PACKAGE_PIN K18 IOSTANDARD TMDS_33} [get_ports {hdmi_n[0]}]
set_property -dict {PACKAGE_PIN K19 IOSTANDARD TMDS_33} [get_ports {hdmi_p[1]}]
set_property -dict {PACKAGE_PIN J19 IOSTANDARD TMDS_33} [get_ports {hdmi_n[1]}]
set_property -dict {PACKAGE_PIN J18 IOSTANDARD TMDS_33} [get_ports {hdmi_p[2]}]
set_property -dict {PACKAGE_PIN H18 IOSTANDARD TMDS_33} [get_ports {hdmi_n[2]}]

# The lights LD0 to LD3
set_property -dict {PACKAGE_PIN R14 IOSTANDARD LVCMOS33} [get_ports {led[0]}]
set_property -dict {PACKAGE_PIN P14 IOSTANDARD LVCMOS33} [get_ports {led[1]}]
set_property -dict {PACKAGE_PIN N16 IOSTANDARD LVCMOS33} [get_ports {led[2]}]
set_property -dict {PACKAGE_PIN M14 IOSTANDARD LVCMOS33} [get_ports {led[3]}]
set_false_path -to [get_ports led*]

# The GPU's clock and the monitor's clocks don't wait for each other. The two signals that cross
# over go through two flip-flops (see the end of rtl/gpu_system.sv), so Vivado needn't time them.
set_clock_groups -asynchronous \
  -group [get_clocks -of_objects [get_pins clocks/mmcm/CLKOUT2]] \
  -group [get_clocks -of_objects [get_pins {clocks/mmcm/CLKOUT0 clocks/mmcm/CLKOUT1}]]
