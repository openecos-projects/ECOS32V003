#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../.."
d=Soc/test/io
out=$PWD/target/io
mkdir -p "$out"
sbt 'runMain CPU_TEST.Soc.IoRegression'
python3 - "$out/routes.svh" <<'PY'
from pathlib import Path
import sys
Path(sys.argv[1]).write_text(',\n'.join(f'.function_{i}_o(sources[{i}]),.function_{i}_oen(en[{i}]),.function_{i}_i(feedback[{i}])' for i in range(45))+'\n')
PY
if [[ -n ${LIBERTY:-} ]]; then
  yosys -ql "$out/lib.log" -p "read_liberty -ignore_miss_func -ignore_miss_dir $LIBERTY; write_verilog -noattr $out/models.v"
fi
for name in Gpio Mux Uart Spi I2c; do
  export TOP=AxiLite4$name NETLIST=$out/$name.net.v
  for mhz in 50 80 100; do
    rtl=$out/$mhz/$TOP.v
    echo "$name RTL $mhz MHz"
    iverilog -g2012 -I"$d" -I"$out" -DMHZ=$mhz -s tb -o "$out/$name.run" "$d/$name.sv" "$rtl"
    timeout 30 vvp "$out/$name.run"
  done
  synth="read_verilog $out/100/$TOP.v; synth -top $TOP -flatten -noabc; check -assert; select -assert-none t:\$_DLATCH*; stat"
  if [[ -n ${LIBERTY:-} ]]; then
    synth+="; dfflibmap -liberty $LIBERTY; abc -liberty $LIBERTY -constr Peripheral/Atim/test/ics55.constr -D 10000; clean; stat -liberty $LIBERTY; write_verilog -noexpr -noattr -nodec $NETLIST"
  fi
  yosys -ql "$out/$name.log" -p "$synth"
  if [[ -n ${LIBERTY:-} ]]; then
    grep 'Chip area' "$out/$name.log"
    echo "$name mapped 100 MHz"
    iverilog -g2012 -I"$d" -I"$out" -DMHZ=100 -s tb -o "$out/$name.gate" "$d/$name.sv" "$out/models.v" "$NETLIST"
    timeout 30 vvp "$out/$name.gate"
    if [[ -n ${FAST_LIBERTY:-} ]]; then
      # Split aliases on internal buses for the OpenSTA 2.0 Verilog parser.
      export NETLIST=$out/$name.sta.v
      yosys -ql "$out/$name.split.log" -p "read_verilog $out/$name.net.v; splitnets -format _; clean -purge; write_verilog -noattr -noexpr -nodec $NETLIST"
      for delay in max min; do
        lib=$LIBERTY; if [[ $delay == min ]]; then lib=$FAST_LIBERTY; fi
        log=$out/$name.$delay.log
        DELAY=$delay LIBERTY=$lib sta -no_init -exit "$d/timing.tcl" >"$log" 2>&1
        grep 'slack (' "$log"
        [[ $(grep -c 'slack (MET)' "$log") == 2 ]]
        if grep -E '^Error|^Warning|VIOLATED' "$log"; then exit 1; fi
      done
    fi
  fi
done
