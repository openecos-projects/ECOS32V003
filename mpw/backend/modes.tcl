# Independent OpenSTA diagnostic. No false paths, no SDF or extracted RC.
set fast [expr {$::env(CORNER) eq "ff"}]
set use_pll $::env(PLL_MODE)
set std [expr {$fast ? "ff_v1p32_-40c" : "ss_v1p08_125c"}]
set io [expr {$fast ? "ff_v1p32_v3p63_m40c" : "ss_v1p08_v2p97_125c"}]
set ram [expr {$fast ? "ff1p32vm40ccmin" : "ss1p08v125ccmax"}]
set pll [expr {$fast ? "min" : "max"}]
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
set_clock_uncertainty -setup 0.2 [all_clocks]
set_clock_uncertainty -hold 0.1 [all_clocks]
set pins [get_ports {gpio* flash* por_n nrst_n pll_mode tamper bkin spi1_csn spi2_csn boot0}]
set_input_transition 0.2 [all_inputs]
set_input_delay -max 2 -clock sys $pins
set_input_delay -min -0.1 -clock sys $pins
set_output_delay -max 1 -clock sys [all_outputs]
set_output_delay -min -0.1 -clock sys [all_outputs]
set_load 11.4451 [all_outputs]
set_timing_derate -early 0.95
puts "MODE pll=$use_pll CORNER $::env(CORNER)"
check_setup -verbose
foreach delay {min max} {
  puts "CHECK $delay"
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
