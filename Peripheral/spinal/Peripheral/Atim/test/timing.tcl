# Pre-layout synchronous budgets. Asynchronous pad paths require separate constraints.
read_liberty $::env(LIBERTY)
read_verilog $::env(NETLIST)
link_design AxiLite4Atim
create_clock -name timer -period 12.5 [get_ports clk]
set_clock_uncertainty 0.25 [get_clocks timer]
set_input_delay 1.0 -clock timer [get_ports {axi_aw_valid axi_aw_payload_* axi_w_valid axi_w_payload_* axi_ar_valid axi_ar_payload_* axi_r_ready axi_b_ready itr*}]
set_output_delay 1.0 -clock timer [all_outputs]
set_load 0.02 [all_outputs]
set analysis max
if {[info exists ::env(ATIM_HOLD)]} {
  set analysis min
  set_clock_uncertainty -hold 0.05 [get_clocks timer]
  set_output_delay -min -0.1 -clock timer [all_outputs]
}
report_checks -path_delay $analysis -digits 3
report_checks -from [all_registers -clock timer] -to [all_registers -clock timer] -path_delay $analysis -digits 3
