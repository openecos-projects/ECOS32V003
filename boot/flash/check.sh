#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
boot/flash/build.sh
python3 -B boot/flash/host_test.py
out=$PWD/Peripheral/spinal/target/loader
b=$PWD/Peripheral/spinal/target/mpc
PYTHONPATH=boot python3 -B - "$out" <<'PY'
from pathlib import Path
import sys,struct
from upload import header
from flash import manifest,page
out=Path(sys.argv[1]); loader=(out/'loader.bin').read_bytes()
def save(path,data):
    path.write_text(''.join(f'{v:02x}\n' for v in data))
# RV32: write GPIO signature 2 then enable both pins and park.
code=struct.pack('<6I',0x400002b7,0x00200313,0x0062a023,0x00300313,0x0062a423,0x0000006f)
for size in (4,515,20739):
    d=out/str(size); d.mkdir(exist_ok=True)
    image=code[-4:] if size==4 else code+bytes((k*53+k//256+7)%256 for k in range(size-len(code)))
    if size==515:
        save(d/'oversize.hex',manifest(bytes((1<<22)+1)))
    save(d/'loader.hex',header(loader)+loader)
    save(d/'manifest.hex',manifest(image))
    save(d/'pages.hex',b''.join(page(image,x) for x in range(0,size,256)).ljust(33792,b'\0'))
PY
for mhz in ${MHZ:-100 50}; do
  verilator --binary --timing --no-sched-zero-delay --timescale 1ns/1ps --top-module loader_tb --Mdir "$out/v$mhz" -DMHZ=$mhz -DLOADER_SIZE=$(stat -c%s "$out/loader.bin") \
    boot/flash/loader_tb.sv "$b/$mhz"/rtl/{Soc.v,cpu.v,MacroTop.sv} "$b/$mhz"/models/{rom.v,*_core.v} \
    "$b/$mhz/build/prepared/library-0.sv" >"$out/compile$mhz.log" 2>&1
  if [[ $mhz == 100 ]]; then size=20739; rate=10; else size=515; rate=5; fi
  (cd "$out/$size" && timeout 500 "$out/v$mhz/Vloader_tb" +size=$size +rate=$rate +retry) | tee "$out/test$mhz.log"
  grep -q "^PASS $mhz MHz" "$out/test$mhz.log"
  if [[ $mhz == 50 && ${RECOVERY:-0} == 1 ]]; then boot/flash/recovery.sh; fi
  if [[ $mhz == 100 && ${NEGATIVE:-0} == 1 ]]; then
    for fault in badid blocked badheader corrupt; do
      (cd "$out/515" && timeout 300 "$out/v100/Vloader_tb" +size=515 +rate=10 +$fault) | tee "$out/$fault.log"
      grep -q '^PASS reject' "$out/$fault.log"
      if grep -q '%Fatal' "$out/$fault.log"; then exit 1; fi
    done
  fi
done
