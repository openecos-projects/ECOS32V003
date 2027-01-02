# Sizer sources this file after reading the DEF, two Liberty scenes and SDC.
# Exit explicitly on Tcl errors so the standard Sizer pass cannot run afterwards.
if {[catch {
  set_thread_count 12
  set_wire_rc -signal -layer MET3
  set_wire_rc -clock -layer MET4
  set_routing_layers -signal MET2-MET5 -clock MET2-MET5
  set fd [open targets.txt]
  set prefix [file tail [pwd]]
  set count 0
  while {[gets $fd line] >= 0} {
    lassign $line pin n
    for {set i 0} {$i < $n} {incr i} {
      incr count
      insert_buffer -buffer_cell DEL4X1_9TSVT -load_pins [list $pin] \
        -buffer_name ${prefix}_hold$count -net_name ${prefix}_net$count
    }
  }
  close $fd
  if {[file exists brake.txt]} {
    set fd [open brake.txt]
    set brake [gets $fd]
    close $fd
    switch -- $brake {
      buffer16 {set cell BUFX16_9TLVT; set xy {530 940}}
      buffer24 {set cell BUFX24_9TLVT; set xy {690 1010}}
      default {error "Unknown BKIN buffer placement"}
    }
    insert_buffer -buffer_cell $cell -load_pins {brake_CLKMX2X0P5_9TSVT_S/S} \
      -location $xy -buffer_name bkin_delay -net_name bkin_delay_net
    incr count
  }
  if {$count > 0 || [file exists resize.flag]} {
    add_global_connection -net VDD -inst_pattern {.*} -pin_pattern {^(VDD|VNW)$} -power -defer_connection
    add_global_connection -net VSS -inst_pattern {.*} -pin_pattern {^(VSS|VPW)$} -ground -defer_connection
    global_connect
    detailed_placement
    check_placement -verbose
    write_def eco.def
    write_verilog eco.v
  }
  global_route -congestion_iterations 10 -allow_congestion
  estimate_parasitics -global_routing
  foreach delay {max min} {
    report_worst_slack -$delay -digits 4
    report_tns -$delay -digits 4
    report_checks -path_delay $delay -format full_clock_expanded -fields {slew capacitance fanout input_pin} -digits 4 -group_path_count 45 > paths-$delay.rpt
    report_checks -path_delay $delay -format end -group_path_count 30000 -slack_max 0 > $delay.rpt
  }
  report_checks -scenes min -path_delay min -format end -group_path_count 30000 -slack_max 0 > fast.rpt
} problem]} {
  puts stderr "ECO failed $problem $::errorInfo"
  exit 1
}
puts ECO_COMPLETE
exit
