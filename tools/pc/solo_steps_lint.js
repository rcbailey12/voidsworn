'use strict';
// Issue 3182: a job bat that forces PC_GPU_MODE=solo on a step that measures no frame time makes every other GPU job wait
// for it, and makes its own steps wait for every other job (LIGHT3062R3 sat an hour behind other jobs' 34 to 123 minute
// solo steps: debris look rows, idle clips, a memory probe). Solo is for frame-time measurements (RULEBOOK 3.4).
// This lint reads each watchdog step that runs while a bat has set PC_GPU_MODE=solo and asks the watchdog's own
// classifier (gpu_slots.js modeFor) whether the step would take solo by itself. A step that would not is flagged,
// unless the line right above the set says why: rem PC_GPU_SOLO_WHY=<reason>.
// Issue 3242: a bat setting PC_GPU_MODE=shared must also set PC_GPU_SHARED_WHY to a nonempty reason.
// Issue 3305: live jobs must not name the frozen hand-placed ship job.
// Issue 3297: check booking gates across PC tools and every seat's PC queue wrappers, including templates.
// Usage: node tools/pc/solo_steps_lint.js [file.bat ...]   (default: also checks solo steps in contrib/*/pc bats)
const fs = require('fs');
const path = require('path');
const { modeFor } = require('./gpu_slots');

