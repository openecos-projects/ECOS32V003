"""Independently audit one successful ECC physical checkpoint, including CTS coverage."""
import argparse
import gzip
import hashlib
import json
import os
from pathlib import Path
import subprocess
import sys


def verify(workspace, stage):
    ws = Path(workspace).resolve()
    steps = json.loads((ws/'home/flow.json').read_text())['steps']
    step = next(s for s in steps if s['name']==stage)
    if step['state']!='Success':
        raise ValueError(f'{stage} did not complete')
    fp = ws/step['directory']
    layout,netlist = [fp/'output'/f'ChipTop_{stage}.{ext}.gz' for ext in ('def','v')]
    config = json.loads((ws/'config/floorplan_ecc.json').read_text())
    bond = Path(config['io_placer']['io_cell']['file_path']).parent/'bond.csv'
    lef = Path(os.environ['ECC_PDK_ROOT'])/'IP/IO/lef/IC055L_GPIO3P3V_CDG_6M.lef'
    audit = Path(__file__).resolve().parents[1]/'backend/audit.py'
    proc = subprocess.run([sys.executable,'-B',audit,layout,'--bond',bond,'--lef',lef],stdout=subprocess.PIPE)
    report = json.loads(proc.stdout)
    if proc.returncode or not report['ok']:
        raise ValueError(str(report['defects'])[:1024])
    info=json.loads((fp/f'feature/{stage}.step.json').read_text())
    data = dict(stage=stage, state=step['state'], runtime=step['runtime'],
                netlist_sha256=hashlib.sha256(netlist.read_bytes()).hexdigest(),
                def_sha256=hashlib.sha256(layout.read_bytes()).hexdigest(),
                ring_contacts=report['ring_contacts'], macros=report['macros'],
                signal_count=report['signal_count'], constraints=info.get('constraints',{}))
    digest=hashlib.sha256()
    with gzip.open(netlist,'rb') as stream:
        for block in iter(lambda:stream.read(1024*1024),b''):
            digest.update(block)
    data['uncompressed_netlist_sha256']=digest.hexdigest()
    if stage=='routing':
        route=info['routing']
        data['connected']=route['active_nets_connected']
        data['violations']={key:route['VR'][key+'_total_violation_num'] for key in ('among_net','within_net')}
        if not data['connected'] or any(data['violations'].values()):
            raise ValueError('Open nets or router violations')
    if stage=='preplace':
        data['changes'] = info['actions']
        if info['actions']['fixed_placement_changes'] or info['actions']['removed_instances']:
            raise ValueError('Unexpected instance removal or movement')
    if stage=='placement':
        handoff = fp/'feature/debug/pl/ChipTop/midplace_handoff.json.gz'
        if handoff.is_file():
            with gzip.open(handoff, 'rt') as stream:
                result = json.load(stream)
            repair = result['repair']['stages']['repair_design']
            data['midplace_repair'] = {key:repair[key] for key in (
                'status', 'inserted_count', 'resized_count', 'timing_before', 'timing_after')}
            data['midplace_repair']['timing_source'] = result['timing_source']
    if stage=='diff_sizing':
        summary = fp/'feature/debug/diff_sizing/diff_sizing_summary.json.gz'
        with gzip.open(summary, 'rt') as stream:
            result = json.load(stream)
        commit = result['sizing_commit']
        if result['status'] != 'ok' or not commit['ok'] or commit['failed_count']:
            raise ValueError('Incomplete sizing commit')
        sizing = result['sizing']
        # Keep optimizer scores separate from the post-commit timing evaluation.
        metrics = ('wns', 'tns', 'slew_violation', 'cap_violation')
        data['diff_sizing'] = dict(
            timing_rc_mode=result['timing_rc_mode'], rounds=result['rounds'],
            best_round=sizing['best_round'], stop_reason=sizing['stop_reason'],
            commit={k:commit[k] for k in ('accepted_count','rejected_count','failed_count')},
            initial_objective={k:sizing['initial_objective'][k] for k in metrics},
            best_objective={k:sizing['best_objective'][k] for k in metrics},
            final_timing={k:result['final_timing'][k] for k in metrics})
    if stage=='cts':
        data['cts']=info['cts']
        clocks = {c['clock']:c for c in info['cts']['timing_quality']['clocks']}
        if not all(k in clocks for k in ('ext','slow','pll','system')) or clocks['system']['sink_count']<18000:
            raise ValueError('Incomplete clock coverage, check the static clock mux output')
        log = (fp/'log/cts.log').read_text()
        if 'Hard Macro Sinks          | 3 ' not in log:
            raise ValueError('The two SRAM clocks and the ROM clock are required')
        config = json.loads((ws/'config/cts_ecc.json').read_text())
        data['cts_limits'] = {k:config[k] for k in ('skew_bound','max_cap','max_sink_tran','max_buf_tran')}
        # Report the final connected group separately without waiving global skew.
        for line in reversed(log.splitlines()):
            if 'Clock timing connectivity: clock=system,' in line:
                fields = dict(item.split('=',1) for item in line.split('connectivity: ')[1].split(', ') if '=' in item)
                data['system_connectivity'] = fields
                break
        data['skew_violations']=[k for k,c in clocks.items() if not c['target_met']]
    if (fp/f'feature/{stage}.db.json').exists():
        physical = json.loads((fp/f'feature/{stage}.db.json').read_text())['Design Layout']
        data['physical'] = {k:v for k,v in physical.items() if 'unplaced' in k or 'overlap' in k or 'conflicts' in k}
        if stage in ('placement','diff_sizing','legalization') and any(physical[k] for k in ['unplaced_std_cells','macro_overlap_pairs','overlap_excess_area']):
            raise ValueError('Unplaced cells or overlaps')
    return data


if __name__=='__main__':
    cli=argparse.ArgumentParser(description=__doc__)
    cli.add_argument('workspace',type=Path)
    cli.add_argument('stage')
    args=cli.parse_args()
    data=verify(args.workspace,args.stage)
    print(json.dumps(data,indent=2,sort_keys=True))
    if data.get('skew_violations'):
        sys.exit('Clock coverage complete, skew targets missed: '+', '.join(data['skew_violations']))
