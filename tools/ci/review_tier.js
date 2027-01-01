'use strict';
// R602 (issue 4737): the review tier of a PR, read from its diff. It writes nothing, here or on GitHub.
//   node tools/ci/review_tier.js --base origin/main --head <sha> [--issue 4737] [--json]
// Exit 0 with a tier. Exit 2 when the arguments or the diff could not be read, and the tier printed is then 2.
// Run it from a checkout of main, so a branch that changes this file does not grade itself.
//
// Every changed file gets a tier and the highest one is the PR's. Anything this file cannot place or read is Tier 2.
//   2   rules, saves, shared state, CI and merge gates, deleted files in those high-risk paths, or over 1000 added source lines
//   1   isolated screens, effects, sound, render, world and tools (non-blocking warning over 500 added source lines)
//   0B  up to 150 changed lines of tests, one constant or a linter
//   0A  up to 150 changed lines of documents, or story text proved to change words only
const path = require('node:path');
const { spawnSync } = require('node:child_process');
const { parseArgs } = require('node:util');

const ROOT = path.resolve(__dirname, '../..');
const MAX_SMALL = 150; // changed lines, tier 0
const WARN_SOURCE = 500; // non-blocking added source line warning
const MAX_SOURCE = 1000; // added source lines, tier 1
const TIERS = {
  '0A': { seats: 0, pre_audit: false, property_test: false, max_batch: 6 },
  '0B': { seats: 1, pre_audit: false, property_test: false, max_batch: 6 },
  '1': { seats: 1, pre_audit: true, property_test: false, max_batch: 6 },
  '2': { seats: 2, pre_audit: true, property_test: true, max_batch: 3 },
};
const ORDER = ['0A', '0B', '1', '2'];
const rank = tier => ORDER.indexOf(tier);

