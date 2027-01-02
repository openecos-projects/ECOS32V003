"""Stage two independent kit projects. Preserve their UIDs across re-generation."""
import json
import re
import shutil
import struct
from pathlib import Path

root=Path(__file__).resolve().parents[1]
b=root/'Peripheral/spinal/target/mpc'
words=struct.iter_unpack('<I',(b/'boot.bin').read_bytes())
program='\n      '.join(f"{i}: word_at=32'h{v:08x};" for i,(v,) in enumerate(words))
test=(root/'mpc/test/MacroTb.sv.in').read_text().replace('// PROGRAM_WORDS',program)
for mhz in (50,100):
    dest=b/str(mhz)
    for d in ('tests','models'): (dest/d).mkdir(exist_ok=True)
    shutil.copyfile(root/'mpc/rtl/MacroTop.sv',dest/'rtl/MacroTop.sv')
    # Local diagnostics for generated code only. Keep pin-loop and contention checks.
    for file in ('cpu.v','Soc.v'):
        path=dest/'rtl'/file
        text=path.read_text()
        if file=='cpu.v' and 'lint_off WIDTHEXPAND' not in text:
            text=text.replace('module darch_adder (','module darch_adder (\n/* verilator lint_off WIDTHEXPAND */')
            text=text.replace('module darch_cpu_flat (','module darch_cpu_flat (\n/* verilator lint_off VARHIDDEN */')
            text=text.rstrip().removesuffix('endmodule')+'/* verilator lint_on VARHIDDEN */\n/* verilator lint_on WIDTHEXPAND */\nendmodule\n'
        if file=='Soc.v' and 'lint_off SYNCASYNCNET' not in text:
            # RCC releases reset synchronously. Darch samples it synchronously,
            # while the peripheral FFs use asynchronous assertion.
            prefix, rcc = text.split('module AxiLite4Rcc (', 1)
            rcc = re.sub(r'(?m)^  reg +_zz_axi_aw_ready_1;$',r'/* verilator lint_off SYNCASYNCNET */\n\g<0>\n/* verilator lint_on SYNCASYNCNET */', rcc, count=1)
            text = prefix + 'module AxiLite4Rcc (' + rcc
            text=re.sub(r'(?m)^  wire .* rcc_resetnOut;$',r'/* verilator lint_off SYNCASYNCNET */\n\g<0>\n/* verilator lint_on SYNCASYNCNET */',text)
            text=re.sub(r"\(core_channels_(\d+)_length >>> 1'd1\)",r'core_channels_\1_length[15:1]',text)
        path.write_text(text)
    (dest/'tests/MacroTb.sv').write_text(test.replace('HALF_PERIOD',str(500//mhz)))
    libs=[]
    for vt in ('HVT','LVT','SVT'):
        f=f'ICsprout55_9T{vt}_basic.v'
        shutil.copyfile(b/'frame/integration/technology/cx55/models'/f,dest/'models'/f)
        libs.append('models/'+f)
    deps=[dict(name='ics55-9t-basic',functional=True,sources=libs)]
    for n in (2048,3072):
        name=f'ics55_ecos_sram_{n}x32_m8'
        file=f'{name}_core.v'
        model=(root/'Ecosip'/name/'verilog'/file).read_text()
        model=re.sub(r'(?m)^assign (mem_(?:write|read)\d+) =',r'wire \1;\nassign \1 =',model)
        (dest/'models'/file).write_text(model)
        deps.append(dict(name=name,functional=True,sources=['models/'+file]))
    shutil.copyfile(b.parent/'boot/rom.v',dest/'models/rom.v')
    deps.append(dict(name='ics55_ecos_rom_1024x32_m8_b1',functional=True,sources=['models/rom.v']))
    manifest=dict(uid={50:'4e026d8789ee48589390a45c785efa6a',100:'aae7ce12d3204d42811c8ba1087d6598'}[mhz],
                  describe=f'ECOS32V003 {mhz} MHz',rtl=dict(sources=['rtl/cpu.v','rtl/Soc.v','rtl/MacroTop.sv'],
                                                          defines={'SYNTHESIS':1}),dependencies=deps)
    (dest/'macro.json').write_text(json.dumps(manifest,indent=2)+'\n')
