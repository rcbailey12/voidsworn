'use strict';
// Issue 4737 (R602): tools/ci/review_tier.js. Tiers by file, story text, one constant, the sizes, the audit sample, random diffs
// against labels typed here, real Git in one TEMP repository, and planted faults that must each fail. No network, no Godot.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const Module = require('node:module');
const { execFileSync, spawnSync } = require('node:child_process');

const ROOT = path.resolve(__dirname, '../../..');
const CLI = path.join(ROOT, 'tools/ci/review_tier.js');
const source = fs.readFileSync(CLI, 'utf8');
const load = text => { const m = new Module(CLI); m.filename = CLI; m._compile(text, CLI); return m.exports; };

// One changed file as Git reports it.
const file = (name, extra = {}) => ({ path: name, status: 'M', oldMode: '100644', newMode: '100644', added: 1, deleted: 1, ...extra });
const gone = name => file(name, { status: 'D', newMode: '000000', added: 0, deleted: 9 });
const fresh = (name, added = 5) => file(name, { status: 'A', oldMode: '000000', added, deleted: 0 });
const picture = name => file(name, { added: null, deleted: null });
const line = (name, before, after) => file(name, { before, after, deleted: before.split('\n').length === after.split('\n').length ? 1 : 0 });

const ARC = 'godot/story/data/arcs/eclipse.json';
const arc = fs.readFileSync(path.join(ROOT, ARC), 'utf8');
// Edit a parsed copy, given as (file, beat 1, beat 2). The committed files are written the same way, so only the edit differs.
const edited = change => { const data = JSON.parse(arc); change(data, data.beats[1].A, data.beats[2].A); return JSON.stringify(data, null, 2) + '\n'; };
const story = after => file(ARC, { before: arc, after });

// Typed by hand from issue 4737, never from the script.
const TIER_2 = ['godot/rules/rules.gd', 'godot/rules/battle_api.gd', 'godot/rules/ai_new.gd', 'godot/rules/data/tables.json', 'godot/scenes/battle/battle.gd',
  'godot/campaign/campaign.gd', 'godot/campaign/data/campaign_tables.json', 'godot/main/main.gd', 'godot/main/campaign_host.gd', 'godot/story/career.gd',
  'godot/ui/campaign/map3d.gd', 'godot/ui/theme/t3_kit.gd', 'godot/ui/campaign/campaign_ui.gd', 'godot/ui/save_menu.gd', 'godot/campaign/test/save_test.gd',
  'godot/ui/theme/old_migration.gd', 'tools/pc/migrate_slots.js', '.github/workflows/checks.yml', '.github/workflows/new.yml', 'tools/ci/plan.js',
  'tools/ci/select_checks.js', 'tools/ci/pr_preflight.js', 'tools/ci/rebase_equiv.js', 'tools/ci/docs_only.js', 'tools/ci/import_shadow.js',
  'tools/ci/review_tier.js', 'tools/pc/review_verdict.js', 'tools/pc/janitor.ps1', 'tools/pc/janitor_relay2_retention.ps1',
  'SECURITY.md', 't3.json', '.worktreeinclude', '.claude/hooks/guard.js', '.claude/settings.json', '.github/actions/setup-godot/action.yml',
  'tools/ci/big_files.js', 'tools/ci/big_files_allowlist.json', 'tools/ci/late_pr_retry.js', 'tools/ci/pr_dedup.js',
  'tools/ci/run_local_godot_check.ps1', 'tools/ci/standing_seconds.json', 'tools/ci/requirements.txt',
  ...['openai_api', 'claude_api', 'elevenlabs_api', 'kimi_code'].map(s => 'tools/pc/' + s + '_key' + '.bat'),
  'tools/pc/gpu_queue.js', 'tools/pc/queue_1202.ps1', 'tools/pc/autostart_on.bat', 'tools/pc/watcher.bat',
  'tools/pc/waiter_loop.ps1', 'tools/pc/board_events.ps1', 'tools/pc/runner_common.ps1', 'tools/pc/gpu_slots.js',
  'tools/pc/key_prompt_guard.ps1', 'tools/pc/t3_worktree_setup.ps1', 'tools/pc/work_issue.ps1', 'tools/pc/jobs/opus_job_head.bat'];
// Gates of the same kind and what they run or read, then files that no rule places.
const GATES = ['tools/ci/pre_push_lint.js', 'tools/ci/pr_checks.js', 'tools/ci/tier_floor.js', 'tools/ci/godot_registry.js', 'tools/ci/select_local_checks.js',
  'contrib/opus/tools/run_all_checks.js', 'contrib/opus/tools/ci_diff_base.js', 'contrib/opus/tools/sparse_check_inputs.js', 'tools/ci/campaign_checks.sh',
  'tools/ci/import_shadow.sh', 'tools/ci/prepare_godot.sh', 'tools/ci/prepare_tree.sh', 'tools/ci/new/runner.sh', 'tools/pc/jobs/where_ryan_plays_sheets.py'];
const UNKNOWN = ['godot/tools/ci/godot_checks.txt', 'godot/tools/ci/run_checks.sh', 'godot/campaign/test/run_campaign_checks.sh', 'godot/project.godot', 'godot/campaign/campaign_view.gd', 'godot/scenes/battle/hud_host.gd',
  'godot/main/export_ship_check.gd', 'godot/story/data/voices.json', 'godot/rules/sim/run.gd', 'battle.js', '.gitattributes',
  'contrib/muse/tool.js', 'godot/ui/thing.exe', 'godot/ui/noextension', 'docs/ship_pipeline/build_sheets/a/checks.json', 'docs/a\\b.md', 'docs/a\nb.md'];
const TIER_1 = ['godot/ui/battle/ledger.gd', 'godot/fx/fx.gd', 'godot/fx/glow.gdshader', 'godot/audio/sfx.gd', 'godot/music/mixer.gd', 'godot/render/board.gd',
  'godot/world/sky.gd', 'godot/bench/look_bench.gd', 'godot/bench/look_bench.tscn', 'godot/assets/ships/a4_props.gd', 'tools/blender/kit.py', 'tools/pc/pcsync.sh',
  'tools/pc/jobs/eclipse_642d_proof.py', 'tools/ci/gd_graph.js', 'contrib/opus/tools/waiting_work.js', 'godot/fx/test/pilot_checks.gd',
  'AGENTS.md', 'contrib/opus/LOOP.md', 'contrib/neon/reviews/look.md'];
const TIER_0B = ['godot/fx/test/plume_check.gd', 'godot/rules/test/odds_test.gd', 'godot/ui/campaign/test/desk_check.gd', 'contrib/opus/tools/ui_spec_tests.js',
  'tools/pc/review_verdict_tests.js', 'tools/ci/ui_font_lint.js', 'tools/ci/date_near.js', 'tools/ci/ceilings_guard.js', 'tools/ci/rules_data_audit.js',
  'tools/ci/ui_unused_symbols.js', 'contrib/opus/tools/check_em_dashes.js', 'contrib/opus/tools/job_bat_lint.js'];
