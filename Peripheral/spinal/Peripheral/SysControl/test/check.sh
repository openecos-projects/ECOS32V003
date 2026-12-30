#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../../../.."
if [[ -z ${LIBERTY:-} && -f Peripheral/spinal/target/atim-tools/pr-env ]]; then
  source Peripheral/spinal/target/atim-tools/pr-env
fi
: "${LIBERTY:?Set the ICS55 SS library}" "${FAST_LIBERTY:?Set the ICS55 FF library}"
cd Peripheral/spinal
d=Peripheral/SysControl/test
out=$d/out
mkdir -p target "$out"
flock target/c8-sbt.lock sbt 'runMain CPU_TEST.peripheral.SysControl.SysControlGen' | tee "$out/gen.log"
[[ $(grep -c '\[Done\]' "$out/gen.log") == 9 ]]
# Assemble the fragment against the actual integration macros.
{ awk '/^\.macro put /{emit=1} emit{print} /^\.endm/ && emit && ++n==2{exit}' Soc/test/atim.S
  printf '.text\n_start:\n.include "%s/sys.S"\nfailed: nop\n' "$d"
} | "${RISCV_PREFIX:-riscv64-unknown-elf-}as" -march=rv32im -mabi=ilp32 -o "$out/sys.o"
run_test() {
  local mhz=$1 name=$2
  shift 2
  echo "$TOP $name"
  iverilog -g2012 -ISoc/test/io -DMHZ="$mhz" -DTOP="$TOP" "${flags[@]}" -s tb -o "$out/unit" "$d/unit.sv" "$@"
  timeout 30 vvp "$out/unit" | tee "$out/$TOP.$name.log"
  grep -q '^PASS ' "$out/$TOP.$name.log"
}
yosys -ql "$out/models.log" -p "read_liberty -ignore_miss_func -ignore_miss_dir $LIBERTY; write_verilog -noattr $out/models.v"
for TOP in AxiLite4SysTick AxiLite4SysInfo PersonalSysInfo; do
  export TOP NETLIST=$out/$TOP.net.v
  flags=()
  case $TOP in
    AxiLite4SysTick) flags=(-DTIMER);;
    PersonalSysInfo) flags=(-DPERSONAL);;
  esac
  for mhz in 50 80 100; do
    run_test "$mhz" "$mhz" "$out/$mhz/$TOP.v"
  done
  yosys -ql "$out/$TOP.map.log" -p "read_verilog $out/100/$TOP.v; synth -top $TOP -flatten -noabc; check -assert; select -assert-none t:\$_DLATCH*; dfflibmap -liberty $LIBERTY; abc -liberty $LIBERTY -constr Peripheral/Atim/test/ics55.constr -D 10000; iopadmap -bits -outpad BUFX0P5_9TSVT A:Y $TOP/o:*; splitnets -format _; clean -purge; stat -liberty $LIBERTY; write_verilog -noattr -noexpr -nodec $NETLIST"
  grep 'Chip area' "$out/$TOP.map.log"
  run_test 100 gate "$NETLIST" "$out/models.v"
  for delay in max min; do
    lib=$LIBERTY
    if [[ $delay == min ]]; then lib=$FAST_LIBERTY; fi
    log=$out/$TOP.$delay.log
    DELAY=$delay LIBERTY=$lib sta -no_init -exit "$d/timing.tcl" >"$log" 2>&1
    grep 'slack (' "$log"
    if grep -E '^Error|^Warning|VIOLATED' "$log"; then exit 1; fi
    [[ $(grep -c 'slack (MET)' "$log") == 2 ]]
  done
done
