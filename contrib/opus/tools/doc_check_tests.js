'use strict';
// Issue 375 (audit pass 1 finding 13, Refs #216): entry documents tell the truth.
// Issue 720 (Muse audit 706 finding 1, R251): the hand-over cannot be stale.
// A normal row in contrib/opus/tools/run_all_checks.js (the runner picks up every *_tests.js).
// It checks five things on every pull request:
//   1. every repo path named in AGENTS.md, CLAUDE.md, HANDOFF.md section 0, .claude/rules/pc-harness.md,
//      the three skills under .claude/skills/ and every docs/playbooks/*.md exists (history files are
//      out of scope: they name paths that are gone on purpose);
//   2. HANDOFF.md section 0 is readable. No ruling range is required. The memory lint forbids
//      ruling ranges in HANDOFF.md, and this check still flags a stale range if one appears;
//   3. a README does not state a scenario or golden battle count that differs from
//      godot/rules/test/scenarios.json, and no README keeps a hand-copied "Latest record"
//      section (counts and records are generated or deleted, never hand-synced);
//   4. the two stale entry-document claims from the audit stay gone: AGENTS.md does not call
//      docs/ship_pipeline/TEXTURE_PASS.md current, and contrib/README.md does not say that
//      nothing in contrib/ is run by the gate;
//   5. startup unity (issue 3514): contrib/opus/LOOP.md "The seats" keeps a dated Live routing
//      line and points to HANDOFF.md section 0 without a Markdown seat table or inline Board
//      handoff bullets, its archive links exist, and .claude/rules/pc-harness.md keeps the
//      Board operating notes section with a Source: tag on every numbered item (verified by
//      an isolated TEMP fixture self-test covering all 9 fail paths).
// Dated result snapshots (paths under results/ or shots/, and dated folder names) are
// records of a past run, so the count and latest-record rules do not apply to them.
const fs = require('fs');
const os = require('os');
const path = require('path');

// An entry doc can link to any tracked file, and the README scan spans the tree.
module.exports = { inputGlobs: ['**'], checkStartupUnity };
if (require.main !== module) return;
const ROOT = process.env.VS_ROOT || path.resolve(__dirname, '../../..');
const { RULINGS, readRulings } = require('./board_logs');
const inputs = require('./sparse_check_inputs')(ROOT, process.env.VS_BOARD_TIP);

const fails = [];
const fail = what => fails.push(what);
const read = rel => fs.readFileSync(path.join(ROOT, rel), 'utf8');
const rel = full => path.relative(ROOT, full).split(path.sep).join('/');

// ---------- 1. every repo path named in the entry documents exists ----------

const ENTRY_FILES = [
  { file: 'AGENTS.md' },
  { file: 'CLAUDE.md' },
  { file: 'HANDOFF.md', section0: true },
  { file: '.claude/rules/pc-harness.md' },
  { file: '.claude/skills/playtest-and-balance/SKILL.md' },
  { file: '.claude/skills/screenshot-verdict/SKILL.md' },
  { file: '.claude/skills/ship-kit/SKILL.md' },
];

// Issue 720: the playbooks are entry documents too, so a path they name must exist.
const PLAYBOOK_DIR = 'docs/playbooks';
if (fs.existsSync(path.join(ROOT, PLAYBOOK_DIR))) {
  const playbooks = fs.readdirSync(path.join(ROOT, PLAYBOOK_DIR))
    .filter(name => /\.md$/i.test(name)).sort();
  for (const name of playbooks) ENTRY_FILES.push({ file: PLAYBOOK_DIR + '/' + name });
}

// Built locally and never committed. A linked worktree has a .git file, not a
// .git directory; its info/exclude lives in the shared Git directory.
const GENERATED = new Set(['godot/gen', '.git/info/exclude']);

// Template words stand in for a real name (tools/recipe/ships/SHIP.json names no one ship).
const PLACEHOLDERS = new Set(['SHIP', 'FACTION', 'SCREEN', 'EFFECT']);
const isPlaceholderToken = token => token.split('/').some(seg => {
  const base = seg.replace(/\.[A-Za-z0-9]+$/, '');
  return PLACEHOLDERS.has(base);
});

