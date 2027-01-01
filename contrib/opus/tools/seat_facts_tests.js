'use strict';
// Seat facts lint. A normal *_tests.js row for contrib/opus/tools/run_all_checks.js.
// Reads repo text only. It FAILs when a document a seat reads says something about the seats that the
// tooling or the newer ruling contradicts:
//   A. the Codex build model named in a doc differs from the one pin (CODEX_MODEL in tools/pc/codex_issue.bat);
//   B. a Codex lane count or lane range differs from facts.json;
//   C. LOOP.md or a LATEST file does not follow the Board log format;
//   D. a line in LOOP.md "The seats" or HANDOFF.md section 0 holds a seat OFF or paused past a date, or a ruling or RULEBOOK expiry has passed;
//   E. a FINDINGS row from R281 on says it overrides, replaces or supersedes R<n>, and R<n>'s status cell does
//      not say SUPERSEDED (RULEBOOK 0.10). From R537 on, this also covers narrowing and qualified replacements;
//   F. a workflow stops delegating push routing, a branch prefix is missing from RULEBOOK 2.4, or a seat label
//      named in AGENTS.md is missing from the job template's Owner line;
//   G. a live document's policy claim disagrees with facts.json, or no live document makes a claim that G checks.
// A, B and the LOOP date check skip double-quoted text (Ryan's words are history, not a claim).
// A and B do not scan LATEST files. Usage: node seat_facts_tests.js   (VS_ROOT=<repo> and VS_TODAY=YYYY-MM-DD optional)
const fs = require('fs');
const os = require('os');
const path = require('path');

const { FINDINGS, LOOP, RULINGS, LATEST, readRulings, readLatest, readLoopTemplate, renderLoop } = require('./board_logs');
const OVERRIDE_FROM = 281;
const EXPANDED_OVERRIDE_FROM = 537; // Do not reinterpret old rulings under the new check (issue 2789).
const WORDS = { one: 1, two: 2, three: 3, four: 4, five: 5, six: 6, seven: 7, eight: 8, nine: 9, ten: 10, eleven: 11, twelve: 12 };
const FACTS = 'tools/pc/facts.json';
const RULEBOOK = 'docs/RULEBOOK.md';
const DOC_FILES = ['AGENTS.md', 'CLAUDE.md', 'HANDOFF.md', 'GLOSSARY.md', RULEBOOK, LOOP, 'tools/pc/work/README.md'];
const DOC_DIRS = ['.claude/rules', 'docs/playbooks', 'docs/plans', '.agents/skills'];
const TEMPLATE = '.github/ISSUE_TEMPLATE/job.md';
const WORKFLOWS = { autoPr: '.github/workflows/auto_pr.yml', checks: '.github/workflows/checks.yml' };
const inputGlobs = [...DOC_FILES, ...DOC_DIRS.map(dir => dir + '/'), '.claude/skills/', FACTS, TEMPLATE, ...Object.values(WORKFLOWS),
  FINDINGS, RULINGS + '/', LATEST + '/', 'contrib/opus/tools/board_logs.js',
  'tools/ci/date_near.js', 'tools/pc/codex_issue.bat', 'contrib/opus/tools/seat_facts_tests.js'];

const readIf = (root, rel) => { const f = path.join(root, rel); return fs.existsSync(f) ? fs.readFileSync(f, 'utf8') : null; };
function listMd(root, dir) {
  const full = path.join(root, dir);
  if (!fs.existsSync(full)) return [];
  return fs.readdirSync(full, { withFileTypes: true }).flatMap(entry => {
    const file = dir + '/' + entry.name;
    if (entry.isDirectory() && (dir === 'docs/plans' || dir.startsWith('docs/plans/') || dir === '.agents/skills')) return listMd(root, file);
    return entry.isFile() && /\.md$/i.test(file) ? [file] : [];
  }).sort();
}
// Blank out quoted text but keep line breaks, so line numbers stay true.
const unquote = text => text.replace(/"[^"]*"/g, m => m.replace(/[^\n]/g, ' '));

function scannedDocs(root) {
  return [...DOC_FILES, ...DOC_DIRS.flatMap(dir => listMd(root, dir))].filter(f => readIf(root, f) !== null);
}

