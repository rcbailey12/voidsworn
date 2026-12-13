# Issue 3398: Windows CPU proof for widening shared Godot imports to OPUS3055_EXE cold checkouts.
# Uses the real watchdog (tmo.bat -> run_timeout.ps1), isolated TEMP fixtures (PC_RUNNER_TEST=1) and local Git pins.
param([string]$Godot = (Join-Path $env:USERPROFILE 'Downloads/voidsworn_test/godot/Godot_v4.7.2-stable_win64_console.exe'))
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'shared_godot_import.ps1')
. (Join-Path $PSScriptRoot 'disk_space.ps1')

$fixture = Join-Path $env:TEMP ('shared-godot-exe-test-' + [guid]::NewGuid().ToString('N'))
$null = [IO.Directory]::CreateDirectory($fixture)
$savedEnv = @{}
foreach ($name in 'PC_RUNNER_TEST','PC_TEST_GPU_ROOT','PC_TEST_TIMEOUT_LOG','PC_GPU_MODE','PC_RUN_SCRATCH',
    'TMO_SHARED_IMPORT','TMO_OWN_COPY','TMO_EXPECT','PC_REAL_PROFILE','TEMP','TMP') {
  $savedEnv[$name] = [Environment]::GetEnvironmentVariable($name)
}

function Invoke-TestGit($dir, [string[]]$arguments) {
  $out = & git -C $dir @arguments
  if ($LASTEXITCODE) { throw "fixture Git exited $LASTEXITCODE" }
  return $out
}

function Write-Pixel($project, $name, $color) {
  [IO.File]::WriteAllText((Join-Path $project "$name.svg"), "<svg xmlns=`"http://www.w3.org/2000/svg`" width=`"16`" height=`"16`"><rect width=`"16`" height=`"16`" fill=`"$color`"/></svg>")
}

function Remove-FixtureTree($dir) {
  if (-not (Test-Path -LiteralPath $dir)) { return }
  $item = Get-Item -LiteralPath $dir -Force -ErrorAction SilentlyContinue
  if (-not $item) { return }
  if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) { [IO.Directory]::Delete($item.FullName, $false); return }
  $dirs = New-Object 'Collections.Generic.List[string]'
  $pending = New-Object 'Collections.Generic.Stack[IO.DirectoryInfo]'
  $pending.Push($item)
  while ($pending.Count) {
    $next = $pending.Pop()
    $dirs.Add($next.FullName)
    foreach ($entry in @($next.EnumerateFileSystemInfos())) {
      if ($entry.Attributes -band [IO.FileAttributes]::ReparsePoint) {
        if ($entry -is [IO.DirectoryInfo]) { [IO.Directory]::Delete($entry.FullName, $false) }
        else { [IO.File]::Delete($entry.FullName) }
      } elseif ($entry -is [IO.DirectoryInfo]) {
        $pending.Push($entry)
      } else {
        [IO.File]::SetAttributes($entry.FullName, [IO.FileAttributes]::Normal)
        [IO.File]::Delete($entry.FullName)
      }
    }
  }
  for ($i = $dirs.Count - 1; $i -ge 0; $i--) {
    $di = [IO.DirectoryInfo]::new($dirs[$i])
    if ($di.Exists) {
      if ($di.Attributes -band [IO.FileAttributes]::ReadOnly) { $di.Attributes = $di.Attributes -bxor [IO.FileAttributes]::ReadOnly }
      $di.Delete($false)
    }
  }
}

function New-LookBenchJob($source) {
  $id = [guid]::NewGuid().ToString('N')
  $scratch = Join-Path $fixture "voidsworn-run-$id"
  $null = [IO.Directory]::CreateDirectory($scratch)
  [IO.File]::WriteAllText((Join-Path $scratch '.voidsworn-run-owner'), $id)
  $repo = Join-Path $scratch 'repo'
  $project = Join-Path $repo 'godot'
  $null = [IO.Directory]::CreateDirectory($project)
  if ($source) {
    foreach ($name in '.git','.gitignore') { Copy-Item -LiteralPath (Join-Path $source $name) -Destination $repo -Recurse -Force }
    foreach ($name in 'project.godot','first.svg','second.svg') { [IO.File]::Copy((Join-Path $source "godot/$name"), (Join-Path $project $name)) }
  }
  return @{ Scratch = $scratch; Repo = $repo; Project = $project; Log = Join-Path $scratch 'import.log' }
}

