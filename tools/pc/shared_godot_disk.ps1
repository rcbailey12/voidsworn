# Render demand is the measured growth of an equivalent successful run, after the checkout and import are already on disk.
. (Join-Path $PSScriptRoot 'disk_space.ps1')

function Get-SharedScratchSizes($scratch, $output) {
  $sizes = [ordered]@{}
  $root = [IO.Path]::GetFullPath($scratch).TrimEnd('\','/')
  $parts = @{ repo = Join-Path $root 'repo'; imports = Join-Path $root 'repo/godot/.godot/imported' }
  foreach ($key in 'repo','imports','profile','other','outputs') { $sizes[$key] = @{ listed = 0L; exclusive = 0L } }
  foreach ($start in @($root, $output)) {
    $stack = [Collections.Generic.Stack[IO.DirectoryInfo]]::new()
    $stack.Push([IO.DirectoryInfo]::new($start))
    while ($stack.Count) {
      foreach ($item in $stack.Pop().EnumerateFileSystemInfos()) {
        if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw "cannot size linked scratch path $($item.FullName)" }
        if ($item -is [IO.DirectoryInfo]) { $stack.Push($item); continue }
        $f = $item.FullName
        $kind = if ($start -eq $output) { 'outputs' }
          elseif ($f.StartsWith($parts.imports + '\', [StringComparison]::OrdinalIgnoreCase)) { 'imports' }
          elseif ($f.StartsWith($parts.repo + '\', [StringComparison]::OrdinalIgnoreCase)) { 'repo' }
          elseif ($f.StartsWith($root + '\godot-profile-', [StringComparison]::OrdinalIgnoreCase)) { 'profile' }
          else { 'other' }
        $info = Get-FileIdentity $f
        if (-not $info) { throw "could not read disk identity for $f" }
        $sizes[$kind].listed += $item.Length
        if ($info.Links -eq 1) { $sizes[$kind].exclusive += $item.Length }
      }
    }
  }
  return $sizes
}

function Open-SharedRenderDisk($root, $exe, $output, $shape) {
  $project = Join-Path $env:TEMP 'repo/godot'
  Assert-SharedImportScratch $project $env:TEMP
  $output = [IO.Path]::GetFullPath($output)
  $rel = $output.Substring($root.Length).TrimStart('\','/')
  if (-not $output.StartsWith($root.TrimEnd('\','/') + '\', [StringComparison]::OrdinalIgnoreCase) -or
      $output -ine (Assert-PayloadPath $root $rel) -or $output.StartsWith($env:TEMP + '\', [StringComparison]::OrdinalIgnoreCase)) {
    throw 'render receipt needs a results folder under the PC root outside scratch'
  }
  $pool = Get-SharedImportRoot $root
  $gitApp = Get-SharedGodotGitExe
  $pin = & $gitApp -C $project rev-parse HEAD | Select-Object -Last 1
  if ($LASTEXITCODE -ne 0 -or $pin -cnotmatch '\A[0-9a-f]{40}\z') { throw 'render receipt needs an exact pin' }
  $compat = Get-SharedGodotHash ((Get-SharedGodotEngineHash $exe) + $shape)
  $dir = Assert-PayloadPath $pool "render-$pin-$compat"
  $prior = Assert-PayloadPath $dir 'growth.txt'
  $demand = if ([IO.File]::Exists($prior)) { [IO.File]::ReadAllText($prior) }
  if ($demand -and $demand -cnotmatch '\A(?:0|[1-9][0-9]{0,14})\z') { throw 'invalid render disk receipt' }
  return @{ Pool = $pool; Dir = $dir; Prior = $prior; Demand = $demand; Pin = $pin; Temp = $env:TEMP; Out = $output;
    Before = Get-SharedScratchSizes $env:TEMP $output }
}

function Save-SharedRenderDisk($run) {
  $after = Get-SharedScratchSizes $run.Temp $run.Out
  $growth = 0L
  foreach ($key in $after.Keys) { $growth += [Math]::Max(0L, $after[$key].exclusive - $run.Before[$key].exclusive) }
  [IO.File]::WriteAllText((Assert-PayloadPath $run.Out 'scratch_sizes.json'), (@{
    pin = $run.Pin; before_render = $run.Before; after_render = $after; additional_bytes = $growth
  } | ConvertTo-Json -Depth 4))
  $lock = Open-PayloadLock $run.Pool 0
  try {
    $null = [IO.Directory]::CreateDirectory($run.Dir)
    $old = if ([IO.File]::Exists($run.Prior)) { [long][IO.File]::ReadAllText($run.Prior) } else { 0L }
    $temp = Assert-PayloadPath $run.Dir ('growth-' + [guid]::NewGuid().ToString('N') + '.tmp')
    try {
      [IO.File]::WriteAllText($temp, [string][Math]::Max($old, $growth))
      Initialize-SlotPayloadNative
      [VoidswornSlotPayload]::Replace($temp, $run.Prior)
    } finally { [IO.File]::Delete($temp) }
  } finally { $lock.Dispose() }
}
