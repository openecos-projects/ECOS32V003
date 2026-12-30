# Pre-layout boundary budgets, time in ns, load in pF.
read_liberty $::env(LIBERTY)
if {$::env(TOP) == "MemoryFabric"} {
  foreach name {ics55_ecos_sram_2048x32_m8 ics55_ecos_sram_3072x32_m8} {
    read_liberty Ecosip/$name/lib/${name}_$::env(CORNER).lib
  }
}
read_verilog $::env(NETLIST)
link_design $::env(TOP)
create_clock -name sys -period 10.0 [get_ports clk]
set_clock_uncertainty -setup 0.25 [get_clocks sys]
set_clock_uncertainty -hold 0.05 [get_clocks sys]
set_input_delay 1.0 -clock sys [get_ports {m_*_ar_valid m_*_aw_valid m_*_ar_payload_* m_*_aw_payload_* m_*_w_valid m_*_w_payload_* m_*_r_ready m_*_b_ready s_*_ar_ready s_*_aw_ready s_*_w_ready s_*_b_valid s_*_b_payload_* s_*_r_valid s_*_r_payload_*}]
set_output_delay -max 1.0 -clock sys [all_outputs]
set_output_delay -min -0.1 -clock sys [all_outputs]
set_load 0.02 [all_outputs]
report_checks -path_delay $::env(ANALYSIS) -digits 3
report_checks -from [all_registers -clock sys] -to [all_registers -clock sys] -path_delay $::env(ANALYSIS) -digits 3
