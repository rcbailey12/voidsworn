# Picture evidence in runner reports, PowerShell 5.1. Never invent a stamp here.
# prepare <repo> <out> <repo destination>, check <repo> <body> [<body> ...]
$ErrorActionPreference = 'Stop'
$mode = $args[0]; $repo = $args[1]; $inputPath = $args[2]
$timing = $null
if ($env:PC_RUN_TIMING_FILE) {
  . (Join-Path $PSScriptRoot 'runner_common.ps1') timing-library
  $timing = Start-RunnerTiming 'review evidence'
}
try {
$bodies = @()
if ($mode -eq 'prepare') {
  $snapshot = Join-Path $inputPath 'validated_issue.json'
  # A PR-comment review must never copy its local pictures into the checkout.
  if ((Test-Path -LiteralPath $snapshot) -and (Get-Content -LiteralPath $snapshot -Raw | ConvertFrom-Json).review) { exit 0 }
  $bodies = @(Join-Path $inputPath 'last.md')
} elseif ($mode -eq 'check') { $bodies = @($args | Select-Object -Skip 2) }
else { Write-Host 'FAIL unknown review evidence mode'; exit 1 }
$bodies = @($bodies | Where-Object { Test-Path -LiteralPath $_ -PathType Leaf })
# Code-only reports need neither Pillow nor an evidence directory.
if (-not @($bodies | Where-Object { [IO.File]::ReadAllText($_) -match '(?i)\.(png|jpe?g|webp|gif)\b' }).Count) { exit 0 }
$python = $env:PICTURE_PYTHON
if (-not $python) {
  foreach ($candidate in @(
    "$env:USERPROFILE\Downloads\ComfyUI_windows_portable\python_embeded\python.exe",
    "$env:USERPROFILE\Downloads\voidsworn_test\blender\blender-4.5.14-windows-x64\4.5\python\bin\python.exe",
    'python'
  )) {
    if (Get-Command $candidate -ErrorAction SilentlyContinue) { $python = $candidate; break }
  }
}
if (-not $python) { Write-Host 'FAIL review pictures: Python with Pillow is required'; exit 1 }
$helper = Join-Path $repo 'tools\picture_provenance.py'
if ($mode -eq 'prepare') {
  & $python $helper publish-report $inputPath --repo $repo --destination $args[3]
} elseif ($mode -eq 'check') {
  & $python $helper check-body @bodies --repo $repo --staged
}
exit $LASTEXITCODE
} finally { if ($timing) { Stop-RunnerTiming $timing } }
