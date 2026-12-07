// table.js <control.log> <treatment.log>: win-rate table per difficulty from RUN lines
const fs = require('fs');
const NAMES = {voidsworn:'Sunward Crusade',hegemony:'Meridian Directorate',corsair:'Ashfall Hullbreakers',chorus:'the Chorus',ithar:'the Glasswrights',deathless:'Eclipse'};
const ORDER = Object.keys(NAMES);
const REF = {veteran:40.8, standard:70.8};
function load(p){const m={};for(const l of fs.readFileSync(p,'utf8').split('\n')){if(!l.startsWith('RUN '))continue;const r=JSON.parse(l.slice(4));const k=r.difficulty+'|'+r.faction;m[k]=m[k]||{n:0,w:0};m[k].n++;if(r.terminal_reason==='won')m[k].w++;}return m;}
const c=load(process.argv[2]), t=load(process.argv[3]);
const f1=x=>x.toFixed(1);
for(const d of ['veteran','standard']){
  const rows=ORDER.filter(f=>c[d+'|'+f]&&t[d+'|'+f]).map(f=>{const a=c[d+'|'+f],b=t[d+'|'+f];return{f,n:a.n,nt:b.n,cp:100*a.w/a.n,tp:100*b.w/b.n,cw:a.w,tw:b.w};});
  if(!rows.length)continue;
  const cm=rows.reduce((s,r)=>s+r.cp,0)/rows.length, tm=rows.reduce((s,r)=>s+r.tp,0)/rows.length;
  console.log(`\n### ${d[0].toUpperCase()+d.slice(1)}\n`);
  console.log('| Faction | Runs | Control wins | Control % | Treatment wins | Treatment % | Delta (pts) | Treatment gap from mean (pts) | Flag |');
  console.log('|---|---|---|---|---|---|---|---|---|');
  for(const r of rows){const gap=r.tp-tm;console.log(`| ${NAMES[r.f]} (${r.f}) | ${r.n}/${r.nt} | ${r.cw} | ${f1(r.cp)}% | ${r.tw} | ${f1(r.tp)}% | ${r.tp-r.cp>=0?'+':''}${f1(r.tp-r.cp)} | ${gap>=0?'+':''}${f1(gap)} | ${Math.abs(gap)>3?'**outside 3-pt band**':'ok'} |`);}
  console.log(`| **Six-faction mean** | | | ${f1(cm)}% | | ${f1(tm)}% | ${tm-cm>=0?'+':''}${f1(tm-cm)} | | ${Math.abs(tm-REF[d])>3?'**mean outside 3 pts of '+REF[d]+'%**':'mean within 3 pts of '+REF[d]+'%'} |`);
  const cgaps=rows.map(r=>`${r.f} ${(r.cp-cm>=0?'+':'')+f1(r.cp-cm)}`).join(', ');
  console.log(`\nControl gaps from its own mean: ${cgaps}.`);
}
