'use strict';
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { spawnSync } = require('node:child_process');
const root = path.resolve(__dirname, '../..');
const script = 'godot/campaign/test/node/export_campaign.js';
const tables = ['godot/campaign/data/campaign_tables.json', 'godot/rules/data/tables.json'];

if (require.main !== module) {
  // Preload only for refusal cases. A regression must never actually write either table.
  fs.writeFileSync = target => { throw Error('Unexpected write to ' + target); };
} else {
  const before = tables.map(file => fs.readFileSync(path.join(root, file)));
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'campaign-export-'));
  function run(args) {
    const result = spawnSync(process.execPath, args, { cwd: root, encoding: 'utf8', windowsHide: true });
    if (result.error) throw result.error;
    tables.forEach((file, i) => assert.ok(fs.readFileSync(path.join(root, file)).equals(before[i]), file));
    return result;
  }
  function reject(...args) {
    const result = run(['--require', __filename, script, ...args]);
    assert.equal(result.status, 1, result.stderr);
    assert.match(result.stderr, /export_campaign: specify a scratch destination/);
  }
  function scratch(exporter, target) {
    const result = run([exporter, target]);
    assert.equal(result.status, 0, result.stderr);
    const { tables, sha256, source } = JSON.parse(fs.readFileSync(target, 'utf8'));
    assert.equal(source, 'repo root');
    assert.equal(sha256, require('../../godot/rules/tools/table_layout').seal(tables));
  }
  try {
    reject();
    for (const file of tables) {
      const live = path.join(root, file);
      reject(live);
      reject('godot/../' + file);
      reject(path.join(path.dirname(live), path.basename(file).toUpperCase()));
      const alias = path.join(tmp, path.basename(file, '.json'));
      fs.symlinkSync(path.dirname(live), alias, 'junction');
      reject(path.join(alias, path.basename(file)));
    }
    scratch(script, path.join(tmp, 'out.json'));

    // pilot.js runs a copied exporter against its own F2/project snapshot.
    const project = path.join(tmp, 'F2/project');
    for (const file of [script, ...tables, 'godot/campaign/test/node/env.js', 'godot/campaign/campaign.gd',
      'godot/rules/tools/table_layout.js', 'data.js', 'core.js', 'battle.js', 'ui3d.js',
      'campaign_meta.js', 'campaign_run.js', 'campaign3d.js']) {
      fs.cpSync(path.join(root, file), path.join(project, file));
    }
    const overlay = path.join(project, tables[0]);
    const copy = JSON.parse(fs.readFileSync(overlay, 'utf8'));
    fs.writeFileSync(overlay, JSON.stringify({ ...copy, source: 'before export' }));
    scratch(path.join(project, script), overlay);
    console.log('PASS campaign export refusals, unchanged live bytes, scratch and pilot outputs');
  } finally {
    fs.rmSync(tmp, { recursive: true, force: true });
  }
}