// Only accept a single guarded assignment. An unconditional set would discard the caller's model.
function resolveCodexModel(bat, env) {
  const assignments = bat.split(/\r?\n/).filter(line => /\bset\s+"?CODEX_MODEL=/i.test(line));
  if (assignments.length !== 1) return null;
  const pin = /^if not defined CODEX_MODEL set "CODEX_MODEL=(gpt-\d+\.\d+-(?:astra|sol))"$/i.exec(assignments[0]);
  return pin && (env.CODEX_MODEL || pin[1].toLowerCase());
}

function toolingFacts(root) {
  const bat = readIf(root, 'tools/pc/codex_issue.bat') || '';
  const pin = resolveCodexModel(bat, {});
  const policy = JSON.parse(fs.readFileSync(path.join(root, FACTS), 'utf8'));
  return { model: pin, policy,
    lanes: policy.lanes.ids.length, codeOnly: [...policy.lanes.codeOnly] };
}

function checkModelsAndLanes(root, facts) {
  const fails = [];
  if (!facts.model || facts.model !== facts.policy.codexDefaultModel) {
    fails.push('A tools/pc/codex_issue.bat must default CODEX_MODEL to ' + facts.policy.codexDefaultModel + ' only when unset');
  }
  const range = facts.codeOnly.length ? facts.codeOnly[0] + '-' + facts.codeOnly[facts.codeOnly.length - 1] : '';
  for (const file of scannedDocs(root)) {
    const lines = unquote(readIf(root, file)).split(/\r?\n/);
    lines.forEach((line, i) => {
      const at = file + ':' + (i + 1);
      if (facts.model && /codex/i.test(line)) {
        for (const m of line.matchAll(/\b(?:GPT[ -]?)?(\d+\.\d+)[ -](Sol|Astra)\b|\b(Sol|Astra) (\d+\.\d+)\b/gi)) {
          const model = 'gpt-' + (m[1] || m[4]) + '-' + (m[2] || m[3]).toLowerCase();
          if (model !== facts.model) fails.push('A ' + at + ' names Codex model "' + m[0] + '" but tools/pc/codex_issue.bat pins ' + facts.model);
        }
      }
      if (facts.lanes) {
        for (const m of line.matchAll(/\b(up to )?(one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve|\d+)( local| Codex| code-only| code)? lanes\b/gi)) {
          const before = line.slice(Math.max(0, m.index - 12), m.index).toLowerCase();
          if (/\b(was|with|had|from|then)\s*$/.test(before)) continue; // history or a measurement, not a claim
          const n = WORDS[m[2].toLowerCase()] || Number(m[2]);
          const expected = /code/i.test(m[3] || '') ? facts.codeOnly.length : facts.lanes;
          if (n !== expected) fails.push('B ' + at + ' says "' + m[0] + '" but ' + FACTS + ' has ' + expected);
        }
        for (const m of line.matchAll(/\b(?:lanes? )?([A-Z])(?:,? (to|and) ([A-Z]))? (?:are |stay |is )?code[ -]only\b/g)) {
          if (!m[2] && !/lanes? [A-Z] (?:are |stay |is )?code/.test(m[0])) continue;
          const got = m[1] + '-' + (m[3] || m[1]);
          if (got !== range) fails.push('B ' + at + ' says code-only lanes "' + m[0] + '" but ' + FACTS + ' sets ' + (range || 'none'));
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

function checkSeatDates(file, body, offset, today) {
  // Loaded here because the CI planner reads this file's inputGlobs in places that have no other file.
  const { dateNear } = require('../../../tools/ci/date_near');
  const fails = [];
  body.split('\n').forEach((line, i) => {
    if (!/\b(OFF|off|paused|pause)\b/.test(line)) return;
    for (const m of line.matchAll(/\b(?:until|till|reset|refresh)\b[^.;]{0,60}?\b(?:about |around )?((?:Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Oct|Nov|Dec)[a-z]* \d{1,2}\b(?:,? 20\d\d\b)?)/g)) {
      const when = dateNear(m[1], today);
      const wrong = !when ? 'there is no such date' : when < today ? 'that date has passed' : '';
      if (wrong) fails.push('D ' + file + ':' + (offset + i + 1) + ' holds a seat "' + m[0].slice(0, 60) + '"; ' + wrong + ': rewrite the seat line from the live state');
    }
  });
  return fails;
}

function checkLoop(root, today) {
  const fails = [];
  let loop;
  try {
    loop = readLoopTemplate(root);
  } catch (error) { return ['C ' + error.message]; }
  try { readLatest(root); } catch (error) { fails.push('C ' + error.message); }
  const { body, offset } = loopSection(unquote(loop), 'The seats');
  fails.push(...checkSeatDates('contrib/opus/LOOP.md', body, offset, today));
  const handoff = readIf(root, 'HANDOFF.md');
  if (handoff !== null) {
    const s0 = loopSection(unquote(handoff), '0\\.');
    fails.push(...checkSeatDates('HANDOFF.md', s0.body, s0.offset, today));
  }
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

function checkBoardShapes(root, facts) {
  const fails = [];
  for (const file of Object.values(WORKFLOWS)) {
    const yaml = readIf(root, file) || '';
    // Issue 3050: checks.yml may also leave out claude/** (claude_pr_checks.yml starts it for a claude/ PR instead).
    if (!/^on:\r?\n  push:\r?\n(?:    #[^\r\n]*\r?\n)*    branches-ignore: \[main(?:, 'claude\/\*\*')?\][ \t]*(?:#[^\r\n]*)?\r?$/m.test(yaml)) {
      fails.push('F ' + file + ' must leave branch routing to tools/ci/plan.js via the static push envelope');
    }
  }
  const prefixes = [...new Set(facts.branches.checks.filter(glob => !glob.startsWith('!')).map(glob => glob.split('/')[0]))];
  const rulebook = readIf(root, RULEBOOK) || '';
  const s24 = (/^2\.4 [\s\S]*?(?=^2\.5 )/m.exec(rulebook) || [''])[0];
  for (const p of prefixes) if (s24 && !s24.includes('`' + p + '/')) fails.push('F docs/RULEBOOK.md 2.4 does not list the ' + p + '/ branch shape in ' + FACTS);
  const agents = readIf(root, 'AGENTS.md') || '';
  const labelLine = (/The label says who has it:[^\n]*\n[^\n]*/.exec(agents) || [''])[0];
  const labels = [...labelLine.matchAll(/`([a-z]+)`/g)].map(m => m[1]).filter(l => !['ryan', 'blocked', 'running'].includes(l));
  const template = readIf(root, TEMPLATE) || '';
  const owner = (/^Owner:([^\n]*)/m.exec(template) || [, ''])[1];
  for (const l of labels) if (owner && !new RegExp('\\b' + l + '\\b').test(owner)) fails.push('F .github/ISSUE_TEMPLATE/job.md Owner line "' + owner.trim() + '" has no ' + l + ' (AGENTS.md names that label)');
  return fails;
}

const number = word => WORDS[word.toLowerCase()] || Number(word);
function checkPolicy(root, facts) {
  const fails = [];
  const range = ids => ids[0] + '-' + ids.at(-1);
  const same = (at, key, actual, expected) => {
    if (String(actual).toLowerCase() !== String(expected).toLowerCase()) {
      fails.push('G ' + at + ' says ' + actual + ' for ' + key + ', but ' + FACTS + ' says ' + expected);
    }
  };
  // Refs #4083. Require both claims, including the strict "below" boundaries.
  // janitor_r505_tests --issue-3395 exercises the watcher at 41, 42, 249 and 250 GiB.
  const diskSection = (readIf(root, RULEBOOK) || '').split(/^3\.3 /m)[1]?.split(/^3\.(?:3a|4) /m)[0] || '';
  const watcher = /watcher starts cleanup below (\d+) GiB free and aims for (\d+) GiB free/.exec(diskSection);
  const cooldown = /cooldown drops from 60 to 10 minutes only below (\d+) GiB \(the (\d+) GiB job floor plus the (\d+) GiB warm-slot budget\)/.exec(diskSection);
  const at = RULEBOOK + ' 3.3';
  if (!watcher || !cooldown) fails.push('G ' + at + ' must state the watcher trigger, cleanup target and urgent cooldown floor');
  if (watcher) {
    same(at, 'disk.watchCleanGb', watcher[1], facts.disk.watchCleanGb);
    same(at, 'disk.targetGb', watcher[2], facts.disk.targetGb);
  }
  if (cooldown) {
    same(at, 'disk.floorGb + gpu.warmSlotGiB', cooldown[1], facts.disk.floorGb + facts.gpu.warmSlotGiB);
    same(at, 'disk.floorGb', cooldown[2], facts.disk.floorGb);
    same(at, 'gpu.warmSlotGiB', cooldown[3], facts.gpu.warmSlotGiB);
  }
  if (Object.hasOwn(facts.gpu || {}, 'trellisRamGiB')) {
    fails.push('G ' + FACTS + ' still sets retired gpu.trellisRamGiB');
  }
  const patterns = [
    ['ramFloorGb', /(\d+)\s*Gi?B (?:of )?(?:free (?:physical )?RAM|of RAM free)\b|\b(?:free RAM is under|(?:free )?RAM floor (?:is|of))\s*(\d+)\s*Gi?B\b/gi, facts.ramFloorGb, Number],
    ['disk.floorGb', /\b(\d+)\s*Gi?B (?:(?:job|disk) floor|floor plus)\b/gi, facts.disk.floorGb, Number],
    ['disk.targetGb', /\b(?:janitor_free_gb\s*=\s*(\d+)|(?:aims? for|goes for) (?:about )?(\d+)\s*GB free|\(default (\d+) GB, R505\))/gi, facts.disk.targetGb, Number],
    ['gpu.warmSlots', /\b(one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve|\d+) warm slots\b[^\n]*\bfacts\.json\b/gi, (facts.gpu.warmSlots || []).length, number],
    ['gpu.directWaitSeconds', /\bdirect GPU admission defaults to (\d+) seconds\b/gi, facts.gpu.directWaitSeconds, Number],
    ['gpu.agentWaitSeconds', /\bdefaults to (\d+) seconds in the agent runners\b/gi, facts.gpu.agentWaitSeconds, Number],
    ['gpu.jobWaitSeconds', /\b(\d+) (?:seconds in the shared ship runner|s for the GPU)\b|\bPC_GPU_WAIT_SECONDS=(\d+)\b/gi, facts.gpu.jobWaitSeconds, Number],
    ['lanes.waitForSolo', /\b([A-Z]) to ([A-Z]) also wait while a solo GPU bench\b/g, range(facts.lanes.waitForSolo), (a, b) => a + '-' + b],
    ['lanes.defaultActive', /\bdefaults to (\d+) active jobs\b/gi, facts.lanes.defaultActive, Number],
    ['review.codexAndDeepSeekCode', /(?:^|: )(.+?) for Codex and DeepSeek code\b/gi, facts.review.codexAndDeepSeekCode],
    ['review.visualAudioFx', /(?:^|, )([^,]+?) for visuals, audio and effects\b/gi, facts.review.visualAudioFx],
    ['review.boardCode', /(?:^|, )([^,]+?) for Board-built code\b/gi, facts.review.boardCode],
    ['review.visualFallback', /\bwhen Neon is out, the (.+?) reviews\b/gi, facts.review.visualFallback],
    ['merge.owner', /\bthe ([A-Za-z]+) reviews and merges\b/gi, facts.merge.owner],
    ['merge.requiredApprovals', /\bneeds a pull request\b[^.]*? (one|two|three|\d+) approvals?\b/gi, facts.merge.requiredApprovals, number],
    ['merge.autoOnGreen', /\bmerge verdict (starts|does not start|never starts|no longer starts) auto-merge\b/gi, facts.merge.autoOnGreen, verb => verb.toLowerCase() === 'starts'],
    ['merge.method', /\b(squash|rebase|merge) auto-merge\b/gi, facts.merge.method],
  ];
  const matched = new Set();
  for (const file of [...scannedDocs(root), TEMPLATE]) {
    const source = readIf(root, file);
    if (source === null) continue;
    unquote(source).split(/\r?\n/).forEach((line, i) => {
      const at = file + ':' + (i + 1);
      for (const [key, re, expected, convert] of patterns) {
        for (const m of line.matchAll(re)) {
          matched.add(key);
          const values = m.slice(1).filter(v => v !== undefined);
          same(at, key, convert ? convert(...values) : values[0], expected);
        }
      }
      const effort = /^\s*Effort \(Codex\):\s*([a-z]+(?:\s*\|\s*[a-z]+)*)/i.exec(line);
      if (effort) {
        const list = effort[1].split(/\s*\|\s*/).map(x => x.toLowerCase());
        if (list.length > 1 || file === TEMPLATE || file === 'AGENTS.md') same(at, 'codexEffort', list.join(' | '), facts.codexEffort.join(' | '));
        else if (!facts.codexEffort.includes(list[0])) same(at, 'codexEffort', list[0], facts.codexEffort.join(' | '));
      }
    });
  }
  // A row that matches nothing compares nothing, so a reworded rule would leave its number unguarded (issue 4619).
  for (const [key] of patterns) {
    if (!matched.has(key)) fails.push('G ' + key + ' matches 0 lines in the scanned documents: fit its pattern in seat_facts_tests.js to the live wording');
  }
  return fails;
}

function lint(root, today) {
  const facts = toolingFacts(root);
  return [...checkModelsAndLanes(root, facts), ...checkLoop(root, today),
    ...checkExpiries(RULEBOOK, readIf(root, RULEBOOK) || '', today), ...checkRulings(root, today),
    ...checkBoardShapes(root, facts.policy), ...checkPolicy(root, facts.policy)];
}

// ---------- self-test on planted fixtures ----------
const planted = [];
function plant(files) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'seatfacts-'));
  planted.push(dir);
  for (const [rel, text] of Object.entries(files)) { fs.mkdirSync(path.dirname(path.join(dir, rel)), { recursive: true }); fs.writeFileSync(path.join(dir, rel), text); }
  return dir;
}
const BAT = 'if not defined CODEX_MODEL set "CODEX_MODEL=gpt-6.3-astra"\r\n';
const AUTO = "on:\n  push:\n    branches-ignore: [main]\njobs: {}\n";
const FIXTURE_FACTS = {
  ramFloorGb: 7, disk: { floorGb: 50, watchCleanGb: 150, targetGb: 200 },
  gpu: { warmSlotGiB: 12, warmSlots: ['slot_gpu_1', 'slot_gpu_2', 'slot_gpu_3'], directWaitSeconds: 80, agentWaitSeconds: 120, jobWaitSeconds: 600 },
  lanes: { ids: 'ABCD', codeOnly: 'CD', waitForSolo: 'CD', defaultActive: 3 },
  codexDefaultModel: 'gpt-6.3-astra', codexEffort: ['high', 'xhigh'],
  review: { codexAndDeepSeekCode: 'Board (Opus)', visualAudioFx: 'Neon', boardCode: 'Codex Astra',
    visualFallback: 'Board (Opus)' },
  merge: { owner: 'Board', requiredApprovals: 1, autoOnGreen: true, method: 'squash' },
  branches: { autoPr: ['codex/issue-*', 'neon/issue-*', '!neon/issue-*-partial'], checks: ['codex/issue-*', 'neon/issue-*', '!neon/issue-*-partial'] } };
// Every G row, worded as the live documents word it: the row, a line that agrees with FIXTURE_FACTS and one that does not.
const CLAIMS = [
  ['ramFloorGb', 'The RAM floor is 7 GiB.', 'The RAM floor is 9 GiB.'],
  ['disk.floorGb', 'Only below 62 GiB (the 50 GiB job floor plus the warm-slot budget).', 'It waits below 62 GiB (51 GiB floor plus the 12 GiB budget).'],
  ['disk.targetGb', 'Every cleanup goes for about 200 GB free.', 'Every cleanup goes for about 210 GB free.'],
  ['gpu.warmSlots', 'Three warm slots are in facts.json.', 'Four warm slots are in facts.json.'],
  ['gpu.directWaitSeconds', 'Direct GPU admission defaults to 80 seconds.', 'Direct GPU admission defaults to 81 seconds.'],
  ['gpu.agentWaitSeconds', 'It defaults to 120 seconds in the agent runners.', 'It defaults to 121 seconds in the agent runners.'],
  ['gpu.jobWaitSeconds', 'It waits 600 seconds in the shared ship runner.', 'Set PC_GPU_WAIT_SECONDS=601.'],
  ['lanes.waitForSolo', 'C to D also wait while a solo GPU bench runs.', 'B to D also wait while a solo GPU bench runs.'],
  ['lanes.defaultActive', 'The queue defaults to 3 active jobs.', 'The queue defaults to 4 active jobs.'],
  ['review.codexAndDeepSeekCode', 'Board (Opus) for Codex and DeepSeek code.', 'Muse for Codex and DeepSeek code.'],
  ['review.visualAudioFx', 'Neon for visuals, audio and effects.', 'Muse for visuals, audio and effects.'],
  ['review.boardCode', 'Codex Astra for Board-built code.', 'Muse for Board-built code.'],
  ['review.visualFallback', 'When Neon is out, the Board (Opus) reviews.', 'When Neon is out, the desk reviews.'],
  ['merge.owner', 'The Board reviews and merges.', 'The builder reviews and merges.'],
  ['merge.requiredApprovals', 'Main needs a pull request, green "All checks" and one approval.', 'Main needs a pull request, green "All checks" and two approvals.'],
  ['merge.autoOnGreen', 'The merge verdict starts auto-merge.', 'The merge verdict never starts auto-merge.'],
  ['merge.method', 'It requests squash auto-merge.', 'It requests rebase auto-merge.'],
];
// The rows alone, so that no other fixture file can satisfy one.
const policyFails = lines => checkPolicy(plant({ [FACTS]: JSON.stringify(FIXTURE_FACTS), 'docs/playbooks/claims.md': lines.join('\n') }), FIXTURE_FACTS)
  .filter(f => !f.startsWith('G ' + RULEBOOK + ' 3.3 '));
function fixture(bad, opts = {}) {
  const count = opts.count != null ? opts.count : (bad ? 30 : 10);
  const prefix = opts.unbulleted ? '' : '- ';
  const latest = Object.fromEntries(Array.from({ length: count }, (_, k) => [
    'contrib/opus/loop/2026-11-25T00' + String(k).padStart(2, '0') + 'Z.md',
    prefix + 'LATEST Nov 25 (Board): merged ' + k + '\n',
  ]));
  // A history line that would fire A (wrong Codex model) and B (wrong lane count) if it were treated as a claim.
  if (opts.historyClaim) latest['contrib/opus/loop/2026-11-24T2300Z.md'] = prefix + 'LATEST Nov 24 23:00 UTC (Board): Codex runs GPT 6.1 Sol in seven lanes.\n';
  if (bad) latest['contrib/opus/loop/2026-11-31T1200Z.md'] = 'LATEST (invalid date)\n';
  return plant({
    [FACTS]: JSON.stringify(FIXTURE_FACTS),
    'docs/playbooks/claims.md': CLAIMS.map(([, good]) => good + '\n').join(''),
    ...latest,
    'tools/pc/codex_issue.bat': BAT,
    '.github/workflows/auto_pr.yml': AUTO,
    '.github/workflows/checks.yml': AUTO,
    [TEMPLATE]: (bad ? 'Owner: codex | muse\n' : 'Owner: codex | muse | neon\n') + 'Effort (Codex): high | xhigh\n',
    'docs/plans/pc/guard.md': 'Every Codex lane waits before claiming an issue if free RAM is under ' + (bad ? 6 : 7) + ' GB.\n'
      + (bad ? 'Muse for visuals, audio and effects.\n' : 'Neon for visuals, audio and effects.\n'),
    'docs/playbooks/pc.md': (bad ? 'The RAM floor is 8 GiB.\nFour warm slots' : 'The RAM floor is 7 GiB.\nThree warm slots')
      + ' are listed in `tools/pc/facts.json`.\n',
    'AGENTS.md': 'The label says who has it: `codex`, `muse`,\n  `ryan`, plus `neon` and `blocked`.\nCodex runs in up to four lanes, C to D code only.\n',
    'tools/pc/work/README.md': bad ? 'Codex defaults to gpt-6.2-sol.' : 'Codex defaults to gpt-6.3-astra.',
    [RULEBOOK]: '2.4 **Board.** Agents deliver on `codex/`' + (bad ? '' : ', `neon/`') + ' branches.\n2.5 next\n'
      + (bad ? '2.7 Codex runs GPT 6.1 Sol today. One Codex job per lane (nine lanes).\nCodex gpt-6.3-sol and Astra 6.2.\n' : '2.7 Codex runs GPT 6.3 Astra. Ryan: "we usually use Sol 6.1". Was four lanes.\n')
      + 'A temporary rule. Expires: ' + (bad ? '2026-11-24' : '2026-11-25') + '\n'
      + '3.3 Disk defaults\nBy default, the watcher starts cleanup below ' + (bad ? 62 : 150) + ' GiB free and aims for '
      + (bad ? 150 : 200) + ' GiB free.\nThe cooldown drops from 60 to 10 minutes only below '
      + (bad ? 150 : 62) + ' GiB (the 50 GiB job floor plus the 12 GiB warm-slot budget).\n',
    'GLOSSARY.md': bad ? '- **Lane**: a queue (lane C and E are code only).\n' : '- **Lane**: a queue (lanes C to D are code only).\n',
    'HANDOFF.md': '## 0. Start here\n' + (bad ? '- **Neon: paused** until Nov 20.\n' : '- **Neon: on.**\n')
      + '## 1. Older\n- **Old: paused** until Nov 1.\n',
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
  process.on('exit', () => { for (const dir of planted) fs.rmSync(dir, { recursive: true, force: true }); });
  const today = process.env.VS_TODAY ? new Date(process.env.VS_TODAY + 'T00:00:00Z') : new Date();
  const fixtureDay = new Date('2026-11-25T00:00:00Z');
  const bad = lint(fixture(true), fixtureDay), good = lint(fixture(false), fixtureDay);
  let ok = true;
  for (const [label, actual, expected] of [
    ['unset CODEX_MODEL', resolveCodexModel(BAT, {}), 'gpt-6.3-astra'],
    ['explicit CODEX_MODEL', resolveCodexModel(BAT, { CODEX_MODEL: 'gpt-6.2-sol' }), 'gpt-6.2-sol'],
    ['unguarded assignment rejected', resolveCodexModel(BAT.slice(BAT.indexOf('set ')), {}), null],
    ['second assignment rejected', resolveCodexModel(BAT + BAT, {}), null],
  ]) {
    console.log((actual === expected ? 'PASS' : 'FAIL') + ' fixture ' + label);
    ok = ok && actual === expected;
  }
  for (const check of ['A', 'B', 'C', 'D', 'E', 'F', 'G']) {
    const fired = bad.some(f => f.startsWith(check + ' '));
    console.log((fired ? 'PASS' : 'FAIL') + ' fixture check ' + check + ' fires on a bad tree');
    ok = ok && fired;
  }
  for (const [label, expected] of [
    ['A catches a stale Codex default in the Work README', /^A tools\/pc\/work\/README\.md:1 names Codex model "gpt-6\.2-sol"/],
    ['A catches Sol with the right version', /^A .*names Codex model "gpt-6\.3-sol"/],
    ['A catches Astra with the wrong version', /^A .*names Codex model "Astra 6\.2"/],
    ['D reports a passed seat pause in HANDOFF section 0', /^D HANDOFF\.md:2 holds a seat "until Nov 20"/],
    ['D reports a passed ruling expiry', /^D contrib\/opus\/findings\/R537\.md:1 expiry 2026-11-24/],
    ['D reports a passed RULEBOOK expiry', /^D docs\/RULEBOOK\.md:\d+ expiry 2026-11-24/],
    ['E catches a narrowing with an unmarked target', /^E contrib\/opus\/findings\/R301\.md:1 R301 is overridden by R537/],
    ['E catches a replacement with an unmarked target', /^E contrib\/opus\/findings\/R302\.md:1 R302 is overridden by R538/],
    ['G catches a GPU RAM floor mismatch', /^G docs\/playbooks\/pc\.md:1 says 8 for ramFloorGb/],
    ['G catches a GPU warm slot count mismatch', /^G docs\/playbooks\/pc\.md:2 says 4 for gpu\.warmSlots/],
    ['G catches a stale watcher trigger', /^G docs\/RULEBOOK\.md 3\.3 says 62 for disk\.watchCleanGb/],
    ['G catches a stale cleanup target', /^G docs\/RULEBOOK\.md 3\.3 says 150 for disk\.targetGb/],
    ['G catches a stale urgent floor', /^G docs\/RULEBOOK\.md 3\.3 says 150 for disk\.floorGb \+ gpu\.warmSlotGiB/],
  ]) {
    const fired = bad.some(f => expected.test(f));
    console.log((fired ? 'PASS' : 'FAIL') + ' fixture check ' + label);
    ok = ok && fired;
  }
  console.log((good.length ? 'FAIL' : 'PASS') + ' fixture good tree stays quiet' + (good.length ? ': ' + good.join(' / ') : ''));
  ok = ok && !good.length;
  // Issue 4619: a row fails when its number is wrong and when the wording it reads is gone.
  const report = (label, wrong) => {
    console.log((wrong.length ? 'FAIL' : 'PASS') + ' fixture ' + label + (wrong.length ? ': ' + wrong.join(' / ') : ''));
    ok = ok && !wrong.length;
  };
  const claimLines = CLAIMS.map(([, line]) => line);
  report('G rows all agree with the claims', policyFails(claimLines));
  report('G has a claim for every row', policyFails([]).filter(f => !CLAIMS.some(([key]) => f.startsWith('G ' + key + ' matches 0 lines'))));
  report('G names a row whose wording is gone', CLAIMS.filter(([key], i) => {
    const found = policyFails(claimLines.filter((_, k) => k !== i));
    return found.length !== 1 || !found[0].startsWith('G ' + key + ' matches 0 lines');
  }).map(([key]) => key));
  report('G catches a wrong value in every row', CLAIMS.filter(([key, , bad], i) => {
    const found = policyFails(claimLines.map((line, k) => k === i ? bad : line));
    return found.length !== 1 || !found[0].includes(' for ' + key + ', but ');
  }).map(([key]) => key));
  const retiredTrellisFacts = { ...FIXTURE_FACTS, gpu: { ...FIXTURE_FACTS.gpu, trellisRamGiB: 18 } };
  const retiredTrellisFails = checkPolicy(plant({
    [FACTS]: JSON.stringify(retiredTrellisFacts), 'docs/playbooks/claims.md': claimLines.join('\n')
  }), retiredTrellisFacts).filter(f => f.includes('retired gpu.trellisRamGiB'));
  report('G rejects retired gpu.trellisRamGiB in facts.json', retiredTrellisFails.length === 1 ? [] : ['expected retired gpu.trellisRamGiB failure']);
  // Issue 4619: a date with no year belongs to the New Year nearest the day the check runs.
  report('D reads seat dates across New Year', [
    ['2026-12-25', 'until Jan 2', ''], ['2026-12-31', 'until Jan 2', ''], ['2027-01-02', 'until Jan 2', ''],
    ['2027-01-05', 'until Jan 2', 'passed'], ['2027-01-05', 'until Dec 28', 'passed'], ['2026-12-31', 'until Dec 28', 'passed'],
    ['2026-12-25', 'until Dec 28', ''], ['2026-12-25', 'until Jan 2 2027', ''], ['2026-12-25', 'until Jan 2, 2026', 'passed'],
    ['2027-01-05', 'until the monthly refresh, about Jan 21', ''], ['2027-01-05', 'until Feb 31', 'no such date'],
    ['2027-08-29', 'until Feb 29', ''], ['2028-03-01', 'until Feb 29', 'passed'],
  ].filter(([day, until, expected]) => {
    const found = checkSeatDates('LOOP.md', '- **Codex: paused** ' + until + '.', 0, new Date(day + 'T00:00:00Z'));
    return found.length !== (expected ? 1 : 0) || !(found[0] || '').includes(expected);
  }).map(([day, until]) => day + ' ' + until));
  const { dateNear } = require('../../../tools/ci/date_near');
  report('date_near picks the year', [
    ['Jan 2', '2026-12-25', undefined, '2027-01-02'], ['Dec 28', '2027-01-05', undefined, '2026-12-28'],
    ['December 28', '2026-12-25T23:59:00Z', undefined, '2026-12-28'], ['Jan 1', '2026-12-31T23:59:59Z', undefined, '2027-01-01'],
    ['Dec 10', '2027-08-20', undefined, '2027-12-10'], ['Dec 10', '2027-08-20', { aheadDays: 31 }, '2026-12-10'],
    ['Jan 2, 2020', '2026-12-25', undefined, '2020-01-02'], ['Feb 29', '2028-01-05', undefined, '2028-02-29'],
    ['Feb 29', '2027-08-29', undefined, '2028-02-29'], ['Feb 29', '2025-03-05', undefined, '2024-02-29'],
    ['Feb 29', '2027-08-29', { aheadDays: 31 }, '2024-02-29'], ['Feb 31', '2027-01-05', undefined, undefined],
    ['soon', '2027-01-05', undefined, undefined], ['Jan 2', 'not a date', undefined, undefined],
  ].filter(([text, day, options, expected]) => dateNear(text, day, options)?.toISOString().slice(0, 10) !== expected)
    .map(([text, day]) => text + ' from ' + day));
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
module.exports = { lint, toolingFacts, inputGlobs };
