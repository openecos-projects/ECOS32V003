#!/usr/bin/env bash
# Run after mpc/prepare.sh and mpc/check.sh. No hardware or serial port is used.
set -euo pipefail
cd "$(dirname "$0")/../../../../.."
d=Peripheral/spinal/Peripheral/Flash/test
b=$PWD/Peripheral/spinal/target/mpc
out=$PWD/Peripheral/spinal/target/flash-test
mkdir -p "$out"
for mhz in 50 80 100; do
  rtl=$b/$mhz/rtl/Soc.v
  if [[ $mhz == 80 ]]; then rtl=$PWD/Peripheral/spinal/target/atim-soc/80/Soc.v; fi
  test -s "$rtl" || { echo 'Run Soc/test/check-atim.sh and mpc/prepare.sh first' >&2; exit 1; }
  # SpinalHDL may rename the internal timeout register between builds.
  deadline=$(awk -v hz="$(printf '%x' $((mhz*1000000)))" '$2=="<=" && $3 ~ ("h" hz ";$") {print $1}' "$rtl")
  [[ $deadline =~ ^[a-zA-Z0-9_]+$ ]] || { echo 'Check timeout register naming' >&2; exit 1; }
  iverilog -g2012 -s nor_tb -DMHZ=$mhz -DDEADLINE="$deadline" -o "$out/nor$mhz" "$d/nor_tb.sv" Peripheral/spinal/Peripheral/Rcc/test/icg.v "$rtl"
  timeout 20 vvp "$out/nor$mhz"
  iverilog -g2012 -s xip_tb -DMHZ=$mhz -o "$out/xip$mhz" "$d/xip_tb.sv" Peripheral/spinal/Peripheral/Rcc/test/icg.v "$rtl"
  timeout 20 vvp "$out/xip$mhz"
done
prefix=${RISCV_PREFIX:-riscv64-unknown-elf-}
"${prefix}as" -march=rv32i -mabi=ilp32 "$d/roundtrip.S" -o "$out/roundtrip.o"
"${prefix}ld" -m elf32lriscv --no-relax -Ttext=0x10000000 "$out/roundtrip.o" -o "$out/roundtrip.elf"
"${prefix}objcopy" -O binary "$out/roundtrip.elf" "$out/roundtrip.bin"
PYTHONPATH=boot python3 -B - "$out" <<'PY'
from upload import header
from pathlib import Path
import sys
out=Path(sys.argv[1]); image=(out/'roundtrip.bin').read_bytes()
(out/'packet.hex').write_text(''.join(f'{v:02x}\n' for v in header(image)+image))
PY
verilator --binary --timing --timescale 1ns/1ps --top-module isp_tb --Mdir "$out/v100" -DMHZ=100 \
  -DFLASH_ROUNDTRIP -I"$d" -DIMAGE_BYTES=$(stat -c%s "$out/roundtrip.bin") \
  boot/test/isp_tb.sv "$b/100"/rtl/{Soc.v,cpu.v,MacroTop.sv} "$b/100"/models/{rom.v,*_core.v} \
  "$b/100/build/prepared/library-0.sv" >"$out/compile.log" 2>&1
(cd "$out" && timeout 180 v100/Visp_tb) | tee "$out/run.log"
grep -q '^PASS 100 MHz: UART' "$out/run.log"
