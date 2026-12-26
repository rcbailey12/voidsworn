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
    assert.ok(batch.includes(call + '\nif not "%ERRORLEVEL%"=="0" exit /b 1'));
  }
  assert.ok(batch.indexOf(pack + '.py') > batch.indexOf(calls.at(-1)));
  assert.ok(batch.includes(pack + '.py "%' + scratch + '%" "%DEST%"'));
  if (name === 'rebake') {
    assert.ok(batch.includes('mkdir "%OUT%" || exit /b 1'));
    assert.ok(batch.includes('if not exist "%OUT%\\bake.json" exit /b 1'));
    assert.match(batch, /"%PY%" -B -c .* "%~f0" "%OUT%"\nif not "%ERRORLEVEL%"=="0" exit \/b 1\n"%PY%" tools\/blender\/vfx\/pack_routes\.py/);
    if (process.platform === 'win32') {
      const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'rebake stub '));
      try {
        // Leave a partial manifest behind, as a crashing Blender can.
        const stub = batch.replace(calls[0], 'echo {} > "%OUT%\\bake.json"\ncmd /d /c exit /b -1073740791')
          .replace(/^set "PY=.*$/m, '')
          .replace(/^"%PY%" -B .*$/m, 'cmd /d /c exit /b 0')
          .replace(/^.*pack_routes\.py.*$/m, 'echo packed > packed.txt')
          .replace(/^cd \/d .*$/m, 'cd /d "%~dp0"');
        assert.doesNotMatch(stub, /blender\.exe|python\.exe/i);
        fs.writeFileSync(path.join(dir, 'stub.bat'), stub.replace(/\n/g, '\r\n'));
        const result = spawnSync('cmd.exe', ['/d', '/c', '.\\stub.bat', 'scratch'], { cwd: dir });
        assert.equal(result.status, 1);
        assert.ok(fs.existsSync(path.join(dir, 'scratch/bake.json')), String(result.stdout) + result.stderr);
        assert.ok(!fs.existsSync(path.join(dir, 'packed.txt')));
      } finally {
        fs.rmSync(dir, { recursive: true, force: true });
      }
    }
  } else {
    assert.match(batch, /if exist "%BAKE%" \(\n  echo .*\n  exit \/b 1\n\)/);
    assert.ok(batch.indexOf('if exist "%BAKE%"') < batch.indexOf(calls[0]));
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
  // Execute the launcher's actual inline command, including its script extraction.
  const launcher = path.join(vfx, 'rebake.bat');
  const command = fs.readFileSync(launcher, 'utf8').match(/-B -c "([^"]+)"/)[1];
  const validate = ['-c', command, launcher, '.'];
  const records = [];
  run(['-c', 'from PIL import Image\nImage.new("RGBA",(768,768)).save("smoke.png")']);
  for (const kind of ['impact', 'flash']) {
    for (const seed of [0, 1, 2]) {
      records.push({ kind, seed, route: 'b', frames: 16 });
      const folder = path.join(tmp, kind, 's' + seed);
      fs.mkdirSync(folder, { recursive: true });
      for (let i = 0; i < 16; i++) {
        fs.copyFileSync(path.join(tmp, 'smoke.png'), path.join(folder, 'smoke_' + String(i).padStart(2, '0') + '.png'));
      }
    }
  }
  write('bake.json', { route: 'b', records: records.slice(0, 1) });
  run(validate, /six complete route B records/);
  write('bake.json', { route: 'b', records });
  run(validate);
  fs.unlinkSync(path.join(tmp, 'flash/s2/smoke_15.png'));
  run(validate, /smoke_15\.png/);
  fs.unlinkSync(path.join(tmp, 'bake.json'));
  assert.ok(!fs.existsSync(path.join(tmp, 'atlases')));

  run(['-c', [
    'import numpy as np',
    'from PIL import Image',
    'from pathlib import Path',
    'for i in range(16):',
    '    np.save("field_%02d.npy" % i, np.ones((8,8,3), dtype=np.float16))',
    '    for kind in ("muzzle", "impact", "lw_test_a", "lw_test_b", "lw_body_core_star"):',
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
  const extra = path.join(tmp, 'field_16.npy');
  fs.copyFileSync(last, extra);
  run(plume, /Expected exactly/);
  fs.unlinkSync(extra);
  fs.renameSync(last, last + '.hold');
  run(plume, /field_15/);
  run(['-c', 'import numpy as np\nnp.save("field_15.npy", np.full((8,8,3), np.nan))']);
  run(plume, /Invalid drive plume frame.*field_15/);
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
  const impact = path.join(tmp, 'impact/lit_15.png');
  fs.renameSync(impact, impact + '.hold');
  run(weapons, /lit_15\.png/);
  assert.ok(!fs.existsSync(path.join(tmp, 'weapons/muzzle')));
  fs.renameSync(impact + '.hold', impact);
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
  // A late upgraded sheet must stop the whole family before the first write.
  const upgraded = 'weapons/lw_test_b/lw_test_b_thickness.png';
  run(['-c', 'from PIL import Image\nImage.new("RGBA",(2048,2048)).save("' + upgraded + '")']);
  const first = path.join(tmp, 'weapons/lw_test_a/lw_test_a_color.png');
  fs.unlinkSync(first);
  const original = fs.readFileSync(path.join(tmp, upgraded));
  run([...weapons, '@bake', '--size', '1024'], /downgrade.*lw_test_b_thickness/);
  assert.ok(!fs.existsSync(first));
  assert.deepEqual(fs.readFileSync(path.join(tmp, upgraded)), original);
  assert.deepEqual(read('weapons/bake_manifest_lw_test.json'), layers);
  const trail = { lw_trail_exhaust_torp: {}, lw_body_core_star: {}, size_class: 1024 };
  write('weapons/bake_manifest_lw_trail.json', trail);
  bake('lw_body_core_star');
  fs.mkdirSync(path.join(tmp, 'weapons/lw_body_core_star'));
  const sheet = path.join(tmp, 'weapons/lw_body_core_star/lw_body_core_star_color.png');
  fs.writeFileSync(sheet, 'original');
  run([...weapons, 'lw_body_core_star'], /bake_manifest_lw_trail\.json/);
  assert.equal(fs.readFileSync(sheet, 'utf8'), 'original');
  assert.deepEqual(read('weapons/bake_manifest_lw_trail.json'), trail);
  assert.ok(!fs.existsSync(path.join(tmp, 'weapons/bake_manifest_lw_body.json')));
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
