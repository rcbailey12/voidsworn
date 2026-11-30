# asset_inventory.ps1 (issue 2405, ship exteriors Wave 0 item 1): a READ-ONLY listing of every glb, map and Godot cache scene
# under the shared game build (default %USERPROFILE%\Downloads\voidsworn_test\build\godot), with size and sha256, for the
# active-asset ledger (tools/recipe/asset_ledger.py --pc <the json>). Called by asset_inventory.bat.
#   - opens every file read only (FileShare ReadWrite, so a running game or job is never blocked) and changes nothing in it;
#   - deletes nothing, moves nothing, uses no GPU; the one file it writes is the listing in the out folder;
#   - per file: path (relative, with /), bytes, sha256, the first 64 bytes as hex (the lossless gate reads the format from
#     them); per glb also its materials, textures and images (from the glb's JSON chunk) and, for an image stored inside
#     the glb, that image's first 64 bytes (capped at its own length);
#   - gen\manifest.json is copied into the listing as gen_manifest (the hi models and cache paths the game reads).
# PowerShell 5.1, no modules. Exit 0 on success, 1 if the build folder is missing, 2 if writing the listing failed.
param(
    [string]$Src = (Join-Path $env:USERPROFILE 'Downloads\voidsworn_test\build\godot'),
    [string]$OutDir = (Join-Path $env:USERPROFILE 'Downloads\voidsworn_test\asset_inventory')
)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Web.Extensions
$json = New-Object System.Web.Script.Serialization.JavaScriptSerializer
$json.MaxJsonLength = [int]::MaxValue
$json.RecursionLimit = 200

if (-not (Test-Path -LiteralPath $Src -PathType Container)) {
    Write-Host "INVENTORY FAIL no build folder at $Src"
    exit 1
}
$root = (Resolve-Path -LiteralPath $Src).Path.TrimEnd('\')
$outFull = [System.IO.Path]::GetFullPath($OutDir).TrimEnd('\')
if (($outFull + '\').StartsWith($root + '\', [System.StringComparison]::OrdinalIgnoreCase)) {
    Write-Host "INVENTORY FAIL the out folder $outFull is inside the build folder; this listing never writes there"
    exit 2
}
$exts = @('.glb', '.png', '.jpg', '.jpeg', '.webp', '.ktx2', '.scn')

function Open-Read([string]$p) {
    return [System.IO.File]::Open($p, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
}

function Read-At($fs, [long]$offset, [int]$n) {
    $buf = New-Object byte[] $n
    [void]$fs.Seek($offset, [System.IO.SeekOrigin]::Begin)
    $got = $fs.Read($buf, 0, $n)
    if ($got -lt $n) { $buf = $buf[0..([Math]::Max(0, $got - 1))]; if ($got -eq 0) { $buf = @() } }
    return ,$buf
}

function To-Hex($bytes) {
    return (($bytes | ForEach-Object { $_.ToString('x2') }) -join '')
}

function Sha256-Of([string]$p) {
    $sha = [System.Security.Cryptography.SHA256]::Create()
    $fs = Open-Read $p
    try { return (To-Hex $sha.ComputeHash($fs)) } finally { $fs.Dispose(); $sha.Dispose() }
}

# the glb's JSON chunk, cut to what the ledger reads (materials, textures, images); an embedded image gets its first bytes
function Glb-Info([string]$p) {
    $fs = Open-Read $p
    try {
        $h = Read-At $fs 0 20
        if ($h.Length -lt 20 -or [System.Text.Encoding]::ASCII.GetString($h, 0, 4) -ne 'glTF') { return $null }
        $len0 = [BitConverter]::ToUInt32($h, 12)
        $text = [System.Text.Encoding]::UTF8.GetString((Read-At $fs 20 ([int]$len0)))
        $g = $json.DeserializeObject($text)
        $binStart = 20 + [long]$len0 + 8
        $out = @{}
        foreach ($k in @('materials', 'textures', 'images', 'extensionsUsed')) { if ($g.ContainsKey($k)) { $out[$k] = $g[$k] } }
        if ($out.ContainsKey('images') -and $g.ContainsKey('bufferViews')) {
            foreach ($im in $out['images']) {
                if ($im.ContainsKey('bufferView')) {
                    $bv = $g['bufferViews'][[int]$im['bufferView']]
                    $off = 0; if ($bv.ContainsKey('byteOffset')) { $off = [long]$bv['byteOffset'] }
                    $len = 64; if ($bv.ContainsKey('byteLength') -and [long]$bv['byteLength'] -lt 64) { $len = [int]$bv['byteLength'] }
                    $im['head'] = To-Hex (Read-At $fs ($binStart + $off) $len)
                }
            }
        }
        return $out
    } catch {
        return @{ error = $_.Exception.Message }
    } finally { $fs.Dispose() }
}

$files = New-Object System.Collections.ArrayList
$n = 0
Get-ChildItem -LiteralPath $root -Recurse -File -Force -ErrorAction SilentlyContinue |
    Where-Object { $exts -contains $_.Extension.ToLower() -and $_.FullName -notmatch '\\\.godot\\' } |
    ForEach-Object {
        $rel = $_.FullName.Substring($root.Length + 1).Replace('\', '/')
        $e = @{ path = $rel; bytes = $_.Length; sha256 = ''; head = '' }
        try {
            $e['sha256'] = Sha256-Of $_.FullName
            $fs = Open-Read $_.FullName
            try { $e['head'] = To-Hex (Read-At $fs 0 64) } finally { $fs.Dispose() }
            if ($_.Extension.ToLower() -eq '.glb') { $gi = Glb-Info $_.FullName; if ($gi) { $e['gltf'] = $gi } }
        } catch { $e['error'] = $_.Exception.Message }
        [void]$files.Add($e)
        $n++
        if ($n % 200 -eq 0) { Write-Host "  listed $n files" }
    }

$genMan = $null
$gm = Join-Path $root 'gen\manifest.json'
if (Test-Path -LiteralPath $gm) {
    try { $genMan = $json.DeserializeObject([System.IO.File]::ReadAllText($gm)) } catch { $genMan = @{ error = $_.Exception.Message } }
}

$stamp = Get-Date -Format 'yyyyMMdd_HHmmss'
$doc = @{ tool = 'tools/pc/asset_inventory.ps1 (issue 2405)'; root = $root; made = (Get-Date -Format 's'); count = $files.Count
          files = $files; gen_manifest = $genMan }
try {
    if (-not (Test-Path -LiteralPath $OutDir)) { [void](New-Item -ItemType Directory -Path $OutDir) }
    $out = Join-Path $OutDir "inventory_$stamp.json"
    [System.IO.File]::WriteAllText($out, $json.Serialize($doc), (New-Object System.Text.UTF8Encoding($false)))
} catch {
    Write-Host "INVENTORY FAIL could not write the listing: $($_.Exception.Message)"
    exit 2
}
$bad = @($files | Where-Object { $_.ContainsKey('error') }).Count
$glbs = @($files | Where-Object { $_['path'] -like '*.glb' }).Count
Write-Host "INVENTORY PASS $($files.Count) files ($glbs glb) listed from $root, $bad could not be read"
Write-Host "INVENTORY FILE $out"
exit 0