const repo = path.resolve(__dirname, '../..');
const godotProject = path.join(repo, 'godot');
const STEP = /(?:%JW%"?\s+run|tmo\.bat"?|%TMO%"?)\s+(?:%[A-Z_]+%|\d+)\s+("[^"]+"|\S+)\s*(.*)$/i;
const FROZEN_SHIP_JOB = /\bship_job[\\/]ship_job\.bat\b/i;
// Retired one-offs only. The 2460 launcher is explicitly out of the queue in backlog_path.md.
const RETIRED_SHIP_JOBS = new Set([
  'contrib/opus/pc/2460/OPUS2460_REBAKE.bat',
  ...['C10_A', 'C10_B', 'C11_A', 'C11_B', 'C12_A', 'C12_B', 'EXPORT_E2', 'EXPORT_F', 'EXPORT_G']
    .map(suffix => 'tools/pc/jobs/OPUS1291_' + suffix + '.bat'),
]);
const QUEUE_TOKEN = '(?:%PC_GPU_QUEUE_TOKEN%|!PC_GPU_QUEUE_TOKEN!)';
const EMPTY_TOKEN_FIELD = '(?:""|"x"|x|\\[\\])';
const TOKEN_FIELD = '["x\\[]*' + QUEUE_TOKEN + '["\\]]*';
const EQUALS = '\\s*(?:==|equ|neq)\\s*';
const EMPTY_TOKEN_TEST = new RegExp('\\bif\\s+(?:/i\\s+)?(?:not\\s+)?(?:' + TOKEN_FIELD + EQUALS + EMPTY_TOKEN_FIELD +
  '|' + EMPTY_TOKEN_FIELD + EQUALS + TOKEN_FIELD + ')(?=\\s|[(&|]|$)', 'i');

function stepArgs(rest, vars) {
  // Expand the bat's own simple variables, drop redirects and later commands on the same line, then point the project
  // path at this checkout's godot folder. A step naming no scene or script must not fall back to the main scene here.
  const expanded = rest.replace(/%([A-Z0-9_]+)%/gi, (whole, name) => vars.get(name.toUpperCase()) ?? whole);
  const args = expanded.replace(/\s+(?:\d?>>?|&|\|\|?)\s*.*$/, '');
  const project = /res:\/\/|--script\s/i.test(args) ? godotProject : path.join(godotProject, 'no-main-scene-fallback');
  return args.replace(/--path\s+(?:"[^"]*"|\S+)/i, `--path "${project}"`);
}

function lintText(text, name = 'bat', { checksSolo = true } = {}) {
  const lines = text.split(/\r?\n/);
  const vars = new Map();
  for (const line of lines) {
    const assign = /^\s*set\s+"([A-Z0-9_]+)=([^"]*)"\s*$/i.exec(line) || /^\s*set\s+([A-Z0-9_]+)=(.*?)\s*$/i.exec(line);
    if (assign) vars.set(assign[1].toUpperCase(), assign[2]);
  }
  const labels = new Map();
  lines.forEach((line, index) => {
    const label = /^\s*:([A-Za-z0-9_]+)\s*$/.exec(line);
    if (label) labels.set(label[1].toLowerCase(), index);
  });
  const problems = new Map();
  const frozen = [];
  const sharedSets = [];
  let setsSharedWhy = false;
  lines.forEach((line, index) => {
    if (/^\s*@?(?:rem\b|::)/i.test(line)) return;
    const expanded = line.replace(/%([A-Z0-9_]+)%/gi, (whole, variable) => {
      const value = vars.get(variable.toUpperCase());
      // A complete frozen path is already reported on its assignment. Still check a directory joined to the bat name.
      return value !== undefined && !FROZEN_SHIP_JOB.test(value) ? value : whole;
    });
    if (!RETIRED_SHIP_JOBS.has(name) && (FROZEN_SHIP_JOB.test(line) || FROZEN_SHIP_JOB.test(expanded))) {
      frozen.push(name + ':' + (index + 1) + ': use tools_live pc/jobs/ship_job.bat, not the frozen ship_job folder');
    }
    const assignment = /(?:^|[&|(])\s*@?(?:if\s+.*?\s+)?set\s+(?:"(PC_GPU_MODE|PC_GPU_SHARED_WHY)=([^"]*)"|(PC_GPU_MODE|PC_GPU_SHARED_WHY)=([^&|<>)]*))/gi;
    for (const [, quotedName, quotedValue, bareName, bareValue] of line.matchAll(assignment)) {
      const variable = (quotedName || bareName).toUpperCase();
      const value = (quotedValue ?? bareValue).trim();
      if (variable === 'PC_GPU_MODE' && value.toLowerCase() === 'shared') sharedSets.push(index);
      if (variable === 'PC_GPU_SHARED_WHY' && value) setsSharedWhy = true;
    }
  });
  if (!checksSolo) return frozen;
  if (!setsSharedWhy) {
    for (const index of sharedSets) {
      problems.set(index, `${name}:${index + 1}: PC_GPU_MODE=shared requires a nonempty PC_GPU_SHARED_WHY assignment`);
    }
  }
  const visited = new Set();
  // Walk from a line with the solo state the bat has there, following "call :label" into subroutines and goto jumps, so
  // a step in a subroutine called while solo is set counts as forced solo (LIGHT3062R3 set solo, then called :one).
  function walk(from, solo, why, depth) {
    const key = `${from}|${solo}|${why}`;
    if (visited.has(key) || depth > 64) return;
    visited.add(key);
    let previous = '';
    for (let index = from; index < lines.length; index++) {
      const line = lines[index];
      if (/^\s*(?:rem\b|::)/i.test(line)) { previous = line; continue; }
      const set = /^\s*set\s+"?PC_GPU_MODE=([a-z]*)"?\s*$/i.exec(line);
      if (set) {
        solo = set[1].toLowerCase() === 'solo';
        const reason = /^\s*rem\s+PC_GPU_SOLO_WHY=\s*(\S.*)$/i.exec(previous);
        why = solo && reason ? reason[1].trim() : '';
      } else if (solo && !why) {
        for (const call of line.matchAll(/\bcall\s+:([A-Za-z0-9_]+)/gi)) {
          const target = labels.get(call[1].toLowerCase());
          if (target !== undefined) walk(target, true, '', depth + 1);
        }
        const step = STEP.exec(line);
        if (step) check(step, line, index);
      }
      // Labels fall through; a goto jumps (both ways when conditional); exit /b or goto :eof at line start ends the path.
      const jump = /\bgoto\s+:?([A-Za-z0-9_]+)/i.exec(line);
      if (jump && jump[1].toLowerCase() !== 'eof' && labels.has(jump[1].toLowerCase())) {
        walk(labels.get(jump[1].toLowerCase()), solo, why, depth + 1);
        if (/^\s*goto\b/i.test(line)) return;
      }
      if (/^\s*(?:exit\s+\/b|goto\s+:?eof)\b/i.test(line)) return;
      if (line.trim()) previous = line;
    }
  }
  function check(step, line, index) {
    const exe = step[1].replace(/"/g, '');
    const godot = /GODOT|\bGD\b|godot/i.test(exe);
    const blender = /BLENDER|blender/i.test(exe);
    const args = stepArgs(step[2], vars).replace(/(^|\s)-s\s/, '$1--script ');
    // A script the bat copies in at run time cannot be read here: the lint cannot tell, so it does not flag.
    const script = /--script\s+(?:"([^"]+)"|(\S+))/.exec(args);
    if (script && !/^res:\/\//.test(script[1] || script[2]) && !fs.existsSync(path.resolve(repo, script[1] || script[2]))) return;
    const mode = godot ? modeFor('Godot_v4.7.2-stable_win64.exe', args, repo, '') : '';
    // Headless Godot and non-GPU tools never take a claim, forced or not, so they cannot hold the card.
    if ((godot && mode === 'shared') || blender) {
      problems.set(index, `${name}:${index + 1}: step forced solo but measures no frame time ` +
        `(drop PC_GPU_MODE=solo there, or add "rem PC_GPU_SOLO_WHY=<reason>" right above the set): ${line.trim().slice(0, 160)}`);
    }
  }
  walk(0, false, '', 0);
  // A subroutine may set solo itself, so walk each label too as an entry with solo off.
  for (const index of labels.values()) walk(index, false, '', 0);
  return [...frozen, ...[...problems.keys()].sort((a, b) => a - b).map(index => problems.get(index))];
}

function lintFiles(files, { allSolo = true } = {}) {
  return files.flatMap(file => {
    const name = path.relative(repo, file).replace(/\\/g, '/');
    const source = fs.readFileSync(file, 'utf8');
    const checksSolo = allSolo || /^(?:tools\/pc\/jobs|contrib\/[^/]+\/pc)\//i.test(name);
    return [...lintText(source, name, { checksSolo: checksSolo && /\.bat$/i.test(name) }), ...lintBooking(source, name)];
  });
}

function lintBooking(source, name) {
  return source.split(/\r?\n/).flatMap((line, index) => {
    if (/^\s*@?(?:rem\b|::)/i.test(line)) return [];
    // A token identifies a launch, including staged jobs. A chained check of
    // the actual queue mode is fine, but a bare token presence test is not.
    const guard = /\bif\s+(?:not\s+)?defined\s+PC_GPU_QUEUE_TOKEN\b(.*)/i.exec(line);
    const modeCheck = /^\s+if\s+(?:\/i\s+)?(?:not\s+)?["']?(?:%PC_GPU_QUEUE_MODE%|!PC_GPU_QUEUE_MODE!)["']?\s*(?:==|equ\s+|neq\s+)["']?(?:shared|staged|solo)(?=["'\s(]|$)/i;
    if (!(guard && !modeCheck.test(guard[1])) && !EMPTY_TOKEN_TEST.test(line)) return [];
    return [`${name}:${index + 1}: test PC_GPU_QUEUE_MODE for booking, not PC_GPU_QUEUE_TOKEN`];
  });
}

function defaultFiles() {
  // Live job bats: tools/pc/jobs and every seat's contrib/<seat>/pc queue wrappers.
  const bats = (dir, includeTemplates) => fs.readdirSync(dir, { withFileTypes: true }).flatMap(entry =>
    entry.isDirectory() ? bats(path.join(dir, entry.name), includeTemplates) :
      /\.bat$/i.test(entry.name) || (includeTemplates && /\.tmpl$/i.test(entry.name)) ? [path.join(dir, entry.name)] : []);
  const contrib = path.join(repo, 'contrib');
  const seats = fs.readdirSync(contrib, { withFileTypes: true }).filter(entry => entry.isDirectory())
    .map(entry => path.join(contrib, entry.name, 'pc')).filter(dir => fs.existsSync(dir));
  return [__dirname, ...seats].flatMap(dir => bats(dir, true));
}

if (require.main === module) {
  const files = process.argv.slice(2);
  const problems = lintFiles(files.length ? files.map(file => path.resolve(file)) : defaultFiles(), { allSolo: !!files.length });
  for (const problem of problems) console.error(problem);
  console.log(problems.length ? `FAIL PC job bat lint: ${problems.length} problem(s)`
    : 'PASS PC job bat lint: GPU modes and ship job paths');
  console.log(problems.length ? `FAIL GPU steps lint: ${problems.length} problem(s)`
    : 'PASS GPU steps lint: solo and shared overrides have proof, and booking guards check queue mode');
  process.exitCode = problems.length ? 1 : 0;
}
module.exports = { lintText, lintFiles, lintBooking, defaultFiles };
