# Shared rules for the relay writer and the janitor's finished-attempt proof.
function Test-RelayRelativePath([string]$path) {
  $path -cmatch '\A[^/\\:\x00-\x1f]+(?:/[^/\\:\x00-\x1f]+)*\z' -and
    $path -notmatch '(?:^|/)(?:\.{1,2}|\.git)(?:/|$)' -and $path -notmatch '[. ](?:/|$)'
}
function Test-RelayCachePath($path) {
  (Test-RelayRelativePath $path) -and
    $path -notmatch '(?:^|/)(?:slot_leftovers[^/]*|checkout_leftovers[^/]*|relay_manifest)(?:/|$)'
}
function Test-RelayCacheFile($path, $cache) {
  if (-not (Test-RelayCachePath $path)) { return $false }
  # A cache inventory names the directory. Only generated file types inside it can be absent.
  switch -CaseSensitive (($cache -split '/')[-1]) {
    '.godot' { return $path -match '\.(bin|cache|cfg|ctex|fontdata|md5|mesh|mp3str|oggstr|res|sample|scn|translation|uid)\z' }
    'shader_cache' { return $path -match '\.(bin|cache)\z' }
    default { return $false }
  }
}
function Test-RelayRebuildableKind($path, $kind) {
  # Kind is not proof. Only a named generated bake path can use a typed exclusion.
  $kind -ceq 'bake' -and (Test-RelayCachePath $path) -and
    $path -match '(?:^|/)(?:bake|bakes|world_bakes_v[0-9]+)/.+\.(data|cache|res|ctex)\z'
}
function Test-RelayStatusPrefix($file, [long]$length, $blob) {
  # Only the known runner suffix is disposable. Compare the original prefix as a Git blob, with no newline conversion.
  if ($length -le 0 -or $file.Length -le $length -or $file.Length -gt 1MB) { return $false }
  $bytes = [IO.File]::ReadAllBytes($file.FullName)
  if ($length -ge $bytes.Length -or $bytes[$length - 1] -ne 10) { return $false }
  $tail = [Text.Encoding]::UTF8.GetString($bytes, [int]$length, $bytes.Length - [int]$length)
  $allowed = 'note: tools_live moved from [0-9a-f]+ to [0-9a-f]* during the job; every step stayed on [0-9a-f]+|Ryan''s real options unchanged \(battle_opts\.json, board_look\.cfg\)|done PASS|all done [^\r\n]+|\[[^\r\n\]]+\] relay (?:start gpu=none|end gpu=none exit=0)'
  if ($tail -cnotmatch "\A(?:(?:$allowed)\r?\n)+\z") { return $false }
  $hash = [Security.Cryptography.SHA1]::Create()
  try {
    $header = [Text.Encoding]::ASCII.GetBytes("blob $length`0")
    $null = $hash.TransformBlock($header, 0, $header.Length, $header, 0)
    $null = $hash.TransformFinalBlock($bytes, 0, [int]$length)
    return [BitConverter]::ToString($hash.Hash).Replace('-', '') -ieq $blob
  } finally { $hash.Dispose() }
}
