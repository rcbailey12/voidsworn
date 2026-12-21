'use strict';
// Issue 837 (issue 788 step 2, Ryan R270: all seven steps): repo memory lint.
// A normal row in contrib/opus/tools/run_all_checks.js (the runner picks up every *_tests.js).
// It reads repo text files only: no game, tool or document file is changed by it.
//
// Checks on bookkeeping pushes (checks 1 to 3 and 5 can FAIL; check 4 is a report only):
//   1. every ruling id R<n> cited in docs/RULEBOOK.md, docs/playbooks/*.md, HANDOFF.md and
//      AGENTS.md has a file in contrib/opus/findings/;
//   2. a citation of a row whose FINDINGS status column starts with SUPERSEDED is flagged
//      unless the citing line itself says "supersed";
//   3. no scanned file names a ruling range such as "R236 to R257" (the old HANDOFF trap:
//      a range goes stale as soon as the next ruling lands);
//   4. report only, never FAIL: HANDOFF section 0 line count (target about one page) and
//      LATEST lines shown by LOOP.md and total notes kept in contrib/opus/loop/.
//   5. every FINDINGS row from R281 on says where the ruling landed: "landed in <repo path>"
//      naming a file that exists (docs/RULEBOOK.md, AGENTS.md, a playbook, contrib/opus/LOOP.md),
//      or the words "one-off job decision" (issue 890, Ryan R291: global fixes). From R537 on,
//      process rules also name an enforcer, a code issue or an expiry (issue 2789).
//
// Each FAIL prints the file, line and id. A planted fixture pair under
// contrib/opus/tools/fixtures/memory_lint/ (bad and good) proves checks 1 to 3 fire on a
// bad file and stay quiet on a good one, and that check 4 reports without failing (check 5 too).
//
// A KNOWN baseline holds the citations and ranges that are already on main (listed in the
// pull request body). A baseline entry that stops firing is an error until it is removed,
// so the list can only shrink (the same ratchet findings_tests uses).
//
// The baseline keys are check|file|id (citations) and range|file|text (ranges).
const fs = require('fs');
const os = require('os');
const path = require('path');

const ROOT = process.env.VS_ROOT || path.resolve(__dirname, '../../..');
const FIXTURES = path.join(__dirname, 'fixtures', 'memory_lint');
const { RULINGS, LATEST, LATEST_LIMIT, readRulings, readLatest, readLoopTemplate } = require('./board_logs');
const HANDOFF_TARGET = 50; // "about one page" of markdown
const LANDING_FROM = 281; // check 5 starts at R281 (issue 890)
const PROCESS_FROM = 537;

// Empty: the five known items were cleared by issue 865 (Nov 16 2026). A baseline entry
// that stops firing is an error, so the list can only shrink.
const KNOWN_BASELINE = [];

// Soft transition keys for pre-existing hits exposed when #4225 extended docFiles() to
// .claude/rules/*.md and contrib/opus/LOOP.md; fixed concurrently in SL-6 (#4230).
// Kept merge-order-independent: suppressed while present, no stale error once SL-6 lands.
const TRANSITION_ALLOW = new Set([
  'superseded|contrib/opus/LOOP.md|R451',
  'range|contrib/opus/LOOP.md|R254 to R268',
  'superseded|.claude/rules/ships.md|R451',
]);

function readIf(root, rel) {
  const full = path.join(root, rel);
  return fs.existsSync(full) ? fs.readFileSync(full, 'utf8') : null;
}

// The scanned documents: the entry documents, LOOP, every playbook, and every .claude/rules doc (Refs #4225).
function docFiles(root) {
  const out = [];
  for (const f of ['docs/RULEBOOK.md', 'HANDOFF.md', 'AGENTS.md', 'CLAUDE.md', 'contrib/opus/LOOP.md']) {
    if (fs.existsSync(path.join(root, f))) out.push(f);
  }
  for (const dir of ['docs/playbooks', '.claude/rules']) {
    const full = path.join(root, dir);
    if (fs.existsSync(full)) {
      for (const name of fs.readdirSync(full).filter(n => /\.md$/i.test(n)).sort()) {
        out.push(dir + '/' + name);
      }
    }
  }
  return out;
}

