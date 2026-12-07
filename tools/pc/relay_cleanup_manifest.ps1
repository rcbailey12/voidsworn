# Shared rules for the relay writer and the janitor's finished-attempt proof.
function Test-RelayRelativePath([string]$path) {
  $path -cmatch '\A[^/\\:\x00-\x1f]+(?:/[^/\\:\x00-\x1f]+)*\z' -and
    $path -notmatch '(?:^|/)(?:\.{1,2}|\.git)(?:/|$)' -and $path -notmatch '[. ](?:/|$)'
}
function Test-RelayRebuildableKind($path, $kind) {
  if (-not (Test-RelayRelativePath $path) -or $path -match '(?:^|/)(?:slot_leftovers[^/]*|checkout_leftovers[^/]*|relay_manifest)(?:/|$)') { return $false }
  switch -CaseSensitive ($kind) {
    'mp4' { return $path -match '\.mp4\z' }
    'bin' { return $path -match '\.bin\z' }
    'bake' { return $path -match '(?:^|/)(?:bake|bakes|world_bakes_v[0-9]+)/.+\z' -and
        $path -notmatch '\.(png|jpe?g|gif|webp|bmp|tiff?|exr|avif|heic|svg|mp4|m4v|webm|mov|avi|mkv|txt|md|patch)\z' }
    default { return $false }
  }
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
