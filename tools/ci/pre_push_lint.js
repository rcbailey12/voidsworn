'use strict';
// Default: branch diff. --staged includes the index, --include-worktree also includes
// unstaged and non-ignored new files. Set PR_BODY to check a draft saved-results note.
// --check-pr-body <file> checks only that PR body: marker on line 1, no em or en dashes, no closing words (R594).
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { execFileSync, execFile } = require('node:child_process');
const { parseArgs } = require('node:util');
const commits = require('../../contrib/opus/tools/main_commit_lint');
const shader = require('../../contrib/opus/tools/shader_pow_2092');
const fxLint = require('../../contrib/opus/tools/authored_fx_lint');
const big = require('./big_files');
const notes = require('./pr_checks');
const root = path.resolve(__dirname, '../..');
const tools = path.join(root, 'contrib/opus/tools');
const manifest = 'godot/render/test/shader_bank_manifest.txt';
const testFile = file => file.includes('/test/') && file.endsWith('.gd');
const marker = '<!-- kept on refresh: notes and evidence below -->';
// A Git hook can export repository paths, and run_all_checks.js exports VS_ROOT, which sends some checks to that folder
// instead of the snapshot they were started in. Neither may choose what this lint reads.
const redirects = ['GIT_DIR', 'GIT_WORK_TREE', 'GIT_COMMON_DIR', 'GIT_INDEX_FILE', 'VS_ROOT'];
const hot = /^(?:_process|_physics_process|step|_update_.*|_impact_at|_board_marks|_mod)$/;
const lines = s => s.split('\n').length;
const blank = s => s.replace(/[^\n]/g, ' ');

function checkManifest(source, report) {
  const seen = new Set();
  source.split('\n').forEach((row, i) => {
    const label = row.trim();
    if (!label || label.startsWith('#')) return;
    if (!/^[\w.-]+:[\w.-]+$/.test(label) || seen.has(label))
      report('L1-SHADER-MANIFEST', i + 1, 'Invalid or duplicate shader label ' + label);
    seen.add(label);
  });
  if (!seen.size) report('L1-SHADER-MANIFEST', 1, 'Missing shader labels');
}

function checkShader(file, source, added, report) {
  const embedded = file.endsWith('.gd');
  const blocks = embedded ? shader.shaderBlocks(source) : [{ start: 0, body: source }];
  for (const { start, body } of blocks) {
    const code = body.replace(/\/\*[\s\S]*?\*\/|\/\/[^\n]*/g, blank);
    const lineAt = i => lines(source.slice(0, start + i));
    for (const { index, call } of shader.offendersAt(code)) {
      const line = lineAt(index);
      if (call.split('\n').some((_, n) => added.has(line + n)))
        report('SHADER-POW', line, 'Square by multiplication or guard the base: ' + call);
    }
    if (embedded && !file.endsWith('/fx_shaders.gd')) continue;
    for (const m of code.matchAll(/\bnormalize\s*\(/g)) {
      const line = lineAt(m.index);
      const call = argumentsAt(code, m.index + m[0].length - 1);
      if (!call || !call.args.length || !code.slice(m.index, call.end + 1).split('\n').some((_, n) => added.has(line + n))) continue;
      const arg = call.args[0];
      const literal = /^vec3\s*\(([^()]*)\)$/.exec(arg);
      if (literal) {
        const values = literal[1].split(',').map(Number);
        if (values.every(Number.isFinite) && values.some(Boolean)) continue;
      }
      const before = code.slice(0, m.index).split('\n').slice(-4).join('').replace(/\s/g, '');
      const v = arg.replace(/\s/g, '');
      if (before.includes('length(' + v + ')') || before.includes('dot(' + v + ',' + v + ')') ||
          /snorm\([^{}]*\)\{[^{}]*$/.test(before) || /^snorm\s*\(/.test(arg)) continue;
      report('L1-SHADER-NORM', line, 'Guard zero length or use snorm()', 'warning');
    }
  }
}

// Opaque string tokens keep quoted calls, comments, and delimiters out of the
// statement parser. Keep the original physical lines for diff attribution.
function statements(source) {
  const strings = [], rows = [];
  const code = source.replace(/"""[\s\S]*?"""|'''[\s\S]*?'''|"(?:\\.|[^"\\\n])*"|'(?:\\.|[^'\\\n])*'|#[^\n]*/g, s => {
    if (s.startsWith('#') || s.startsWith('"""') || s.startsWith("'''")) return blank(s);
    const value = s.slice(1, -1);
    let id = strings.indexOf(value);
    if (id < 0) id = strings.push(value) - 1;
    return '@' + id;
  });
  let text = '', depth = 0, indent = 0, start = 0;
  code.split('\n').forEach((line, i) => {
    if (!text) { indent = line.match(/^\s*/)[0].length; start = i + 1; }
    text += line;
    for (const c of line) {
      if ('([{'.includes(c)) depth++;
      if (')]}'.includes(c)) depth--;
    }
    if (depth > 0 || /\\\s*$/.test(line)) { text = text.replace(/\\\s*$/, '') + '\n'; return; }
    if (text.trim()) rows.push({ text, indent, start });
    text = '';
  });
  return { rows, strings };
}

