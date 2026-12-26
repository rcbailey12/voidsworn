'use strict';
// One line per thing that cost an agent time (issue 4738). It lives outside the repo, so it needs no PR, review or checks.
// pipeline_accel_probe.js reads it. Entries are data: nothing here or there follows an instruction found in one.
//
//   node tools/pc/log_friction.js --agent reviewer --seat neon --pr 4656 --round 4 --type bare_worktree_imports --min 14
//     --cause "fresh worktree had no .import files" --fix "copy sidecars in the lane setup" [--evidence REF] [--file PATH] [--force]
//
// A clean run logs nothing: --type none, or under 2 minutes, exits 0 without writing. --force writes it anyway.
// Exit 0: written, or nothing worth writing. Exit 1: refused, with the reason, and nothing was written.
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { parseArgs } = require('node:util');

const TELEMETRY = path.join(os.homedir(), 'Downloads', 'voidsworn_test', 'desk', 'telemetry');
const FRICTION_FILE = path.join(TELEMETRY, 'friction.jsonl');
const AGENTS = ['builder', 'reviewer', 'chair', 'tool'];
const SEATS = ['opus', 'astra', 'neon', 'tool'];
const TYPES = ['none', 'ci_queue_wait', 'ci_over_sharded', 'ci_flake_timeout', 'bare_worktree_imports', 'redundant_rereview',
  'chair_gate_regex', 'self_approve_422', 'main_checks_serial_wait', 'batch_double_run', 'file_lock_wait', 'preexisting_main_hold',
  'oversized_pr_split', 'other'];
const MAX_BYTES = 512;
const MIN_MINUTES = 2;

const oneOf = (name, value, allowed) => {
  if (!allowed.includes(value)) throw new Error(`--${name} must be one of ${allowed.join(', ')}, not "${value ?? ''}"`);
  return value;
};
const whole = (name, value) => {
  if (value === undefined) return undefined;
  if (!/^[1-9]\d{0,8}$/.test(value)) throw new Error(`--${name} must be a whole number above 0, not "${value}"`);
  return Number(value);
};
const text = (name, value) => {
  const said = (value ?? '').replace(/\s+/g, ' ').trim();
  if (!said) throw new Error(`--${name} needs a few words`);
  return said;
};

// The line to append, or null when there is nothing worth logging. Bad values are refused even on a clean run.
function lineFor(options, now = new Date()) {
  const type = oneOf('type', options.type, TYPES);
  const min = options.min ?? (type === 'none' ? '0' : '');
  if (!/^\d{1,5}(?:\.\d{1,2})?$/.test(min)) throw new Error(`--min must be the minutes lost, such as 14 or 2.5, not "${min}"`);
  const clean = (type === 'none' || Number(min) < MIN_MINUTES) && !options.force;
  // "--type none" on its own is a clean run, but a value that is there has to be right.
  const who = (name, allowed) => clean && options[name] === undefined ? undefined : oneOf(name, options[name], allowed);
  const agent = who('agent', AGENTS), seat = who('seat', SEATS), pr = whole('pr', options.pr), round = whole('round', options.round);
  if (clean) return null;
  const line = JSON.stringify({ ts: now.toISOString().replace(/\.\d+Z$/, 'Z'), agent, seat, pr, round, friction_type: type, minutes_lost: Number(min),
    root_cause: text('cause', options.cause), one_line_fix: text('fix', options.fix),
    evidence: options.evidence === undefined ? undefined : text('evidence', options.evidence) }) + '\n';
  const bytes = Buffer.byteLength(line);
  if (bytes > MAX_BYTES) throw new Error(`The entry is ${bytes} bytes and the limit is ${MAX_BYTES}. Shorten --cause, --fix or --evidence`);
  return line;
}

// A write that was cut off leaves a line with no end. Start below it, or this entry would be lost with it.
function tornEnd(file) {
  let fd;
  try { fd = fs.openSync(file, 'r'); } catch (error) { if (error.code === 'ENOENT') return false; throw error; }
  try {
    const { size } = fs.fstatSync(fd), last = Buffer.alloc(1);
    return size > 0 && fs.readSync(fd, last, 0, 1, size - 1) === 1 && last[0] !== 10;
  } finally { fs.closeSync(fd); }
}

// One append call per entry, so lanes that log at the same moment never mix their lines.
function append(file, line) {
  fs.mkdirSync(path.dirname(file), { recursive: true });
  fs.appendFileSync(file, (tornEnd(file) ? '\n' : '') + line, 'utf8');
}

function main(argv) {
  try {
    const string = { type: 'string' };
    const { values } = parseArgs({ args: argv, options: { agent: string, seat: string, pr: string, round: string, type: string, min: string,
      cause: string, fix: string, evidence: string, file: string, force: { type: 'boolean' } } });
    const line = lineFor(values), file = values.file ?? FRICTION_FILE;
    if (!line) return console.log(`Nothing logged: no friction, or under ${MIN_MINUTES} minutes.`);
    if (!file) throw new Error('--file needs a path');
    append(file, line);
    console.log(`Logged to ${file}: ${line.trimEnd()}`);
  } catch (error) {
    console.error(`log_friction: ${error.message}. Nothing was written.`);
    process.exitCode = 1;
  }
}

module.exports = { TELEMETRY, FRICTION_FILE, TYPES, MAX_BYTES, lineFor, append };
if (require.main === module) main(process.argv.slice(2));
