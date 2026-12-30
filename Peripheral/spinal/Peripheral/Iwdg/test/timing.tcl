# Per-domain synchronous paths only. Bundled command crossing needs separate CDC/physical review.
read_liberty $::env(LIBERTY)
read_verilog $::env(NETLIST)
link_design AxiLite4Iwdg
create_clock -name sys -period 10 [get_ports clk]
create_clock -name slow -period 25000 [get_ports lsi]
set_clock_uncertainty -setup 0.2 [all_clocks]
set_clock_uncertainty -hold 0.05 [all_clocks]
set_input_delay 1 -clock sys [get_ports {axi_aw_valid axi_aw_payload_* axi_w_valid axi_w_payload_* axi_b_ready axi_ar_valid axi_ar_payload_* axi_r_ready}]
set_output_delay -max 1 -clock sys [get_ports {axi_aw_ready axi_w_ready axi_b_valid axi_b_payload_* axi_ar_ready axi_r_valid axi_r_payload_*}]
set_output_delay -min 0 -clock sys [get_ports {axi_aw_ready axi_w_ready axi_b_valid axi_b_payload_* axi_ar_ready axi_r_valid axi_r_payload_*}]
set_load 0.02 [all_outputs]
foreach domain {sys slow} {
  report_checks -from [get_clocks $domain] -to [get_clocks $domain] -path_delay $::env(DELAY) -digits 4
}
