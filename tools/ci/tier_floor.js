'use strict';

// R535/R536. Both the PC runners and CI use the same floor.
// node tools/ci/tier_floor.js <changed-paths-file> [issue-body-file]
// Paths can be NUL-delimited (git diff --name-only -z) or one per line.
const fs = require('node:fs');

const TIERS = ['light', 'normal', 'heavy'];
const HEAVY_FILES = new Set([
  'godot/campaign/data/campaign_tables.json',
  'godot/campaign/campaign.gd', // campaign save reader, writer and migrations
  'godot/story/career.gd', // career profile reader, writer and migrations
]);
const PC_RUNNER = /^tools\/pc\/(?:runner_|codex_|work_|lane_|chain_issue\.|job_wrap\.|run_timeout\.|tmo\.|sandbox_handoff\.|scratch_done\.|capture_preflight\.|gpu_slots\.|jobs\/opus_job_head[._])/;

function diffFloor(paths) {
  let floor = 'light';
  for (const path of paths) {
    const file = path.replace(/\\/g, '/').toLowerCase();
    if (file.startsWith('godot/rules/') || HEAVY_FILES.has(file) || PC_RUNNER.test(file)) return 'heavy';
    if (/\.(gd|tscn|gdshader)$/.test(file)) floor = 'normal';
  }
  return floor;
}

function issueTier(body = '') {
  // Match the opening Owner block, plain or fenced for display. Tier examples in the brief do not count.
  const block = /^[ \t]*Owner:[^\r\n]*(?:\r?\n(?![ \t]*(?:\r?$|`{3,}|~{3,}|#))[^\r\n]+)*/im.exec(body)?.[0] || '';
  const values = [...block.matchAll(/^[ \t]*Tier:[ \t]*(light|normal|heavy)[ \t]*\r?$/gim)];
  return values.length ? TIERS[Math.max(...values.map(m => TIERS.indexOf(m[1].toLowerCase())))] : 'normal';
}

function classify(paths, body) {
  const floor = diffFloor(paths);
  const tier = TIERS[Math.max(TIERS.indexOf(floor), TIERS.indexOf(issueTier(body)))];
  return { floor, tier };
}

function splitPaths(list) {
  return list.split(list.includes('\0') ? '\0' : /\r?\n/).filter(Boolean);
}

function selfTest() {
  const assert = require('node:assert/strict');
  const issue = tier => `Owner: codex\nTier: ${tier}\nDone when: tests pass\n`;
  // Exact paths sampled from the three named PR file lists.
  const waveH = ['godot/audio/clips/battle_ambient_bed_waveh_t4.ogg', 'godot/audio/cues.json',
    'godot/audio/sfx.gd', 'godot/scenes/battle/battle.gd'];
  const pilots = ['contrib/opus/pc/2569/contrast_pilots.bat', 'docs/shots/issue-2569-codex/V16_37_cloud_direction.png',
    'tools/blender/kits/shared/contrast_pilot.py', 'tools/recipe/export7.py'];
  const bookkeeping = ['AGENTS.md', 'HANDOFF.md', 'contrib/opus/FINDINGS.md', 'contrib/opus/LOOP.md', 'docs/RULEBOOK.md'];
  const cases = [
    ['PR 2744 sounds and battle.gd', waveH, issue('light'), 'normal', 'normal'],
    ['PR 2744 battle.gd alone', waveH.slice(-1), issue('light'), 'normal', 'normal'],
    ['PR 2736 portrait-style plates and build tools', pilots, issue('light'), 'light', 'light'],
    ['PR 2741 board docs', bookkeeping, issue('light'), 'light', 'light'],
    ['docs and portraits', ['docs/picks.md', 'godot/portraits/painted/vorn.webp'], issue('light'), 'light', 'light'],
    ['legacy issue defaults to normal', bookkeeping, 'Owner: codex\nDone when: done', 'light', 'normal'],
    ['scene', ['godot/ui/view.tscn'], issue('light'), 'normal', 'normal'],
    ['shader', ['godot/fx/glow.gdshader'], issue('light'), 'normal', 'normal'],
    ['rules data', ['godot/rules/test/saved/results.json'], issue('light'), 'heavy', 'heavy'],
    ['campaign rules tables', ['godot/campaign/data/campaign_tables.json'], issue('light'), 'heavy', 'heavy'],
    ['campaign save', ['godot/campaign/campaign.gd'], issue('normal'), 'heavy', 'heavy'],
    ['career save', ['godot/story/career.gd'], issue('normal'), 'heavy', 'heavy'],
    ['PC runner', ['tools/pc/runner_common.ps1'], issue('light'), 'heavy', 'heavy'],
    ['PC watchdog on Windows', ['tools\\pc\\TMO.bat'], issue('light'), 'heavy', 'heavy'],
    ['PC play helper is not the runner', ['tools/pc/play_godot.bat'], issue('light'), 'light', 'light'],
    ['explicit raise', bookkeeping, issue('heavy'), 'light', 'heavy'],
    ['fresh declared light', [], issue('light'), 'light', 'light'],
    ['invalid tier is no override', [], issue('unknown'), 'light', 'normal'],
    ['past the fixed block', [], issue('light') + '\n## New run\nTier: heavy', 'light', 'light'],
    ['fenced CRLF block', [], ('```\n' + issue('heavy') + '```').replace(/\n/g, '\r\n'), 'light', 'heavy'],
  ];
  for (const [name, paths, body, floor, tier] of cases) {
    assert.deepEqual(classify(paths, body), { floor, tier }, name);
    console.log(`PASS: ${name}: floor=${floor}, tier=${tier}`);
  }
  assert.deepEqual(splitPaths('docs/a\nname.md\0godot/battle.gd\0'), ['docs/a\nname.md', 'godot/battle.gd']);
  assert.deepEqual(splitPaths('docs/a.md\r\ngodot/battle.gd\r\n'), ['docs/a.md', 'godot/battle.gd']);
  console.log(`PASS: ${cases.length} tier cases and 2 path-list cases`);
}

if (require.main === module) {
  const args = process.argv.slice(2);
  if (args.length === 1 && args[0] === '--self-test') selfTest();
  else {
    const [input, body] = args;
    if (!input || input.startsWith('--') || args.length > 2) {
      console.error('Usage: node tier_floor.js <changed-paths-file> [issue-body-file]');
      process.exit(2);
    }
    const paths = splitPaths(fs.readFileSync(input, 'utf8'));
    const { floor, tier } = classify(paths, body ? fs.readFileSync(body, 'utf8') : undefined);
    console.log('floor=' + floor);
    console.log('tier=' + tier);
  }
}

module.exports = { classify };
