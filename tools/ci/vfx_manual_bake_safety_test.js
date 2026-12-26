'use strict';
// Refs #4636. Only the packers run, with synthetic inputs and scratch destinations.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { spawnSync } = require('node:child_process');

const vfx = path.resolve(__dirname, '../blender/vfx');
for (const [name, scratch, bake, pack] of [
  ['rebake', 'OUT', 'bake_route_b', 'pack_routes'],
  ['bake_weapons', 'BAKE', 'bake_weapons', 'pack_weapons'],
]) {
  const batch = fs.readFileSync(path.join(vfx, name + '.bat'), 'utf8').replace(/\r/g, '');
  assert.ok(batch.includes('%TEMP%\\voidsworn-') && batch.includes('-%RANDOM%-%RANDOM%'));
  assert.ok(batch.includes('set "DEST=%' + scratch + '%\\atlases"'));
  assert.doesNotMatch(batch, /godot[\\/]fx[\\/]atlases/i);
  const calls = batch.split('\n').filter(line => line.includes(bake + '.py'));
  assert.equal(calls.length, name === 'rebake' ? 1 : 2);
  for (const call of calls) {
    assert.match(call, /--python-exit-code 1 -P /);
    assert.ok(batch.includes(call + '\nif errorlevel 1 exit /b 1'));
  }
  assert.ok(batch.indexOf(pack + '.py') > batch.indexOf(calls.at(-1)));
  assert.ok(batch.includes(pack + '.py "%' + scratch + '%" "%DEST%"'));
  if (name === 'rebake') {
    assert.ok(batch.includes('mkdir "%OUT%" || exit /b 1'));
    assert.ok(batch.includes('if not exist "%OUT%\\bake.json" exit /b 1'));
  } else {
    assert.match(batch, /pack_weapons\.py "%BAKE%" "%DEST%" muzzle,impact --size 2048/);
  }
}

const candidates = [process.env.PYTHON];
if (process.platform === 'win32') {
  candidates.push(path.join(os.homedir(), 'Downloads/voidsworn_test/blender/blender-4.5.14-windows-x64/4.5/python/bin/python.exe'),
    path.join(os.homedir(), 'Downloads/ComfyUI_windows_portable/python_embeded/python.exe'));
}
const python = [...candidates, 'python', 'python3'].find(exe => exe &&
  spawnSync(exe, ['-B', '-c', 'import numpy, PIL.Image, PIL.ImageFilter, sys; assert sys.version_info.major == 3']).status === 0);
if (!python) {
  console.log('PASS launcher contracts. SKIP packer fixtures (need Python 3 with NumPy and Pillow).');
  process.exit(0);
}

const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'manual vfx '));
function run(args, error) {
  const result = spawnSync(python, ['-B', ...args], { cwd: tmp, encoding: 'utf8' });
  if (result.error) throw result.error;
  if (error) {
    assert.equal(result.status, 1, result.stderr);
    assert.match(result.stderr, error);
  } else assert.equal(result.status, 0, result.stderr);
}
const write = (file, data) => fs.writeFileSync(path.join(tmp, file), JSON.stringify(data));
const read = file => JSON.parse(fs.readFileSync(path.join(tmp, file), 'utf8'));
const plume = [path.join(vfx, 'drive_plume_3904/pack_drive_plume.py'), '.', 'engines'];
const weapons = [path.join(vfx, 'pack_weapons.py'), '.', 'weapons'];
try {
  run(['-c', [
    'import numpy as np',
    'from PIL import Image',
    'from pathlib import Path',
    'for i in range(16):',
    '    np.save("field_%02d.npy" % i, np.ones((8,8,3), dtype=np.float16))',
    '    for kind in ("muzzle", "impact", "lw_test_a", "lw_test_b"):',
    '        Path(kind).mkdir(exist_ok=True)',
    '        Image.new("RGBA", (8,8), (180,0,80,0)).save("%s/lit_%02d.png" % (kind,i))',
  ].join('\n')]);
  run(plume, /bake\.json/);
  const shared = { kind: 'lw_drive_plume', loop: true, frames: 16, tile: 8,
    channels: { R: 'core', G: 'flame body', B: 'outer wash' } };
  for (const change of [{ kind: undefined }, { loop: 1 }, { loop: false }, { channels: {} },
    { frames: 15 }, { tile: 9 }, { kind: '../wrong' }]) {
    write('bake.json', { ...shared, ...change });
    run(plume, /KeyError|Invalid drive plume/);
  }
  write('bake.json', shared);
  const last = path.join(tmp, 'field_15.npy');
  fs.renameSync(last, last + '.hold');
  run(plume, /field_15/);
  assert.ok(!fs.existsSync(path.join(tmp, 'engines')));
  fs.renameSync(last + '.hold', last);
  run(plume);
  assert.deepEqual(read('engines/lw_drive_plume/bake_manifest.json').source, shared);
  write('bake.json', { ...shared, kind: 'lw_rcs_chorus', loop: false, channels: { R: 'core', G: 'body', B: 'wash' } });
  run(plume);
  assert.equal(read('engines/lw_rcs_chorus/bake_manifest.json').lw_rcs_chorus.loop, false);

  const bake = (...kinds) => write('bake.json', { records: kinds.map(kind => ({ kind, frames: 16 })) });
  bake('muzzle');
  run(weapons, /16-frame records/);
  bake('muzzle', 'impact');
  run(weapons);
  const pair = read('weapons/bake_manifest.json');
  assert.equal(pair.size_class, 2048);
  assert.ok(pair.muzzle && pair.impact);
  run(['-c', 'from PIL import Image\nfor k in ("muzzle","impact"):\n    assert Image.open("weapons/%s/%s_color.png"%(k,k)).size == (2048,2048)']);
  run([...weapons, 'muzzle'], /together/);
  run([...weapons, 'muzzle,impact', '--size', '1024'], /downgrade/);
  assert.deepEqual(read('weapons/bake_manifest.json'), pair);
  bake('lw_test_a', 'lw_test_b');
  run([...weapons, '@bake']);
  const layers = read('weapons/bake_manifest_lw_test.json');
  assert.equal(layers.size_class, 1024);
  run([...weapons, 'lw_test_a'], /partial manifest overwrite/);
  assert.deepEqual(read('weapons/bake_manifest_lw_test.json'), layers);
  // A zero fourth band must not erase data in RGB during filtering.
  run(['-c', [
    'from PIL import Image',
    'im = Image.open("weapons/lw_test_a/lw_test_a_thickness.png")',
    'assert im.getpixel((0,0))[1] > 0 and im.getpixel((0,0))[3] == 0',
  ].join('\n')]);
  console.log('PASS manual VFX launcher and packer safety');
} finally {
  fs.rmSync(tmp, { recursive: true, force: true });
}
