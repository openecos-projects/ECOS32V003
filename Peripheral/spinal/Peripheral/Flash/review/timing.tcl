read_liberty $::env(LIBERTY)
read_verilog $::env(NETLIST)
link_design AxiFlash
create_clock -name sys -period 10 [get_ports clk]
set_clock_uncertainty -setup 0.2 [get_clocks sys]
set_clock_uncertainty -hold 0.1 [get_clocks sys]
set_input_delay 1 -clock sys [get_ports {axi_aw_valid axi_aw_payload_* axi_w_valid axi_w_payload_* axi_b_ready axi_ar_valid axi_ar_payload_* axi_r_ready dio_dio_i*}]
set_output_delay 1 -clock sys [all_outputs]
set_load 0.02 [all_outputs]
report_checks -from [all_registers -clock sys] -to [all_registers -clock sys] -path_delay max -digits 4
report_checks -from [get_ports {dio_dio_i*}] -to [all_registers -clock sys] -path_delay max -digits 4
report_checks -from [all_registers -clock sys] -to [get_ports {axi_r_payload_data*}] -path_delay max -digits 4
