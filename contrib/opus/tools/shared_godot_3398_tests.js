'use strict';
// Issue 3398: verify Assert-SharedImportScratch keeps the three existing 2-arg callers working,
// widens to OPUS3055_EXE cold checkouts only (before any third job type), wraps every Test-Path
// in conditions in parentheses, and wires run_timeout.ps1 and OPUS3055_EXE.bat safely.
// Runs live PowerShell fixtures under powershell.exe on Windows and pwsh on Linux CI.
// Issue 4359: opus1663night is the third job type, and a passed export saves its import to the pool. The second fixture
// covers the project.godot hash, that save, donor replacement, failed saves and the idle GPU slot fallback.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { spawnSync } = require('node:child_process');

const ROOT = path.resolve(__dirname, '../../..');
const read = rel => fs.readFileSync(path.join(ROOT, rel), 'utf8').replace(/\r\n/g, '\n');

// 1. Static contract checks
const sharedImport = read('tools/pc/shared_godot_import.ps1');
const fleet = read('tools/pc/look_bench_fleet.ps1');
const disk = read('tools/pc/shared_godot_disk.ps1');
const timeoutPs = read('tools/pc/run_timeout.ps1');
const exeBat = read('tools/pc/jobs/OPUS3055_EXE.bat');
const playtestBat = read('tools/pc/jobs/playtest_export.bat');
const g2Bat = read('tools/pc/jobs/g2_export.bat');
for (const phase of ['before_import', 'after_import']) {
  assert(timeoutPs.includes("Write-JobStepEvidence (Format-SharedImportEvidence $sharedImport '" + phase + "')"));
}
const evidenceWriter = timeoutPs.match(/function Write-JobStepEvidence\(\$line\) \{[\s\S]*?\n\}/)[0];

assert(/Assert-SharedImportScratch\s+\$Project\s+\$env:TEMP\b/.test(fleet), 'look_bench_fleet.ps1 keeps 2-arg Assert-SharedImportScratch');
assert(/Assert-SharedImportScratch\s+\$project\s+\$env:TEMP\b/.test(disk), 'shared_godot_disk.ps1 keeps 2-arg Assert-SharedImportScratch');
assert(/Assert-SharedImportScratch\s+\$project\s+\$env:TEMP\s+\$gpuRoot\b/.test(timeoutPs), 'run_timeout.ps1 passes $gpuRoot as optional 3rd arg');
assert(/function\s+Assert-SharedImportScratch\(\$project,\s*\$scratch,\s*\$root\s*=\s*\$null\)/.test(sharedImport), 'Assert-SharedImportScratch keeps 2-arg calls working with optional 3rd arg');

