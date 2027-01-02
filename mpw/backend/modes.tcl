# Independent OpenSTA diagnostic. Optional post-CTS clocks and extracted RC.
set use_pll $::env(PLL_MODE)
switch -- $::env(CORNER) {
  ss  { lassign {ss_v1p08_125c ss_v1p08_v2p97_125c ss1p08v125ccmax max} std io ram pll }
  wcl { lassign {ss_v1p08_-40c ss_v1p08_v2p97_m40c ss1p08vm40ccmax max} std io ram pll }
  tt  { lassign {tt_v1p2_25c tt_v1p20_v3p30_25c tt1p2v25cctyp typ} std io ram pll }
  ff  { lassign {ff_v1p32_-40c ff_v1p32_v3p63_m40c ff1p32vm40ccmin min} std io ram pll }
  ml  { lassign {ff_v1p32_125c ff_v1p32_v3p63_125c ff1p32v125ccmin min} std io ram pll }
  default { error "Unknown Liberty corner" }
}
set root $::env(ECC_PDK_ROOT)
foreach vt {SVT LVT HVT} {
  read_liberty $root/IP/STD_cell/ICsprout55_SC9T_BASIC_${vt}/liberty/ICsprout55_9T${vt}_${std}_basic_nldm.lib
}
foreach name {ics55_ecos_sram_2048x32_m8 ics55_ecos_sram_3072x32_m8 ics55_ecos_rom_1024x32_m8_b1} {
  read_liberty Ecosip/$name/lib/${name}_${ram}.lib
}
read_liberty $root/IP/IO/liberty/ic055l_gpio3p3v_cdg_${io}_nldm.lib
read_liberty Peripheral/spinal/target/mpw/pll/lib/PLL_TOP_${pll}.lib
read_verilog $::env(NETLIST)
link_design ChipTop
set_case_analysis $use_pll [get_ports pll_mode]
create_clock -name slow -period 25000 [get_ports lsi]
if {$use_pll} {
  create_clock -name ref -period 40 [get_ports clkin]
  # No analog timing arcs. Model the known output period separately.
  create_clock -name sys -period 10 [get_pins u_pll/CKOUT1]
} else {
  create_clock -name sys -period 10 [get_ports clkin]
}
if {[info exists ::env(MPW_PROPAGATED)] && $::env(MPW_PROPAGATED)} {
  # A static strap selects one of the two clock arcs. Preserve upstream latency.
  set mux [get_pins -quiet clocks.sys_clk*CLKMX*/Y]
  if {[llength $mux] != 1} { error "Expected one system clock mux" }
  set cell [get_full_name [get_cells -of_objects $mux]]
  set_case_analysis $use_pll [get_pins $cell/S]
  set selected [expr {$use_pll ? "B" : "A"}]
  create_generated_clock -name selected -source [get_pins $cell/$selected] -master_clock sys -combinational $mux
}
set_clock_uncertainty -setup 0.2 [all_clocks]
set_clock_uncertainty -hold 0.1 [all_clocks]
set pins [get_ports {gpio* flash* por_n nrst_n pll_mode tamper bkin spi1_csn spi2_csn boot0}]
set_input_transition 0.2 [all_inputs]
set_input_delay -max 2 -clock sys $pins
set_input_delay -min -0.1 -clock sys $pins
set_output_delay -max 1 -clock sys [all_outputs]
set_output_delay -min -0.1 -clock sys [all_outputs]
set load_pf 11.4451
if {[info exists ::env(MPW_LOAD_PF)]} { set load_pf $::env(MPW_LOAD_PF) }
puts "OUTPUT LOAD $load_pf pF"
set_load $load_pf [all_outputs]
set_timing_derate -early 0.95
if {[info exists ::env(MPW_SPEF)]} {
  read_spef $::env(MPW_SPEF)
  report_parasitic_annotation -report_unannotated
}
if {[info exists ::env(MPW_PROPAGATED)] && $::env(MPW_PROPAGATED)} {
  set_propagated_clock [all_clocks]
  puts "CLOCKS propagated"
}
puts "MODE pll=$use_pll CORNER $::env(CORNER)"
if {[info exists ::env(MPW_GPIO_TRIAL)]} {
  if {![info exists ::env(MPW_SPEF)] || ![info exists ::env(MPW_PROPAGATED)] || !$::env(MPW_PROPAGATED)} {
    error "GPIO sizing requires an extracted, propagated clock model"
  }
  source [file join [file dirname [info script]] gpio_sizing.tcl]
  exit
}
if {[info exists ::env(MPW_ELECTRICAL)] && $::env(MPW_ELECTRICAL)} {
  report_clock_latency -digits 5
  report_clock_skew -setup -digits 5
  report_clock_skew -hold -digits 5
  report_check_types -max_slew -max_capacitance -min_pulse_width -min_period -violators -digits 5 -no_line_splits
  exit
}
check_setup -verbose
foreach delay {min max} {
  puts "CHECK $delay"
  report_worst_slack -$delay -digits 4
  report_tns -$delay -digits 4
  if {[info exists ::env(MPW_PATH_PREFIX)]} {
    report_checks -path_delay $delay -slack_max 0 -group_path_count 50000 -format end -digits 5 > $::env(MPW_PATH_PREFIX)-$delay.rpt
    report_checks -path_delay $delay -group_path_count 60 -fields {slew capacitance fanout input_pin} -format full_clock_expanded -digits 5 > $::env(MPW_PATH_PREFIX)-$delay-paths.rpt
  }
  report_checks -path_delay $delay -digits 4
  puts "REGISTERS $delay"
  report_checks -from [all_registers] -to [all_registers] -path_delay $delay -digits 4
  puts "OUTPUTS $delay"
  report_checks -from [all_registers] -to [all_outputs] -path_delay $delay -digits 4
}
puts "BRAKE"
report_checks -from [get_ports bkin] -to [get_ports gpio*] -path_delay max -digits 4
puts "FLASH OUT"
report_checks -from [all_registers] -to [get_ports flash_sck] -path_delay max -digits 4
puts "FLASH IN"
report_checks -from [get_ports flash_dq*] -to [all_registers] -path_delay max -digits 4