const TIER_0A = ['docs/RULEBOOK.md', 'docs/archive/old/notes.md', '.claude/rules/godot-ui.md', '.agents/skills/pr/SKILL.md', '.claude/skills/pr/SKILL.md',
  'contrib/opus/findings/R602.md', 'contrib/opus/loop/2026-12-26T1900Z.md'];
const LEVELS = ['0A', '0B', '1', '2'];

// mulberry32, seeded so that a failure repeats.
function random(seed) {
  return n => { seed = seed + 0x6d2b79f5 | 0; let t = Math.imul(seed ^ seed >>> 15, 1 | seed); t = t + Math.imul(t ^ t >>> 7, 61 | t) ^ t; return ((t ^ t >>> 14) >>> 0) % n; };
}

function battery({ classifyDiff, TIERS }) {
  let cases = 0;
  const is = (name, files, tier, { issue, why, sampled = false } = {}) => {
    const got = classifyDiff(files, { issue }), level = LEVELS.indexOf(tier);
    assert.equal(got.tier, tier, `${name}: ${JSON.stringify(got.reasons.slice(0, 3))}`);
    assert.deepEqual([got.seats, got.audit_sample, got.max_batch, got.pre_audit, got.property_test],
      [level === 3 || sampled ? 2 : level ? 1 : 0, sampled, level === 3 ? 3 : 6, level > 1, level === 3], name);
    if (why) assert.match(got.reasons.join('\n'), why, name);
    cases++;
    return got;
  };

  // ---------- each path alone, and beside a harmless one ----------
  for (const [tier, names] of [['2', TIER_2], ['2', GATES], ['2', UNKNOWN], ['1', TIER_1], ['0B', TIER_0B], ['0A', TIER_0A]]) {
    for (const name of names) {
      is(name, [file(name)], tier);
      is(name + ' beside a document', [fresh('docs/a.md'), file(name)], tier);
    }
  }
  const why = name => classifyDiff([file(name)]).files[0].why;
  for (const name of [...TIER_2, ...GATES]) {
    // A named rule places it, in any capitals, and not the fallback for files nobody knows.
    for (const spelled of [name, name.toUpperCase()]) assert.doesNotMatch(why(spelled), /no rule places|unknown kind/, spelled);
  }
  is('a picture under docs', [picture('docs/shots/a.png')], '1');
  is('game art and sound', [picture('godot/ui/theme/a.png'), picture('godot/audio/a.ogg'), picture('godot/assets/ships/s1.glb')], '1');
  is('bench JSON table', [file('godot/bench/look_moments.json', { before: '{"a":1}\n', after: '{"a":2}\n', added: 2, deleted: 2 })], '1');
  is('broken bench JSON fails closed', [file('godot/bench/look_moments.json', { before: '{"a":1}\n', after: '{"a":', added: 2, deleted: 2 })], '2', { why: /could not be read/ });
  is('bench save probe stays Tier 2', [file('godot/bench/save_probe.gd')], '2', { why: /save or migration/ });

  // ---------- godot_checks.txt: added-only headless rows are Tier 1; any deletion, edit or bypass is Tier 2 ----------
  const CHECKS = 'godot/tools/ci/godot_checks.txt';
  const baseChecks = '# header\nheadless|fx/test/a_check.gd|-|-|first check\nheadless|ui/test/b_check.gd|userdir|-|second check\n';
  const newRow1 = 'headless|ui/test/c_check.gd|-|-|third check';
  const newRow2 = 'headless|bench/test/d_check.gd|userdir|-|fourth check';
  const newRowFix = 'headless|fx/test/e_check.gd|fixture:mk_fix.js|{fixture}|fifth check';
  const checkEdit = (after, extra = {}) => file(CHECKS, { before: baseChecks, after, added: 1, deleted: 0, ...extra });
  is('godot_checks added 1 headless row', [checkEdit(baseChecks + newRow1 + '\n')], '1', { why: /added-only headless row/ });
  is('godot_checks added 2 rows mid-file', [checkEdit('# header\n' + newRow1 + '\nheadless|fx/test/a_check.gd|-|-|first check\n' + newRow2 + '\nheadless|ui/test/b_check.gd|userdir|-|second check\n', { added: 2 })], '1');
  is('godot_checks added fixture row alongside test', [checkEdit(baseChecks + newRowFix + '\n'), fresh('godot/fx/test/e_check.gd', 20)], '1');
  is('godot_checks added row beside rules stays Tier 2', [checkEdit(baseChecks + newRow1 + '\n'), file('godot/rules/rules.gd')], '2');
  for (const [why, change] of [
    ['deletes a row', checkEdit('# header\nheadless|fx/test/a_check.gd|-|-|first check\n', { added: 0, deleted: 1 })],
    ['reports deleted > 0 with added-only body', checkEdit(baseChecks + newRow1 + '\n', { added: 1, deleted: 1 })],
    ['modifies an existing row', checkEdit(baseChecks.replace('first check', 'edited check'), { added: 1, deleted: 1 })],
    ['adds and deletes a row', checkEdit('# header\nheadless|fx/test/a_check.gd|-|-|first check\n' + newRow1 + '\n', { added: 1, deleted: 1 })],
    ['drops trailing row while claiming deleted=0', checkEdit('# header\nheadless|fx/test/a_check.gd|-|-|first check\n' + newRow1 + '\n', { added: 1, deleted: 0 })],
    ['reorders existing rows', checkEdit('# header\nheadless|ui/test/b_check.gd|userdir|-|second check\nheadless|fx/test/a_check.gd|-|-|first check\n' + newRow1 + '\n')],
    ['adds a retired row', checkEdit(baseChecks + 'retired|ui/test/c_check.gd|-|-|skip it\n')],
    ['adds a removed row', checkEdit(baseChecks + 'removed|ui/test/c_check.gd|-|-|gone\n')],
    ['adds a gpu row', checkEdit(baseChecks + 'gpu|ui/test/c_check.gd|-|-|off CI\n')],
    ['adds a step setup row', checkEdit(baseChecks + 'headless|ui/test/c_check.gd|step:fake|-|skip list\n')],
    ['adds a fixture traversal setup row', checkEdit(baseChecks + 'headless|ui/test/c_check.gd|fixture:../evil.js|-|bad\n')],
    ['adds a duplicate script', checkEdit(baseChecks + 'headless|fx/test/a_check.gd|userdir|-|dup\n')],
    ['adds a case-variant duplicate script', checkEdit(baseChecks + 'headless|FX/test/A_check.gd|userdir|-|dup\n')],
    ['adds a save test row', checkEdit(baseChecks + 'headless|campaign/test/save_new_check.gd|-|-|save\n')],
    ['adds a non-test script path', checkEdit(baseChecks + 'headless|ui/not_a_test.gd|-|-|bad\n')],
    ['adds a parent traversal path', checkEdit(baseChecks + 'headless|ui/../test/a_check.gd|-|-|bad\n')],
    ['adds a blank line', checkEdit(baseChecks + '\n')],
    ['adds a comment line', checkEdit(baseChecks + '# sneaky comment\n')],
    ['adds CRLF line ending', checkEdit(baseChecks + newRow1 + '\r\n')],
    ['changes trailing newline', checkEdit(baseChecks + newRow1)],
    ['invalid UTF-8 bytes', checkEdit(Buffer.from(baseChecks + 'headless|ui/test/c_check.gd|-|-|\xff\n', 'latin1'))],
    ['new godot_checks.txt file', file(CHECKS, { status: 'A', oldMode: '000000', after: baseChecks, added: 3, deleted: 0 })],
    ['deleted godot_checks.txt file', gone(CHECKS)],
    ['unread godot_checks.txt', file(CHECKS, { added: 1, deleted: 0 })],
  ]) is('godot_checks Tier 2: ' + why, [change], '2');
  is('a script that Git calls binary', [picture('godot/ui/a.gd')], '2', { why: /binary file of an unknown kind/ });
  is('a document that Git calls binary', [picture('docs/a.md')], '2');
  is('a picture with text in it', [file('docs/a.png')], '2', { why: /unknown kind of file/ });

  // ---------- deletions, renames, links and modes ----------
  // Bundle A3a (issue 5347): deletions outside high-risk Bucket C paths keep their path tier; Bucket C deletions stay Tier 2.
  for (const name of TIER_0A) is('deleted ' + name, [gone(name)], '0A');
  for (const name of ['godot/fx/test/plume_check.gd', 'godot/ui/campaign/test/desk_check.gd', 'contrib/opus/tools/ui_spec_tests.js', 'tools/pc/review_verdict_tests.js', 'contrib/opus/tools/check_em_dashes.js', 'contrib/opus/tools/job_bat_lint.js']) {
    is('deleted ' + name, [gone(name)], '0B');
  }
  for (const name of TIER_1.filter(n => !n.startsWith('tools/ci/'))) is('deleted ' + name, [gone(name)], '1');
  is('deleted isolated json', [gone('godot/audio/old_clip.json')], '1');
  for (const name of ['godot/rules/rules.gd', 'godot/rules/test/odds_test.gd', 'godot/campaign/campaign.gd', 'godot/campaign/test/parity_test.gd',
    'godot/ui/save_menu.gd', 'tools/ci/gd_graph.js', 'tools/ci/ui_font_lint.js', '.github/workflows/checks.yml', 'tools/pc/review_verdict.js',
    'godot/scenes/battle/battle.gd', ARC, CHECKS]) {
    is('deleted Bucket C ' + name, [gone(name)], '2');
  }
  is('a renamed document', [gone('docs/a.md'), fresh('docs/b.md')], '0A');
  is('a deleted link', [file('docs/b.md', { status: 'D', oldMode: '120000', newMode: '000000', added: 0, deleted: 1 })], '2', { why: /a link/ });
  is('a link', [fresh('docs/a.md'), file('docs/b.md', { status: 'A', oldMode: '000000', newMode: '120000' })], '2', { why: /a link/ });
  is('a submodule', [file('docs/b.md', { status: 'A', oldMode: '000000', newMode: '160000' })], '2');
  is('a changed mode', [file('docs/b.md', { newMode: '100755' })], '2', { why: /file mode/ });
  is('a changed type', [file('docs/b.md', { status: 'T', newMode: '120000' })], '2');

  // ---------- sizes ----------
  is('150 lines of documents', [file('docs/a.md', { added: 100, deleted: 50 })], '0A');
  is('151 lines of documents', [file('docs/a.md', { added: 100, deleted: 51 })], '1', { why: /151 changed lines/ });
  is('150 lines over two files', [fresh('docs/a.md', 100), fresh('godot/fx/test/a_check.gd', 50)], '0B');
  is('151 lines over two files', [fresh('docs/a.md', 100), fresh('godot/fx/test/a_check.gd', 51)], '1');
  const at500 = is('500 source lines', [fresh('godot/ui/a.gd', 500)], '1');
  assert.deepEqual(at500.warnings, [], '500 source lines emits no warning');
  const at501 = is('501 source lines warns without escalating', [fresh('godot/ui/a.gd', 501)], '1');
  assert.equal(at501.warnings.length, 1, '501 source lines emits a non-blocking warning');
  is('1000 source lines', [fresh('godot/ui/a.gd', 1000)], '1');
  is('1001 source lines', [fresh('godot/ui/a.gd', 1001)], '2', { why: /1001 added source lines/ });
  is('1001 source lines over three files', [fresh('godot/ui/a.gd', 400), fresh('tools/b.py', 400), fresh('godot/fx/c.gdshader', 201)], '2');
  is('removed lines are not added ones', [file('godot/ui/a.gd', { added: 1000, deleted: 900 })], '1');
  is('a long linter is source', [fresh('tools/ci/new_lint.js', 1001)], '2');
  is('a test folder outside the game hides nothing', [fresh('tools/test/a.js', 1001)], '2');
  const big = is('long tests are not source', [fresh('godot/ui/test/a_check.gd', 2000), fresh('contrib/opus/tools/b_tests.js', 900), fresh('godot/ui/a.gd', 20)], '1');
  assert.deepEqual([big.changed_lines, big.added_source_lines], [2920, 20]);
  // Bundle A3a (issue 5347): ship build sheets, kit scripts, audio manifests, and tables.json are exempt from added_source_lines.
  const exempt = is('ship/kit/audio/table exemptions do not count as source lines', [
    fresh('tools/blender/build_sheets/ships/corsair_A16.py', 900),
    fresh('tools/blender/kits/hullbreakers/parts.py', 800),
    file('godot/audio/cues.json', { status: 'A', oldMode: '000000', added: 700, deleted: 0, after: '{}' }),
    file('godot/audio/clips/gun.json', { status: 'A', oldMode: '000000', added: 600, deleted: 0, after: '{}' }),
    file('tools/data/tables.json', { status: 'A', oldMode: '000000', added: 500, deleted: 0, after: '{}' }),
    fresh('godot/ui/a.gd', 25),
  ], '1');
  assert.equal(exempt.added_source_lines, 25);
  const rulesTable = is('godot/rules/data/tables.json stays Tier 2 by path while exempt from source line count', [
    file('godot/rules/data/tables.json', { added: 1500, deleted: 0 }),
  ], '2', { why: /battle rules/ });
  assert.equal(rulesTable.added_source_lines, 0);

  // ---------- no arbitrary issue % 10 === 0 audit sample ----------
  for (const issue of [10, '4730', 4740, 100, 1, 4737, '4731', 101, undefined, null]) is('unsampled issue ' + issue, [file('godot/ui/a.gd')], '1', { issue });
  is('no sample on tier 0A', [file('docs/a.md')], '0A', { issue: 4740 });
  is('no sample on tier 0B', [file('tools/ci/date_near.js')], '0B', { issue: 4740 });
  is('tier 2 has two seats anyway', [file('godot/rules/rules.gd')], '2', { issue: 4740 });
  for (const issue of ['0', 'x', '', -10, 1.5, '10 ']) is('no issue number: ' + issue, [file('docs/a.md')], '2', { issue, why: /not a number/ });

  // ---------- nothing proved is Tier 2 ----------
  for (const files of [[], null, undefined, 'docs/a.md', [null], [{}], [file('docs/a.md', { added: undefined })], [file('docs/a.md', { added: -1 })], [file('docs/a.md', { added: 0.5 })]]) {
    assert.ok(is('unreadable ' + JSON.stringify(files), files, '2').error);
  }

  // ---------- story text ----------
  assert.equal(edited(() => {}), arc, 'the fixture writes a story file as it is committed');
  const words = {
    'a title': (d, a) => { a.title = 'The Second Frame'; },
    'an opening line': (d, a) => { a.text[0] = a.text[0].replace(/^\w+/, 'Our'); },
    'a line with a condition': (d, a, b) => { b.text.find(part => part.t).t = 'Your crews found a flaw in the keys.'; },
    'a button, its hint and its result': (d, a) => { Object.assign(a.options[0], { l: 'Hold here', s: 'We wait "one" turn.', out: 'The frame holds.' }); },
    'the need of a choice': (d, a, b) => { b.options.find(o => o.need?.say).need.say = 'the frame you kept'; },
    'the charge and the last loss': d => { d.charge = 'Bring the cores home.'; d.prior_loss = 'The last fleet is lost.'; },
  };
  for (const [name, change] of Object.entries(words)) is('story words: ' + name, [story(edited(change))], '0A', { why: /only words changed/ });
  is('story words beside a rule', [story(edited(words['a title'])), file('godot/rules/rules.gd')], '2');
  is('story words in 151 lines', [{ ...story(edited(words['a title'])), added: 76, deleted: 75 }], '1');
  const reward = a => [a.options[0].r, Object.keys(a.options[0].r)[0]];
  const marked = a => [a.text, a.text.findIndex(t => t.includes('{rival}'))];
  const tampers = {
    'an id': (d, a) => { a.id = 'frame'; },
    'a faction': d => { d.fac = 'chorus'; },
    'the arc name': d => { d.arc = 'Another arc'; },
    'the opening hail switch': (d, a, b) => { b.rival_line = 'final'; },
    'a choice key': (d, a) => { a.options[0].k = 'other'; },
    'a flag': (d, a) => { a.options[0].flag = 'other'; },
    'a condition': (d, a, b) => { b.text.find(part => part.if).if = 'lost'; },
    'a needed flag': (d, a, b) => { b.options.find(o => o.need?.flag).need.flag = 'other'; },
    'a reward': (d, a) => { const [r, key] = reward(a); r[key] = 999; },
    'a reward as text': (d, a) => { const [r, key] = reward(a); r[key] = String(r[key]); },
    'a new reward': (d, a) => { a.options[0].r.xp2 = 5; },
    'a removed reward': (d, a) => { const [r, key] = reward(a); delete r[key]; },
    'a renamed key': (d, a) => { a.titel = a.title; delete a.title; },
    'a key renamed in place': d => { d.beats[1].Z = d.beats[1].A; delete d.beats[1].A; },
    'the order of the keys': (d, a) => { const { id } = a; delete a.id; a.id = id; },
    'one more line of text': (d, a) => { a.text.push('More.'); },
    'one line fewer': (d, a) => { a.text.pop(); },
    'one more choice': (d, a) => { a.options.push(a.options[0]); },
    'the order of the choices': (d, a) => { a.options.reverse(); },
    'text turned into a list': (d, a) => { a.title = ['x']; },
    'text turned into a number': (d, a) => { a.title = 5; },
    'an emptied line': (d, a) => { a.text[a.text.findIndex(t => !t.includes('{'))] = ' '; },
    'a filled line': d => { d.prior_win = 'We won before.'; },
    'a removed placeholder': (d, a) => { const [lines, i] = marked(a); lines[i] = lines[i].replace('{rival}', 'He'); },
    'a renamed placeholder': (d, a) => { const [lines, i] = marked(a); lines[i] = lines[i].replace('{rival}', '{his}'); },
    'one more placeholder': (d, a) => { a.title += ' {rival}'; },
    'a broken placeholder': (d, a) => { a.title += ' {rival'; },
    'a markup tag': (d, a) => { a.title = '[b]' + a.title + '[/b]'; },
    'a line break': (d, a) => { a.title = 'The\nFrame'; },
    'the note at the top': d => { d._about = 'x'; },
  };
  for (const [name, change] of Object.entries(tampers)) {
    const after = edited(change);
    assert.notEqual(after, arc, name + ' changes the file');
    is('story tamper: ' + name, [story(after)], '2', { why: /story data, not only words/ });
    is('story tamper with new words: ' + name, [story(edited((...parts) => { change(...parts); parts[0].charge = 'New words.'; }))], '2');
  }
  for (const change of [tampers['one more line of text'], tampers['one line fewer']]) is('a longer or shorter story', [story(edited(change))], '2', { why: /added or removed/ });
  is('a key given twice', [file(ARC, { before: '{"charge":"a","charge":"b"}', after: '{"charge":"a","charge":"c"}' })], '2', { why: /there twice/ });
  is('another spelling of a number', [file(ARC, { before: '{"n":1,"charge":"a"}', after: '{"n":1.0,"charge":"b"}' })], '2');
  is('broken JSON', [story(arc.slice(0, -3))], '2', { why: /could not be read as JSON/ });
  is('bytes that are not UTF-8', [file(ARC, { before: '{"charge":"a"}', after: Buffer.from('{"charge":"\xff"}', 'latin1') })], '2', { why: /could not be read as JSON/ });
  is('a new story file', [file(ARC, { status: 'A', oldMode: '000000', after: arc })], '2');
  is('a story file that was not read', [file(ARC)], '2');

  // ---------- one constant ----------
  const THEME = 'godot/ui/theme/glass_shell.gd', PROJECT = 'godot/project.godot';
  const project = (section, setting = '') => `config_version=5\n\n[application]\nrun/max_fps=0\nconfig/use_custom_user_dir=true\n\n[${section}]\n\nmsaa=2\n${setting}aniso=4\n`;
  const hunter = line(THEME, 'extends Node\nconst HUNTER := Color("#ff6050")\n', 'extends Node\nconst HUNTER := Color("#ff559e")\n');
  const glow = line('godot/fx/fx.gd', 'const GLOW := 0.4\n', 'const GLOW := 0.5\n');
  for (const [name, change] of [
    ['a colour', hunter],
    ['a number', glow],
    ['a typed switch', line('godot/audio/sfx.gd', 'const LOUD : bool = true\n', 'const LOUD : bool = false\n')],
    ['a colour of three numbers', line(THEME, 'const A := Color(0.1, 0.2, 0.3)\n', 'const A := Color(0.2, 0.2, 0.4)\n')],
    ['a value in a JSON table', line('godot/audio/cues.json', '{\n  "db": 6\n}\n', '{\n  "db": 4\n}\n')],
    ['a small number', line('godot/fx/fx.gd', 'const EPS := 1e-5\n', 'const EPS := 2.5e-6\n')],
    ['a number only code may write', line('godot/fx/fx.gd', 'const MASK := 0xff\n', 'const MASK := 0b11\n')],
    ['a theme resource', line('godot/ui/theme/a.tres', '[resource]\nglow = 1.0\n', '[resource]\nglow = 1.5\n')],
    ['a render setting', line(PROJECT, project('rendering'), project('rendering').replace('msaa=2', 'msaa=3'))],
    ['a new render setting (PR 4715)', line(PROJECT, project('rendering'), project('rendering', 'pipeline_cache/save_chunk_size_mb=1024.0\n'))],
  ]) is('one constant: ' + name, [change], '0B', { why: /one constant/ });
  is('one constant mirrored, with its test and page (PR 4716)', [hunter, { ...hunter, path: 'godot/ui/theme/ui_f2_theme.gd' }, file('contrib/opus/tools/ui_spec_tests.js'), file('docs/playbooks/screens.md')], '0B');
  // Astra on PR 4740: a value that no longer reads as one made the file unreadable and still counted as one constant.
  const CUES = 'godot/audio/cues.json', cues = '{\n "gun_shell": {\n  "bus": "weapons",\n  "g": 0.42,\n  "max": 6\n }\n}\n';
  const cue = value => line(CUES, cues, cues.replace('0.42', () => value));
  is('a sound level', [cue('0.43')], '0B', { why: /one constant: 0\.42 > 0\.43/ });
  for (const value of ['0.42.0', '042', '0.', '0x2a', '0.4_2', '0.42,', '"0.42', 'True']) is('broken JSON: ' + value, [cue(value)], '2', { why: /could not be read/ });
  is('JSON that was broken before', [line(CUES, cue('0.42.0').after, cues)], '2', { why: /could not be read/ });
  const facts = extra => file('tools/pc/facts.json', { before: '{"a": 1}\n', after: '{"a": 2}\n', added: 9, deleted: 9, ...extra });
  is('a tool table', [facts()], '1');
  is('a new tool table', [facts({ status: 'A', oldMode: '000000', before: undefined })], '1');
  for (const extra of [{ before: '{' }, { after: '{"a": 2\n' }, { after: '' }, { after: Buffer.from('{"a": "\xff"}', 'latin1') }, { before: undefined }, { after: undefined },
    { status: 'A', before: undefined, after: '{' }]) is('an unreadable tool table: ' + JSON.stringify(extra), [facts(extra)], '2', { why: /could not be read/ });
  for (const [kind, name, before, after] of [
    ['a number in code', THEME, 'const A := 0.42\n', 'const A := 0.42.0\n'],
    ['a hex number', THEME, 'const A := 0xff\n', 'const A := 0xfg\n'],
    ['a colour of five digits', THEME, 'const A := Color("#ff6050")\n', 'const A := Color("#ff605")\n'],
    ['a number in a resource', 'godot/ui/theme/a.tres', '[resource]\nglow = 1.0\n', '[resource]\nglow = 1.0.0\n'],
    ['a code number in a resource', 'godot/ui/theme/a.tres', '[resource]\nglow = 1.0\n', '[resource]\nglow = 1_0\n'],
    ['a new number in a resource', 'godot/ui/theme/a.tres', '[resource]\n', '[resource]\nglow = 1.0.0\n'],
  ]) for (const change of [line(name, before, after), ...(before.length === after.length || kind.includes('new') ? [] : [line(name, after, before)])]) {
    is('a broken value: ' + kind, [change], '2', { why: /is not a number or a colour/ });
  }
  // Astra again: a colour may stand in either quotes, with or without its #, and Godot reads only 3, 4, 6 or 8 digits.
  const swap = (before, after) => line(THEME, before + '\n', after + '\n');
  for (const quote of ['"', "'"]) for (const sign of ['#', '']) for (const digits of ['111611', 'facade']) for (let n = 0; n < 11; n++) {
    const colour = text => `const A := Color(${quote}${sign}${text}${quote}, 0.5)`, good = colour(digits), next = colour(digits.repeat(2).slice(1, n + 1));
    for (const [before, after] of [[good, next], [next, good]]) is(`${before} to ${after}`, [swap(before, after)], [3, 4, 6, 8].includes(n) ? '0B' : '2');
  }
  for (const [before, after, tier] of [
    ['const A := Color("101c29")', 'const A := Color("101c2")', '2'], ["const A := Color('#111611')", "const A := Color('#11161')", '2'],
    ['var a := Color("101c29")', 'var a := Color("101c2")', '2'], ['\tdraw(Color ( "101c29" ))', '\tdraw(Color ( "101c2" ))', '2'],
    ['const A := Color.html("101c29")', 'const A := Color.html("101c2")', '2'], ['const A := [Color("fff"), Color("101c29")]', 'const A := [Color("fff"), Color("101c2")]', '2'],
    ['const A := Color("101c29")', 'const A := Color("101c2g")', '2'], ['const A := Color("red")', 'const A := Color("#red")', '2'],
    ['const A := Color("red")', 'const A := Color("dark_blue")', '1'], ['const A := "101c29"', 'const A := "101c2"', '1'], ['const A := MyColor("101c29")', 'const A := MyColor("101c2")', '1'],
    ['\treturn a.begins_with("#")', '\treturn a.begins_with("#x")', '1'], ["const A := 1 # it's one", "const A := 2 # it's one", '0B'], ['var a := 1 # 3rd', 'var a := 1 # 4th', '1'],
  ]) is(`${before} to ${after}`, [swap(before, after)], tier);
  is('a new line with a broken colour', [swap('const A := 1', "const A := 1\nconst B := Color('11161')")], '2', { why: /'11161' is not a number or a colour/ });
  is('two different constants', [hunter, glow], '1', { why: /more than one constant/ });
  for (const [name, change, tier] of [
    ['a variable', line(THEME, 'var glow := 0.4\n', 'var glow := 0.5\n'), '1'],
    ['a call', line(THEME, 'const A := f(1)\n', 'const A := g(1)\n'), '1'],
    ['a path', line(THEME, 'const A := preload("res://a.gd")\n', 'const A := preload("res://b.gd")\n'), '1'],
    ['a kind of value', line(THEME, 'const A := 1\n', 'const A := true\n'), '1'],
    ['the name', line(THEME, 'const A := 1\n', 'const B := 1\n'), '1'],
    ['a sign', line(THEME, 'const A := 1\n', 'const A := -1\n'), '1'],
    ['a second line', file(THEME, { before: 'const A := 1\nconst B := 1\n', after: 'const A := 2\nconst B := 2\n' }), '1'],
    ['a new constant in code', line(THEME, 'const A := 1\n', 'const A := 1\nconst B := 1\n'), '1'],
    ['the kit', line('godot/ui/theme/t3_kit.gd', 'const A := 1\n', 'const A := 2\n'), '2'],
    ['a PC tool limit', line('tools/pc/facts.json', '{\n  "floorGb": 30\n}\n', '{\n  "floorGb": 3\n}\n'), '1'],
    ['a setting under a dotted heading', line(PROJECT, project('rendering') + '[my.plugin]\n\nsize=1\n', project('rendering') + '[my.plugin]\n\nsize=2\n'), '2'],
    ['a campaign constant', line('godot/campaign/campaign_view.gd', 'const A := 1\n', 'const A := 2\n'), '2'],
    ['the save folder switch', line(PROJECT, project('rendering'), project('rendering').replace('dir=true', 'dir=false')), '2'],
    ['an autoload', line(PROJECT, project('autoload'), project('autoload').replace('msaa=2', 'msaa=3')), '2'],
    ['a setting that is there already', line(PROJECT, project('rendering'), project('rendering', 'msaa=4\n')), '2'],
    ['a new setting that is text', line(PROJECT, project('rendering'), project('rendering', 'driver="metal"\n')), '2'],
    ['a removed setting', file(PROJECT, { before: project('rendering', 'x=1\n'), after: project('rendering'), added: 0, deleted: 1 }), '2'],
    ['a line that was not read', file(PROJECT), '2'],
  ]) is('not one constant: ' + name, [change], tier);

  // ---------- random diffs against the labels above ----------
  const pools = [TIER_0A, TIER_0B, TIER_1, [...TIER_2, ...GATES, ...UNKNOWN]], pick = random(4737), seen = {};
  const total = (list, of) => list.reduce((n, f) => n + of(f), 0);
  for (let round = 0; round < 2000; round++) {
    const top = pick(4), files = [];
    let want = 0;
    for (let n = 1 + pick(5); n; n--) {
      const level = pick(top + 1), name = pools[level][pick(pools[level].length)];
      if (files.some(f => f.path === name)) continue;
      files.push(file(name, { added: pick(pick(3) ? 30 : 450), deleted: pick(20) }));
      want = Math.max(want, level);
    }
    if (total(files, f => f.added + f.deleted) > 150) want = Math.max(want, 2);
    if (total(files.filter(f => !/\.md$|\/test\/|_tests\.js$|(?:^|\/)tables\.json$/i.test(f.path)), f => f.added) > 1000) want = 3;
    const issue = pick(2) ? 4700 + pick(40) : undefined;
    const { tier } = is(`round ${round}: ${JSON.stringify(files.map(f => [f.path, f.added, f.deleted]))}`, files, LEVELS[want], { issue, sampled: false });
    seen[tier] = (seen[tier] ?? 0) + 1;
    // The order of the files changes nothing, and one more file never lowers the tier.
    assert.equal(classifyDiff([...files].reverse(), { issue }).tier, tier);
    assert(LEVELS.indexOf(classifyDiff([...files, file('docs/zz.md')], { issue }).tier) >= want);
  }
  for (const kind of LEVELS) assert(seen[kind] > 20, `the random diffs reach ${kind}: ${JSON.stringify(seen)}`);
  assert.deepEqual(Object.keys(TIERS).sort(), LEVELS);
  return cases;
}

