#!/usr/bin/env python3
"""Issue 3115: build the sting listening page (today's sting beside each new take, pick chips, Copy my picks).

Usage: python3 sting_page.py <sting_master out folder> <page folder> [relay note]
Reads <out>/page/*.mp3 and <out>/report.json from sting_master.py; copies the takes to <page>/audio/ and renders today's
stings from godot/music/tracks/ as today_<id>.mp3. Publish <page> as one artifact (index.html plus audio/).
"""
import json, os, shutil, subprocess, sys

HERE = os.path.dirname(os.path.abspath(__file__))
TRACKS = os.path.normpath(os.path.join(HERE, "..", "..", "..", "..", "godot", "music", "tracks"))
SLOTS = [
    {"k": "victory", "id": "sting_victory_3115", "name": "Victory", "today": ["sting_victory", "sting_fanfare"],
     "sub": "after a normal battle win; the game plays one of the picked takes at random, so you can pick two", "multi": 2},
    {"k": "boss", "id": "sting_champion_3115", "name": "Boss victory", "today": ["sting_champion"],
     "sub": "after beating a sector flagship or the finale", "multi": 1},
    {"k": "defeat", "id": "sting_lose_3115", "name": "Defeat", "today": ["sting_lose"],
     "sub": "when the fleet is lost", "multi": 1},
]
STYLE = r"""<title>Victory and Defeat Sting Picks</title>
<meta name="claude:viewport-fit-sides" content="cover">
<link rel="stylesheet" href="https://fonts.googleapis.com/css2?family=Cormorant+SC:wght@600&family=IBM+Plex+Sans:wght@400;500;600&family=IBM+Plex+Mono:wght@400&display=swap">
<style>
/* Layout: one column of slots; each slot holds today's track and two takes side by side, with pick chips. */
:root{--bg:#f3f0ea;--panel:#fbfaf7;--fg:#1d1b19;--muted:#6b6660;--line:#ddd6cc;--accent:#b4531f;--pick:#2f6b45;
--display:"Cormorant SC",Georgia,serif;--body:"IBM Plex Sans",system-ui,sans-serif;--mono:"IBM Plex Mono",ui-monospace,monospace}
@media (prefers-color-scheme:dark){:root:not([data-theme="light"]){--bg:#15120f;--panel:#1e1a16;--fg:#ece6dd;--muted:#a39a8e;--line:#3a332c;--accent:#e58a4e;--pick:#6fbf8c;color-scheme:dark}}
:root[data-theme="dark"]{--bg:#15120f;--panel:#1e1a16;--fg:#ece6dd;--muted:#a39a8e;--line:#3a332c;--accent:#e58a4e;--pick:#6fbf8c;color-scheme:dark}
body{background:var(--bg);color:var(--fg);font-family:var(--body);font-size:15px;line-height:1.5}
.wrap{max-width:980px;margin:0 auto;padding-block:28px 60px;padding-left:max(16px,env(safe-area-inset-left,0px));padding-right:max(16px,env(safe-area-inset-right,0px));display:flex;flex-direction:column;gap:28px}
h1{font-family:var(--display);font-size:2.2rem;margin:0;letter-spacing:.02em;text-wrap:balance}
h2{font-family:var(--display);font-size:1.5rem;margin:0;letter-spacing:.02em}
.lead{max-width:65ch;color:var(--muted);margin:6px 0 0}
.lead b{color:var(--fg)}
section{border-top:1px solid var(--line);padding-top:18px;display:flex;flex-direction:column;gap:12px}
.head{display:flex;flex-wrap:wrap;align-items:baseline;gap:8px 14px}
.sub{color:var(--muted);font-size:.9rem}
.row{display:grid;grid-template-columns:repeat(auto-fit,minmax(260px,1fr));gap:12px}
.card{background:var(--panel);border:1px solid var(--line);border-radius:6px;padding:12px;display:flex;flex-direction:column;gap:8px;min-width:0}
.card.today{border-style:dashed}
.code{font-family:var(--mono);font-size:.75rem;color:var(--muted);word-break:break-all}
.lbl{font-weight:600}
.tag{font-size:.72rem;text-transform:uppercase;letter-spacing:.08em;color:var(--accent);font-weight:600}
audio{width:100%;height:36px}
.note{font-size:.85rem;color:var(--muted);margin:0}
.chips{display:flex;flex-wrap:wrap;gap:8px}
.chips button{font:inherit;font-size:.9rem;padding:6px 12px;border-radius:999px;border:1px solid var(--line);background:var(--panel);color:var(--fg);cursor:pointer}
.chips button[aria-pressed="true"]{background:var(--pick);border-color:var(--pick);color:var(--bg)}
.chips button:focus-visible,.copy:focus-visible{outline:2px solid var(--accent);outline-offset:2px}
.bar{position:sticky;bottom:0;background:var(--bg);border-top:1px solid var(--line);padding-block:12px calc(12px + env(safe-area-inset-bottom,0px));display:flex;flex-wrap:wrap;gap:10px;align-items:center}
.copy{font:inherit;font-weight:600;padding:8px 16px;border-radius:6px;border:0;background:var(--accent);color:var(--bg);cursor:pointer}
#out{font-family:var(--mono);font-size:.78rem;flex:1;min-width:0;word-break:break-word;color:var(--muted)}
</style>"""