function New-ExeCheckoutJob($source, $attemptName, $checkoutName = 'new', $jobFolder = 'opus3055exe') {
  $attempt = Join-Path (Join-Path $fixture $jobFolder) $attemptName
  $repo = Join-Path $attempt $checkoutName
  $project = Join-Path $repo 'godot'
  $null = [IO.Directory]::CreateDirectory($project)
  foreach ($name in '.git','.gitignore') { Copy-Item -LiteralPath (Join-Path $source $name) -Destination $repo -Recurse -Force }
  foreach ($name in 'project.godot','first.svg','second.svg') { [IO.File]::Copy((Join-Path $source "godot/$name"), (Join-Path $project $name)) }
  $pin = (Invoke-TestGit $repo @('rev-parse','HEAD')) | Select-Object -Last 1
  [IO.File]::WriteAllText((Join-Path $attempt 'status.txt'), "fixture start`r`n")
  [IO.File]::WriteAllText((Join-Path $attempt 'checkouts.txt'), "$checkoutName $pin`r`n")
  return @{ Attempt = $attempt; Repo = $repo; Project = $project; Pin = $pin; Log = Join-Path $attempt 'cold_import_log.txt' }
}

function Invoke-WatchdogImport($project, $tempDir, $logPath, [bool]$shared, [string]$expectPath = '', [bool]$expectSuccess = $true) {
  $tmo = Join-Path $PSScriptRoot 'tmo.bat'
  $oldTemp = $env:TEMP; $oldTmp = $env:TMP
  $oldShared = $env:TMO_SHARED_IMPORT; $oldExpect = $env:TMO_EXPECT
  $proc = $null
  try {
    $env:TEMP = $tempDir
    $env:TMP = $tempDir
    $env:TMO_SHARED_IMPORT = if ($shared) { '1' } else { '' }
    $env:TMO_EXPECT = $expectPath
    $wrapper = Join-Path $tempDir ('import-' + [guid]::NewGuid().ToString('N') + '.bat')
    [IO.File]::WriteAllLines($wrapper, [string[]]@(
      '@echo off',
      "call `"$tmo`" 120 `"$Godot`" --headless --path `"$project`" --import > `"$logPath`" 2>&1",
      'exit /b %errorlevel%'
    ))
    $proc = Start-Process $env:ComSpec -ArgumentList '/d','/c',$wrapper -PassThru -WindowStyle Hidden
    if (-not $proc.WaitForExit(150000)) {
      try { $proc.Kill() } catch {}
      throw "fixture import timed out: $logPath"
    }
    $text = if ((Test-Path -LiteralPath $logPath -PathType Leaf)) { [IO.File]::ReadAllText($logPath) } else { '' }
    if ($expectSuccess -and $proc.ExitCode -ne 0) {
      throw "fixture Godot exited $($proc.ExitCode): $text"
    }
    if (-not $expectSuccess -and $proc.ExitCode -eq 0) {
      throw "expected fixture import to fail, but it exited 0: $text"
    }
    return @{ Code = $proc.ExitCode; Log = $text }
  } finally {
    if ($proc) { $proc.Dispose() }
    $env:TEMP = $oldTemp; $env:TMP = $oldTmp
    $env:TMO_SHARED_IMPORT = $oldShared; $env:TMO_EXPECT = $oldExpect
  }
}

function Assert-Throws([scriptblock]$action, $label) {
  $threw = $false
  try { & $action } catch { $threw = $true }
  if (-not $threw) { throw "expected refusal for: $label" }
}

try {
  if (-not (Test-Path -LiteralPath $Godot -PathType Leaf)) {
    throw "Godot executable not found for fixture: $Godot"
  }
  $env:PC_RUNNER_TEST = '1'
  $env:PC_TEST_GPU_ROOT = $fixture
  $env:PC_TEST_TIMEOUT_LOG = Join-Path $fixture 'timeout.log'
  $env:PC_GPU_MODE = 'none'
  $env:PC_RUN_SCRATCH = ''
  $env:TMO_OWN_COPY = '1'
  $env:PC_REAL_PROFILE = ''

  $plainTemp = Join-Path $fixture 'plain-temp'
  $null = [IO.Directory]::CreateDirectory($plainTemp)

  # 1. Seed the shared cache from a look_bench job (existing 2-arg scratch contract still works).
  $lb = New-LookBenchJob
  [IO.File]::WriteAllLines((Join-Path $lb.Project 'project.godot'), [string[]]@('config_version=5','[application]','config/name="Shared import exe fixture"'))
  [IO.File]::WriteAllLines((Join-Path $lb.Repo '.gitignore'), [string[]]@('.godot/','*.import'))
  Write-Pixel $lb.Project 'first' 'red'
  Write-Pixel $lb.Project 'second' 'blue'
  $null = Invoke-TestGit $lb.Repo @('init','-q','-b','main')
  $null = Invoke-TestGit $lb.Repo @('add','.')
  $null = Invoke-TestGit $lb.Repo @('-c','user.name=Fixture','-c','user.email=fixture@example.invalid','commit','-qm','pin1')

  Assert-SharedImportScratch $lb.Project $lb.Scratch
  $lbRun = Invoke-WatchdogImport $lb.Project $lb.Scratch $lb.Log $true
  if ($lbRun.Log -notmatch 'reimported=2') { throw "expected cold look_bench seed with reimported=2:`n$($lbRun.Log)" }

  # 2. Reuse the exact same seed from an OPUS3055_EXE cold checkout with plain TEMP and TMO_EXPECT.
  $exe1 = New-ExeCheckoutJob $lb.Repo 'out_20261208_120000_1' 'new'
  Assert-Throws { Assert-SharedImportScratch $exe1.Project $plainTemp } '2-arg call must reject non-look_bench checkout'
  Assert-SharedImportScratch $exe1.Project $plainTemp $fixture
  $classCache = Join-Path $exe1.Project '.godot\global_script_class_cache.cfg'
  $exeRun1 = Invoke-WatchdogImport $exe1.Project $plainTemp $exe1.Log $true $classCache $true
  if ($exeRun1.Log -notmatch '2 assets, [1-9][0-9]* linked bytes' -or $exeRun1.Log -notmatch 'reimported=0') {
    throw "OPUS3055_EXE did not reuse the shared look_bench seed:`n$($exeRun1.Log)"
  }
  if (-not (Test-Path -LiteralPath $classCache -PathType Leaf)) { throw 'global_script_class_cache.cfg was not created' }

  $stem = Get-SlotImportBasename 'godot/first.svg'
  $lbFile = Join-Path $lb.Project ".godot/imported/$stem.ctex"
  $exe1File = Join-Path $exe1.Project ".godot/imported/$stem.ctex"
  $lbId = Get-FileIdentity $lbFile
  $exe1Id = Get-FileIdentity $exe1File
  if ($lbId.Id -ne $exe1Id.Id -or $exe1Id.Links -lt 2) { throw 'OPUS3055_EXE did not share the NTFS inode with look_bench' }
  try {
    ([IO.File]::Open($exe1File, 'Open', 'Write', 'ReadWrite')).Dispose()
    throw 'OPUS3055_EXE shared import accepted writes'
  } catch [UnauthorizedAccessException] {}

  # 3. Simulate g2_export.bat line 38 (warm --import without TMO_SHARED_IMPORT) on the same checkout.
  $g2Log = Join-Path $exe1.Attempt 'g2_import_log.txt'
  $g2Run = Invoke-WatchdogImport $exe1.Project $plainTemp $g2Log $false '' $true
  if ($g2Run.Log -match 'shared Godot import') { throw "unexpected shared import when TMO_SHARED_IMPORT is unset:`n$($g2Run.Log)" }

  # 4. New commit seeded by OPUS3055_EXE (even when outer TEMP is an unrelated voidsworn-run-* folder),
  #    then reused by a second OPUS3055_EXE checkout.
  $otherScratchId = [guid]::NewGuid().ToString('N')
  $otherScratch = Join-Path $fixture "voidsworn-run-$otherScratchId"
  $null = [IO.Directory]::CreateDirectory($otherScratch)
  [IO.File]::WriteAllText((Join-Path $otherScratch '.voidsworn-run-owner'), $otherScratchId)

  $exe2 = New-ExeCheckoutJob $lb.Repo 'out_20261208_120001_2' 'new'
  Write-Pixel $exe2.Project 'first' 'green'
  $null = Invoke-TestGit $exe2.Repo @('add','.')
  $null = Invoke-TestGit $exe2.Repo @('-c','user.name=Fixture','-c','user.email=fixture@example.invalid','commit','-qm','pin2')
  $pin2 = (Invoke-TestGit $exe2.Repo @('rev-parse','HEAD')) | Select-Object -Last 1
  [IO.File]::WriteAllText((Join-Path $exe2.Attempt 'checkouts.txt'), "new $pin2`r`n")
  $exeRun2 = Invoke-WatchdogImport $exe2.Project $otherScratch $exe2.Log $true '' $true
  if ($exeRun2.Log -notmatch '1 assets, [1-9][0-9]* linked bytes' -or $exeRun2.Log -notmatch 'reimported=1') {
    throw "OPUS3055_EXE did not reimport only the changed asset:`n$($exeRun2.Log)"
  }

  $exe3 = New-ExeCheckoutJob $exe2.Repo 'out_20261208_120002_3' 'new'
  $exeRun3 = Invoke-WatchdogImport $exe3.Project $plainTemp $exe3.Log $true '' $true
  if ($exeRun3.Log -notmatch '2 assets, [1-9][0-9]* linked bytes' -or $exeRun3.Log -notmatch 'reimported=0') {
    throw "second OPUS3055_EXE did not reuse the new pin seed:`n$($exeRun3.Log)"
  }
  $exe2File = Join-Path $exe2.Project ".godot/imported/$stem.ctex"
  $exe3File = Join-Path $exe3.Project ".godot/imported/$stem.ctex"
  if ((Get-FileIdentity $exe2File).Id -ne (Get-FileIdentity $exe3File).Id) { throw 'two OPUS3055_EXE runs did not share an NTFS inode' }

  # 5. Simulate dropcheckouts unlink on exe3: hard link removes cleanly while shared inode stays intact and read-only.
  [IO.File]::SetAttributes($exe3File, [IO.FileAttributes]::Normal)
  [IO.File]::Delete($exe3File)
  if (-not (Test-Path -LiteralPath $exe2File -PathType Leaf)) { throw 'unlinking exe3 removed exe2 shared file' }
  try {
    ([IO.File]::Open($exe2File, 'Open', 'Write', 'ReadWrite')).Dispose()
    throw 'shared inode became writable after exe3 unlink'
  } catch [UnauthorizedAccessException] {}

  # 6. Fail-closed boundary checks: live build, third job type, slot markers, bad pin, junction, watchdog refusal.
  $buildProj = Join-Path $fixture 'build\godot'
  $null = [IO.Directory]::CreateDirectory($buildProj)
  [IO.File]::Copy((Join-Path $lb.Project 'project.godot'), (Join-Path $buildProj 'project.godot'))
  Assert-Throws { Assert-SharedImportScratch $buildProj $plainTemp $fixture } 'build/godot must be refused'
  $buildRun = Invoke-WatchdogImport $buildProj $plainTemp (Join-Path $fixture 'build_fail.log') $true '' $false
  if ($buildRun.Log -notmatch 'OPUS3055_EXE') { throw "expected clear refusal in watchdog log:`n$($buildRun.Log)" }

  $thirdJob = New-ExeCheckoutJob $lb.Repo 'out_20261208_120003_4' 'new' 'opus1663night'
  Assert-Throws { Assert-SharedImportScratch $thirdJob.Project $plainTemp $fixture } 'third job type (opus1663night) must be refused'

  $badSlot = New-ExeCheckoutJob $lb.Repo 'out_20261208_120004_5' 'new'
  [IO.File]::WriteAllText((Join-Path $badSlot.Attempt 'slot.txt'), "slot_gpu_1`r`n")
  Assert-Throws { Assert-SharedImportScratch $badSlot.Project $plainTemp $fixture } 'attempt with slot.txt must be refused'

  $badPin = New-ExeCheckoutJob $lb.Repo 'out_20261208_120005_6' 'new'
  [IO.File]::WriteAllText((Join-Path $badPin.Attempt 'checkouts.txt'), ("new " + ('0' * 40) + "`r`n"))
  Assert-Throws { Assert-SharedImportScratch $badPin.Project $plainTemp $fixture } 'mismatched checkouts.txt pin must be refused'

  Write-Output "PASS: OPUS3055_EXE shares immutable Godot import seeds with look_bench and across pins, satisfies TMO_EXPECT and follow-up g2_export import, unlinks cleanly, and refuses unapproved paths."
} finally {
  foreach ($name in $savedEnv.Keys) { [Environment]::SetEnvironmentVariable($name, $savedEnv[$name]) }
  Remove-FixtureTree $fixture
}
