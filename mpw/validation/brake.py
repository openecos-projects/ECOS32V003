"""Buffer the long BKIN data path while keeping its combinational shutdown behavior."""
import argparse
from pathlib import Path
import re
from eco_project import bind, check_masters
from hold_eco import run_stage


def main():
    cli=argparse.ArgumentParser(description=__doc__)
    for key in ('workspace','project','destination'):
        cli.add_argument(key,type=Path)
    cli.add_argument('--buffer',choices=('buffer16','buffer24'),required=True)
    args=cli.parse_args()
    scripts,=args.workspace.resolve().glob('*_timing_optimization_sizer/script')
    src=args.project.resolve()
    dest=args.destination.resolve()
    layout,netlist=[src/f'seeded.{ext}' for ext in ('def','v')]
    check_masters(layout,netlist)
    data=layout.read_text()
    pad=r'( input_bank\[2\].pad C )'
    load='( brake_CLKMX2X0P5_9TSVT_S S )'
    if data.count(f'- brake {pad} {load} + USE SIGNAL ;')!=1:
        raise ValueError('Unexpected BKIN network')
    dest.mkdir()
    out=dest/'legalized'
    run_stage(out,scripts,layout,netlist,{},brake=args.buffer)
    trial=out/'eco.def'
    data=trial.read_text()
    expected={'buffer16':'BUFX16_9TLVT','buffer24':'BUFX24_9TLVT'}[args.buffer]
    if data.count(f'- bkin_delay1 {expected} ')!=1:
        raise ValueError('Missing expected BKIN buffer')
    for pin,other in [('A',pad),('Y',load)]:
        row,=[row for row in data.partition('\nNETS ')[2].split(';') if f'( bkin_delay1 {pin} )' in row]
        if other not in row or len(re.findall(r'\( \S+ \S+ \)',row))!=2:
            raise ValueError('Unexpected BKIN buffer connection')
    bind(src,dest,trial,out/'eco.v',[layout,netlist,out/'brake.txt'])


if __name__=='__main__':
    main()
