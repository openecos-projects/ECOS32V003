read_liberty $::env(LIBERTY)
read_verilog $::env(NETLIST)
link_design AxiLite4Usb
create_clock -name usb -period 10 [get_ports clk]
set_clock_uncertainty 0.25 [get_clocks usb]
set_input_delay 1 -clock usb [get_ports {axi_aw_valid axi_aw_payload_* axi_w_valid axi_w_payload_* axi_ar_valid axi_ar_payload_* axi_r_ready axi_b_ready txReady rx* busReset resetn}]
set_output_delay 1 -clock usb [all_outputs]
set_load 0.02 [all_outputs]
set mode max
if {[info exists ::env(USB_HOLD)]} {
  set mode min
  set_clock_uncertainty -hold 0.05 [get_clocks usb]
  set_output_delay -min -0.1 -clock usb [all_outputs]
}
report_checks -path_delay $mode -digits 3
report_checks -from [all_registers -clock usb] -to [all_registers -clock usb] -path_delay $mode -digits 3
