"""Render the physical interconnect of an ECC GDS. Never infer tapeout readiness."""
import argparse
import hashlib
import json
from pathlib import Path
import klayout.lay as lay

cli=argparse.ArgumentParser(description=__doc__)
cli.add_argument('gds',type=Path)
cli.add_argument('png',type=Path)
args=cli.parse_args()
meta=json.loads(args.gds.with_suffix('.merge.json').read_text())
with args.gds.open('rb') as f:
    if hashlib.file_digest(f,'sha256').hexdigest()!=meta['gds_sha256']:
        raise SystemExit('GDS and merge report differ')
view=lay.LayoutView()
view.set_config('background-color','#0A1421')
view.set_config('grid-visible','false')
view.set_config('text-visible','false')
view.load_layout(str(args.gds),True)
cv=view.active_cellview()
if cv.cell.name!='ChipTop':
    raise SystemExit('Unexpected GDS top '+cv.cell.name)
view.max_hier()
# ICsprout55 mapping file drawing layers. Show signal routing and supply grid.
palette={81:0x334357,82:0x3773a0,83:0x27c8ac,84:0xefa64e,85:0xd5789e,103:0x889bce,123:0x7f92b2}
seen=set()
for layer in view.each_layer():
    number=layer.source_layer
    layer.visible=number in palette and layer.source_datatype==1
    if layer.visible:
        seen.add(number)
        layer.fill_color=layer.frame_color=palette[number]
        layer.dither_pattern=0 if number<=85 else 2
if seen!=set(palette):
    raise SystemExit('Missing GDS drawing layers '+str(set(palette)-seen))
view.save_image_with_options(str(args.png),2048,2048,1,2,0,cv.cell.dbbox(),False)
print('ChipTop',cv.cell.dbbox(),'layers',sorted(seen),'merge',meta['status'],'abstract masters',meta['missing_count'])
