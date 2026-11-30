'use strict';
// Issue 2405: the active-asset ledger. Runs tools/recipe/asset_ledger.py --selftest (a fixture repo and PC listing: every
// table resolves to one row per primary, variant, craft, hi model, fallback and prop; PC hashes, cache hashes, glb map roles
// and byte-read formats; a renamed JPEG and an embedded JPEG flagged; PC columns "unknown" without a listing), then builds
// the ledger from this repo alone, which must print with its PC columns unknown. Also holds the PC inventory read only:
// tools/pc/asset_inventory.ps1 and .bat may not delete, move, rename or write into the build folder.
const fs = require('fs');
const path = require('path');
const { spawnSync } = require('child_process');

const ROOT = process.env.VS_ROOT || path.resolve(__dirname, '../../..');
const script = path.join(ROOT, 'tools', 'recipe', 'asset_ledger.py');
const candidates = process.env.PYTHON
  ? [[process.env.PYTHON, []]]
  : (process.platform === 'win32' ? [['python', []], ['py', ['-3']], ['python3', []]] : [['python3', []], ['python', []]]);

let bad = 0;
for (const f of ['asset_inventory.ps1', 'asset_inventory.bat']) {
  const text = fs.readFileSync(path.join(ROOT, 'tools', 'pc', f), 'utf8')
    .split('\n').filter(l => !/^\s*(#|rem\b)/i.test(l)).join('\n');
  const hit = text.match(/\b(Remove-Item|Move-Item|Rename-Item|Set-Content|Out-File|Clear-Content|del|erase|rmdir|rd|move|ren|robocopy|ri|mi)\b(?![-\w])/i);
  if (hit) { bad++; console.log(`FAIL tools/pc/${f} is meant to be read only but uses ${hit[1]}`); }
  // .NET calls get past the cmdlet list (review of PR 2406): no file or folder delete, move, copy or replace
  const net = text.match(/(::(Delete|Move|Copy|Replace)\b|\.(Delete|MoveTo|CopyTo)\s*\(|\bCopy-Item\b|\bxcopy\b)/i);
  if (net) { bad++; console.log(`FAIL tools/pc/${f} is meant to be read only but uses ${net[1]}`); }
}
if (!bad) console.log('ok    the PC inventory bat and script delete, move and overwrite nothing');

function run(py, pre, args) {
  return spawnSync(py, [...pre, script, ...args], { cwd: ROOT, encoding: 'utf8', windowsHide: true });
}
for (const [py, pre] of candidates) {
  const self = run(py, pre, ['--selftest']);
  if (self.error && self.error.code === 'ENOENT') continue;
  if (self.status !== 0 && !/^(PASS|FAIL)\b/m.test(self.stdout || '')) continue;  // a Windows Store alias
  process.stdout.write((self.stdout || '') + (self.stderr || ''));
  const led = run(py, pre, []);
  const out = (led.stdout || '') + (led.stderr || '');
  const ok = led.status === 0 && /PC inventory: none given/.test(out) && /^LEDGER \d+ rows/m.test(out);
  process.stdout.write(out.split('\n').filter(l => /^(LEDGER|LOSSY|NOTE|FAIL)\b/.test(l) || /Error/.test(l)).join('\n') + '\n');
  if (!ok) { bad++; console.log('FAIL the ledger did not build from the repo alone'); }
  bad += self.status !== 0;
  console.log(bad ? 'FAIL active-asset ledger' : 'PASS active-asset ledger: selftest green, repo-only ledger printed');
  process.exit(bad ? 1 : 0);
}
console.log('FAIL no Python 3 found for tools/recipe/asset_ledger.py');
process.exit(1);