function everyStoryValue({ classifyDiff }) {
  let cases = 0;
  // Every value of every story file, one at a time. What the player reads is named here by the last word of its path.
  const shown = /^(?:title|skim|l|s|out|say|t|charge|prior_loss|prior_win)$/;
  for (const name of fs.readdirSync(path.join(ROOT, path.dirname(ARC)))) {
    const before = fs.readFileSync(path.join(ROOT, path.dirname(ARC), name), 'utf8'), places = [];
    (function walk(value, trail) {
      if (value && typeof value === 'object') for (const [key, inner] of Object.entries(value)) walk(inner, [...trail, key]);
      else places.push([trail, value]);
    })(JSON.parse(before), []);
    for (const [trail, value] of places) {
      const data = JSON.parse(before), last = trail.at(-1), holder = trail.slice(0, -1).reduce((at, key) => at[key], data);
      holder[last] = typeof value === 'string' ? value + 'x' : value + 1;
      const read = value !== '' && (shown.test(last) || trail.at(-2) === 'text');
      const got = classifyDiff([file('godot/story/data/arcs/' + name, { before, after: JSON.stringify(data, null, 2) + '\n' })]);
      assert.equal(got.tier, read ? '0A' : '2', `${name} ${trail.join('.')} ${got.reasons}`);
      cases++;
    }
    assert(places.length > 50, name);
  }
  return cases;
}