function argumentsAt(text, open) {
  let depth = 1, start = open + 1;
  const args = [];
  for (let i = start; i < text.length; i++) {
    if ('([{'.includes(text[i])) depth++;
    if (')]}'.includes(text[i])) depth--;
    if (!depth || (depth === 1 && text[i] === ',')) {
      const arg = text.slice(start, i).trim();
      if (arg) args.push(arg);
      if (!depth) return { args, end: i };
      start = i + 1;
    }
  }
}

function checkScript(file, source, added, report) {
  const { rows, strings } = statements(source);
  const literal = token => /^@(\d+)$/.test(token) ? strings[Number(token.slice(1))] : '';
  const blocks = [], exits = [];
  const paths = new Map(), removed = new Set();
  let isolated = false;
  if (testFile(file)) for (const { text } of rows) {
    const binding = /\b(?:const|var)\s+(\w+)[\w :]*=\s*(@\d+)/.exec(text);
    if (binding) paths.set(binding[1], binding[2]);
    for (const m of text.matchAll(/\bremove(?:_absolute)?\s*\(\s*(?:ProjectSettings\.globalize_path\(\s*)?(@\d+|\w+)/g))
      removed.add(m[1]);
    const guard = /globalize_path\((@\d+)\).*\.contains\((@\d+)\)/.exec(text);
    if (guard && literal(guard[1]) === 'user://' && literal(guard[2]).includes('/godot_checks/xdg/')) isolated = true;
  }
  for (const row of rows) {
    const { text, start, indent } = row;
    while (blocks.length && blocks.at(-1).indent >= indent) blocks.pop();
    while (exits.length && exits.at(-1).indent > indent) exits.pop();
    const header = /^\s*(?:static\s+)?func\s+(\w+)/.exec(text);
    if (header) exits.length = 0;
    const fn = header?.[1] || blocks.findLast(b => b.fn)?.fn;
    const early = /^\s*if\s+(?:not\s+|!)\s*([\w.]*has_meta\s*\([^)]*\))\s*:/.exec(text);
    if (early && /:\s*(?:return|continue|break)\b/.test(text)) exits.push({ indent, guard: early[1] });
    if (/^\s*(?:return|continue|break)\b/.test(text) && blocks.at(-1)?.early)
      exits.push({ indent: blocks.at(-1).indent, guard: blocks.at(-1).early });
    for (const m of text.matchAll(/\b(get_meta|get_or_add|get|load|open(?:_encrypted(?:_with_pass)?|_compressed)?|save(?:_png|_jpg|_webp|_exr)?|make_dir(?:_recursive)?(?:_absolute)?)\s*\(/g)) {
      const name = m[1], before = text.slice(0, m.index);
      const call = argumentsAt(text, m.index + m[0].length - 1);
      if (!call) continue;
      const { args, end } = call;
      const line = start + lines(before) - 1;
      if (!text.slice(m.index, end + 1).split('\n').some((_, n) => added.has(line + n))) continue;
      const [key, fallback] = args;
      if (name === 'get_meta' && args.length === 1) {
        const receiver = /([\w.]+\.)\s*$/.exec(before)?.[1] || 'self.';
        const matches = s => [...s.matchAll(/([\w.]+\.)?has_meta\s*\(([^)]*)\)/g)].some(g =>
          (g[1] || 'self.') === receiver && g[2].replace(/\s/g, '') === key.replace(/\s/g, ''));
        const positive = s => !/\bor\b|\|\|/.test(s) &&
          s.split(/\band\b|&&/).some(part => matches(part) && !/(?:\bnot\s+|!)\s*[\w.]*has_meta\b/.test(part));
        const guarded = blocks.some(b => b.condition && positive(b.condition)) ||
          exits.some(b => matches(b.guard)) || positive(before) ||
          positive(text.slice(end + 1).match(/^[\s)]*if\s+(.+?)\s+else\b/)?.[1] || '');
        if (!guarded) report('L1-META', line, 'Guard get_meta with matching has_meta or supply a default');
      } else if ((name === 'get' || name === 'get_or_add') && /\.\s*$/.test(before) && fallback) {
        if (name === 'get' && /[\w@)\]]\s*\[/.test(fallback))
          report('L1-EAGER-GET', line, 'Index only after checking the key');
        else if (hot.test(fn) && /^(?:\{\s*\}|\[\s*\])$/.test(fallback))
          report('L1-EAGER-GET', line, 'Avoid allocating an empty default in ' + fn);
      } else if (name === 'load' && hot.test(fn) && fn !== '_mod' && !testFile(file) &&
                 literal(key?.match(/^@\d+/)?.[0]).startsWith('res://')) {
        report('L1-HOT-LOAD', line, 'Move load to setup or preload');
      } else if (testFile(file) && !isolated && /^(?:open|save|make_dir)/.test(name)) {
        if (name.startsWith('open') && !/\b\w*WRITE\w*\b/.test(fallback || '')) continue;
        for (const arg of args) {
          const token = arg.match(/^(?:ProjectSettings\.globalize_path\(\s*)?(@\d+|\w+)/)?.[1];
          const value = paths.get(token) || token;
          if (literal(value).startsWith('user://') && !removed.has(token) && !removed.has(value))
            report('L1-TEST-USERDIR', line, 'Isolate the test profile or clean up the written path');
        }
      }
    }
    if (/:\s*$/.test(text)) blocks.push({ indent, fn: header?.[1], early: early?.[1],
      condition: /^\s*(?:if|elif|while)\s/.test(text) ? text : '' });
  }
}