def mp3(src, dst):
    subprocess.run(["ffmpeg", "-v", "error", "-y", "-i", src, "-c:a", "libmp3lame", "-b:a", "192k", dst], check=True)


def main(a):
    if len(a) < 2:
        print(__doc__)
        return 2
    out, page = a[0], a[1]
    note = a[2] if len(a) > 2 else ""
    rep = json.load(open(os.path.join(out, "report.json")))
    os.makedirs(os.path.join(page, "audio"), exist_ok=True)
    slots = []
    for s in SLOTS:
        takes = sorted(n for n in rep if n.startswith(s["id"] + "_t"))
        for n in takes:
            shutil.copy(os.path.join(out, "page", n + ".mp3"), os.path.join(page, "audio", n + ".mp3"))
        for t in s["today"]:
            mp3(os.path.join(TRACKS, t + ".ogg"), os.path.join(page, "audio", "today_" + t + ".mp3"))
        slots.append(dict(s, takes=[dict(id=n, n=int(n.rsplit("_t", 1)[1]), sec=rep[n]["sec"]) for n in takes]))
    html = STYLE + """
<div class="wrap">
<header>
<h1>Victory and Defeat Stings</h1>
<p class="lead">New <b>victory, boss victory and defeat</b> music, made in the same orchestral style as the new battle music. The dashed cards are the old fanfares playing today. Tap a pick for each row (up to two for Victory), then Copy my picks and paste it in the chat.</p>
<p class="note">Stage: trimmed and levelled takes (lead silence cut, ends on the final chord's natural ring), not yet in game. Issue 3115. """ + note + """</p>
</header>
<div id="slots"></div>
<div class="bar"><button class="copy" id="copy">Copy my picks</button><span id="out">No picks yet.</span></div>
</div>
<script>
const SLOTS=""" + json.dumps(slots) + """;
const picks={};
const root=document.getElementById("slots");
const card=(id,lab,tag,cls)=>`<div class="card ${cls}"><span class="tag">${tag}</span><span class="lbl">${lab}</span><audio controls preload="none" src="audio/${id}.mp3"></audio><span class="code">${id}</span></div>`;
for(const s of SLOTS){
 const sec=document.createElement("section");
 // chips carry the real take id (never a position), so a missing take can't shift labels or picks (Artoo, PR 3117)
 const opts=s.takes.map(t=>[t.id,"Take "+t.n]).concat([["Redo all","Redo all"],["Keep today","Keep today"]]);
 sec.innerHTML=`<div class="head"><h2>${s.name}</h2><span class="sub">${s.sub}</span></div>
 <div class="row">${s.today.map(t=>card("today_"+t,"Today","old fanfare","today")).join("")}${s.takes.map(t=>card(t.id,"Take "+t.n+" ("+t.sec.toFixed(1)+" s)","new","")).join("")}</div>
 <div class="chips" role="group" aria-label="${s.name} pick">${opts.map(([v,l])=>`<button type="button" data-k="${s.k}" data-v="${v}" aria-pressed="false">${l}</button>`).join("")}</div>`;
 root.appendChild(sec);
}
function render(){
 document.querySelectorAll(".chips button").forEach(b=>b.setAttribute("aria-pressed",(picks[b.dataset.k]||[]).includes(b.dataset.v)));
 const txt=SLOTS.filter(s=>(picks[s.k]||[]).length).map(s=>`${s.name}: ${picks[s.k].join(" + ")}`).join("; ");
 document.getElementById("out").textContent=txt?"Sting picks: "+txt:"No picks yet.";
 try{localStorage.setItem("picks3115_ids",JSON.stringify(picks))}catch(e){}
}
try{Object.assign(picks,JSON.parse(localStorage.getItem("picks3115_ids")||"{}"))}catch(e){}
root.addEventListener("click",e=>{const b=e.target.closest(".chips button");if(!b)return;
 const s=SLOTS.find(x=>x.k===b.dataset.k);let p=picks[s.k]||[];const v=b.dataset.v;const take=v.startsWith("sting_");
 if(p.includes(v))p=p.filter(x=>x!==v);
 else if(!take||s.multi<2)p=[v];
 else{p=p.filter(x=>x.startsWith("sting_"));p.push(v);if(p.length>s.multi)p=p.slice(-s.multi)}
 picks[s.k]=p;render()});
document.addEventListener("play",e=>{document.querySelectorAll("audio").forEach(a=>{if(a!==e.target)a.pause()})},true);
document.getElementById("copy").addEventListener("click",()=>{const o=document.getElementById("out");const txt=o.textContent;
 navigator.clipboard.writeText(txt).then(()=>{o.textContent=txt+"  (copied)";setTimeout(render,1500)}).catch(()=>{const r=document.createRange();r.selectNodeContents(o);const s=getSelection();s.removeAllRanges();s.addRange(r)})});
render();
</script>
"""
    with open(os.path.join(page, "index.html"), "w") as f:
        f.write(html)
    print("page:", os.path.join(page, "index.html"), sum(len(s["takes"]) for s in slots), "takes")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
