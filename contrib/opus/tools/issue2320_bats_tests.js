'use strict';

const assert = require('node:assert/strict');
const {spawnSync} = require('node:child_process');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const pc = path.resolve(__dirname, '../../../tools/pc');
const read = name => fs.readFileSync(path.join(pc, name), 'utf8');
let failures = 0;

function check(name, test) {
  try {
    test();
    console.log('PASS: ' + name);
  } catch (err) {
    failures++;
    console.error('FAIL: ' + name + ' (' + err.message + ')');
  }
}

function windowsRun(exe, args, files = {}) {
  const scratch = fs.mkdtempSync(path.join(os.tmpdir(), 'voidsworn-2320-bats-'));
  const output = path.join(scratch, 'run.log');
  try {
    for (const [name, contents] of Object.entries(files)) fs.writeFileSync(path.join(scratch, name), contents);
    const fd = fs.openSync(output, 'w');
    let run;
    try {
      run = spawnSync(exe, args, {cwd: scratch, stdio: ['ignore', fd, fd], timeout: 10000});
    } finally {
      fs.closeSync(fd);
    }
    if (run.error) throw run.error;
    return {status: run.status, text: fs.readFileSync(output, 'utf8').trim()};
  } finally {
    for (const name of [...Object.keys(files), 'run.log']) fs.rmSync(path.join(scratch, name), {force: true});
    fs.rmdirSync(scratch);
  }
}

for (const [file, name] of [
  ['claude_api_key.bat', 'VOIDSWORN_CLAUDE_API_KEY'],
  ['openai_api_key.bat', 'VOIDSWORN_OPENAI_API_KEY'],
  ['kimi_code_key.bat', 'KIMI_CODE_API_KEY'],
  ['elevenlabs_api_key.bat', 'VOIDSWORN_ELEVENLABS_API_KEY'],
]) {
  check(file + ' masks input and keeps the value out of cmd', () => {
    const bat = read(file);
    const eleven = name === 'VOIDSWORN_ELEVENLABS_API_KEY';
    assert(/Read-Host\b[^\r\n]*-AsSecureString\b/i.test(bat), 'the prompt must mask what is typed');
    if (eleven) {
      assert(bat.includes("$n = '" + name + "'"));
      assert(bat.includes("SetEnvironmentVariable($name, $v, 'User')"));
      assert(!bat.includes('/selftest'), 'no persistent registry write in a selftest');
    } else {
      assert(new RegExp("SetEnvironmentVariable\\('" + name + "', \\$[a-z]+, 'User'\\)", 'i').test(bat), 'the existing user setting must be used');
    }
    assert.doesNotMatch(bat, /\bset\s+\/p\b|\bsetx\s|%K%/i);
    assert.match(bat, /ZeroFreeBSTR/);
    if (process.platform !== 'win32') return;
    // Exercise the PowerShell body without a real key, prompt, or persistent registry write.
    const dummy = '2320-dummy-not-a-key';
    const command = bat.match(/^powershell -NoProfile (?:-ExecutionPolicy Bypass )?-Command "(.*)"\r?$/im)[1]
      .replace("'User'", "'Process'")
      .replace(/exit 0(?=\s*\}?\s*$)/, `if ([Environment]::GetEnvironmentVariable('${name}', 'Process') -cne '${dummy}') { exit 2 }; exit 0`);
    assert(!command.includes("'User'"), 'a fixture cannot persist the dummy');
    const prompt = "function Read-Host { param([switch]$AsSecureString); if (-not $AsSecureString) { throw 'not masked' }; ";
    const filled = windowsRun('powershell.exe', ['-NoProfile', '-Command',
      prompt + `ConvertTo-SecureString '${dummy}' -AsPlainText -Force }; ` + command]);
    assert.equal(filled.status, 0);
    if (eleven) assert.match(filled.text, /Saved\./); else assert.equal(filled.text, '');
    const empty = windowsRun('powershell.exe', ['-NoProfile', '-Command',
      prompt + '[Security.SecureString]::new() }; ' + command]);
    assert.equal(empty.status, 1);
    if (eleven) assert.match(empty.text, /Nothing pasted/); else assert.equal(empty.text, '');
  });
}

check('play.bat forwards arguments and exit code to Godot, not the browser', () => {
  const bat = read('play.bat');
  assert.match(bat, /^call "%~dp0play_godot\.bat" %\*\s*$/im);
  assert.doesNotMatch(bat, /msedge|index_test\.html|http\.server/i);
  if (process.platform !== 'win32') return;
  const run = windowsRun('cmd.exe', ['/d', '/c', 'play.bat', '--headless'], {
    'play.bat': bat,
    'play_godot.bat': '@echo off\r\necho GODOT %*\r\nexit /b 42\r\n',
  });
  assert.equal(run.status, 42);
  assert.equal(run.text, 'GODOT --headless');
});

process.exitCode = failures ? 1 : 0;
