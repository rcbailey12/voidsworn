# Run from the FINAL3018 staging step before relay.
# & "$jr\src\contrib\opus\pc\3018\stage_death_seams.ps1" -ShipJobRoot $jr -RelayPack $st
param(
    [Parameter(Mandatory = $true)][string]$ShipJobRoot,
    [Parameter(Mandatory = $true)][string]$RelayPack
)

$ErrorActionPreference = 'Stop'
$logs = foreach ($code in 'B21_11', 'B22_11') {
    $folder = "ship_$code"
    $log = Join-Path $ShipJobRoot "$folder\out\log_death_seam.txt"
    if (-not (Test-Path -LiteralPath $log -PathType Leaf) -or (Get-Item -LiteralPath $log).Length -eq 0) {
        throw "Missing or empty FINAL3018 death seam log for $code at $log"
    }
    @{ Source = $log; Destination = (Join-Path $RelayPack $folder) }
}

foreach ($entry in $logs) {
    New-Item -ItemType Directory -Path $entry.Destination -Force | Out-Null
    Copy-Item -LiteralPath $entry.Source -Destination $entry.Destination
}
