#!/usr/bin/env bash
# Run after mpc/prepare.sh and mpc/check.sh. Exercise the actual RX/TX pins at 115200 8N1.
set -euo pipefail
cd "$(dirname "$0")/../.."
out=$PWD/Peripheral/spinal/target/boot
b=$PWD/Peripheral/spinal/target/mpc
prefix=${RISCV_PREFIX:-riscv64-unknown-elf-}
"${prefix}as" -march=rv32i -mabi=ilp32 boot/test/payload.S -o "$out/payload.o"
"${prefix}ld" -m elf32lriscv --no-relax -Ttext=0x10000000 "$out/payload.o" -o "$out/payload.elf"
"${prefix}objcopy" -O binary "$out/payload.elf" "$out/payload.bin"
PYTHONPATH=boot python3 -B - "$out" <<'PY'
from upload import header
from pathlib import Path
import sys
out=Path(sys.argv[1]); image=(out/'payload.bin').read_bytes()
assert len(image)%4==1
assert len(header(bytes(20480)))==12
for length in (0, 3, 20481):
    try:
        header(bytes(length))
    except ValueError:
        continue
    sys.exit('unexpected host length acceptance')
(out/'packet.hex').write_text(''.join(f'{v:02x}\n' for v in header(image)+image))
PY
mkdir -p "$out/verilog"
cp "$out"/*.romcode "$out/verilog/"
for model in Ecosip/ics55_ecos_rom_*/verilog/*b1{,_core}.v "$out/rom.v"; do
  iverilog -g2012 -s rom_tb -o "$out/romtest" boot/test/rom_tb.sv "$b/100/rtl/Soc.v" "$model"
  (cd "$out" && timeout 20 vvp romtest)
done
for mhz in 50 100; do
  verilator --binary --timing --timescale 1ns/1ps --top-module isp_tb --Mdir "$out/v$mhz" -DMHZ=$mhz -DIMAGE_BYTES=$(stat -c%s "$out/payload.bin") \
    boot/test/isp_tb.sv "$b/$mhz"/rtl/{Soc.v,cpu.v,MacroTop.sv} "$b/$mhz"/models/{rom.v,*_core.v} \
    "$b/$mhz/build/prepared/library-0.sv" >"$out/compile$mhz.log" 2>&1
  (cd "$out" && timeout 120 "v$mhz/Visp_tb" +negative) | tee "$out/isp$mhz.log"
  grep -q '^PASS UART ISP' "$out/isp$mhz.log"
done
if [[ ${DROPOUT:-0} == 1 ]]; then
  (cd "$out" && timeout 500 v50/Visp_tb +dropout) | tee "$out/dropout.log"
  grep -q '^PASS ROM truncated payload timeout' "$out/dropout.log"
  grep -q '^PASS UART ISP' "$out/dropout.log"
fi
