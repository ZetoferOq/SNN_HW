set_property CONFIG_VOLTAGE 3.3 [current_design]
set_property CFGBVS VCCO [current_design]

set_property -dict {PACKAGE_PIN W5 IOSTANDARD LVCMOS33} [get_ports clk_i]
create_clock -period 10 -name clk_i -waveform {0 5} -add [get_ports clk_i]
#create_generated_clock -name slow_clk -source [get_ports clk_i] -divide_by 1000000 [get_pins u_bufg_slow_clk/O]
create_generated_clock -name slow_clk -source [get_ports clk_i] -divide_by 400000 [get_pins u_bufg_slow_clk/O]

# clk_i and slow_clk only cross through the 2-FF snap_req synchroniser, so the
# two domains are asynchronous (CDC). Declaring the groups removes the
# "[TIMING #1] ... related but have no common (expandable) period" critical warning.
set_clock_groups -asynchronous -group [get_clocks clk_i] -group [get_clocks slow_clk]

set_property -dict { PACKAGE_PIN R2 IOSTANDARD LVCMOS33 } [get_ports {rstn_i}]

# rstn_i is an asynchronous board switch (no data path to time); without this
# Vivado warns that an input delay is missing on rstn_i relative to clk_i.
set_false_path -from [get_ports rstn_i]

# USB-UART (RsTx), same as Wadjet/HW/UART_HW
set_property PACKAGE_PIN A18 [get_ports RsTx]
set_property IOSTANDARD LVCMOS33 [get_ports RsTx]

# RsTx is a slow UART output (~8.7 us/bit at 115200); there is no on-chip
# output timing to meet, so exclude it from I/O timing analysis. Without this
# Vivado warns that an output delay is missing on RsTx relative to clk_i.
set_false_path -to [get_ports RsTx]
