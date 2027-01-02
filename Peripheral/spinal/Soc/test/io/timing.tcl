# Standalone ideal-clock register and AXI boundary checks only.
read_liberty $::env(LIBERTY)
read_verilog $::env(NETLIST)
link_design $::env(TOP)
create_clock -name sys -period 10 [get_ports clk]
set_clock_uncertainty -setup 0.2 [get_clocks sys]
set_clock_uncertainty -hold 0.05 [get_clocks sys]
set_input_delay 1 -clock sys [get_ports {axi_aw_valid axi_aw_payload_* axi_w_valid axi_w_payload_* axi_b_ready axi_ar_valid axi_ar_payload_* axi_r_ready}]
set_output_delay -max 1 -clock sys [get_ports {axi_aw_ready axi_w_ready axi_b_valid axi_b_payload_* axi_ar_ready axi_r_valid axi_r_payload_*}]
set_output_delay -min 0 -clock sys [get_ports {axi_aw_ready axi_w_ready axi_b_valid axi_b_payload_* axi_ar_ready axi_r_valid axi_r_payload_*}]
set_load 0.02 [all_outputs]
report_checks -path_delay $::env(DELAY) -digits 4
report_checks -from [all_registers -clock sys] -to [all_registers -clock sys] -path_delay $::env(DELAY) -digits 4
