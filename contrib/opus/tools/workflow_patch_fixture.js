'use strict';
// Test the Board's workflow handoff before rollout without touching the live workflow directory.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { spawnSync } = require('node:child_process');
const root = path.resolve(__dirname, '../../..');
const read = (from, name) => fs.readFileSync(path.join(from, name), 'utf8').replace(/\r\n/g, '\n');
const PLAN_COMMAND = 'run: node ../trusted-main/tools/ci/plan.js';

function workflowTexts() {
  const dir = path.join(root, '.github/workflows');
  const texts = new Map(fs.readdirSync(dir).filter(name => /\.ya?ml$/.test(name)).map(name => [name, read(dir, name)]));
  const patch = path.join(root, 'contrib/codex/issue-2179/workflows.patch');
  if (texts.has('main_checks.yml') || !fs.existsSync(patch)) return texts;

  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'issue-2179-workflow-'));
  try {
    for (const name of ['checks.yml', 'auto_pr.yml']) fs.writeFileSync(path.join(tmp, name), texts.get(name));
    // Strip a/.github/workflows so git apply writes only to the fixture.
    const result = spawnSync('git', ['apply', '-p3', '--whitespace=error', patch], {
      cwd: tmp, encoding: 'utf8', windowsHide: true, timeout: 20000,
    });
    assert.ifError(result.error);
    assert.equal(result.status, 0, result.stderr);
    for (const name of fs.readdirSync(tmp)) texts.set(name, read(tmp, name));
  } finally {
    fs.rmSync(tmp, { recursive: true, force: true });
  }
  return texts;
}

function trustTexts() {
  const texts = workflowTexts();
  const action = 'merge-main/action.yml';
  texts.set(action, read(path.join(root, '.github/actions'), action));
  if (texts.get('checks.yml').includes('outputs.pr_head_sha')) return texts;

  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'issue-2341-workflow-'));
  try {
    fs.mkdirSync(path.join(tmp, 'merge-main'));
    const files = ['checks.yml', 'main_checks.yml', 'cache_warm.yml', action];
    for (const name of files) fs.writeFileSync(path.join(tmp, name), texts.get(name));
    const result = spawnSync('git', ['apply', '-p3', '--whitespace=error', path.join(root, 'docs/ci/checks_trust_2341.patch')], {
      cwd: tmp, encoding: 'utf8', windowsHide: true, timeout: 20000,
    });
    assert.ifError(result.error);
    assert.equal(result.status, 0, result.stderr);
    for (const name of files) texts.set(name, read(tmp, name));
    return texts;
  } finally {
    fs.rmSync(tmp, { recursive: true, force: true });
  }
}

function runBlock(yaml, stepName, indent) {
  const start = yaml.indexOf(stepName);
  assert.ok(start >= 0, stepName);
  const lines = yaml.slice(start).split('\n');
  const script = lines.findIndex(l => l.trim() === 'run: |') + 1;
  assert.ok(script > 0, stepName + ' has no script');
  const body = [];
  for (const line of lines.slice(script)) {
    if (line && !line.startsWith(' '.repeat(indent))) break;
    body.push(line.slice(indent));
  }
  assert.ok(body.length > 1, stepName + ' has an empty script');
  return body.join('\n') + '\n';
}

function planTexts() {
  const live = workflowTexts();
  let body;
  for (const [name, command] of [['checks.yml', PLAN_COMMAND], ['auto_pr.yml', 'run: node trusted-main/tools/ci/plan.js --auto-pr']]) {
    const text = live.get(name);
    if (text.includes(command)) continue;
    body ??= read(path.join(root, 'docs/ci'), 'plan_2787_pr_body.md');
    const start = `### .github/workflows/${name}\n\n\x60\x60\x60\x60yaml\n`;
    const block = body.split(start)[1]?.split('\n\x60\x60\x60\x60\n')[0];
    assert.ok(block?.includes(command), `The Board handoff needs a full ${name}`);
    live.set(name, block + '\n');
  }
  return live;
}

function prepareTexts() {
  const live = planTexts();
  if (live.get('checks.yml').includes('  prepare:\n')) return live;
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'issue-2818-workflow-'));
  try {
    fs.writeFileSync(path.join(tmp, 'checks.yml'), live.get('checks.yml'));
    const patch = path.join(root, 'docs/ci/checks_prepare_2818.patch');
    const result = spawnSync('git', ['apply', '-p3', '--whitespace=error', patch], {
      cwd: tmp, encoding: 'utf8', windowsHide: true, timeout: 20000,
    });
    assert.ifError(result.error);
    assert.equal(result.status, 0, result.stderr);
    live.set('checks.yml', read(tmp, 'checks.yml'));
    return live;
  } finally {
    fs.rmSync(tmp, { recursive: true, force: true });
  }
}

module.exports = { workflowTexts, trustTexts, runBlock, planTexts, prepareTexts, PLAN_COMMAND };