// ---------- real Git ----------

const cwd = fs.mkdtempSync(path.join(os.tmpdir(), 'review-tier-'));
const env = { ...process.env };
for (const name of Object.keys(env)) if (/^GIT_/i.test(name)) delete env[name];
Object.assign(env, { GIT_CONFIG_NOSYSTEM: '1', GIT_CONFIG_GLOBAL: '/dev/null' });
const git = (args, input) => execFileSync('git', args, { cwd, env, input, encoding: 'utf8', windowsHide: true, stdio: ['pipe', 'pipe', 'pipe'] }).trim();
// commit() only writes down what to make and returns a mark. id() is its SHA once the one import has run.
const ids = new Map(), stream = [];
let marks = 0;
const id = mark => ids.get(mark);
function commit(parents, files) {
  const say = text => stream.push(text), data = text => say(`data ${Buffer.byteLength(text)}\n${text}\n`), mark = ':' + ++marks;
  say(`commit refs/fixture/${marks}\nmark ${mark}\ncommitter Fixture <fixture@example.invalid> ${1700000000 + marks} +0000\n`);
  data('Work');
  parents.forEach((parent, i) => say(`${i ? 'merge' : 'from'} ${parent}\n`));
  for (const [name, value] of Object.entries(files)) {
    if (value === null) { say(`D ${name}\n`); continue; }
    const [mode, text] = Array.isArray(value) ? value : ['100644', value];
    say(`M ${mode} inline ${name}\n`);
    data(text);
  }
  say('\n');
  return mark;
}
const rows = n => Array.from({ length: n }, (_, i) => `row ${i}\n`).join('');

