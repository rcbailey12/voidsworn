param([string]$ToolScript, [string]$Repo, [string]$After, [string]$Before)
$ErrorActionPreference = 'Stop'

function Remove-GdCommentsAndStrings([string]$Source) {
  # A comment or string may contain an example call or declaration. Keep newlines for the declaration check.
  $ignored = @'
"""(?:\\[\s\S]|(?!""")[^\\])*"""|'''(?:\\[\s\S]|(?!''')[^\\])*'''|"(?:\\.|[^"\\\r\n])*"|'(?:\\.|[^'\\\r\n])*'|#[^\r\n]*
'@
  [regex]::Replace($Source, $ignored, { param($m) $m.Value -replace '[^\r\n]', ' ' })
}

try {
  $tool = Remove-GdCommentsAndStrings ([IO.File]::ReadAllText($ToolScript))
  $required = @([regex]::Matches($tool, '(?<![\w.])HT\s*\.\s*([A-Za-z_]\w*)\s*\(') |
    ForEach-Object { $_.Groups[1].Value } | Sort-Object -CaseSensitive -Unique)
  if (-not $required.Count) { exit 0 }

  $path = 'godot/render/hull_table.gd'
  foreach ($pin in @($After, $Before) | Where-Object { $_ -cne 'none' } | Select-Object -Unique) {
    $table = & git -c core.longpaths=true -C $Repo show "${pin}:$path" 2>$null
    if ($LASTEXITCODE) { throw "cannot read $path at game commit $pin" }
    $source = Remove-GdCommentsAndStrings ($table -join "`n")
    $available = @([regex]::Matches($source, '(?m)^static[ \t]+func[ \t]+([A-Za-z_]\w*)[ \t]*\(') |
      ForEach-Object { $_.Groups[1].Value })
    $missing = @($required | Where-Object { $available -cnotcontains $_ })
    if ($missing.Count) {
      throw "game commit $pin is missing hull_table.gd functions: $($missing -join ', '). Use an LB_TOOL_REF that matches this game commit."
    }
  }
} catch {
  [Console]::WriteLine('Look bench stopped: ' + $_.Exception.Message)
  exit 1
}
