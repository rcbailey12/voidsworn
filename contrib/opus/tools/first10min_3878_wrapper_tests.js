'use strict';
// Auto-discovered standing row. Parse both scripts without invoking the recorder on hosted Linux.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { execFileSync } = require('node:child_process');

const root = path.resolve(__dirname, '../../..');
const windows = process.platform === 'win32';
const shell = windows ? 'powershell.exe' : 'pwsh';
const flags = ['-NoProfile', '-NonInteractive', ...(windows ? ['-ExecutionPolicy', 'Bypass'] : [])];
const run = (...args) => execFileSync(shell, [...flags, ...args], { cwd: root, encoding: 'utf8', windowsHide: true, stdio: ['ignore', 'pipe', 'pipe'] });
const fixture = 'contrib/opus/tools/first10min_3878_tests.ps1';
assert.match(fs.readFileSync(path.join(root, 'tools/pc/jobs/FIRST10MIN_3878.bat'), 'utf8'),
  /-File "%JW_TOOLS%\\first10min_3878\.ps1"/i);

const parse = `
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
function Read-ScriptAst($File) {
    $tokens = $errors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile((Resolve-Path $File).Path, [ref]$tokens, [ref]$errors)
    if ($errors.Count) { throw "$File $errors" }
    return $ast
}
$recorder = Read-ScriptAst 'tools/pc/first10min_3878.ps1'
$fixture = Read-ScriptAst '${fixture}'
$functions = { param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] }
$packet = $recorder.FindAll($functions, $true) | Where-Object Name -eq 'New-CapturePacket'
$table = $packet.Body.Find({
    param($n) $n -is [System.Management.Automation.Language.HashtableAst] -and
        $n.KeyValuePairs.Item1.Value -contains 'schema'
}, $true)
$fields = @{}
foreach ($pair in $table.KeyValuePairs) { $fields[$pair.Item1.Value] = $pair.Item2.Extent.Text }
foreach ($name in 'required_commit','files','main_run','real_options','launches','checkpoints') {
    if (!$fields.ContainsKey($name)) { throw "Missing manifest field $name" }
}
if ($fields.schema -ne '1' -or $fields.issue -ne '3878' -or $fields.status -ne "'FAILED'") { throw 'Bad manifest defaults' }
if ($fixture.FindAll($functions, $true).Name -notcontains 'Invoke-WrappedGame') { throw 'Missing fake game boundary' }
if (!$fixture.Find({ param($n) $n -is [System.Management.Automation.Language.CommandAst] -and
    $n.GetCommandName() -eq 'New-CapturePacket' }, $true)) { throw 'Missing packet test' }
$PSVersionTable.PSVersion.ToString()
`;
const version = run('-EncodedCommand', Buffer.from(parse, 'utf16le').toString('base64')).trim();
assert.match(version, windows ? /^5\.1\./ : /^\d+\.\d+\./);
console.log('PASS #3878 PowerShell ' + version + ' syntax, packet manifest, job and fixture wiring');
if (windows) {
  const output = run('-File', fixture);
  assert.match(output, /^PASS #3878 isolated movie, trace, profile, export, options, source and checkpoint fixtures\s*$/m);
  process.stdout.write(output);
}
