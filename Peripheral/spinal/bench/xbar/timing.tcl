read_liberty $::env(LIBERTY)
read_verilog $::env(NETLIST)
link_design $::env(TOP)
create_clock -name sys -period 12.5 [get_ports clk]
set_clock_uncertainty 0.25 [get_clocks sys]
set_input_delay 1.0 -clock sys [get_ports {m_*_ar_valid m_*_aw_valid m_*_ar_payload_* m_*_aw_payload_* m_*_w_valid m_*_w_payload_* m_*_r_ready m_*_b_ready s_*_ar_ready s_*_aw_ready s_*_w_ready s_*_b_valid s_*_b_payload_* s_*_r_valid s_*_r_payload_*}]
set_output_delay 1.0 -clock sys [all_outputs]
set_load 0.02 [all_outputs]
report_checks -path_delay max -digits 3