function handoffSection0(text) {
  const start = /^## 0\.[^\r\n]*\r?\n/m.exec(text);
  if (!start) return '';
  const rest = text.slice(start.index + start[0].length);
  const next = /^## /m.exec(rest);
  return next ? rest.slice(0, next.index) : rest;
}

function scanCitations(root, rows) {
  const fails = [];
  const cited = new Set();
  const seen = new Set();
  for (const file of docFiles(root)) {
    const text = readIf(root, file);
    if (text === null) continue;
    const lines = text.split(/\r?\n/);
    for (let i = 0; i < lines.length; i++) {
      const line = lines[i];
      for (const m of line.matchAll(/\bR(\d+)\b/g)) {
        const id = 'R' + m[1];
        cited.add(id);
        const lineNo = i + 1;
        const dedupe = file + '|' + lineNo + '|' + id;
        if (seen.has(dedupe)) continue;
        seen.add(dedupe);
        const row = rows.get(id);
        if (!row) {
          fails.push({
            check: 'missing', file, line: lineNo, id,
            key: 'missing|' + file + '|' + id,
            message: file + ':' + lineNo + ' cites ' + id + ', which has no file at ' + RULINGS + '/' + id + '.md',
          });
          continue;
        }
        if (row.superseded && !/supersed/i.test(line)) {
          fails.push({
            check: 'superseded', file, line: lineNo, id,
            key: 'superseded|' + file + '|' + id,
            message: file + ':' + lineNo + ' cites ' + id + ', whose FINDINGS status says SUPERSEDED ('
              + row.status.slice(0, 60) + '); cite the live row or say superseded on the line',
          });
        }
      }
    }
  }
  return { fails, cited };
}

const RANGE_PATTERNS = [
  /\bR\d+\s*(?:to|through)\s*R\d+\b/gi,
  /\bR\d+\s*-\s*R\d+\b/g,
];

function scanRanges(root) {
  const fails = [];
  for (const file of docFiles(root)) {
    const text = readIf(root, file);
    if (text === null) continue;
    const lines = text.split(/\r?\n/);
    for (let i = 0; i < lines.length; i++) {
      const line = lines[i];
      for (const re of RANGE_PATTERNS) {
        re.lastIndex = 0;
        let m;
        while ((m = re.exec(line))) {
          const range = m[0].replace(/\s+/g, ' ');
          const key = 'range|' + file + '|' + range;
          if (fails.some(f => f.key === key && f.line === i + 1)) continue;
          fails.push({
            check: 'range', file, line: i + 1, id: range,
            key,
            message: file + ':' + (i + 1) + ' names the ruling range "' + range
              + '"; name one ruling or point at the FINDINGS rows instead',
          });
        }
      }
    }
  }
  return fails;
}