const GLASS = 'godot/render/squadron_craft.gd', DARK = 'godot/ui/theme/dark.gd', CHECKS_PATH = 'godot/tools/ci/godot_checks.txt';
const CHECKS_BASE = '# header\nheadless|fx/test/a_check.gd|-|-|a\nheadless|ui/test/b_check.gd|-|-|b\n';
const root = commit([], { [GLASS]: 'const COCKPIT_GLASS := Color("101c29")\n', [DARK]: "const DARK := Color('#111611')\n", 'docs/a.md': rows(40), 'docs/b.md': 'b\n', 'godot/ui/a.gd': rows(20), 'godot/ui/theme/glass_shell.gd': 'const HUNTER := Color("#ff6050")\n',
  'godot/fx/test/a_check.gd': 'a\n', 'godot/rules/test/odds_test.gd': 'a\n', 'tools/ci/gd_graph.js': 'a\n', 'tools/ci/campaign_checks.sh': 'bad=1\n', 'godot/audio/cues.json': '{\n  "gain": 0.42\n}\n', 'tools/pc/facts.json': '{\n  "a": 1\n}\n',
  'godot/bench/look_bench.gd': 'extends Node\n', [CHECKS_PATH]: CHECKS_BASE, 'SECURITY.md': '# Security\n', [ARC]: arc });
