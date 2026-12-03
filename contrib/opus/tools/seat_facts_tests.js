'use strict';
// Seat facts lint. A normal *_tests.js row for contrib/opus/tools/run_all_checks.js.
// Reads repo text only. It FAILs when a document a seat reads says something about the seats that the
// tooling or the newer ruling contradicts:
//   A. the Codex build model named in a doc differs from the one pin (CODEX_MODEL in tools/pc/codex_issue.bat);
//   B. a Codex lane count, or the code-only lane range, differs from the lanes codex_issue.bat knows;
//   C. LOOP.md or a LATEST file does not follow the Board log format;
//   D. a line in LOOP.md "The seats" holds a seat OFF or paused past a date, or a ruling or RULEBOOK expiry has passed;
//   E. a FINDINGS row from R281 on says it overrides, replaces or supersedes R<n>, and R<n>'s status cell does
//      not say SUPERSEDED (RULEBOOK 0.10). From R537 on, this also covers narrowing and qualified replacements;
//   F. a branch prefix that auto_pr.yml opens PRs for is missing from RULEBOOK 2.4, or a seat label named in
//      AGENTS.md is missing from the job template's Owner line.
// A, B and the LOOP date check skip double-quoted text (Ryan's words are history, not a claim).
// A and B do not scan LATEST files. Usage: node seat_facts_tests.js   (VS_ROOT=<repo> and VS_TODAY=YYYY-MM-DD optional)
const fs = require('fs');
const os = require('os');
const path = require('path');

const { LOOP, readRulings, readLatest, readLoopTemplate, renderLoop } = require('./board_logs');
const OVERRIDE_FROM = 281;
const EXPANDED_OVERRIDE_FROM = 537; // Do not reinterpret old rulings under the new check (issue 2789).
const MONTHS = { jan: 0, feb: 1, mar: 2, apr: 3, may: 4, jun: 5, jul: 6, aug: 7, sep: 8, oct: 9, nov: 10, dec: 11 };
const WORDS = { one: 1, two: 2, three: 3, four: 4, five: 5, six: 6, seven: 7, eight: 8, nine: 9, ten: 10, eleven: 11, twelve: 12 };

const readIf = (root, rel) => { const f = path.join(root, rel); return fs.existsSync(f) ? fs.readFileSync(f, 'utf8') : null; };
const listMd = (root, dir) => { const d = path.join(root, dir); return fs.existsSync(d) ? fs.readdirSync(d).filter(n => /\.md$/i.test(n)).sort().map(n => dir + '/' + n) : []; };
// Blank out quoted text but keep line breaks, so line numbers stay true.
const unquote = text => text.replace(/"[^"]*"/g, m => m.replace(/[^\n]/g, ' '));

function scannedDocs(root) {
  const files = ['AGENTS.md', 'CLAUDE.md', 'HANDOFF.md', 'GLOSSARY.md', 'docs/RULEBOOK.md', LOOP,
    ...listMd(root, '.claude/rules'), ...listMd(root, 'docs/playbooks')];
  const skills = path.join(root, '.agents/skills');
  if (fs.existsSync(skills)) for (const s of fs.readdirSync(skills).sort()) {
    if (fs.existsSync(path.join(skills, s, 'SKILL.md'))) files.push('.agents/skills/' + s + '/SKILL.md');
  }
  return files.filter(f => readIf(root, f) !== null);
}