// Every Test-Path inside a condition in shared_godot_import.ps1 must have parentheses around it.
const psLines = sharedImport.split('\n');
psLines.forEach((line, idx) => {
  const code = line.replace(/#.*$/, '');
  if (!/\bTest-Path\b/i.test(code)) return;
  assert(/\(\s*Test-Path\b/i.test(code) && !/-not\s+Test-Path\b/i.test(code) && !/(?:-and|-or)\s+Test-Path\b/i.test(code),
    `shared_godot_import.ps1 line ${idx + 1} has unparenthesized Test-Path: ${line.trim()}`);
});

// OPUS3055_EXE.bat enables TMO_SHARED_IMPORT only around its cold import step and clears it before later steps.
const setOn = exeBat.indexOf('set "TMO_SHARED_IMPORT=1"');
const coldStep = exeBat.indexOf('set "JW_STEP=cold import before export"');
const captureRc = exeBat.indexOf('set "EX_IMP_RC=%ERRORLEVEL%"');
const setOff = exeBat.indexOf('set "TMO_SHARED_IMPORT="');
const shipsStep = exeBat.indexOf('set "JW_STEP=ships cache before export"');
assert(setOn > 0 && coldStep > setOn && captureRc > coldStep && setOff > captureRc && shipsStep > setOff,
  'OPUS3055_EXE.bat must set TMO_SHARED_IMPORT=1 for cold import, capture ERRORLEVEL, and clear it before later steps');

// playtest_export.bat stays strictly read-only on slots/shared_godot: uses Invoke-SharedExportImportSeed,
// never sets TMO_SHARED_IMPORT=1, clears TMO_SHARED_IMPORT before cold import, captures PT_IMP_RC, and runs before g2_export.
assert(!playtestBat.includes('TMO_SHARED_IMPORT=1'),
  'playtest_export.bat must never set writable TMO_SHARED_IMPORT=1');
const ptSeed = playtestBat.indexOf('Invoke-SharedExportImportSeed');
const ptClear = playtestBat.indexOf('set "TMO_SHARED_IMPORT="');
const ptStep = playtestBat.indexOf('set "JW_STEP=cold import before export"');
const ptRc = playtestBat.indexOf('set "PT_IMP_RC=%ERRORLEVEL%"');
const ptExport = playtestBat.indexOf('g2_export.bat" "%OJ_REPO%\\godot"');
assert(ptSeed > 0 && ptClear > ptSeed && ptStep > ptClear && ptRc > ptStep && ptExport > ptRc,
  'playtest_export.bat must run read-only Invoke-SharedExportImportSeed, clear TMO_SHARED_IMPORT, capture PT_IMP_RC, and run before g2_export');

// g2_export.bat invokes read-only shared seed before --import (guarding unset $env:ROOT and clearing TMO_SHARED_IMPORT)
// and defaults export to --rendering-driver vulkan.
assert(g2Bat.includes('Invoke-SharedExportImportSeed'), 'g2_export.bat must invoke Invoke-SharedExportImportSeed before --import');
assert(g2Bat.includes('if ($env:ROOT)'), 'g2_export.bat must guard unset/empty $env:ROOT before calling .TrimEnd()');
assert(g2Bat.includes('set "TMO_SHARED_IMPORT="'), 'g2_export.bat must clear TMO_SHARED_IMPORT before --import');
assert(g2Bat.includes('--rendering-driver vulkan --path "%PROJ%" --export-release'), 'g2_export.bat must default to Vulkan shader-baker export');
assert(g2Bat.includes('if "%G2_EXPORT_HEADLESS%"=="1" goto export_headless'), 'g2_export.bat must keep G2_EXPORT_HEADLESS=1 opt-out');

// Issue 4359: playtest_export names the project it has seeded for exactly its own g2_export call. Every g2_export ending
// that passed saves a donor after its result is settled, and that step can only log.
const ptFlag = playtestBat.indexOf('set "G2_SEEDED_PROJECT=%OJ_REPO%\\godot"');
assert(ptFlag > ptRc && ptExport > ptFlag && playtestBat.indexOf('set "G2_SEEDED_PROJECT="') > ptExport, 'playtest_export.bat sets G2_SEEDED_PROJECT only around g2_export');
assert(!exeBat.includes('G2_SEEDED_PROJECT'), 'OPUS3055_EXE.bat seeds through tmo, so g2_export still records its identity');
const donorCalls = g2Bat.split('\ncall :publish_donor\n').slice(1);
assert.equal(donorCalls.length, 4, 'promoted, named folder, kept candidate and held candidate');
assert.deepEqual(donorCalls.map(rest => rest.split('\n')[0]), ['exit /b 0', 'exit /b 0', 'exit /b 0', 'exit /b 3'], 'the exit code is fixed whatever the save says');
assert(g2Bat.indexOf('\necho OK: %LIVE_EXPORT%') > 0 && g2Bat.indexOf('\necho OK: %LIVE_EXPORT%') < g2Bat.lastIndexOf('call :publish_donor\nexit /b 0\n\n:export_to_exists'), 'the donor is saved after the promotion');
const donorStep = g2Bat.slice(g2Bat.indexOf('\n:publish_donor\n'), g2Bat.indexOf('\n:failed\n'));
assert(/if "%G2_SHARED_IMPORT%"=="0" exit \/b 0/.test(donorStep) && /Publish-SharedExportDonor/.test(donorStep) && !/exit \/b [1-9]|goto failed/.test(donorStep), 'saving a donor never fails the export');

console.log('PASS static: 2-arg callers kept, run_timeout passes $gpuRoot, parenthesized Test-Path, OPUS3055_EXE/playtest_export/g2_export wired');

// 2. Live PowerShell fixture tests (Windows PowerShell 5.1 on Windows, pwsh on Linux CI)
const windows = process.platform === 'win32';
const shell = windows ? 'powershell.exe' : 'pwsh';
const probe = spawnSync(shell, ['-NoProfile', '-Command', '$PSVersionTable.PSVersion.ToString()'], { encoding: 'utf8', windowsHide: true });
if (probe.error || probe.status !== 0) {
  if (process.env.CI) throw new Error(`${shell} is required in CI`);
  console.log(`SKIP live Assert-SharedImportScratch fixtures: ${shell} unavailable`);
  process.exit(0);
}
const psVersion = (probe.stdout || '').trim();

// The whole second fixture. It makes its own PC folders, checkouts, engine files and imports from plain text.
const POOL_FIXTURE = String.raw`param([string]$RepoRoot, [string]$Fixture)
$ErrorActionPreference = 'Stop'
. (Join-Path $RepoRoot 'tools/pc/shared_godot_import.ps1')
$windowsHost = [IO.Path]::DirectorySeparatorChar -eq '\'
# Windows access rules do not exist on Linux, so a list of marked files stands in for them. Everything else here is the
# real code on both.
if (-not $windowsHost) {
  $script:markedFiles = @{}
  function Set-PayloadReadOnly($file) { $script:markedFiles[$file] = 'marked' }
  function Get-SharedAccess($file) { return [string]$script:markedFiles[$file] }
  function Restore-SharedAccess($file, $access) { if ($access) { $script:markedFiles[$file] = $access } else { $script:markedFiles.Remove($file) } }
}
$nl = [string][char]10
$variant = '--headless --import'
function Assert-That([bool]$ok, $label) { if (-not $ok) { throw "FAILED: $label" } }
function Write-Text($file, $text) {
  $null = [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($file))
  [IO.File]::WriteAllText($file, $text)
}
function Invoke-Git($dir, [string[]]$words) {
  $out = & git -C $dir @words
  if ($LASTEXITCODE -ne 0) { throw "git $words failed in $dir" }
  return ($out | Select-Object -Last 1)
}
function Get-Md5([byte[]]$bytes) {
  $md5 = [Security.Cryptography.MD5]::Create()
  try { return [BitConverter]::ToString($md5.ComputeHash($bytes)).Replace('-', '').ToLowerInvariant() } finally { $md5.Dispose() }
}
function Get-TreeText($dir, [switch]$Times) {
  # Every file's bytes, and its write time when asked, so "unchanged" means exactly that. Lock files are only held.
  # Folder times are left out: Windows settles them a moment after the copy that made the folder.
  $rows = @(foreach ($item in (Get-ChildItem -LiteralPath $dir -Recurse -Force | Sort-Object FullName)) {
    $row = $item.FullName.Substring($dir.Length)
    if ($item -is [IO.FileInfo] -and $item.Name -notin '.lock', '.slot-lease', '.slot-reset') { $row += '|' + (Get-FileHash -LiteralPath $item.FullName).Hash }
    if ($Times -and $item -is [IO.FileInfo]) { $row += '|' + $item.LastWriteTimeUtc.Ticks }
    $row
  })
  return ($rows -join $nl)
}

# ---- 1. The canonical project.godot hash
$probe = Join-Path $Fixture 'hash/project.godot'
function Get-TextHash($text) { Write-Text $probe $text; return (Get-SharedProjectHash $probe) }
$base = @'
; Engine configuration file.
config_version=5

[application]

config/name="Embers"
config/version="1.0"
run/main_scene="res://main.tscn"
config/features=PackedStringArray("4.7", "Forward Plus")
boot_splash/bg_color=Color(0.1, 0.2, 0.3, 1)
boot_splash/image="res://splash.png"
config/icon="res://icon.png"

[debug]

file_logging/enable_file_logging=true
file_logging/max_log_files=5
gdscript/warnings/untyped_declaration=1
gdscript/warnings/unsafe_cast=1

[input]

ui_accept={
"deadzone": 0.5,
"events": []
}

[rendering]

textures/vram_compression/import_etc2_astc=true
'@.Replace([string][char]13, '')
$baseHash = Get-TextHash $base
$same = [ordered]@{
  'new icon' = @('res://icon.png', 'res://new_icon.png')
  'icon removed' = @(('config/icon="res://icon.png"' + $nl), '')
  'native icon added' = @('config/icon=', ('config/windows_native_icon="res://icon.ico"' + $nl + 'config/icon='))
  'new splash' = @('res://splash.png', 'res://other splash.png')
  'new splash colour' = @('Color(0.1, 0.2, 0.3, 1)', 'Color(1, 1, 1e-05, 0.5)')
  'new version' = @('config/version="1.0"', 'config/version="2.0 \"beta\""')
  'new name' = @('config/name="Embers"', 'config/name="Embers of the Hollow Sun"')
  'more log files' = @('max_log_files=5', 'max_log_files=20')
  'log switch' = @('enable_file_logging=true', 'enable_file_logging=false')
  'log path added' = @('file_logging/max', ('file_logging/log_path="user://logs/game.log"' + $nl + 'file_logging/max'))
  'warning level' = @('untyped_declaration=1', 'untyped_declaration=2')
  'warning removed' = @(('gdscript/warnings/unsafe_cast=1' + $nl), '')
  'warnings switched off' = @('gdscript/warnings/unsafe_cast=1', ('gdscript/warnings/enable=false' + $nl + 'gdscript/warnings/renamed_in_godot_4_hint=false'))
}
foreach ($name in $same.Keys) {
  $text = $base.Replace($same[$name][0], $same[$name][1])
  Assert-That ($text -cne $base) "$name changed the text"
  Assert-That ((Get-TextHash $text) -ceq $baseHash) "$name must keep the warm key"
}
$quote = [string][char]34
$different = [ordered]@{
  'importer setting' = @('import_etc2_astc=true', 'import_etc2_astc=false')
  'importer defaults' = @('[rendering]', ('[importer_defaults]' + $nl + $nl + 'texture={}' + $nl + $nl + '[rendering]'))
  'main scene' = @('main.tscn', 'other.tscn')
  'features' = @('Forward Plus', 'Mobile')
  'unknown setting' = @('config/icon=', ('config/something_new="x"' + $nl + 'config/icon='))
  'unknown debug setting' = @('[input]', ('settings/stdout/print_fps=true' + $nl + $nl + '[input]'))
  'input map' = @('0.5,', '0.6,')
  'feature override of an ignored key' = @('config/icon=', ('config/name.windows="x"' + $nl + 'config/icon='))
  'other spelling of an ignored key' = @('config/icon=', 'Config/icon=')
  'ignored key in another section' = @('textures/', ('config/icon="res://icon.png"' + $nl + 'textures/'))
  'ignored key before any section' = @('config_version=5', ('config_version=5' + $nl + 'config/icon="res://icon.png"'))
  'icon that is not text' = @('config/icon="res://icon.png"', 'config/icon=load("res://icon.png")')
  'count that is not a number' = @('max_log_files=5', 'max_log_files="5"')
  'splash colour that is not a colour' = @('Color(0.1, 0.2, 0.3, 1)', 'Color(a)')
  'text after an ignored value' = @('config/icon="res://icon.png"', 'config/icon="res://icon.png" extra')
  'warning folder that is not one level' = @('warnings/unsafe_cast=1', 'warnings/directory/unsafe_cast=1')
  'warning no engine knows yet' = @('gdscript/warnings/unsafe_cast=1', ('gdscript/warnings/unsafe_cast=1' + $nl + 'gdscript/warnings/unknown_future_setting=1'))
  'warning level that is no level' = @('gdscript/warnings/unsafe_cast=1', 'gdscript/warnings/unsafe_cast=3')
  'warning switch that is no switch' = @('gdscript/warnings/unsafe_cast=1', 'gdscript/warnings/enable=1')
  'comment' = @('; Engine configuration file.', '; Engine configuration.')
  'section name' = @('[debug]', '[debug_x]')
  'Windows line ends' = @($nl, ([string][char]13 + $nl))
}
foreach ($name in $different.Keys) {
  $text = $base.Replace($different[$name][0], $different[$name][1])
  Assert-That ($text -cne $base) "$name changed the text"
  Assert-That ((Get-TextHash $text) -cne $baseHash) "$name must change the key"
}
# A line inside a longer value is part of that value, and nothing is ignored after a line this cannot read.
$pairs = [ordered]@{
  'inside a long string' = ('[application]' + $nl + 'config/description="first' + $nl + 'config/icon=\"ICON\"' + $nl + 'last"' + $nl)
  'inside a string that looks closed' = ('[application]' + $nl + 'config/description="first' + $nl + 'max_log_files=ICON' + $nl + 'last"' + $nl)
  'inside a dictionary' = ('[application]' + $nl + 'custom/data={' + $nl + 'config/icon="ICON"' + $nl + '}' + $nl)
  'after an unreadable line' = ('[application]' + $nl + 'this is not a setting' + $nl + 'config/icon="ICON"' + $nl)
  'of an unknown warning' = ('[debug]' + $nl + 'gdscript/warnings/unknown_future_setting=ICON' + $nl)
  'after an unbalanced bracket' = ('[application]' + $nl + 'custom/data=]' + $nl + 'config/icon="ICON"' + $nl)
}
foreach ($name in $pairs.Keys) {
  $one = Get-TextHash $pairs[$name].Replace('ICON', '1'); $two = Get-TextHash $pairs[$name].Replace('ICON', '2')
  Assert-That ($one -cne $two) "a changed line $name must change the key"
}
$plain = '[rendering]' + $nl + 'x/y=1' + $nl + 'caf' + [char]0xe9 + '=2'
[IO.File]::WriteAllBytes($probe, [Text.Encoding]::GetEncoding(28591).GetBytes($plain))
Assert-That ((Get-SharedProjectHash $probe) -ceq (Get-FileHash -LiteralPath $probe).Hash) 'a file with nothing to ignore keeps its raw hash'
Write-Output 'PASS canonical hash'

# ---- 2. Cold, publish, warm, publish again
$pc = Join-Path $Fixture 'pc4359'
$pool = Join-Path $pc 'slots/shared_godot'
$engine = Join-Path $Fixture 'godot4359_console.exe'
Write-Text $engine 'console bytes'
Write-Text (Join-Path $Fixture 'godot4359.exe') 'engine bytes'
function Get-Outputs($name) {
  # Two outputs, in the order the sidecar names them, because one stamp covers both.
  $stem = Get-SlotImportBasename "godot/$name"
  return @("$stem.s3tc.ctex", "$stem.etc2.ctex")
}
function Get-Options($name) {
  $paths = (Get-Outputs $name | ForEach-Object { $quote + 'res://.godot/imported/' + $_ + $quote }) -join ', '
  return ('[remap]' + $nl + 'importer="texture"' + $nl + '[deps]' + $nl + 'source_file="res://' + $name + $quote + $nl + "dest_files=[$paths]" + $nl)
}
function New-Checkout($pcRoot, $jobFolder, $attemptName, $config) {
  $attempt = Join-Path (Join-Path $pcRoot $jobFolder) $attemptName
  $repo = Join-Path $attempt 'new'
  $project = Join-Path $repo 'godot'
  Write-Text (Join-Path $project 'project.godot') $config
  Write-Text (Join-Path $repo '.gitignore') (('.godot/', 'made.png.import') -join $nl)
  foreach ($name in 'hit.png', 'made.png') { Write-Text (Join-Path $project $name) "pixels of $name" }
  Write-Text (Join-Path $project 'hit.png.import') (Get-Options 'hit.png')
  $null = Invoke-Git $repo @('init', '-q', '-b', 'main')
  $null = Invoke-Git $repo @('-c', 'core.autocrlf=false', 'add', '.')
  $null = Invoke-Git $repo @('-c', 'user.name=Fixture', '-c', 'user.email=fixture@example.invalid', 'commit', '-qm', $attemptName)
  $pin = Invoke-Git $repo @('rev-parse', 'HEAD')
  Write-Text (Join-Path $attempt 'status.txt') 'start'
  Write-Text (Join-Path $attempt 'checkouts.txt') "new $pin$nl"
  return @{ Attempt = $attempt; Repo = $repo; Project = $project; Pin = $pin }
}
function Invoke-FakeImport($project) {
  # What Godot leaves behind: outputs, a stamp over both, a generated sidecar, and sometimes another project.godot.
  $count = 0
  $folder = Join-Path $project '.godot/imported'
  foreach ($source in (Get-ChildItem -LiteralPath $project -Filter '*.png')) {
    $stem = Get-SlotImportBasename "godot/$($source.Name)"
    $stamp = Join-Path $folder "$stem.md5"
    $sourceMd5 = Get-Md5 ([IO.File]::ReadAllBytes($source.FullName))
    if ([IO.File]::Exists($stamp) -and [IO.File]::ReadAllText($stamp).Contains($sourceMd5)) { continue }
    $all = ''
    foreach ($name in (Get-Outputs $source.Name)) { Write-Text (Join-Path $folder $name) "$name from $sourceMd5"; $all += "$name from $sourceMd5" }
    Write-Text $stamp ('source_md5="' + $sourceMd5 + $quote + $nl + 'dest_md5="' + (Get-Md5 ([Text.Encoding]::UTF8.GetBytes($all))) + $quote + $nl + $nl)
    if (-not [IO.File]::Exists("$($source.FullName).import")) { Write-Text "$($source.FullName).import" (Get-Options $source.Name) }
    $count++
  }
  Write-Text (Join-Path $project '.godot/global_script_class_cache.cfg') 'list=[]'
  [IO.File]::AppendAllText((Join-Path $project 'project.godot'), ($nl + '[added_by_godot]' + $nl + 'x=1' + $nl))
  return $count
}
function Get-Donors { return @([IO.Directory]::GetDirectories($pool) | ForEach-Object { [IO.Path]::GetFileName($_) } | Sort-Object) }
function Set-BadBytes($file) {
  # A new file in the same name, so no other hard link to the old bytes changes.
  $bytes = [IO.File]::ReadAllBytes($file); $bytes[0] = $bytes[0] -bxor 255
  [IO.File]::Delete($file); [IO.File]::WriteAllBytes($file, $bytes)
}
function Assert-Lines($result, $status, $pattern, $label) {
  $text = $result.Lines -join $nl
  Assert-That ($result.Status -ceq $status -and $text -match $pattern) "$label : expected $status and /$pattern/, got $($result.Status): $text"
}
$config = 'config_version=5' + $nl + '[application]' + $nl + 'config/icon="res://a.png"' + $nl + '[rendering]' + $nl + 'x/y=1' + $nl
$keptConfig = $config.Replace('config/icon="res://a.png"' + $nl, '')
$key = Get-SharedGodotHash ((Get-FileHash $engine).Hash + (Get-FileHash (Join-Path $Fixture 'godot4359.exe')).Hash +
  (Get-SharedGodotHash $keptConfig).ToUpperInvariant() + $variant)

# Issue 4983: both a normal output and one past MAX_PATH under the old name must publish and seed.
$deepPc = Join-Path $Fixture 'deep'
$deepPool = Join-Path $deepPc 'slots/shared_godot'
$deepJob = New-Checkout $deepPc 'playtest_export' 'out_20261223_010000_1' $config
$legacy = "import-$($deepJob.Pin)-$key"
$baseLength = "$deepPool/$legacy/imported/$((Get-Outputs 'a.png')[0])".Length
$longAsset = ('a' * [Math]::Max(1, 276 - $baseLength)) + '.png'
Write-Text (Join-Path $deepJob.Project $longAsset) 'deep pixels'
$null = Invoke-SharedExportImportSeed $deepPc $deepJob.Project $engine
$null = Invoke-FakeImport $deepJob.Project
Assert-Lines (Publish-SharedExportDonor $deepPc $deepJob.Project $engine) 'published' 'with 3 assets\z' 'deep publication'
$deepDir = [IO.Directory]::GetDirectories($deepPool, 'import-*')[0]
$file = (Get-Outputs $longAsset)[0]
Assert-That ("$deepPool/$legacy/imported/$file".Length -ge 275 -and "$deepDir/imported/$file".Length -lt 240) 'MAX_PATH margin'
Assert-That ((Get-SharedDonorProblem $deepDir) -ceq '') 'deep donor verifies'
$deepReader = New-Checkout $deepPc 'playtest_export' 'out_20261223_010001_2' $config
Write-Text (Join-Path $deepReader.Project $longAsset) 'deep pixels'
Write-Text (Join-Path $deepReader.Project "$longAsset.import") (Get-Options $longAsset)
Assert-Lines (Invoke-SharedExportImportSeed $deepPc $deepReader.Project $engine) 'seeded' 'warm reuse .* 3 assets' 'deep and short outputs'
# A legacy donor can hash successfully even when its output ACLs cannot be read. The next save must fix that pin.
[IO.Directory]::Move($deepDir, (Join-Path $deepPool $legacy))
Assert-Lines (Publish-SharedExportDonor $deepPc $deepJob.Project $engine) 'published' 'with 3 assets\z' 'refresh a deep legacy donor'
Assert-That ([IO.Directory]::Exists($deepDir) -and [IO.Directory]::Exists((Join-Path $deepPool $legacy))) 'legacy cleanup belongs to the janitor'
foreach ($empty in '', 'null') {
  [IO.File]::WriteAllText((Join-Path $deepPool "$legacy/ready.json"), $empty)
  Assert-That ((Get-SharedDonorProblem (Join-Path $deepPool $legacy)) -ceq 'unusable manifest: invalid donor identity') 'empty legacy identity'
}

$night = New-Checkout $pc 'opus1663night' 'out_20261223_020000_1' $config
Assert-SharedImportScratch $night.Project (Join-Path $Fixture 'temp') $pc
Assert-Lines (Invoke-SharedExportImportSeed $pc $night.Project $engine) 'fallback' 'shared pool missing' 'cold start'
Assert-That (-not [IO.Directory]::Exists($pool)) 'reading never creates the pool'
Assert-That ((Invoke-FakeImport $night.Project) -eq 2) 'two cold imports'
Assert-Lines (Publish-SharedExportDonor $pc $night.Project $engine) 'published' 'with 2 assets\z' 'first publication'
$prefix = $key.Substring(0,16)
$first = "import-$($night.Pin)-$prefix"
Assert-That ((Get-Donors) -join ',' -ceq $first) "one donor, keyed by project.godot as it was before the import: $(Get-Donors)"
Assert-That ((Get-SharedDonorProblem (Join-Path $pool $first)) -ceq '') 'the donor verifies'
$firstTree = Get-TreeText (Join-Path $pool $first)
[IO.Directory]::SetLastWriteTimeUtc((Join-Path $pool $first), [DateTime]::UtcNow.AddDays(-3))
Assert-Lines (Publish-SharedExportDonor $pc $night.Project $engine) 'kept' 'already in the pool and verified' 'second publication'
Assert-That ([IO.Directory]::GetLastWriteTimeUtc((Join-Path $pool $first)) -gt [DateTime]::UtcNow.AddHours(-1)) 'a donor still in use counts as new'
Assert-That ($firstTree -ceq (Get-TreeText (Join-Path $pool $first))) 'and is otherwise untouched'

$next = New-Checkout $pc 'playtest_export' 'out_20261223_120000_2' $config.Replace('a.png', 'b.png')
Assert-That ($next.Pin -cne $night.Pin) 'another commit'
Assert-Lines (Invoke-SharedExportImportSeed $pc $next.Project $engine) 'seeded' 'warm reuse .* 2 assets' 'warm start through an icon change'
Assert-That ([IO.File]::ReadAllText((Join-Path $next.Project 'made.png.import')) -ceq (Get-Options 'made.png')) 'the generated options came with it'
Assert-That ((Invoke-FakeImport $next.Project) -eq 0) 'nothing is imported again'
$borrowed = Get-TreeText (Join-Path $next.Project '.godot/imported') -Times
Assert-Lines (Publish-SharedExportDonor $pc $next.Project $engine) 'published' 'with 2 assets\z' 'publication of borrowed outputs'
$second = "import-$($next.Pin)-$prefix"
Assert-That ((Get-Donors) -join ',' -ceq ((@($first, $second) | Sort-Object) -join ',')) 'both pins, no stage left'
Assert-That ($borrowed -ceq (Get-TreeText (Join-Path $next.Project '.godot/imported') -Times)) 'the checkout keeps its borrowed outputs and stamps'
Assert-That ($firstTree -ceq (Get-TreeText (Join-Path $pool $first))) 'the lender is unchanged'
Assert-That (Test-SharedImportCheckoutWarm $next.Project) 'the checkout still verifies as warm'
if ($windowsHost) {
  try { ([IO.File]::Open((Join-Path $pool "$first/imported/$((Get-Outputs 'hit.png')[0])"), 'Open', 'Write', 'ReadWrite')).Dispose(); throw 'a published output accepts writes' }
  catch [UnauthorizedAccessException] { }
}
Write-Output 'PASS publish cycle'

# ---- 3. A damaged donor is replaced, a damaged output is never published
$output = (Get-Outputs 'hit.png')[1]
Set-BadBytes (Join-Path $pool "$second/imported/$output")
Assert-That ((Get-SharedDonorProblem (Join-Path $pool $second)) -match 'digest mismatch') 'the full check sees one changed byte'
Assert-Lines (Publish-SharedExportDonor $pc $next.Project $engine) 'published' 'with 2 assets, replacing an unusable donor \(output digest mismatch' 'replacement'
Assert-That ((Get-SharedDonorProblem (Join-Path $pool $second)) -ceq '') 'the new donor verifies'
$retired = @(Get-Donors | Where-Object { $_ -like 'stage-*' })
Assert-That ($retired.Count -eq 1 -and $retired[0] -cmatch "\Astage-$($next.Pin)-[0-9a-f]{32}\z") 'the refused donor waits under a stage name for the janitor'
[IO.Directory]::Delete((Join-Path $pool $retired[0]), $true)
Assert-That ($firstTree -ceq (Get-TreeText (Join-Path $pool $first))) 'no other donor changed'
# A donor whose manifest names no real source digest is not a donor, whatever its outputs look like.
$manifestFile = Join-Path $pool "$second/ready.json"
$goodManifest = [IO.File]::ReadAllText($manifestFile)
$digest = (Get-FileHash -LiteralPath (Join-Path $next.Project 'hit.png')).Hash
Assert-That ($goodManifest.Contains($digest)) 'the manifest names the source digest'
function Set-Manifest($text) { [IO.File]::Delete($manifestFile); [IO.File]::WriteAllText($manifestFile, $text) }
# Mutating any one of the 64 digits must fail, even when the directory hint still matches.
foreach ($i in 0..63) {
  $digit = if ($key[$i] -eq '0') { '1' } else { '0' }
  $wrong = $key.Remove($i,1).Insert($i,$digit)
  Set-Manifest $goodManifest.Replace($key, $wrong)
  $why = try { $null = Read-SharedDonorManifest (Join-Path $pool $second) $key; 'accepted' } catch { $_.Exception.Message }
  $expected = if ($i -lt 16) { 'invalid donor identity' } else { 'incompatible donor key' }
  Assert-That ($why -ceq $expected) "changed digit $i : $why"
}
Set-Manifest $goodManifest.Replace($next.Pin, ('0' * 40))
Assert-That ((Get-SharedDonorProblem (Join-Path $pool $second)) -match 'identity') 'full pin must match'
$collision = $goodManifest.Replace($key, ($prefix + ('0' * 48)))
Set-Manifest $collision
Assert-Lines (Publish-SharedExportDonor $pc $next.Project $engine) 'failed' 'prefix collision' 'same prefix, different full key'
Assert-That ([IO.File]::ReadAllText($manifestFile) -ceq $collision) 'a colliding donor cannot be replaced'
foreach ($source in "$digest/$digest", $digest.ToLowerInvariant()) {
  Set-Manifest $goodManifest.Replace($digest, $source)
  Assert-That ((Get-SharedDonorProblem (Join-Path $pool $second)) -ceq '') "$source is a source digest"
}
foreach ($source in 'bad', '', $digest.Substring(1), "$digest/", "/$digest", "$digest/bad", "$digest $digest", "$digest//$digest") {
  Set-Manifest $goodManifest.Replace($digest, $source)
  Assert-That ((Get-SharedDonorProblem (Join-Path $pool $second)) -match 'missing or invalid source hash') "'$source' is no source digest"
  Assert-That ((Get-SharedDonorProblem (Join-Path $pool $second) -StructureOnly) -match 'missing or invalid source hash') "'$source' fails the quick check too"
}
Assert-Lines (Publish-SharedExportDonor $pc $next.Project $engine) 'published' 'replacing an unusable donor \(unusable manifest: missing or invalid source hash' 'an invalid source digest'
[IO.Directory]::Delete((Join-Path $pool @(Get-Donors | Where-Object { $_ -like 'stage-*' })[0]), $true)

# A donor file that another program holds is not a broken one. Nothing may be replaced or marked bad because of it.
function Invoke-WhileHeld($file, [scriptblock]$action) {
  $hold = [IO.File]::Open($file, 'Open', 'Read', 'None')
  # Windows lets everyone read a file whose holder may not write to it, and nobody may write to a published output.
  if ($windowsHost) { $hold.Lock(0, 1) }
  try { return (& $action) } finally { $hold.Dispose() }
}
function Get-HeldAnswer([switch]$StructureOnly) {
  try { return "answer: $(Get-SharedDonorProblem (Join-Path $pool $second) -StructureOnly:$StructureOnly)" } catch { return "threw: $($_.Exception.Message)" }
}
$heldOutput = Join-Path $pool "$second/imported/$output"
Assert-That ((Invoke-WhileHeld $manifestFile { Get-HeldAnswer }) -like 'threw: *') 'a held manifest is no answer'
Assert-That ((Invoke-WhileHeld $manifestFile { Get-HeldAnswer -StructureOnly }) -like 'threw: *') 'nor for the quick check'
Assert-That ((Invoke-WhileHeld $heldOutput { Get-HeldAnswer }) -like 'threw: *') 'a held output is no answer'
Assert-That ((Invoke-WhileHeld $heldOutput { Get-HeldAnswer -StructureOnly }) -ceq 'answer: ') 'the quick check never opens outputs'
Assert-That ((Get-SharedDonorProblem (Join-Path $pool 'import-none')) -match 'unusable manifest: ') 'a donor that is not there is no usable one'
$poolText = Get-TreeText $pool
$heldSave = Invoke-WhileHeld $manifestFile { Publish-SharedExportDonor $pc $next.Project $engine }
Assert-Lines $heldSave 'failed' 'not published \(.+\); the export is not affected' 'a save beside a held donor'
Assert-That ($poolText -ceq (Get-TreeText $pool)) 'the held donor is not replaced and nothing is left behind'
function Get-SeedState($project, $hold) {
  $state = Open-SharedImport $pc $project $engine $variant -ReadOnlySeed
  try { $null = Invoke-WhileHeld $hold { Import-SharedGodotSeed $state -ReadOnlySeed }; return $state } finally { $state.Lock.Dispose() }
}
$reader = New-Checkout $pc 'playtest_export' 'out_20261223_125000_3' $config
$seen = Get-SeedState $reader.Project $manifestFile
Assert-That ($seen.Assets -eq 2 -and $seen.Skips.notReady -eq 1 -and $seen.Skips.invalidDonor -eq 0 -and $seen.BadDonors.Count -eq 0) 'the other donor seeds both assets, and the held one is not called bad'
# Both donors share this output on disk, so neither can lend it.
$seen = Get-SeedState $reader.Project $heldOutput
Assert-That ($seen.Assets -eq 1 -and $seen.Skips.notReady -eq 2 -and $seen.Skips.invalidDonor -eq 0 -and $seen.BadDonors.Count -eq 0) 'only the held output is left to the import'
Clear-SharedImportLinks $reader.Project

$bad = New-Checkout $pc 'opus3055exe' 'out_20261223_130000_3' $config
$null = Invoke-SharedExportImportSeed $pc $bad.Project $engine
$null = Invoke-FakeImport $bad.Project
Set-BadBytes (Join-Path $bad.Project ".godot/imported/$output")
$realReadOnly = (Get-Command Set-PayloadReadOnly).ScriptBlock
$script:marked = @()
function Set-PayloadReadOnly($file) { $script:marked += [IO.Path]::GetFileName($file); & $realReadOnly $file }
Assert-Lines (Publish-SharedExportDonor $pc $bad.Project $engine) 'published' 'with 1 assets, 1 left out because their stamps no longer match' 'one bad output'
Assert-That ((($script:marked | Sort-Object) -join ',') -ceq (((Get-Outputs 'made.png') | Sort-Object) -join ',')) "only proven outputs become read-only: $($script:marked)"
Set-Item function:Set-PayloadReadOnly $realReadOnly
if ($windowsHost) { ([IO.File]::Open((Join-Path $bad.Project ".godot/imported/$output"), 'Open', 'Write', 'ReadWrite')).Dispose() }
$rows = Read-SharedDonorManifest (Join-Path $pool "import-$($bad.Pin)-$prefix")
Assert-That ($rows.Count -eq 1 -and $rows[0].Res -ceq 'made.png') 'only the proven asset is offered to others'
Assert-That (-not [IO.File]::Exists((Join-Path $pool "import-$($bad.Pin)-$prefix/imported/$output"))) 'the bad bytes never reach the pool'

# What a save does when an output changes after its proof. Each checkout here has a setting of its own, so no donor fits:
# its import is cold and its outputs are its own, writable as Godot left them.
function Get-AccessText($file) { if ($windowsHost) { return (Get-Acl -LiteralPath $file).Sddl }; return (Get-SharedAccess $file) }
function New-ColdCheckout($attemptName, $setting) {
  $made = New-Checkout $pc 'opus3055exe' $attemptName $config.Replace('x/y=1', "x/y=$setting")
  $null = Invoke-SharedExportImportSeed $pc $made.Project $engine
  Assert-That ((Invoke-FakeImport $made.Project) -eq 2) "a cold import with setting $setting"
  $made.Output = Join-Path $made.Project ".godot/imported/$output"
  $made.Access = Get-AccessText $made.Output
  $made.Time = [IO.File]::GetLastWriteTimeUtc($made.Output)
  return $made
}
function Get-DonorOf($made) { return @([IO.Directory]::GetDirectories($pool, "import-$($made.Pin)-*"))[0] }
function Get-SavePath($made) {
  $identity = ConvertFrom-Json ([IO.File]::ReadAllText((Join-Path $made.Project '.godot/shared_import_identity.json')))
  return Join-Path $pool "import-$($made.Pin)-$($identity.compat.Substring(0,16))"
}
function Set-FlippedByte($file) {
  # Another first byte with the same size and write time, so only the content can tell.
  $time = [IO.File]::GetLastWriteTimeUtc($file)
  $stream = [IO.File]::Open($file, 'Open', 'ReadWrite', 'ReadWrite')
  try { $byte = $stream.ReadByte(); $stream.Position = 0; $stream.WriteByte($byte -bxor 255) } finally { $stream.Dispose() }
  [IO.File]::SetLastWriteTimeUtc($file, $time)
}
$realProof = (Get-Command Get-SharedStampedOutputs).ScriptBlock
$realHold = (Get-Command Open-SharedOutputHold).ScriptBlock
$script:afterProof = { }
function Get-SharedStampedOutputs($folder, $stem, $optionText, $stampText) {
  $proof = & $realProof $folder $stem $optionText $stampText
  if ($output.StartsWith("$stem.")) { $null = & $script:afterProof (Join-Path $folder $output) }
  return $proof
}
if ($windowsHost) {
  # A program that has the output open for writing already: nothing is saved.
  $kept = New-ColdCheckout 'out_20261223_133000_4' 2
  $poolText = Get-TreeText $pool
  $writer = [IO.File]::Open($kept.Output, 'Open', 'Write', 'ReadWrite')
  try { $result = Publish-SharedExportDonor $pc $kept.Project $engine } finally { $writer.Dispose() }
  Assert-Lines $result 'failed' 'not published \(.+\); the export is not affected' 'an output that is being written'
  Assert-That ($poolText -ceq (Get-TreeText $pool) -and (Get-AccessText $kept.Output) -ceq $kept.Access) 'neither the pool nor that output changed'
  # One that comes later is refused, from the proof until the output is read-only.
  $script:refused = 0
  $tamper = {
    param($file)
    foreach ($try in { Set-FlippedByte $file }, { [IO.File]::Delete($file) }, { [IO.File]::Move($file, "$file.moved") }) { try { & $try } catch { $script:refused++ } }
  }
  $script:afterProof = $tamper
  function Set-PayloadReadOnly($file) { if ([IO.Path]::GetFileName($file) -ceq $output) { & $tamper $file }; & $realReadOnly $file }
  Assert-Lines (Publish-SharedExportDonor $pc $kept.Project $engine) 'published' 'with 2 assets\z' 'a late writer is kept out'
  Set-Item function:Set-PayloadReadOnly $realReadOnly
  Assert-That ($script:refused -eq 6) "writing, deleting and renaming are refused after the proof and before the marking: $script:refused of 6"
  Assert-That ((Get-SharedDonorProblem (Get-DonorOf $kept)) -ceq '') 'and the donor verifies'
}
# The same without that hold, which Linux does not enforce: the staged bytes are compared with the proof.
function Open-SharedOutputHold($file) { return [IO.MemoryStream]::new() }
foreach ($case in @(
    @('out_20261223_133000_5', 3, { param($file) [IO.File]::AppendAllText($file, 'late') }, 'a late write'),
    @('out_20261223_133000_6', 4, { param($file) Set-FlippedByte $file }, 'a flipped byte with the old size and write time'))) {
  $late = New-ColdCheckout $case[0] $case[1]
  $length = [IO.FileInfo]::new($late.Output).Length
  $script:afterProof = $case[2]
  Assert-Lines (Publish-SharedExportDonor $pc $late.Project $engine) 'published' 'with 1 assets, 1 left out because their stamps no longer match' $case[3]
  $lateFile = [IO.FileInfo]::new($late.Output)
  if ($case[1] -eq 4) { Assert-That ($lateFile.Length -eq $length -and $lateFile.LastWriteTimeUtc -eq $late.Time) 'size and time say nothing changed' }
  $donor = Get-DonorOf $late
  $rows = Read-SharedDonorManifest $donor
  Assert-That ($rows.Count -eq 1 -and $rows[0].Res -ceq 'made.png' -and (Get-SharedDonorProblem $donor) -ceq '') "$($case[3]) : the donor offers the other asset and verifies"
  $inDonor = @([IO.Directory]::GetFiles((Join-Path $donor 'imported')) | ForEach-Object { [IO.Path]::GetFileName($_) } | Sort-Object) -join ','
  Assert-That ($inDonor -ceq ((Get-Outputs 'made.png' | Sort-Object) -join ',')) "$($case[3]) : no rejected output stays in the donor: $inDonor"
  foreach ($name in (Get-Outputs 'hit.png')) {
    $file = Join-Path $late.Project ".godot/imported/$name"
    Assert-That ((Get-AccessText $file) -ceq $late.Access) "$($case[3]) : $name keeps its permissions"
    ([IO.File]::Open($file, 'Open', 'Write', 'ReadWrite')).Dispose()
  }
  Assert-That (-not [IO.File]::ReadAllText((Join-Path $late.Project '.godot/shared_import_links.txt')).Contains('hit.png-')) "$($case[3]) : a rejected output is not listed as shared"
}
Set-Item function:Open-SharedOutputHold $realHold
# Options and stamp that change after the proof: the donor says what was proven.
$late = New-ColdCheckout 'out_20261223_133000_7' 5
$lateOptions = Join-Path $late.Project 'hit.png.import'
$lateStamp = Join-Path $late.Project ".godot/imported/$(Get-SlotImportBasename 'godot/hit.png').md5"
$proven = (Get-FileHash -LiteralPath $lateOptions).Hash + (Get-FileHash -LiteralPath $lateStamp).Hash
$script:afterProof = { foreach ($file in $lateOptions, $lateStamp) { [IO.File]::AppendAllText($file, 'late=1' + $nl) } }
Assert-Lines (Publish-SharedExportDonor $pc $late.Project $engine) 'published' 'with 2 assets\z' 'options that change late'
Set-Item function:Get-SharedStampedOutputs $realProof
$row = @((Read-SharedDonorManifest (Get-DonorOf $late)) | Where-Object { $_.Res -ceq 'hit.png' })[0]
Assert-That (($row.Entry.options + $row.Entry.stamp_sha256) -ieq $proven -and (Get-SharedBytesHash $row.SidecarBytes) -ieq $row.Entry.options) 'the donor names the options and stamp its outputs were proven with'

# The look bench saves its own import the same way, without a stamp proof.
$bench = New-ColdCheckout 'out_20261223_133000_8' 6
$state = Open-SharedImport $pc $bench.Project $engine $variant
try { Save-SharedGodotSeed $state } finally { $state.Lock.Dispose() }
Assert-That ($state.Published -eq 2 -and (Get-SharedDonorProblem $state.Snapshot) -ceq '') 'a look bench import is saved and verifies'
Assert-That (@([IO.File]::ReadAllLines($state.Links)).Count -eq 4) 'its four outputs are listed as shared'
if ($windowsHost) { Assert-That ((Get-AccessText $bench.Output) -cne $bench.Access) 'and read-only' }

# A save that fails after its first asset leaves the checkout and the pool as they were. In $cold every output is the
# checkout's own. In $mixed the second asset is borrowed: it was read-only and listed as shared before, and has to stay so.
$cold = New-ColdCheckout 'out_20261223_133000_9' 7
$mixed = New-Checkout $pc 'opus3055exe' 'out_20261223_134000_1' $config.Replace('x/y=1', 'x/y=3')
Assert-Lines (Invoke-SharedExportImportSeed $pc $mixed.Project $engine) 'seeded' 'warm reuse .* 1 assets' 'one borrowed asset'
Assert-That ((Invoke-FakeImport $mixed.Project) -eq 1) 'and one imported here'
function Get-SaveState($made) {
  $access = foreach ($name in (Get-Outputs 'hit.png') + (Get-Outputs 'made.png')) { Get-AccessText (Join-Path $made.Project ".godot/imported/$name") }
  return ((@(Get-TreeText $made.Project) + $access + @(Get-TreeText $pool)) -join $nl)
}
function Assert-Undone($made, $pattern, $label, [scriptblock]$during) {
  $was = Get-SaveState $made
  Assert-Lines (& $during) 'failed' $pattern $label
  Assert-That ($was -ceq (Get-SaveState $made)) "$label : permissions, receipt, files and pool are as they were"
}
if ($windowsHost) {
  $lastOutput = Join-Path $cold.Project ".godot/imported/$((Get-Outputs 'made.png')[1])"
  Assert-Undone $cold 'not published' 'a writer on the second asset' {
    $writer = [IO.File]::Open($lastOutput, 'Open', 'Write', 'ReadWrite')
    try { Publish-SharedExportDonor $pc $cold.Project $engine } finally { $writer.Dispose() }
  }
}
function Set-PayloadReadOnly($file) { $script:calls++; & $realReadOnly $file; if ($script:calls -eq $failAt) { throw 'fixture disk error' } }
foreach ($made in $cold, $mixed) {
  foreach ($failAt in 1, 2, 4) {
    $script:calls = 0
    Assert-Undone $made 'fixture disk error' "permission change $failAt fails" { Publish-SharedExportDonor $pc $made.Project $engine }
  }
  $failAt = 0
  # Everything is ready, and the donor cannot take its name.
  $taken = Get-SavePath $made
  Write-Text $taken 'in the way'
  Assert-Undone $made 'not published' 'a donor that cannot be renamed' { Publish-SharedExportDonor $pc $made.Project $engine }
  [IO.File]::Delete($taken)
}
# Another program that wants to read the receipt, from the first permission change until the save is over. Its open file used
# to keep the receipt from being taken back, and the next clear then deleted what it still named: this checkout's own outputs.
$coldLinks = Join-Path $cold.Project '.godot/shared_import_links.txt'
$taken = Get-SavePath $cold
$script:reader = $null; $script:turnedAway = 0
function Set-PayloadReadOnly($file) {
  if (-not $script:reader) { try { $script:reader = [IO.File]::OpenRead($coldLinks) } catch { $script:turnedAway++ } }
  & $realReadOnly $file
}
Assert-Undone $cold 'not published' 'a reader of the receipt and a donor that cannot be renamed, and then a clear' {
  Write-Text $taken 'in the way'
  try { Publish-SharedExportDonor $pc $cold.Project $engine } finally { if ($script:reader) { $script:reader.Dispose() }; [IO.File]::Delete($taken) }
  Clear-SharedImportLinks $cold.Project
}
Assert-That ($script:turnedAway -eq 4 -and -not [IO.File]::Exists($coldLinks)) "the receipt is closed to others for the whole change: $($script:turnedAway) of 4"
foreach ($name in 'hit.png', 'made.png') { foreach ($file in (Get-Outputs $name) + "$(Get-SlotImportBasename "godot/$name").md5") {
  Assert-That ([IO.File]::Exists((Join-Path $cold.Project ".godot/imported/$file"))) "$file outlives the failed save and the clear"
} }
# One that has it open already: neither a save nor a clear changes anything.
$realOpen = (Get-Command Open-SharedLinkReceipt).ScriptBlock
function Open-SharedLinkReceipt($file) { & $realOpen $file 0 }
$was = Get-SaveState $mixed
$script:reader = [IO.File]::OpenRead((Join-Path $mixed.Project '.godot/shared_import_links.txt'))
try {
  Assert-Lines (Publish-SharedExportDonor $pc $mixed.Project $engine) 'failed' 'not published' 'a receipt that is being read'
  $why = ''
  try { Clear-SharedImportLinks $mixed.Project } catch { $why = $_.Exception.Message }
} finally { $script:reader.Dispose() }
Assert-That ([bool]$why -and $was -ceq (Get-SaveState $mixed)) "a clear stops before its first delete: $why"
Set-Item function:Open-SharedLinkReceipt $realOpen
function Set-PayloadReadOnly($file) { $script:calls++; & $realReadOnly $file; if ($script:calls -eq $failAt) { throw 'fixture disk error' } }

# When one output's permissions cannot be put back either, the others still are, and the receipt is the old one all the same:
# the next clear deletes what it names, with its stamp, and every output here is this checkout's own.
$hitFiles = @((Get-Outputs 'hit.png') + "$(Get-SlotImportBasename 'godot/hit.png').md5" | Sort-Object) -join ','
function Assert-HitOnly($made, $label) {
  $left = @([IO.Directory]::GetFiles((Join-Path $made.Project '.godot/imported')) | ForEach-Object { [IO.Path]::GetFileName($_) } | Sort-Object) -join ','
  Assert-That ($left -ceq $hitFiles) "$label : $left"
}
$realRestore = (Get-Command Restore-SharedAccess).ScriptBlock
$heldBack = (Get-Outputs 'hit.png')[0]
function Restore-SharedAccess($file, $access) {
  if ([IO.Path]::GetFileName($file) -cne $heldBack) { & $realRestore $file $access } elseif ($refuse) { throw 'fixture access error' }
}
$half = New-Checkout $pc 'opus3055exe' 'out_20261223_134000_2' $config.Replace('x/y=1', 'x/y=3')
Assert-Lines (Invoke-SharedExportImportSeed $pc $half.Project $engine) 'seeded' 'warm reuse .* 1 assets' 'another borrowed asset'
Assert-That ((Invoke-FakeImport $half.Project) -eq 1) 'and another imported here'
$halfLinks = Join-Path $half.Project '.godot/shared_import_links.txt'
$halfOwn = Join-Path $half.Project ".godot/imported/$output"
$halfAccess = Get-AccessText $halfOwn
$borrowedText = [IO.File]::ReadAllText($halfLinks)
Assert-That (@($borrowedText -split $nl | Where-Object { $_ }).Count -eq 2) 'the receipt names the two borrowed outputs'
foreach ($refuse in $true, $false) {
  $why = if ($refuse) { 'fixture access error' } else { 'its permissions are still different' }
  & $realRestore (Join-Path $half.Project ".godot/imported/$heldBack") $halfAccess
  $failAt = 3; $script:calls = 0
  $said = @(Publish-SharedExportDonor $pc $half.Project $engine 3>&1)
  $warned = @($said | Where-Object { $_ -is [Management.Automation.WarningRecord] }) -join $nl
  $result = @($said | Where-Object { $_ -is [hashtable] })[0]
  Assert-Lines $result 'failed' 'fixture disk error' 'the first error is the one reported'
  Assert-That ($warned -match "could not put back the permissions of $([regex]::Escape($heldBack)): $why") "a warning names the output: $warned"
  Assert-That ((Get-AccessText $halfOwn) -ceq $halfAccess) 'the output after it has its own permissions again'
  Assert-That ([IO.File]::ReadAllText($halfLinks) -ceq $borrowedText) "the receipt is as it was: $([IO.File]::ReadAllText($halfLinks))"
  Assert-That ($result.Lines[-1] -ceq "shared Godot donor: left read-only in this checkout, permissions need repair: $heldBack") "the result names the output too: $($result.Lines)"
}
Set-Item function:Restore-SharedAccess $realRestore
Set-Item function:Set-PayloadReadOnly $realReadOnly
Clear-SharedImportLinks $half.Project
Assert-HitOnly $half 'a clear keeps both outputs and their stamp'
if ($windowsHost) {
  # An output whose owner may not change its permissions. Marking it is refused, and so is putting back what never changed.
  $denied = New-Checkout $pc 'opus3055exe' 'out_20261223_134000_3' $config.Replace('x/y=1', 'x/y=3')
  Assert-Lines (Invoke-SharedExportImportSeed $pc $denied.Project $engine) 'seeded' 'warm reuse .* 1 assets' 'a third borrowed asset'
  Assert-That ((Invoke-FakeImport $denied.Project) -eq 1) 'and a third imported here'
  $deniedFile = Join-Path $denied.Project ".godot/imported/$output"
  $acl = Get-Acl -LiteralPath $deniedFile
  $acl.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new([Security.Principal.SecurityIdentifier]::new('S-1-3-4'), 'ChangePermissions', 'Deny'))
  Set-Acl -LiteralPath $deniedFile -AclObject $acl
  $deniedLinks = Join-Path $denied.Project '.godot/shared_import_links.txt'
  Assert-Undone $denied 'not published' 'an output whose permissions may not be changed' { Publish-SharedExportDonor $pc $denied.Project $engine }
  Assert-That (@([IO.File]::ReadAllLines($deniedLinks)).Count -eq 2) 'the receipt names the two borrowed outputs only'
  Clear-SharedImportLinks $denied.Project
  Assert-HitOnly $denied "a clear keeps this checkout's own outputs and stamp"
  # The same refusal, but from the moment both outputs are marked. Now neither can be put back.
  $sealed = New-Checkout $pc 'opus3055exe' 'out_20261223_134000_9' $config.Replace('x/y=1', 'x/y=3')
  Assert-Lines (Invoke-SharedExportImportSeed $pc $sealed.Project $engine) 'seeded' 'warm reuse .* 1 assets' 'a fourth borrowed asset'
  Assert-That ((Invoke-FakeImport $sealed.Project) -eq 1) 'and a fourth imported here'
  $sealedLinks = Join-Path $sealed.Project '.godot/shared_import_links.txt'
  $sealedText = [IO.File]::ReadAllText($sealedLinks)
  $script:sealedCount = 0
  function Set-PayloadReadOnly($file) {
    & $realReadOnly $file
    if (-not [IO.Path]::GetFileName($file).StartsWith('hit.png-')) { return }
    $acl = Get-Acl -LiteralPath $file
    $acl.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new([Security.Principal.SecurityIdentifier]::new('S-1-3-4'), 'ChangePermissions', 'Deny'))
    Set-Acl -LiteralPath $file -AclObject $acl
    $script:sealedCount++
  }
  $taken = Get-SavePath $sealed
  Write-Text $taken 'in the way'
  $result = Publish-SharedExportDonor $pc $sealed.Project $engine 3>$null
  [IO.File]::Delete($taken)
  Set-Item function:Set-PayloadReadOnly $realReadOnly
  Assert-That ($script:sealedCount -eq 2 -and $result.Status -ceq 'failed' -and $result.Lines[-1].EndsWith("permissions need repair: $((Get-Outputs 'hit.png') -join ', ')")) "both are reported: $($result.Lines)"
  Assert-That ([IO.File]::ReadAllText($sealedLinks) -ceq $sealedText) 'and the receipt still names the two borrowed outputs only'
  Clear-SharedImportLinks $sealed.Project
  Assert-HitOnly $sealed 'a clear keeps outputs whose permissions could not be put back, and their stamp'
}
# A receipt that is also somebody's file under another name. Nothing is written to it, emptied or deleted: not by a save, not
# by a clear and not by a seed.
$shared = New-Checkout $pc 'opus3055exe' 'out_20261223_134100_1' $config.Replace('x/y=1', 'x/y=3')
Assert-Lines (Invoke-SharedExportImportSeed $pc $shared.Project $engine) 'seeded' 'warm reuse .* 1 assets' 'a borrowed asset beside a linked receipt'
Assert-That ((Invoke-FakeImport $shared.Project) -eq 1) 'and one imported here beside it'
$sharedLinks = Join-Path $shared.Project '.godot/shared_import_links.txt'
$elsewhere = Join-Path $Fixture 'somebodys_receipt.txt'
$null = New-Item -ItemType HardLink -Path $elsewhere -Target $sharedLinks
$elsewhereText = [IO.File]::ReadAllText($elsewhere)
Assert-That ($elsewhereText.Length -gt 100) 'it has something to lose'
Assert-Undone $shared 'the link receipt is hard linked to another file' 'a save with a linked receipt' { Publish-SharedExportDonor $pc $shared.Project $engine }
$was = Get-SaveState $shared
$why = ''
try { Clear-SharedImportLinks $shared.Project } catch { $why = $_.Exception.Message }
Assert-That ($why -match 'hard linked to another file' -and $was -ceq (Get-SaveState $shared)) "a clear with a linked receipt stops before its first delete: $why"
[IO.File]::Delete((Join-Path $shared.Project '.godot/global_script_class_cache.cfg'))
$was = Get-SaveState $shared
Assert-Lines (Invoke-SharedExportImportSeed $pc $shared.Project $engine) 'fallback' 'the link receipt is hard linked to another file' 'a seed with a linked receipt'
Assert-That ($was -ceq (Get-SaveState $shared)) 'and that seed changes nothing'
Assert-That ([IO.File]::ReadAllText($elsewhere) -ceq $elsewhereText) 'the other file has every byte it had'
[IO.File]::Delete($elsewhere)
Clear-SharedImportLinks $shared.Project
Assert-HitOnly $shared 'with one name left a clear works'
# The same when the other name comes after the clear: the seed itself refuses, and links nothing.
$realOpen = (Get-Command Open-SharedLinkReceipt).ScriptBlock
$blank = New-Checkout $pc 'opus3055exe' 'out_20261223_134100_2' $config.Replace('x/y=1', 'x/y=3')
$blankLinks = Join-Path $blank.Project '.godot/shared_import_links.txt'
function Open-SharedLinkReceipt($file) {
  if (-not [IO.File]::Exists($elsewhere)) { [IO.File]::WriteAllText($elsewhere, $elsewhereText); $null = New-Item -ItemType HardLink -Path $file -Target $elsewhere }
  return (& $realOpen $file)
}
Assert-Lines (Invoke-SharedExportImportSeed $pc $blank.Project $engine) 'fallback' 'the link receipt is hard linked to another file' 'a receipt that is linked late'
Set-Item function:Open-SharedLinkReceipt $realOpen
Assert-That ([IO.File]::ReadAllText($elsewhere) -ceq $elsewhereText -and -not [IO.Directory]::GetFiles((Join-Path $blank.Project '.godot/imported')).Count) 'nothing is written to it and nothing is linked'
[IO.File]::Delete($blankLinks)
foreach ($made in $cold, $mixed) { Assert-Lines (Publish-SharedExportDonor $pc $made.Project $engine) 'published' 'with 2 assets\z' 'and the next save works' }

# An .import file that changes after the save listed it is judged on the bytes the donor would store.
$late = New-ColdCheckout 'out_20261223_134000_4' 8
$options = @{}
foreach ($name in 'hit.png.import', 'made.png.import') { $options[$name] = [IO.File]::ReadAllText((Join-Path $late.Project $name)) }
$realFind = (Get-Command Find-SharedImportSidecars).ScriptBlock
function Find-SharedImportSidecars($project) {
  foreach ($name in $options.Keys) { [IO.File]::WriteAllText((Join-Path $project $name), $options[$name]) }
  $found = @(& $realFind $project)
  Assert-That ($found.Count -eq 2) 'the save lists both assets'
  foreach ($name in $edited) { [IO.File]::WriteAllText((Join-Path $project $name), (& $edit $options[$name])) }
  return $found
}
$postImport = 'import_script/path="res://post.gd"' + $nl
$edited = @($options.Keys)
$before = Get-TreeText $pool
foreach ($case in @(
    @('an import script', { param($text) $text + $postImport }),
    @('another file of the project', { param($text) $text + 'material="res://skin.tres"' + $nl }),
    @('a failed import', { param($text) $text + 'valid=false' + $nl }),
    @('a failed import right behind a byte order mark', { param($text) [string][char]0xfeff + 'valid=false' + $nl + $text }))) {
  $edit = $case[1]
  Assert-Lines (Publish-SharedExportDonor $pc $late.Project $engine) 'skipped' '\(no asset passed verification\)\z' "late: $($case[0])"
  Assert-That ($before -ceq (Get-TreeText $pool)) "late: $($case[0]) : the pool is as it was"
}
$edited = @('made.png.import')
$edit = { param($text) $text + $postImport }
Assert-Lines (Publish-SharedExportDonor $pc $late.Project $engine) 'published' 'with 1 assets\z' 'only the asset with late options is left out'
Set-Item function:Find-SharedImportSidecars $realFind
$fresh = New-Checkout $pc 'opus3055exe' 'out_20261223_134000_5' $config.Replace('x/y=1', 'x/y=8')
Assert-Lines (Invoke-SharedExportImportSeed $pc $fresh.Project $engine) 'seeded' 'warm reuse .* 1 assets' 'a fresh checkout borrows the other one'
Assert-That (-not [IO.File]::Exists((Join-Path $fresh.Project 'made.png.import')) -and (Invoke-FakeImport $fresh.Project) -eq 1) 'and imports this one with options of its own'

# A file with the read-only attribute is never shared: each link to it would have the attribute too, and Windows deletes none.
function Set-ReadOnlyFlag($file, [bool]$on) { [IO.FileInfo]::new($file).IsReadOnly = $on }
function Test-ReadOnlyFlag($file) { return [IO.FileInfo]::new($file).IsReadOnly }
$flagged = New-ColdCheckout 'out_20261223_134000_6' 9
$flaggedStamp = Join-Path $flagged.Project ".godot/imported/$(Get-SlotImportBasename 'godot/made.png').md5"
foreach ($file in $flagged.Output, $flaggedStamp) { Set-ReadOnlyFlag $file $true }
Assert-That (Test-ReadOnlyFlag $flagged.Output) 'the output has the attribute'
$before = Get-TreeText $pool
Assert-Lines (Publish-SharedExportDonor $pc $flagged.Project $engine) 'skipped' '\(no asset passed verification\), 2 left out because a file has the read-only attribute\z' 'an output and a stamp with the attribute'
Assert-That ($before -ceq (Get-TreeText $pool)) 'nothing of them reaches the pool'
Set-ReadOnlyFlag $flaggedStamp $false
$taken = Get-SavePath $flagged
Write-Text $taken 'in the way'
Assert-Undone $flagged 'not published' 'a donor that cannot be renamed, beside an output with the attribute' { Publish-SharedExportDonor $pc $flagged.Project $engine }
[IO.File]::Delete($taken)
Assert-Lines (Publish-SharedExportDonor $pc $flagged.Project $engine) 'published' 'with 1 assets, 1 left out because a file has the read-only attribute\z' 'the other asset is shared'
Assert-That ((Test-ReadOnlyFlag $flagged.Output) -and (Get-AccessText $flagged.Output) -ceq $flagged.Access) 'the file keeps its attribute and its permissions'
Assert-That (-not [IO.File]::ReadAllText((Join-Path $flagged.Project '.godot/shared_import_links.txt')).Contains($output)) 'and is not listed as shared'
Assert-That ((Get-SharedDonorProblem (Get-DonorOf $flagged)) -ceq '') 'the donor verifies'
Set-ReadOnlyFlag $flagged.Output $false
# The same attribute on a file that is in a donor already.
$owner = New-ColdCheckout 'out_20261223_134000_7' 10
Assert-Lines (Publish-SharedExportDonor $pc $owner.Project $engine) 'published' 'with 2 assets\z' 'a donor to borrow from'
$lender = Get-DonorOf $owner
$lent = Join-Path $lender "imported/$output"
Set-ReadOnlyFlag $lent $true
foreach ($quick in $true, $false) {
  Assert-That ((Get-SharedDonorProblem $lender -StructureOnly:$quick) -match "output $([regex]::Escape($output)) has the read-only attribute") 'such a donor is not a usable one'
}
$borrower = New-Checkout $pc 'opus3055exe' 'out_20261223_134000_8' $config.Replace('x/y=1', 'x/y=10')
$lenderText = Get-TreeText $lender
$result = Invoke-SharedExportImportSeed $pc $borrower.Project $engine
Assert-Lines $result 'seeded' 'warm reuse .* 1 assets' 'its other asset is borrowed'
Assert-Lines $result 'seeded' 'invalidDonor=0.*readOnlyOutput=1' 'and the reason is counted'
Assert-That (-not [IO.File]::Exists((Join-Path $borrower.Project ".godot/imported/$output")) -and (Invoke-FakeImport $borrower.Project) -eq 1) 'that one is imported here'
Clear-SharedImportLinks $borrower.Project
Assert-That (-not [IO.File]::Exists((Join-Path $borrower.Project '.godot/shared_import_links.txt')) -and [IO.File]::Exists((Join-Path $borrower.Project ".godot/imported/$output"))) 'the checkout can be cleared, and keeps its own import'
Assert-That ((Test-ReadOnlyFlag $lent) -and $lenderText -ceq (Get-TreeText $lender)) 'the donor and the attribute are as they were'
Set-ReadOnlyFlag $lent $false

# The attribute can come at any moment. On save: on the second output while the first link is read back, and on an asset that
# was staged already. Either way only that asset is left out.
$realHash = (Get-Command Get-SharedFileHash).ScriptBlock
function Get-SharedFileHash($file) {
  $hash = & $realHash $file
  if ($flagAfter -and [IO.Path]::GetFileName($file) -ceq $flagAfter -and $file.Contains($flagIn)) { Set-ReadOnlyFlag $flagFile $true }
  return $hash
}
# No link is ever made to a file that has the attribute at that moment.
$script:flaggedLinks = 0; $flagLink = $false
function New-Item([string]$ItemType, [string]$Path, [string]$Target, $ErrorAction) {
  if (Test-ReadOnlyFlag $Target) { $script:flaggedLinks++ }
  Microsoft.PowerShell.Management\New-Item -ItemType $ItemType -Path $Path -Target $Target -ErrorAction Stop
  if ($flagLink -and $Target -ceq $lent) { Set-ReadOnlyFlag $lent $true }
}
$flagIn = 'stage-'
$setting = 11
foreach ($flagAfter in (Get-Outputs 'hit.png')) {
  $late = New-ColdCheckout "out_20261223_1341$($setting)_1" $setting
  $setting++
  $flagFile = $late.Output
  Assert-Lines (Publish-SharedExportDonor $pc $late.Project $engine) 'published' 'with 1 assets, 1 left out because a file has the read-only attribute\z' "the attribute comes after $flagAfter was read back"
  Assert-That ((Test-ReadOnlyFlag $flagFile) -and (Get-AccessText $flagFile) -ceq $late.Access) 'the file has the attribute and its old permissions'
  Assert-That (-not [IO.File]::ReadAllText((Join-Path $late.Project '.godot/shared_import_links.txt')).Contains('hit.png-')) 'and nothing of it is listed as shared'
  $donor = Get-DonorOf $late
  $inDonor = @([IO.Directory]::GetFiles((Join-Path $donor 'imported')) | ForEach-Object { [IO.Path]::GetFileName($_) } | Sort-Object) -join ','
  Assert-That ($inDonor -ceq ((Get-Outputs 'made.png' | Sort-Object) -join ',') -and (Get-SharedDonorProblem $donor) -ceq '') "the donor has the other asset only and verifies: $inDonor"
  Set-ReadOnlyFlag $flagFile $false
}
$flagAfter = ''
# While the outputs are being marked: the donor would be refused at once, so the save is undone.
$late = New-ColdCheckout 'out_20261223_134200_1' $setting
function Set-PayloadReadOnly($file) { & $realReadOnly $file; Set-ReadOnlyFlag $late.Output $true }
Assert-Undone $late 'not published \(an output got the read-only attribute during the save\)' 'the attribute comes while outputs are marked' { Publish-SharedExportDonor $pc $late.Project $engine }
Assert-That (Test-ReadOnlyFlag $late.Output) 'and the file has it'
Set-Item function:Set-PayloadReadOnly $realReadOnly
Set-ReadOnlyFlag $late.Output $false

# On seed: right after the donor's file was read, right after its link was made, and once the checkout has it.
$borrower = New-Checkout $pc 'opus3055exe' 'out_20261223_134200_2' $config.Replace('x/y=1', 'x/y=10')
$links = Join-Path $borrower.Project '.godot/shared_import_links.txt'
$imported = Join-Path $borrower.Project '.godot/imported'
$realRemove = (Get-Command Remove-SharedLink).ScriptBlock
$flagFile = $lent
foreach ($case in @(
    @('after it was read', $output, $false, $false, 2),
    @('after it was linked', '', $true, $false, 2),
    @('after it was linked, and the link cannot be removed', '', $true, $true, 3))) {
  $flagIn = $lender; $flagAfter = $case[1]; $flagLink = $case[2]
  if ($case[3]) { function Remove-SharedLink($file) { if ([IO.Path]::GetFileName($file) -ceq $output) { throw 'fixture delete error' }; & $realRemove $file } }
  $result = Invoke-SharedExportImportSeed $pc $borrower.Project $engine
  Set-Item function:Remove-SharedLink $realRemove
  $flagAfter = ''; $flagLink = $false
  Assert-Lines $result 'seeded' 'invalidDonor=0.*readOnlyOutput=1' "the attribute comes $($case[0])"
  Assert-Lines $result 'seeded' 'warm reuse .* 1 assets' 'the other asset is borrowed'
  $named = [IO.File]::ReadAllLines($links)
  Assert-That ($named.Count -eq $case[4] -and [IO.Directory]::GetFiles($imported).Count -eq $case[4] + 1) "the receipt names what is there, $($case[0]): $named"
  Assert-That ([IO.File]::Exists((Join-Path $imported $output)) -eq $case[3]) 'the link is gone, unless it could not be removed'
  Clear-SharedImportLinks $borrower.Project
  Assert-That ((Test-ReadOnlyFlag $lent) -and $lenderText -ceq (Get-TreeText $lender) -and -not [IO.Directory]::GetFiles($imported).Count) 'a clear removes the rest and leaves the donor and the attribute'
  Set-ReadOnlyFlag $lent $false
}
Assert-That ($script:flaggedLinks -eq 0) "links made to a file with the attribute: $($script:flaggedLinks)"
Remove-Item function:New-Item
# A donor file that is another one by the time it would be linked. $owner's own link to the old file puts it back.
function Get-SharedFileHash($file) {
  $hash = & $realHash $file
  if ($file -ceq $lent) { [IO.File]::Delete($lent); [IO.File]::WriteAllText($lent, 'another file') }
  return $hash
}
$result = Invoke-SharedExportImportSeed $pc $borrower.Project $engine
Set-Item function:Get-SharedFileHash $realHash
Assert-Lines $result 'seeded' 'invalidDonor=1.*readOnlyOutput=0' 'the donor file was replaced after it was read'
Assert-Lines $result 'seeded' 'warm reuse .* 1 assets' 'and only the other asset is borrowed'
Clear-SharedImportLinks $borrower.Project
[IO.File]::Delete($lent)
$null = New-Item -ItemType HardLink -Path $lent -Target $owner.Output
Assert-That ($lenderText -ceq (Get-TreeText $lender)) 'the donor is as it was'
Assert-Lines (Invoke-SharedExportImportSeed $pc $borrower.Project $engine) 'seeded' 'warm reuse .* 2 assets' 'without the attribute it borrows both'
$stamp = Join-Path $imported "$(Get-SlotImportBasename 'godot/hit.png').md5"
foreach ($file in $lent, $stamp) { Set-ReadOnlyFlag $file $true }
Clear-SharedImportLinks $borrower.Project
Assert-That ((Test-ReadOnlyFlag $lent) -and $lenderText -ceq (Get-TreeText $lender) -and -not [IO.Directory]::GetFiles($imported).Count) 'an attribute that comes last does not stop a clear either'
Set-ReadOnlyFlag $lent $false

# A seed plans first and links later, and this checkout can be edited or imported in between. What it planned is looked at
# again: that asset stays private, nothing of it is written over or taken away, and the next clear leaves it alone too.
$ownFiles = @{}
foreach ($name in 'hit', 'made') {
  $ownFiles[$name] = @{ Source = (Join-Path $borrower.Project "$name.png"); Options = (Join-Path $borrower.Project "$name.png.import")
    Stamp = (Join-Path $imported "$(Get-SlotImportBasename "godot/$name.png").md5"); Output = (Join-Path $imported (Get-Outputs "$name.png")[1]) }
}
function Reset-Borrower {
  foreach ($file in @([IO.Directory]::GetFiles($imported)) + $ownFiles.made.Options) { [IO.File]::Delete($file) }
  [IO.File]::WriteAllText($ownFiles.hit.Options, (Get-Options 'hit.png'))
  [IO.File]::WriteAllText($ownFiles.hit.Source, 'pixels of hit.png')
  [IO.File]::SetLastWriteTimeUtc($ownFiles.hit.Source, [DateTime]::UtcNow.AddHours(-1))
}
function Get-OwnText($name) {
  $rows = foreach ($file in $ownFiles[$name].Source, $ownFiles[$name].Options) { if ([IO.File]::Exists($file)) { (Get-FileHash -LiteralPath $file).Hash } else { 'none' } }
  return ((@(Get-TreeText $imported) + $rows) -join $nl)
}
$realFlag = (Get-Command Test-SharedReadOnlyFlag).ScriptBlock
$script:onOpen = { }; $script:onLinked = { }
# Right after the receipt was opened, and once an asset's outputs are linked but not its options and its stamp.
function Open-SharedLinkReceipt($file) { $opened = & $realOpen $file; $null = & $script:onOpen; return $opened }
function Test-SharedReadOnlyFlag([string[]]$files) {
  if ($files -and $files[0].StartsWith($imported) -and [IO.Path]::GetFileName($files[0]).StartsWith("$lateName.png-")) { $null = & $script:onLinked }
  return (& $realFlag $files)
}
$failedImport = { [IO.File]::AppendAllText($ownFiles.hit.Options, 'valid=false' + $nl) }
$hitStamped = { [IO.File]::WriteAllText($ownFiles.hit.Stamp, 'a stamp of its own') }
$madeStamped = { [IO.File]::WriteAllText($ownFiles.made.Stamp, 'a stamp of its own') }
$madeImported = { [IO.File]::WriteAllText($ownFiles.made.Options, (Get-Options 'made.png')) }
foreach ($case in @(
    @('its import failed and left a stamp', 'hit', 'options', { & $failedImport; & $hitStamped }, $false),
    @('its import failed', 'hit', 'options', $failedImport, $false),
    @('it got another option', 'hit', 'options', { [IO.File]::AppendAllText($ownFiles.hit.Options, 'compress/mode=2' + $nl) }, $false),
    @('its options were deleted', 'hit', 'options', { [IO.File]::Delete($ownFiles.hit.Options) }, $false),
    @('options were made for it', 'made', 'options', $madeImported, $false),
    @('it was imported', 'hit', 'privateStamp', $hitStamped, $false),
    @('it got an output of its own', 'hit', 'privateOutput', { [IO.File]::WriteAllText($ownFiles.hit.Output, 'an output of its own') }, $false),
    @('its picture changed, but not the size', 'hit', 'sourceOrDependency', { [IO.File]::WriteAllText($ownFiles.hit.Source, 'PIXELS of hit.png') }, $false),
    @('a stamp came after the links', 'hit', 'privateStamp', $hitStamped, $true),
    @('a stamp came after the links and before the options', 'made', 'privateStamp', $madeStamped, $true),
    @('options came after the links', 'made', 'options', $madeImported, $true))) {
  $lateName = $case[1]
  Reset-Borrower
  & $case[3]
  $expected = Get-OwnText $lateName
  Reset-Borrower
  if ($case[4]) { $script:onLinked = $case[3] } else { $script:onOpen = $case[3] }
  $result = Invoke-SharedExportImportSeed $pc $borrower.Project $engine
  $script:onOpen = { }; $script:onLinked = { }
  Assert-Lines $result 'seeded' "[=,]$($case[2])=1\b" "$($case[0]) : the reason is counted"
  Assert-Lines $result 'seeded' 'warm reuse .* 1 assets' "$($case[0]) : the other asset is borrowed"
  $named = [IO.File]::ReadAllLines($links)
  Assert-That ($named.Count -eq 2 -and -not (@($named) -match "^$lateName\.png-").Count) "$($case[0]) : the receipt names the other asset only: $named"
  Clear-SharedImportLinks $borrower.Project
  Assert-That ($expected -ceq (Get-OwnText $lateName)) "$($case[0]) : its own files outlive the seed and the clear"
}
Set-Item function:Open-SharedLinkReceipt $realOpen
Set-Item function:Test-SharedReadOnlyFlag $realFlag
Assert-That ($lenderText -ceq (Get-TreeText $lender)) 'the donor is as it was'
Reset-Borrower
# A scene is only as old as the newest of its separate files.
$sceneFile = Join-Path $borrower.Project 'ship.glb'
$skin = Join-Path $borrower.Project 'skin.png'
[IO.File]::WriteAllText($skin, 'skin one')
$json = [Text.Encoding]::UTF8.GetBytes('{"images":[{"uri":"skin.png"}]}')
[IO.File]::WriteAllBytes($sceneFile, [byte[]]([BitConverter]::GetBytes([uint32]0x46546C67) + [BitConverter]::GetBytes([uint32]2) + [BitConverter]::GetBytes([uint32](20 + $json.Length)) +
  [BitConverter]::GetBytes([uint32]$json.Length) + [BitConverter]::GetBytes([uint32]0x4E4F534A) + $json))
$plan = @{ Res = 'ship.glb'; Source = $sceneFile; SourceInfo = (Get-SharedSourceInfo $sceneFile); SourceHash = (Get-SharedImportSourceHash $borrower.Project 'ship.glb' $sceneFile)
  Files = @(); Sidecar = "$sceneFile.import"; SidecarBytes = [Text.Encoding]::UTF8.GetBytes("valid=true$nl"); OptionHash = $null; Stamp = (Join-Path $imported 'ship.md5'); StampBytes = [byte[]](1, 2) }
$receipt = Open-SharedLinkReceipt $links
try {
  foreach ($text in 'skin two', 'skin one') {
    [IO.File]::WriteAllText($skin, $text)
    $skip = Add-SharedImportAsset $receipt $plan $borrower.Project
    $same = $text -ceq 'skin one'
    Assert-That ($skip -ceq $(if ($same) { '' } else { 'sourceOrDependency' }) -and [IO.File]::Exists($plan.Stamp) -eq $same -and [IO.File]::Exists($plan.Sidecar) -eq $same) "a scene with $text : '$skip'"
  }
  # Options that a donor brings along are held to the same rules.
  foreach ($file in $plan.Stamp, $plan.Sidecar) { [IO.File]::Delete($file) }
  $plan.SidecarBytes = [Text.Encoding]::UTF8.GetBytes("valid=false$nl")
  $skip = Add-SharedImportAsset $receipt $plan $borrower.Project
  Assert-That ($skip -ceq 'options' -and -not [IO.File]::Exists($plan.Stamp) -and -not [IO.File]::Exists($plan.Sidecar)) "options of a failed import: '$skip'"
} finally { Close-SharedLinkReceipt $receipt }
foreach ($file in $sceneFile, $skin, $plan.Stamp, $plan.Sidecar) { [IO.File]::Delete($file) }

# Keeping and seeding agree on what a source digest is. Two newer donors that spell theirs in small letters take both
# places, so an export has to start as warm from them as from the one they push out.
$original = Get-DonorOf $cold
$text = [IO.File]::ReadAllText((Join-Path $original 'ready.json'))
foreach ($name in 'hit.png', 'made.png') {
  $digest = (Get-FileHash -LiteralPath (Join-Path $cold.Project $name)).Hash
  Assert-That $text.Contains($digest) "the donor names the digest of $name"
  $text = $text.Replace($digest, $digest.ToLowerInvariant())
}
$fullKey = (ConvertFrom-Json $text).compat
$smallAge = @{ a = -32; b = -31; c = -30 }
$small = @(foreach ($letter in 'a', 'b', 'c') {
  $folder = $original.Replace($cold.Pin, $letter * 40)
  Copy-Item -LiteralPath $original -Destination $folder -Recurse
  $copy = $text.Replace($cold.Pin, $letter * 40)
  if ($letter -eq 'c') { $copy = $copy.Replace($fullKey, ($fullKey.Substring(0,16) + ('0' * 48))) }
  [IO.File]::WriteAllText((Join-Path $folder 'ready.json'), $copy)
  [IO.Directory]::SetLastWriteTimeUtc($folder, [DateTime]::UtcNow.AddHours($smallAge[$letter]))
  [IO.Path]::GetFileName($folder)
})
[IO.Directory]::SetLastWriteTimeUtc($original, [DateTime]::UtcNow.AddHours(-96))
$places = & {
  . (Join-Path $RepoRoot 'tools/pc/janitor_shared_godot.ps1')
  function Log($line) { }
  Get-RetainedSharedDonors $pool $fullKey.Substring(0,16)
}
Assert-That ((@($places | Sort-Object) -join ',') -ceq ($small -join ',')) "the newest two per full key are kept: $places"
[IO.Directory]::Delete($original, $true)
$warm = New-Checkout $pc 'playtest_export' 'out_20261223_135000_1' $config.Replace('x/y=1', 'x/y=7')
Assert-Lines (Invoke-SharedExportImportSeed $pc $warm.Project $engine) 'seeded' 'warm reuse .* 2 assets' 'and they seed both assets'
Assert-That ((Invoke-FakeImport $warm.Project) -eq 0) 'so nothing is imported again'

$worse = New-Checkout $pc 'opus3055exe' 'out_20261223_140000_4' $config
$null = Invoke-SharedExportImportSeed $pc $worse.Project $engine
$null = Invoke-FakeImport $worse.Project
foreach ($name in 'hit.png', 'made.png') { Set-BadBytes (Join-Path $worse.Project ".godot/imported/$((Get-Outputs $name)[0])") }
$before = Get-TreeText $pool
Assert-Lines (Publish-SharedExportDonor $pc $worse.Project $engine) 'skipped' 'no asset passed verification' 'nothing provable'
Assert-That ($before -ceq (Get-TreeText $pool)) 'and nothing left behind'
Write-Output 'PASS donor replacement'

# ---- 4. A donor that cannot be saved never throws and never changes the pool or the checkout
$other = New-Checkout $pc 'playtest_export' 'out_20261223_150000_5' $config
$null = Invoke-SharedExportImportSeed $pc $other.Project $engine
$null = Invoke-FakeImport $other.Project
$checkout = Get-TreeText $other.Project
$held = [IO.File]::Open((Join-Path $pool '.lock'), 'OpenOrCreate', 'ReadWrite', 'None')
try { $busy = Publish-SharedExportDonor $pc $other.Project $engine $variant 1 3>$null } finally { $held.Dispose() }
Assert-Lines $busy 'failed' 'not published \(.+\); the export is not affected' 'a busy pool'
$realReadOnly = (Get-Command Set-PayloadReadOnly).ScriptBlock
$script:calls = 0
function Set-PayloadReadOnly($file) { $script:calls++; if ($script:calls -eq 4) { throw 'fixture disk error' }; & $realReadOnly $file }
Assert-Lines (Publish-SharedExportDonor $pc $other.Project $engine) 'failed' 'fixture disk error' 'a failure halfway'
Set-Item function:Set-PayloadReadOnly $realReadOnly
$identityFile = Join-Path $other.Project '.godot/shared_import_identity.json'
$identity = [IO.File]::ReadAllText($identityFile)
Assert-Lines (Publish-SharedExportDonor $pc $other.Project $engine "$variant --extra") 'skipped' 'flags changed' 'other flags'
[IO.File]::WriteAllText($engine, 'another build')
Assert-Lines (Publish-SharedExportDonor $pc $other.Project $engine) 'skipped' 'engine changed' 'another engine'
[IO.File]::WriteAllText($engine, 'console bytes')
foreach ($edit in @(@('"version":1', '"version":2', 'unreadable'), @($other.Pin, ('f' * 40), 'another commit'), @($key, ('0' * 64), 'own key'))) {
  [IO.File]::WriteAllText($identityFile, $identity.Replace($edit[0], $edit[1]))
  Assert-Lines (Publish-SharedExportDonor $pc $other.Project $engine) 'skipped' $edit[2] "a changed identity ($($edit[2]))"
}
[IO.File]::Delete($identityFile)
Assert-Lines (Publish-SharedExportDonor $pc $other.Project $engine) 'skipped' 'no import identity' 'no identity'
Assert-Lines (Invoke-SharedExportImportSeed $pc $other.Project $engine) 'already_warm' 'will not be published \(it was imported before its project.godot was recorded\)' 'an identity is never written after the fact'
Assert-That (-not [IO.File]::Exists($identityFile)) 'so none is recorded'
[IO.File]::WriteAllText($identityFile, $identity)
Assert-That ($before -ceq (Get-TreeText $pool)) 'no failed save changed the pool or left a stage'
Assert-That ($checkout -ceq (Get-TreeText $other.Project)) 'the checkout is as the export left it, its receipt too'
$outside = Join-Path $pc 'build/godot'
Write-Text (Join-Path $outside 'project.godot') $config
Assert-Lines (Publish-SharedExportDonor $pc $outside $engine) 'skipped' 'not an owned export checkout' 'the installed game'
Write-Output 'PASS failed saves'

# ---- 5. An idle GPU slot stands in when the pool has nothing
$slotPc = Join-Path $Fixture 'pcslot'
$job = New-Checkout $slotPc 'playtest_export' 'out_20261223_160000_6' $config
$slotDir = Join-Path $slotPc 'slots/slot_gpu_1'
$slotProject = Join-Path $slotDir 'repo/godot'
$sibling = Join-Path $Fixture 'godot4359.exe'
function Reset-Slot {
  if ([IO.Directory]::Exists((Join-Path $slotPc 'slots'))) { Remove-Item -LiteralPath (Join-Path $slotPc 'slots') -Recurse -Force }
  $null = [IO.Directory]::CreateDirectory($slotDir)
  Copy-Item -LiteralPath $job.Repo -Destination (Join-Path $slotDir 'repo') -Recurse -Force
  foreach ($name in '.slot-lease', '.slot-reset') { Write-Text (Join-Path $slotDir $name) '' }
  Write-Text (Join-Path $slotDir 'owner.txt') ('job process 999999999 1' + $nl + 'released 2026-12-23' + $nl)
  Set-SlotConfig $config
  $null = Invoke-FakeImport $slotProject
  Set-SlotConfig $config
  Write-SlotDigests
}
function Set-SlotConfig($text, $pin = $job.Pin, $stamp = 'done', $assets = 2) {
  # What Update-SlotImport writes today: the launcher's path, size and time, and no digest of anything it imported.
  $exeItem = Get-Item -LiteralPath $engine
  Write-Text (Join-Path $slotProject 'project.godot') $text
  Write-Text (Join-Path $slotProject '.godot/slot_import.json') (ConvertTo-Json @{ pin = $pin; assets = $assets; stamp = $stamp
    engine = "$($exeItem.FullName) $($exeItem.Length) $($exeItem.LastWriteTimeUtc.Ticks)"
    config = (Get-FileHash -LiteralPath (Join-Path $slotProject 'project.godot')).Hash })
}
function Write-SlotDigests($flags = $variant, $stamp = 'done', $firstSource = '') {
  # What a slot job would have to record as its import ends: a donor manifest's rows, hashed from that import's own files.
  $rows = @(foreach ($name in 'hit.png', 'made.png') {
    $options = Join-Path $slotProject "$name.import"
    $stampFile = Join-Path $slotProject ('.godot/imported/' + (Get-SlotImportBasename "godot/$name") + '.md5')
    $hashes = [ordered]@{}
    foreach ($output in (Get-Outputs $name)) { $hashes[$output] = (Get-FileHash -LiteralPath (Join-Path $slotProject ".godot/imported/$output")).Hash }
    [ordered]@{ path = "$name.import"; source = (Get-FileHash -LiteralPath (Join-Path $slotProject $name)).Hash
      options = (Get-FileHash -LiteralPath $options).Hash; generated = ($name -ceq 'made.png')
      sidecar = [Convert]::ToBase64String([IO.File]::ReadAllBytes($options)); stamp = [Convert]::ToBase64String([IO.File]::ReadAllBytes($stampFile))
      stamp_sha256 = (Get-FileHash -LiteralPath $stampFile).Hash; files = @(Get-Outputs $name); file_hashes = $hashes }
  })
  if ($firstSource) { $rows[0].source = $firstSource }
  Write-Text (Join-Path $slotProject '.godot/slot_import_assets.json') (ConvertTo-Json -Depth 6 ([ordered]@{ version = 1; stamp = $stamp; pin = $job.Pin
    engine = ((Get-FileHash -LiteralPath $engine).Hash + (Get-FileHash -LiteralPath $sibling).Hash)
    project = (Get-SharedProjectHash (Join-Path $slotProject 'project.godot')); variant = $flags; assets = $rows }))
}
function Test-Slot($label, $status, $pattern, [scriptblock]$change = { }, [scriptblock]$during = $null) {
  Reset-Slot
  foreach ($path in (Join-Path $job.Project '.godot'), (Join-Path $job.Project 'made.png.import')) { if (Test-Path -LiteralPath $path) { Remove-Item -LiteralPath $path -Recurse -Force } }
  . $change
  $slotBefore = Get-TreeText $slotDir -Times
  $handle = if ($during) { & $during }
  try { $result = Invoke-SharedExportImportSeed $slotPc $job.Project $engine } finally { if ($handle) { $handle.Dispose() } }
  Assert-Lines $result $status $pattern $label
  Assert-That ($slotBefore -ceq (Get-TreeText $slotDir -Times)) "$label : the slot is only read"
  $left = @(if ([IO.Directory]::Exists((Join-Path $job.Project '.godot/imported'))) { [IO.Directory]::GetFiles((Join-Path $job.Project '.godot/imported')) })
  $made = [IO.File]::Exists((Join-Path $job.Project 'made.png.import'))
  if ($status -ceq 'fallback') { Assert-That (-not $left.Count -and -not $made) "$label : nothing half copied: $left" }
  else { Assert-That ($left.Count -eq 3 * $result.Assets) "$label : two outputs and one stamp for each asset, nothing else: $left" }
}
$one = '(?s)slot_gpu_1: 1 assets left to the cold import.*warm copy from idle slot_gpu_1: 1 assets'
$both = 'warm copy from idle slot_gpu_1: 2 assets'
$first1 = (Get-Outputs 'hit.png')[0]
$hitStamp = '.godot/imported/' + (Get-SlotImportBasename 'godot/hit.png') + '.md5'
# Slots as they are today: finished, idle, on the same commit, and still not proven.
Test-Slot 'slot without digests' 'fallback' 'slot_gpu_1 not used: its import recorded no digests' { [IO.File]::Delete((Join-Path $slotProject '.godot/slot_import_assets.json')) }
Test-Slot 'digests of an earlier import' 'fallback' 'its digests belong to another import' { Write-SlotDigests -stamp 'older' }
Test-Slot 'digests cut short' 'fallback' 'slot_gpu_1 not used' { Write-Text (Join-Path $slotProject '.godot/slot_import_assets.json') '{"version":1,' }
Test-Slot 'digests with a bad source' 'fallback' 'missing or invalid source hash' { Write-SlotDigests -firstSource 'bad' }
Test-Slot 'held slot' 'fallback' 'slot_gpu_1 not used: it is held' { Write-Text (Join-Path $slotDir 'hold.txt') 'held' }
Test-Slot 'leased slot' 'fallback' 'slot_gpu_1 not used' { } { [IO.File]::Open((Join-Path $slotDir '.slot-lease'), 'Open', 'ReadWrite', 'None') }
Test-Slot 'slot being reset' 'fallback' 'slot_gpu_1 not used' { } { [IO.File]::Open((Join-Path $slotDir '.slot-reset'), 'Open', 'ReadWrite', 'None') }
Test-Slot 'slot without its lock files' 'fallback' 'slot_gpu_1 not used' { [IO.File]::Delete((Join-Path $slotDir '.slot-lease')) }
Test-Slot 'live owner' 'fallback' 'its job is still running' { Write-Text (Join-Path $slotDir 'owner.txt') "job process $PID 1$nl" }
Test-Slot 'unreadable owner' 'fallback' 'its owner record is unreadable' { Write-Text (Join-Path $slotDir 'owner.txt') 'half a line' }
Test-Slot 'dead owner' 'seeded' $both { Write-Text (Join-Path $slotDir 'owner.txt') "job process 999999999 1$nl" }
$otherImport = 'its import used another engine, other settings or other flags'
# The launcher's path, size and time stay the same here. Only the engine beside it is new.
Test-Slot 'engine beside the launcher replaced after the import' 'fallback' $otherImport { Write-Text $sibling 'other engine' }
Write-Text $sibling 'engine bytes'
Test-Slot 'another launcher' 'fallback' $otherImport { Write-Text $engine 'console BYTES' }
Write-Text $engine 'console bytes'
Test-Slot 'another import setting' 'fallback' $otherImport { Set-SlotConfig $config.Replace('x/y=1', 'x/y=2'); Write-SlotDigests }
Test-Slot 'other flags' 'fallback' $otherImport { Write-SlotDigests -flags "$variant --extra" }
Test-Slot 'receipts that disagree' 'fallback' 'its digests belong to another import' { Set-SlotConfig $config.Replace('x/y=1', 'x/y=2') }
Test-Slot 'only another icon' 'seeded' $both { Set-SlotConfig $config.Replace('a.png', 'z.png'); Write-SlotDigests }
Test-Slot 'project.godot changed since its receipt' 'fallback' 'it has no finished import' { Write-Text (Join-Path $slotProject 'project.godot') ($config + '; later') }
Test-Slot 'unfinished import' 'fallback' 'it has no finished import' { Set-SlotConfig $config -stamp '' }
Test-Slot 'moved to another commit' 'fallback' 'it moved to another commit after its import' {
  $null = Invoke-Git (Join-Path $slotDir 'repo') @('-c', 'user.name=Fixture', '-c', 'user.email=fixture@example.invalid', 'commit', '-q', '--allow-empty', '-m', 'later')
}
Test-Slot 'one damaged output' 'seeded' $one { Set-BadBytes (Join-Path $slotProject ".godot/imported/$first1") }
Test-Slot 'one changed stamp' 'seeded' $one { [IO.File]::AppendAllText((Join-Path $slotProject $hitStamp), $nl) }
Test-Slot 'one changed picture' 'seeded' $one { Write-Text (Join-Path $slotProject 'hit.png') 'other pixels' }
Test-Slot 'one changed option' 'seeded' $one { Write-Text (Join-Path $slotProject 'hit.png.import') ((Get-Options 'hit.png') + 'compress/mode=2' + $nl) }
# Git ignores this file, so neither the commit nor the checkout shows the change. The old output must not travel with it.
Test-Slot 'one changed ignored option' 'seeded' $one { Write-Text (Join-Path $slotProject 'made.png.import') ((Get-Options 'made.png') + 'compress/mode=2' + $nl) }
Assert-That (-not [IO.File]::Exists((Join-Path $job.Project 'made.png.import'))) 'the changed ignored option is not copied'
Test-Slot 'options and stamp left without their picture' 'seeded' $one { [IO.File]::Delete((Join-Path $slotProject 'hit.png')) }
Test-Slot 'nothing proven' 'fallback' '(?s)2 assets left to the cold import.*slot_gpu_1 not used: no asset matched' {
  foreach ($name in 'hit.png', 'made.png') { Write-Text (Join-Path $slotProject $name) 'other pixels' }
}
Test-Slot 'another picture in the checkout' 'seeded' $one { Write-Text (Join-Path $job.Project 'hit.png') 'new pixels' }
Write-Text (Join-Path $job.Project 'hit.png') 'pixels of hit.png'
Test-Slot 'another option in the checkout' 'seeded' $one { Write-Text (Join-Path $job.Project 'hit.png.import') ((Get-Options 'hit.png') + 'compress/mode=2' + $nl) }
Write-Text (Join-Path $job.Project 'hit.png.import') (Get-Options 'hit.png')
# The checkout changes after an asset was compared and before it is copied.
$realRead = (Get-Command Read-SharedSlotAsset).ScriptBlock
function Read-SharedSlotAsset($row, $slotProject, $project, $ignored) {
  $plan = & $realRead $row $slotProject $project $ignored
  if ($row.Res -ceq 'hit.png') { [IO.File]::AppendAllText((Join-Path $project 'hit.png.import'), 'valid=false' + $nl) }
  return $plan
}
Test-Slot 'an import that fails after it was compared' 'seeded' $one
Set-Item function:Read-SharedSlotAsset $realRead
Write-Text (Join-Path $job.Project 'hit.png.import') (Get-Options 'hit.png')
Test-Slot 'idle slot' 'seeded' "$both, [1-9][0-9]* copied bytes \(slot unchanged\)"
Assert-That ((Invoke-FakeImport $job.Project) -eq 0) 'the copied import is complete'
Assert-Lines (Publish-SharedExportDonor $slotPc $job.Project $engine) 'published' 'with 2 assets\z' 'an export warmed by a slot publishes too'
$slotFile = Join-Path $slotProject ".godot/imported/$first1"
[IO.File]::AppendAllText($slotFile, 'x')
Assert-That ((Get-SharedDonorProblem (Join-Path $slotPc "slots/shared_godot/import-$($job.Pin)-$prefix")) -ceq '') 'the slot shares no file with the donor'
$again = New-Checkout $slotPc 'playtest_export' 'out_20261223_170000_7' $config
Assert-Lines (Invoke-SharedExportImportSeed $slotPc $again.Project $engine) 'seeded' 'warm reuse' 'with a donor in the pool the slot is not used'
Write-Output 'PASS slot fallback'
Write-Output 'PASS_4359_FIXTURE'
`;

const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'shared-godot-3398-'));
const driver = path.join(tmp, 'driver.ps1');
try {
  fs.writeFileSync(driver, [
    'param([string]$RepoRoot, [string]$Fixture)',
    '$ErrorActionPreference = "Stop"',
    '. (Join-Path $RepoRoot "tools/pc/shared_godot_import.ps1")',
    '',
    'function Invoke-Git($dir, [string[]]$argsList) {',
    '  $out = & git -C $dir @argsList',
    '  if ($LASTEXITCODE -ne 0) { throw "git failed in $dir" }',
    '  return $out',
    '}',
    'function Assert-Throws([scriptblock]$fn, $label) {',
    '  $threw = $false',
    '  try { & $fn } catch { $threw = $true }',
    '  if (-not $threw) { throw "expected refusal: $label" }',
    '}',
    'function New-GitProject($repo) {',
    '  $proj = Join-Path $repo "godot"',
    '  $null = [IO.Directory]::CreateDirectory($proj)',
    '  [IO.File]::WriteAllText((Join-Path $proj "project.godot"), "config_version=5`n")',
    '  $null = Invoke-Git $repo @("init","-q","-b","main")',
    '  $null = Invoke-Git $repo @("add",".")',
    '  $null = Invoke-Git $repo @("-c","user.name=Fixture","-c","user.email=fixture@example.invalid","commit","-qm","init")',
    '  return ((Invoke-Git $repo @("rev-parse","HEAD")) | Select-Object -Last 1)',
    '}',
    'function New-ExeAttempt($root, $job, $attemptName, $checkoutName) {',
    '  $attempt = Join-Path (Join-Path $root $job) $attemptName',
    '  $repo = Join-Path $attempt $checkoutName',
    '  $pin = New-GitProject $repo',
    '  [IO.File]::WriteAllText((Join-Path $attempt "status.txt"), "start`n")',
    '  [IO.File]::WriteAllText((Join-Path $attempt "checkouts.txt"), "$checkoutName $pin`n")',
    '  return @{ Attempt = $attempt; Repo = $repo; Project = (Join-Path $repo "godot"); Pin = $pin }',
    '}',
    '',
    '$pcRoot = Join-Path $Fixture "vt"',
    '$plainTemp = Join-Path $Fixture "temp"',
    '$null = [IO.Directory]::CreateDirectory($pcRoot)',
    '$null = [IO.Directory]::CreateDirectory($plainTemp)',
    '',
    '# Valid look_bench scratch: works with 2 args and 3 args',
    '$lbId = "0123456789abcdef0123456789abcdef"',
    '$lbScratch = Join-Path $Fixture "voidsworn-run-$lbId"',
    '$lbRepo = Join-Path $lbScratch "repo"',
    '$null = New-GitProject $lbRepo',
    '$lbProject = Join-Path $lbRepo "godot"',
    '[IO.File]::WriteAllText((Join-Path $lbScratch ".voidsworn-run-owner"), $lbId)',
    'Assert-SharedImportScratch $lbProject $lbScratch',
    'Assert-SharedImportScratch $lbProject $lbScratch $pcRoot',
    'Assert-Throws { Assert-SharedImportScratch (Join-Path $lbScratch "other/godot") $lbScratch } "2-arg wrong project"',
    '[IO.File]::WriteAllText((Join-Path $lbScratch ".voidsworn-run-owner"), "fedcba9876543210fedcba9876543210")',
    'Assert-Throws { Assert-SharedImportScratch $lbProject $lbScratch } "2-arg mismatched owner token"',
    '[IO.File]::WriteAllText((Join-Path $lbScratch ".voidsworn-run-owner"), $lbId)',
    '',
    '# Valid OPUS3055_EXE cold checkout: refused with 2 args, accepted with 3 args',
    '$exe = New-ExeAttempt $pcRoot "opus3055exe" "out_20261208_120000_1" "new"',
    'Assert-Throws { Assert-SharedImportScratch $exe.Project $plainTemp } "2-arg call must reject OPUS3055_EXE"',
    'Assert-SharedImportScratch $exe.Project $plainTemp $pcRoot',
    evidenceWriter,
    `# Exercise the real lookup, seeding and status writer with fixture bytes only.
    $jobStatus = Join-Path $exe.Attempt 'status.txt'
    $engine = Join-Path $Fixture 'engine_console.exe'
    $binary = Join-Path $Fixture 'engine.exe'
    [IO.File]::WriteAllText($engine, 'console fixture')
    [IO.File]::WriteAllText($binary, 'engine fixture')
    $projectFile = Join-Path $exe.Project 'project.godot'
    $variant = '--headless --import'
    $cfg = [IO.File]::ReadAllText($projectFile)
    $cold = Open-SharedImport $pcRoot $exe.Project $engine $variant
    try {
      Import-SharedGodotSeed $cold
      Write-JobStepEvidence (Format-SharedImportEvidence $cold 'before_import')
      $expected = Get-SharedGodotHash ((Get-FileHash $engine).Hash + (Get-FileHash $binary).Hash + (Get-FileHash $projectFile).Hash + $variant)
      if ($cold.Compat -cne $expected) { throw 'compatibility key changed' }
      $data = Join-Path $cold.Snapshot 'imported'
      $null = [IO.Directory]::CreateDirectory($data)
      $assets = @(foreach ($name in 'hit.png','option.png','source.png','missing.png','private.png') {
        $stem = Get-SlotImportBasename "godot/$name"
        $source = Join-Path $exe.Project $name
        if ($name -ne 'missing.png') { [IO.File]::WriteAllText($source, 'pixels') }
        [IO.File]::WriteAllText("$source.import", 'settings')
        if ($name -eq 'private.png') { [IO.File]::WriteAllText((Join-Path $cold.Target "$stem.md5"), 'private') }
        [IO.File]::WriteAllText((Join-Path $data "$stem.ctex"), 'linked')
        $ctexHash = (Get-FileHash -LiteralPath (Join-Path $data "$stem.ctex") -Algorithm SHA256).Hash.ToLowerInvariant()
        @{ path = "$name.import"; source = (Get-FileHash (Join-Path $exe.Project 'hit.png')).Hash;
          options = (Get-FileHash "$source.import").Hash; files = @("$stem.ctex");
          file_hashes = @{ "$stem.ctex" = $ctexHash }; stamp = 'YQ==' }
      })
      [IO.File]::WriteAllText((Join-Path $cold.Snapshot 'ready.json'), (@{pin=$cold.Pin; compat=$expected; assets=$assets} | ConvertTo-Json -Depth 6))
      [IO.File]::WriteAllText((Join-Path $exe.Project 'option.png.import'), 'different')
      [IO.File]::WriteAllText((Join-Path $exe.Project 'source.png'), 'different')
    } finally { $cold.Lock.Dispose() }
    [IO.File]::WriteAllText($projectFile, $cfg + 'effects/idle_motion=true')
    $changed = Open-SharedImport $pcRoot $exe.Project $engine $variant
    try {
      Import-SharedGodotSeed $changed
      if ($changed.Compat -ceq $expected -or $changed.Snapshots.Count -or $changed.Skips.incompatible -ne 1) {
        throw 'project change must miss every incompatible donor'
      }
      Write-JobStepEvidence (Format-SharedImportEvidence $changed 'before_import')
    } finally { $changed.Lock.Dispose() }
    [IO.File]::WriteAllText($projectFile, $cfg)
    $warm = Open-SharedImport $pcRoot $exe.Project $engine $variant
    try {
      Import-SharedGodotSeed $warm
      Write-JobStepEvidence (Format-SharedImportEvidence $warm 'after_import')
    } finally { $warm.Lock.Dispose() }
    $status = [IO.File]::ReadAllText($jobStatus)
    if ($status -notmatch 'before_import engine=[A-F0-9]{12}[+][A-F0-9]{12} project[.]godot=[A-F0-9]{12} variant="--headless --import".*matchingDonors=0.*incompatible=1.*0 assets, 0 linked bytes' -or
        $status -notmatch 'after_import .*matchingDonors=1.*missingSource=1,privateStamp=1.*sourceOrDependency=1,options=1.*1 assets, 6 linked bytes') {
      throw "bad shared import status: $status"
    }
    Write-Output 'PASS shared donor diagnostics and exact cold/warm keys'`,
    '# Still accepted even if outer TEMP happens to be an unrelated voidsworn-run-* scratch',
    'Assert-SharedImportScratch $exe.Project $lbScratch $pcRoot',
    '# Uppercase hex in checkouts.txt still matches',
    '[IO.File]::WriteAllText((Join-Path $exe.Attempt "checkouts.txt"), ("new " + $exe.Pin.ToUpperInvariant() + "`n"))',
    'Assert-SharedImportScratch $exe.Project $plainTemp $pcRoot',
    '',
    '# Valid playtest_export cold checkout: refused with 2 args, accepted with 3 args; warm seed reuse, stale/corrupt fallback, zero seed mutation',
    'function Get-PoolSnapshot($poolDir) {',
    '  $rootInfo = Get-Item -LiteralPath $poolDir -Force',
    '  $rows = @("ROOT|" + $rootInfo.FullName + "|" + $rootInfo.LastWriteTimeUtc.Ticks)',
    '  foreach ($it in @(Get-ChildItem -LiteralPath $poolDir -Recurse -Force | Sort-Object FullName)) {',
    '    if ($it -is [IO.DirectoryInfo]) {',
    '      $rows += ("D|" + $it.FullName + "|" + $it.LastWriteTimeUtc.Ticks)',
    '    } else {',
    '      $h = (Get-FileHash -LiteralPath $it.FullName -Algorithm SHA256).Hash.ToLowerInvariant()',
    '      $rows += ("F|" + $it.FullName + "|" + $it.Length + "|" + $it.LastWriteTimeUtc.Ticks + "|" + $h)',
    '    }',
    '  }',
    '  return ($rows -join "`n")',
    '}',
    'function Set-TreeLastWriteTimeUtc($dir, [DateTime]$utc) {',
    '  $dirs = @()',
    '  foreach ($it in @(Get-ChildItem -LiteralPath $dir -Recurse -Force)) {',
    '    if ($it -is [IO.DirectoryInfo]) { $dirs += $it.FullName }',
    '    else { [IO.File]::SetLastWriteTimeUtc($it.FullName, $utc) }',
    '  }',
    '  foreach ($d in @($dirs | Sort-Object Length -Descending)) { [IO.Directory]::SetLastWriteTimeUtc($d, $utc) }',
    '  [IO.Directory]::SetLastWriteTimeUtc($dir, $utc)',
    '}',
    '$pt = New-ExeAttempt $pcRoot "playtest_export" "out_20261218_120000_1" "new"',
    'Assert-Throws { Assert-SharedImportScratch $pt.Project $plainTemp } "2-arg call must reject playtest_export"',
    'Assert-SharedImportScratch $pt.Project $plainTemp $pcRoot',
    '$ptFile = Join-Path $pt.Project "hit.png"',
    '[IO.File]::WriteAllText($ptFile, "pixels")',
    '[IO.File]::WriteAllText("$ptFile.import", "settings")',
    '$ptPool = Get-SharedImportRoot $pcRoot',
    '$ptDonor = Join-Path $ptPool ("import-" + $pt.Pin + "-" + $expected)',
    '$ptDonorData = Join-Path $ptDonor "imported"',
    '$null = [IO.Directory]::CreateDirectory($ptDonorData)',
    '$ptStem = Get-SlotImportBasename "godot/hit.png"',
    '$ptDonorCtex = Join-Path $ptDonorData "$ptStem.ctex"',
    '[IO.File]::WriteAllText($ptDonorCtex, "linked-pt")',
    '$ptCtexSha = (Get-FileHash -LiteralPath $ptDonorCtex -Algorithm SHA256).Hash.ToLowerInvariant()',
    '$ptReady = Join-Path $ptDonor "ready.json"',
    '[IO.File]::WriteAllText($ptReady, (@{ assets = @(@{ path = "hit.png.import"; source = (Get-FileHash $ptFile).Hash; options = (Get-FileHash "$ptFile.import").Hash; files = @("$ptStem.ctex"); file_hashes = @{ "$ptStem.ctex" = $ptCtexSha }; stamp = "YQ==" }) } | ConvertTo-Json -Depth 6))',
    '$ptOlderDonor = Join-Path $ptPool ("import-" + $pt.Pin + "-" + $expected.Substring(0, 16))',
    'if (-not [IO.Directory]::Exists($ptOlderDonor)) {',
    '  $null = [IO.Directory]::CreateDirectory((Join-Path $ptOlderDonor "imported"))',
    '  [IO.File]::WriteAllText((Join-Path $ptOlderDonor "imported/$ptStem.ctex"), "linked")',
    '  $ptOlderSha = (Get-FileHash -LiteralPath (Join-Path $ptOlderDonor "imported/$ptStem.ctex") -Algorithm SHA256).Hash.ToLowerInvariant()',
    '  [IO.File]::WriteAllText((Join-Path $ptOlderDonor "ready.json"), (@{ pin = $pt.Pin; compat = $expected; assets = @(@{ path = "hit.png.import"; source = (Get-FileHash $ptFile).Hash; options = (Get-FileHash "$ptFile.import").Hash; files = @("$ptStem.ctex"); file_hashes = @{ "$ptStem.ctex" = $ptOlderSha }; stamp = "YQ==" }) } | ConvertTo-Json -Depth 6))',
    '}',
    '$oldUtc = [DateTime]::SpecifyKind([DateTime]"2026-11-01T00:00:00", [DateTimeKind]::Utc)',
    '$ptDonorUtc = [DateTime]::SpecifyKind([DateTime]"2026-11-01T00:01:00", [DateTimeKind]::Utc)',
    'Set-TreeLastWriteTimeUtc $ptPool $oldUtc',
    'if ($pt.Pin -cne $exe.Pin) { Set-TreeLastWriteTimeUtc $ptOlderDonor $oldUtc.AddSeconds(30) }',
    'Set-TreeLastWriteTimeUtc $ptDonor $ptDonorUtc',
    '[IO.Directory]::SetLastWriteTimeUtc($ptPool, $oldUtc)',
    '$donorFilesBefore = Get-PoolSnapshot $ptPool',
    '$seedRes = Invoke-SharedExportImportSeed $pcRoot $pt.Project $engine $variant',
    'if ($seedRes.Status -cne "seeded" -or $seedRes.Assets -ne 1 -or $seedRes.Linked -ne 9) { throw ("unexpected playtest warm seed result: " + ($seedRes | ConvertTo-Json -Compress)) }',
    '$donorFilesAfter = Get-PoolSnapshot $ptPool',
    'if ($donorFilesBefore -cne $donorFilesAfter) { throw "read-only export seed mutated shared pool:`nBEFORE:`n$donorFilesBefore`nAFTER:`n$donorFilesAfter" }',
    '# Already warm checkout keeps verified links without touching pool',
    '[IO.File]::WriteAllText((Join-Path $pt.Project ".godot/global_script_class_cache.cfg"), "list=[]`n")',
    '$warmAgain = Invoke-SharedExportImportSeed $pcRoot $pt.Project $engine $variant',
    'if ($warmAgain.Status -cne "already_warm") { throw ("expected already_warm, got " + $warmAgain.Status) }',
    'if ($donorFilesBefore -cne (Get-PoolSnapshot $ptPool)) { throw "already_warm check mutated shared pool" }',
    '# Already-warm checkout with truncated 3-byte payload or same-size byte-corrupted payload must NOT return already_warm;',
    '# bad candidate links and md5 stamps are unlinked cleanly without touching the shared pool',
    '$pcWarmCorrupt = Join-Path $Fixture "vt-warm-corrupt"',
    '$null = [IO.Directory]::CreateDirectory($pcWarmCorrupt)',
    '$ptWarmTrunc = New-ExeAttempt $pcWarmCorrupt "playtest_export" "out_20261218_120010_1" "new"',
    '$null = [IO.Directory]::CreateDirectory((Join-Path $ptWarmTrunc.Project ".godot/imported"))',
    '[IO.File]::WriteAllText((Join-Path $ptWarmTrunc.Project ".godot/global_script_class_cache.cfg"), "list=[]`n")',
    '[IO.File]::WriteAllText((Join-Path $ptWarmTrunc.Project ".godot/imported/$ptStem.ctex"), "bad")',
    '[IO.File]::WriteAllText((Join-Path $ptWarmTrunc.Project ".godot/imported/$ptStem.md5"), "source_md5=`"0123456789abcdef0123456789abcdef`"`n")',
    '[IO.File]::WriteAllText((Join-Path $ptWarmTrunc.Project ".godot/shared_import_links.txt"), "$ptStem.ctex`t$ptCtexSha`n")',
    '$truncWarmRes = Invoke-SharedExportImportSeed $pcWarmCorrupt $ptWarmTrunc.Project $engine $variant',
    'if ($truncWarmRes.Status -cne "fallback") { throw ("expected truncated already-warm fallback, got " + $truncWarmRes.Status) }',
    'if ([IO.File]::Exists((Join-Path $ptWarmTrunc.Project ".godot/imported/$ptStem.ctex")) -or [IO.File]::Exists((Join-Path $ptWarmTrunc.Project ".godot/imported/$ptStem.md5"))) { throw "truncated already-warm payload was not unlinked" }',
    '$ptWarmFlip = New-ExeAttempt $pcWarmCorrupt "playtest_export" "out_20261218_120011_2" "new"',
    '$null = [IO.Directory]::CreateDirectory((Join-Path $ptWarmFlip.Project ".godot/imported"))',
    '[IO.File]::WriteAllText((Join-Path $ptWarmFlip.Project ".godot/global_script_class_cache.cfg"), "list=[]`n")',
    '[IO.File]::WriteAllText((Join-Path $ptWarmFlip.Project ".godot/imported/$ptStem.ctex"), "Xinked-pt")',
    '[IO.File]::WriteAllText((Join-Path $ptWarmFlip.Project ".godot/imported/$ptStem.md5"), "source_md5=`"0123456789abcdef0123456789abcdef`"`n")',
    '[IO.File]::WriteAllText((Join-Path $ptWarmFlip.Project ".godot/shared_import_links.txt"), "$ptStem.ctex`t$ptCtexSha`n")',
    '$flipWarmRes = Invoke-SharedExportImportSeed $pcWarmCorrupt $ptWarmFlip.Project $engine $variant',
    'if ($flipWarmRes.Status -cne "fallback") { throw ("expected same-size corrupted already-warm fallback, got " + $flipWarmRes.Status) }',
    'if ([IO.File]::Exists((Join-Path $ptWarmFlip.Project ".godot/imported/$ptStem.ctex")) -or [IO.File]::Exists((Join-Path $ptWarmFlip.Project ".godot/imported/$ptStem.md5"))) { throw "same-size corrupted already-warm payload was not unlinked" }',
    '# Legacy unhashed shared_import_links.txt must not pass already_warm',
    '$ptWarmLegacy = New-ExeAttempt $pcWarmCorrupt "playtest_export" "out_20261218_120012_3" "new"',
    '$null = [IO.Directory]::CreateDirectory((Join-Path $ptWarmLegacy.Project ".godot/imported"))',
    '[IO.File]::WriteAllText((Join-Path $ptWarmLegacy.Project ".godot/global_script_class_cache.cfg"), "list=[]`n")',
    '[IO.File]::WriteAllText((Join-Path $ptWarmLegacy.Project ".godot/imported/$ptStem.ctex"), "linked-pt")',
    '[IO.File]::WriteAllText((Join-Path $ptWarmLegacy.Project ".godot/imported/$ptStem.md5"), "source_md5=`"0123456789abcdef0123456789abcdef`"`n")',
    '[IO.File]::WriteAllText((Join-Path $ptWarmLegacy.Project ".godot/shared_import_links.txt"), "$ptStem.ctex`n")',
    '$legacyWarmRes = Invoke-SharedExportImportSeed $pcWarmCorrupt $ptWarmLegacy.Project $engine $variant',
    'if ($legacyWarmRes.Status -cne "fallback") { throw ("expected legacy unhashed already-warm fallback, got " + $legacyWarmRes.Status) }',
    'if ([IO.File]::Exists((Join-Path $ptWarmLegacy.Project ".godot/imported/$ptStem.ctex"))) { throw "legacy unhashed warm link was not cleared" }',
    '# Missing pool falls back without creating slots/shared_godot',
    '$pcMissing = Join-Path $Fixture "vt-missing"',
    '$null = [IO.Directory]::CreateDirectory($pcMissing)',
    '$ptMiss = New-ExeAttempt $pcMissing "playtest_export" "out_20261218_120001_2" "new"',
    '$missRes = Invoke-SharedExportImportSeed $pcMissing $ptMiss.Project $engine $variant',
    'if ($missRes.Status -cne "fallback") { throw ("expected missing-pool fallback, got " + $missRes.Status) }',
    'if ([IO.Directory]::Exists((Join-Path $pcMissing "slots/shared_godot"))) { throw "missing-pool fallback must not create shared_godot dir" }',
    '# Corrupt donors (bad JSON, missing ctex, malformed path ../hit.png.import, legacy missing file_hashes,',
    '# truncated 3-byte ctex, same-size byte-corrupted ctex, and multi-asset partial-corrupt donor) all fall back',
    '# cleanly with zero throws, zero leftover links/stamps, and zero seed writes',
    '$pcBad = Join-Path $Fixture "vt-corrupt"',
    '$null = [IO.Directory]::CreateDirectory($pcBad)',
    '$ptBad = New-ExeAttempt $pcBad "playtest_export" "out_20261218_120002_3" "new"',
    '[IO.File]::WriteAllText((Join-Path $ptBad.Project "hit.png"), "pixels")',
    '[IO.File]::WriteAllText((Join-Path $ptBad.Project "hit.png.import"), "settings")',
    '[IO.File]::WriteAllText((Join-Path $ptBad.Project "good.png"), "good-pixels")',
    '[IO.File]::WriteAllText((Join-Path $ptBad.Project "good.png.import"), "good-settings")',
    '$goodStem = Get-SlotImportBasename "godot/good.png"',
    '$badCompat = Get-SharedGodotHash ((Get-FileHash $engine).Hash + (Get-FileHash $binary).Hash + (Get-FileHash (Join-Path $ptBad.Project "project.godot")).Hash + $variant)',
    '$badPool = Get-SharedImportRoot $pcBad',
    '$hitSrcHash = (Get-FileHash (Join-Path $ptBad.Project "hit.png")).Hash',
    '$hitOptHash = (Get-FileHash (Join-Path $ptBad.Project "hit.png.import")).Hash',
    '$goodSrcHash = (Get-FileHash (Join-Path $ptBad.Project "good.png")).Hash',
    '$goodOptHash = (Get-FileHash (Join-Path $ptBad.Project "good.png.import")).Hash',
    '$badJsonDir = Join-Path $badPool ("import-" + $ptBad.Pin + "-" + $badCompat)',
    '$null = [IO.Directory]::CreateDirectory((Join-Path $badJsonDir "imported"))',
    '[IO.File]::WriteAllText((Join-Path $badJsonDir "ready.json"), "{broken json")',
    '$badFileDir = Join-Path $badPool ("import-" + ("c" * 40) + "-" + $badCompat)',
    '$null = [IO.Directory]::CreateDirectory((Join-Path $badFileDir "imported"))',
    '[IO.File]::WriteAllText((Join-Path $badFileDir "ready.json"), (@{ assets = @(@{ path = "hit.png.import"; source = $hitSrcHash; options = $hitOptHash; files = @("$ptStem.ctex"); file_hashes = @{ "$ptStem.ctex" = $ptCtexSha }; stamp = "YQ==" }) } | ConvertTo-Json -Depth 6))',
    '$badTraversalDir = Join-Path $badPool ("import-" + ("d" * 40) + "-" + $badCompat)',
    '$null = [IO.Directory]::CreateDirectory((Join-Path $badTraversalDir "imported"))',
    '[IO.File]::WriteAllText((Join-Path $badTraversalDir "imported/$ptStem.ctex"), "linked-pt")',
    '[IO.File]::WriteAllText((Join-Path $badTraversalDir "ready.json"), (@{ assets = @(@{ path = "../hit.png.import"; source = $hitSrcHash; options = $hitOptHash; files = @("$ptStem.ctex"); file_hashes = @{ "$ptStem.ctex" = $ptCtexSha }; stamp = "YQ==" }) } | ConvertTo-Json -Depth 6))',
    '$badLegacyDir = Join-Path $badPool ("import-" + ("e" * 40) + "-" + $badCompat)',
    '$null = [IO.Directory]::CreateDirectory((Join-Path $badLegacyDir "imported"))',
    '[IO.File]::WriteAllText((Join-Path $badLegacyDir "imported/$ptStem.ctex"), "linked-pt")',
    '[IO.File]::WriteAllText((Join-Path $badLegacyDir "ready.json"), (@{ assets = @(@{ path = "hit.png.import"; source = $hitSrcHash; options = $hitOptHash; files = @("$ptStem.ctex"); stamp = "YQ==" }) } | ConvertTo-Json -Depth 6))',
    '$badTruncDir = Join-Path $badPool ("import-" + ("f" * 40) + "-" + $badCompat)',
    '$null = [IO.Directory]::CreateDirectory((Join-Path $badTruncDir "imported"))',
    '[IO.File]::WriteAllText((Join-Path $badTruncDir "imported/$ptStem.ctex"), "bad")',
    '[IO.File]::WriteAllText((Join-Path $badTruncDir "ready.json"), (@{ assets = @(@{ path = "hit.png.import"; source = $hitSrcHash; options = $hitOptHash; files = @("$ptStem.ctex"); file_hashes = @{ "$ptStem.ctex" = $ptCtexSha }; stamp = "YQ==" }) } | ConvertTo-Json -Depth 6))',
    '$badFlipDir = Join-Path $badPool ("import-" + ("1" * 40) + "-" + $badCompat)',
    '$null = [IO.Directory]::CreateDirectory((Join-Path $badFlipDir "imported"))',
    '[IO.File]::WriteAllText((Join-Path $badFlipDir "imported/$goodStem.ctex"), "good-ctex")',
    '$goodCtexSha = (Get-FileHash -LiteralPath (Join-Path $badFlipDir "imported/$goodStem.ctex") -Algorithm SHA256).Hash.ToLowerInvariant()',
    '[IO.File]::WriteAllText((Join-Path $badFlipDir "imported/$ptStem.ctex"), "Xinked-pt")',
    '[IO.File]::WriteAllText((Join-Path $badFlipDir "ready.json"), (@{ assets = @(',
    '  @{ path = "good.png.import"; source = $goodSrcHash; options = $goodOptHash; files = @("$goodStem.ctex"); file_hashes = @{ "$goodStem.ctex" = $goodCtexSha }; stamp = "YQ==" },',
    '  @{ path = "hit.png.import"; source = $hitSrcHash; options = $hitOptHash; files = @("$ptStem.ctex"); file_hashes = @{ "$ptStem.ctex" = $ptCtexSha }; stamp = "YQ==" }',
    ') } | ConvertTo-Json -Depth 6))',
    'Set-TreeLastWriteTimeUtc $badPool $oldUtc',
    '$badMinute = 1',
    'foreach ($badDir in @($badJsonDir, $badFileDir, $badTraversalDir, $badLegacyDir, $badTruncDir, $badFlipDir)) {',
    '  Set-TreeLastWriteTimeUtc $badDir $oldUtc.AddMinutes($badMinute)',
    '  $badMinute++',
    '}',
    '[IO.Directory]::SetLastWriteTimeUtc($badPool, $oldUtc)',
    '$badBefore = Get-PoolSnapshot $badPool',
    '$badRes = Invoke-SharedExportImportSeed $pcBad $ptBad.Project $engine $variant',
    'if ($badRes.Status -cne "fallback" -or $badRes.Assets -ne 0) { throw ("expected corrupt fallback, got " + ($badRes | ConvertTo-Json -Compress)) }',
    '$badAfter = Get-PoolSnapshot $badPool',
    'if ($badBefore -cne $badAfter) { throw "corrupt fallback mutated shared pool:`nBEFORE:`n$badBefore`nAFTER:`n$badAfter" }',
    'if ([IO.File]::Exists((Join-Path $ptBad.Project ".godot/imported/$ptStem.ctex")) -or [IO.File]::Exists((Join-Path $ptBad.Project ".godot/imported/$goodStem.ctex"))) { throw "corrupt donor must not leave any ctex in checkout" }',
    'if ([IO.File]::Exists((Join-Path $ptBad.Project ".godot/imported/$ptStem.md5")) -or [IO.File]::Exists((Join-Path $ptBad.Project ".godot/imported/$goodStem.md5"))) { throw "corrupt donor must not leave any md5 stamp in checkout" }',
    'Write-Output "PASS playtest_export read-only seed reuse, warm skip, malformed/digest/corrupt fallback, and zero seed mutation"',
    '',
    '# Refusals: live build, slots, any other job type, missing markers, slot markers, bad pin, non-git',
    '$buildProj = Join-Path $pcRoot "build/godot"',
    '$null = [IO.Directory]::CreateDirectory($buildProj)',
    '[IO.File]::WriteAllText((Join-Path $buildProj "project.godot"), "config_version=5`n")',
    'Assert-Throws { Assert-SharedImportScratch $buildProj $plainTemp $pcRoot } "build/godot"',
    '',
    '$slotProj = Join-Path $pcRoot "slots/slot_gpu_1/repo/godot"',
    '$null = [IO.Directory]::CreateDirectory($slotProj)',
    '[IO.File]::WriteAllText((Join-Path $slotProj "project.godot"), "config_version=5`n")',
    'Assert-Throws { Assert-SharedImportScratch $slotProj $plainTemp $pcRoot } "slots/slot_gpu_1"',
    '',
    '$night = New-ExeAttempt $pcRoot "opus1663night" "out_20261208_020000_1" "new"',
    'Assert-SharedImportScratch $night.Project $plainTemp $pcRoot',
    'Assert-Throws { Assert-SharedImportScratch $night.Project $plainTemp } "2-arg call must reject opus1663night"',
    '$fourth = New-ExeAttempt $pcRoot "opus4287" "out_20261208_020000_2" "new"',
    'Assert-Throws { Assert-SharedImportScratch $fourth.Project $plainTemp $pcRoot } "fourth job type opus4287"',
    '',
    '$noStatus = New-ExeAttempt $pcRoot "opus3055exe" "out_nostatus" "new"',
    '[IO.File]::Delete((Join-Path $noStatus.Attempt "status.txt"))',
    'Assert-Throws { Assert-SharedImportScratch $noStatus.Project $plainTemp $pcRoot } "missing status.txt"',
    '',
    '$noCheckouts = New-ExeAttempt $pcRoot "opus3055exe" "out_nocheckouts" "new"',
    '[IO.File]::Delete((Join-Path $noCheckouts.Attempt "checkouts.txt"))',
    'Assert-Throws { Assert-SharedImportScratch $noCheckouts.Project $plainTemp $pcRoot } "missing checkouts.txt"',
    '',
    '$withSlot = New-ExeAttempt $pcRoot "opus3055exe" "out_slot" "new"',
    '[IO.File]::WriteAllText((Join-Path $withSlot.Attempt "slot.txt"), "slot_gpu_1`n")',
    'Assert-Throws { Assert-SharedImportScratch $withSlot.Project $plainTemp $pcRoot } "slot.txt present"',
    '',
    '$withSlots = New-ExeAttempt $pcRoot "opus3055exe" "out_slots" "new"',
    '[IO.File]::WriteAllText((Join-Path $withSlots.Attempt "slots.txt"), "new " + $withSlots.Pin + "`n")',
    'Assert-Throws { Assert-SharedImportScratch $withSlots.Project $plainTemp $pcRoot } "slots.txt present"',
    '',
    '$wrongPin = New-ExeAttempt $pcRoot "opus3055exe" "out_wrongpin" "new"',
    '[IO.File]::WriteAllText((Join-Path $wrongPin.Attempt "checkouts.txt"), ("new " + ("a" * 40) + "`n"))',
    'Assert-Throws { Assert-SharedImportScratch $wrongPin.Project $plainTemp $pcRoot } "wrong pin"',
    '',
    '$dupPin = New-ExeAttempt $pcRoot "opus3055exe" "out_duppin" "new"',
    '[IO.File]::WriteAllText((Join-Path $dupPin.Attempt "checkouts.txt"), ("new " + $dupPin.Pin + "`nnew " + ("b" * 40) + "`n"))',
    'Assert-Throws { Assert-SharedImportScratch $dupPin.Project $plainTemp $pcRoot } "conflicting pins"',
    '',
    '$wrongName = New-ExeAttempt $pcRoot "opus3055exe" "out_wrongname" "new"',
    '[IO.File]::WriteAllText((Join-Path $wrongName.Attempt "checkouts.txt"), ("old " + $wrongName.Pin + "`n"))',
    'Assert-Throws { Assert-SharedImportScratch $wrongName.Project $plainTemp $pcRoot } "wrong checkout name"',
    '',
    '# Non-git folder inside a parent git repo must be refused (rev-parse --git-dir must be .git)',
    '$parentGit = Join-Path $Fixture "parent-git"',
    '$parentPin = New-GitProject $parentGit',
    '$fakeAttempt = Join-Path $parentGit "opus3055exe/out_nogit"',
    '$fakeProj = Join-Path $fakeAttempt "new/godot"',
    '$null = [IO.Directory]::CreateDirectory($fakeProj)',
    '[IO.File]::WriteAllText((Join-Path $fakeProj "project.godot"), "config_version=5`n")',
    '[IO.File]::WriteAllText((Join-Path $fakeAttempt "status.txt"), "start`n")',
    '[IO.File]::WriteAllText((Join-Path $fakeAttempt "checkouts.txt"), "new $parentPin`n")',
    'Assert-Throws { Assert-SharedImportScratch $fakeProj $plainTemp $parentGit } "inherited parent .git"',
    '',
    '# Reparse point / symlink rejection',
    '$linkAttempt = Join-Path $pcRoot "opus3055exe/out_link"',
    '$null = [IO.Directory]::CreateDirectory($linkAttempt)',
    '[IO.File]::WriteAllText((Join-Path $linkAttempt "status.txt"), "start`n")',
    '[IO.File]::WriteAllText((Join-Path $linkAttempt "checkouts.txt"), ("new " + $exe.Pin + "`n"))',
    '$linkRepo = Join-Path $linkAttempt "new"',
    'if ([IO.Path]::DirectorySeparatorChar -eq "\\") {',
    '  $null = & $env:ComSpec /d /c "mklink /J `"$linkRepo`" `"$($exe.Repo)`"" 2>&1',
    '  if ($LASTEXITCODE -ne 0) { throw "could not create junction fixture" }',
    '} else {',
    '  $null = & ln -s $exe.Repo $linkRepo',
    '  if ($LASTEXITCODE -ne 0) { throw "could not create symlink fixture" }',
    '}',
    'Assert-Throws { Assert-SharedImportScratch (Join-Path $linkRepo "godot") $plainTemp $pcRoot } "symlink/junction repo"',
    'if ([IO.Path]::DirectorySeparatorChar -eq "\\") { [IO.Directory]::Delete($linkRepo, $false) } else { [IO.File]::Delete($linkRepo) }',
    '',
    'Write-Output "PASS_PS_FIXTURE"',
  ].join('\n'));

  const run = spawnSync(shell, ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', driver, '-RepoRoot', ROOT, '-Fixture', tmp], {
    encoding: 'utf8',
    windowsHide: true,
    timeout: 60000,
    env: { ...process.env, PC_RUNNER_TEST: '1', POWERSHELL_TELEMETRY_OPTOUT: '1' },
  });
  assert.equal(run.status, 0, `${shell} fixture failed (exit ${run.status}):\n${run.stdout}\n${run.stderr}`);
  assert.match(run.stdout, /PASS_PS_FIXTURE/, run.stdout);
  assert.match(run.stdout, /PASS shared donor diagnostics/, run.stdout);
  assert.match(run.stdout, /PASS playtest_export read-only seed reuse/, run.stdout);
  console.log(`PASS: Assert-SharedImportScratch 2-arg, OPUS3055_EXE, playtest_export and opus1663night 3-arg fixtures verified (${shell} ${psVersion})`);

  const poolDriver = path.join(tmp, 'pool_4359.ps1');
  fs.writeFileSync(poolDriver, POOL_FIXTURE);
  const poolRun = spawnSync(shell, ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', poolDriver, '-RepoRoot', ROOT, '-Fixture', path.join(tmp, 'p')], {
    encoding: 'utf8', windowsHide: true, timeout: 360000,
    env: { ...process.env, PC_RUNNER_TEST: '1', POWERSHELL_TELEMETRY_OPTOUT: '1' },
  });
  assert.equal(poolRun.status, 0, 'issue 4359 fixture failed (exit ' + poolRun.status + '):\n' + poolRun.stdout + '\n' + poolRun.stderr);
  assert.match(poolRun.stdout, /PASS_4359_FIXTURE/, poolRun.stdout);
  console.log('PASS #4359: project.godot hash, publish and republish, donor replacement, failed saves and the idle slot fallback (' + shell + ' ' + psVersion + ')');
} finally {
  // Remove any junction safely before recursive delete.
  const linkRepo = path.join(tmp, 'vt', 'opus3055exe', 'out_link', 'new');
  try {
    if (fs.lstatSync(linkRepo).isSymbolicLink()) fs.unlinkSync(linkRepo);
  } catch {}
  try { fs.rmSync(tmp, { recursive: true, force: true }); } catch {}
}
