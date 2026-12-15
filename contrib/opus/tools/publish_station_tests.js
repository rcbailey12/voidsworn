#!/usr/bin/env node
// Refs #4007. Real Windows launcher, Git mirror, Colab receipts and undo.
// The only tools visible to the fixture for approval and kit steps are local stubs.
'use strict';
const assert = require('node:assert/strict');
const { spawnSync } = require('node:child_process');
const crypto = require('node:crypto');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');

const repo = path.resolve(__dirname, '../../..');
const bat = path.join(repo, 'tools/pc/jobs/publish_station.bat');
const ps = bat.replace(/bat$/, 'ps1');
const text = file => fs.readFileSync(file, 'utf8');
const hash = file => crypto.createHash('sha256').update(fs.readFileSync(file)).digest('hex');
const put = (file, data) => {
  fs.mkdirSync(path.dirname(file), { recursive: true });
  fs.writeFileSync(file, data);
};

function checkBatch(file) {
  const body = text(file);
  assert(!/\r(?!\n)|(?<!\r)\n|^\uFEFF/.test(body), file);
  assert.match(body, /exit \/b /i);
  assert.doesNotMatch(body, /JW_STEP=.*[()]/i);
  for (const [, label] of body.matchAll(/goto (\w+)/ig)) assert(body.includes('\r\n:' + label + '\r\n'));
}
checkBatch(bat);
if (process.platform !== 'win32') {
  console.log('Batch format PASS. Windows PowerShell 5.1 fixtures require Windows.');
  process.exit(0);
}

const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'st-'));
const pc = path.join(dir, 'Downloads/voidsworn_test');
const game = path.join(pc, 'build/godot');
const mirror = path.join(pc, 'repo-mirror.git');
const run = path.join(dir, 'station run');
const tools = path.join(pc, 'tools_live/123456789abc/pc');
const temp = path.join(dir, 'temp');
const roaming = path.join(dir, 'real profile');
const options = path.join(roaming, 'Godot/app_userdata/Voidsworn/battle_opts.json');
const env = { ...process.env, USERPROFILE: dir, TEMP: temp, TMP: temp, APPDATA: roaming,
  GH_CONFIG_DIR: '', PC_RUNNER_TEST: '1', PC_GPU_MODE: 'none', PC_GPU_QUEUE_TOKEN: '',
  STATION_PS: ps, STATION_REPO: repo };
delete env.PATH;
env.Path = dir + path.delimiter + process.env.PATH;
const python = path.join(env.LOCALAPPDATA, 'Programs/Python/Python312/python.exe');

function exec(command, args, changes = {}, failure) {
  const res = spawnSync(command, args, { cwd: dir, env: { ...env, ...changes }, encoding: 'utf8',
    windowsHide: true, timeout: 60000 });
  if (res.error) throw res.error;
  const log = res.stdout + res.stderr;
  if (failure) {
    assert.notEqual(res.status, 0, log);
    assert.match(log, failure);
  } else assert.equal(res.status, 0, log);
  return log.trim();
}

function inventory(folder) {
  return Object.fromEntries(fs.readdirSync(folder, { recursive: true })
    .filter(name => !name.startsWith('_replaced') && fs.statSync(path.join(folder, name)).isFile())
    .map(name => [name, hash(path.join(folder, name))]));
}

