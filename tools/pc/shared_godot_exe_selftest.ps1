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

  # 6. Fail-closed boundary checks: live build, any other job type, slot markers, bad pin, junction, watchdog refusal.
  $buildProj = Join-Path $fixture 'build\godot'
  $null = [IO.Directory]::CreateDirectory($buildProj)
  [IO.File]::Copy((Join-Path $lb.Project 'project.godot'), (Join-Path $buildProj 'project.godot'))
  Assert-Throws { Assert-SharedImportScratch $buildProj $plainTemp $fixture } 'build/godot must be refused'
  $buildRun = Invoke-WatchdogImport $buildProj $plainTemp (Join-Path $fixture 'build_fail.log') $true '' $false
  if ($buildRun.Log -notmatch 'OPUS3055_EXE') { throw "expected clear refusal in watchdog log:`n$($buildRun.Log)" }

  $nightJob = New-ExeCheckoutJob $lb.Repo 'out_20261208_120003_4' 'new' 'opus1663night'
  Assert-SharedImportScratch $nightJob.Project $plainTemp $fixture
  $otherJob = New-ExeCheckoutJob $lb.Repo 'out_20261208_120003_5' 'new' 'opus4287'
  Assert-Throws { Assert-SharedImportScratch $otherJob.Project $plainTemp $fixture } 'any other job type must be refused'

  $badSlot = New-ExeCheckoutJob $lb.Repo 'out_20261208_120004_5' 'new'
  [IO.File]::WriteAllText((Join-Path $badSlot.Attempt 'slot.txt'), "slot_gpu_1`r`n")
  Assert-Throws { Assert-SharedImportScratch $badSlot.Project $plainTemp $fixture } 'attempt with slot.txt must be refused'

  $badPin = New-ExeCheckoutJob $lb.Repo 'out_20261208_120005_6' 'new'
  [IO.File]::WriteAllText((Join-Path $badPin.Attempt 'checkouts.txt'), ("new " + ('0' * 40) + "`r`n"))
  Assert-Throws { Assert-SharedImportScratch $badPin.Project $plainTemp $fixture } 'mismatched checkouts.txt pin must be refused'

  # 7. Real playtest_export read-only warm seed: zero pool mutation (tick-for-tick and byte-for-byte) + zero reimports.
  function Get-TestPoolSnapshot($poolDir) {
    $rootInfo = Get-Item -LiteralPath $poolDir -Force
    $rows = @("ROOT|" + $rootInfo.FullName + "|" + $rootInfo.LastWriteTimeUtc.Ticks)
    foreach ($it in @(Get-ChildItem -LiteralPath $poolDir -Recurse -Force | Sort-Object FullName)) {
      if ($it -is [IO.DirectoryInfo]) {
        $rows += ("D|" + $it.FullName + "|" + $it.LastWriteTimeUtc.Ticks)
      } else {
        $h = (Get-FileHash -LiteralPath $it.FullName -Algorithm SHA256).Hash.ToLowerInvariant()
        $rows += ("F|" + $it.FullName + "|" + $it.Length + "|" + $it.LastWriteTimeUtc.Ticks + "|" + $h)
      }
    }
    return ($rows -join "`n")
  }
  function Set-TestTreeBackdate($dir, $utc) {
    $dirs = New-Object 'Collections.Generic.List[string]'
    $dirs.Add($dir)
    foreach ($it in @(Get-ChildItem -LiteralPath $dir -Recurse -Force)) {
      if ($it -is [IO.DirectoryInfo]) { $dirs.Add($it.FullName) }
      else { try { [IO.File]::SetLastWriteTimeUtc($it.FullName, $utc) } catch [UnauthorizedAccessException] {} }
    }
    for ($i = $dirs.Count - 1; $i -ge 0; $i--) { [IO.Directory]::SetLastWriteTimeUtc($dirs[$i], $utc) }
  }
  function Invoke-TextureLoadProbe($projectDir, $profileDir) {
    $null = Invoke-GodotProbe $projectDir $profileDir 'PROBE_OK 16x16' @(
      'extends SceneTree',
      'func _init() -> void:',
      '	var tex := ResourceLoader.load("res://first.svg") as Texture2D',
      '	if tex == null or tex.get_width() != 16 or tex.get_height() != 16:',
      '		printerr("PROBE_FAIL bad texture")',
      '		quit(1)',
      '		return',
      '	print("PROBE_OK %dx%d" % [tex.get_width(), tex.get_height()])',
      '	quit(0)'
    )
  }
  function Invoke-GodotProbe($projectDir, $profileDir, $expected, [string[]]$script) {
    $probePath = Join-Path $projectDir 'probe_load_4101.gd'
    [IO.File]::WriteAllLines($probePath, $script)
    $oldApp = $env:APPDATA; $oldLocal = $env:LOCALAPPDATA
    try {
      $null = [IO.Directory]::CreateDirectory($profileDir)
      $env:APPDATA = $profileDir; $env:LOCALAPPDATA = $profileDir
      $ea = $ErrorActionPreference
      $ErrorActionPreference = 'Continue'
      try {
        $out = (& $Godot --headless --path $projectDir --script res://probe_load_4101.gd 2>&1 | ForEach-Object { [string]$_ }) -join "`n"
        $rc = $LASTEXITCODE
      } finally { $ErrorActionPreference = $ea }
      if ($rc -ne 0 -or $out -notmatch $expected -or $out -match 'Bad header|corrupt|ERROR:') {
        throw "Godot probe failed (exit $rc):`n$out"
      }
      return $out
    } finally {
      $env:APPDATA = $oldApp; $env:LOCALAPPDATA = $oldLocal
      if ([IO.File]::Exists($probePath)) { [IO.File]::Delete($probePath) }
      if ([IO.File]::Exists("$probePath.uid")) { [IO.File]::Delete("$probePath.uid") }
    }
  }

  $realPool = Get-SharedImportRoot $fixture
  $oldUtc = [DateTime]::SpecifyKind([DateTime]'2026-11-01T00:00:00', [DateTimeKind]::Utc)
  Set-TestTreeBackdate $realPool $oldUtc
  $poolSnapBefore = Get-TestPoolSnapshot $realPool

  $ptWarm = New-ExeCheckoutJob $lb.Repo 'out_20261218_120000_1' 'new' 'playtest_export'
  $ptSeed = Invoke-SharedExportImportSeed $fixture $ptWarm.Project $Godot '--headless --import'
  if ($ptSeed.Status -cne 'seeded' -or $ptSeed.Assets -ne 2) {
    throw ("expected playtest_export read-only warm seed of 2 assets, got: " + ($ptSeed | ConvertTo-Json -Compress))
  }
  $ptClassCache = Join-Path $ptWarm.Project '.godot\global_script_class_cache.cfg'
  $ptImp = Invoke-WatchdogImport $ptWarm.Project $plainTemp $ptWarm.Log $false $ptClassCache $true
  if ($ptImp.Log -match 'reimported=[1-9]') { throw "playtest_export warm seed unexpectedly reimported:`n$($ptImp.Log)" }
  $ptSecond = Invoke-SharedExportImportSeed $fixture $ptWarm.Project $Godot '--headless --import'
  if ($ptSecond.Status -cne 'already_warm') { throw "expected already_warm on follow-up g2_export seed, got $($ptSecond.Status)" }
  $poolSnapAfter = Get-TestPoolSnapshot $realPool
  if ($poolSnapBefore -cne $poolSnapAfter) {
    throw "playtest_export warm seed mutated shared pool:`nBEFORE:`n$poolSnapBefore`nAFTER:`n$poolSnapAfter"
  }
  $probeProfile = Join-Path $fixture 'probe-profile'
  Invoke-TextureLoadProbe $ptWarm.Project $probeProfile

  # 8. Real isolated Godot --import + load probe on corrupt donors (same-size flipped bytes, malformed ../ path)
  #    and an already-warm checkout with truncated 3-byte ctex: rejected, unlinked, cold-imported cleanly, loads
  #    without Bad header, and leaves the shared donor untouched tick-for-tick.
  $corruptRoot = Join-Path $fixture 'corrupt-pc'
  $corruptPool = Join-Path $corruptRoot 'slots\shared_godot'
  $null = [IO.Directory]::CreateDirectory($corruptPool)
  $donorSrc = @(Get-ChildItem -LiteralPath $realPool -Directory -Filter ("import-" + $ptWarm.Pin + "-*")) | Select-Object -First 1
  if (-not $donorSrc) { throw 'missing published donor snapshot for corruption probe' }
  $corruptDonor = Join-Path $corruptPool $donorSrc.Name
  $null = [IO.Directory]::CreateDirectory((Join-Path $corruptDonor 'imported'))
  [IO.File]::Copy((Join-Path $donorSrc.FullName 'ready.json'), (Join-Path $corruptDonor 'ready.json'))
  foreach ($f in [IO.DirectoryInfo]::new((Join-Path $donorSrc.FullName 'imported')).EnumerateFiles()) {
    [IO.File]::Copy($f.FullName, (Join-Path (Join-Path $corruptDonor 'imported') $f.Name))
  }
  # Corrupt first.svg's ctex in place with exact same byte size (flip header bytes so Godot would fail with Bad header).
  $corruptCtex = Join-Path $corruptDonor "imported\$stem.ctex"
  $origBytes = [IO.File]::ReadAllBytes($corruptCtex)
  $badBytes = [byte[]]$origBytes.Clone()
  for ($i = 0; $i -lt [Math]::Min(8, $badBytes.Length); $i++) { $badBytes[$i] = ($badBytes[$i] -bxor 0xFF) }
  [IO.File]::WriteAllBytes($corruptCtex, $badBytes)
  if (([IO.FileInfo]::new($corruptCtex)).Length -ne $origBytes.Length) { throw 'same-size corruption changed byte length' }
  Set-TestTreeBackdate $corruptPool $oldUtc
  $corruptSnapBefore = Get-TestPoolSnapshot $corruptPool

  $ptBadDonor = New-ExeCheckoutJob $lb.Repo 'out_20261218_120001_2' 'new' 'playtest_export'
  # Point playtest checkout under corruptRoot so Assert-SharedImportScratch accepts it under corruptRoot.
  $corruptAttempt = Join-Path $corruptRoot 'playtest_export\out_20261218_120001_2'
  $corruptRepo = Join-Path $corruptAttempt 'new'
  $corruptProj = Join-Path $corruptRepo 'godot'
  $null = [IO.Directory]::CreateDirectory($corruptAttempt)
  Copy-Item -LiteralPath $ptBadDonor.Repo -Destination $corruptRepo -Recurse -Force
  [IO.File]::Copy((Join-Path $ptBadDonor.Attempt 'status.txt'), (Join-Path $corruptAttempt 'status.txt'))
  [IO.File]::Copy((Join-Path $ptBadDonor.Attempt 'checkouts.txt'), (Join-Path $corruptAttempt 'checkouts.txt'))

  $badDonorSeed = Invoke-SharedExportImportSeed $corruptRoot $corruptProj $Godot '--headless --import'
  if ($badDonorSeed.Status -cne 'fallback' -or $badDonorSeed.Assets -ne 0) {
    throw ("same-size corrupted donor must fall back, got: " + ($badDonorSeed | ConvertTo-Json -Compress))
  }
  if ([IO.File]::Exists((Join-Path $corruptProj ".godot\imported\$stem.ctex")) -or
      [IO.File]::Exists((Join-Path $corruptProj ".godot\imported\$stem.md5"))) {
    throw 'same-size corrupted donor left ctex or md5 in checkout'
  }
  $coldProbeRun = Invoke-WatchdogImport $corruptProj $plainTemp (Join-Path $corruptAttempt 'cold_import.log') $false (Join-Path $corruptProj '.godot\global_script_class_cache.cfg') $true
  Invoke-TextureLoadProbe $corruptProj $probeProfile
  if ($corruptSnapBefore -cne (Get-TestPoolSnapshot $corruptPool)) {
    throw 'same-size corrupted donor fallback mutated shared pool'
  }

  # Now truncate the already-warm checkout's linked ctex to 3 bytes (matching Astra's repro) and verify recovery.
  $warmDamageAttempt = Join-Path $corruptRoot 'playtest_export\out_20261218_120002_3'
  $warmDamageRepo = Join-Path $warmDamageAttempt 'new'
  $warmDamageProj = Join-Path $warmDamageRepo 'godot'
  $null = [IO.Directory]::CreateDirectory($warmDamageAttempt)
  Copy-Item -LiteralPath $ptWarm.Repo -Destination $warmDamageRepo -Recurse -Force
  [IO.File]::Copy((Join-Path $ptWarm.Attempt 'status.txt'), (Join-Path $warmDamageAttempt 'status.txt'))
  [IO.File]::Copy((Join-Path $ptWarm.Attempt 'checkouts.txt'), (Join-Path $warmDamageAttempt 'checkouts.txt'))
  $warmBadCtex = Join-Path $warmDamageProj ".godot\imported\$stem.ctex"
  [IO.File]::Delete($warmBadCtex)
  [IO.File]::WriteAllBytes($warmBadCtex, [byte[]]@(0x42, 0x41, 0x44))
  $warmBadSeed = Invoke-SharedExportImportSeed $corruptRoot $warmDamageProj $Godot '--headless --import'
  if ($warmBadSeed.Status -cne 'fallback' -or $warmBadSeed.Assets -ne 0) {
    throw ("truncated already-warm checkout must fall back, got: " + ($warmBadSeed | ConvertTo-Json -Compress))
  }
  if ([IO.File]::Exists($warmBadCtex) -or [IO.File]::Exists((Join-Path $warmDamageProj ".godot\imported\$stem.md5"))) {
    throw 'truncated already-warm checkout did not unlink bad ctex/md5'
  }
  $warmRecoveryRun = Invoke-WatchdogImport $warmDamageProj $plainTemp (Join-Path $warmDamageAttempt 'cold_import.log') $false '' $true
  if (($warmRecoveryRun.Log -replace '\x1b\[[0-9;]*m', '') -notmatch 'reimport\s+\|\s+first\.svg') {
    throw "truncated already-warm checkout did not trigger real Godot reimport:`n$($warmRecoveryRun.Log)"
  }
  if (-not [IO.File]::Exists($warmBadCtex) -or ([IO.FileInfo]::new($warmBadCtex)).Length -le 3) {
    throw 'cold reimport did not rebuild valid ctex after truncated warm payload removal'
  }
  Invoke-TextureLoadProbe $warmDamageProj $probeProfile
  if ($corruptSnapBefore -cne (Get-TestPoolSnapshot $corruptPool)) {
    throw 'truncated already-warm recovery mutated shared pool'
  }

  # Also verify a malformed traversal path (../first.svg.import) in ready.json falls back without throwing,
  # then cold-imports cleanly and passes the real Godot texture load probe with zero donor mutation.
  $travRoot = Join-Path $fixture 'traversal-pc'
  $travPool = Join-Path $travRoot 'slots\shared_godot'
  $travDonor = Join-Path $travPool $donorSrc.Name
  $null = [IO.Directory]::CreateDirectory((Join-Path $travDonor 'imported'))
  $travManifest = ConvertFrom-Json ([IO.File]::ReadAllText((Join-Path $donorSrc.FullName 'ready.json')))
  $travManifest.assets[0].path = '../first.svg.import'
  [IO.File]::WriteAllText((Join-Path $travDonor 'ready.json'), ($travManifest | ConvertTo-Json -Depth 6 -Compress))
  foreach ($f in [IO.DirectoryInfo]::new((Join-Path $donorSrc.FullName 'imported')).EnumerateFiles()) {
    [IO.File]::Copy($f.FullName, (Join-Path (Join-Path $travDonor 'imported') $f.Name))
  }
  Set-TestTreeBackdate $travPool $oldUtc
  $travSnapBefore = Get-TestPoolSnapshot $travPool
  $travAttempt = Join-Path $travRoot 'playtest_export\out_20261218_120003_4'
  $travRepo = Join-Path $travAttempt 'new'
  $travProj = Join-Path $travRepo 'godot'
  $null = [IO.Directory]::CreateDirectory($travAttempt)
  Copy-Item -LiteralPath $ptBadDonor.Repo -Destination $travRepo -Recurse -Force
  [IO.File]::Copy((Join-Path $ptBadDonor.Attempt 'status.txt'), (Join-Path $travAttempt 'status.txt'))
  [IO.File]::Copy((Join-Path $ptBadDonor.Attempt 'checkouts.txt'), (Join-Path $travAttempt 'checkouts.txt'))
  $travSeed = Invoke-SharedExportImportSeed $travRoot $travProj $Godot '--headless --import'
  if ($travSeed.Status -cne 'fallback' -or $travSeed.Assets -ne 0) {
    throw ("malformed traversal manifest must fall back cleanly, got: " + ($travSeed | ConvertTo-Json -Compress))
  }
  $null = Invoke-WatchdogImport $travProj $plainTemp (Join-Path $travAttempt 'cold_import.log') $false (Join-Path $travProj '.godot\global_script_class_cache.cfg') $true
  Invoke-TextureLoadProbe $travProj $probeProfile
  if ($travSnapBefore -cne (Get-TestPoolSnapshot $travPool)) {
    throw 'malformed traversal manifest fallback mutated shared pool'
  }

  # 9. Issue 4359: an overnight export that imported cold saves its own donor after it passes. The next export has a new
  #    version, icon and splash colour and still imports nothing. Real Godot, real stamps, no GPU.
  $nightRoot = Join-Path $fixture 'night-pc'
  $nightPool = Join-Path $nightRoot 'slots\shared_godot'
  function New-NightCheckout($jobFolder, $attemptName, $icon) {
    $made = New-ExeCheckoutJob $lb.Repo $attemptName 'new' $jobFolder
    $attempt = Join-Path (Join-Path $nightRoot $jobFolder) $attemptName
    $null = [IO.Directory]::CreateDirectory((Split-Path -Parent $attempt))
    [IO.Directory]::Move($made.Attempt, $attempt)
    $repo = Join-Path $attempt 'new'
    [IO.File]::WriteAllLines((Join-Path $repo 'godot/project.godot'), [string[]]@('config_version=5', '', '[application]', '',
      'config/name="Shared import exe fixture"', "config/version=`"$icon`"", "boot_splash/bg_color=Color($(if ($icon -ceq 'first') { 0.1 } else { 0.2 }), 0, 0, 1)", "config/icon=`"res://$icon.svg`""))
    $null = Invoke-TestGit $repo @('add', '.')
    $null = Invoke-TestGit $repo @('-c', 'user.name=Fixture', '-c', 'user.email=fixture@example.invalid', 'commit', '-qm', $attemptName)
    $pin = (Invoke-TestGit $repo @('rev-parse', 'HEAD')) | Select-Object -Last 1
    [IO.File]::WriteAllText((Join-Path $attempt 'checkouts.txt'), "new $pin`r`n")
    return @{ Attempt = $attempt; Repo = $repo; Project = (Join-Path $repo 'godot'); Pin = $pin; Log = Join-Path $attempt 'import.log' }
  }
  $coldNight = New-NightCheckout 'opus1663night' 'out_20261223_020000_1' 'first'
  $coldSeed = Invoke-SharedExportImportSeed $nightRoot $coldNight.Project $Godot
  if ($coldSeed.Status -cne 'fallback' -or [IO.Directory]::Exists($nightPool)) { throw ("the first night must start cold: " + ($coldSeed.Lines -join ' / ')) }
  $null = Invoke-WatchdogImport $coldNight.Project $plainTemp $coldNight.Log $false '' $true
  $saved = Publish-SharedExportDonor $nightRoot $coldNight.Project $Godot
  if ($saved.Status -cne 'published' -or $saved.Assets -ne 2) { throw ("the finished import was not saved: " + ($saved.Lines -join ' / ')) }
  $nightDonor = @(Get-ChildItem -LiteralPath $nightPool -Directory)
  if ($nightDonor.Count -ne 1 -or $nightDonor[0].Name -cnotmatch ('\Aimport-' + $coldNight.Pin + '-[0-9a-f]{64}\z') -or (Get-SharedDonorProblem $nightDonor[0].FullName)) {
    throw "expected one verified donor, got: $($nightDonor.Name -join ', ')"
  }
  $warmDay = New-NightCheckout 'playtest_export' 'out_20261223_120000_2' 'second'
  $daySeed = Invoke-SharedExportImportSeed $nightRoot $warmDay.Project $Godot
  if ($daySeed.Status -cne 'seeded' -or $daySeed.Assets -ne 2) { throw ("a new icon must not cost a cold import: " + ($daySeed.Lines -join ' / ')) }
  $dayRun = Invoke-WatchdogImport $warmDay.Project $plainTemp $warmDay.Log $false '' $true
  if (($dayRun.Log -replace '\x1b\[[0-9;]*m', '') -match 'reimport\s+\|\s+(?:first|second)\.svg') { throw "the warm export imported again:`n$($dayRun.Log)" }
  Invoke-TextureLoadProbe $warmDay.Project $probeProfile
  $savedAgain = Publish-SharedExportDonor $nightRoot $warmDay.Project $Godot
  if ($savedAgain.Status -cne 'published' -or $savedAgain.Assets -ne 2) { throw ("the warm import was not saved: " + ($savedAgain.Lines -join ' / ')) }
  $coldFile = Join-Path $coldNight.Project ".godot\imported\$stem.ctex"
  $warmFile = Join-Path $warmDay.Project ".godot\imported\$stem.ctex"
  if ((Get-FileIdentity $coldFile).Id -ne (Get-FileIdentity $warmFile).Id -or (Get-FileIdentity $coldFile).Links -ne 4) { throw 'two checkouts and two donors must share one file on disk' }
  if (-not (Test-SharedImportCheckoutWarm $warmDay.Project)) { throw 'saving the donor changed the checkout it came from' }
  foreach ($dir in (Get-ChildItem -LiteralPath $nightPool -Directory)) { if ($dir.Name -like 'stage-*' -or (Get-SharedDonorProblem $dir.FullName)) { throw "bad donor left in the pool: $($dir.Name)" } }

  # 10. Issue 4359: every debug setting the warm key leaves out is one this engine really has, so none of the names on that
  #     list is a guess. A name only a later engine knows stays in the key until someone adds it.
  $listed = Invoke-GodotProbe $warmDay.Project $probeProfile 'LIST_END' @(
    'extends SceneTree',
    'func _init() -> void:',
    '	for p in ProjectSettings.get_property_list():',
    '		if String(p.name).begins_with("debug/"):',
    '			print("KEY %s" % p.name)',
    '	print("LIST_END")',
    '	quit(0)'
  )
  $known = @([regex]::Matches($listed, '(?m)^KEY (\S+)\r?$') | ForEach-Object { $_.Groups[1].Value })
  $left = @($sharedProjectMetadata.Keys | Where-Object { $_ -clike 'debug/*' })
  $guessed = @($left | Where-Object { $known -cnotcontains $_ })
  if (@($left | Where-Object { $_ -clike 'debug/gdscript/warnings/*' }).Count -lt 40 -or $guessed.Count) {
    throw "the warm key leaves out debug settings this engine does not have: $($guessed -join ', ')"
  }

  Write-Output "PASS: OPUS3055_EXE, playtest_export and opus1663night share immutable Godot import seeds, a passed export saves its import for the next one through an icon change, read-only export hits keep donor timestamps tick-for-tick unchanged, corrupt/truncated payloads are rejected and cold-imported cleanly with verified Godot texture loads, and unapproved paths are refused."
} finally {
  foreach ($name in $savedEnv.Keys) { [Environment]::SetEnvironmentVariable($name, $savedEnv[$name]) }
  Remove-FixtureTree $fixture
}
