#!/usr/bin/env bash
set -eo pipefail
cd "$(dirname "$0")/../.."
source Peripheral/spinal/target/atim-tools/pr-env
set -u
export SIM_DIR="$PWD/Peripheral/spinal/target/mpw/isp"
mkdir -p "$SIM_DIR"
export TMPDIR="$SIM_DIR"
prefix=${RISCV_PREFIX:-riscv64-unknown-elf-}
"${prefix}as" -march=rv32i -mabi=ilp32 mpw/test/isp_payload.S -o "$SIM_DIR/payload.o"
"${prefix}ld" -m elf32lriscv --no-relax -Ttext=0x10000000 "$SIM_DIR/payload.o" -o "$SIM_DIR/payload.elf"
"${prefix}objcopy" -O binary "$SIM_DIR/payload.elf" "$SIM_DIR/payload.bin"
PYTHONPATH=boot python3 -B - "$SIM_DIR" <<'PY'
from pathlib import Path
import sys
from upload import header
out = Path(sys.argv[1])
image = (out / 'payload.bin').read_bytes()
(out / 'packet.hex').write_text(''.join(f'{b:02x}\n' for b in header(image) + image))
PY
bash mpw/sim.sh isp_tb mpw/test/isp_tb.sv "-DIMAGE_BYTES=$(stat -c%s "$SIM_DIR/payload.bin")" | tee "$SIM_DIR/isp.log"
grep -q '^PASS MPW UART ISP' "$SIM_DIR/isp.log"
