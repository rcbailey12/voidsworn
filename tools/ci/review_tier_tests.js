'use strict';
// Issue 5347 (Bundle A3a): dedicated verification suite for review_tier.js, pr_preflight.js,
// PR-wide chairAllowsSize waivers, Bucket C preservation, and facts.json cleanup.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { execFileSync } = require('node:child_process');

const ROOT = path.resolve(__dirname, '../..');
const { MAX_SOURCE, WARN_SOURCE, classifyDiff } = require('./review_tier');
const { REPO, preflight } = require('./pr_preflight');
const { chairAllowsSize, round4ChairGate, dispatchSeats } = require('../pc/review_verdict');

const file = (name, extra = {}) => ({ path: name, status: 'M', oldMode: '100644', newMode: '100644', added: 1, deleted: 1, ...extra });
const fresh = (name, added = 5, extra = {}) => file(name, { status: 'A', oldMode: '000000', added, deleted: 0, ...extra });
const gone = (name, extra = {}) => file(name, { status: 'D', oldMode: '100644', newMode: '000000', added: 0, deleted: 10, ...extra });

// 1. R603 added-source cap: 1000 cap, 500 non-blocking warning, ship/kit/manifest exemptions.
assert.equal(WARN_SOURCE, 500);
assert.equal(MAX_SOURCE, 1000);
{
  const r500 = classifyDiff([fresh('godot/ui/a.gd', 500)]);
  assert.equal(r500.tier, '1');
  assert.equal(r500.added_source_lines, 500);
  assert.deepEqual(r500.warnings, []);

  const r501 = classifyDiff([fresh('godot/ui/a.gd', 501)]);
  assert.equal(r501.tier, '1');
  assert.equal(r501.seats, 1);
  assert.equal(r501.warnings.length, 1);
  assert.match(r501.warnings[0], /501 added source lines.*500/);

  const r1000 = classifyDiff([fresh('godot/ui/a.gd', 1000)]);
  assert.equal(r1000.tier, '1');
  assert.equal(r1000.seats, 1);
  assert.equal(r1000.warnings.length, 1);

  const r1001 = classifyDiff([fresh('godot/ui/a.gd', 1001)]);
  assert.equal(r1001.tier, '2');
  assert.equal(r1001.seats, 2);
  assert.match(r1001.reasons.join('\n'), /1001 added source lines, over the 1000/);

  const exemptFiles = [
    fresh('tools/blender/build_sheets/ships/corsair_A16.py', 900),
    fresh('tools/blender/kits/hullbreakers/parts.py', 800),
    fresh('godot/audio/cues.json', 700, { after: '{}' }),
    fresh('godot/audio/clips/gun_shot.json', 600, { after: '{}' }),
    fresh('tools/data/tables.json', 500, { after: '{}' }),
    fresh('godot/ui/a.gd', 40),
  ];
  const exemptRes = classifyDiff(exemptFiles);
  assert.equal(exemptRes.tier, '1');
  assert.equal(exemptRes.added_source_lines, 40);
  assert.deepEqual(exemptRes.warnings, []);

  // godot/rules/data/tables.json is exempt from source line counting, yet MUST remain Tier 2 by path.
  const rulesTables = classifyDiff([file('godot/rules/data/tables.json', { added: 1500, deleted: 0 })]);
  assert.equal(rulesTables.tier, '2');
  assert.equal(rulesTables.added_source_lines, 0);
}

// 2. Non-Bucket-C deletions stay at their path tier; Bucket C deletions stay Tier 2.
{
  assert.equal(classifyDiff([gone('docs/notes.md')]).tier, '0A');
  assert.equal(classifyDiff([gone('godot/fx/test/old_check.gd')]).tier, '0B');
  assert.equal(classifyDiff([gone('godot/ui/old_panel.gd')]).tier, '1');
  assert.equal(classifyDiff([gone('godot/audio/old_clip.json')]).tier, '1');

  for (const bucketC of [
    'godot/rules/rules.gd',
    'godot/rules/test/odds_test.gd',
    'godot/campaign/campaign.gd',
    'godot/campaign/test/parity_test.gd',
    'godot/ui/save_menu.gd',
    'godot/campaign/test/save_check.gd',
    'tools/ci/pr_preflight.js',
    'tools/ci/gd_graph.js',
    '.github/workflows/checks.yml',
    'tools/pc/review_verdict.js',
    'godot/scenes/battle/battle.gd',
  ]) {
    assert.equal(classifyDiff([gone(bucketC)]).tier, '2', 'deleted Bucket C path stays Tier 2: ' + bucketC);
  }
}