function hasEnforcement(line) {
  if (/\bEnforced by:[ \t]*`?[\w./-]*\w/i.test(line) || /\bCode:[ \t]*#[1-9]\d*\b/i.test(line)) return true;
  return [...line.matchAll(/\bExpires:[ \t]*(\d{4}-\d{2}-\d{2})(?![\w-])/gi)]
    .some(([, day]) => new Date(day + 'T00:00:00Z').toJSON()?.slice(0, 10) === day);
}

// Check 5: a row names where it landed, or says it was a one-off. New process rules need more than a landing.
function scanLandings(root, rows, tip) {
  const { exists } = require('./sparse_check_inputs')(root, tip);
  const fails = [];
  let checked = 0;
  for (const { id, number, file, line } of rows) {
    if (number < LANDING_FROM) continue;
    checked++;
    const oneOff = /one-off job decision/i.test(line);
    const landed = /landed in ([^|]*)/i.exec(line);
    const paths = landed ? [...landed[1].matchAll(/[\w./-]+\.(?:md|js|ps1|bat|yml|gd|py|json)\b/g)].map(p => p[0]) : [];
    // A ruling that also records a one-off pick still needs enforcement for the rule it lands.
    if (number >= PROCESS_FROM && (!oneOff || paths.length > 0) && !hasEnforcement(line)) {
      fails.push({
        check: 'enforcement', file, line: 1, id,
        key: 'enforcement|' + id,
        message: file + ':1: ' + id
          + ' names no process enforcer or expiry; add "Enforced by: <path or test>", "Code: #<issue>" or "Expires: yyyy-mm-dd" (issue 2789)',
      });
    }
    if (oneOff || paths.some(p => exists(path.join(root, p)))) continue;
    const why = paths.length
      ? 'its "landed in" path (' + paths.join(', ') + ') is not a file in the repo'
      : 'it names no document it landed in';
    fails.push({
      check: 'landing', file, line: 1, id,
      key: 'landing|' + id,
      message: file + ':1: ' + why
        + '; add "landed in <repo path>" or "one-off job decision" (issue 890)',
    });
  }
  return { fails, checked };
}

function buildReports(root, latestCount) {
  const reports = [];
  const handoff = readIf(root, 'HANDOFF.md');
  const section = handoff === null ? '' : handoffSection0(handoff);
  const handoffLines = section.split(/\r?\n/).filter(l => l.trim()).length;
  reports.push({
    name: 'handoff-section-0',
    value: handoffLines,
    target: HANDOFF_TARGET,
    ok: handoffLines <= HANDOFF_TARGET,
    text: 'HANDOFF section 0 holds ' + handoffLines + ' lines (target about ' + HANDOFF_TARGET + ', one page)',
  });
  const shown = Math.min(latestCount, LATEST_LIMIT);
  reports.push({
    name: 'loop-latest',
    value: shown,
    total: latestCount,
    text: 'LOOP.md view shows ' + shown + ' of ' + latestCount + ' LATEST lines',
  });
  return reports;
}

// Pure lint of one root. No baseline is applied here, so the fixtures see every hit.
function lint(root, tip) {
  const fails = [];
  const setup = (file, message) => fails.push({ check: 'setup', file, line: 0, id: '', key: 'setup|' + file, message });
  let rulings = [];
  let latestCount = 0;
  try {
    rulings = readRulings(root);
    if (!rulings.length) setup(RULINGS, RULINGS + ' has no ruling files');
  } catch (error) { setup(RULINGS, error.message); }
  try {
    readLoopTemplate(root);
    latestCount = readLatest(root).length;
  } catch (error) { setup(LATEST, error.message); }
  const rows = new Map(rulings.map(row => [row.id, row]));
  if (docFiles(root).length === 0) {
    fails.push({
      check: 'setup', file: '(documents)', line: 0, id: '',
      key: 'setup|docs', message: 'no scanned documents were found; check docFiles()',
    });
  }
  const landings = scanLandings(root, rulings, tip);
  for (const f of landings.fails) fails.push(f);
  const cites = scanCitations(root, rows);
  for (const f of cites.fails) fails.push(f);
  for (const f of scanRanges(root)) fails.push(f);
  return {
    fails,
    cited: cites.cited,
    rowCount: rows.size,
    landingRows: landings.checked,
    reports: buildReports(root, latestCount),
  };
}

// A real run moves baselined hits to KNOWN. A KNOWN_BASELINE key that no longer fires is an error,
// so a fixed item cannot stay silently hidden. TRANSITION_ALLOW handles cross-PR handoffs cleanly
// regardless of merge order without weakening stale-baseline enforcement on KNOWN_BASELINE.
function applyBaseline(result) {
  const allowed = new Set(KNOWN_BASELINE);
  const known = [];
  const unexpected = [];
  const fired = new Set();
  for (const f of result.fails) {
    if (allowed.has(f.key)) {
      known.push(f);
      fired.add(f.key);
    } else if (TRANSITION_ALLOW.has(f.key)) {
      known.push(f);
    } else {
      unexpected.push(f);
    }
  }
  const stale = KNOWN_BASELINE.filter(k => !fired.has(k));
  return { known, unexpected, stale };
}

function hasFail(result, check) {
  return result.fails.some(f => f.check === check);
}

function runSelfTest() {
  let checks = 0;
  let bad = 0;
  const assert = (id, ok, detail) => {
    checks++;
    if (ok) {
      console.log('PASS ' + id);
    } else {
      bad++;
      console.log('FAIL ' + id + ': ' + detail);
    }
  };
  const good = lint(path.join(FIXTURES, 'good'));
  const planted = lint(path.join(FIXTURES, 'bad'));

  assert('fixture check 1 fires on a missing ruling id',
    hasFail(planted, 'missing'), 'the bad fixture cites R999 but no missing-id FAIL was reported');
  assert('fixture check 1 stays quiet on a good file',
    !hasFail(good, 'missing'), 'the good fixture reported a missing ruling id');

  assert('fixture check 2 fires on a superseded citation',
    hasFail(planted, 'superseded'), 'the bad fixture cites the superseded R2 without the word superseded');
  assert('fixture check 2 stays quiet on a good file',
    !hasFail(good, 'superseded'), 'the good fixture reported a superseded citation');

  assert('fixture check 3 fires on a ruling range',
    hasFail(planted, 'range'), 'the bad fixture names the range R1 to R3');
  assert('fixture check 3 stays quiet on a good file',
    !hasFail(good, 'range'), 'the good fixture reported a ruling range');

  const landing = planted.fails.filter(f => f.check === 'landing').map(f => f.id).sort().join(',');
  assert('fixture check 5 fires on rows with no landing document or a missing path',
    landing === 'R281,R283', 'expected R281 (nothing named) and R283 (missing path), got "' + landing + '"');
  assert('fixture check 5 stays quiet on a landed row and a one-off row',
    !hasFail(good, 'landing'), 'the good fixture reported a landing failure');

  const enforcement = planted.fails.filter(f => f.check === 'enforcement').map(f => f.id).join(',');
  assert('fixture check 5 rejects missing or invalid enforcement on new process rules',
    enforcement === 'R537,R538,R539', 'expected R537, R538 and R539, got "' + enforcement + '"');
  assert('fixture check 5 accepts all three enforcement markers and leaves old and one-off rulings alone',
    !hasFail(good, 'enforcement'), 'the good fixture reported an enforcement failure');

  const plantedHandoff = planted.reports.find(r => r.name === 'handoff-section-0');
  const goodHandoff = good.reports.find(r => r.name === 'handoff-section-0');
  assert('fixture check 4 reports the HANDOFF section 0 count without failing',
    plantedHandoff && !plantedHandoff.ok && goodHandoff && goodHandoff.ok
      && !hasFail(planted, 'report') && !hasFail(good, 'report'),
    'expected an oversized HANDOFF section 0 in the bad fixture and a small one in the good fixture');

  const plantedLoop = planted.reports.find(r => r.name === 'loop-latest');
  const goodLoop = good.reports.find(r => r.name === 'loop-latest');
  assert('fixture check 4 counts bulleted and unbulleted LATEST files and bounds the view',
    plantedLoop.total > LATEST_LIMIT && plantedLoop.value === LATEST_LIMIT && goodLoop.value === goodLoop.total,
    'expected older LATEST entries to remain in the source but fall off the view');

  // Refs #4225: prove .claude/rules/*.md, CLAUDE.md and contrib/opus/LOOP.md are scanned.
  const extraRoot = fs.mkdtempSync(path.join(os.tmpdir(), 'memory-lint-extra-'));
  try {
    fs.cpSync(path.join(FIXTURES, 'good'), extraRoot, { recursive: true });
    const put = (rel, text) => {
      const target = path.join(extraRoot, rel);
      fs.mkdirSync(path.dirname(target), { recursive: true });
      fs.writeFileSync(target, text, 'utf8');
    };
    put('CLAUDE.md', 'See R998.\n');
    put('.claude/rules/sample.md', 'See R997 and stale R2.\n');
    put('contrib/opus/LOOP.md', '<!-- latest -->\nOld history R1 to R3.\n');
    const scanned = docFiles(extraRoot);
    assert('docFiles includes CLAUDE.md, contrib/opus/LOOP.md and .claude/rules/*.md',
      scanned.includes('CLAUDE.md') && scanned.includes('contrib/opus/LOOP.md') && scanned.includes('.claude/rules/sample.md'),
      'got: ' + scanned.join(', '));
    const extraBad = lint(extraRoot);
    const keys = new Set(extraBad.fails.map(f => f.key));
    assert('extended docFiles catches missing, superseded and range hits in CLAUDE.md, LOOP.md and .claude/rules/*.md',
      keys.has('missing|CLAUDE.md|R998') &&
      keys.has('missing|.claude/rules/sample.md|R997') &&
      keys.has('superseded|.claude/rules/sample.md|R2') &&
      keys.has('range|contrib/opus/LOOP.md|R1 to R3'),
      'got keys: ' + [...keys].join(', '));
    put('CLAUDE.md', 'See R1.\n');
    put('.claude/rules/sample.md', 'See R1 and superseded R2.\n');
    put('contrib/opus/LOOP.md', '<!-- latest -->\nSee R1.\n');
    const extraGood = lint(extraRoot);
    assert('extended docFiles stays quiet on clean CLAUDE.md, LOOP.md and .claude/rules/*.md',
      extraGood.fails.length === 0,
      'unexpected fails: ' + extraGood.fails.map(f => f.key).join(', '));
  } finally {
    fs.rmSync(extraRoot, { recursive: true, force: true, maxRetries: 3 });
  }

  const postSl6 = applyBaseline({ fails: [] });
  assert('TRANSITION_ALLOW does not produce stale failures once SL-6 clears those hits',
    postSl6.stale.length === 0 && postSl6.unexpected.length === 0,
    'got stale=' + postSl6.stale.join(',') + ' unexpected=' + postSl6.unexpected.length);

  return { checks, bad };
}

function main() {
  const self = runSelfTest();

  const result = lint(ROOT, process.env.VS_BOARD_TIP);
  const { known, unexpected, stale } = applyBaseline(result);

  for (const f of known) console.log('KNOWN ' + f.message);
  for (const r of result.reports) console.log('NOTE ' + r.text);

  const problems = unexpected.length + stale.length;
  for (const f of unexpected) console.log('FAIL ' + f.message);
  for (const k of stale) {
    console.log('FAIL the baseline entry "' + k + '" no longer fires; take it off KNOWN_BASELINE');
  }

  if (self.bad || problems) {
    const parts = [];
    if (self.bad) parts.push(self.bad + ' of ' + self.checks + ' self-test assertions failed');
    if (problems) parts.push(problems + ' ruling memory problem(s) outside the baseline');
    console.log('FAIL: ' + parts.join(' and '));
    process.exitCode = 1;
    return;
  }

  const handoff = result.reports.find(r => r.name === 'handoff-section-0');
  const loop = result.reports.find(r => r.name === 'loop-latest');
  console.log('PASS: ' + result.cited.size + ' cited ruling ids all have a file in ' + RULINGS + '; '
    + result.landingRows + ' rows from R' + LANDING_FROM + ' on name where they landed; '
    + known.length + ' known baseline item(s); ' + self.checks + ' fixture assertions pass; '
    + 'HANDOFF section 0 ' + handoff.value + ' lines (target about ' + handoff.target + '); '
    + loop.text);
}

if (require.main === module) {
  main();
}

// FINDINGS rows can name any tracked file as a landing, so deleting any path can change the verdict.
module.exports = { lint, applyBaseline, handoffSection0, docFiles, KNOWN_BASELINE, inputGlobs: ['**'] };