const fixture = String.raw`import os, sys, json, hashlib, struct, subprocess
from pathlib import Path
root = Path(os.environ["USERPROFILE"])
pc = root / "Downloads/voidsworn_test"
repo = Path(os.environ["STATION_REPO"])
run = root / "station run"
scripts = Path("tools/blender/kits/hegemony_station")
mode = os.environ.get("CASE", "")
def put(file, data):
    file.parent.mkdir(parents=True, exist_ok=True)
    file.write_text(data)
def digest(file):
    return hashlib.sha256(file.read_bytes()).hexdigest()

def setup():
    sys.path.insert(0, str(repo / "tools/colab"))
    import colab_bake_runner as bake
    from colab_bake_selftest import Tests
    src = root / "src"
    def git(*args):
        return subprocess.check_output(["git", "-c", "user.name=fixture", "-c", "user.email=fixture@example.invalid",
                                        "-c", "core.autocrlf=false", *args], text=True, cwd=src).strip()
    verifier = Path("tools/colab/colab_bake_runner.py")
    put(src / verifier, (repo / verifier).read_text(encoding="utf-8"))
    put(src / "godot/project.godot", "bake")
    git("init", "-q", "-b", "main")
    git("add", ".")
    git("commit", "-qm", "bake")
    bake_pin = git("rev-parse", "HEAD")
    put(src / verifier, "raise AssertionError('wrong verifier')")
    for name in ("install.gd","outpost_install.gd","debris.py","debris_install.gd","debris_check.gd","inspect.gd"):
        put(src / scripts / name, "runtime")
    for name in ("project.godot", "assets/ships/a4_props.gd", "gen/look.gd"):
        put(src / "godot" / name, "runtime")
    git("add", ".")
    git("commit", "-qm", "runtime")
    git("clone", "--quiet", "--mirror", str(src), str(pc / "repo-mirror.git"))
    fixture = Tests()
    fixture.src = root / "export"
    fixture.src.mkdir()
    fixture.station_fixture()
    refs = {"station.py": "b" * 64}
    row = bake.save_result(run, "station", "station", bake_pin, "fixture", fixture.src.iterdir(), refs)
    bake.write_run(run, bake_pin, {"station": "station"}, {"station": row}, {"station": refs})
    print(git("rev-parse", "HEAD"))

def approval():
    assert sys.argv[2] == "api"
    config = Path(os.environ["GH_CONFIG_DIR"])
    assert config == root / ("custom" if mode == "search" else "real profile/GitHub CLI"), config
    pin = json.loads((run / "run_manifest.json").read_bytes())["git_sha"]
    if mode == "wrongPin": pin = "f" * 40
    if mode != "search": pin = pin[:8]
    row = dict(id=7743064433, user=dict(login="outside" if mode == "author" else "rcbailey12"),
               html_url="https://github.com/rcbailey12/voidsworn/issues/3245#issuecomment-7743064433",
               body=f"Ryan R547 OK {pin} station_T2, station_outpost, station_T2_debris")
    if mode == "scope": row["body"] = row["body"].split(", station_T2_debris")[0]
    if mode == "wrongIssue": row["html_url"] = row["html_url"].replace("3245", "4007")
    if mode == "missing": row["body"] = "not approved"
    if mode == "search":
        assert sys.argv[3:] == ["--paginate", "--slurp", "repos/rcbailey12/voidsworn/issues/3245/comments?per_page=100"]
        print(json.dumps([[], [row]]))
    else:
        assert sys.argv[3:] == ["repos/rcbailey12/voidsworn/issues/comments/7743064433"]
        print(json.dumps(row))

def watchdog():
    args = sys.argv[2:]
    assert args.pop(0) == "1800"
    work = Path(os.environ["TEMP"])
    assert work.is_relative_to(root / "temp") and work == Path.cwd()
    assert Path(os.environ["APPDATA"]) == work / "Roaming"
    assert Path(os.environ["LOCALAPPDATA"]) == work / "Local"
    game = work / "pin/godot"
    kit = work / "pin" / scripts
    for name in ("project.godot", "assets/ships/a4_props.gd", "gen/look.gd"):
        assert (game / name).read_text() == "runtime"
    assert not (game / "gen/stray.gd").exists()
    assert not (game / "assets/ships/stale.gd").exists()
    if args[1:] == ["--headless", "--path", str(game), "--import"]: return
    for name in ("assets/ships/other/model.glb", "gen/manifest.json", "assets/ships/manifest.json"):
        assert (game / name).read_text() == "installed"
    for code in ("station_T2", "station_outpost"):
        glb = game / "assets/ships" / code / (code + ".glb")
        assert digest(glb) == digest(run / "station" / glb.name)
    out = work / "debris"
    debris = out / "station_T2_debris.glb"
    if args[0] == str(root / "stub blender.exe"):
        gen = kit / "debris.py"
        t2 = game / "assets/ships/station_T2/station_T2.glb"
        assert args[1:] == ["--background", "--factory-startup", "--python-exit-code", "1", "--python",
                            str(gen), "--", "--station", str(t2), "--out", str(out)]
        assert gen.read_text() == "runtime"
        manifest = dict(palette="neutral", material_source_sha256=digest(t2), generator_sha256=digest(gen))
        if mode in manifest: manifest[mode] = "broken"
        put(out / "debris_manifest.json", json.dumps(manifest))
        doc = json.dumps(dict(materials=[dict(name="T2_debris_neutral_paint",
            extras=dict(station_look="legacy" if mode == "tag" else "neutral"))])).encode()
        debris.write_bytes(struct.pack("<4sIII4s", b"glTF", 2, 20 + len(doc), len(doc), b"JSON") + doc)
        print("T2 DEBRIS BUILT")
        return
    assert args[:5] == [str(root / "stub godot.exe"), "--headless", "--path", str(game), "--script"]
    script = Path(args[5])
    assert script.parent == kit and script.read_text() == "runtime" and args[6] == "--"
    scenes = game / "gen/ships"
    if script.name == "install.gd":
        put(scenes / "station_T2.scn", "new T2")
        print("T2 INSTALL READBACK PASS")
    elif script.name == "outpost_install.gd":
        assert args[7:] == [str(glb)]
        put(scenes / "station_outpost.scn", "new outpost")
        print("OUTPOST INSTALL READBACK PASS")
        if mode == "dirty": print("SCRIPT ERROR: missing hulk_stock")
    elif script.name == "debris_install.gd":
        assert args[7:] == [str(debris)]
        put(scenes / "station_T2_debris.scn", "new debris")
        print("T2 DEBRIS CACHE INSTALLED")
    else:
        assert script.name == "debris_check.gd" and (kit / "inspect.gd").read_text() == "runtime"
        if mode == "kit": sys.exit(7)
        if mode == "modified": put(scenes / "station_T2_debris.scn", "different")
        if mode == "options": put(root / "real profile/Godot/app_userdata/Voidsworn/battle_opts.json", "changed")
        if mode == "overlap": put(pc / "queue_b/running/paired.bat", "running")
        put(Path(args[7]), '{"pass":true}')
        print("T2 DEBRIS CHECK PASS")

{"setup": setup, "gh": approval, "tmo": watchdog}[sys.argv[1]]()
`;
try {
  fs.mkdirSync(temp);
  const parsed = exec('powershell.exe', ['-NoProfile', '-Command',
    '$e=$null; [void][Management.Automation.Language.Parser]::ParseFile($env:STATION_PS,[ref]$null,[ref]$e); ' +
    'if ($e.Count) { $e; exit 1 }; $PSVersionTable.PSVersion.ToString()']);
  assert.match(parsed, /^5\.1\./);
  console.log('PASS PS ' + parsed + ' ParseFile zero errors, CRLF and batch labels');
  put(path.join(dir, 'fixture.py'), fixture);
  for (const [file, name] of [[path.join(dir, 'gh.cmd'), 'gh'], [path.join(tools, 'tmo.bat'), 'tmo']]) {
    put(file, '@echo off\r\n"' + python + '" -I -B "%USERPROFILE%\\fixture.py" ' + name + ' %*\r\nexit /b %ERRORLEVEL%\r\n');
  }
  for (const tool of ['godot', 'blender']) {
    const file = path.join(dir, 'stub ' + tool + '.exe');
    put(file, 'stub');
    put(path.join(pc, tool + '_path.txt'), file);
  }
  put(path.join(pc, 'tools_live/current.txt'), '123456789abc');
  for (const folder of ['queue/running', 'queue_b/running']) fs.mkdirSync(path.join(pc, folder), { recursive: true });
  const pin = exec(python, ['-I', '-B', 'fixture.py', 'setup']);
  assert.match(pin, /^[0-9a-f]{40}$/);
  const targets = ['assets/ships/station_T2/station_T2.glb', 'assets/ships/station_outpost/station_outpost.glb',
    'gen/ships/station_T2.scn', 'gen/ships/station_outpost.scn', 'gen/ships/station_T2_debris.scn'];
  const target = i => path.join(game, targets[i]);
  put(options, 'original');
  put(path.join(game, '.stage7.lock'), '');
  for (const name of ['project.godot', 'assets/ships/a4_props.gd', 'assets/ships/stale.gd', 'gen/look.gd',
    'gen/stray.gd', 'assets/ships/other/model.glb', 'gen/manifest.json', 'assets/ships/manifest.json']) {
    put(path.join(game, name), 'installed');
  }
  for (const i of [0, 1, 2, 4]) put(target(i), 'original ' + i);
  const before = inventory(game);
  const launch = (file, words, changes, error) => exec('cmd.exe', ['/d', '/c', 'call', file, ...words], changes, error);
  function publish(mode, error) {
    const output = path.join(dir, 'output ' + mode);
    const args = [run, '-Pin', pin, '-OutDir', output];
    if (mode !== 'search') args.push('-BuildRoot', game, '-RepoMirror', mirror);
    if (mode !== 'search') args.push('-ApprovalComment', '7743064433', '-ApprovalIssue', '3245');
    launch(bat, args, { CASE: mode, GH_CONFIG_DIR: mode === 'search' ? path.join(dir, 'custom') : '' }, error);
    assert.deepEqual(fs.readdirSync(temp), [], 'private checkout leaked');
    const result = text(path.join(output, 'result.txt'));
    if (error) {
      assert.match(result, /all done FAILED/);
      assert.deepEqual(inventory(game), before);
      if (mode === 'rollback') {
        assert.match(result, /^Backup /m);
        console.log('PASS failure on the fifth replacement rolled back all four earlier writes');
      } else {
        assert(!fs.existsSync(path.join(game, '_replaced')));
        console.log('PASS refused ' + mode + ' before any game write');
      }
    }
    return result;
  }

  const source = path.join(run, 'station/station_T2.glb');
  fs.unlinkSync(path.join(game, 'project.godot'));
  try {
    launch(bat, [run, '-Pin', pin], {}, /Missing game project/);
  } finally {
    put(path.join(game, 'project.godot'), 'installed');
  }
  assert.deepEqual(inventory(game), before);
  assert(!fs.existsSync(path.join(game, '_replaced')));
  console.log('PASS refused missing game project');
  const receipt = path.join(run, 'station/.done.json');
  const savedReceipt = text(receipt);
  const incomplete = JSON.parse(savedReceipt);
  delete incomplete.sha256['station_outpost.glb'];
  put(receipt, JSON.stringify(incomplete));
  publish('missingHash', /SHA-256 mismatch/);
  put(receipt, savedReceipt);
  const original = fs.readFileSync(source);
  fs.unlinkSync(source);
  publish('missingGLB', /SHA-256 mismatch|Missing|not found/);
  put(source, 'bad');
  publish('badHash', /SHA-256 mismatch/);
  put(source, original);
  put(path.join(pc, 'gpu_slot_1'), 'claimed');
  publish('busy', /Active GPU claim/);
  put(path.join(pc, 'gpu_slot_1'), '');
  for (const mode of ['missing', 'scope', 'author', 'wrongIssue', 'wrongPin']) publish(mode, /No Ryan R547 OK/);
  publish('dirty', /SCRIPT ERROR/);
  for (const mode of ['material_source_sha256', 'generator_sha256']) publish(mode, /Debris manifest hash mismatch/);
  publish('tag', /neutral debris material/);
  publish('kit', /exit status 7/);
  publish('modified', /changed during readback/);
  publish('options', /real options changed/);
  put(options, 'original');
  publish('overlap', /Active queue job/);
  fs.unlinkSync(path.join(pc, 'queue_b/running/paired.bat'));

  fs.chmodSync(target(4), 0o444);
  try {
    publish('rollback', /PermissionError|Access is denied/);
  } finally {
    fs.chmodSync(target(4), 0o666);
  }

  for (const mode of ['search', 'explicit']) {
    const result = publish(mode);
    assert.match(result, /Ryan's real options unchanged\r?\nall done PASS\s*$/);
    const backup = result.match(/^Backup (.+)$/m)[1];
    const undo = path.join(backup, 'UNDO_station.bat');
    assert(result.includes(undo));
    checkBatch(undo);
    assert.equal(text(options), 'original');
    assert.equal(text(path.join(game, 'assets/ships/a4_props.gd')), 'installed');
    assert.equal(hash(target(0)), hash(source));
    assert.equal(hash(target(1)), hash(path.join(run, 'station/station_outpost.glb')));
    assert.deepEqual([2, 3, 4].map(i => text(target(i))), ['new T2', 'new outpost', 'new debris']);
    for (const [i, name] of targets.entries()) {
      assert(result.includes('SHA-256 ' + hash(target(i)) + '  ' + name));
      if (i === 3) assert(!fs.existsSync(path.join(backup, name)));
      else assert.equal(text(path.join(backup, name)), 'original ' + i);
    }
    const installed = inventory(game);
    const kept = path.join(backup, targets[0]);
    put(kept, 'corrupt');
    launch(undo, [], {}, /backup changed/);
    assert.deepEqual(inventory(game), installed);
    put(kept, 'original 0');
    put(target(3), 'later publish');
    launch(undo, [], {}, /changed since/);
    assert.equal(text(target(3)), 'later publish');
    put(target(3), 'new outpost');
    assert.deepEqual(inventory(game), installed);
    assert.match(launch(undo, [], {}), /Station undo PASS/);
    assert.deepEqual(inventory(game), before);
    assert(!fs.existsSync(target(3)));
    console.log('PASS ' + mode + ' approval, pinned scripts, five SHA-256 readbacks, stale undo refusal and exact restore');
  }
} finally {
  fs.rmSync(dir, { recursive: true, force: true });
}