// 3. Bucket C edits/adds stay Tier 2; issue % 10 === 0 does NOT auto-escalate Tier 1.
{
  for (const bucketC of [
    'godot/rules/rules.gd',
    'godot/rules/data/tables.json',
    'godot/campaign/campaign.gd',
    'godot/campaign/data/campaign_tables.json',
    'godot/ui/save_menu.gd',
    'tools/ci/review_tier.js',
    'tools/ci/pr_preflight.js',
    '.github/workflows/checks.yml',
    'tools/pc/review_verdict.js',
  ]) {
    const res = classifyDiff([file(bucketC)]);
    assert.equal(res.tier, '2', 'Bucket C edit stays Tier 2: ' + bucketC);
    assert.equal(res.seats, 2);
  }
  for (const issue of [10, 20, 4740, 5340, 5347]) {
    const res = classifyDiff([file('godot/ui/panel.gd')], { issue });
    assert.equal(res.tier, '1', 'Tier 1 stays Tier 1 for issue ' + issue);
    assert.equal(res.seats, 1, 'no 10% audit sample for issue ' + issue);
    assert.equal(res.audit_sample, false);
  }
}

// 4. PR-wide Chair size waivers survive follow-up head moves, and pr=<N> validates strictly against the PR number.
{
  const sha1 = '1'.repeat(40);
  const sha2 = '2'.repeat(40);
  const owner = body => ({ user: { login: 'rcbailey12' }, created_at: '2026-12-30T00:00:00Z', body });
  assert.equal(chairAllowsSize([owner('Waived.\n\n<!-- vs-chair action=allow_size -->')], sha2, 5351), true);
  assert.equal(chairAllowsSize([owner(`Waived at R1.\n\n<!-- vs-chair action=allow_size at=${sha1} -->`)], sha2, 5351), true);
  assert.equal(chairAllowsSize([owner('Waived.\n\n<!-- vs-chair action=allow_size pr=5351 -->')], sha2, 5351), true);
  assert.equal(chairAllowsSize([owner('Waived.\n\n<!-- vs-chair action=allow_size pr=999 -->')], sha2, 5351), false);
  assert.equal(chairAllowsSize([owner('Waived.\n\n<!-- vs-chair action=allow_size pr=5351 -->')], sha2), false);
  assert.equal(chairAllowsSize([owner('<!-- vs-chair action=allow_size at=1234567 -->')], sha2, 5351), false);
  assert.equal(chairAllowsSize([owner('<!-- vs-chair action=allow_size at=SHA -->')], sha2, 5351), false);
  assert.equal(chairAllowsSize([owner('```\n<!-- vs-chair action=allow_size -->\n```')], sha2, 5351), false);
  assert.equal(chairAllowsSize([{ user: { login: 'other' }, created_at: '2026-12-30T00:00:00Z', body: '<!-- vs-chair action=allow_size -->' }], sha2, 5351), false);
}

