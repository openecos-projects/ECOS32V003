#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
case ${1:-} in
  '') Ecosip/fetch-rom.sh; out=Peripheral/spinal/target/boot ;;
  --logic) out=Peripheral/spinal/target/logic-boot/boot ;;
  *) echo 'Usage: boot/build.sh [--logic]' >&2; exit 2 ;;
esac
mkdir -p "$out"
prefix=${RISCV_PREFIX:-riscv64-unknown-elf-}
"${prefix}as" -march=rv32im -mabi=ilp32 boot/isp.S -o "$out/isp.o"
"${prefix}ld" -m elf32lriscv --no-relax -Ttext=0x20000000 "$out/isp.o" -o "$out/isp.elf"
"${prefix}objcopy" -O binary "$out/isp.elf" "$out/isp.bin"
python3 - "$out" "${1:-}" <<'PY'
import pathlib, struct, sys
out=pathlib.Path(sys.argv[1])
name='ics55_ecos_rom_1024x32_m8_b1'
image=(out/'isp.bin').read_bytes()
if not 0 < len(image) <= 4096 or len(image)%4:
    sys.exit('Invalid Boot ROM size')
words=struct.unpack('<1024I',image.ljust(4096,b'\0'))
(out/(name+'.romcode')).write_text(''.join(f'{v:032b}\n' for v in words))
if sys.argv[2]=='--logic':
    # GenerateLogicBoot embeds isp.bin directly into synchronous standard-cell RTL.
    print(f'Logic Boot ROM image: {len(image)} / 4096 bytes')
    sys.exit(0)
# Functional dependency for the User Kit: same synchronous output/enable
# behavior as the vendor _core.v, with no external file access at runtime.
rows=''.join(f"      10\x27d{i}: Q <= 32\x27h{v:08x};\n" for i,v in enumerate(words) if v)
(out/'rom.v').write_text(f'''`timescale 1ns/1ps
module {name}(input wire CLK, CEB, MARE, input wire [3:0] MAR,
  input wire [9:0] A, output reg [31:0] Q);
  always @(posedge CLK) if (!CEB) begin
    case (A)
{rows}      default: Q <= 0;
    endcase
  end
endmodule
''')
print(f'Boot ROM image: {len(image)} / 4096 bytes')
PY
sha256sum "$out"/*.romcode
