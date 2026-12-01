# Refs #2340. No key or prompt here. All key setup bats call this before their first output or pause.
param([string]$BatchPath, [switch]$Library)

function Test-KeyPromptLocation([string]$BatchPath, [string]$ProfileFolder) {
  try {
    $root = [IO.Path]::GetFullPath((Join-Path $ProfileFolder 'Downloads\voidsworn_test'))
    $file = [IO.Path]::GetFullPath($BatchPath)
    if ([IO.Path]::GetDirectoryName($file) -ne $root -or
        [IO.Path]::GetFileName($file) -notmatch '\A[A-Za-z0-9_-]+_key\.bat\z') { return $false }
    foreach ($path in @($root, $file)) {
      $item = Get-Item -LiteralPath $path -Force -ErrorAction Stop
      if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) { return $false }
    }
    return $true
  } catch { return $false }
}

function Test-KeyPromptAllowed([string]$BatchPath, [string]$ProfileFolder) {
  try { return (Test-KeyPromptLocation $BatchPath $ProfileFolder) -and -not [Console]::IsInputRedirected }
  catch { return $false }
}

if ($Library) { return }
# Use the Windows profile rather than an inherited USERPROFILE a fixture or job can redirect.
$profileFolder = [Environment]::GetFolderPath([Environment+SpecialFolder]::UserProfile)
if (Test-KeyPromptAllowed $BatchPath $profileFolder) { exit 0 }
exit 1