// PROGRAM.md names the space playbook before it is written (LOOP.md records it as still to
// write). Drop this line when docs/playbooks/space.md lands.
const NOT_YET_WRITTEN = new Set(['docs/playbooks/space.md']);

function handoffSection0(text) {
  const start = /^## 0\.[^\r\n]*\r?\n/m.exec(text);
  if (!start) return '';
  const rest = text.slice(start.index + start[0].length);
  const next = /^## /m.exec(rest);
  return next ? rest.slice(0, next.index) : rest;
}

const skipped = inputs.skipped(ROOT);
// Index metadata already gives us the omitted files and their parent directories.
// Keep the Board's explicit commit lookup when it is checking a particular tip.
const omitted = new Set();
for (const file of skipped) {
  for (let p = file; p !== '.' && !omitted.has(p); p = path.posix.dirname(p)) omitted.add(p);
}
const exists = process.env.VS_BOARD_TIP ? inputs.exists : file => fs.existsSync(file) || omitted.has(rel(file));
const ROOT_NAMES = new Set([...fs.readdirSync(ROOT), ...skipped.map(file => file.split('/')[0])]);
const paths = new Set();

for (const entry of ENTRY_FILES) {
  const text = entry.section0 ? handoffSection0(read(entry.file)) : read(entry.file);
  if (!text.trim()) { fail(entry.file + ' has no readable text for the path scan'); continue; }
  const lines = text.split(/\r?\n/);
  for (let i = 0; i < lines.length; i++) {
    const line = lines[i];
    const prev = lines[i - 1] || '';
    // A backticked or plain root-relative path: at least one slash, a known first segment.
    const re = /[A-Za-z0-9_.\-]+(?:\/[A-Za-z0-9_.\-]+)+\/?/g;
    let m;
    while ((m = re.exec(line))) {
      const raw = m[0];
      const token = raw.replace(/[),.;:]+$/, '');
      const before = line[m.index - 1] || '';
      const after = line[m.index + m[0].length] || '';
      // Globs and placeholders are not paths (for example c19_*.bat or contrib/<agent>/).
      if (/[*<>{}$]/.test(token) || /[*<>{}$]/.test(before) || /[*<>{}$]/.test(after)) continue;
      if (isPlaceholderToken(token)) continue;
      // An illustrative path is not a claim that the file exists.
      if (/for example|for instance|e\.g\./i.test(line) || /for example|for instance|e\.g\./i.test(prev)) continue;
      const first = token.split('/')[0];
      // Only root-relative repo paths. A relative path like render/ship_view.gd
      // (relative to godot/) is resolved below, not skipped when it exists.
      if (!ROOT_NAMES.has(first) && !exists(path.join(ROOT, 'godot', token))) continue;
      paths.add(token);
    }
  }
}

let checkedPaths = 0;
for (const token of [...paths].sort()) {
  const clean = token.replace(/\/$/, '');
  if (GENERATED.has(clean) || NOT_YET_WRITTEN.has(clean)) continue;
  if (exists(path.join(ROOT, token))) { checkedPaths++; continue; }
  // A path written relative to the Godot product folder, as the skills often do.
  if (!token.startsWith('godot/') && exists(path.join(ROOT, 'godot', token))) { checkedPaths++; continue; }
  fail('a path named in an entry document does not exist: ' + token);
}
// Guard against a regex that stops matching and passes silently.
if (paths.size < 20) fail('the entry document path scan found only ' + paths.size + ' paths; the extraction stopped working');

// A file that has now been written must leave the allow list, or the path check stays blind.
for (const token of NOT_YET_WRITTEN) {
  if (fs.existsSync(path.join(ROOT, token))) {
    fail(token + ' now exists; take it off NOT_YET_WRITTEN so the path check covers it');
  }
}

// ---------- 2. HANDOFF section 0 names rulings that are not stale ----------

