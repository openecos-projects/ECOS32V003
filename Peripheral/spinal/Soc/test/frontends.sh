#!/usr/bin/env bash
# Requires check-atim.sh for the shared CPU and memory models.
set -euo pipefail
cd "$(dirname "$0")/../../../.."
d=Peripheral/spinal/Soc/test
p=Peripheral/spinal/target
out=$p/frontend
prefix=${RISCV_PREFIX:-riscv64-unknown-elf-}
mkdir -p "$out"
if [[ ${REUSE_RTL:-0} != 1 ]]; then
  (cd Peripheral/spinal && flock target/c8-sbt.lock sbt 'runMain CPU_TEST.Soc.GenerateFrontendTest')
fi
"${prefix}as" -march=rv32i -mabi=ilp32 "$d/frontends.S" -o "$out/test.o"
"${prefix}ld" -m elf32lriscv --no-relax -Ttext=0x20000000 "$out/test.o" -o "$out/test.elf"
"${prefix}objcopy" -O binary --gap-fill 0 --pad-to 0x20001000 "$out/test.elf" "$out/test.bin"
test "$(stat -c%s "$out/test.bin")" = 4096
od -An -v -t x1 "$out/test.bin" >"$out/frontends.hex"
python3 - >"$out/usb_vectors.svh" <<'PY'
# Independent reflected USB token and data CRC references, low byte first.
def crc(value, bits, width, poly):
    mask=(1<<width)-1
    r=mask
    for i in range(bits):
        r=(r>>1) ^ (poly if (r^(value>>i))&1 else 0)
    return r^mask

def token(name, pid, fields):
    v=(crc(fields,11,5,0x14)<<19)|(fields<<8)|pid
    print(f"`define {name}_TOKEN 24'h{v:06x}")

def packet(name, data, pid=0xc3):
    n=len(data)*8
    word=int.from_bytes(data,'little')
    v=(crc(word,n,16,0xa001)<<(8+n))|(word<<8)|pid
    print(f"`define {name}_DATA {n+24}'h{v:x}")

token('OUT',0xe1,135);token('IN',0x69,135);token('SETUP',0x2d,0)
packet('HOST',bytes.fromhex('01234567'))
packet('DEVICE',bytes.fromhex('78563412'))
packet('SETUP',bytes.fromhex('8006000100001200'))
token('EP0_IN',0x69,0);token('EP0_OUT',0xe1,0)
packet('DESC',bytes.fromhex('12010002 00000040 00000100 00010000 0001'),0x4b)
PY
for mhz in ${FREQUENCIES:-50 80 100}; do
  iverilog -g2012 -s frontends_tb -DMHZ=$mhz -o "$out/$mhz/run" "$out/usb_vectors.svh" "$d/frontends_tb.sv" \
    Peripheral/spinal/Peripheral/Rcc/test/icg.v "$p/boot/rom.v" Ecosip/*m8/verilog/*m8.v "$out/$mhz/SocWithFrontends.v" "$p/atim-soc/cpu.v"
  (cd "$out" && timeout 240 vvp "$mhz/run")
done