function scan(file, source, added, report) {
  if (file === manifest) return checkManifest(source, report);
  if (file.endsWith('.gd')) checkScript(file, source, added, report);
  if (/\.(gd|gdshader|gdshaderinc)$/.test(file)) checkShader(file, source, added, report);
}

// The three body faults that cost blind review rounds with no code to read (R594). tools/ci/pr_preflight.js uses this too.
function bodyProblems(body) {
  const text = String(body ?? '').replace(/\r\n?/g, '\n'), found = [];
  const add = (index, message) => found.push({ line: lines(text.slice(0, index)), message });
  if (text.split('\n')[0] !== marker) add(0, 'Line 1 must be exactly ' + marker);
  for (const m of text.matchAll(/[\u2013\u2014]|&(?:[mn]dash|#821[12]|#x201[34]);/gi)) add(m.index, 'Remove the em or en dash');
  // GitHub closes on #N, owner/repo#N, GH-N and full links, also inside Markdown emphasis or a link label.
  const ref = String.raw`(?:(?:[\w.-]+/[\w.-]+)?#\d|GH-\d|https?://github\.com/[^\s/]+/[^\s/]+/(?:issues|pull)/\d)`;
  const closing = new RegExp(String.raw`\b(?:close[sd]?|fix(?:e[sd])?|resolve[sd]?)[*_]*(?::\s*|\s+)[[*_<(\x60]*` + ref, 'gi');
  for (const m of text.matchAll(closing)) add(m.index, 'Use Refs, not a closing word: ' + m[0].replace(/\s+/g, ' ') + '...');
  return found.sort((a, b) => a.line - b.line);
}

const opts = { cwd: root, encoding: 'utf8', maxBuffer: 64 * 1024 * 1024, windowsHide: true };
const git = (args, extra = {}) => execFileSync('git', args, { ...opts, stdio: ['pipe','pipe','pipe'], ...extra });
const nul = s => s.split('\0').filter(Boolean);

function checkCommits(log, report, { requireRefs = true } = {}) {
  const fields = log.split('\0');
  for (let i = 0; i + 1 < fields.length; i += 2) {
    const sha = fields[i], message = fields[i + 1];
    if (requireRefs && !/\bRefs #\d+\b/.test(message)) report('COMMIT', 0, sha + ' needs Refs #N');
    // Apply the standing-issue matcher to every issue, including qualified references.
    const repos = new Set(['rcbailey12/voidsworn']);
    for (const m of message.matchAll(/([\w.-]+\/[\w.-]+)(?=#\d|\/issues\/\d)/g)) repos.add(m[1]);
    for (const repo of repos) {
      const errors = commits.lint([{ sha, message }], { has: () => true }, repo);
      if (errors.length) { report('COMMIT', 0, errors[0]); break; }
    }
  }
}

function checkCli(rule, script, args, command = process.execPath, expected = []) {
  return new Promise(resolve => {
    execFile(command, [script, ...args], opts, (error, stdout, stderr) => {
      const missing = expected.find(text => !stdout.includes(text));
      resolve(error ? [rule, 0, (stdout + stderr).replace(/^PASS.*\r?\n/gm, '').trim() || error.message]
        : missing ? [rule, 0, 'The check ended without its result: ' + missing] : null);
    });
  });
}

function addedLines(base, tree, file, previous) {
  const diff = git(['diff', '--no-color', '--no-ext-diff', '--no-textconv', '-M', '-U0',
    base, tree, '--', file, ...(previous ? [previous] : [])]);
  const added = new Set();
  for (const [, first, count] of diff.matchAll(/^@@ -[\d,]+ \+(\d+)(?:,(\d+))? @@/gm)) {
    for (let i = 0; i < Number(count ?? 1); i++) added.add(Number(first) + i);
  }
  return added;
}

// Write the chosen files of a tree to a new folder that is its own Git repository.
function snapshot(tmp, name, tree, specs, keep) {
  const dir = path.join(tmp, name);
  fs.mkdirSync(dir);
  const index = { env: { ...process.env, GIT_INDEX_FILE: path.join(tmp, name + '.index') } };
  git(['read-tree', tree], index);
  const files = nul(git(['ls-tree', '-r', '-z', tree, '--', ...specs]))
    .filter(row => row.startsWith('100')).map(row => row.slice(row.indexOf('\t') + 1)).filter(keep);
  if (files.length) git(['checkout-index', '--prefix=' + dir.replace(/\\/g, '/') + '/', '-z', '--stdin'],
    { ...index, input: files.join('\0') + '\0' });
  git(['init', '-q'], { cwd: dir });
  return dir;
}

// Use the checkout directly only when the disk readers see the requested
// sources. Sparse, mixed or dirty checkouts get a source-only snapshot.
function sourceRoot(tmp, tree) {
  const extra = git(['ls-files', '-z', '--others', '--', 'godot']);
  if (!/\.(gd|gdshader|tscn|tres|py|js|json|txt)\0/.test(extra) && !git(['diff', '--name-only', tree, '--', 'godot']) &&
      !/^S /m.test(git(['ls-files', '-t', '--', 'godot']))) return root;
  const dir = snapshot(tmp, 'snapshot', tree, ['godot'], f => /\.(gd|gdshader|gdshaderinc|tscn|tres|py)$/.test(f) ||
    /^godot\/audio\/.*\.(js|json)$/.test(f) || f === manifest || f === 'godot/tools/ci/godot_checks.txt');
  const localTools = path.join(dir, 'contrib/opus/tools');
  fs.mkdirSync(localTools, { recursive: true });
  for (const name of ['gpu_statics_tests.js','authored_fx_lint.js','ci_diff_base.js'])
    fs.copyFileSync(path.join(tools, name), path.join(localTools, name));
  return dir;
}

// Three standing rows that let red heads into blind review (issue 4361). Each takes about 2 s or less.
const standing = 'contrib/opus/tools/';
const pictureTools = [standing + 'picture_provenance_selftest.py', 'tools/picture_provenance.py'];
const sourceTools = [standing + 'source_text_4084_tests.js', standing + 'gdscript_scan.js'];
const skillTools = [standing + 'skills_mirror_tests.js', standing + 'sync_skills.js'];
const skillDirs = ['.agents/skills', '.claude/skills'];
// The full picture self-test starts Godot and takes over 30 s. Its two source sweeps come first and are what fails on a
// normal change, so run the real function and stop where it makes its first test picture. CI runs all of it.
// The sweeps only read text. Pillow is replaced by an empty stand-in, so a PC without it still gets a real answer.
const pictureSweep = `
import sys
from pathlib import Path
from unittest.mock import MagicMock
for name in ('PIL', 'PIL.Image', 'PIL.ImageChops', 'PIL.ImageDraw', 'PIL.ImageFont', 'PIL.ImageSequence', 'PIL.ImageStat'):
    sys.modules[name] = MagicMock()
sys.path.insert(0, str(Path(sys.argv[1]) / 'contrib/opus/tools'))
import picture_provenance_selftest as test
class Swept(Exception):
    pass
def stop(*_args, **_kwargs):
    raise Swept
test.Image.new = stop
try:
    test.checks(Path(sys.argv[2]))
except Swept:
    pass
except AssertionError as error:
    sys.exit('FAIL ' + str(error))
`;

function checkStanding(tmp, tree, paths, pending) {
  const picture = paths.some(f => f.endsWith('.gd') || pictureTools.includes(f));
  const source = paths.some(f => (f.startsWith('godot/') && f.endsWith('.gd')) || sourceTools.includes(f));
  const skills = paths.some(f => skillDirs.some(dir => f.startsWith(dir + '/')) || skillTools.includes(f));
  if (!picture && !source && !skills) return;
  // These rows read the disk, so give them a snapshot unless the disk is exactly the tree being checked.
  const specs = [...(picture || source ? [':(glob)**/*.gd'] : []), ...skillDirs, ...pictureTools, ...sourceTools, ...skillTools];
  let dir = root;
  if (git(['ls-files', '-z', '--others', '--', ...specs]) || git(['diff', '--name-only', tree, '--', ...specs]) ||
      /^S /m.test(git(['ls-files', '-t', '--', ...specs]))) {
    // ls-tree takes no glob, so the filter picks the scripts.
    dir = snapshot(tmp, 'standing', tree, [], f => ((picture || source) && f.endsWith('.gd')) ||
      specs.includes(f) || skillDirs.some(d => f.startsWith(d + '/')));
    // One sweep lists its files with git grep, which reads the index.
    if (picture) git(['add', '-f', '.'], { cwd: dir });
  }
  const script = name => path.join(dir, standing, name);
  if (source) pending.push(checkCli('SOURCE-TEXT', script('source_text_4084_tests.js'), []));
  if (skills) pending.push(checkCli('SKILLS-MIRROR', script('skills_mirror_tests.js'), []));
  if (picture) {
    const python = require('../../contrib/opus/tools/find_python').findPython();
    const folder = path.join(tmp, 'picture');
    fs.mkdirSync(folder);
    pending.push(python ? checkCli('PICTURE-STAMP', '-c', [pictureSweep, dir, folder], python, ['PASS capture save sweep', 'PASS stage sweep'])
      : ['PICTURE-STAMP', 0, 'Not checked: no working Python 3 here. Set PYTHON to one. A script changed, so this cannot pass unchecked']);
  }
}

function checkGodot(tmp, tree, base, changed, renamed, report, pending) {
  const dir = sourceRoot(tmp, tree);
  const localTools = path.join(dir, 'contrib/opus/tools');
  pending.push(checkCli('GPU-STATICS', path.join(localTools, 'gpu_statics_tests.js'), []));
  const read = file => fs.readFileSync(path.join(dir, file), 'utf8');
  for (const [file, status] of changed) {
    if (!file.startsWith('godot/') || (!/\.(gd|gdshader|gdshaderinc)$/.test(file) && file !== manifest)) continue;
    if (status === 'D' && file !== manifest) continue;
    const source = status === 'D' ? '' : read(file);
    scan(file, source, addedLines(base, tree, file, renamed.get(file)), (rule, line, message, severity) =>
      report(rule, line, message, severity, file));
  }

  // wired_check uses ls-files for its universe. Give it just the new tests
  // and the real list, without audio manifests that require all binary assets.
  const tests = [...changed.keys()].filter(f => f.startsWith('godot/') && testFile(f) && changed.get(f) === 'A');
  if (tests.length) {
    const wired = path.join(tmp, 'wired');
    const list = 'godot/tools/ci/godot_checks.txt';
    fs.mkdirSync(path.dirname(path.join(wired, list)), { recursive: true });
    if (fs.existsSync(path.join(dir, list))) fs.copyFileSync(path.join(dir, list), path.join(wired, list));
    for (const file of tests) {
      fs.mkdirSync(path.dirname(path.join(wired, file)), { recursive: true });
      fs.writeFileSync(path.join(wired, file), '');
    }
    git(['init', '-q'], { cwd: wired });
    git(['add', '-f', 'godot'], { cwd: wired });
    pending.push(checkCli('WIRED', path.join(tools, 'wired_check.js'), [wired, '--strict', '--list', String(tests.length)]));
  }
  const fx = require(path.join(localTools, 'authored_fx_lint.js'));
  const sources = fx.filesToCheck(dir, true);
  // Whole tree (R594): a changed caller can put the finding in an unchanged shader file.
  if ([...changed.keys()].some(fx.affectsTree)) {
    const hits = fx.scanFiles(new Map(sources.map(file => [file, read(file)])));
    // The exceptions come from the tree being checked, like the scripts. The disk may hold another list.
    const allowed = JSON.parse(git(['show', tree + ':contrib/opus/tools/authored_fx_allow.json']));
    for (const hit of fx.overBudget([...hits.values()].flat(), allowed))
      report('AUTHORED-FX', hit.line, (hit.rule || '6.9a') + ' ' + hit.shape + ' in ' + hit.function, 'error', hit.file);
  }
}

function run(options, tmp, report, pending) {
  const ref = options.base || 'origin/main';
  if (ref.startsWith('-')) throw new Error('Invalid base');
  if (options.staged && options['include-worktree']) throw new Error('Choose --staged or --include-worktree');
  const base = git(['merge-base', ref, 'HEAD']).trim();
  pending.push(checkCli('BIG-FILE', path.join(__dirname, 'big_files.js'),
    ['--base', base, ...(options.staged ? [] : ['--include-worktree'])]));
  let tree = 'HEAD';
  if (options.staged) tree = git(['write-tree']).trim();
  if (options['include-worktree']) {
    const env = { ...process.env, GIT_INDEX_FILE: path.join(tmp, 'index') };
    fs.copyFileSync(path.resolve(root, git(['rev-parse', '--git-path', 'index']).trim()), env.GIT_INDEX_FILE);
    git(['add', '-A'], { env });
    tree = git(['write-tree'], { env }).trim();
  }
  // Keep filenames NUL-delimited. Only object IDs go to the line-based
  // cat-file batch protocol, even for a path containing a newline.
  const raw = nul(git(['diff', '--raw', '--no-abbrev', '-z', '-M', base, tree, '--']));
  const changed = new Map(), renamed = new Map(), blobs = new Map();
  for (let i = 0; i < raw.length;) {
    const [, mode, , oid, status] = raw[i++].split(' ');
    const file = raw[i++];
    let target = file;
    if (status.startsWith('R')) {
      target = raw[i++];
      changed.set(file, 'D');
      changed.set(target, 'A');
      renamed.set(target, file);
    } else changed.set(file, status);
    if (mode.startsWith('100') && !big.isExempt(target)) blobs.set(target, oid);
  }
  pending.push(checkCli('EM-DASH', path.join(tools, 'check_em_dashes.js'), [base + '..' + tree]));
  // Issue 4581 (UI-BIBLE-LOCK-1, Wave 1 PR A, Refs 4366): the one Voidsworn voice gate, run on every push. Its ceilings
  // live in tools/ci/ui_voice_lint_baseline.json; a new violation above any ceiling fails the push. Gate the hooks on
  // the lint files being present so pre_push_lint_tests' synthetic-fixture git repo (which does not copy them in)
  // does not try to spawn a missing script.
  // Neon R1 Blocker 2 and R2 Blocker 3: run the scan against a snapshot of the committed tree when the disk differs
  // (edited, untracked, OR sparse-excluded under the voice specs; the live-tree UI-VOICE-TESTS scan that used to leak
  // raw disk reads has been removed, so UI-VOICE-TESTS is pure fixture unit tests now). The lint resolves its baseline
  // from the scanned root first, so the snapshot's baseline is what the gate ratchets against.
  const voiceLint = path.join(__dirname, 'ui_voice_lint.js');
  const voiceLintTests = path.join(__dirname, 'ui_voice_lint_tests.js');
  if (fs.existsSync(voiceLint)) {
    const voiceSpecs = ['godot/ui', 'godot/campaign', 'godot/scenes/battle',
      'godot/main', 'godot/rules/rules.gd',
      'godot/rules/data/tables.json', 'godot/campaign/data/campaign_tables.json',
      'tools/ci/ui_voice_lint.js', 'tools/ci/ui_voice_lint_baseline.json'];
    let voiceRoot = root;
    if (git(['ls-files', '-z', '--others', '--', ...voiceSpecs]) ||
        git(['diff', '--name-only', tree, '--', ...voiceSpecs]) ||
        /^S /m.test(git(['ls-files', '-t', '--', ...voiceSpecs]))) {
      voiceRoot = snapshot(tmp, 'voice', tree, voiceSpecs, f =>
        f.endsWith('.gd') || f.endsWith('.json') || f === 'tools/ci/ui_voice_lint.js');
    }
    pending.push(checkCli('UI-VOICE', path.join(voiceRoot, 'tools/ci/ui_voice_lint.js'), [voiceRoot]));
  }
  if (fs.existsSync(voiceLintTests)) pending.push(checkCli('UI-VOICE-TESTS', voiceLintTests, []));
  // Refs #4225: GitHub "Update branch" merge commits do not carry Refs #N, so skip merges for
  // the Refs #N check while still checking every commit (including merges) for closing words.
  checkCommits(git(['log', '--no-merges', '-z', '--format=%h%x00%B', ref + '..HEAD', '--']), report, { requireRefs: true });
  checkCommits(git(['log', '--merges', '-z', '--format=%h%x00%B', ref + '..HEAD', '--']), report, { requireRefs: false });
  const paths = [...changed.keys()];
  if (notes.savedResultsChanged(paths) && !notes.hasRulesChange(process.env.PR_BODY || ''))
    report('SAVED-RESULTS', 0, 'Add a nonempty Rules change: line to the PR body', 'warning');

  // Same allowlist and ceiling as big_files --include-worktree. Also check exact
  // index blob sizes and non-ignored new files, which its filesystem scan skips.
  if (tree !== 'HEAD' && blobs.size) {
    const allow = big.loadAllowlist();
    const bytes = git(['cat-file', '--batch-check=%(objectsize)'],
      { input: [...blobs.values()].join('\n') + '\n' }).trimEnd().split(/\r?\n/);
    if (bytes.length !== blobs.size || bytes.some(n => !/^\d+$/.test(n))) throw new Error('Cannot verify snapshot sizes');
    const entries = [...blobs.keys()].map((file, i) => ({ path: file, bytes: Number(bytes[i]) }));
    for (const v of big.findViolations(entries, allow.files, allow.limitBytes)) report('BIG-FILE', 0, big.failLine(v));
  }
  checkStanding(tmp, tree, paths, pending);
  if (paths.some(f => f.startsWith('godot/') || fxLint.affectsTree(f))) checkGodot(tmp, tree, base, changed, renamed, report, pending);
}

async function main() {
  for (const name of redirects) delete process.env[name];
  const start = Date.now(), findings = [], pending = [];
  const report = (rule, line, message, severity = 'error', file = '') =>
    findings.push({ rule, file, line, message, severity });
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'vs_lint_'));
  try {
    const { values } = parseArgs({ options: { base: { type: 'string' }, staged: { type: 'boolean' },
      'include-worktree': { type: 'boolean' }, json: { type: 'boolean' }, 'check-pr-body': { type: 'string' } } });
    if (values['check-pr-body'] === undefined) run(values, tmp, report, pending);
    else for (const { line, message } of bodyProblems(fs.readFileSync(values['check-pr-body'], 'utf8')))
      report('PR-BODY', line, message, 'error', values['check-pr-body']);
  } catch (e) { report('GATE', 0, e.message); }
  finally {
    for (const failure of await Promise.all(pending)) {
      if (failure) report(...failure);
    }
    fs.rmSync(tmp, { recursive: true, force: true, maxRetries: 3 });
  }
  const ok = !findings.some(f => f.severity === 'error');
  const elapsedMs = Date.now() - start;
  if (process.argv.includes('--json')) console.log(JSON.stringify({ ok, elapsedMs, findings }));
  else {
    for (const f of findings) console.log([f.severity, f.rule, f.file && f.file + ':' + f.line, f.message].filter(Boolean).join(' '));
    console.log((ok ? 'PASS' : 'FAIL') + ' pre_push_lint (' + elapsedMs + ' ms)');
  }
  if (!ok) process.exitCode = 1;
}
if (require.main === module) main();
module.exports = { scan, checkCommits, bodyProblems, redirects };
