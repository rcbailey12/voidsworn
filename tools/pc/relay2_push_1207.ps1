# Board compatibility entry point for an already staged folder. Keep the RELAY2 receipt format.
param([Parameter(Mandatory)][string]$Src, [Parameter(Mandatory)][string]$Branch)
$ErrorActionPreference = 'Stop'
try {
  if ($Branch -cnotmatch '\Apc-out-([A-Za-z0-9._-]{1,80})\z') { throw 'expected a pc-out-<job> branch' }
  $jobName = $Matches[1]
  $helper = Join-Path $PSScriptRoot 'relay_push.ps1'
  if (-not (Test-Path -LiteralPath $helper -PathType Leaf)) {
    # When this entry point is copied to board/, use the current installed tools.
    $live = Join-Path (Split-Path $PSScriptRoot -Parent) 'tools_live'
    $version = (Get-Content -LiteralPath (Join-Path $live 'current.txt') -Raw).Trim()
    if ($version -cnotmatch '\A[0-9a-f]{12}\z') { throw 'tools_live/current.txt does not name a tools version' }
    $helper = Join-Path (Join-Path $live $version) 'pc/relay_push.ps1'
  }
  & $helper -Job $jobName -Attempt $Src -Mode staged -RequireAllFiles
} catch {
  Write-Output "RELAY2 FAILED $Branch $($_.Exception.Message)"
  exit 1
}