function toolingFacts(root) {
  const bat = readIf(root, 'tools/pc/codex_issue.bat') || '';
  const pin = /set "CODEX_MODEL=gpt-(\d+\.\d+)-([a-z]+)"/i.exec(bat);
  const lanes = [...bat.matchAll(/if \/i "%LANEDIR%"=="build_\w+" set "BOARD=/gi)].length;
  const codeOnly = [...bat.matchAll(/set "PC_GPU_LANE=([A-Z])"/g)].map(m => m[1]).sort();
  return { model: pin ? pin[1] : null, family: pin ? pin[2].toLowerCase() : null, lanes, codeOnly };
}

function checkModelsAndLanes(root, facts) {
  const fails = [];
  const range = facts.codeOnly.length ? facts.codeOnly[0] + '-' + facts.codeOnly[facts.codeOnly.length - 1] : '';
  for (const file of scannedDocs(root)) {
    const lines = unquote(readIf(root, file)).split(/\r?\n/);
    lines.forEach((line, i) => {
      const at = file + ':' + (i + 1);
      if (facts.model && /codex/i.test(line)) {
        for (const m of line.matchAll(/\b(?:GPT[ -]?)?(\d+\.\d+)[ -]Sol\b|\bgpt-(\d+\.\d+)-sol\b|\bSol (\d+\.\d+)\b/gi)) {
          const v = m[1] || m[2] || m[3];
          if (v !== facts.model) fails.push('A ' + at + ' names Codex model "' + m[0] + '" but tools/pc/codex_issue.bat pins gpt-' + facts.model + '-' + facts.family);
        }
      }
      if (facts.lanes) {
        for (const m of line.matchAll(/\b(up to )?(one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve|\d+)( local| Codex| code-only| code)? lanes\b/gi)) {
          const before = line.slice(Math.max(0, m.index - 12), m.index).toLowerCase();
          if (/\b(was|with|had|from|then)\s*$/.test(before)) continue; // history or a measurement, not a claim
          const n = WORDS[m[2].toLowerCase()] || Number(m[2]);
          if (/code/i.test(m[3] || '')) continue; // a count of code-only lanes is checked by range below
          if (n !== facts.lanes) fails.push('B ' + at + ' says "' + m[0] + '" but tools/pc/codex_issue.bat knows ' + facts.lanes + ' Codex lanes');
        }
        for (const m of line.matchAll(/\b(?:lanes? )?([A-Z])(?:,? (to|and) ([A-Z]))? (?:are |stay |is )?code[ -]only\b/g)) {
          if (!m[2] && !/lanes? [A-Z] (?:are |stay |is )?code/.test(m[0])) continue;
          const got = m[1] + '-' + (m[3] || m[1]);
          if (range && got !== range) fails.push('B ' + at + ' says code-only lanes "' + m[0] + '" but codex_issue.bat makes lanes ' + range.replace('-', ' to ') + ' code only');
        }
      }
    });
  }
  return fails;
}

function loopSection(text, heading) {
  const start = text.search(new RegExp('^## ' + heading, 'm'));
  if (start < 0) return { body: '', offset: 0 };
  const rest = text.slice(start + 3);
  const next = rest.search(/^## /m);
  const body = text.slice(start, next < 0 ? text.length : start + 3 + next);
  return { body, offset: text.slice(0, start).split('\n').length - 1 };
}

function checkLoop(root, today) {
  const fails = [];
  let loop;
  try {
    loop = readLoopTemplate(root);
  } catch (error) { return ['C ' + error.message]; }
  try { readLatest(root); } catch (error) { fails.push('C ' + error.message); }
  const { body, offset } = loopSection(unquote(loop), 'The seats');
  body.split('\n').forEach((line, i) => {
    if (!/\b(OFF|off|paused|pause)\b/.test(line)) return;
    for (const m of line.matchAll(/\b(?:until|till|reset|refresh)\b[^.;]{0,60}?\b(?:about |around )?(Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Oct|Nov|Dec)[a-z]* (\d{1,2})\b/g)) {
      const when = new Date(Date.UTC(today.getUTCFullYear(), MONTHS[m[1].toLowerCase()], Number(m[2])));
      if (when < today) fails.push('D contrib/opus/LOOP.md:' + (offset + i + 1) + ' holds a seat "' + m[0].slice(0, 60) + '"; that date has passed: rewrite the seat line from the live state');
    }
  });
  return fails;
}

function checkExpiries(file, text, today) {
  const fails = [];
  const day = today.toISOString().slice(0, 10);
  text.split(/\r?\n/).forEach((line, i) => {
    for (const [, expiry] of line.matchAll(/\bExpires:[ \t]*(\d{4}-\d{2}-\d{2})(?![\w-])/gi)) {
      if (expiry < day && new Date(expiry + 'T00:00:00Z').toJSON()?.slice(0, 10) === expiry) {
        fails.push('D ' + file + ':' + (i + 1) + ' expiry ' + expiry + ' has passed; remove or replace the expired rule');
      }
    }
  });
  return fails;
}

const DIRECT_OVERRIDE = /\b(?:overrides|replaces|supersedes)\s+((?:R\d+[^|.;]{0,40}?(?:,\s*|\s+and\s+)?)+)/gi;
// Examples: "narrows R465", "replaces the R463 split", "replaces the per-faction exception of R487".
const RULING_LIST = String.raw`R\d+\b(?:(?:\s*,\s*(?:and\s+)?|\s+and\s+)R\d+\b)*`;
const EXPANDED_OVERRIDE = new RegExp(String.raw`\b(?:overrides\s+|supersedes\s+|(?:narrows|replaces)\s+(?:the\s+)?(?:(?:[\w'-]+\s+){1,8}(?:of|in|from|by)\s+)?)(${RULING_LIST})`, 'gi');

function checkRulings(root, today) {
  const fails = [];
  let rulings;
  try { rulings = readRulings(root); } catch (error) { return ['E ' + error.message]; }
  const rows = new Map(rulings.map(row => [row.number, row]));
  for (const [id, row] of rows) {
    fails.push(...checkExpiries(row.file, row.line, today));
    if (id < OVERRIDE_FROM) continue;
    const overrides = id < EXPANDED_OVERRIDE_FROM ? DIRECT_OVERRIDE : EXPANDED_OVERRIDE;
    for (const m of row.line.matchAll(overrides)) {
      for (const r of m[1].matchAll(/R(\d+)/g)) {
        const target = rows.get(Number(r[1]));
        if (target && !/\bSUPERSEDED\b/i.test(target.status)) { // a partial override may say SUPERSEDED mid-cell
          fails.push('E ' + target.file + ':1 R' + r[1] + ' is overridden by R' + id + ' but its status cell does not say SUPERSEDED ("' + target.status.slice(0, 50) + '")');
        }
      }
    }
  }
  return fails;
}

function checkBoardShapes(root) {
  const fails = [];
  const autoPr = readIf(root, '.github/workflows/auto_pr.yml') || '';
  const branchBlock = (/branches:\s*\n((?:\s+-[^\n]*\n|\s+#[^\n]*\n)+)/.exec(autoPr) || [, ''])[1];
  const prefixes = [...new Set([...branchBlock.matchAll(/^\s+- '([a-z]+)\//gm)].map(m => m[1]))];
  const rulebook = readIf(root, 'docs/RULEBOOK.md') || '';
  const s24 = (/^2\.4 [\s\S]*?(?=^2\.5 )/m.exec(rulebook) || [''])[0];
  for (const p of prefixes) if (s24 && !s24.includes('`' + p + '/')) fails.push('F docs/RULEBOOK.md 2.4 does not list the ' + p + '/ branch shape that auto_pr.yml opens pull requests for');
  const agents = readIf(root, 'AGENTS.md') || '';
  const labelLine = (/The label says who has it:[^\n]*\n[^\n]*/.exec(agents) || [''])[0];
  const labels = [...labelLine.matchAll(/`([a-z]+)`/g)].map(m => m[1]).filter(l => !['ryan', 'blocked', 'running'].includes(l));
  const template = readIf(root, '.github/ISSUE_TEMPLATE/job.md') || '';
  const owner = (/^Owner:([^\n]*)/m.exec(template) || [, ''])[1];
  for (const l of labels) if (owner && !new RegExp('\\b' + l + '\\b').test(owner)) fails.push('F .github/ISSUE_TEMPLATE/job.md Owner line "' + owner.trim() + '" has no ' + l + ' (AGENTS.md names that label)');
  return fails;
}

function lint(root, today) {
  const facts = toolingFacts(root);
  const rulebook = 'docs/RULEBOOK.md';
  return [...checkModelsAndLanes(root, facts), ...checkLoop(root, today),
    ...checkExpiries(rulebook, readIf(root, rulebook) || '', today), ...checkRulings(root, today), ...checkBoardShapes(root)];
}

// ---------- self-test on planted fixtures ----------
function plant(files) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'seatfacts-'));
  for (const [rel, text] of Object.entries(files)) { fs.mkdirSync(path.dirname(path.join(dir, rel)), { recursive: true }); fs.writeFileSync(path.join(dir, rel), text); }
  return dir;
}
const BAT = 'if not defined CODEX_MODEL set "CODEX_MODEL=gpt-6.2-sol"\n'
  + [...'bcdefghijklm'].map((x, k) => 'if /i "%LANEDIR%"=="build_' + x + '" set "BOARD=board' + (k ? '_' + 'bcdefghijkl'[k - 1] : '') + '"').join('\n')
  + '\n' + [...'CDEFGHIJKL'].map(x => 'if /i "%BOARD%"=="board_' + x.toLowerCase() + '" set "PC_GPU_LANE=' + x + '"').join('\n') + '\n';
const AUTO = "on:\n  push:\n    branches:\n      - 'codex/issue-*'\n      - 'neon/issue-*'\n      - '!neon/issue-*-partial'\njobs: {}\n";
function fixture(bad, opts = {}) {
  const count = opts.count != null ? opts.count : (bad ? 30 : 10);
  const prefix = opts.unbulleted ? '' : '- ';
  const latest = Object.fromEntries(Array.from({ length: count }, (_, k) => [
    'contrib/opus/loop/2026-11-25T00' + String(k).padStart(2, '0') + 'Z.md',
    prefix + 'LATEST Nov 25 (Board): merged ' + k + '\n',
  ]));
  // A history line that would fire A (wrong Codex model) and B (wrong lane count) if it were treated as a claim.
  if (opts.historyClaim) latest['contrib/opus/loop/2026-11-24T2300Z.md'] = prefix + 'LATEST Nov 24 23:00 UTC (Board): Codex runs GPT 6.1 Sol in four lanes.\n';
  if (bad) latest['contrib/opus/loop/2026-11-31T1200Z.md'] = 'LATEST (invalid date)\n';
  return plant({
    ...latest,
    'tools/pc/codex_issue.bat': BAT,
    '.github/workflows/auto_pr.yml': AUTO,
    '.github/ISSUE_TEMPLATE/job.md': bad ? 'Owner: codex | muse\n' : 'Owner: codex | muse | neon\n',
    'AGENTS.md': 'The label says who has it: `codex`, `muse`,\n  `ryan`, plus `neon` and `blocked`.\nCodex runs in up to twelve lanes, C to L code only.\n',
    'docs/RULEBOOK.md': '2.4 **Board.** Agents deliver on `codex/`' + (bad ? '' : ', `neon/`') + ' branches.\n2.5 next\n'
      + (bad ? '2.7 Codex runs GPT 6.1 Sol today. One Codex job per lane (nine lanes).\n' : '2.7 Codex runs GPT 6.2 Sol. Ryan: "we usually use Sol 6.1". Was four lanes.\n')
      + 'A temporary rule. Expires: ' + (bad ? '2026-11-24' : '2026-11-25') + '\n',
    'GLOSSARY.md': bad ? '- **Lane**: a queue (lane C and D are code only).\n' : '- **Lane**: a queue (lanes C to L are code only).\n',
    'contrib/opus/LOOP.md': '## The seats\n' + (bad ? '- **API arms: OFF** until the monthly refresh, about Nov 21.\n' : '- **API arms: on** (R446).\n')
      + '## Current state\n<!-- latest -->\n',
    'contrib/opus/findings/R300.md': '| R300 | old seat rule | ' + (bad ? 'STANDING' : 'SUPERSEDED by R449') + ' |\n',
    'contrib/opus/findings/R301.md': '| R301 | old process rule | ' + (bad ? 'STANDING' : 'Scope SUPERSEDED by R537') + ' |\n',
    'contrib/opus/findings/R302.md': '| R302 | old process rule | ' + (bad ? 'STANDING' : 'SUPERSEDED by R538') + ' |\n',
    'contrib/opus/findings/R303.md': '| R303 | unrelated rule | STANDING |\n',
    'contrib/opus/findings/R449.md': '| R449 | new seat rule. Overrides R300. | Landed in docs/RULEBOOK.md |\n',
    'contrib/opus/findings/R536.md': '| R536 | Narrows R303 under the old check. | Landed in docs/RULEBOOK.md |\n',
    'contrib/opus/findings/R537.md': '| R537 | Narrows R301. Expires: ' + (bad ? '2026-11-24' : '2026-11-26') + ' | Landed in docs/RULEBOOK.md |\n',
    'contrib/opus/findings/R538.md': '| R538 | Replaces the handoff step of R302. Replaces an old example (see R303). | Landed in docs/RULEBOOK.md |\n',
  });
}

if (require.main === module) {
  const today = process.env.VS_TODAY ? new Date(process.env.VS_TODAY + 'T00:00:00Z') : new Date();
  const fixtureDay = new Date('2026-11-25T00:00:00Z');
  const bad = lint(fixture(true), fixtureDay), good = lint(fixture(false), fixtureDay);
  let ok = true;
  for (const check of ['A', 'B', 'C', 'D', 'E', 'F']) {
    const fired = bad.some(f => f.startsWith(check + ' '));
    console.log((fired ? 'PASS' : 'FAIL') + ' fixture check ' + check + ' fires on a bad tree');
    ok = ok && fired;
  }
  for (const [label, expected] of [
    ['D reports a passed ruling expiry', /^D contrib\/opus\/findings\/R537\.md:1 expiry 2026-11-24/],
    ['D reports a passed RULEBOOK expiry', /^D docs\/RULEBOOK\.md:\d+ expiry 2026-11-24/],
    ['E catches a narrowing with an unmarked target', /^E contrib\/opus\/findings\/R301\.md:1 R301 is overridden by R537/],
    ['E catches a replacement with an unmarked target', /^E contrib\/opus\/findings\/R302\.md:1 R302 is overridden by R538/],
  ]) {
    const fired = bad.some(f => expected.test(f));
    console.log((fired ? 'PASS' : 'FAIL') + ' fixture check ' + label);
    ok = ok && fired;
  }
  console.log((good.length ? 'FAIL' : 'PASS') + ' fixture good tree stays quiet' + (good.length ? ': ' + good.join(' / ') : ''));
  ok = ok && !good.length;
  const fullView = renderLoop(fixture(false, { unbulleted: true, count: 30 }));
  const unbulletedQuiet = lint(fixture(false, { unbulleted: true, count: 10, historyClaim: true }), fixtureDay);
  const countedUnbulleted = [...fullView.matchAll(/^LATEST\b/gm)].length === 15
    && fullView.indexOf('merged 29') < fullView.indexOf('merged 28') && !fullView.includes('merged 14');
  console.log((countedUnbulleted ? 'PASS' : 'FAIL') + ' fixture LOOP view shows the newest 15 unbulleted LATEST lines');
  ok = ok && countedUnbulleted;
  const skippedUnbulleted = !unbulletedQuiet.some(f => /^[AB] /.test(f));
  console.log((skippedUnbulleted ? 'PASS' : 'FAIL') + ' fixture unbulleted LATEST lines are skipped by checks A and B'
    + (skippedUnbulleted ? '' : ': ' + unbulletedQuiet.join(' / ')));
  ok = ok && skippedUnbulleted;
  const root = process.env.VS_ROOT || path.resolve(__dirname, '../../..');
  const fails = lint(root, today);
  for (const f of fails) console.log('FAIL ' + f);
  if (!ok || fails.length) { console.log('FAIL: ' + fails.length + ' seat fact problem(s)' + (ok ? '' : ' (and the self-test failed)')); process.exit(1); }
  console.log('PASS: seat facts agree with the tooling and the newest rulings');
}
module.exports = { lint, toolingFacts };
