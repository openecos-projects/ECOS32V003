#!/usr/bin/env bash
# Run from repository root. Normalize sv2v 0.0.13 interface references and PLIC casts.
set -euo pipefail
sv2v --top=darch_irq_flat core/{axi_if,darch_plic,darch_clint}.sv \
  Peripheral/spinal/BlackBox/rtl/darch_irq_flat.sv | python3 -c '
import sys,re
text = sys.stdin.read()
# sv2v inlines both slaves into sibling generate blocks. After Yosys
# specializes SYS_CLOCK_MHZ the module name changes, so absolute references
# to darch_irq_flat.p and .c become undriven wires. Use the local AXI scopes.
for bus in ("p", "c"):
    prefix = f"darch_irq_flat.{bus}."
    if text.count(f"begin : {bus}\n") != 1 or prefix not in text:
        sys.exit(f"Review sv2v IRQ interface scope {bus}")
    text = text.replace(prefix, f"{bus}.")
# A conditional block-local temporary otherwise infers a latch per loop iteration.
text,n = re.subn(r"reg \[4:0\] sv2v_tmp_cast;\s+sv2v_tmp_cast = i;\s+m_claim = sv2v_tmp_cast;", "m_claim = i[4:0];", text)
if n != 1 or "PLIC_ADDR = 32\x27he1000000;" not in text:
    sys.exit("Review sv2v PLIC expansion and configured base")
# The priority array is aligned to 128 bytes. Keep exactly the low five word bits.
text = text.replace("sv2v_tmp_cast = (addr - PRIORITY_A) >> 2;", "sv2v_tmp_cast = addr[6:2];")
text = text.replace("PRIORITY_AE = 33\x27sd3774873728;", "PRIORITY_AE = PRIORITY_A + 32\x27d128;")
sys.stdout.write(text)
'