// 5. End-to-end pr_preflight check: >500 warn, >1000 PR-wide waiver across SHA move, Round 3+ telemetry vs explicit hold.
{
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'review-tier-a3a-'));
  const cwd = path.join(tmp, 'clone');
  const env = { ...process.env };
  for (const k of Object.keys(env)) if (/^GIT_/i.test(k)) delete env[k];
  const git = (...args) => execFileSync('git', args, { cwd, env, encoding: 'utf8', windowsHide: true, stdio: ['ignore', 'pipe', 'pipe'] }).trim();
  const put = (rel, text) => {
    const full = path.join(cwd, rel);
    fs.mkdirSync(path.dirname(full), { recursive: true });
    fs.writeFileSync(full, text);
  };
  try {
    fs.mkdirSync(cwd);
    git('init', '-q');
    git('config', 'user.name', 'Fixture');
    git('config', 'user.email', 'fixture@example.invalid');
    git('config', 'core.autocrlf', 'false');
    git('init', '-q', '--bare', path.join(tmp, 'origin.git'));
    git('remote', 'add', 'origin', path.join(tmp, 'origin.git'));
    const commit = msg => { git('add', '-A'); git('commit', '-qm', msg); return git('rev-parse', 'HEAD'); };
    put('godot/ui/a.gd', 'extends Node\n');
    const rootSha = commit('root');
    git('push', '-q', '-f', 'origin', `${rootSha}:refs/heads/main`);

    const makeBranch = (name, files) => {
      git('checkout', '-q', '--detach', rootSha);
      for (const [rel, text] of Object.entries(files)) put(rel, text);
      const sha = commit('work (Refs #5347)');
      git('push', '-q', '-f', 'origin', `${sha}:refs/heads/${name}`);
      return sha;
    };
    const lines = n => 'var x = 1\n'.repeat(n);
    const ref = 'neon/issue-5347';
    const warnSha = makeBranch(ref, { 'godot/ui/b.gd': lines(600) });
    const bigSha1 = makeBranch(ref, { 'godot/ui/b.gd': lines(1005) });
    const bigSha2 = makeBranch(ref, { 'godot/ui/b.gd': lines(1008) });

    const runPreflight = (sha, comments = []) => {
      const gh = argv => {
        const route = argv[3];
        if (route === `repos/${REPO}/pulls/99`) {
          return JSON.stringify({
            state: 'open',
            body: '<!-- kept on refresh: notes and evidence below -->\nRefs #5347\n',
            base: { ref: 'main' },
            head: { ref, sha, repo: { full_name: REPO } },
          });
        }
        if (route === `repos/${REPO}/issues/99/comments?per_page=100`) return JSON.stringify([comments]);
        if (route === `repos/${REPO}/pulls/99/reviews?per_page=100`) return JSON.stringify([[]]);
        if (route === `repos/${REPO}/issues/5347`) return JSON.stringify({ body: 'Deliver to: godot/ui/' });
        if (route.includes('/workflows/checks.yml/runs?head_sha=' + sha)) {
          return JSON.stringify({ workflow_runs: [{ id: 1, run_attempt: 1, head_sha: sha, status: 'completed', conclusion: 'success' }] });
        }
        if (route.endsWith('/actions/runs/1/attempts/1/jobs?per_page=100')) {
          return JSON.stringify([{ jobs: [{ name: 'All checks', head_sha: sha, status: 'completed', conclusion: 'success' }] }]);
        }
        throw new Error('unexpected route ' + route);
      };
      return preflight({ pr: '99' }, { cwd, gh, lint: () => '' });
    };

    // 600 added source lines: non-blocking warning, preflight passes.
    git('push', '-q', '-f', 'origin', `${warnSha}:refs/heads/${ref}`);
    const rWarn = runPreflight(warnSha);
    assert.equal(rWarn.ok, true);
    assert.match(rWarn.rows.find(r => r.name === 'source size').detail, /^WARN: 600 added source lines/);

    // 1008 added source lines with legacy allow_size from bigSha1: passes at bigSha2!
    git('push', '-q', '-f', 'origin', `${bigSha2}:refs/heads/${ref}`);
    const rNoWaiver = runPreflight(bigSha2);
    assert.equal(rNoWaiver.ok, false);
    assert.equal(rNoWaiver.rows.find(r => r.name === 'source size').ok, false);

    const waiverAtOldHead = {
      user: { login: 'rcbailey12' },
      created_at: '2026-12-30T00:00:00Z',
      body: `Chair size waiver.\n\n<!-- vs-chair action=allow_size at=${bigSha1} -->`,
    };
    const rWaived = runPreflight(bigSha2, [waiverAtOldHead]);
    assert.equal(rWaived.ok, true, JSON.stringify(rWaived.rows));

    // Wrong pr=<N> tag must be rejected on PR 99, while pr=99 passes.
    const wrongPrWaiver = {
      user: { login: 'rcbailey12' },
      created_at: '2026-12-30T00:00:00Z',
      body: 'Wrong PR.\n\n<!-- vs-chair action=allow_size pr=999 -->',
    };
    assert.equal(runPreflight(bigSha2, [wrongPrWaiver]).rows.find(r => r.name === 'source size').ok, false);
    const rightPrWaiver = {
      user: { login: 'rcbailey12' },
      created_at: '2026-12-30T00:00:00Z',
      body: 'Right PR.\n\n<!-- vs-chair action=allow_size pr=99 -->',
    };
    assert.equal(runPreflight(bigSha2, [rightPrWaiver]).ok, true);

    // Round 3/4 FIX FIRST does NOT hard-fail pr_preflight or dispatchSeats (telemetry only), while explicit action=hold DOES fail both.
    const r3Comments = [1, 2, 3].map(n => ({
      user: { login: 'rcbailey12' },
      created_at: `2026-12-30T0${n}:00:00Z`,
      body: `Astra blind review R${n}: FIX FIRST at ${String(n).repeat(40)}`,
    }));
    const rRound3 = runPreflight(bigSha2, [waiverAtOldHead, ...r3Comments]);
    assert.equal(rRound3.ok, true);
    assert.match(rRound3.rows.find(r => r.name === 'review rounds').detail, /^INFO: 3 round\(s\) ended in FIX FIRST/);
    assert.deepEqual(rRound3.dispatch.seats, ['codex']);
    assert.deepEqual(dispatchSeats({ comments: r3Comments, sha: bigSha2, ref, pr: 99 }).seats, ['codex']);
    assert.equal(round4ChairGate(r3Comments, [], bigSha2).failing, true);

    const rHeld = runPreflight(bigSha2, [waiverAtOldHead, ...r3Comments, {
      user: { login: 'rcbailey12' },
      created_at: '2026-12-30T05:00:00Z',
      body: `Hold.\n\n<!-- vs-chair action=hold round=3 at=${bigSha2} -->`,
    }]);
    assert.equal(rHeld.ok, false);
    assert.equal(rHeld.rows.find(r => r.name === 'review rounds').ok, false);
    assert.deepEqual(rHeld.dispatch.seats, []);
  } finally {
    fs.rmSync(tmp, { recursive: true, force: true, maxRetries: 3 });
  }
}

// 6. facts.json stale overrides removed cleanly.
{
  const facts = JSON.parse(fs.readFileSync(path.join(ROOT, 'tools/pc/facts.json'), 'utf8'));
  assert.equal('defaultCount' in facts.review, false, 'stale defaultCount removed from facts.json');
  assert.equal('maxRounds' in facts.review, false, 'stale maxRounds removed from facts.json');
  assert.equal('opusQuotaException' in facts.review, false, 'expired opusQuotaException removed from facts.json');
}

console.log('PASS tools/ci/review_tier_tests: Bundle A3a cap/warn/exemptions, PR-wide waivers, deletions, Bucket C preservation, Round 3 telemetry, facts.json');