const main = commit([root], { 'godot/rules/rules.gd': 'main moved\n' });
const from = (name, files, tier, why) => ({ name, head: commit([root], files), start: root, tier, why });
const branch = commit([root], { 'docs/a.md': rows(41) }), alone = commit([], { 'docs/a.md': 'x\n' });
const REPO = [
  from('a document', { 'docs/a.md': rows(41) }, '0A'),
  from('a bench script', { 'godot/bench/look_bench.gd': 'extends Node\nvar x := 1\n' }, '1'),
  from('a security doc', { 'SECURITY.md': '# Security\nupdated\n' }, '2', /security or control-plane/),
  from('godot_checks adds 2 headless rows', { [CHECKS_PATH]: CHECKS_BASE + 'headless|ui/test/c_check.gd|-|-|c\nheadless|bench/test/d_check.gd|userdir|-|d\n' }, '1', /added-only headless/),
  from('godot_checks deletes a row', { [CHECKS_PATH]: '# header\nheadless|fx/test/a_check.gd|-|-|a\n' }, '2', /deletes or modifies/),
  from('godot_checks modifies a row', { [CHECKS_PATH]: CHECKS_BASE.replace('|-|a', '|-|changed') }, '2', /deletes or modifies/),
  from('godot_checks adds a retired row', { [CHECKS_PATH]: CHECKS_BASE + 'retired|ui/test/c_check.gd|-|-|skip\n' }, '2', /only headless rows/),
  from('a renamed document', { 'docs/a.md': null, 'docs/c.md': rows(40) }, '0A'),
  from('a document moved over another', { 'docs/a.md': null, 'docs/b.md': rows(40) }, '0A'),
  from('a screen renamed into a test folder', { 'godot/ui/a.gd': null, 'godot/ui/test/a_check.gd': rows(20) }, '1'),
  from('a deleted rules test', { 'godot/rules/test/odds_test.gd': null }, '2', /deleted battle rules/),
  from('a deleted CI tool', { 'tools/ci/gd_graph.js': null }, '2', /deleted CI or merge gate/),
  from('story words', { [ARC]: edited((d, a) => { a.title = 'The Second Frame'; }) }, '0A', /only words changed/),
  from('a story flag', { [ARC]: edited((d, a) => { a.title = 'The Second Frame'; a.options[0].flag = 'x'; }) }, '2', /flag/),
  from('one constant', { 'godot/ui/theme/glass_shell.gd': 'const HUNTER := Color("#ff559e")\n' }, '0B', /one constant/),
  from('a colour in single quotes', { [DARK]: "const DARK := Color('#111612')\n" }, '0B', /one constant/),
  from('a broken colour in single quotes', { [DARK]: "const DARK := Color('#11161')\n" }, '2', /'#11161' is not a number or a colour/),
  from('a colour without its #', { [GLASS]: 'const COCKPIT_GLASS := Color("101c2a")\n' }, '0B', /one constant/),
  from('a broken colour without its #', { [GLASS]: 'const COCKPIT_GLASS := Color("101c2")\n' }, '2', /"101c2" is not a number or a colour/),
  from('a CI shell runner', { 'tools/ci/campaign_checks.sh': 'bad=0\n' }, '2', /a script the hosted checks run/),
  from('a sound level', { 'godot/audio/cues.json': '{\n  "gain": 0.43\n}\n' }, '0B', /one constant/),
  from('a broken sound level', { 'godot/audio/cues.json': '{\n  "gain": 0.42.0\n}\n' }, '2', /could not be read/),
  from('a tool table', { 'tools/pc/facts.json': '{\n  "a": 1,\n  "b": 2\n}\n', 'tools/pc/new.json': '{}\n' }, '1'),
  from('a tool table without its last bracket', { 'tools/pc/facts.json': '{\n  "a": 1\n' }, '2', /could not be read/),
  from('a new broken table', { 'tools/pc/new.json': '{\n' }, '2', /could not be read/),
  from('tests, one with an unusual name', { 'godot/fx/test/a_check.gd': 'b\n', 'godot/fx/test/\u00fc ber_check.gd': 'b\n' }, '0B'),
  from('1000 source lines', { 'godot/ui/b.gd': rows(1000) }, '1'),
  from('1001 source lines', { 'godot/ui/b.gd': rows(1001) }, '2', /1001 added source lines/),
  from('a link', { 'docs/c.md': ['120000', '../HANDOFF.md'] }, '2', /a link/),
  from('a changed mode', { 'docs/a.md': ['100755', rows(40)] }, '2', /file mode/),
  from('a script with a zero byte', { 'godot/ui/a.gd': rows(20) + '\0' }, '2', /binary file/),
  { name: 'main merged into the branch', head: commit([branch, main], { 'godot/rules/rules.gd': 'main moved\n' }), start: main, tier: '0A' },
];

