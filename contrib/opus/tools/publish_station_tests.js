#!/usr/bin/env node
// Refs #4007. Real Windows launcher, Git mirror, Colab receipts and undo.
// The only tools visible to the fixture for approval and kit steps are local stubs.
// Refs #4009. gen/manifest.json rides in the same transaction, the real opus_job_head.ps1 shipcheck passes on the
// installed tree, -SyncManifestOnly repairs only the Station rows, and playtest_export.bat validates and lints.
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
const head = path.join(repo, 'tools/pc/jobs/opus_job_head.ps1');
const playtest = path.join(repo, 'tools/pc/jobs/playtest_export.bat');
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
  for (const [, label] of body.matchAll(/(?:goto |call :)(\w+)/ig)) assert(body.includes('\r\n:' + label + '\r\n'));
}
checkBatch(bat);
checkBatch(playtest);
{
  // The daytime export is the overnight job with no night window: same head, steps, idle-only promotion and record.
  const body = text(playtest);
  assert.match(body, /^@echo off\r\nrem PC_GPU_QUEUE=solo\r\n/);
  for (const line of ['set "JOB=playtest_export"', 'set "LABEL=3804"', 'set "TOOLS=godot"', 'set "OJ_SLOTS=0"',
    'set "OJ_SLOT_KIND=cpu"', 'call "%HEAD%" init "%JOB%" "%LABEL%" "%TOOLS%"', 'call "%HEAD%" checkout %1 %2',
    'call "%HEAD%" ships', 'g2_playtest_capture.bat" prepare %PT_PIN% %PT_DATE%', 'set "G2_PROMOTE_ONLY_IDLE=1"',
    'set "G2_PROMOTE_CHECK="', 'call "%PT_HERE%g2_export.bat" "%OJ_REPO%\\godot"', 'pushd "%VT%\\build"',
    "'Voidsworn.exe', 'Voidsworn.console.exe', 'Voidsworn.pck'", 'Get-FileHash', "overnight_export\\state.txt",
    "('exported ' + $env:PT_PIN)", 'call "%HEAD%" tail', 'g2_export_log.txt']) assert(body.includes(line), line);
  assert.doesNotMatch(body, /overnight_export\.ps1|-Check (?:start|promote)|G2_PROMOTE_CHECK=[^"]/);
  // cmd exits are exit /b; exit inside an inline PowerShell command is PowerShell's own.
  assert.doesNotMatch(body, /(?:^|&\s*)exit (?!\/b)/im);
  const lint = spawnSync(process.execPath, [path.join(repo, 'contrib/opus/tools/job_bat_lint.js'), '--file', playtest],
    { cwd: repo, encoding: 'utf8', timeout: 120000 });
  assert.equal(lint.status, 0, lint.stdout + lint.stderr);
  assert.match(lint.stdout, /^PASS: job_bat_lint/m);
  const ephemeral = spawnSync(process.execPath, [path.join(repo, 'contrib/opus/tools/pc_ephemeral_lint.js'), playtest,
    bat, ps], { cwd: repo, encoding: 'utf8', timeout: 120000 });
  assert.equal(ephemeral.status, 0, ephemeral.stdout + ephemeral.stderr);
  // Only the shared overnight_export\state.txt record, which the overnight job writes too, is outside _ephemeral.
  for (const line of (ephemeral.stdout + ephemeral.stderr).split(/\r?\n/).filter(Boolean)) {
    assert.match(line, /playtest_export\.bat:\d+: literal .* 'overnight_export'/);
  }
  console.log('PASS playtest_export.bat job_bat_lint and pc_ephemeral_lint zero errors');
  console.log('PASS playtest_export.bat CRLF, labels, solo queue line, head steps and no night window');
}
if (process.platform !== 'win32') {
  console.log('SKIP Station publish fixtures require Windows cmd.exe and PowerShell 5.1');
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

function glb(doc) {
  const json = Buffer.from(JSON.stringify(doc));
  const header = Buffer.alloc(20);
  header.write('glTF', 0);
  header.writeUInt32LE(2, 4);
  header.writeUInt32LE(20 + json.length, 8);
  header.writeUInt32LE(json.length, 12);
  header.write('JSON', 16);
  return Buffer.concat([header, json]);
}

// build_assets.gd source_stamp of a ship whose only source is <code>.glb with embedded maps.
function stamp(file) {
  const name = path.basename(file);
  return JSON.stringify({ [name]: [Math.floor(fs.statSync(file).mtimeMs / 1000), fs.statSync(file).size, hash(file)] });
}

const fixture = String.raw`import os, sys, json, hashlib, struct, subprocess
from pathlib import Path
root = Path(os.environ["USERPROFILE"])
pc = root / "Downloads/voidsworn_test"
repo = Path(os.environ["STATION_REPO"])
run = root / "station run"
scripts = Path("tools/blender/kits/hegemony_station")
cleaner = ("tools/recipe/gltf_frame_clean.py", "tools/recipe/destruct_v2.py")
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
    for name in cleaner:
        put(src / name, "runtime")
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
        assert (game / name).read_bytes() == (pc / "build/godot" / name).read_bytes(), name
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
        for name in cleaner:
            assert (work / "pin" / name).read_text() == "runtime", name
        manifest = dict(palette="neutral", frame_clean=True, material_source_sha256=digest(t2), generator_sha256=digest(gen))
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
  for (const script of [ps, head]) {
    const parsed = exec('powershell.exe', ['-NoProfile', '-Command',
      '$e=$null; [void][Management.Automation.Language.Parser]::ParseFile($env:STATION_PS,[ref]$null,[ref]$e); ' +
      'if ($e.Count) { $e; exit 1 }; $PSVersionTable.PSVersion.ToString()'], { STATION_PS: script });
    assert.match(parsed, /^5\.1\./);
    console.log('PASS PS ' + parsed + ' ParseFile zero errors: ' + path.basename(script));
  }
  // playtest_export.bat: validate arguments before the job can start.
  const exportCase = (words, changes, failure) => {
    const res = spawnSync('cmd.exe', ['/d', '/c', 'call', playtest, ...words], { cwd: dir, encoding: 'utf8',
      env: { ...env, PT_PIN: '', PT_DATE: '', OPUS_JOB_HEAD: '', OPUS_JOB_HEAD_PREMERGE: '', ...changes },
      windowsHide: true, timeout: 60000 });
    assert.equal(res.status, 2, res.stdout + res.stderr);
    assert.match(res.stdout + res.stderr, failure);
  };
  const goodPin = 'e18a01c345f18a4f67415ec745c3799659819633';
  const goodDate = '2026-12-15T09:30:00-06:00';
  exportCase([], {}, /usage/);
  for (const bad of ['e18a01c3', goodPin.toUpperCase(), goodPin + '0', 'g' + goodPin.slice(1)]) {
    exportCase([bad, goodDate], {}, /40 lowercase hex/);
  }
  exportCase([goodPin], {}, /no commit date/);
  for (const bad of ['2026-12-15', 'yesterday', '2026-12-15 09:30:00']) exportCase([goodPin, bad], {}, /git %cI date/);
  // Valid arguments (or PT_PIN and PT_DATE) pass validation and reach the tools_live head lookup.
  exportCase([goodPin, goodDate], {}, /no tools_live|no head at/);
  exportCase([goodPin, '2026-12-15T15:30:00Z'], {}, /no tools_live|no head at/);
  exportCase([], { PT_PIN: goodPin, PT_DATE: goodDate }, /no tools_live|no head at/);
  console.log('PASS playtest_export.bat exit 2 on bad commit or date');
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
    'gen/stray.gd', 'assets/ships/other/model.glb', 'assets/ships/manifest.json']) {
    put(path.join(game, name), 'installed');
  }
  for (const i of [0, 1, 2, 4]) put(target(i), 'original ' + i);
  // A live manifest as PC Report #183 found it: a current ship, an older entry with no ship folder, the stale
  // station_T2 stamp and no station_outpost row.
  const allyGlb = path.join(game, 'assets/ships/ally/ally.glb');
  put(allyGlb, glb({ asset: { version: '2.0' }, images: [{ bufferView: 0, mimeType: 'image/png' }] }));
  put(path.join(game, 'gen/ships/ally.scn'), 'ally scene');
  const manifestFile = path.join(game, 'gen/manifest.json');
  const staleRow = { mirror: false, res: 'res://gen/ships/station_T2.scn', v: 3,
    src: JSON.stringify({ 'station_T2.glb': [79689820, 123, 'd0af9c4b' + '0'.repeat(56)] }) };
  const staleManifest = { complete: true, hulls: { H1: { res: 'res://gen/hulls/H1.res', v: 3 } },
    rocks: { r1: 'res://gen/rocks/r1.res' }, sky: 'res://gen/sky.res', version: 3,
    ships: { ally: { mirror: false, res: 'res://gen/ships/ally.scn', src: stamp(allyGlb), v: 3 },
      legacy: { mirror: true, res: 'res://gen/ships/legacy.scn', src: '1:2;', v: 3 }, station_T2: staleRow } };
  put(manifestFile, JSON.stringify(staleManifest, null, 2));
  const staleBytes = fs.readFileSync(manifestFile);
  const before = inventory(game);
  function shipcheck(failure) {
    // The real head, on the live tree, as every opus_job_head job runs it after its ships copy.
    return exec('powershell.exe', ['-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-File', head,
      'shipcheck', path.dirname(game), path.join(dir, 'identity.txt'), 'station_T2 station_outpost'], {}, failure);
  }
  function stationRows() {
    // Exact source_stamp rows for the installed glbs; every other key exactly as before.
    const doc = JSON.parse(text(manifestFile));
    const want = JSON.parse(JSON.stringify(staleManifest));
    for (const code of ['station_T2', 'station_outpost']) {
      const file = path.join(game, 'assets/ships', code, code + '.glb');
      want.ships[code] = { mirror: false, res: 'res://gen/ships/' + code + '.scn', src: stamp(file), v: 3 };
      assert.equal(doc.ships[code].src, JSON.stringify({ [code + '.glb']: [Math.floor(fs.statSync(file).mtimeMs / 1000),
        fs.statSync(file).size, hash(file)] }));
    }
    assert.deepEqual(doc, want);
    assert.match(text(manifestFile), /^\{\n  "complete": true,\n/);
  }
  shipcheck(/station_T2 cache was built from other files.*size differs[\s\S]*station_outpost is needed by this job/);
  console.log('PASS the stale station_T2 row and missing station_outpost row fail the real shipcheck first');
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
        assert.deepEqual(fs.readFileSync(manifestFile), staleBytes);
        console.log('PASS failure on the fifth replacement rolled back all four earlier writes and kept the manifest');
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
  publish('frame_clean', /Debris was not frame cleaned/);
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
    assert.match(result, /^Station manifest rows read back: station_T2, station_outpost$/m);
    assert.match(result, /^shipcheck: ships match their cache: 3 hull\(s\), 1 older entr\(ies\)/m);
    stationRows();
    assert.match(shipcheck(), /ships match their cache: 3 hull/);
    const backup = result.match(/^Backup (.+)$/m)[1];
    assert.equal(path.basename(path.dirname(backup)), '_replaced');
    assert.match(path.basename(backup), /^station_\d{8}_\d{6}_\d{3}$/);
    assert.deepEqual(fs.readFileSync(path.join(backup, 'gen/manifest.json')), staleBytes);
    assert(result.includes('SHA-256 ' + hash(manifestFile) + '  gen/manifest.json'));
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
    const installedManifest = fs.readFileSync(manifestFile);
    put(manifestFile, installedManifest.toString() + ' ');
    launch(undo, [], {}, /changed since/);
    put(manifestFile, installedManifest);
    assert.deepEqual(inventory(game), installed);
    assert.match(launch(undo, [], {}), /Station undo PASS/);
    assert.deepEqual(inventory(game), before);
    assert.deepEqual(fs.readFileSync(manifestFile), staleBytes);
    assert(!fs.existsSync(target(3)));
    console.log('PASS ' + mode + ' approval, pinned scripts, six SHA-256 readbacks with exact Station manifest rows, ' +
      'real shipcheck, stale undo refusal and byte-exact restore');
  }

  // -SyncManifestOnly: Station files already installed by an older publish, with the manifest left stale.
  const replaced = path.join(game, '_replaced');
  const manifestBackups = () => fs.readdirSync(replaced).filter(name => name.startsWith('station_manifest_'));
  for (const i of [0, 1]) fs.copyFileSync(path.join(run, 'station', path.basename(targets[i])), target(i));
  put(target(3), 'installed outpost');
  const live = inventory(game);
  function syncManifest(name, error, changes = {}, extra = []) {
    const output = path.join(dir, 'sync ' + name);
    const res = launch(bat, ['-SyncManifestOnly', '-OutDir', output, ...extra], changes, error);
    assert.deepEqual(fs.readdirSync(temp), [], 'sync helpers leaked');
    const result = text(path.join(output, 'result.txt'));
    if (error) {
      assert.match(result, /all done FAILED/);
      assert.deepEqual(manifestBackups(), []);
      console.log('PASS -SyncManifestOnly refused ' + name + ' before any game write');
    }
    return result + res;
  }
  const refuse = (name, file, data, error) => {
    const saved = fs.existsSync(file) ? fs.readFileSync(file) : null;
    if (data === null) fs.unlinkSync(file);
    else put(file, data);
    try {
      syncManifest(name, error);
    } finally {
      if (saved === null) fs.unlinkSync(file);
      else put(file, saved);
    }
    assert.deepEqual(inventory(game), live);
  };
  refuse('missing outpost scene', target(3), null, /Missing or empty live Station file: gen\/ships\/station_outpost\.scn/);
  refuse('empty debris scene', target(4), '', /Missing or empty live Station file: gen\/ships\/station_T2_debris\.scn/);
  refuse('empty manifest', manifestFile, '', /Missing or empty live Station file: gen\/manifest\.json/);
  refuse('missing T2 glb', target(0), null, /Missing or empty live Station file: assets\/ships\/station_T2/);
  refuse('external map', target(0), glb({ asset: { version: '2.0' }, images: [{ uri: 'maps/T2_albedo.png' }] }),
    /station_T2\.glb has external image URIs \['maps\/T2_albedo\.png'\]/);
  refuse('bad glb', target(1), 'not a glb', /Bad GLB header/);
  refuse('busy GPU', path.join(pc, 'gpu_slot_1'), 'claimed', /Active GPU claim/);
  refuse('running job', path.join(pc, 'queue/running/paired.bat'), 'running', /Active queue job/);
  const locker = spawnSync(python, ['-I', '-B', '-c', 'import msvcrt, subprocess, sys\n' +
    'lock = open(sys.argv[1], "a+b"); lock.seek(0); msvcrt.locking(lock.fileno(), msvcrt.LK_NBLCK, 1)\n' +
    'print(subprocess.run(sys.argv[2:], capture_output=True, text=True).stdout)',
  path.join(game, '.stage7.lock'), 'cmd.exe', '/d', '/c', 'call', bat, '-SyncManifestOnly', '-OutDir',
  path.join(dir, 'sync locked')], { cwd: dir, env, encoding: 'utf8', windowsHide: true, timeout: 60000 });
  assert.equal(locker.status, 0, locker.stdout + locker.stderr);
  assert.match(text(path.join(dir, 'sync locked/result.txt')), /all done FAILED: .*Permission denied|all done FAILED: .*\[Errno 13\]|all done FAILED: .*\[Errno 36\]/);
  assert.deepEqual(manifestBackups(), []);
  assert.deepEqual(inventory(game), live);
  console.log('PASS -SyncManifestOnly refused while another install holds .stage7.lock');
  shipcheck(/station_T2 cache was built from other files.*size differs/);

  const synced = syncManifest('repair', null, {}, ['-BuildRoot', game]);
  assert.match(synced, /Ryan's real options unchanged\r?\nall done PASS\s*$/);
  assert.match(synced, /^shipcheck: ships match their cache: 3 hull\(s\)/m);
  stationRows();
  assert.match(shipcheck(), /ships match their cache: 3 hull/);
  const after = inventory(game);
  assert.deepEqual(Object.keys(after).filter(name => after[name] !== live[name]), [path.join('gen', 'manifest.json')]);
  const [kept] = manifestBackups();
  const backup = path.join(replaced, kept);
  assert.match(kept, /^station_manifest_\d{8}_\d{6}_\d{3}$/);
  assert(synced.includes('Backup ' + backup));
  assert.deepEqual(fs.readdirSync(backup, { recursive: true }).sort(),
    ['UNDO_station_manifest.bat', 'gen', path.join('gen', 'manifest.json'), 'restore.py', 'station.json']);
  assert.deepEqual(fs.readFileSync(path.join(backup, 'gen/manifest.json')), staleBytes);
  const undoManifest = path.join(backup, 'UNDO_station_manifest.bat');
  checkBatch(undoManifest);
  assert.equal(text(options), 'original');
  console.log('PASS -SyncManifestOnly repaired the stale station_T2 and missing station_outpost rows, kept every ' +
    'other key, passed the real shipcheck and saved a manifest-only backup');

  const again = syncManifest('again', null);
  assert.match(again, /already match the installed glbs; nothing replaced/);
  assert.match(again, /all done PASS/);
  assert.deepEqual(manifestBackups(), [kept]);
  assert.deepEqual(inventory(game), after);

  const syncedManifest = fs.readFileSync(manifestFile);
  put(manifestFile, syncedManifest.toString() + ' ');
  launch(undoManifest, [], {}, /changed since/);
  put(manifestFile, syncedManifest);
  const t2 = fs.readFileSync(target(0));
  put(target(0), 'later T2');
  launch(undoManifest, [], {}, /changed since/);
  put(target(0), t2);
  put(path.join(backup, 'gen/manifest.json'), 'corrupt');
  launch(undoManifest, [], {}, /Station manifest backup changed/);
  put(path.join(backup, 'gen/manifest.json'), staleBytes);
  assert.deepEqual(inventory(game), after);
  assert.match(launch(undoManifest, [], {}), /Station manifest undo PASS/);
  assert.deepEqual(fs.readFileSync(manifestFile), staleBytes);
  assert.deepEqual(inventory(game), live);
  console.log('PASS -SyncManifestOnly no-op rerun, stale undo refusal and byte-exact UNDO_station_manifest.bat restore');
} finally {
  fs.rmSync(dir, { recursive: true, force: true });
}
