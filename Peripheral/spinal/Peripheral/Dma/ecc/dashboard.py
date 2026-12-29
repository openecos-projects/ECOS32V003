#!/usr/bin/env python3
"""Create an offline comparison page from the checked sweep CSV."""
import csv
import json
import sys
from pathlib import Path

source = Path(sys.argv[1])
with source.open() as f:
    rows = list(csv.DictReader(f))
assert len(rows) == 35 and len({r['strategy'] for r in rows}) == 35
for row in rows:
    for key, value in row.items():
        if key not in ('strategy', 'start', 'end'):
            row[key] = float(value)
    row['passed'] = row['setup_nvp'] == row['hold_nvp'] == 0 and min(row['setup_wns'], row['hold_wns']) >= 0
rows.sort(key=lambda r: (not r['passed'],r['tdrc'],r['area_um2'],r['total_uw']))
page = '''<!doctype html><html lang="zh-CN"><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
<title>ECOS32V003 · DMA 综合策略对比</title>
<style>
*{box-sizing:border-box}body{margin:0;background:#f7f6f2;color:#252722;font:16px/1.6 system-ui,sans-serif}main{max-width:1120px;margin:auto;padding:30px 4%}small{font-weight:700;letter-spacing:.1em;color:#954015}h1{font-size:clamp(24px,4vw,36px);margin:8px 0}h2{font-size:19px}section{border:1px solid #dedbd1;border-radius:12px;background:white;padding:16px;margin:16px 0}select{background:white;color:inherit;padding:6px;border:1px solid #aaa;border-radius:6px;font:inherit}label{display:inline-block;margin:6px 14px 6px 0}.scroll{overflow:auto}table{border-collapse:collapse;white-space:nowrap;width:100%;font-size:14px;font-variant-numeric:tabular-nums}th,td{text-align:right;padding:8px;border-bottom:1px solid #eee}td:first-child,th:first-child{text-align:left}tr:focus,tr:hover,tr.selected{background:#fff1df}tbody tr{cursor:pointer}.bad{color:#ab302c}.good{color:#006653}#detail{overflow-wrap:anywhere;color:#754117}#plot{min-width:640px;width:100%;display:block}circle{cursor:pointer}circle:hover{stroke:#252722;stroke-width:2}p{margin:6px 0}footer{color:#656761;font-size:14px}</style>
<main><small>ECOS32V003 · DMA CONTROLLER · 80 MHz</small><h1>35 种综合策略对比</h1><p id="summary"></p><p>先排除建立或保持时间违例，再检查电气规则。图上越靠左面积越小，越靠上建立裕量越大。</p>
<section><label>查看 <select id="family"><option value="">全部策略</option><option>DELAY</option><option>AREA</option><option>BALANCE</option></select></label><label><input type="checkbox" id="pass"> 仅显示时序通过</label><label>排序 <select id="rank"><option value="tdrc">电气违例少</option><option value="setup_wns">建立裕量大</option><option value="area_um2">面积小</option><option value="total_uw">估算功耗低</option></select></label>
<div class="scroll"><svg id="plot" viewBox="0 0 900 335" role="img" aria-label="面积与建立裕量散点图"></svg></div>
<p><span class="good">● 时序通过</span>　<span class="bad">● 时序违例</span>　点击数据点或表格行查看关键路径。</p><p id="detail"></p></section>
<section><div class="scroll"><table><thead><tr><th>策略</th><th>面积 µm²</th><th>建立 ns</th><th>保持 ns</th><th>电气违例</th><th>电容</th><th>扇出</th><th>转换</th><th>功耗 µW</th></tr></thead><tbody id="rows"></tbody></table></div></section>
<footer>ECC v0.2.0-alpha.1 · syn_sta · ICS55 9T · SS 1.08 V 125°C · 综合后估计。未加载布线寄生或实测活动文件。保持数据仅对应本次场景，快角和布线后需另验。</footer></main>
<script>
const all=DATA, $=id=>document.getElementById(id), ns='http://www.w3.org/2000/svg';
$('summary').textContent=`${all.filter(r=>r.passed).length} 组通过本场景时序检查，其中 ${all.filter(r=>r.passed&&!r.tdrc).length} 组同时清零电气违例。`;
function draw(){
const data=all.filter(r=>r.strategy.startsWith($('family').value)&&(!$('pass').checked||r.passed)), key=$('rank').value;
data.sort((a,b)=>(key==='setup_wns'?-1:1)*(a[key]-b[key]));
const svg=$('plot');svg.replaceChildren();$('rows').replaceChildren();$('detail').textContent='';
function node(type,attrs,text,parent=svg){const e=document.createElementNS(ns,type);for(const [k,v] of Object.entries(attrs))e.setAttribute(k,v);if(text!==undefined)e.textContent=text;parent.append(e);return e}
if(!data.length){node('text',{x:40,y:65},'没有符合条件的策略');return}
const minX=Math.floor(Math.min(...data.map(r=>r.area_um2))/1000)*1000,maxX=Math.ceil(Math.max(...data.map(r=>r.area_um2))/1000)*1000;
const minY=Math.floor(Math.min(0,...data.map(r=>r.setup_wns))),maxY=Math.ceil(Math.max(0.1,...data.map(r=>r.setup_wns)));
const x=a=>88+748*(a-minX)/Math.max(maxX-minX,1),y=w=>273-235*(w-minY)/(maxY-minY);
node('text',{x:12,y:18},'建立裕量 (ns)');node('text',{x:735,y:327},'面积 (µm²)');
for(let i=0;i<=4;i++){const a=minX+(maxX-minX)*i/4,w=minY+(maxY-minY)*i/4;node('line',{x1:88,y1:y(w),x2:836,y2:y(w),stroke:'#ddd'});node('text',{x:72,y:y(w)+5,'text-anchor':'end'},w.toFixed(2));node('text',{x:x(a),y:300,'text-anchor':'middle'},a.toFixed(0))}
node('line',{x1:88,x2:836,y1:y(0),y2:y(0),stroke:'#885429','stroke-dasharray':'5 4'});
for(const r of data){const c=node('circle',{cx:x(r.area_um2),cy:y(r.setup_wns),r:6,fill:r.passed?'#007962':'#bd4336',opacity:.8});node('title',{},`${r.strategy} · ${r.setup_wns} ns`,c);
const tr=$('rows').insertRow();tr.tabIndex=0;for(const v of [r.strategy,r.area_um2.toFixed(2),r.setup_wns.toFixed(3),r.hold_wns.toFixed(3),r.tdrc,r.cap,r.fanout,r.tran,r.total_uw.toFixed(2)]) tr.insertCell().textContent=v;
tr.cells[2].className=r.passed?'good':'bad';function select(){document.querySelectorAll('tr.selected').forEach(t=>t.classList.remove('selected'));tr.classList.add('selected');svg.querySelectorAll('circle').forEach(o=>o.setAttribute('r',6));c.setAttribute('r',10);$('detail').textContent=`${r.strategy} · 最差建立路径 ${r.start} → ${r.end} · ${r.setup_nvp} 条建立违例，${r.hold_nvp} 条保持违例`}
c.onclick=tr.onclick=tr.onfocus=select;if(r===data[0])select();}}
for(const e of document.querySelectorAll('input,select'))e.onchange=draw;draw();
</script></html>'''
source.with_suffix('.html').write_text(page.replace('DATA', json.dumps(rows,allow_nan=False).replace('<','\\u003c')))
