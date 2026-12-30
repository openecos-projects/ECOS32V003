#!/usr/bin/env bash
# Run after check.sh. Measure full-size cuts separately from the shipped SoC.
set -euo pipefail
cd "$(dirname "$0")/../../.."
: "${LIBERTY:?ICS55 SS SVT library required}" "${FAST_LIBERTY:?ICS55 FF SVT library required}"
d=Soc/test/expansion
out=$PWD/target/expansion
# Use the behavioural latch model for the ICG, not a second library definition.
yosys -ql "$out/models.log" -p "read_liberty -ignore_miss_func -ignore_miss_dir $LIBERTY; write_verilog -noattr $out/models.v"
for unit in irq event rcc dma mux; do
  top=tb; tb=$d/$unit.sv; extra=(); model=''; script=Soc/test/io/timing.tcl
  case $unit in
    irq) export TOP=IrqGroups;;
    event) export TOP=AxiLite4Event;;
    rcc) export TOP=AxiLite4Rcc;extra=(Peripheral/Rcc/test/icg.v);model='read_verilog -sv Peripheral/Rcc/test/icg.v;';;
    mux) export TOP=AxiLite4Mux;;
    dma) export TOP=DmaController;top=dma_tb;tb=Peripheral/Dma/test/dma_tb.sv;script=Peripheral/Dma/test/timing.tcl;;
  esac
  export NETLIST=$out/$unit.net.v
  echo "$unit 100 MHz expanded"
  yosys -ql "$out/$unit.map.log" -p "$model read_verilog $out/100/$TOP.v; synth -top $TOP -flatten -noabc; check -assert; select -assert-none t:\$_DLATCH*; dfflibmap -liberty $LIBERTY; abc -liberty $LIBERTY -constr Peripheral/Atim/test/ics55.constr -D 10000; iopadmap -bits -outpad BUFX0P5_9TSVT A:Y $TOP/o:*; splitnets -format _; clean -purge; stat -liberty $LIBERTY; write_verilog -noattr -noexpr -nodec $NETLIST"
  grep 'Chip area' "$out/$unit.map.log"
  iverilog -g2012 -ISoc/test/io -I"$d" -I"$out" -DMHZ=100 -DEXPANDED -DLIBERTY_MODELS -s "$top" -o "$out/$unit.gate" "$tb" "$NETLIST" "$out/models.v" "${extra[@]}"
  timeout 180 vvp "$out/$unit.gate"
  for delay in max min; do
    lib=$LIBERTY
    if [[ $delay == min ]]; then lib=$FAST_LIBERTY; fi
    log=$out/$unit.$delay.log
    DELAY=$delay MODE=$delay LIBERTY=$lib sta -no_init -exit "$script" >"$log" 2>&1
    grep 'slack (' "$log"
    if grep -E '^Error|^Warning|VIOLATED' "$log"; then exit 1; fi
    grep -q 'slack (MET)' "$log"
  done
done
