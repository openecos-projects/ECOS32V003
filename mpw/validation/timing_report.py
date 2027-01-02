"""Collect extracted timing evidence without distributing netlists or PDK views."""
import argparse
import gzip
import hashlib
import json
from pathlib import Path
import re
import sys


def load(path):
    return json.loads(path.read_text())


def summarize(ws, load_pf, sta_workspace=None):
    steps = {s['name']:s for s in load(ws/'home/flow.json')['steps']}
    def feature(name):
        step = steps[name]
        if step['state'] != 'Success':
            raise ValueError(f'{name} did not complete')
        return ws/step['directory']/'feature'
    def result(name):
        return load(feature(name)/f'{name}.step.json')
    sta_workspace = sta_workspace or ws
    analysis = {s['name']:s for s in load(sta_workspace/'home/flow.json')['steps']}
    if (sta_workspace.parent/'diagnostic.json').is_file():
        raise ValueError('Keep fixed-drive diagnostics separate from stock-library timing reports')
    if sta_workspace!=ws:
        for ext in ('v','def'):
            src=feature('filler').parent/'output'/f'ChipTop_filler.{ext}.gz'
            copied=sta_workspace/'origin'/src.name
            if not copied.is_file() or src.read_bytes()!=copied.read_bytes():
                raise ValueError('STA project is based on a different filler export')
        if (ws.parent/'timing.toml').read_bytes()!=(sta_workspace.parent/'timing.toml').read_bytes():
            raise ValueError('STA constraint mismatch')
    sta = sta_workspace/analysis['sta']['directory']/'feature'
    published = load(sta/'sta_published_corners.json')['corners']
    sta_info = load(sta/'sta.step.json')['sta'] if analysis['sta']['state']=='Success' else {}
    ecc_counts = {k:v for k,v in sta_info.items() if k.endswith('_count')}
    ecc = {}
    for corner in published:
        report = sta/corner/'qor_summary.json'
        if report.is_file():
            data = load(report)
            ecc[corner] = dict(summary=data['summary'], groups=data['path_groups'],
                               design_statistics=data['design_statistics'])
    modes = {}
    folder = ws/'sta-modes'/f'extracted-{load_pf}'
    rcx_out = feature('rcx').parent/'output'
    with gzip.open(rcx_out/'ChipTop_rcx.v.gz','rb') as stream:
        digest = hashlib.file_digest(stream,'sha256').hexdigest()
    if digest != hashlib.sha256((folder/'mapped.v').read_bytes()).hexdigest():
        raise ValueError('OpenSTA netlist does not match RCX')
    coverage = {}
    for path in sorted(folder.glob('*.log')):
        text = path.read_text()
        mode,corner,rc = path.stem.split('-',2)
        if (f'MODE pll={mode} CORNER {corner}\n' not in text or f'OUTPUT LOAD {load_pf} pF' not in text
                or not (rcx_out/f'ChipTop_{rc}.spef.gz').is_file()
                or 'CLOCKS propagated' not in text or 'slack (' not in text.partition('FLASH IN')[2]
                or re.search(r'^Error',text,re.M)):
            raise ValueError(f'Incomplete OpenSTA log: {path.name}')
        entry = {}
        for delay, name in [('max','setup'),('min','hold')]:
            wns, = re.findall(rf'^worst slack {delay} ([-.\d]+)',text,re.M)
            tns, = re.findall(rf'^tns {delay} ([-.\d]+)',text,re.M)
            paths = (folder/f'{path.stem}-{delay}.rpt').read_text()
            failures = [(float(fields[-2]),fields[0]) for line in paths.splitlines()
                        if '(VIOLATED)' in line and (fields:=line.split())]
            entry[name] = dict(wns_ns=float(wns),tns_ns=float(tns),violations=len(failures))
            if failures:
                entry[name]['worst_endpoint'] = min(failures)[1]
        entry['unannotated_drivers'] = int(re.search(r'Found (\d+) unannotated drivers', text)[1])
        entry['partial_drivers'] = int(re.search(r'Found (\d+) partially unannotated drivers', text)[1])
        entry['warnings'] = [line for line in text.splitlines() if line.startswith('Warning:')]
        entry['black_boxes'] = sorted(set(re.findall(r'module (\S+) not found',text)))
        details = dict(
            unannotated=sorted(re.findall(r'^ (\S+)$',text.partition('unannotated drivers.')[2].partition('Found ')[0],re.M)),
            unclocked=sorted(re.findall(r'^  (\S+)$',text.partition('unclocked register/latch pins.')[2].partition('Warning:')[0],re.M)),
            unconstrained=sorted(re.findall(r'^  (\S+)$',text.partition('unconstrained endpoints.')[2].partition('CHECK min')[0],re.M)))
        if details!=coverage.setdefault(mode,details):
            raise ValueError(f'Endpoint coverage differs across corners for mode {mode}')
        modes[path.stem] = entry
    routing = result('routing')['routing']
    lvs = result('lvs')
    rcx = result('rcx')['rcx']
    return dict(netlist_sha256=digest,
                connected=routing['active_nets_connected'],
                router_violations={k:routing['VR'][k+'_total_violation_num'] for k in ['among_net','within_net']},
                drc=result('drc')['drc'],lvs={k:lvs[k] for k in ['entity','connectivity']},
                antenna=result('antenna_check')['antenna_check'],
                route_lec=result('post_route_lec')['lec']['proven'],
                spef_count=rcx['spef_file_count'],missing_spef=rcx['missing_corner_count'],
                spef_parse_failures=rcx['electrical_summary']['parse_failure_count'],
                expected_corners=published,ecc_state=analysis['sta']['state'],ecc=ecc,
                ecc_counts=ecc_counts,modeling_warnings=sta_info.get('modeling_warnings',{}),
                opensta_load_pf=float(load_pf),opensta=modes,opensta_coverage=coverage)


if __name__=='__main__':
    cli=argparse.ArgumentParser(description=__doc__)
    cli.add_argument('workspace',type=Path)
    cli.add_argument('--load-pf',default='7')
    cli.add_argument('--sta-workspace',type=Path,help='independent RCX/STA run from the same filler export')
    args=cli.parse_args()
    summary=summarize(args.workspace,args.load_pf,args.sta_workspace)
    print(json.dumps(summary,indent=2,sort_keys=True))
    aliases={'MAX_125':'ss','MIN_m40':'ff','TYP_25':'tt','WCL_m40':'wcl','ML_125':'ml'}
    expected=set()
    for pair in summary['expected_corners']:
        corner,rc=pair.split('/')
        for mode in (0,1):
            expected.add(f'{mode}-{aliases[corner]}-{rc}_{corner.split("_")[1]}C')
    if (len(expected)!=26 or set(summary['opensta'])!=expected or summary['ecc_state']!='Success'
            or len(summary['ecc'])!=13 or summary['spef_count']!=9
            or summary['missing_spef'] or summary['spef_parse_failures']):
        sys.exit('Incomplete corner coverage')
    if (any(row[k]['violations'] or row[k]['wns_ns']<0 for row in summary['opensta'].values() for k in ('setup','hold'))
            or any(row['summary'][k]['nvp'] or row['summary'][k]['wns']<0 for row in summary['ecc'].values() for k in ('setup','hold'))):
        sys.exit('Extracted timing violations remain')
    if any(row['warnings'] or row['black_boxes'] or row['unannotated_drivers'] or row['partial_drivers']
           for row in summary['opensta'].values()):
        sys.exit('Review timing coverage and annotation warnings')
