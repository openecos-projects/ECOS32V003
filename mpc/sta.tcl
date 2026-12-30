# Supplemental zero-wireload check. ECC post-synthesis QoR remains the reference.
set fast [expr {$::env(CORNER) eq "ff"}]
set std [expr {$fast ? "ff_v1p32_-40c" : "ss_v1p08_125c"}]
set ram [expr {$fast ? "ff1p32vm40ccmin" : "ss1p08v125ccmax"}]
foreach vt {SVT LVT HVT} {
  read_liberty $::env(ECC_PDK_ROOT)/IP/STD_cell/ICsprout55_SC9T_BASIC_${vt}/liberty/ICsprout55_9T${vt}_${std}_basic_nldm.lib
}
foreach size {2048 3072} {
  set name ics55_ecos_sram_${size}x32_m8
  read_liberty Ecosip/$name/lib/${name}_${ram}.lib
}
set name ics55_ecos_rom_1024x32_m8_b1
read_liberty Ecosip/$name/lib/${name}_${ram}.lib
read_verilog $::env(NETLIST)
link_design MacroTop
create_clock -name sys -period 10 [get_ports clock]
set_clock_uncertainty -setup 0.2 [get_clocks sys]
set_clock_uncertainty -hold 0.1 [get_clocks sys]
set_input_delay -min 3 -clock sys [get_ports {io_in* reset}]
set input_max 6
set_input_delay -max $input_max -clock sys [get_ports {io_in* reset}]
set_output_delay -min 3 -clock sys [all_outputs]
set_output_delay -max 6 -clock sys [all_outputs]
set_load -max 0.2 [all_outputs]
set_load -min 0.1 [all_outputs]
set_timing_derate -early 0.95
# Optional as-built combinational audit. Preserve all timing constraints and
# report each pin independently so the worst path cannot hide missing routes.
if {[info exists ::env(BKIN_AUDIT)]} {
  foreach pin {0 1 14 15 16 17 18 19 20 21 22 23 24 25 26 27 31 32 33 34 35 36 37 38 39 40 41 42 43 44 45 46 47 48 49 50 51 52 53 54} {
    foreach port {io_out io_oe} {
      set endpoint [format {%s[%d]} $port $pin]
      puts "BKIN $endpoint input_max=$input_max"
      report_checks -from [get_ports {io_in[28]}] -to [get_ports $endpoint] -path_delay max -digits 4
    }
  }
  exit
}
report_checks -path_delay min -digits 4
report_checks -path_delay max -digits 4
report_checks -from [all_registers] -to [all_outputs] -path_delay max -digits 4
report_checks -from [all_registers] -to [all_registers] -path_delay max -digits 4
report_check_types -max_transition -all_violators -no_line_splits
report_checks -path_delay min -slack_max 0.015 -group_count 20000 -format end -no_line_splits -digits 4
