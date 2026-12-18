'use strict';
// Shared fixture for the manifest and README tests. cat-file --batch still asks a
// blobless remote for missing objects one by one, so fetch the exact missing set first.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { execFileSync } = require('node:child_process');
const { pathToFileURL } = require('node:url');

function readInputs(root, inputs, files, skipped) {
  const omitted = new Set(skipped);
  const needed = new Set(files.filter(file => !fs.existsSync(file))
    .map(file => path.relative(root, file).split(path.sep).join('/')).filter(file => omitted.has(file)));
  if (needed.size) {
    const git = (args, input) => execFileSync('git', args, { cwd: root, encoding: 'utf8', input,
      maxBuffer: 8 * 1024 * 1024, windowsHide: true, env: { ...process.env, GIT_NO_LAZY_FETCH: '1' } });
    const ids = new Set();
    for (const line of git(['ls-files', '--stage', '-z']).split('\0')) {
      const tab = line.indexOf('\t');
      if (needed.has(line.slice(tab + 1))) ids.add(line.slice(0, tab).split(' ')[1]);
    }
    const missing = git(['cat-file', '--batch-check'], [...ids].join('\n') + '\n')
      .split(/\r?\n/).filter(line => line.endsWith(' missing')).map(line => line.split(' ')[0]);
    if (missing.length) {
      git(['-c', 'fetch.negotiationAlgorithm=noop', 'fetch', '--quiet', '--no-tags', '--no-write-fetch-head',
        '--no-auto-maintenance', '--recurse-submodules=no', '--filter=blob:none', 'origin', '--stdin'], missing.join('\n') + '\n');
    }
  }
  return inputs.readMany(files, skipped);
}
module.exports = { readInputs };

if (require.main === module) {
  const temp = fs.mkdtempSync(path.join(os.tmpdir(), 'sparse-inputs-4091-'));
  const source = path.join(temp, 'source'), clone = path.join(temp, 'clone');
  const git = (cwd, ...args) => execFileSync('git', args, { cwd, encoding: 'utf8', windowsHide: true });
  try {
    git(temp, 'init', '-q', source);
    git(source, 'config', 'uploadpack.allowFilter', 'true');
    fs.mkdirSync(path.join(source, 'sheets'));
    const names = ['live', 'sheets/one', 'sheets/two words', 'sheets/unrelated'];
    for (const name of names) fs.writeFileSync(path.join(source, name), name);
    git(source, 'add', '.');
    git(source, '-c', 'user.name=Fixture', '-c', 'user.email=fixture@example.invalid', '-c', 'commit.gpgsign=false',
      'commit', '-qm', 'sparse inputs');
    git(temp, 'clone', '-q', '--filter=blob:none', '--no-checkout', pathToFileURL(source).href, clone);
    git(clone, 'sparse-checkout', 'set', '--no-cone', '/live');
    git(clone, 'checkout', '-q', 'HEAD');
    const inputs = require('./sparse_check_inputs')(clone);
    const skipped = inputs.skipped(clone);
    assert.equal(skipped.length, 3);
    const files = names.slice(0, 3).map(name => path.join(clone, name));
    fs.writeFileSync(files[0], 'edited');
    const missing = () => git(clone, 'rev-list', '--objects', '--missing=print', 'HEAD').match(/^\?/gm)?.length || 0;
    assert.equal(missing(), 3);
    const read = () => [...readInputs(clone, inputs, files, skipped).values()];
    assert.deepEqual(read(), ['edited', 'sheets/one', 'sheets/two words']);
    assert.equal(missing(), 1);
    git(clone, 'remote', 'set-url', 'origin', pathToFileURL(path.join(temp, 'offline')).href);
    assert.deepEqual(read(), ['edited', 'sheets/one', 'sheets/two words']);
    fs.unlinkSync(files[0]);
    assert.throws(read, /ENOENT/);
    console.log('PASS sparse input batch: required blobs only, cached offline, edits and missing files visible');
  } finally {
    fs.rmSync(temp, { recursive: true, force: true });
  }
}
