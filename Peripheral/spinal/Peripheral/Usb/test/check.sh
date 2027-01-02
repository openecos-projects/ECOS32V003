#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../../../.."
user_path=$PATH
slow=${LIBERTY:-}
fast=${FAST_LIBERTY:-}
if [[ -f Peripheral/spinal/target/atim-tools/pr-env ]]; then
  source Peripheral/spinal/target/atim-tools/pr-env
  export PATH="$user_path:$PATH"
fi
export LIBERTY=${slow:-${LIBERTY:-}} FAST_LIBERTY=${fast:-${FAST_LIBERTY:-}}
cd Peripheral/spinal
d=Peripheral/Usb/test
out=$PWD/$d/target
mkdir -p target "$out"
export TMPDIR="$out"
for f in 50 80 100; do rm -f "$out/$f/AxiLite4Usb.v"; done
flock target/c8-sbt.lock sbt 'runMain CPU_TEST.peripheral.Usb.UsbGen 50' 'runMain CPU_TEST.peripheral.Usb.UsbGen 80' 'runMain CPU_TEST.peripheral.Usb.UsbGen 100' | tee "$out/sbt.log"
simulate() {
  local name=$1 freq=$2
  shift 2
  iverilog -g2012 -s usb_tb -o "$out/$name.sim" "$d/usb_tb.sv" "$@"
  timeout 90 vvp "$out/$name.sim" +half="$(awk -v f="$freq" 'BEGIN{print 500/f}')" | tee "$out/$name.log"
  grep -q '^PASS USB' "$out/$name.log"
}
for f in 50 80 100; do
  rtl=$out/$f/AxiLite4Usb.v
  test -s "$rtl"
  simulate "rtl$f" "$f" "$rtl"
done
test -s "$LIBERTY" && test -s "$FAST_LIBERTY" || { echo '需要 ICS55 LIBERTY 和 FAST_LIBERTY'; exit 1; }
export NETLIST=$out/mapped.v
printf 'set_driving_cell BUFX2_9TSVT\nset_load 20\n' > "$out/abc.constr"
yosys -ql "$out/map.log" -p "read_verilog $rtl; hierarchy -check -top AxiLite4Usb; synth -flatten -noabc -top AxiLite4Usb; check -assert; select -assert-none t:\$_DLATCH*; dfflibmap -liberty $LIBERTY; abc -liberty $LIBERTY -constr $out/abc.constr -D 8000; splitnets; clean; iopadmap -bits -outpad BUFX0P5_9TSVT A:Y AxiLite4Usb/w:axi_* AxiLite4Usb/w:tx* AxiLite4Usb/w:busy AxiLite4Usb/w:irq; stat -liberty $LIBERTY; write_verilog -noattr -noexpr -nodec $NETLIST"
grep 'Chip area' "$out/map.log"
for corner in setup hold; do
  log=$out/$corner.log
  (if [[ $corner == hold ]]; then export LIBERTY=$FAST_LIBERTY USB_HOLD=1; fi
   sta -no_init -exit "$d/timing.tcl") > "$log" 2>&1
  if grep -E '^Error|VIOLATED' "$log"; then exit 1; fi
  grep 'slack (MET)' "$log"
done
yosys -ql "$out/models.log" -p "read_liberty -ignore_miss_func -ignore_miss_dir $LIBERTY; write_verilog -noattr $out/models.v"
simulate gate 100 "$NETLIST" "$out/models.v"