let rulingLine = '';
const handoffSection = handoffSection0(read('HANDOFF.md'));
let newest;
try { newest = readRulings(ROOT).at(-1)?.number; } catch (error) { fail(error.message); }
if (!handoffSection.trim()) {
  fail('HANDOFF.md has no readable section 0 for the stale hand-over check');
} else if (!newest) {
  fail(RULINGS + ' has no readable ruling files for the stale hand-over check');
} else {
  const ranges = [...handoffSection.matchAll(/R(\d+)\s+to\s+R(\d+)/g)]
    .map(m => ({ from: +m[1], to: +m[2], text: m[0] }));
  if (ranges.length) {
    const top = ranges.reduce((a, b) => (b.to > a.to ? b : a));
    if (newest - top.to > 3) {
      fail('HANDOFF.md section 0 names the ruling range ' + top.text + ', but the newest FINDINGS row is R' + newest
        + ' (the range top R' + top.to + ' is ' + (newest - top.to) + ' rulings behind)');
    } else {
      rulingLine = 'HANDOFF section 0 names ' + top.text + ' and the newest FINDINGS row is R' + newest;
    }
  }
}

// ---------- 3. no stale scenario, battle or latest-record claims in a README ----------

const datedSnapshot = p => {
  const posix = p.split(path.sep).join('/');
  return /(^|\/)(results|shots)(\/|$)/i.test(posix)
    || /_\d{6,8}(\/|$)/.test(posix)
    || /20\d\d_\d\d/.test(posix);
};

function walkReadmes(dir, out) {
  for (const e of fs.readdirSync(dir, { withFileTypes: true })) {
    if (e.name === '.git' || e.name === 'node_modules') continue;
    const full = path.join(dir, e.name);
    if (e.isDirectory()) walkReadmes(full, out);
    else if (/^readme\.md$/i.test(e.name)) out.push(full);
  }
  return out;
}

const scenariosFile = 'godot/rules/test/scenarios.json';
const scenarioCount = Object.keys(JSON.parse(read(scenariosFile))).length;
const COUNT_PATTERNS = [
  /(\d+)\s+of\s+(\d+)\s+golden battles/gi,
  /(\d+)\s+golden battles/gi,
  /the count stays\s+(\d+)/gi,
  /scenarios\.json holds\s+(\d+)/gi,
  /(\d+)\s+scenarios\b/gi,
  /(\d+)\s+of\s+(\d+)\s+battles/gi,
];

const skippedReadmes = skipped.filter(file => /^readme\.md$/i.test(path.basename(file))).map(file => path.join(ROOT, file));
const readmes = [...new Set([...walkReadmes(ROOT, []), ...skippedReadmes])].filter(f => !datedSnapshot(rel(f)));
if (readmes.length === 0) fail('the README scan found no files; check datedSnapshot and walkReadmes');
const readmeTexts = require('./sparse_inputs_4091_tests').readInputs(ROOT, inputs, readmes, skipped);

for (const full of readmes) {
  const name = rel(full);
  const text = readmeTexts.get(full);
  for (const re of COUNT_PATTERNS) {
    re.lastIndex = 0;
    let m;
    while ((m = re.exec(text))) {
      const lineNo = text.slice(0, m.index).split(/\r?\n/).length;
      for (const group of m.slice(1)) {
        if (group === undefined) continue;
        if (+group !== scenarioCount) {
          fail(name + ':' + lineNo + ' states "' + m[0] + '", but ' + scenariosFile + ' holds ' + scenarioCount + ' scenarios');
        }
      }
    }
  }
  if (/(^|\n)#{1,6}\s*Latest record\b/i.test(text)) {
    fail(name + ' has a hand-copied "Latest record" section; generate it from the result folder or delete it');
  }
}

// ---------- 4. the two stale entry-document claims stay gone ----------

const agents = read('AGENTS.md');
if (/TEXTURE_PASS\.md[^\r\n]*\(current\)/.test(agents)) {
  fail('AGENTS.md still calls docs/ship_pipeline/TEXTURE_PASS.md current; that file is a historical Oct 22 brief about the browser game');
}

const contrib = read('contrib/README.md');
if (/Nothing in\s+`?contrib\/?`?\s+is built into the game or run by/i.test(contrib)) {
  fail('contrib/README.md still says nothing in contrib/ is run by the gate; the pull request gate is contrib/opus/tools/run_all_checks.js');
}
if (!/run_all_checks\.js/.test(contrib)) {
  fail('contrib/README.md does not name the pull request gate, contrib/opus/tools/run_all_checks.js');
}

