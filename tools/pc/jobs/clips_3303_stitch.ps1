# Issue 3303 clips: turn each look_bench clip folder (moments\<id>__c<cam>\f000.png ...) into a 30 fps mp4, 1280 wide,
# stamped "<ship> cam <cam> <sha>" in the top left corner. If the font fights drawtext, the clip is made without the
# stamp and the label stays in the file name. Exit 0 only when every clip folder made an mp4.
param([Parameter(Mandatory)][string]$Home3303, [Parameter(Mandatory)][string]$Sha, [string]$Ffmpeg = '')
$ErrorActionPreference = 'Continue'
if (-not $Ffmpeg) { $Ffmpeg = (Get-Command ffmpeg.exe -EA 0).Source }
if (-not $Ffmpeg -or -not (Test-Path $Ffmpeg)) { Write-Output 'STITCH FAILED: no ffmpeg'; exit 3 }
$s8 = $Sha.Substring(0, [Math]::Min(8, $Sha.Length))
$out = Join-Path $Home3303 'clips'
New-Item -ItemType Directory -Force $out | Out-Null
$dirs = @(Get-ChildItem (Join-Path $Home3303 'runs') -Directory -Recurse -EA 0 | Where-Object { $_.Name -match '^c3303_.+_clip__c\d+$' -and (Test-Path (Join-Path $_.FullName 'f000.png')) })
if (-not $dirs.Count) { Write-Output 'STITCH FAILED: no c3303 clip folders under runs'; exit 4 }
$font = 'C\:/Windows/Fonts/consola.ttf'
$bad = 0
foreach ($d in $dirs) {
  $m = [regex]::Match($d.Name, '^c3303_(.+)_clip__c(\d+)$')
  $ship = $m.Groups[1].Value; $cam = $m.Groups[2].Value
  $n = @(Get-ChildItem $d.FullName -Filter 'f*.png').Count
  $mp4 = Join-Path $out ("3303_{0}_cam{1}_{2}.mp4" -f $ship, $cam, $s8)
  $txt = "$ship cam $cam $s8"
  $vf = "scale=1280:-2,drawtext=fontfile='$font':text='$txt':x=16:y=16:fontsize=28:fontcolor=white:box=1:boxcolor=black@0.55:boxborderw=6"
  & $Ffmpeg -hide_banner -loglevel error -y -framerate 30 -i (Join-Path $d.FullName 'f%03d.png') -vf $vf -c:v libx264 -pix_fmt yuv420p -crf 16 $mp4 2>&1 | Out-Null
  $how = 'stamped'
  if (-not (Test-Path $mp4) -or (Get-Item $mp4).Length -lt 1000) {
    & $Ffmpeg -hide_banner -loglevel error -y -framerate 30 -i (Join-Path $d.FullName 'f%03d.png') -vf 'scale=1280:-2' -c:v libx264 -pix_fmt yuv420p -crf 16 $mp4 2>&1 | Out-Null
    $how = 'name only (drawtext failed)'
  }
  if ((Test-Path $mp4) -and (Get-Item $mp4).Length -ge 1000) { Write-Output "CLIP OK $([IO.Path]::GetFileName($mp4)) $n frames, label $how" }
  else { Write-Output "CLIP FAILED $($d.Name): no mp4"; $bad++ }
}
if ($bad) { Write-Output "STITCH FAILED: $bad of $($dirs.Count) clips"; exit 5 }
Write-Output "STITCH OK $($dirs.Count) clips in $out"
exit 0
