# Explore candidate sizes using the fixed routing parasitics. Re-route and run
# equivalence, STA and physical checks before adopting any proposed change.
set allgpio [get_ports gpio*]
if {[llength $allgpio] != 40} { error "Expected 40 GPIO terminals" }
set output $::env(MPW_GPIO_TRIAL)
set log [open $output/changes.txt w]
proc score {} {
  global allgpio
  set worst 1e9
  # Reward worst slack and penalize each shortfall below a 150 ps search margin.
  set sum 0.0
  foreach port $allgpio {
    set s [get_property $port slack_max]
    if {$s < $worst} {set worst $s}
    set sum [expr {$sum - pow(max(0,0.2-$s),2)}]
  }
  return [list $worst $sum [expr {5*$worst+$sum}]]
}
proc candidates {master} {
  global options
  if {[info exists options($master)]} {return $options($master)}
  set answer {}
  if {[regexp {^(.*)X[0-9P]+_9T[LSH]VT$} $master -> stem]} {
    set stems [list $stem]
    if {[regexp {^G(.*)} $stem -> short]} {lappend stems $short}
    if {$stem in {GBUF CLKBUF BUF}} {set stems {BUF CLKBUF}}
    foreach name $stems {
      foreach drive {0P5 1 2 4 6 8 12 16 24} {
        set candidate ${name}X${drive}_9TLVT
        if {$candidate eq $master} {continue}
        set lib [get_lib_cells -quiet */$candidate]
        if {[llength $lib]==1} {lappend answer [list $candidate $lib]}
      }
    }
  }
  set options($master) $answer
  return $answer
}
proc candidates_for_pass {limit} {
  global allgpio
  set paths [find_timing_paths -to $allgpio -path_delay max -group_path_count 40 -sort_by_slack]
  set cells {}
  foreach path $paths {
    foreach point [get_property $path points] {
      set pin [get_property $point pin]
      set name [get_full_name $pin]
      if {![regexp {^(.+)/(Y|Q)$} $name -> inst]} {continue}
      if {[regexp {^(cts_|clocks\.|root_gate|soc\.rcc\.|.*hold[0-9])} $inst]} {continue}
      if {![dict exists $cells $inst]} {dict set cells $inst [lindex [get_cells -of_objects $pin] 0]}
    }
    if {[dict size $cells]>=$limit} {break}
  }
  return $cells
}
report_worst_slack -max -digits 6
set start [clock milliseconds]
set total 0
for {set pass 0} {$pass<18} {incr pass} {
  set cells [candidates_for_pass [expr {$pass<6 ? 130 : 480}]]
  set changed 0
  puts "BEGIN $pass [score] size [dict size $cells]"; flush stdout
  dict for {inst object} $cells {
    set orig [get_property $object ref_name]
    set best $orig
    set bestlib [$object liberty_cell]
    set init [score]
    set bestscore [lindex $init 2]
    if {[info exists skip($inst)] && $skip($inst)>$pass} {continue}
    foreach entry [candidates $orig] {
      lassign $entry master lib
      if {![replace_cell $object $lib]} {continue}
      incr total
      lassign [score] wns sum cost
      if {$cost > $bestscore+0.0001 && $wns >= [lindex $init 0]-0.01} {
        set best $master
        set bestlib $lib
        set bestscore $cost
      }
    }
    if {[get_property $object ref_name] ne $best && ![replace_cell $object $bestlib]} {
      error "Could not restore selected master on $inst"
    }
    if {$best ne $orig} {
      incr changed
      puts $log "$inst $orig $best"; flush $log
    } else {set skip($inst) [expr {$pass+3}]}
  }
  puts "END $pass [score] changes $changed trials $total elapsed [expr {([clock milliseconds]-$start)/1000.0}]"; flush stdout
  if {$changed==0 && $pass>7} {break}
  if {[lindex [score] 0]>.03} {break}
}
close $log
report_checks -to $allgpio -path_delay max -format full_clock_expanded -fields {capacitance slew fanout input_pin} -digits 5 -group_path_count 40 > $output/paths.rpt
report_worst_slack -max -digits 6
report_worst_slack -min -digits 6
report_tns -max -digits 6
puts FINISHED
