"""Re-import the exported archive through the pinned Frame's slot staging code."""
import json
from pathlib import Path
import sys
import tempfile

import integrate

archive = Path(sys.argv[1]).resolve(strict=True)
project = archive.parents[1]
config = json.loads((project / 'macro.json').read_text())
frame = project.parent / 'frame'
libs = json.loads((frame / 'integration/libraries.json').read_text())
# Keep the Frame's default standard-cell model. Add the two local SRAM views.
for lib in libs['libraries']:
    lib['sources'] = ['frame/' + name for name in lib['sources']]
for lib in config['dependencies'][1:]:
    lib['sources'] = [project.name + '/' + name for name in lib['sources']]
    libs['libraries'].append(lib)
config_path = project / 'libraries.json'
config_path.write_text(json.dumps(libs, indent=2) + '\n')
available = integrate.libraries(project.parent, config_path)
with tempfile.TemporaryDirectory(dir=project) as tmp:
    entry = {'slot': 1, 'rtl_export': archive.name}
    integrate.stage_macro(archive.parent, entry, Path(tmp) / 'slot1', available)
print('PASS Frame slot import', archive.name)
