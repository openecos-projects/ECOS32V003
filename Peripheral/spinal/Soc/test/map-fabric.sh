#!/usr/bin/env bash
# Run check-atim.sh first to generate the matching standalone and integrated RTL.
set -euo pipefail
cd "$(dirname "$0")/../../../.."
: "${LIBERTY:?ICS55 9T SVT SS 1.08 V 125 C Liberty path required}"
: "${FAST_LIBERTY:?ICS55 9T SVT FF 1.32 V -40 C Liberty path required}"
out=Peripheral/spinal/target/fabric
mkdir -p "$out"
macroLibs=''
for m in ics55_ecos_sram_{2048,3072}x32_m8; do
  macroLibs+=" Ecosip/$m/verilog/${m}_stub.v"
done
failed=0
for TOP in SystemFabric MemoryFabric; do
  export TOP NETLIST=$PWD/$out/$TOP.net.v
  holdFix=''
  if [[ $TOP == MemoryFabric ]]; then
    holdFix='chtype -map ics55_ecos_sram_2048x32_m8 hold8 -map ics55_ecos_sram_3072x32_m8 hold12; techmap -map Peripheral/spinal/Soc/test/sram-hold.v; select -assert-count 1 t:ics55_ecos_sram_2048x32_m8; select -assert-count 1 t:ics55_ecos_sram_3072x32_m8;'
  fi
  yosys -ql "$out/$TOP.log" -p "read_verilog -lib $macroLibs; read_verilog verilog/$TOP.v; synth -top $TOP -flatten -noabc; check -assert; dfflibmap -liberty $LIBERTY; abc -liberty $LIBERTY -constr Peripheral/spinal/Peripheral/Atim/test/ics55.constr -D 10000; $holdFix splitnets; clean; iopadmap -bits -outpad BUFX1_9TSVT A:Y $TOP/w:m_*_ready $TOP/w:s_*_payload_id; stat -liberty $LIBERTY; write_verilog -noexpr -noattr -nodec $NETLIST"
  grep 'Chip area' "$out/$TOP.log" | tail -1
  for phase in max min ss-min; do
    ANALYSIS=${phase#ss-}
    lib=$LIBERTY; corner=ss1p08v125ccmax
    if [[ $phase == min ]]; then lib=$FAST_LIBERTY; corner=ff1p32vm40ccmin; fi
    log=$out/$TOP.$phase.log
    echo "$TOP $corner $ANALYSIS"
    ANALYSIS=$ANALYSIS CORNER=$corner LIBERTY=$lib sta -no_init -exit Peripheral/spinal/Soc/test/fabric-timing.tcl >"$log" 2>&1
    if grep -E '^Error|^Warning|VIOLATED' "$log"; then failed=1; fi
    grep 'slack (' "$log" | head -2
  done
done
yosys -ql "$out/models.log" -p "read_liberty -ignore_miss_func -ignore_miss_dir $LIBERTY; write_verilog -noattr $out/models.v"
python3 Peripheral/spinal/bench/xbar/sim.py --mapped
exit "$failed"