// ---------- 5. startup unity: LOOP.md keeps live routing + HANDOFF pointer, pc-harness holds sourced Board notes ----------

function checkStartupUnity(root, fileExists) {
  const errs = [];
  const exists = fileExists || (p => fs.existsSync(p));
  const readAt = p => fs.readFileSync(path.join(root, p), 'utf8');

  const loopText = readAt('contrib/opus/LOOP.md');
  const seatsStart = /^## The seats[^\r\n]*\r?\n/m.exec(loopText);
  if (!seatsStart) {
    errs.push('contrib/opus/LOOP.md is missing its "## The seats" section');
  } else {
    const rest = loopText.slice(seatsStart.index + seatsStart[0].length);
    const next = /^## /m.exec(rest);
    const seatsBody = next ? rest.slice(0, next.index) : rest;
    if (!/\*\*Live routing \(dated;/i.test(seatsBody)) {
      errs.push('contrib/opus/LOOP.md "## The seats" must keep a dated "Live routing (dated; ...)" line (R569)');
    }
    if (!/HANDOFF\.md[^\r\n]*section 0/i.test(seatsBody)) {
      errs.push('contrib/opus/LOOP.md "## The seats" must point directly to HANDOFF.md section 0 for live shift and caps');
    }
    if (/^\|.*\|/m.test(seatsBody)) {
      errs.push('contrib/opus/LOOP.md "## The seats" still holds a Markdown table; keep live seat status tables out of LOOP.md');
    }
  }
  if (/^- (?:Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Oct|Nov|Dec) \d{1,2} 20\d\d \d{2}:\d{2} UTC, Board\b/m.test(loopText)) {
    errs.push('contrib/opus/LOOP.md has dated Board handoff bullets inline; put LATEST entries in contrib/opus/loop/ and live status in HANDOFF.md section 0');
  }
  for (const m of loopText.matchAll(/\b(docs\/archive\/LOOP_history_[A-Za-z0-9_.\-]+\.md)\b/g)) {
    if (!exists(path.join(root, m[1]))) {
      errs.push('contrib/opus/LOOP.md names missing archive file: ' + m[1]);
    }
  }

  const pcHarness = readAt('.claude/rules/pc-harness.md');
  const notesStart = /^## Board operating notes for all seats\b[^\r\n]*\r?\n/m.exec(pcHarness);
  if (!notesStart) {
    errs.push('.claude/rules/pc-harness.md is missing its "## Board operating notes for all seats" section');
  } else {
    const rest = pcHarness.slice(notesStart.index + notesStart[0].length);
    const next = /^## /m.exec(rest);
    const notesBody = next ? rest.slice(0, next.index) : rest;
    const numbered = notesBody.split(/\r?\n/).filter(l => /^\d+\.\s+/.test(l));
    if (numbered.length === 0) {
      errs.push('.claude/rules/pc-harness.md "## Board operating notes for all seats" has no numbered items');
    }
    for (const line of numbered) {
      if (!/\bSource:\s*\S/.test(line)) {
        errs.push('.claude/rules/pc-harness.md Board operating note is missing a Source: tag: ' + line.slice(0, 60));
      }
    }
  }
  return errs;
}

function runStartupUnitySelfTest() {
  const plant = files => {
    const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'doccheck-unity-'));
    for (const [f, content] of Object.entries(files)) {
      const full = path.join(dir, f);
      fs.mkdirSync(path.dirname(full), { recursive: true });
      fs.writeFileSync(full, content, 'utf8');
    }
    return dir;
  };
  const dirs = [];
  try {
    const goodDir = plant({
      'contrib/opus/LOOP.md': [
        '# LOOP',
        '## The seats: who does what',
        '**Live routing (dated; newest wins, R569):** Dec 7 to Dec 13: Neon builds.',
        'Read [HANDOFF.md](../../HANDOFF.md) section 0 for live shift and caps.',
        'History in `docs/archive/LOOP_history_2026-12-09.md`.',
        '## Current state',
      ].join('\n') + '\n',
      'docs/archive/LOOP_history_2026-12-09.md': '# history\n',
      '.claude/rules/pc-harness.md': [
        '# Harness',
        '## Board operating notes for all seats (issue 3514)',
        '1. **Note one.** Keep it clean. Source: Board lesson (Dec 9 2026).',
      ].join('\n') + '\n',
    });
    dirs.push(goodDir);
    const goodErrs = checkStartupUnity(goodDir);
    if (goodErrs.length) fail('startup-unity self-test good fixture failed: ' + goodErrs.join(' | '));

    const badMissingDir = plant({
      'contrib/opus/LOOP.md': '# LOOP\n## Current state\n',
      '.claude/rules/pc-harness.md': '# Harness\n',
    });
    dirs.push(badMissingDir);
    const missingErrs = checkStartupUnity(badMissingDir);

    const badContentDir = plant({
      'contrib/opus/LOOP.md': [
        '# LOOP',
        '## The seats',
        '| Seat | Status |',
        '|---|---|',
        'See docs/archive/LOOP_history_2099-01-01.md.',
        '## Current state',
        '- Dec 9 2026 00:10 UTC, Board hands off at main deadbeef.',
      ].join('\n') + '\n',
      '.claude/rules/pc-harness.md': [
        '# Harness',
        '## Board operating notes for all seats (issue 3514)',
        '1. **Unsourced note.** No tag here.',
      ].join('\n') + '\n',
    });
    dirs.push(badContentDir);
    const contentErrs = checkStartupUnity(badContentDir);
    const badEmptyNotesDir = plant({
      'contrib/opus/LOOP.md': [
        '# LOOP',
        '## The seats',
        '**Live routing (dated; newest wins, R569):** Dec 7 to Dec 13: Neon builds.',
        'Read [HANDOFF.md](../../HANDOFF.md) section 0.',
      ].join('\n') + '\n',
      '.claude/rules/pc-harness.md': '# Harness\n## Board operating notes for all seats (issue 3514)\nNo list yet.\n',
    });
    dirs.push(badEmptyNotesDir);
    const emptyNotesErrs = checkStartupUnity(badEmptyNotesDir);
    const allBad = [...missingErrs, ...contentErrs, ...emptyNotesErrs];

    const expected = [
      ['missing The seats section', /missing its "## The seats" section/],
      ['missing Live routing line', /must keep a dated "Live routing \(dated;/],
      ['missing HANDOFF section 0 pointer', /must point directly to HANDOFF\.md section 0/],
      ['Markdown table in The seats', /still holds a Markdown table/],
      ['inline Board handoff bullet', /dated Board handoff bullets inline/],
      ['missing archive link', /names missing archive file: docs\/archive\/LOOP_history_2099-01-01\.md/],
      ['missing Board operating notes section', /missing its "## Board operating notes for all seats" section/],
      ['empty Board operating notes list', /has no numbered items/],
      ['missing Source: tag', /missing a Source: tag/],
    ];
    for (const [label, re] of expected) {
      if (!allBad.some(e => re.test(e))) {
        fail('startup-unity self-test did not fire on: ' + label);
      }
    }
    return expected.length;
  } finally {
    for (const d of dirs) fs.rmSync(d, { recursive: true, force: true });
  }
}

const unityFixtureCount = runStartupUnitySelfTest();
for (const err of checkStartupUnity(ROOT, exists)) fail(err);

// ---------- verdict ----------

if (fails.length) {
  for (const f of fails) console.log('FAIL ' + f);
  console.log('FAIL: ' + fails.length + ' entry document problem(s)');
  process.exit(1);
}
console.log('PASS: ' + checkedPaths + ' paths named in the entry documents and playbooks exist, '
  + (rulingLine ? rulingLine + ', ' : 'HANDOFF section 0 names no ruling range, ')
  + readmes.length + ' READMEs state no stale scenario count (' + scenariosFile + ' holds ' + scenarioCount
  + ') or latest record, the two stale entry-document claims stay gone, and LOOP.md / pc-harness.md startup unity holds ('
  + unityFixtureCount + '/' + unityFixtureCount + ' fixture fail paths verified)');