// Matched on the lowercase path, because Windows holds Battle.gd and battle.gd in one file.
const HIGH_RISK = [
  [/^godot\/rules\/[^/]+\.gd$|^godot\/rules\/data\/tables\.json$/, 'battle rules'],
  [/^godot\/campaign\/(?:campaign\.gd|data\/campaign_tables\.json)$/, 'campaign rules and saves'],
  [/^godot\/(?:scenes\/battle\/battle|main\/main|main\/campaign_host|story\/career)\.gd$/, 'shared game state'],
  [/^godot\/ui\/(?:campaign\/map3d|campaign\/campaign_ui|theme\/t3_kit)\.gd$/, 'a screen file many others use'],
  [/save|migrat/, 'a save or migration file'],
  [/^\.github\/workflows\//, 'a CI workflow'],
  [/^tools\/ci\/(?:plan|select_checks|pr_preflight|rebase_equiv|docs_only|import_shadow|review_tier)\.js$/, 'a CI or merge gate'],
  [/^tools\/pc\/(?:review_verdict\.js|jobs\/where_ryan_plays_sheets\.py|janitor[^/]*\.ps1)$/, 'a verdict reader or the cleanup scripts'],
  [/^tools\/ci\/.+\.sh$/, 'a script the hosted checks run'],
  // The same kind of file as the gates above: each one decides which checks run, what they read or whether a PR counts as green.
  [/^(?:tools\/ci\/(?:pre_push_lint|pr_checks|tier_floor|godot_registry|select_local_checks)|contrib\/opus\/tools\/(?:run_all_checks|ci_diff_base|sparse_check_inputs))\.js$/, 'a check runner or gate'],
  [/^(?:security\.md|t3\.json|\.worktreeinclude|\.claude\/(?:hooks\/|settings\.json$)|\.github\/actions\/|tools\/ci\/(?:big_files(?:\.js|_allowlist\.json)|late_pr_retry\.js|pr_dedup\.js|run_local_godot_check\.ps1|standing_seconds\.json|requirements\.txt)$|tools\/pc\/(?:(?:[^/]*_key\.|runner_|codex_|work_|lane_|chain_issue\.|job_wrap\.|run_timeout\.|tmo\.|sandbox_handoff\.|scratch_done\.|capture_preflight\.|gpu_slots\.|gpu_queue\.|queue_|key_prompt_guard\.|relay|pause_all\.|stop_run\.|t3_worktree_setup\.|autostart_|watcher|waiter_loop\.|board_events\.)|jobs\/opus_job_head[._]))/, 'a security or control-plane file'],
];
// High-risk Bucket C folders where deleting any subfile (including tests or linters) still forces Tier 2.
// Saves, workflows, review_verdict.js, and core scripts are already caught for all statuses by HIGH_RISK above.
const DELETE_HIGH_RISK = [
  [/^godot\/rules\//, 'a deleted battle rules file'],
  [/^godot\/campaign\//, 'a deleted campaign file'],
  [/^tools\/ci\//, 'a deleted CI or merge gate'],
];
const DOCUMENT = /^(?:docs|\.claude\/rules|\.agents\/skills|\.claude\/skills|contrib\/opus\/(?:findings|loop))\/.+\.md$/;
const STORY = /^godot\/story\/data\/arcs\/[a-z]+\.json$/;
const CHECKS_LIST = 'godot/tools/ci/godot_checks.txt';
const CHECK_SCRIPT = /^(?:[A-Za-z0-9_.-]+\/)*test\/(?:[A-Za-z0-9_.-]+\/)*[A-Za-z0-9_.-]+\.gd$/;
const CHECK_SETUP = /^(?:-|userdir|fixture:(?:[A-Za-z0-9_-]+\/)*[A-Za-z0-9_-]+\.js)$/;
// The checks find a Godot test only inside a test folder (RULEBOOK 12.3).
const TEST = /^godot\/(?:.+\/)?test\/(?:.+\/)?[^/]+_(?:check|test)\.gd$|^(?:.+\/)?[^/]+_tests\.js$/;
const LINTER = /^(?:tools\/ci|contrib\/opus\/tools)\/(?:\w+_lint|ceilings_guard|check_em_dashes|date_near|rules_data_audit|ui_unused_symbols)\.js$/;
const ISOLATED = /^(?:godot\/(?:ui|fx|audio|music|portraits|render|world|bench|assets)|tools|contrib\/opus\/tools)\//;
const OTHER_WRITING = /^(?:[^/]+|(?:docs|contrib)\/.+)\.md$|^(?:docs|contrib)\/.+\.(?:png|jpe?g|webp|gif|mp4|webm|pdf)$/;

const BINARY = /\.(?:png|jpe?g|webp|gif|mp4|webm|pdf|glb|res|ogg|wav|mp3|ttf|otf)$/;
const TEXT = /\.(?:gd|gdshader|gdshaderinc|tscn|tres|cfg|godot|json|md|txt|csv|svg|import|uid|js|cjs|mjs|py|ps1|bat|cmd|sh|html|css|ya?ml)$/;
// Not source lines: tests and their fixtures, documents, story text, generated files, and Bundle A3a ship/kit/manifest exemptions.
const NOT_SOURCE = /^godot\/(?:.+\/)?test\/|\/fixtures\/|_tests\.js$|\.(?:md|svg|import|uid)$|_baseline\.json$|^tools\/blender\/build_sheets\/|^tools\/blender\/kits\/|^godot\/audio\/(?:clips\/)?[^/]+\.json$|(?:^|\/)tables\.json$/i;

// ---------- story text: only words a player reads may change ----------

const WORDS = /^(?:charge|prior_loss|prior_win|beats\/[^/]+\/[^/]+\/(?:title|skim|text\/\d+(?:\/t)?|options\/\d+\/(?:l|s|out|need\/say)))$/;
const PLACEHOLDER = /\{[^{}]*\}|\[[^[\]]*\]|%[\d.]*[a-z]/g;

function decode(content) {
  return typeof content === 'string' ? content : new TextDecoder('utf-8', { fatal: true, ignoreBOM: true }).decode(content);
}

// Every value and bracket of a JSON text in file order, as [path, source token]. A number keeps its spelling and a key given
// twice throws, because JSON.parse alone hides both.
function leaves(text) {
  JSON.parse(text);
  const tokens = text.match(/"(?:\\.|[^"\\])*"|[{}[\],:]|[^\s"{}[\],:]+/g), found = [];
  let at = 0;
  const value = where => {
    const token = tokens[at++];
    found.push([where.join('/'), token]);
    if (token !== '{' && token !== '[') return;
    const close = token === '{' ? '}' : ']', keys = new Set();
    for (let n = 0; tokens[at] !== close; n++) {
      if (n) at++; // the comma
      let key = n;
      if (close === '}') {
        key = JSON.parse(tokens[at]);
        at += 2; // the key and its colon
        if (keys.has(key)) throw new Error(`the key "${key}" is there twice`);
        keys.add(key);
      }
      value([...where, key]);
    }
    found.push([where.join('/'), tokens[at++]]);
  };
  value([]);
  return found;
}

// Why a story file changes more than words, or '' when it does not.
function storyProblem(before, after) {
  let was, now;
  try { [was, now] = [before, after].map(content => leaves(decode(content))); }
  catch (error) { return 'could not be read as JSON: ' + error.message; }
  if (was.length !== now.length) return 'a value, a key or a list entry was added or removed';
  const marks = text => (text.match(PLACEHOLDER) || []).sort().join(' ');
  for (const [i, [where, old]] of was.entries()) {
    const [place, value] = now[i];
    if (where !== place) return `"${where}" became "${place}"`;
    if (old === value) continue;
    if (!WORDS.test(where) || old[0] !== '"' || value[0] !== '"') return `"${where}" is not text a player reads`;
    const [a, b] = [old, value].map(token => JSON.parse(token));
    if (marks(a) !== marks(b) || /[{}[\]]/.test(b.replace(PLACEHOLDER, ''))) return `"${where}" changed its placeholders`;
    if (!a.trim() !== !b.trim()) return `"${where}" was emptied or filled, which shows or hides it`; // arc.gd skips empty text
    if (/[\x00-\x1f\x7f]/.test(b)) return `"${where}" holds a control character`;
  }
  return '';
}

// ---------- one constant ----------

// Only code may write 0xff, 0b11 or 1_000.
const NUMBER = /^\d+(?:\.\d*)?(?:e[+-]?\d+)?$/i;
const CODE_NUMBER = /^(?:0x[0-9a-f]+(?:_[0-9a-f]+)*|0b[01]+(?:_[01]+)*|\d+(?:_\d+)*(?:\.(?:\d+(?:_\d+)*)?)?(?:e[+-]?\d+)?)$/i;
const SWITCH = /^(?:true|false)$/, COLOUR = /^"#[0-9a-f]+"$/i;
const TOKENS = /"(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*'|[#;].*|[A-Za-z_]\w*|\d(?:[eE][+-](?=\d)|[\w.])*|\s+|[^]/g;
const SETTING = /^[\w./]+ ?= ?/;
const CONSTANT = { gd: /^const \w+ *(?:: *\w+ *)?:?= */, json: /^\s*"[^"\\]+" *: */, tres: SETTING, cfg: SETTING, godot: SETTING };
const PROJECT = 'godot/project.godot';

// The tokens of a value, with a colour written as text always as "#hex". It throws on 0.42.0 and on a colour Godot cannot read.
function words(value, number) {
  return (value.match(TOKENS) || []).map((token, i, all) => {
    const call = /(?:^|\W)Color\s*(?:\.\s*\w+\s*)?\(\s*$/.test(all.slice(Math.max(0, i - 8), i).join(''));
    const [, sign, text] = /^["'](#?)([^]*)["']$/.exec(token) || [], hex = /^[0-9a-f]+$/i.test(text) && (call || sign);
    if (hex && [3, 4, 6, 8].includes(text.length)) return `"#${text}"`;
    if (hex || (call && text !== undefined && (sign || !/^[a-z][a-z _-]*$/i.test(text))) || (/^\d/.test(token) && !number.test(token))) throw new Error(token + ' is not a number or a colour');
    return token;
  });
}

// "old > new" when a file changes one constant on one line and nothing else, otherwise ''. It throws when that line does not read.
function oneConstant({ path: file, before, after }) {
  const kind = file.split('.').pop(), shape = CONSTANT[kind], number = kind === 'gd' ? CODE_NUMBER : NUMBER;
  if (!shape || before === undefined || after === undefined) return '';
  const [was, now] = [before, after].map(content => decode(content).split('\n'));
  let at = 0;
  while (at < now.length && was[at] === now[at]) at++;
  const added = now.length - was.length;
  if (now[at] === undefined || !(added === 0 || added === 1) || was.slice(at + 1 - added).join('\n') !== now.slice(at + 1).join('\n')) return '';
  // Save folders, the autoloads and the input map live in the project file too.
  if (file === PROJECT && !['[rendering]', '[display]'].includes(now.slice(0, at).findLast(line => /^\[[^\]]+\]$/.test(line)))) return '';
  const head = shape.exec(now[at])?.[0], [a, b] = [added ? '' : was[at], now[at]].map(line => words(line.replace(shape, ''), number));
  if (!head) return '';
  if (added) {
    // A new setting line, with a plain value and a name the file does not hold yet.
    const isNew = shape === SETTING && b.length === 1 && [number, SWITCH].some(type => type.test(b[0])) &&
      !was.some(line => shape.exec(line)?.[0].split('=')[0].trim() === head.split('=')[0].trim());
    return isNew ? 'nothing > ' + now[at] : '';
  }
  if (shape.exec(was[at])?.[0] !== head) return '';
  const moved = a.map((token, i) => [token, b[i]]).filter(([x, y]) => x !== y);
  if (a.length !== b.length || !moved.every(([x, y]) => [number, SWITCH, COLOUR].some(type => type.test(x) && type.test(y)))) return '';
  return moved.map(([x, y]) => `${x} > ${y}`.toLowerCase()).join(', ');
}

// Why an edit to godot_checks.txt is not strictly adding new headless check rows, or '' when it is.
function checksListProblem(file) {
  if (file.status !== 'M' || file.deleted !== 0 || !(file.added > 0)) return 'deletes or modifies lines';
  if (file.before === undefined || file.after === undefined) return 'its text was not read';
  let before, after;
  try { [before, after] = [file.before, file.after].map(decode); }
  catch (error) { return 'could not be read as UTF-8: ' + error.message; }
  if (before.includes('\r') || after.includes('\r')) return 'contains carriage returns';
  if (before && before.endsWith('\n') !== after.endsWith('\n')) return 'changed the trailing newline';
  const split = text => !text ? [] : (text.endsWith('\n') ? text.slice(0, -1) : text).split('\n');
  const was = split(before), now = split(after), added = [];
  let i = 0;
  for (const line of now) if (i < was.length && line === was[i]) i++; else added.push(line);
  if (i !== was.length) return 'deleted, modified or reordered an existing line';
  if (added.length !== file.added) return 'line count mismatch';
  const listed = new Set(was.filter(l => l && !l.startsWith('#')).map(l => l.split('|')[1]?.toLowerCase()).filter(Boolean));
  for (const line of added) {
    const row = line.split('|');
    if (/[\x00-\x1f\x7f]/.test(line) || row.length !== 5 || row.some(part => !part.trim())) return 'added line is not a 5-field check row';
    if (row[0] !== 'headless') return `added "${row[0]}" row (only headless rows qualify)`;
    if (!CHECK_SCRIPT.test(row[1]) || row[1].split('/').some(p => p === '.' || p === '..') || /save|migrat/i.test(row[1])) return 'added script path is not a safe test script';
    if (listed.has(row[1].toLowerCase())) return 'added row duplicates an existing script';
    if (!CHECK_SETUP.test(row[2])) return `added row setup "${row[2]}" is not allowed`;
    listed.add(row[1].toLowerCase());
  }
  return '';
}

// ---------- the tier ----------

// One changed file: { path, status, oldMode, newMode, added, deleted, before, after }. "added" and "deleted" are null when Git
// calls the file binary. JSON files and one-line changes need "before" and "after", and a new file only "after".
function fileTier(file) {
  const { path: name, status, oldMode, newMode, added, deleted } = file, low = name.toLowerCase();
  if (/[\\\x00-\x1f\x7f\ufffd]/.test(name)) return ['2', 'its path has unusual characters'];
  if (status === 'D') {
    if (!/^100(?:644|755)$/.test(oldMode) || newMode !== '000000') return ['2', 'a link, a submodule or a changed file mode'];
  } else if (!['A', 'M'].includes(status) || !/^100(?:644|755)$/.test(newMode) || (status === 'M' && oldMode !== newMode)) {
    return ['2', 'a link, a submodule or a changed file mode'];
  }
  const risk = HIGH_RISK.find(([pattern]) => pattern.test(low));
  if (risk) return ['2', risk[1]];
  if (status === 'D') {
    const deleteRisk = DELETE_HIGH_RISK.find(([pattern]) => pattern.test(low));
    if (deleteRisk) return ['2', deleteRisk[1]];
  }
  const binary = added === null || deleted === null;
  if (!binary && !(Number.isSafeInteger(added) && Number.isSafeInteger(deleted) && added >= 0 && deleted >= 0)) throw new Error('No line counts for ' + name);
  if (!(binary ? BINARY : TEXT).test(low)) return ['2', binary ? 'a binary file of an unknown kind' : 'an unknown kind of file'];
  if (DOCUMENT.test(name)) return ['0A', 'a document'];
  if (STORY.test(name)) {
    const problem = status === 'M' && file.before !== undefined && file.after !== undefined ? storyProblem(file.before, file.after) : 'a new story file, or its text was not read';
    return problem ? ['2', 'story data, not only words: ' + problem] : ['0A', 'story text, only words changed'];
  }
  if (low === CHECKS_LIST) {
    const problem = checksListProblem(file);
    return problem ? ['2', 'godot_checks.txt, not added-only headless rows: ' + problem] : ['1', 'added-only headless row(s) in godot_checks.txt'];
  }
  if (TEST.test(name)) return ['0B', 'a test file'];
  if (LINTER.test(name)) return ['0B', 'a linter'];
  const isolated = ISOLATED.test(name);
  try {
    if (isolated && status !== 'D' && /\.json$/.test(low)) for (const content of status === 'A' ? [file.after] : [file.before, file.after]) JSON.parse(decode(content));
    const constant = status === 'M' && added === 1 && deleted <= 1 && (name === PROJECT || (isolated && name.startsWith('godot/'))) && oneConstant(file);
    if (constant) return ['0B', 'one constant: ' + constant, constant];
  } catch (error) { return ['2', 'could not be read: ' + error.message]; }
  if (isolated) return ['1', 'an isolated part of the game or its tools'];
  if (OTHER_WRITING.test(name)) return ['1', 'a document or picture outside the tier 0 folders'];
  return ['2', 'no rule places this file'];
}

// The whole answer for one diff. It never throws: what cannot be judged is Tier 2, with the reason in "error".
function classifyDiff(files, { issue } = {}) {
  const answer = (tier, rest) => ({ tier, ...TIERS[tier], audit_sample: false, issue: null, changed_lines: null, added_source_lines: null, warnings: [], reasons: [], files: [], ...rest });
  try {
    if (issue !== undefined && issue !== null && !/^[1-9]\d*$/.test(String(issue))) throw new Error('The issue number is not a number: ' + issue);
    if (!Array.isArray(files) || !files.length) throw new Error('The diff changes no files');
    const judged = files.map(file => { const [tier, why, constant] = fileTier(file); return { path: file.path, tier, why, constant }; });
    // The same value may be mirrored in a few files. Two different values are two changes.
    if (new Set(judged.flatMap(({ constant }) => constant || [])).size > 1) {
      for (const file of judged) if (file.constant) Object.assign(file, { tier: '1', why: 'more than one constant changes' });
    }
    const sum = (list, count) => list.reduce((total, file) => total + count(file), 0);
    const changed = sum(files, ({ added, deleted }) => (added || 0) + (deleted || 0));
    const source = sum(files.filter(({ path: name }) => !NOT_SOURCE.test(name) && !STORY.test(name)), ({ added }) => added || 0);
    let tier = judged.map(file => file.tier).sort((a, b) => rank(a) - rank(b)).at(-1);
    const reasons = judged.filter(file => file.tier === tier).map(({ path: name, why }) => `${name}: ${why}`);
    const warnings = source > WARN_SOURCE && source <= MAX_SOURCE ? [`${source} added source lines, over the ${WARN_SOURCE} line warning threshold (cap ${MAX_SOURCE})`] : [];
    const raise = (to, why) => { if (rank(tier) < rank(to)) { tier = to; reasons.unshift(why); } };
    if (changed > MAX_SMALL) raise('1', `${changed} changed lines, over the ${MAX_SMALL} of tier 0`);
    if (source > MAX_SOURCE) raise('2', `${source} added source lines, over the ${MAX_SOURCE} of tier 1`);
    return answer(tier, { issue: issue ? Number(issue) : null, changed_lines: changed, added_source_lines: source,
      warnings, reasons, files: judged.map(({ constant, ...file }) => file) });
  } catch (error) {
    return answer('2', { error: error.message, reasons: ['this diff could not be judged: ' + error.message] });
  }
}

// ---------- reading the diff ----------

function gitIn(cwd) {
  // Hooks export repository paths, and a local replace ref could stand in for the real commit (as in rebase_equiv.js).
  const env = { ...process.env, GIT_NO_REPLACE_OBJECTS: '1', LC_ALL: 'C' };
  for (const name of ['GIT_DIR', 'GIT_WORK_TREE', 'GIT_COMMON_DIR', 'GIT_INDEX_FILE', 'GIT_EXTERNAL_DIFF', 'GIT_DIFF_OPTS']) delete env[name];
  return (args, codes = [0]) => {
    const r = spawnSync('git', ['--literal-pathspecs', ...args], { cwd, env, maxBuffer: 1 << 29, windowsHide: true });
    if (r.error) throw r.error;
    if (!codes.includes(r.status)) throw new Error(`git ${args[0]} failed: ${String(r.stderr).trim() || 'exit ' + r.status}`);
    return r.stdout;
  };
}

// The files a branch changes since it left the base, as classifyDiff takes them.
function readDiff({ base, head, cwd = ROOT }) {
  if (![base, head].every(ref => typeof ref === 'string' && /^[^\s-]\S*$/.test(ref))) throw new Error('--base and --head each name one commit');
  const git = gitIn(cwd), text = args => git(args).toString('utf8');
  const commit = ref => {
    const sha = git(['rev-parse', '--verify', '--quiet', ref + '^{commit}'], [0, 1]).toString().trim();
    if (!/^[0-9a-f]{40}$/.test(sha)) throw new Error('Not a commit in this repository, fetch it first: ' + ref);
    return sha;
  };
  const [baseSha, headSha] = [base, head].map(commit);
  const starts = git(['merge-base', '--all', baseSha, headSha], [0, 1]).toString().split('\n').filter(Boolean);
  if (starts.length !== 1) throw new Error(`Expected one merge base, found ${starts.length}`);
  const words = text(['diff-tree', '-r', '-z', '--raw', '--numstat', '--no-abbrev', '--no-renames', '--no-ext-diff', '--no-textconv', '--diff-algorithm=myers',
    starts[0], headSha]).split('\0');
  if (words.pop() !== '') throw new Error('The changed file list was cut short');
  const found = new Map();
  let at = 0;
  for (; words[at]?.startsWith(':'); at += 2) {
    const [, oldMode, newMode, oldOid, newOid, status] = /^:(\d{6}) (\d{6}) ([0-9a-f]{40}) ([0-9a-f]{40}) ([A-Z])$/.exec(words[at]) || [];
    if (!status || !words[at + 1] || found.has(words[at + 1])) throw new Error('Could not read the changed file list');
    found.set(words[at + 1], { path: words[at + 1], status, oldMode, newMode, oldOid, newOid });
  }
  for (const row of words.slice(at)) {
    const [, added, deleted, name] = /^(\d+|-)\t(\d+|-)\t([^]+)$/.exec(row) || [], file = found.get(name);
    if (!file || file.added !== undefined) throw new Error('Could not read the changed line counts');
    Object.assign(file, { added: added === '-' ? null : Number(added), deleted: deleted === '-' ? null : Number(deleted) });
  }
  const files = [...found.values()];
  if (files.some(({ added }) => added === undefined)) throw new Error('A changed file has no line counts');
  for (const file of files) {
    const low = file.path.toLowerCase();
    const text = low === CHECKS_LIST || (/\.json$/i.test(low) ? STORY.test(file.path) || ISOLATED.test(file.path) : file.added === 1 && file.deleted <= 1);
    if (!text || !['A', 'M'].includes(file.status) || !file.newMode.startsWith('100')) continue;
    const read = oid => git(['cat-file', 'blob', oid]);
    if (file.status === 'M') file.before = read(file.oldOid);
    file.after = read(file.newOid);
  }
  return { base: baseSha, head: headSha, merge_base: starts[0], files };
}

// The tier of a branch in a real repository. It never throws either.
function reviewTier({ base, head, issue, cwd } = {}) {
  try {
    const { files, ...pins } = readDiff({ base, head, cwd });
    return { ...pins, ...classifyDiff(files, { issue }) };
  } catch (error) {
    const { files, ...nothing } = classifyDiff([], { issue });
    return { base: base ?? null, head: head ?? null, merge_base: null, ...nothing, files, error: error.message, reasons: ['this diff could not be read: ' + error.message] };
  }
}

function describe(result) {
  const { tier, seats, pre_audit: audit, property_test: property, max_batch: batch } = result;
  const needs = [seats ? `${seats} blind ${tier === '0B' ? 'light review' : seats > 1 ? 'reviews' : 'review'}` : 'no blind review'];
  if (audit) needs.push('R600 pre-audit');
  if (property) needs.push('property or differential test');
  return [`Tier ${tier}: ${needs.join(', ')}. Up to ${batch} PRs in its batch.`,
    ...result.reasons.map(reason => '  ' + reason),
    ...(result.warnings || []).map(warning => '  WARN: ' + warning),
    ...(result.error ? [] : [`  ${result.changed_lines} changed lines, ${result.added_source_lines} added source lines, ${result.files.length} file(s)`])].join('\n');
}

function main(argv) {
  let options = {}, usage;
  try {
    options = parseArgs({ args: argv, options: { base: { type: 'string' }, head: { type: 'string' }, issue: { type: 'string' }, json: { type: 'boolean' } } }).values;
  } catch (error) { usage = error.message; }
  const result = reviewTier(options);
  if (usage) Object.assign(result, { error: usage, reasons: ['this diff could not be read: ' + usage] });
  console.log(options.json || argv.includes('--json') ? JSON.stringify(result) : describe(result));
  if (result.error) process.exitCode = 2;
}

module.exports = { MAX_SMALL, WARN_SOURCE, MAX_SOURCE, ORDER, TIERS, classifyDiff, readDiff, reviewTier };
if (require.main === module) main(process.argv.slice(2));
