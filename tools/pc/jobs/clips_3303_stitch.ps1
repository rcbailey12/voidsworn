# Issue 3376 / 3303 clips: turn ONLY the exact pinned run folder's clip frames (<RunDir>\moments\<id>__c<cam>\f000.png ...)
# into 30 fps mp4s, 1280 wide, stamped "<ship> cam <cam> <sha8>" in the top left corner.
# Never recurses over historical runs in Home3303\runs. Verifies DONE.txt pin, expected rows/cameras, and frame count.
param(
  [Parameter(Mandatory)][string]$Home3303,
  [Parameter(Mandatory)][string]$Sha,
  [string]$RunDir = '',
  [string]$MomentsFile = '',
  [string]$Ffmpeg = ''
)
$ErrorActionPreference = 'Continue'
if ($Sha -notmatch '^[0-9a-f]{40}$') { Write-Output "STITCH FAILED: invalid 40-char Sha '$Sha'"; exit 2 }
if (-not $Ffmpeg) { $Ffmpeg = (Get-Command ffmpeg.exe -EA 0).Source }
if (-not $Ffmpeg -or -not (Test-Path $Ffmpeg)) { Write-Output 'STITCH FAILED: no ffmpeg'; exit 3 }
$s8 = $Sha.Substring(0, 8)
if (-not $RunDir) {
  $cand1 = Join-Path $Home3303 ("runs\clips3303_" + $s8)
  $cand2 = Join-Path $Home3303 ("runs\" + $s8)
  if (Test-Path $cand1) { $RunDir = $cand1 }
  elseif (Test-Path $cand2) { $RunDir = $cand2 }
  else { Write-Output "STITCH FAILED: no run folder for $s8 ($cand1 or $cand2)"; exit 4 }
}
if (-not (Test-Path $RunDir)) { Write-Output "STITCH FAILED: missing RunDir $RunDir"; exit 4 }
$donePath = Join-Path $RunDir 'DONE.txt'
if (-not (Test-Path $donePath)) { Write-Output "STITCH FAILED: missing $donePath (capture incomplete)"; exit 4 }
$doneTxt = (Get-Content -Raw $donePath)
if ($doneTxt -notmatch [regex]::Escape($s8)) {
  Write-Output "STITCH FAILED: $donePath does not match pin $s8 (found: $($doneTxt.Trim()))"
  exit 4
}
$commitPath = Join-Path $RunDir 'commit.txt'
if (Test-Path $commitPath) {
  $commitTxt = (Get-Content -Raw $commitPath).Trim()
  if ($commitTxt -ine $Sha) {
    Write-Output "STITCH FAILED: $commitPath pin mismatch (expected $Sha, found '$commitTxt')"
    exit 4
  }
}
$momentsDir = Join-Path $RunDir 'moments'
if (-not (Test-Path $momentsDir)) { Write-Output "STITCH FAILED: missing moments folder $momentsDir"; exit 4 }

# Build expected (rowId, cam, frameCount) list from MomentsFile when present, else fallback to the 6x2x150 contract.
$expected = @()
if ($MomentsFile -and (Test-Path $MomentsFile)) {
  $spec = Get-Content -Raw $MomentsFile | ConvertFrom-Json
  $cams = @($spec.cameras)
  foreach ($row in $spec.rows) {
    $wantFrames = 0
    foreach ($w in $row.windows) { $wantFrames += [int]$w[2] }
    foreach ($cam in $cams) {
      $expected += [pscustomobject]@{ Id = [string]$row.id; Cam = [int]$cam; Frames = $wantFrames }
    }
  }
} else {
  $defaultIds = @(
    'c3303_meridian_death_clip',
    'c3303_hullbreaker_death_clip',
    'c3303_eclipse_death_clip',
    'c3303_glasswright_death_clip',
    'c3303_wing_death_clip',
    'c3303_station_fall_clip'
  )
  foreach ($id in $defaultIds) {
    foreach ($cam in @(170, 26)) {
      $expected += [pscustomobject]@{ Id = $id; Cam = $cam; Frames = 150 }
    }
  }
}
if (-not $expected.Count) { Write-Output 'STITCH FAILED: no expected clip rows resolved'; exit 4 }

$out = Join-Path $Home3303 ("clips_" + $s8)
New-Item -ItemType Directory -Force $out | Out-Null
$font = 'C\:/Windows/Fonts/consola.ttf'
$bad = 0
foreach ($item in $expected) {
  $folderName = "{0}__c{1}" -f $item.Id, $item.Cam
  $dirPath = Join-Path $momentsDir $folderName
  if (-not (Test-Path $dirPath)) {
    Write-Output "CLIP FAILED $folderName : missing folder under $momentsDir"
    $bad++
    continue
  }
  $pngs = @(Get-ChildItem $dirPath -Filter 'f*.png' -EA 0)
  $firstPng = Join-Path $dirPath 'f000.png'
  $lastName = 'f{0:D3}.png' -f ($item.Frames - 1)
  $lastPng = Join-Path $dirPath $lastName
  if ($pngs.Count -ne $item.Frames -or -not (Test-Path $firstPng) -or -not (Test-Path $lastPng)) {
    Write-Output "CLIP FAILED $folderName : found $($pngs.Count) frames, expected exactly $($item.Frames) (f000..$lastName)"
    $bad++
    continue
  }
  $m = [regex]::Match($item.Id, '^c3303_(.+)_clip$')
  $ship = if ($m.Success) { $m.Groups[1].Value } else { $item.Id }
  $cam = $item.Cam
  $mp4 = Join-Path $out ("3303_{0}_cam{1}_{2}.mp4" -f $ship, $cam, $s8)
  $txt = "$ship cam $cam $s8"
  $vf = "scale=1280:-2,drawtext=fontfile='$font':text='$txt':x=16:y=16:fontsize=28:fontcolor=white:box=1:boxcolor=black@0.55:boxborderw=6"
  & $Ffmpeg -hide_banner -loglevel error -y -framerate 30 -i (Join-Path $dirPath 'f%03d.png') -vf $vf -c:v libx264 -pix_fmt yuv420p -crf 16 $mp4 2>&1 | Out-Null
  $how = 'stamped'
  if (-not (Test-Path $mp4) -or (Get-Item $mp4).Length -lt 1000) {
    & $Ffmpeg -hide_banner -loglevel error -y -framerate 30 -i (Join-Path $dirPath 'f%03d.png') -vf 'scale=1280:-2' -c:v libx264 -pix_fmt yuv420p -crf 16 $mp4 2>&1 | Out-Null
    $how = 'name only (drawtext failed)'
  }
  if ((Test-Path $mp4) -and (Get-Item $mp4).Length -ge 1000) {
    Write-Output "CLIP OK $([IO.Path]::GetFileName($mp4)) $($pngs.Count)/$($item.Frames) frames, label $how"
  } else {
    Write-Output "CLIP FAILED $folderName : no mp4"
    $bad++
  }
}
if ($bad) { Write-Output "STITCH FAILED: $bad of $($expected.Count) clips"; exit 5 }
Write-Output "STITCH OK $($expected.Count) clips in $out (from $RunDir)"
exit 0
