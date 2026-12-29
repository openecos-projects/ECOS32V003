read_liberty $::env(LIBERTY)
read_verilog $::env(NETLIST)
link_design DmaController
create_clock -name sys -period 12.5 [get_ports clk]
set_clock_uncertainty -setup 0.25 [get_clocks sys]
set_clock_uncertainty -hold 0.05 [get_clocks sys]
set_input_delay 1.0 -clock sys [get_ports {axi_aw_valid axi_aw_payload_* axi_w_valid axi_w_payload_* axi_ar_valid axi_ar_payload_* axi_r_ready axi_b_ready requests* captureLost* mem_ar_ready mem_aw_ready mem_w_ready mem_r_valid mem_r_payload_* mem_b_valid mem_b_payload_*}]
set_output_delay -max 1.0 -clock sys [all_outputs]
set_output_delay -min -0.1 -clock sys [all_outputs]
set_load 0.02 [all_outputs]
report_checks -path_delay $::env(MODE) -digits 3
report_checks -from [all_registers -clock sys] -to [all_registers -clock sys] -path_delay $::env(MODE) -digits 3
