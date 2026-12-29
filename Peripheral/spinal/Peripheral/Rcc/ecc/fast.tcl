# Additional FF min-delay check of the ECC netlist, using the same interface
# budget as the local ATIM/DMA OpenSTA checks. No clock tree or extracted RC.
foreach vt {SVT LVT} {
  read_liberty $::env(ECC_PDK_ROOT)/IP/STD_cell/ICsprout55_SC9T_BASIC_${vt}/liberty/ICsprout55_9T${vt}_ff_v1p32_-40c_basic_nldm.lib
}
read_verilog $::env(NETLIST)
link_design AxiLite4Rcc
create_clock -name sys -period 12.5 [get_ports clk]
set_clock_uncertainty -hold 0.05 [get_clocks sys]
set_input_delay -min 1.0 -clock sys [get_ports {axi_ar_valid axi_aw_valid axi_w_valid axi_b_ready axi_r_ready axi_aw_payload_* axi_w_payload_* axi_ar_payload_* access_* keepRunning* resetBlock* cpuIdle wake dmaActive}]
# clocks_* are generated clock roots; a data-output hold budget is inapplicable.
set_output_delay -min -0.1 -clock sys [get_ports {axi_aw_ready axi_w_ready axi_ar_ready axi_b_valid axi_r_valid axi_b_payload_* axi_r_payload_* sleepGrant pllEnable systemResetn resetnOut* running*}]
set_load 0.02 [all_outputs]
report_checks -path_delay min -digits 4
report_checks -from [all_registers -clock sys] -to [all_registers -clock sys] -path_delay min -digits 4