function onGit({ reviewTier }, rows = REPO) {
  for (const { name, head, start, tier, why } of rows) {
    const got = reviewTier({ base: id(main), head: id(head), issue: 4737, cwd });
    assert.deepEqual([got.error, got.tier, got.base, got.head, got.merge_base], [undefined, tier, id(main), id(head), id(start)], name + ' ' + got.reasons);
    if (why) assert.match(got.reasons.join('\n'), why, name);
  }
  return rows.length;
}
function unread({ reviewTier }) {
  const list = [['no head', { head: undefined }, /each name one commit/], ['an option as a ref', { head: '--all' }, /each name one commit/],
    ['an unknown commit', { head: 'f'.repeat(40) }, /fetch it first/], ['a branch without changes', { head: id(main) }, /changes no files/],
    ['another history', { head: id(alone) }, /found 0/], ['no repository', { cwd: os.tmpdir() }, /failed/], ['a bad issue', { issue: 'x' }, /not a number/]];
  for (const [name, change, error] of list) {
    const got = reviewTier({ base: id(main), head: id(branch), cwd, ...change });
    assert.deepEqual([got.tier, got.seats], ['2', 2], name);
    assert.match(got.error, error, name);
  }
  return list.length;
}

// ---------- planted faults ----------

function plant(right, wrong) {
  assert.equal(source.split(right).length, 2, 'the fault fits one place: ' + right);
  return load(source.replace(right, () => wrong));
}
const RULES = source.split('\n').filter(text => /^  \[\/.*'\],$/.test(text));
const FAULTS = [
  ...RULES.map(rule => ['no rule for ' + /'([^']+)'\],$/.exec(rule)[1], rule + '\n', '']),
  ['deleted links pass', "if (!/^100(?:644|755)$/.test(oldMode) || newMode !== '000000')", 'if (false)'],
  ['links and modes pass', "else if (!['A', 'M'].includes(status) || !/^100(?:644|755)$/.test(newMode) || (status === 'M' && oldMode !== newMode))", 'else if (false)'],
  ['paths are not folded', 'low = name.toLowerCase()', 'low = name'],
  ['151 small lines', 'MAX_SMALL = 150', 'MAX_SMALL = 151'],
  ['501 warn source lines', 'WARN_SOURCE = 500', 'WARN_SOURCE = 501'],
  ['1001 source lines', 'MAX_SOURCE = 1000', 'MAX_SOURCE = 1001'],
  ['the lowest tier wins', '.at(-1);\n    const reasons', '.at(0);\n    const reasons'],
  ['an unknown file is tier 1', "return ['2', 'no rule places this file']", "return ['1', 'no rule places this file']"],
  ['an unknown kind of file is fine', 'if (!(binary ? BINARY : TEXT).test(low))', 'if (false)'],
  ['an error is tier 1', "return answer('2', { error", "return answer('1', { error"],
  ['a batch of six at tier 2', 'property_test: true, max_batch: 3', 'property_test: true, max_batch: 6'],
  ['story values are free', 'if (!WORDS.test(where) ||', 'if ('],
  ['placeholders are free', 'if (marks(a) !== marks(b) ||', 'if ('],
  ['half a placeholder is fine', " || /[{}[\\]]/.test(b.replace(PLACEHOLDER, ''))", ''],
  ['text may be emptied', 'if (!a.trim() !== !b.trim())', 'if (false)'],
  ['a key may be there twice', 'if (keys.has(key))', 'if (false)'],
  ['story lists may grow', 'if (was.length !== now.length)', 'if (false)'],
  ['story keys may be renamed', 'if (where !== place)', 'if (false)'],
  ['story text may break the line', 'if (/[\\x00-\\x1f\\x7f]/.test(b))', 'if (false)'],
  ['two constants are one', '.size > 1', '.size > 2'],
  ['any project setting', 'if (file === PROJECT && !', 'if (false && !'],
  ['a constant of another kind', 'type.test(x) && type.test(y)', 'type.test(x) || type.test(y)'],
  ['JSON is not parsed', 'JSON.parse(decode(content));\n    const', 'decode(content);\n    const'],
  ['only the new JSON is parsed', '[file.before, file.after]) JSON', '[file.after]) JSON'],
  ['a broken value is a constant', "throw new Error(token + ' is not a number or a colour')", 'return token'],
  ['only double quotes hold text', "|'(?:\\\\.|[^'\\\\])*'", ''],
  ['a colour needs its #', '(call || sign)', 'sign'],
  ['a colour of any length', '[3, 4, 6, 8].includes(text.length)', 'true'],
  ['any text is a colour name', '!/^[a-z][a-z _-]*$/i.test(text)', 'false'],
  ['any digits are a number', 'const NUMBER = /^\\d+(?:\\.\\d*)?(?:e[+-]?\\d+)?$/i', 'const NUMBER = /^\\d[\\w.]*$/'],
  ['a dotted heading is no heading', '/^\\[[^\\]]+\\]$/.test(line)', '/^\\[\\w+\\]$/.test(line)'],
  ['a test outside a test folder', '/^godot\\/(?:.+\\/)?test\\/(?:.+\\/)?[^/]+_(?:check|test)\\.gd$|', '/^godot\\/.*_(?:check|test)\\.gd$|'],
  ['documents are source', '\\.(?:md|svg|import|uid)$', '\\.(?:svg|import|uid)$'],
  ['godot_checks allows deleted lines', "file.status !== 'M' || file.deleted !== 0 || !(file.added > 0)", "file.status !== 'M' || !(file.added > 0)"],
  ['godot_checks allows retired rows', "if (row[0] !== 'headless')", 'if (false)'],
  ['godot_checks allows step setup', 'if (!CHECK_SETUP.test(row[2]))', 'if (false)'],
  ['godot_checks allows reordered lines', 'if (i !== was.length)', 'if (false)'],
  ['godot_checks allows duplicate script', 'if (listed.has(row[1].toLowerCase()))', 'if (false)'],
];
// Each with the branch that shows it, because every read starts several Git processes.
const GIT_FAULTS = [
  ['Git follows renames', "'--no-renames'", "'--find-renames'", 'a renamed document'],
  ['the diff starts at the base', 'starts[0], headSha])', 'baseSha, headSha])', 'a document'],
  ['a new JSON file is not read', "if (!text || !['A', 'M']", "if (!text || !['M']", 'a tool table'],
  ['godot_checks multi-line diff is not read', 'const text = low === CHECKS_LIST || ', 'const text = ', 'godot_checks adds 2 headless rows'],
  ['counts for the wrong file', 'file = found.get(name);\n    if (!file || file.added !== undefined)', 'file = found.values().next().value;\n    if (!file)', 'a tool table'],
];

try {
  git(['init', '-q']);
  git(['fast-import', '--quiet', '--export-marks=marks.txt'], stream.join(''));
  for (const text of fs.readFileSync(path.join(cwd, 'marks.txt'), 'utf8').trim().split('\n')) ids.set(...text.split(' '));
  assert.equal(ids.size, marks);

  const real = require(CLI), cases = battery(real) + everyStoryValue(real), reads = onGit(real) + unread(real);
  battery(load(source)); // a copy without a fault passes, so the fault is what fails each copy below
  assert.equal(RULES.length, 14, 'every high risk and delete high risk rule is dropped once');
  // Every copy is made first, outside assert.throws, so a fault that no longer fits the script stops the run and is never counted.
  const copies = [...FAULTS, ...GIT_FAULTS].map(([name, right, wrong, row]) => [name, plant(right, wrong), row && REPO.filter(at => at.name === row)]);
  assert(copies.every(([, , rows]) => !rows || rows.length === 1), 'each Git fault names one branch');
  for (const [name, faulty, rows] of copies) assert.throws(() => rows ? onGit(faulty, rows) : battery(faulty), { name: 'AssertionError' }, 'planted fault not caught: ' + name);

  // The command line reads the repository it stands in, so a copy inside the fixture has known commits.
  const copy = path.join(cwd, 'tools/ci/review_tier.js');
  fs.mkdirSync(path.dirname(copy), { recursive: true });
  fs.copyFileSync(CLI, copy);
  const run = (...args) => {
    const r = spawnSync(process.execPath, [copy, ...args], { cwd: os.tmpdir(), env, encoding: 'utf8', windowsHide: true });
    assert.equal(r.stderr, '');
    return [r.status, r.stdout];
  };
  const pins = ['--base', id(main), '--head', id(REPO.find(({ name }) => name === '1000 source lines').head)];
  const [code, json] = run(...pins, '--issue', '4740', '--json'), got = JSON.parse(json);
  assert.deepEqual([code, got.tier, got.seats, got.audit_sample, got.max_batch, got.issue, got.added_source_lines], [0, '1', 1, false, 6, 4740, 1000]);
  assert.match(run(...pins)[1], /^Tier 1: 1 blind review, R600 pre-audit\. Up to 6 PRs[^]*WARN: 1000 added source lines/);
  assert.doesNotMatch(run(...pins)[1], /Pass --issue N/);
  for (const args of [[], ['--bad'], [...pins, '--issue', 'x'], ['--base', 'nowhere', '--head', 'e'.repeat(40)], [...pins, 'extra']]) {
    const [status, out] = run(...args, '--json'), { tier, error } = JSON.parse(out);
    assert.deepEqual([status, tier, Boolean(error)], [2, '2', true], args.join(' '));
  }
  console.log(`PASS review_tier_tests: ${cases} diffs, ${reads} real Git reads, 7 command lines, ${copies.length} planted faults caught`);
} finally {
  fs.rmSync(cwd, { recursive: true, force: true, maxRetries: 3 });
}
