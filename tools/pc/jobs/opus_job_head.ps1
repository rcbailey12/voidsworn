# Issue 1303: the PowerShell half of opus_job_head.bat (one shared head for helper PC proof bats). Actions:
#   live <folder>                              exit 0 only when the folder is the selected tools_live version's pc\jobs:
#                                              the head must come from the same installed copy as job_wrap
#   bundle <head folder> <JW_TOOLS> <JW_HASHES> <premerge 0|1>
#                                              after job_wrap init: JW_TOOLS and JW_HASHES must be the selected
#                                              version's pc folder and hashes.txt, and hashes.txt must match tmo.bat,
#                                              run_timeout.ps1 and (unless premerge) this head's .bat and .ps1
#   watchdog <tools pc folder>                 tmo.bat and run_timeout.ps1 must both exist; prints each path and sha256
#   checkout <attempt folder> <name> <sha>     a fresh checkout of one exact commit in <attempt>\<name>, never reused:
#                                              the shared repo-mirror.git (same lock as helper_clone.ps1 and the runners)
#                                              is fetched only when the commit is missing, then `git clone --shared` (the
#                                              checkout borrows the mirror's objects, a .git of a few MB, issue 3180) and a
#                                              detached checkout with gc off; HEAD must equal the pin
#   tracked <repo>                             fails when any tracked file differs from the pinned commit
#   shipcheck <repo> <out file> [codes]        after the ships copy: every gen\manifest.json ship whose glb was copied
#                                              must name a cached scene that exists and a source stamp ("src": time and
#                                              size of the ship, damage and wreck glb, as build_assets.gd source_stamp)
#                                              equal to the copied files. A publish between the two copies fails here.
#                                              Writes the measured hull identity (code, stamp, scene; sorted) to <out
#                                              file>. Every code in [codes] (spaces or commas) must be a matching ship.
#   shiprecord <repo> <out file> <ships source> right after the ships copy: sha256, size and path of every untracked file
#                                              under godot\gen and godot\assets\ships that has the same bytes in the source, so the tail can prove a copy unchanged even
#                                              after a later publish moves the shared build on (issue 1497)
#   hashes <out file>                          sha256 of Ryan's real battle_opts.json and board_look.cfg
#   dropwait [<attempt folder>] [dry]          the tail starts it in a hidden window (issue 1396), the attempt in
#                                              OJ_DROPWAIT_ATTEMPT: for a passed attempt, asks origin for its relay branch
#                                              every 5 minutes for up to 12 hours, then under the job lease, the issue lock
#                                              and the janitor's checks runs dropcheckouts' proof and drop for this attempt
#                                              only; dry looks once and takes, writes, fetches and removes nothing
#   dropcheckouts <attempt folder> [<relay branch> <tree folder>]
#                                              the tail, and the Board right after it relays the results (with the branch
#                                              and the tree folder that holds the attempt, written to the attempt's
#                                              relay_receipt.txt): removes the
#                                              pinned checkouts of this attempt only (earlier attempts go through their
#                                              own relay waiter or the janitor; review of PR 1644), only when its done.txt says
#                                              PASS and a board/pc-out branch on origin (issue 1535: relay_receipt.txt,
#                                              else relay_found.txt, else the attempt's relay_branch.txt, else
#                                              board/pc-out-<job>) whose tree holds
#                                              every file of its out_* folders at <tree folder>/out_<name>/<path> with the
#                                              same bytes (the mirror is fetched when it does not). A failed or
#                                              unfinished attempt is never touched here (the janitor's rules cover it).
#                                              Only folders listed in that attempt's checkouts.txt by this head's checkout
#                                              step, directly in an attempt folder voidsworn_test\<job>\out_*, that are
#                                              plain folders whose .git\HEAD still names the listed pin, whose local
#                                              branches are all in the mirror, with no stash and nothing staged. Files that
#                                              are not proven rebuildable (Get-KeptWork: the import cache, a ships copy
#                                              matching its copy-time record or the shared build, a byte copy of a tracked
#                                              file, or a sidecar of one of those) are saved first (Save-Leftovers:
#                                              working-file changes as changes.patch, other files copied and read back by
#                                              sha256) into <attempt>\out_<name>\checkout_leftovers, at most 200 MB; more
#                                              than that, a staged change or a nested repo keeps the checkout. Links are
#                                              removed as links, never followed. out_*, the logs and every other file stay.
#                                              The Board's PC pause (gpu_go.txt) removes nothing. A refusal is logged and
#                                              never fails the job. Ends with the GB freed and C: free.
#   dropcache <ship job folder>                ship_job.bat after a PASS: removes only <job>\repo\godot\.godot, Godot's
#                                              import cache (rebuilt by the next import); the clone stays for the publish
#   droprepo <ship job folder> <commit> <code> [<relay branch> <tree folder>]
#                                              publish_ship.bat after a published PASS, or the Board: removes the job's own clone
#                                              <job>\repo when HEAD is <commit>, every file in <job>\out is relayed
#                                              (<job>\out\relay_receipt.txt, as above, the tree folder holding out's files),
#                                              every local branch and HEAD is in the shared mirror (or is a merge of
#                                              commits that are), there is no stash or staged change, and
#                                              its files are rebuildable or saved first as above into
#                                              <job>\out\checkout_leftovers_repo (installed files under
#                                              godot\assets\ships\<code> that match the job's collected export count as
#                                              rebuildable). The job's out\, the publish folder and build\godot stay.
#   relayfind <attempt folder>|all [dry]       issue 1695: for a passed attempt that still lists checkouts and whose own
#                                              relay place does not prove, with no relay_receipt.txt or relay_found.txt,
#                                              finds the board/pc-out-* folder in the shared mirror that holds all its
#                                              result files byte for byte and writes it as a new relay_found.txt (issue
#                                              1739: beside a relay_branch.txt the head wrote at init, never over it). Writes
#                                              nothing else, removes nothing; dry writes and fetches nothing
#   survey                                     read only: every job attempt and ship clone under voidsworn_test with its
#                                              size and what the rules above would do with it. Deletes nothing.
#   shipsnapshot <attempt> <source> [codes]    issue 3504: snapshot the installed ship set once into <attempt>\ships_snapshot
#                                              with ships_snapshot_hashes.txt (sha256 list) and ships_snapshot_identity.txt,
#                                              verifying every copied hull against gen\manifest.json (fails closed on mid-copy publish).
#   shipverify <repo> <hashes> <snap id> <side id>
#                                              issue 3504: verify a checkout's hull identity and untracked ship files match
#                                              the job's frozen snapshot hash list and identity.
#   dropships <attempt folder>                 issue 3504: remove <attempt>\ships_snapshot after marker and hash-list proof,
#                                              keeping ships_snapshot_hashes.txt and ships_snapshot_identity.txt.
#   diskcheck <attempt> <checkout name>        issue 3504: check free disk space before creating a second checkout.
# Nothing else is deleted. Test settings (helper_clone's): PC_TEST_HELPER=1, PC_TEST_HELPER_VT, PC_TEST_SOURCE, PC_TEST_REALU.
param([Parameter(Mandatory)][ValidateSet('disk_guard', 'disk_release', 'live', 'bundle', 'watchdog', 'checkpin', 'provenance', 'checkout', 'diskcheck', 'tracked', 'shipcheck', 'shipsnapshot', 'shipverify', 'dropships', 'hashes', 'shiprecord', 'dropcheckouts', 'dropwait', 'dropjobs', 'relayfind', 'dropcache', 'droprepo', 'survey', 'slot', 'slotcompare', 'slothold', 'slotrelease', 'slotcheck', 'slotdropcache', 'slotrehabilitate', 'slotqueuecheck', 'slotqueuesweep', 'slotqueueheal', 'slotqueuefailed', 'slotleftovertrim', 'slotquarantinetrim', 'slotgpuend', 'worldcache', 'slotpayloads', 'slotwrite', 'slotimport', 'attemptimport')][string]$Action,
      [string]$A = '', [string]$B = '', [string]$C = '', [string]$D = '', [string]$Folder = '', [scriptblock]$PrepareSlot,
      [string[]]$Paths, [string[]]$Evidence)
. (Join-Path (Split-Path -Parent $PSScriptRoot) 'runner_common.ps1') publication-library
$ErrorActionPreference = 'Stop'
# Git emits the relay tree paths and manifest as UTF-8, even under Windows PowerShell 5.1.
try { [Console]::OutputEncoding = New-Object Text.UTF8Encoding($false) } catch { }
# Issue 1739: sizes say what removal really frees (a hard link shared outside a checkout frees nothing). Optional.
$diskSpaceHelpers = Join-Path (Split-Path -Parent $PSScriptRoot) 'disk_space.ps1'
if (Test-Path -LiteralPath $diskSpaceHelpers) { . $diskSpaceHelpers }
$payloadHelpers = Join-Path $PSScriptRoot 'slot_payloads.ps1'
if (Test-Path -LiteralPath $payloadHelpers) { . $payloadHelpers }
$test = [bool]$env:PC_TEST_HELPER
$unix = $PSVersionTable.Platform -eq 'Unix'
$sep = [IO.Path]::DirectorySeparatorChar
if ($test) { $vt = $env:PC_TEST_HELPER_VT } else { $vt = Join-Path (Join-Path $env:USERPROFILE 'Downloads') 'voidsworn_test' }
$vt = [IO.Path]::GetFullPath($vt).TrimEnd('\', '/')
$mirror = Join-Path $vt 'repo-mirror.git'
$source = 'https://github.com/rcbailey12/voidsworn'
if ($test -or ($env:PC_RUNNER_TEST -and $env:PC_TEST_SOURCE)) { $source = $env:PC_TEST_SOURCE }
# Issue 1657 (Ryan, Nov 22 2026): PC results go to the private relay repo, not the main repo. Its own bare mirror (a
# mirror fetch of one remote prunes every ref the other lacks, so the two cannot share one). A receipt names it as
# relay/pc-out-<job>: branch pc-out-<job> of voidsworn-relay. Older board/pc-out-* receipts on the main repo still count.
# Ryan, Dec 7 2026: voidsworn-relay hit GitHub's size quota, so new relays go to voidsworn-relay-2 and their receipts say
# relay2/pc-out-<job> (its own mirror, relay2-mirror.git). Every relay/ receipt keeps proving against voidsworn-relay.
$relayMirror = Join-Path $vt 'relay-mirror.git'
$relaySource = 'https://github.com/rcbailey12/voidsworn-relay'
if ($test -or ($env:PC_RUNNER_TEST -and $env:PC_TEST_RELAY_SOURCE)) { $relaySource = $env:PC_TEST_RELAY_SOURCE }
$relay2Mirror = Join-Path $vt 'relay2-mirror.git'
$relay2Source = 'https://github.com/rcbailey12/voidsworn-relay-2'
if ($test -or ($env:PC_RUNNER_TEST -and $env:PC_TEST_RELAY2_SOURCE)) { $relay2Source = $env:PC_TEST_RELAY2_SOURCE }
$relayPattern = '(?:board|relay2?)/pc-out-[A-Za-z0-9._-]+'
function Test-PreparedToolsVersionValue([string]$Version) {
  return ([bool]$Version -and $Version -cmatch '\A[A-Za-z0-9][A-Za-z0-9._-]*\z' -and -not $Version.EndsWith('.') -and -not $Version.Contains('..'))
}
function Read-VerifiedToolsLiveBundle([string]$Version) {
  if (-not $Version) { throw 'PC_PREPARED_TOOLS_VERSION is not set; refusing to drift to tools_live/current.txt' }
  if (-not (Test-PreparedToolsVersionValue $Version)) { throw "invalid PC_PREPARED_TOOLS_VERSION: $Version" }
  $live = Join-Path $vt 'tools_live'
  $verDir = Join-Path $live $Version
  $pcDir = Join-Path $verDir 'pc'
  $hashFile = Join-Path $verDir 'hashes.txt'
  foreach ($p in @($live, $verDir, $pcDir)) {
    $item = Get-Item -LiteralPath $p -Force -ErrorAction SilentlyContinue
    if ($item -isnot [IO.DirectoryInfo] -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
      throw "verified tools_live version folder is missing or linked: $p"
    }
  }
  $hfItem = Get-Item -LiteralPath $hashFile -Force -ErrorAction SilentlyContinue
  if ($hfItem -isnot [IO.FileInfo] -or ($hfItem.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
    throw "tools_live hashes.txt is missing or linked: $hashFile"
  }
  $listed = [Collections.Generic.Dictionary[string,string]]::new([StringComparer]::OrdinalIgnoreCase)
  foreach ($line in [IO.File]::ReadAllLines($hashFile)) {
    if (-not $line.Trim()) { continue }
    if ($line -cnotmatch '\A([0-9a-f]{64})  (\S+)\z') { throw "invalid hashes.txt line in $hashFile" }
    $listed[$Matches[2].Replace('/', '\')] = $Matches[1]
  }
  foreach ($req in @('tmo.bat', 'run_timeout.ps1', 'jobs\opus_job_head.bat', 'jobs\opus_job_head.ps1')) {
    if (-not $listed.ContainsKey($req)) { throw "hashes.txt in tools_live/$Version does not list $req" }
  }
  foreach ($rel in $listed.Keys) {
    $targetFile = Join-Path $pcDir $rel.Replace('\', $sep)
    $fItem = Get-Item -LiteralPath $targetFile -Force -ErrorAction SilentlyContinue
    if ($fItem -isnot [IO.FileInfo] -or ($fItem.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
      throw "hashed tools file missing or linked: $targetFile"
    }
    if ((Hash $targetFile) -cne $listed[$rel]) {
      throw "hashed tools file mismatch in tools_live/$Version`: $rel"
    }
  }
  return @{ Version = $Version; HashesSha = (Hash $hashFile); VerifiedFiles = $listed.Count }
}
function Normalize-Hex40Sha([string]$Sha) {
  if ($null -eq $Sha) { return '' }
  return $Sha.Trim().ToLowerInvariant()
}
function Write-WrapperProvenanceFile([string]$ReceiptPath, [string]$GameSha, [string]$Label, [string]$ToolsSource = 'PC_PREPARED_TOOLS_VERSION') {
  $GameSha = Normalize-Hex40Sha $GameSha
  if ($GameSha -cnotmatch '\A[0-9a-f]{40}\z') {
    throw "provenance stamp requires a 40-hex game SHA, got: '$GameSha'"
  }
  $bundle = Read-VerifiedToolsLiveBundle $env:PC_PREPARED_TOOLS_VERSION
  $fullReceipt = [IO.Path]::GetFullPath($ReceiptPath)
  $parentDir = Split-Path -Parent $fullReceipt
  if (-not [IO.Directory]::Exists($parentDir)) { $null = [IO.Directory]::CreateDirectory($parentDir) }
  $pItem = Get-Item -LiteralPath $parentDir -Force
  if ($pItem.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw "provenance receipt folder is linked: $parentDir" }
  $existingReceipt = Get-Item -LiteralPath $fullReceipt -Force -ErrorAction SilentlyContinue
  if ($existingReceipt -and ($existingReceipt.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
    throw "provenance receipt path is linked: $fullReceipt"
  }
  $roleName = if ($Label) { $Label } else { 'default' }
  $payload = [ordered]@{
    schema = 'voidsworn-wrapper-provenance-v1'
    tools_version = $bundle.Version
    tools_source = $(if ($ToolsSource) { $ToolsSource } else { 'PC_PREPARED_TOOLS_VERSION' })
    tools_hashes_sha256 = $bundle.HashesSha
    verified_files = $bundle.VerifiedFiles
    game_sha = $GameSha
    label = $Label
    checkouts = @(
      [ordered]@{
        role = $roleName
        game_sha = $GameSha
      }
    )
    drift_policy = 'pinned-no-latest-fallback'
    stamped_utc = [DateTime]::UtcNow.ToString('o')
  }
  $utf8NoBom = New-Object Text.UTF8Encoding($false)
  [IO.File]::WriteAllText($fullReceipt, (($payload | ConvertTo-Json -Depth 5) + "`n"), $utf8NoBom)
  return $payload
}
function Read-VerifiedWrapperProvenanceReceipt([string]$ReceiptPath, $Bundle) {
  $fullReceipt = [IO.Path]::GetFullPath($ReceiptPath)
  $rItem = Get-Item -LiteralPath $fullReceipt -Force -ErrorAction SilentlyContinue
  if ($rItem -isnot [IO.FileInfo] -or ($rItem.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
    throw "provenance receipt is missing or linked: $fullReceipt"
  }
  $doc = ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($fullReceipt))
  if ($doc.schema -cne 'voidsworn-wrapper-provenance-v1') { throw "unexpected provenance schema: $($doc.schema)" }
  if ($doc.tools_version -cne $Bundle.Version) {
    throw "tools_live version drifted: receipt pinned $($doc.tools_version), active PC_PREPARED_TOOLS_VERSION is $($Bundle.Version)"
  }
  if ($doc.tools_hashes_sha256 -cne $Bundle.HashesSha) {
    throw "tools_live/$($Bundle.Version) hashes.txt changed since provenance stamp"
  }
  if (-not $doc.game_sha -or $doc.game_sha -cnotmatch '\A[0-9a-f]{40}\z') {
    throw "provenance receipt is missing a valid 40-hex game_sha: '$($doc.game_sha)'"
  }
  $entries = [Collections.Generic.List[object]]::new()
  $seenRoles = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
  if ($doc.PSObject.Properties['checkouts'] -and $null -ne $doc.checkouts) {
    $raw = @($doc.checkouts)
    if (-not $raw.Count) { throw 'provenance receipt checkouts list is empty' }
    foreach ($entry in $raw) {
      if (-not $entry.role -or -not $entry.game_sha -or $entry.game_sha -cnotmatch '\A[0-9a-f]{40}\z') {
        throw "provenance receipt has invalid checkout binding for role '$($entry.role)': '$($entry.game_sha)'"
      }
      if (-not $seenRoles.Add([string]$entry.role)) {
        throw "provenance receipt has duplicate checkout role '$($entry.role)'"
      }
      $entries.Add([ordered]@{ role = [string]$entry.role; game_sha = [string]$entry.game_sha })
    }
    if ($entries[0].game_sha -cne $doc.game_sha) {
      throw "provenance receipt primary game_sha ($($doc.game_sha)) disagrees with first checkout binding ($($entries[0].game_sha))"
    }
  } else {
    $firstRole = if ($doc.PSObject.Properties['label'] -and $doc.label) { [string]$doc.label } else { 'default' }
    $entries.Add([ordered]@{ role = $firstRole; game_sha = [string]$doc.game_sha })
  }
  return @{ Doc = $doc; Entries = $entries }
}
function Resolve-AttemptProvenancePlan([string]$AttemptDir, [string]$GameSha, [string]$Label) {
  $GameSha = Normalize-Hex40Sha $GameSha
  if ($GameSha -cnotmatch '\A[0-9a-f]{40}\z') { return $null }
  $receiptPath = Join-Path $AttemptDir 'tools_provenance.json'
  $requirePin = ($env:OJ_REQUIRE_PREPARED_TOOLS -eq '1')
  $ver = $env:PC_PREPARED_TOOLS_VERSION
  if (-not $ver) {
    if ($requirePin) {
      throw 'PC_PREPARED_TOOLS_VERSION is required to stamp attempt provenance when OJ_REQUIRE_PREPARED_TOOLS=1'
    }
    return $null
  }
  if (-not (Test-PreparedToolsVersionValue $ver)) { throw "invalid PC_PREPARED_TOOLS_VERSION: $ver" }
  $verDir = Join-Path (Join-Path $vt 'tools_live') $ver
  $pcDir = Join-Path $verDir 'pc'
  $hashFile = Join-Path $verDir 'hashes.txt'
  if (-not $requirePin -and (-not [IO.File]::Exists($hashFile) -or -not [IO.Directory]::Exists($pcDir))) {
    $note = if ([IO.File]::Exists($hashFile) -and -not [IO.Directory]::Exists($pcDir)) {
      "provenance: skipped implicit stamp for tools_live/$ver (no pc/ bundle; OJ_REQUIRE_PREPARED_TOOLS not set)"
    } else { '' }
    return @{ Mode = 'skip'; Note = $note }
  }
  $bundle = Read-VerifiedToolsLiveBundle $ver
  $roleName = if ($Label) { $Label } else { 'default' }
  if (-not [IO.File]::Exists($receiptPath)) {
    return @{ Mode = 'create'; ReceiptPath = $receiptPath; Bundle = $bundle; Role = $roleName; GameSha = $GameSha; Label = $Label }
  }
  $verified = Read-VerifiedWrapperProvenanceReceipt $receiptPath $bundle
  foreach ($entry in $verified.Entries) {
    if ($entry.role -ieq $roleName) {
      if ($entry.game_sha -cne $GameSha) {
        throw "provenance checkout role '$roleName' mismatch: receipt already bound $($entry.game_sha), refusing $GameSha"
      }
      return @{ Mode = 'match'; ReceiptPath = $receiptPath; Bundle = $bundle; Role = $roleName; GameSha = $GameSha; Verified = $verified }
    }
  }
  return @{ Mode = 'append'; ReceiptPath = $receiptPath; Bundle = $bundle; Role = $roleName; GameSha = $GameSha; Label = $Label; Verified = $verified }
}
function Assert-AttemptProvenanceReady([string]$AttemptDir, [string]$GameSha, [string]$Label) {
  $null = Resolve-AttemptProvenancePlan $AttemptDir $GameSha $Label
}
function Bind-AttemptProvenanceIfPinned([string]$AttemptDir, [string]$GameSha, [string]$Label) {
  $plan = Resolve-AttemptProvenancePlan $AttemptDir $GameSha $Label
  if ($null -eq $plan -or $plan.Mode -eq 'match') { return }
  if ($plan.Mode -eq 'skip') {
    if ($plan.Note) { Write-Output $plan.Note }
    return
  }
  $src = if ($env:OJ_TOOLS_SOURCE) { $env:OJ_TOOLS_SOURCE } else { 'PC_PREPARED_TOOLS_VERSION' }
  if ($plan.Mode -eq 'create') {
    $null = Write-WrapperProvenanceFile $plan.ReceiptPath $plan.GameSha $Label $src
    return
  }
  $doc = $plan.Verified.Doc
  $entries = $plan.Verified.Entries
  $entries.Add([ordered]@{ role = $plan.Role; game_sha = $plan.GameSha })
  $updated = [ordered]@{
    schema = 'voidsworn-wrapper-provenance-v1'
    tools_version = $plan.Bundle.Version
    tools_source = $(if ($doc.PSObject.Properties['tools_source'] -and $doc.tools_source) { [string]$doc.tools_source } else { $src })
    tools_hashes_sha256 = $plan.Bundle.HashesSha
    verified_files = $plan.Bundle.VerifiedFiles
    game_sha = [string]$doc.game_sha
    label = $(if ($doc.PSObject.Properties['label'] -and $doc.label) { [string]$doc.label } else { $plan.Role })
    checkouts = @($entries)
    drift_policy = 'pinned-no-latest-fallback'
    stamped_utc = $(if ($doc.PSObject.Properties['stamped_utc'] -and $doc.stamped_utc) { [string]$doc.stamped_utc } else { [DateTime]::UtcNow.ToString('o') })
  }
  $utf8NoBom = New-Object Text.UTF8Encoding($false)
  [IO.File]::WriteAllText($plan.ReceiptPath, (($updated | ConvertTo-Json -Depth 5) + "`n"), $utf8NoBom)
}
function Get-RelayRepo($ref) {
  # Which repo and mirror hold a receipt's branch: @{ Mirror; Source; Ref (the branch name in that repo) }.
  if ($ref -like 'relay2/*') { return @{ Mirror = $relay2Mirror; Source = $relay2Source; Ref = $ref.Substring(7); Lock = $relay2Mirror + '.lock'; Second = $true } }
  if ($ref -like 'relay/*') { return @{ Mirror = $relayMirror; Source = $relaySource; Ref = $ref.Substring(6); Lock = $relayMirror + '.lock' } }
  return @{ Mirror = $mirror; Source = $source; Ref = $ref; Lock = $mirror + '.lock' }
}
function Lock-RelayMirror([switch]$Second) {
  # The relay mirror's writers' lock, held with Lock-Mirror from a removal's proof through its delete (Artoo on PR 1592).
  # A caller with its own end (the relay waiter, PR 1644) waits no longer than that. -Second: voidsworn-relay-2's mirror.
  $lock = $null; $deadline = [DateTime]::UtcNow.AddMinutes(30)
  if ($script:waitUntil -and $script:waitUntil -lt $deadline) { $deadline = $script:waitUntil }
  $path = $(if ($Second) { $relay2Mirror } else { $relayMirror }) + '.lock'
  while (-not $lock) {
    try { $lock = [IO.File]::Open($path, 'OpenOrCreate', 'ReadWrite', 'None') }
    catch [IO.IOException] { if ([DateTime]::UtcNow -ge $deadline) { throw 'relay repo copy stayed locked for 30 minutes' }; Start-Sleep -Milliseconds 500 }
  }
  return $lock
}
function Update-RelayMirror($branch, [switch]$Second) {
  # The relay repo's own mirror: made on first use, fetched under its own lock. Never touches the shared repo mirror.
  # Issue 3192: only the one branch a proof needs (fetching every branch grew the PC's relay mirror to 121 GB).
  # -Second: voidsworn-relay-2 and its own mirror and lock ($script:relay2Lock), the same way.
  $relayMirror = if ($Second) { $relay2Mirror } else { $script:relayMirror }
  $relaySource = if ($Second) { $relay2Source } else { $script:relaySource }
  if (-not $relaySource) { return }
  # A removal already holds the lock ($script:relayLock): make and fetch the mirror under it (the first relay proof of a
  # PC happens inside a removal, so the mirror must be made there too). Otherwise take the lock for this fetch only.
  $lock = $null
  $held = if ($Second) { $script:relay2Lock } else { $script:relayLock }
  if (-not $held) { $lock = Lock-RelayMirror -Second:$Second }
  try {
    if (-not (Test-Path -LiteralPath (Join-Path $relayMirror 'HEAD'))) {
      Run-Git init -q --bare $relayMirror | Out-Null
      Run-Git --git-dir $relayMirror remote add --mirror=fetch origin $relaySource | Out-Null
    }
    if ((Run-Git --git-dir $relayMirror config --get remote.origin.url) -ne $relaySource) { throw 'relay repo copy has an unexpected origin' }
    if ($branch -cnotmatch '\Apc-out-[A-Za-z0-9._-]+\z') { throw "not a relay branch: $branch" }
    $ref = "refs/heads/$branch"
    $remote = @(Run-Git ls-remote $relaySource $ref) | Where-Object { "$_" -cmatch "\A[0-9a-f]{40}\t$([regex]::Escape($ref))\z" }
    if ($remote) {
      Run-Git --git-dir $relayMirror -c http.lowSpeedLimit=1000 -c http.lowSpeedTime=60 fetch -q --no-auto-maintenance --no-tags --refmap= origin "+${ref}:$ref" | Out-Null
    } else {
      # As the old all-branch fetch --prune did: a branch gone from GitHub proves nothing here.
      $ErrorActionPreference = 'Continue'
      $null = & $gitExe --git-dir $relayMirror rev-parse --verify -q $ref 2>$null
      $local = $LASTEXITCODE -eq 0; $ErrorActionPreference = 'Stop'
      if ($local) { Run-Git --git-dir $relayMirror update-ref -d $ref | Out-Null }
    }
  } finally { if ($lock) { $lock.Dispose() } }
}
$gitExe = 'git.exe'; if ($unix) { $gitExe = @(Get-Command git -CommandType Application)[0].Source }
function Run-Git {
  Invoke-CheckedPCGit $gitExe $args
}
function Hash($path) { (Get-FileHash -Algorithm SHA256 -LiteralPath $path).Hash.ToLowerInvariant() }
function Get-JobToolsPc {
  $live = Join-Path $vt 'tools_live'
  $version = $env:PC_PREPARED_TOOLS_VERSION
  if (-not $version) {
    $file = Join-Path $live 'current.txt'
    if (-not (Test-Path -LiteralPath $file -PathType Leaf)) { throw "no $file" }
    $version = ([IO.File]::ReadAllText($file)).Trim()
  }
  if ($version -notmatch '\A[A-Za-z0-9][A-Za-z0-9._-]*\z' -or $version.EndsWith('.')) { throw "invalid tools_live version: $version" }
  return [IO.Path]::GetFullPath((Join-Path (Join-Path $live $version) 'pc')).TrimEnd('\', '/')
}

function Test-Paused {
  # The Board's PC pause line (RULEBOOK 3.11), as scratch_done.ps1 reads it. Tests point PC_CLEANUP_PAUSE_FILE at a fixture.
  $flag = if ($test -and $env:PC_CLEANUP_PAUSE_FILE) { $env:PC_CLEANUP_PAUSE_FILE } else { Join-Path $vt 'gpu_go.txt' }
  if (-not (Test-Path -LiteralPath $flag -PathType Leaf)) { return $false }
  return [string](Get-Content -LiteralPath $flag -TotalCount 1) -match '^GPU not cleared: paused by the Board\b'
}
function Get-KeptWork($repo, $src, $rec, $codeDir, $export) {
  # Every tracked change (staged or not) and every untracked or ignored path that is not proven rebuildable:
  #  - godot/.godot/ (Godot's import cache and editor state);
  #  - a file under godot/gen/ or godot/assets/ships/ whose sha256 matches the ships step's copy-time record ($rec,
  #    issue 1497: a publish later in the night moves the shared build on, and 70 copied ship files then failed the
  #    old live-source check in opus1457main1) or its ships source copy now ($src, the LB_SHIPS the ships step recorded);
  #  - a file under $codeDir (godot/assets/ships/<code>/, ship clones only) byte for byte the same as the file of that
  #    name in the job's collected export ($export), tracked or not;
  #  - a byte copy of a file the pin tracks (the probe copies in godot/bench);
  #  - a generated .import or .uid sidecar whose own file is tracked or proven above.
  # Anything else, such as a new or changed ship file a job wrote, is listed (Artoo, PR 1326); the caller saves it
  # before any removal (Save-Leftovers) or keeps the checkout.
  $ErrorActionPreference = 'Continue'
  if ($null -eq $rec) { $rec = @{} }
  $raw = (& $gitExe --no-optional-locks -C $repo -c core.quotepath=false status --porcelain=v1 -z --no-renames --untracked-files=all --ignored=traditional 2>$null) -join "`n"
  if ($LASTEXITCODE -ne 0) { return @('git status failed') }
  $keep = @(); $copies = @(); $sidecars = @(); $proven = @{}
  foreach ($e in ($raw -split "`0")) {
    if ($e.Length -lt 4) { continue }
    $code = $e.Substring(0, 2); $rel = $e.Substring(3)
    # The index can hold bytes no patch of the working files shows (Artoo on PR 1498). Classify it separately.
    if ($code[0] -ne ' ' -and $code -ne '??' -and $code -ne '!!') { $keep += "staged: $rel"; continue }
    $mineFile = { $m = Get-Item -LiteralPath (Join-Path $repo $rel.Replace('/', $sep)) -Force -ErrorAction SilentlyContinue
      if ($m -is [IO.FileInfo] -and -not ($m.Attributes -band [IO.FileAttributes]::ReparsePoint)) { $m } else { $null } }
    if ($codeDir -and $export -and $rel.StartsWith($codeDir, [StringComparison]::Ordinal) -and -not $rel.Substring($codeDir.Length).Contains('/')) {
      # an installed file of this ship: proven when the job's collected export holds the same bytes
      $mine = & $mineFile
      $theirs = Get-Item -LiteralPath (Join-Path $export $rel.Substring($codeDir.Length)) -Force -ErrorAction SilentlyContinue
      if ($mine -and $theirs -is [IO.FileInfo] -and $mine.Length -eq $theirs.Length) {
        $same = $false
        try { $same = (Hash $mine.FullName) -eq (Hash $theirs.FullName) } catch { $same = $false }
        if ($same) { $proven[$rel] = $true; continue }
      }
    }
    if ($code -ne '??' -and $code -ne '!!') { $keep += "changed: $rel"; continue }
    if ($rel.StartsWith('godot/.godot/', [StringComparison]::Ordinal)) { continue }
    if ($rel.EndsWith('/')) { $keep += "new: $rel"; continue }
    if ($rel -cmatch '\.(?:import|uid)\z') { $sidecars += $rel; continue }
    $from = $null; $shipCopy = $false
    foreach ($pre in 'gen/', 'assets/ships/') {
      if ($rel.StartsWith('godot/' + $pre, [StringComparison]::Ordinal)) {
        $shipCopy = $true
        if ($src) { $from = Join-Path $src ($rel.Substring(6).Replace('/', $sep)) }
      }
    }
    if ($shipCopy) {
      $mine = & $mineFile
      if ($mine) {
        # Size alone never proves it: the bytes must match (a same-size, same-time replacement is work). A hash that
        # cannot be read proves nothing.
        $h = $null
        try { $h = Hash $mine.FullName } catch { $h = $null }
        if ($h -and $rec.ContainsKey($rel) -and $rec[$rel] -eq $h) { $proven[$rel] = $true; continue }
        if ($h -and $from) {
          $theirs = Get-Item -LiteralPath $from -Force -ErrorAction SilentlyContinue
          $same = $false
          if ($theirs -is [IO.FileInfo] -and -not ($theirs.Attributes -band [IO.FileAttributes]::ReparsePoint) -and $mine.Length -eq $theirs.Length) { try { $same = (Hash $theirs.FullName) -eq $h } catch { $same = $false } }
          if ($same) { $proven[$rel] = $true; continue }
        }
      }
    }
    if ($code -eq '??') { $copies += $rel } else { $keep += "new: $rel" }
  }
  $tracked = @{}; $paths = @{}
  foreach ($l in (& $gitExe -C $repo -c core.quotepath=false ls-files -s 2>$null)) {
    if ("$l" -match '\A\d+ ([0-9a-f]{40}) \d+\t(.+)\z') { $tracked[$Matches[1]] = $true; $paths[$Matches[2]] = $true }
  }
  if ($copies.Count) {
    $sums = @($copies | & $gitExe -C $repo hash-object --no-filters --stdin-paths 2>$null)
    for ($i = 0; $i -lt $copies.Count; $i++) {
      if ($i -lt $sums.Count -and $tracked.ContainsKey("$($sums[$i])".Trim())) { $proven[$copies[$i]] = $true } else { $keep += "new: $($copies[$i])" }
    }
  }
  foreach ($rel in $sidecars) {
    $own = $rel -replace '\.(import|uid)\z', ''
    if (-not ($paths.ContainsKey($own) -or $proven.ContainsKey($own))) { $keep += "new: $rel" }
  }
  return $keep
}
function Read-ShipRecord($file, $lastUseHash = '') {
  # shiprecord's lines: "<sha256> <bytes> <path>"; a missing file is an empty record (jobs from before issue 1497)
  $rec = @{}
  if ($file) {
    $item = Get-Item -LiteralPath $file -Force -ErrorAction SilentlyContinue
    if ($item -isnot [IO.FileInfo] -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) { return $rec }
    $lines = [IO.File]::ReadAllLines($item.FullName)
    if ($lastUseHash -and (-not $lines.Count -or $lines[0] -cne "last use $lastUseHash")) { return $rec }
    foreach ($line in $lines) { if ($line -match '\A([0-9a-f]{64}) \d+ (.+)\z') { $rec[$Matches[2]] = $Matches[1] } }
  }
  return $rec
}
function Get-LeftoverCap {
  if (($test -or $env:PC_RUNNER_TEST) -and $env:PC_TEST_LEFTOVER_CAP) { return [long]$env:PC_TEST_LEFTOVER_CAP }
  return [long]200MB
}
function Stop-LeftoverCap($message) {
  $failure = [IO.IOException]::new($message)
  $failure.Data['leftover_cap'] = $true
  throw $failure
}
function Stop-SlotSaveAtDiskFloor($message) {
  $failure = [IO.IOException]::new($message)
  $failure.Data['slot_disk_floor'] = $true
  throw $failure
}
function Write-BoundedSlotPatch($patch, $gitArgs, [long]$budget, $drive, [long]$floorBytes, [string]$Label = 'git diff') {
  # Stream Git's exact bytes. A large binary diff or bundle must not fill the drive before the cap check.
  $start = [Diagnostics.ProcessStartInfo]::new($gitExe)
  $start.Arguments = ($gitArgs | ForEach-Object { '"' + ([regex]::Replace($_, '(\\*)"', '$1$1\"') -replace '(\\+)$', '$1$1') + '"' }) -join ' '
  $start.UseShellExecute = $false; $start.CreateNoWindow = $true
  $start.RedirectStandardOutput = $true; $start.RedirectStandardError = $true
  $out = [IO.File]::Open($patch, 'CreateNew', 'Write', 'None')
  $sha = [Security.Cryptography.SHA256]::Create()
  $proc = $null
  try {
    $proc = [Diagnostics.Process]::Start($start)
    $stderr = $proc.StandardError.ReadToEndAsync()
    $stream = $proc.StandardOutput.BaseStream
    $buf = [byte[]]::new(1MB)
    while (($n = $stream.Read($buf, 0, $buf.Length)) -gt 0) {
      if ($out.Length + $n -gt $budget) { Stop-LeftoverCap "$(Split-Path -Leaf $patch) would exceed the save limit" }
      if ($drive -and (Read-PcFreeBytes $drive) - $n -le $floorBytes) { Stop-SlotSaveAtDiskFloor 'slot patch save would cross the PC disk floor' }
      $out.Write($buf, 0, $n)
      $null = $sha.TransformBlock($buf, 0, $n, $null, 0)
    }
    $proc.WaitForExit()
    if ($proc.ExitCode -ne 0) { throw "$Label failed (exit $($proc.ExitCode)): $($stderr.Result)" }
    $null = $sha.TransformFinalBlock($buf, 0, 0)
    $out.Dispose()
    if ((Hash $patch) -ne [BitConverter]::ToString($sha.Hash).Replace('-', '').ToLowerInvariant()) { throw "patch read-back differs: $patch" }
  } finally {
    $out.Dispose(); $sha.Dispose()
    if ($proc) {
      if (-not $proc.HasExited) { $proc.Kill(); $proc.WaitForExit() }
      $proc.Dispose()
    }
  }
}
function Save-Leftovers($repo, [string[]]$work, $dest, [ref]$slotPatches, [switch]$Stage7Rollback, $Overflow, [long]$ReservedBytes = 0) {
  # Issue 1497: a passing job nearly always leaves a few small files of its own in the checkout (build_info.json, Godot
  # .import sidecars of ship files, probe copies), and keeping 20 GB for them filled C: on Nov 21. Save them with the
  # results, read every copy back, then the checkout can go. Throws (and the checkout stays) on anything it cannot save.
  $changed = @(); $staged = @(); $new = @()
  foreach ($w in $work) {
    if ($w.StartsWith('changed: ')) { $changed += $w.Substring(9) }
    elseif ($slotPatches -and $w.StartsWith('staged: ')) { $staged += $w.Substring(8) }
    elseif ($w.StartsWith('new: ')) {
      $rel = $w.Substring(5)
      if ($rel.EndsWith('/') -or $rel.Contains('..')) { throw "a folder of its own (a nested repo?) or odd path: $rel" }
      $new += $rel
    } else { throw $w }
  }
  $totalCap = if ($Overflow) { $Overflow.Cap } else { Get-LeftoverCap }
  $cap = $totalCap - $ReservedBytes
  if ($cap -lt 0) { Stop-LeftoverCap ("quarantine evidence files total {0} bytes, more than the {1} bytes the save may take" -f $ReservedBytes, $totalCap) }
  $drive = $null; $floorBytes = 0
  $bytes = [long]0; $rollbackBytes = [long]0; $files = @()
  foreach ($rel in $new) {
    $path = if ($slotPatches) { Assert-SlotWritePath $repo $rel } else { Join-Path $repo $rel.Replace('/', $sep) }
    $isRollback = $Stage7Rollback -and (Test-Stage7RollbackPath $rel)
    if ($isRollback) { Assert-NoLinks $path }
    $f = Get-Item -LiteralPath $path -Force -ErrorAction SilentlyContinue
    if ($f -isnot [IO.FileInfo] -or ($f.Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw "not a plain file: $rel" }
    if ($isRollback) { $rollbackBytes += $f.Length }
    else { $bytes += $f.Length }
    $files += $f
  }
  if ($bytes -gt $cap) { Stop-LeftoverCap ("new files total {0} bytes, more than the {1} bytes the save may take" -f ($bytes + $ReservedBytes), $totalCap) }
  if ($rollbackBytes -or $Overflow) {
    $floor = (Get-PcDiskSettings (Join-Path $vt 'work217/runner_settings.txt')).Floor
    $floorBytes = $floor * 1GB
    $drive = New-Object IO.DriveInfo([IO.Path]::GetPathRoot($dest))
    $copyBytes = $bytes + $rollbackBytes
    if ((Read-PcFreeBytes $drive) - $copyBytes -le $floorBytes) { Stop-SlotSaveAtDiskFloor 'leftovers save would cross the PC disk floor' }
  }
  if (Test-Path -LiteralPath $dest) { throw "$dest already exists" }
  Assert-NoLinks $dest
  $null = [IO.Directory]::CreateDirectory($dest)
  Assert-NoLinks $dest
  $list = @("checkout $repo", "HEAD $((Run-Git -C $repo rev-parse HEAD) | Select-Object -Last 1)")
  $diff = @('-C',$repo,'-c','core.quotepath=false','diff','--binary','--no-ext-diff','--no-textconv','--no-color')
  $trackedPaths = @(($staged + $changed) | Select-Object -Unique | ForEach-Object { ':(top,literal)' + $_ })
  if ($staged.Count) {
    # A normal patch can save stage zero, not the three entries of an unresolved path. Leave those to slot recovery.
    $unmerged = @(Run-Git -C $repo ls-files --unmerged | Where-Object { $_ })
    if ($unmerged.Count) { throw 'staged: unresolved index entries cannot be saved as a patch' }
    $patch = Join-Path $dest 'index.patch'
    $indexPaths = @($staged | ForEach-Object { ':(top,literal)' + $_ })
    Write-BoundedSlotPatch $patch ($diff + @('--cached', 'HEAD', '--') + $indexPaths) ($cap - $bytes) $drive $floorBytes
    $indexBytes = (Get-Item -LiteralPath $patch -ErrorAction Stop).Length
    if (-not $indexBytes) { throw 'no staged changes were written to index.patch' }
    $slotPatches.Value += $patch
    $bytes += $indexBytes
    foreach ($rel in $staged) { $list += "staged (in index.patch): $rel" }
    $list += 'Apply index.patch to HEAD first, then changes.patch if nonempty.'
  }
  if ($changed.Count -or $staged.Count) {
    $patch = Join-Path $dest 'changes.patch'
    # With index.patch present, save worktree changes relative to the index, not to HEAD.
    $worktreeDiff = $diff
    if (-not $staged.Count) { $worktreeDiff += 'HEAD' }
    if ($slotPatches) { $worktreeDiff += @('--') + $trackedPaths }
    Write-BoundedSlotPatch $patch $worktreeDiff ($cap - $bytes) $drive $floorBytes
    if (-not (Test-Path -LiteralPath $patch -PathType Leaf)) { throw 'no changes.patch was written' }
    $patchBytes = (Get-Item -LiteralPath $patch).Length
    if ($slotPatches -and $patchBytes) { $slotPatches.Value += $patch }
    $bytes += $patchBytes
    foreach ($rel in $changed) { $list += "changed (in changes.patch): $rel" }
  }
  for ($i = 0; $i -lt $new.Count; $i++) {
    if ($drive -and (Read-PcFreeBytes $drive) - $files[$i].Length -le $floorBytes) { Stop-SlotSaveAtDiskFloor 'leftovers save would cross the PC disk floor' }
    $to = Join-Path (Join-Path $dest 'files') $new[$i].Replace('/', $sep)
    $null = [IO.Directory]::CreateDirectory((Split-Path -Parent $to))
    # Keep the source open against writers for the copy and both hashes.
    $sourceFile = [IO.File]::Open($files[$i].FullName, 'Open', 'Read', 'Read')
    try {
      if ($sourceFile.Length -ne $files[$i].Length) { throw "leftover changed before copying: $($new[$i])" }
      [IO.File]::Copy($files[$i].FullName, $to, $false)
      $h = Hash $files[$i].FullName
      if ((Hash $to) -ne $h) { throw "the saved copy of $($new[$i]) does not read back the same" }
    } finally { $sourceFile.Dispose() }
    $list += "copied $h $($files[$i].Length) $($new[$i])"
  }
  $manifest = [Text.Encoding]::UTF8.GetBytes(($list -join "`r`n") + "`r`n")
  if ($Overflow) {
    if ($bytes + $manifest.Length -gt $cap) { throw 'saved-leftovers manifest would exceed the slot save limit' }
    if ((Read-PcFreeBytes $drive) - $manifest.Length -le $floorBytes) { Stop-SlotSaveAtDiskFloor 'saved-leftovers manifest would cross the PC disk floor' }
  }
  [IO.File]::WriteAllBytes((Join-Path $dest 'leftovers.txt'), $manifest)
  return ("saved {0} changed and {1} new file(s), {2:N1} MB, to {3}" -f ($changed.Count + $staged.Count), $new.Count, (($bytes + $rollbackBytes) / 1MB), $dest)
}
function Remove-LinkSafeTree($root) {
  # scratch_done.ps1's walk: a link is removed as a link and never followed; read-only files (git packs) are cleared first.
  $bytes = [long]0
  $dirs = New-Object 'Collections.Generic.List[string]'
  $pending = New-Object 'Collections.Generic.Stack[IO.DirectoryInfo]'
  $pending.Push((Get-Item -LiteralPath $root -Force))
  while ($pending.Count) {
    $next = $pending.Pop(); $dirs.Add($next.FullName)
    foreach ($entry in @($next.EnumerateFileSystemInfos())) {
      if ($entry.Attributes -band [IO.FileAttributes]::ReparsePoint) {
        if ($entry -is [IO.DirectoryInfo]) { [IO.Directory]::Delete($entry.FullName, $false) } else { [IO.File]::Delete($entry.FullName) }
      } elseif ($entry -is [IO.DirectoryInfo]) { $pending.Push($entry) }
      else {
        $f = $entry.FullName; $len = $entry.Length
        # Only the last link to a file frees its bytes (issue 1739: checkouts share files with the mirror).
        if (Get-Command Get-FileIdentity -ErrorAction SilentlyContinue) { $id = Get-FileIdentity $f; if ($id -and $id.Links -gt 1) { $len = 0 } }
        Invoke-Retry { if ([IO.File]::Exists($f)) { [IO.File]::SetAttributes($f, [IO.FileAttributes]::Normal); [IO.File]::Delete($f) } } $f; $bytes += $len
      }
    }
  }
  for ($i = $dirs.Count - 1; $i -ge 0; $i--) { $d = $dirs[$i]; Invoke-Retry { $di = New-Object IO.DirectoryInfo $d; if ($di.Exists) { if ($di.Attributes -band [IO.FileAttributes]::ReadOnly) { $di.Attributes = $di.Attributes -bxor [IO.FileAttributes]::ReadOnly }; $di.Delete($false) } } $d }
  return $bytes
}
function Invoke-Retry([scriptblock]$act, $what) {
  # A file Defender, the indexer or a read-only survey holds for a moment (Board, AFTERRELAY2 on Nov 21: a pack .idx
  # was denied, then free a minute later): try again with growing waits, about 30 s in all, before giving up.
  $waits = @(250, 500, 1000, 2000, 4000, 8000, 15000)
  if ($env:PC_TEST_HELPER -eq '1' -and $env:PC_TEST_RETRY_MS) { $waits = @($waits | ForEach-Object { [int]$env:PC_TEST_RETRY_MS }) }
  for ($i = 0; ; $i++) {
    try { & $act; return }
    catch {
      if ($i -ge $waits.Count) { throw "$what is still locked after $($waits.Count) retries: $($_.Exception.Message)" }
      [Console]::Error.WriteLine(('still locked, trying again in {0} ms: {1} ({2})' -f $waits[$i], $what, $_.Exception.Message))
      Start-Sleep -Milliseconds $waits[$i]
    }
  }
}
function Remove-Owned($path, [switch]$InPlace, [string]$Commit = '') {
  # The one place this file removes anything: a folder the callers have checked is the job's own leftover. A checkout or
  # ship clone (-Commit: the pin or published commit its checks proved) is first recorded in its parent's removing.txt
  # ("<name>.removing <commit>"), then renamed whole to <name>.removing (one step; a lock there keeps it whole and the
  # next run checks it again), then removed. If a file stays locked past the retries, that recorded folder is what is
  # left, and the next run of the same step finishes it (Complete-Removing). -InPlace (the import cache) skips the
  # rename: a cache may go part way.
  if (Test-Paused) { throw 'the Board PC pause is active' }
  if ($InPlace) { return (Remove-LinkSafeTree $path) }
  if ($Commit -notmatch '\A[0-9a-f]{40}\z') { throw 'a removal needs the commit its checks proved' }
  $full = $path.TrimEnd('\', '/')
  $tomb = $full + '.removing'
  if (Test-Path -LiteralPath $tomb) { throw "$tomb already exists" }
  $record = Join-Path (Split-Path -Parent $full) 'removing.txt'
  [IO.File]::AppendAllText($record, ('{0}.removing {1}' -f (Split-Path -Leaf $full), $Commit) + "`r`n")
  try { Invoke-Retry { [IO.Directory]::Move($full, $tomb) } $full }
  catch { throw "nothing removed: $($_.Exception.Message)" }
  try { $bytes = Remove-LinkSafeTree $tomb }
  catch { throw "partly removed; the rest is $tomb, which the next run finishes ($($_.Exception.Message))" }
  Set-RemovingRecord $record (Split-Path -Leaf $tomb)
  return $bytes
}
function Set-RemovingRecord($record, $done) {
  # Drop the finished name from removing.txt (and the file when nothing is left in it).
  if (-not (Test-Path -LiteralPath $record -PathType Leaf)) { return }
  $keep = @([IO.File]::ReadAllLines($record) | Where-Object { $_.Trim() -and ($_ -split ' ')[0] -cne $done })
  if ($keep.Count) { [IO.File]::WriteAllLines($record, [string[]]$keep) } else { [IO.File]::Delete($record) }
}
function Complete-Removing($folder, [string[]]$names, $pins = $null) {
  # Finish only removals this file recorded itself (Artoo on PR 1498: a .removing suffix alone is no proof): a
  # removing.txt line "<name>.removing <commit>" in $folder whose <name> is one of $names (the attempt's listed
  # checkouts, or repo for a ship job), for a plain folder of exactly that name with no link above it, whose .git\HEAD,
  # while it is still there, is that commit. Anything else is reported and left alone.
  $bytes = [long]0
  $record = Join-Path $folder 'removing.txt'
  if (-not (Test-Path -LiteralPath $record -PathType Leaf)) { return $bytes }
  foreach ($line in @([IO.File]::ReadAllLines($record))) {
    if (-not $line.Trim()) { continue }
    if ($line -notmatch '\A([A-Za-z0-9_-]{1,40})\.removing ([0-9a-f]{40})\z' -or $names -cnotcontains $Matches[1]) { Write-Output "removing.txt line not accepted, left alone: $line"; continue }
    $name = $Matches[1]; $commit = $Matches[2]
    # The record must name the listed pin (review of PR 1644), when the caller knows the pins.
    if ($pins -and $pins[$name] -ne $commit) { Write-Output "removing.txt line does not name the listed pin, left alone: $line"; continue }
    $tomb = Join-Path $folder "$name.removing"
    try {
      $t = Get-Item -LiteralPath $tomb -Force -ErrorAction SilentlyContinue
      if ($null -eq $t) { Set-RemovingRecord $record "$name.removing"; continue }
      if (-not (Test-PlainDir $t)) { throw 'not a plain folder' }
      Assert-NoLinks $tomb
      $headFile = Join-Path (Join-Path $tomb '.git') 'HEAD'
      if ((Test-Path -LiteralPath $headFile -PathType Leaf) -and ([IO.File]::ReadAllText($headFile)).Trim() -ne $commit) { throw "its HEAD is not the recorded commit $commit" }
      if (Test-Paused) { throw 'the Board PC pause is active' }
      # The waiter's own checks once more, right before the tomb goes, as for a fresh checkout (Artoo on PR 1644).
      if ($script:beforeRemove) { & $script:beforeRemove }
      $gone = Remove-LinkSafeTree $tomb
      Set-RemovingRecord $record "$name.removing"
      $bytes += $gone
      Write-Output ("finished an earlier removal ({0:N1} GB): {1}" -f ($gone / 1GB), $tomb)
    } catch { Write-Output "earlier removal still unfinished: $tomb ($($_.Exception.Message))" }
  }
  return $bytes
}
function Assert-NoLinks($path) {
  # Every folder from voidsworn_test down to $path (each one that exists) is a plain folder, never a link or junction
  # (Artoo on PR 1498: checking only the last folder misses a junction above it).
  $full = [IO.Path]::GetFullPath($path).TrimEnd('\', '/')
  if (-not $full.StartsWith($vt + $sep, [StringComparison]::OrdinalIgnoreCase)) { throw "$full is not under $vt" }
  $at = $vt
  foreach ($part in ($full.Substring($vt.Length + 1) -split '[\\/]')) {
    $at = Join-Path $at $part
    $i = Get-Item -LiteralPath $at -Force -ErrorAction SilentlyContinue
    if ($null -eq $i) { return }
    if ($i.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw "$at is a link or junction" }
  }
}
function Test-PlainDir($item) { return ($item -is [IO.DirectoryInfo]) -and -not ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) }
function Get-AttemptProblem($attempt) {
  # $null when $attempt is a plain voidsworn_test\<job>\out_* folder; else why not
  $item = Get-Item -LiteralPath $attempt -Force -ErrorAction SilentlyContinue
  $jobDir = Split-Path -Parent $attempt
  $job = Get-Item -LiteralPath $jobDir -Force -ErrorAction SilentlyContinue
  if (-not (Test-PlainDir $item) -or $item.Name -notmatch '\Aout_[A-Za-z0-9_-]+\z' -or -not (Test-PlainDir $job) -or
      -not (Split-Path -Parent $jobDir).Equals($vt, [StringComparison]::OrdinalIgnoreCase) -or $job.Name -notmatch '\A[A-Za-z0-9_-]+\z') {
    return "$attempt is not a job attempt folder voidsworn_test\<job>\out_*"
  }
  return $null
}
function Get-BlobSha($path) {
  # Git's blob id of a file's bytes (sha1 of "blob <size>\0" and the bytes), computed here so no path is piped to git
  # (PowerShell 5.1 pipes CRLF to native commands, issue 1335).
  $sha = [Security.Cryptography.SHA1]::Create()
  $f = [IO.File]::OpenRead($path)
  try {
    $h = [Text.Encoding]::ASCII.GetBytes("blob $($f.Length)`0")
    $null = $sha.TransformBlock($h, 0, $h.Length, $null, 0)
    $buf = New-Object byte[] 1048576
    while (($n = $f.Read($buf, 0, $buf.Length)) -gt 0) { $null = $sha.TransformBlock($buf, 0, $n, $null, 0) }
    $null = $sha.TransformFinalBlock($buf, 0, 0)
    return (($sha.Hash | ForEach-Object { $_.ToString('x2') }) -join '')
  } finally { $f.Dispose(); $sha.Dispose() }
}
function Lock-Mirror {
  # The mirror writers' lock (the same <mirror>.lock every fetch takes). A removal holds it from its relay and history
  # proof through the delete, so no fetch or prune between them can drop a ref the proof relied on (Artoo on PR 1592).
  # A caller with its own end (the relay waiter) waits no longer than that (review of PR 1644).
  $lock = $null; $deadline = [DateTime]::UtcNow.AddMinutes(30)
  if ($script:waitUntil -and $script:waitUntil -lt $deadline) { $deadline = $script:waitUntil }
  while (-not $lock) {
    try { $lock = [IO.File]::Open($mirror + '.lock', 'OpenOrCreate', 'ReadWrite', 'None') }
    catch [IO.IOException] { if ([DateTime]::UtcNow -ge $deadline) { throw 'shared repo copy stayed locked past the wait limit' }; Start-Sleep -Milliseconds 500 }
  }
  return $lock
}
function Update-Mirror([switch]$SkipLegacyRelay) {
  $refs = @('+refs/heads/*:refs/heads/*', '+refs/tags/*:refs/tags/*')
  if ($SkipLegacyRelay) { $refs += '^refs/heads/board/pc-out-*' }
  # Under a removal's held lock (Lock-Mirror), fetch in it rather than wait on our own handle.
  if ($script:mirrorLock) {
    if ((Run-Git --git-dir $mirror config --get remote.origin.url) -ne $source) { throw 'shared repo copy has an unexpected origin' }
    Run-Git --git-dir $mirror -c http.lowSpeedLimit=1000 -c http.lowSpeedTime=60 fetch -q --prune --no-auto-maintenance --no-tags --refmap= origin @refs | Out-Null
    return
  }
  $lock = $null; $deadline = [DateTime]::UtcNow.AddMinutes(30)
  while (-not $lock) {
    try { $lock = [IO.File]::Open($mirror + '.lock', 'OpenOrCreate', 'ReadWrite', 'None') }
    catch [IO.IOException] { if ([DateTime]::UtcNow -ge $deadline) { throw 'shared repo copy stayed locked for 30 minutes' }; Start-Sleep -Milliseconds 500 }
  }
  try {
    if ((Run-Git --git-dir $mirror config --get remote.origin.url) -ne $source) { throw 'shared repo copy has an unexpected origin' }
    Run-Git --git-dir $mirror -c http.lowSpeedLimit=1000 -c http.lowSpeedTime=60 fetch -q --prune --no-auto-maintenance --no-tags --refmap= origin @refs | Out-Null
  } finally { $lock.Dispose() }
}
function Read-RelayReceipt($folder, $name = 'relay_receipt.txt') {
  # One line "<branch> <tree path>": the board/pc-out branch and the folder in its tree that holds this folder's results,
  # e.g. "board/pc-out-1211r6 out_20261120_223320_23241". $null when there is none or it is not well formed. Read from
  # relay_receipt.txt (older relays, written by dropcheckouts or droprepo from the Board's arguments) or relay_branch.txt
  # (issue 1535: the head writes it at init, before any result exists, naming where the Board relays this attempt).
  $file = Join-Path $folder $name
  if (-not (Test-Path -LiteralPath $file -PathType Leaf)) { return $null }
  $line = [string](Get-Content -LiteralPath $file -TotalCount 1)
  if ($line -notmatch ('\A(' + $relayPattern + ') ([A-Za-z0-9._-]+(?:/[A-Za-z0-9._-]+)*)\s*\z') -or $line.Contains('..')) { return $null }
  return @{ Ref = $Matches[1]; Path = $Matches[2]; From = $name }
}
function Get-RelayPlace($base, $job, $tree) {
  # Issue 1535 (Board, Nov 22): the PC session will not write relay_receipt.txt by hand (that file unlocks deletes), so
  # since PR 1498 no job cleared its checkouts. Where to look comes from the job itself: a receipt from an older relay,
  # else the relay_branch.txt the head wrote at init, else the job's own name (board/pc-out-<job>, the attempt at
  # <tree>). Only a place to look: the proof is origin's branch holding every result file's exact bytes there.
  $r = Read-RelayReceipt $base
  if ($r) { return $r }
  # Issue 1739 (Board, Nov 22): since PR 1672 the head writes relay_branch.txt (relay/pc-out-<job>) at init, so an attempt
  # the Board relayed to a board/pc-out-* branch instead never proved. relayfind writes the place it proved byte for byte
  # as relay_found.txt, which wins over the init guess; the drop and the janitor prove the bytes there again.
  $r = Read-RelayReceipt $base 'relay_found.txt'
  if ($r) { return $r }
  $r = Read-RelayReceipt $base 'relay_branch.txt'
  if ($r -and $r.Ref -like 'relay/*' -and (Test-Path -LiteralPath (Join-Path $relay2Mirror 'HEAD'))) {
    # Dec 7 2026: an attempt started before the switch has the old init guess relay/pc-out-<job>, but relay_push.ps1 now
    # sends it to voidsworn-relay-2. Use relay2/ when that mirror's branch holds this attempt's tree folder.
    $ErrorActionPreference = 'Continue'
    $hit = @(& $gitExe --git-dir $relay2Mirror ls-tree --name-only "refs/heads/$($r.Ref.Substring(6))" -- $r.Path 2>$null)
    $ok = $LASTEXITCODE -eq 0; $ErrorActionPreference = 'Stop'
    if ($ok -and $hit.Count) { $r.Ref = 'relay2/' + $r.Ref.Substring(6) }
  }
  if ($r) { return $r }
  if ("board/pc-out-$job $tree" -notmatch '\Aboard/pc-out-[A-Za-z0-9._-]+ [A-Za-z0-9._-]+\z' -or "$job$tree".Contains('..')) { return $null }
  # Issue 1657: the relay repo first when its mirror holds pc-out-<job>, else the main repo's board/pc-out-<job>.
  # Dec 7 2026: voidsworn-relay-2 (relay2/) before voidsworn-relay (relay/).
  foreach ($r in @(@{ Mirror = $relay2Mirror; Prefix = 'relay2' }, @{ Mirror = $relayMirror; Prefix = 'relay' })) {
    if (-not (Test-Path -LiteralPath (Join-Path $r.Mirror 'HEAD'))) { continue }
    $ErrorActionPreference = 'Continue'
    $null = & $gitExe --git-dir $r.Mirror rev-parse --verify -q "refs/heads/pc-out-$job^{commit}" 2>$null
    $found = $LASTEXITCODE -eq 0; $ErrorActionPreference = 'Stop'
    if ($found) { return @{ Ref = "$($r.Prefix)/pc-out-$job"; Path = $tree; From = 'the job name' } }
  }
  return @{ Ref = "board/pc-out-$job"; Path = $tree; From = 'the job name' }
}
function Write-RelayReceipt($folder, $ref, $path) {
  if (-not $ref) { return }
  if ("$ref $path" -notmatch ('\A' + $relayPattern + ' [A-Za-z0-9._-]+(?:/[A-Za-z0-9._-]+)*\z') -or $path.Contains('..')) { throw "relay receipt not accepted: $ref $path" }
  [IO.File]::WriteAllText((Join-Path $folder 'relay_receipt.txt'), "$ref $path`r`n")
  Write-Output "relay receipt written: $ref $path"
}
function Test-ReceiptTree($receipt, $base, [string[]]$dirs, $skip, $got = $null) {
  # Read the relay's exclusions at the verified tip before walking local results. Descending into a listed cache
  # can fail at MAX_PATH even before we can compare its files. $null when the branch is not in the mirror.
  $repo = Get-RelayRepo $receipt.Ref
  if (-not $repo.Source -or -not (Test-Path -LiteralPath (Join-Path $repo.Mirror 'HEAD'))) { return $null }
  $ErrorActionPreference = 'Continue'
  $sha = (& $gitExe --git-dir $repo.Mirror rev-parse --verify -q "refs/heads/$($repo.Ref)^{commit}" 2>$null) | Select-Object -Last 1
  if ($LASTEXITCODE -ne 0 -or -not $sha) { return $null }
  $ErrorActionPreference = 'Stop'
  # Origin itself must hold the branch at this commit (git ls-remote), so a branch deleted or moved on GitHub since the
  # last fetch proves nothing; a different commit refetches once (issue 1535). A failed ls-remote throws: kept.
  $remote = @(Run-Git ls-remote $repo.Source "refs/heads/$($repo.Ref)") | Where-Object { "$_" -match '\A[0-9a-f]{40}\t' } | Select-Object -First 1
  if (-not $remote -or "$remote".Substring(0, 40) -ne $sha) { return $null }
  $have = [Collections.Generic.Dictionary[string,string]]::new([StringComparer]::Ordinal)
  $cacheManifest = $null
  $cacheManifestPath = $receipt.Path + '/relay_manifest/skipped_cache_folders.txt'
  foreach ($l in (Run-Git --git-dir $repo.Mirror -c core.quotepath=false ls-tree -r -t $sha -- "$($receipt.Path)/")) {
    if ("$l" -notmatch '\A(\d+) (blob|tree|commit) ([0-9a-f]{40})\t(.+)\z') { continue }
    $have[$Matches[4]] = if ($Matches[2] -eq 'blob') { $Matches[3] } else { '' }
    if ($Matches[4] -ceq $cacheManifestPath -and $Matches[1] -in @('100644', '100755')) { $cacheManifest = $Matches[3] }
  }
  $cacheFolders = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
  if ($cacheManifest) {
    foreach ($k in (Run-Git --git-dir $repo.Mirror cat-file -p $cacheManifest)) {
      if (-not $have.ContainsKey($receipt.Path + '/' + $k)) { $null = $cacheFolders.Add($k) }
    }
  }
  if (-not $got -or $cacheFolders.Count) { $got = Get-ResultWant $base $dirs $skip $cacheFolders }
  $skipped = @()
  $bigManifest = $have[$receipt.Path + '/skipped_over_10MB.txt']
  if ($bigManifest) {
    $skipped = @(Run-Git --git-dir $repo.Mirror cat-file -p $bigManifest)
  }
  $miss = @(foreach ($k in $got.Want.Keys) {
    $at = $receipt.Path + '/' + $k
    if ($have[$at] -ne $got.Want[$k]) { @{ Key = $k; Absent = -not $have.ContainsKey($at) } }
  })
  return @{ Missing = $miss; Skipped = $skipped; Tip = $sha; Got = $got; Have = $have }
}
function Test-RelaySkipped($skipped, $key, $file) {
  # The relay leaves out files over 10 MB and lists each in skipped_over_10MB.txt as "<path with \> <size> MB" (Artoo on
  # PR 1498: board/pc-out da39c826, opus1415d_GL1_out). Such a file counts as accounted for only when it is absent from
  # the tree (never a different copy), is listed under its exact path, is over 10 MB here, and the listed size matches
  # its size in MB to 0.1. It stays on the PC: out folders are never removed here, only the rebuildable checkout.
  $len = (Get-Item -LiteralPath $file -Force).Length
  if ($len -le 10MB -and $len -le 10000000) { return $false }
  $want = $key.Replace('/', '\')
  foreach ($line in $skipped) {
    if ("$line".Trim() -notmatch '\A(.+) ([0-9]+(?:\.[0-9]+)?) MB\z') { continue }
    if ($Matches[1] -cne $want) { continue }
    $mb = [double]::Parse($Matches[2], [Globalization.CultureInfo]::InvariantCulture)
    if ([math]::Abs($mb - $len / 1MB) -le 0.1 -or [math]::Abs($mb - $len / 1000000) -le 0.1) { return $true }
  }
  return $false
}
function Get-ResultWant($base, [string[]]$dirs, $skip, $cacheFolders = $null) {
  # Key files by their paths under $base with /. Keep the paths of any listed cache folders we leave on the PC.
  $baseFull = [IO.Path]::GetFullPath($base).TrimEnd('\', '/')
  $receiptFile = Join-Path $baseFull 'relay_receipt.txt'
  $want = [Collections.Generic.Dictionary[string,string]]::new([StringComparer]::Ordinal)
  $files = [Collections.Generic.Dictionary[string,string]]::new([StringComparer]::Ordinal)
  $caches = @()
  foreach ($d in $dirs) {
    # Each result root must be a plain folder: $base itself (a ship job's out) or one inside it, never a link to another
    # folder's bytes (review of PR 1644).
    $root = Get-Item -LiteralPath $d -Force -ErrorAction SilentlyContinue
    $rootFull = if ($root) { [IO.Path]::GetFullPath($root.FullName).TrimEnd('\', '/') } else { '' }
    if (-not (Test-PlainDir $root) -or -not ($rootFull.Equals($baseFull, [StringComparison]::OrdinalIgnoreCase) -or $rootFull.StartsWith($baseFull + $sep, [StringComparison]::OrdinalIgnoreCase))) { throw "a result folder is not a plain folder in $base`: $d" }
    $pending = New-Object 'Collections.Generic.Stack[IO.DirectoryInfo]'
    $pending.Push($root)
    while ($pending.Count) {
      foreach ($e in @($pending.Pop().EnumerateFileSystemInfos())) {
        if ($e.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw "a link in the results: $($e.FullName)" }
        $k = $e.FullName.Substring($baseFull.Length + 1).Replace('\', '/')
        if ($e -is [IO.DirectoryInfo]) {
          if ($skip -contains $e.Name) { continue }
          if ($cacheFolders -and $cacheFolders.Contains($k)) { $caches += $k } else { $pending.Push($e) }
          continue
        }
        if ($e.FullName -eq $receiptFile) { continue }
        $want[$k] = Get-BlobSha $e.FullName; $files[$k] = $e.FullName
      }
    }
  }
  return @{ Want = $want; Files = $files; Caches = $caches }
}
function Test-PlaceProof($place, $base, [string[]]$dirs, $skip, $got = $null) {
  # The same proof as Assert-Relayed without a fetch, for the relay search (issue 1695).
  try { $r = Test-ReceiptTree $place $base $dirs $skip $got } catch { return "relay proof failed: $($_.Exception.Message)" }
  if ($null -eq $r) { return "branch $($place.Ref) is not on origin at the shared mirror's commit" }
  if (-not $r.Got.Want.Count) { return "no result files under $base to prove the relay" }
  $bad = @(foreach ($m in $r.Missing) {
    if ($m.Absent -and (Test-RelaySkipped $r.Skipped $m.Key $r.Got.Files[$m.Key])) { continue }
    if ($m.Absent) { "$($m.Key) is not on the relay" } else { "$($m.Key) differs on the relay" }
  })
  if (-not $bad.Count) { return '' }
  $more = if ($bad.Count -gt 3) { "; and $($bad.Count - 3) more" } else { '' }
  return ((($bad | Select-Object -First 3) -join '; ') + $more)
}
function Assert-Relayed($base, [string[]]$dirs, $skip, $job = '', $tree = '', $receipt = $null, [ref]$proof) {
  # Issue 1497 (Artoo on PR 1498): a checkout goes only once this folder's own results are relayed. $base names its
  # receipt (relay_receipt.txt: the branch and the tree folder that holds $base's results). Every file under each of
  # $dirs ($skip names leftovers folders this file writes after the relay) must be in that branch's tree at the
  # receipt's folder plus its path under $base, with the same bytes, or be a file over 10 MB the relay left out and
  # listed in skipped_over_10MB.txt. Cache folders listed in relay_manifest/skipped_cache_folders.txt also stay on the
  # PC when absent from the relay tree. No receipt, no branch or any other difference keeps the checkout.
  if (-not $receipt) { $receipt = Get-RelayPlace $base $job $tree }
  if (-not $receipt) { throw "results not relayed yet: no relay branch named for $base" }
  $bad = $null; $big = @()
  for ($try = 0; $try -lt 2; $try++) {
    if ($try) { if ($script:dropDry) { break }; if ($receipt.Ref -like 'relay2/*') { Update-RelayMirror $receipt.Ref.Substring(7) -Second } elseif ($receipt.Ref -like 'relay/*') { Update-RelayMirror $receipt.Ref.Substring(6) } else { Update-Mirror } }
    $r = Test-ReceiptTree $receipt $base $dirs $skip
    if ($null -eq $r) { $bad = @("branch $($receipt.Ref) (from $($receipt.From)) is not on origin at the shared mirror's commit"); continue }
    $want = $r.Got.Want
    if (-not $want.Count) { throw "no result files under $base to prove the relay" }
    $big = @(); $bad = @()
    foreach ($m in $r.Missing) {
      if ($m.Absent -and (Test-RelaySkipped $r.Skipped $m.Key $r.Got.Files[$m.Key])) { $big += $m.Key }
      elseif ($m.Absent) { $bad += "$($m.Key) is not on the relay" }
      else { $bad += "$($m.Key) differs on the relay" }
    }
    if (-not $bad.Count) { break }
  }
  if ($bad.Count) {
    $more = if ($bad.Count -gt 3) { "; and $($bad.Count - 3) more" } else { '' }
    throw ("results not relayed yet: {0}:{1}: {2}{3}" -f $receipt.Ref, $receipt.Path, (($bad | Select-Object -First 3) -join '; '), $more)
  }
  if ($proof) { $proof.Value = @{ Place = $receipt; Tip = $r.Tip } }
  foreach ($k in $big) { Write-Output "result kept on the PC only: $k (the relay listed it in skipped_over_10MB.txt)" }
  foreach ($k in $r.Got.Caches) { Write-Output "cache folder kept on the PC only: $k (the relay listed it in relay_manifest/skipped_cache_folders.txt)" }
  Write-Output "results relayed: $($want.Count - $big.Count) of $($want.Count) result file(s) are on $($receipt.Ref) under $($receipt.Path), $($big.Count) over 10 MB listed as skipped"
}
function Drop-Attempt($attempt, $place = $null) {
  # The listed pinned checkouts of one attempt folder, once the attempt passed and its results are relayed; adds the
  # bytes removed to $script:freed. Every refusal is logged, never thrown. A live run takes the mirror writers' lock
  # first and holds it through the relay proof, any earlier unfinished removal (review of PR 1644: a tomb is finished
  # only after the same fresh proof) and every removal.
  $state = Get-AttemptState $attempt
  if ($state -ne 'PASS') { Write-Output "checkouts kept: $attempt $(if ($state) { 'failed' } else { 'has no result yet' }) (the janitor handles old failures)"; return }
  try { $keep = Get-JobKeepReason $attempt }
  catch { $keep = 'the Board keep list could not be read' }
  if ($keep) { Write-Output "checkouts kept: $attempt ($keep)"; return }
  $list = Join-Path $attempt 'checkouts.txt'
  if (-not (Test-Path -LiteralPath $list -PathType Leaf)) { Write-Output "no checkouts listed in $attempt"; return }
  $pins = @{}
  foreach ($l in [IO.File]::ReadAllLines($list)) { if ($l -match '\A([A-Za-z0-9_-]{1,40}) ([0-9a-f]{40})\z') { $pins[$Matches[1]] = $Matches[2] } }
  if ($script:dropDry) { foreach ($n in $pins.Keys) { if (Test-Path -LiteralPath (Join-Path $attempt "$n.removing")) { Write-Output "earlier removal would be finished after the relay proof if removing.txt recorded it: $(Join-Path $attempt "$n.removing")" } } }
  if (-not @(Get-ListedLeft $attempt).Count) { Write-Output "no listed checkout left in $attempt"; return }
  $outs = @((Get-Item -LiteralPath $attempt -Force).EnumerateDirectories('out_*') | ForEach-Object { $_.FullName })
  if (-not $script:dropDry) {
    try { $script:mirrorLock = Lock-Mirror; $script:relayLock = Lock-RelayMirror; $script:relay2Lock = Lock-RelayMirror -Second }
    catch {
      if ($script:relayLock) { $script:relayLock.Dispose(); $script:relayLock = $null }
      if ($script:mirrorLock) { $script:mirrorLock.Dispose(); $script:mirrorLock = $null }; Write-Output "checkouts kept: $attempt ($($_.Exception.Message))"; return }
  }
  $followUp = $null
  try { Drop-Proven $attempt $list $outs $pins $place ([ref]$followUp) } finally {
    if ($script:relay2Lock) { $script:relay2Lock.Dispose(); $script:relay2Lock = $null }
    if ($script:relayLock) { $script:relayLock.Dispose(); $script:relayLock = $null }
    if ($script:mirrorLock) { $script:mirrorLock.Dispose(); $script:mirrorLock = $null } }
  if ($followUp) {
    $relayPush = Join-Path (Split-Path -Parent $PSScriptRoot) 'relay_push.ps1'
    $shell = if ($unix) { 'pwsh' } else { 'powershell.exe' }
    $argsForRelay = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $relayPush, $followUp.Place.Ref.Substring('relay2/pc-out-'.Length),
      $attempt, 'leftovers', '-TreePath', $followUp.Place.Path, '-ProvenTip', $followUp.Tip)
    $ErrorActionPreference = 'Continue'
    & $shell @argsForRelay 2>&1 | ForEach-Object { "$_" }
    $sent = $LASTEXITCODE -eq 0
    $ErrorActionPreference = 'Stop'
    if (-not $sent) { Write-Output "checkout leftovers kept locally in $attempt. Retry with relay_push leftovers." }
  }
}
function Drop-Proven($attempt, $list, $outs, $pins, $place, [ref]$followUp) {
  # Drop-Attempt's proof and removals, under the held mirror lock on a live run.
  $present = @(foreach ($n in $pins.Keys) { if (Test-Path -LiteralPath (Join-Path $attempt $n)) { $n } })
  $proof = $null
  try { Assert-Relayed $attempt $outs @('checkout_leftovers') (Split-Path -Leaf (Split-Path -Parent $attempt)) (Split-Path -Leaf $attempt) $place ([ref]$proof) }
  catch { Write-Output "checkouts kept: $attempt ($($_.Exception.Message))"; return }
  if ($script:dropDry) {
    foreach ($n in $present) { Write-Output "checkout $n would be checked and removed after the relay: $(Join-Path $attempt $n)" }
    return
  }
  foreach ($o in @(Complete-Removing $attempt @($pins.Keys) $pins)) { if ($o -is [long]) { $script:freed += $o } else { Write-Output $o } }
  $src = $null
  $srcFile = Join-Path $attempt 'ships_source.txt'
  if (Test-Path -LiteralPath $srcFile -PathType Leaf) { $src = ([IO.File]::ReadAllText($srcFile)).Trim() }
  foreach ($line in [IO.File]::ReadAllLines($list)) {
    if ($line -notmatch '\A([A-Za-z0-9_-]{1,40}) ([0-9a-f]{40})\z') { if ($line.Trim()) { Write-Output "checkouts.txt line not accepted, ignored: $line" }; continue }
    $name = $Matches[1]; $pin = $Matches[2]
    $repo = Join-Path $attempt $name
    try {
      $r = Get-Item -LiteralPath $repo -Force -ErrorAction SilentlyContinue
      if ($null -eq $r) { Write-Output "checkout $name already gone: $repo"; continue }
      if (-not (Test-PlainDir $r)) { throw 'not a plain folder' }
      Assert-NoLinks $repo
      $git = Get-Item -LiteralPath (Join-Path $repo '.git') -Force -ErrorAction SilentlyContinue
      if (-not (Test-PlainDir $git)) { throw 'no .git folder of its own' }
      $headFile = Join-Path $git.FullName 'HEAD'
      if (-not (Test-Path -LiteralPath $headFile -PathType Leaf) -or ([IO.File]::ReadAllText($headFile)).Trim() -ne $pin) { throw "HEAD is no longer the pin $pin" }
      Assert-Rebuildable $repo
      $rec = Read-ShipRecord ($repo + '_ships_copied.txt')
      $snapHashes = Read-ShipRecord (Join-Path $attempt 'ships_snapshot_hashes.txt')
      foreach ($k in $snapHashes.Keys) {
        $gKey = if ($k.StartsWith('godot/', [StringComparison]::Ordinal)) { $k } else { "godot/$k" }
        if (-not $rec.ContainsKey($gKey)) { $rec[$gKey] = $snapHashes[$k] }
      }
      $work = @(Get-KeptWork $repo $src $rec $null $null)
      if (Test-Paused) { throw 'the Board PC pause is active' }
      # The waiter's own checks once more, right before anything is saved or renamed (review of PR 1644).
      if ($script:beforeRemove) { & $script:beforeRemove }
      if ($work.Count) {
        $dest = Join-Path (Join-Path $attempt "out_$name") 'checkout_leftovers'
        try { Write-Output (Save-Leftovers $repo $work $dest) }
        catch { throw ("it holds {0} path(s) that are not rebuildable leftovers and could not be saved ({1}), e.g. {2}" -f $work.Count, $_.Exception.Message, (($work | Select-Object -First 5) -join '; ')) }
      }
      # Only voidsworn-relay-2 takes new pushes (the old relay repo is over GitHub's size quota, Dec 7 2026). Leftovers
      # of an attempt proven on relay/ stay saved in out_<name>\checkout_leftovers on the PC.
      if ($work.Count -and $proof.Place.Ref -like 'relay2/*') { $followUp.Value = $proof }
      elseif ($work.Count -and $proof.Place.Ref -like 'relay/*') { Write-Output "checkout leftovers kept locally in $attempt (old relay repo takes no new pushes)" }
      $gone = Remove-Owned $repo -Commit $pin
      $script:freed += $gone
      Write-Output ("checkout {0} removed after the job ({1:N1} GB): {2}" -f $name, ($gone / 1GB), $repo)
      # Issue 3180: the mirror's hold ref for this checkout goes with it (only while it still names this pin).
      try { $hold = Get-CheckoutHoldRef $attempt $name; Run-Git --git-dir $mirror update-ref -d $hold $pin | Out-Null }
      catch { Write-Output "note: hold ref for checkout $name not dropped ($($_.Exception.Message))" }
    } catch { Write-Output "checkout $name kept: $repo ($($_.Exception.Message))" }
  }
}
function Get-ListedLeft($attempt) {
  # Listed checkouts of an attempt still on disk, or left as a recorded <name>.removing (review of PR 1592).
  $list = Join-Path $attempt 'checkouts.txt'
  if (-not (Test-Path -LiteralPath $list -PathType Leaf)) { return @() }
  return @(foreach ($l in [IO.File]::ReadAllLines($list)) { if ($l -match '\A([A-Za-z0-9_-]{1,40}) [0-9a-f]{40}\z' -and ((Test-Path -LiteralPath (Join-Path $attempt $Matches[1])) -or (Test-Path -LiteralPath (Join-Path $attempt "$($Matches[1]).removing")))) { $Matches[1] } })
}
function Open-PlainLock($path) {
  # An exclusive lock on a plain file: an existing link, folder or anything else is refused, never followed (review of
  # PR 1644, as the janitor's Open-CleanupLock).
  $item = Get-Item -LiteralPath $path -Force -ErrorAction SilentlyContinue
  if ($item -and ($item -isnot [IO.FileInfo] -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint))) { throw "lock is not a plain file: $path" }
  return [IO.File]::Open($path, 'OpenOrCreate', 'ReadWrite', 'None')
}
function Get-JobKeepReason($attempt, $jobDir = (Split-Path -Parent $attempt)) {
  $keepFile = Join-Path $vt 'janitor_keep.txt'
  $keepItem = Get-Item -LiteralPath $keepFile -Force -ErrorAction SilentlyContinue
  if ($keepItem) {
    if ($keepItem -isnot [IO.FileInfo] -or ($keepItem.Attributes -band [IO.FileAttributes]::ReparsePoint)) { return "the Board keep list is not a plain file: $keepFile" }
    foreach ($line in [IO.File]::ReadAllLines($keepFile)) {
      $p = $line.Trim().TrimStart([char]0xFEFF)
      if (-not $p -or $p.StartsWith('#')) { continue }
      $keep = [IO.Path]::GetFullPath($p).TrimEnd('\', '/')
      foreach ($mine in @($jobDir, $attempt)) {
        if ($keep.Equals($mine, [StringComparison]::OrdinalIgnoreCase) -or $keep.StartsWith($mine + $sep, [StringComparison]::OrdinalIgnoreCase) -or
            $mine.StartsWith($keep + $sep, [StringComparison]::OrdinalIgnoreCase)) { return "on the Board keep list ($keep)" }
      }
    }
  }
  return ''
}
function Get-WaitGuard($attempt) {
  # The caller holds the job lease and issue lock. The waiter's own command line never names the attempt.
  $jobDir = Split-Path -Parent $attempt
  $keepReason = Get-JobKeepReason $attempt
  if ($keepReason) { return $keepReason }
  $lines = $null
  if ($test -and $null -ne $env:PC_TEST_COMMAND_LINES) { $lines = @($env:PC_TEST_COMMAND_LINES -split "`n" | Where-Object { $_ } | ForEach-Object { [pscustomobject]@{ Id = 0; Line = $_ } }) }
  else {
    try { $lines = @(Get-CimInstance Win32_Process -ErrorAction Stop | Where-Object { $_.CommandLine -and $_.ProcessId -ne $PID } | ForEach-Object { [pscustomobject]@{ Id = $_.ProcessId; Line = $_.CommandLine } }) }
    catch { return 'running processes could not be checked' }
  }
  $needle = [regex]::Escape($jobDir) + '(?=$|[\\/"''\s])'
  foreach ($proc in $lines) { if ($proc.Line -match $needle) { return "a running process names this job folder (process $($proc.Id))" } }
  if (Test-Paused) { return 'the Board PC pause is active' }
  return ''
}
function Invoke-LsRemote($ref, $seconds) {
  # git ls-remote with a time limit and no prompts (review of PR 1644): the tip's 40 hex, '' when the branch is not on
  # origin; throws when Git fails or runs past the limit (then killed).
  $psi = New-Object Diagnostics.ProcessStartInfo
  $psi.FileName = $gitExe; $psi.UseShellExecute = $false; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true; $psi.CreateNoWindow = $true
  # A relay/pc-out-<job> place is branch pc-out-<job> of the relay repo (issue 1657); board/pc-out-* is the main repo.
  $repo = Get-RelayRepo $ref
  if (-not $repo.Source) { throw "no relay repo address for $ref" }
  $psi.Arguments = "ls-remote `"$($repo.Source)`" `"refs/heads/$($repo.Ref)`""
  $psi.EnvironmentVariables['GIT_TERMINAL_PROMPT'] = '0'; $psi.EnvironmentVariables['GCM_INTERACTIVE'] = 'never'
  $p = [Diagnostics.Process]::Start($psi)
  $out = $p.StandardOutput.ReadToEndAsync(); $null = $p.StandardError.ReadToEndAsync()
  if (-not $p.WaitForExit([int]([Math]::Max(1, $seconds) * 1000))) { try { $p.Kill() } catch { }; throw "git ls-remote ran past $seconds s" }
  if ($p.ExitCode -ne 0) { throw "git ls-remote failed (exit $($p.ExitCode))" }
  $line = @($out.Result -split "`n" | Where-Object { $_ -match '\A[0-9a-f]{40}\t' }) | Select-Object -First 1
  if ($line) { return "$line".Substring(0, 40) }
  return ''
}
function Get-AttemptState($attempt) {
  # PASS or FAILED from job_wrap's done.txt; '' when the attempt never finished (killed, timed out or still running)
  $done = Join-Path $attempt 'done.txt'
  if (-not (Test-Path -LiteralPath $done -PathType Leaf)) { return '' }
  $first = [string](Get-Content -LiteralPath $done -TotalCount 1)
  if ($first -match '\APASS\b') { return 'PASS' }
  return 'FAILED'
}
function Test-ShipClone($jobDir) {
  # The ship job's own clone <job>\repo: a plain folder with its own .git, in a plain voidsworn_test\<job> folder
  $j = Get-Item -LiteralPath $jobDir -Force -ErrorAction SilentlyContinue
  if (-not (Test-PlainDir $j) -or $j.Name -notmatch '\A[A-Za-z0-9_-]+\z' -or -not (Split-Path -Parent $j.FullName).Equals($vt, [StringComparison]::OrdinalIgnoreCase)) {
    throw "$jobDir is not a job folder voidsworn_test\<job>"
  }
  $repo = Join-Path $j.FullName 'repo'
  if (-not (Test-PlainDir (Get-Item -LiteralPath $repo -Force -ErrorAction SilentlyContinue))) { throw "no plain clone folder $repo" }
  Assert-NoLinks $repo
  if (-not (Test-PlainDir (Get-Item -LiteralPath (Join-Path $repo '.git') -Force -ErrorAction SilentlyContinue))) { throw "$repo has no .git folder of its own" }
  return $repo
}
$script:slotPullHeads = $null
$script:mirrorReadOnly = $false
function Quote-SlotGitArg([string]$value) {
  '"' + ([regex]::Replace($value, '(\\*)"', '$1$1\"') -replace '(\\+)$', '$1$1') + '"'
}
function Stop-BoundedProcessTree($p) {
  $ErrorActionPreference = 'Continue'
  if ($unix) {
    try { $p.Kill($true) } catch { try { $p.Kill() } catch {} }
  } else {
    try { & taskkill.exe /PID $p.Id /T /F 2>$null | Out-Null } catch {}
    try { if (-not $p.HasExited) { $p.Kill() } } catch {}
  }
  try { $null = $p.WaitForExit(5000) } catch {}
}
function Invoke-BoundedSlotGit([string[]]$words, [int]$seconds, [string]$step, [string]$exe = $gitExe) {
  $argLine = ($words | ForEach-Object { Quote-SlotGitArg $_ }) -join ' '
  $psi = New-Object Diagnostics.ProcessStartInfo
  if (-not $unix -and $exe -match '\.(?:bat|cmd)\z') {
    $psi.FileName = $env:ComSpec
    $psi.Arguments = '/d /s /c "' + (Quote-SlotGitArg $exe) + ' ' + $argLine + '"'
  } else {
    $psi.FileName = $exe
    $psi.Arguments = $argLine
  }
  $psi.UseShellExecute = $false
  $psi.RedirectStandardOutput = $true
  $psi.RedirectStandardError = $true
  $psi.CreateNoWindow = $true
  $psi.EnvironmentVariables['GIT_TERMINAL_PROMPT'] = '0'
  $psi.EnvironmentVariables['GCM_INTERACTIVE'] = 'never'
  $psi.EnvironmentVariables['GIT_ASKPASS'] = ''
  $psi.EnvironmentVariables['SSH_ASKPASS'] = ''
  $psi.EnvironmentVariables['SSH_ASKPASS_REQUIRE'] = 'never'
  $p = [Diagnostics.Process]::Start($psi)
  try {
    $out = $p.StandardOutput.ReadToEndAsync()
    $err = $p.StandardError.ReadToEndAsync()
    $limitMs = [int]([Math]::Max(1, $seconds) * 1000)
    $clock = [Diagnostics.Stopwatch]::StartNew()
    if (-not $p.WaitForExit($limitMs)) {
      Stop-BoundedProcessTree $p
      throw "$step ran past $seconds s"
    }
    $leftMs = [int][Math]::Max(1000, $limitMs - $clock.ElapsedMilliseconds)
    if (-not [Threading.Tasks.Task]::WaitAll([Threading.Tasks.Task[]]@($out, $err), $leftMs)) {
      Stop-BoundedProcessTree $p
      throw "$step output stayed open past $seconds s"
    }
    return @{ Code = $p.ExitCode; Stdout = $out.Result; Stderr = $err.Result }
  } finally {
    $p.Dispose()
  }
}
function Get-SlotPullHeads {
  # Issue 3423: ask origin once per pass for pull request heads so a squash-merged PR head whose branch was deleted
  # can still be confirmed without counting ancestors or local-only receipts.
  if ($null -ne $script:slotPullHeads) {
    if (-not $script:slotPullHeads.Ok) { throw $script:slotPullHeads.Error }
    return ,$script:slotPullHeads.Heads
  }
  if (-not $source) {
    $msg = 'no origin source configured for pull request head check'
    $script:slotPullHeads = @{ Ok = $false; Error = $msg }
    throw $msg
  }
  $seconds = 30
  if ($test -and $env:PC_TEST_PULL_LS_REMOTE_SECONDS -match '\A[1-9][0-9]*\z') { $seconds = [int]$env:PC_TEST_PULL_LS_REMOTE_SECONDS }
  $exe = if ($test -and $env:PC_TEST_PULL_GIT) { $env:PC_TEST_PULL_GIT } else { $gitExe }
  $words = @(PCGitNetworkOptions) + @('ls-remote', $source, 'refs/pull/*/head')
  try {
    $res = Invoke-BoundedSlotGit $words $seconds 'git ls-remote refs/pull/*/head' $exe
    if ($res.Code -ne 0) {
      $first = @(($res.Stderr -split '\r?\n') | Where-Object { $_.Trim() }) | Select-Object -First 1
      if ($first -and $first.Length -gt 120) { $first = $first.Substring(0, 117) + '...' }
      $detail = if ($first) { ": $first" } else { '' }
      throw "git ls-remote refs/pull/*/head failed (exit $($res.Code))$detail"
    }
    $heads = [Collections.Generic.Dictionary[string,string]]::new([StringComparer]::Ordinal)
    foreach ($line in ($res.Stdout -split '\r?\n')) {
      if ($line -cmatch '\A([0-9a-f]{40})\t(refs/pull/[1-9][0-9]*/head)\z') {
        if (-not $heads.ContainsKey($Matches[1])) { $heads[$Matches[1]] = $Matches[2] }
      }
    }
    $script:slotPullHeads = @{ Ok = $true; Heads = $heads }
    return ,$heads
  } catch {
    $msg = $_.Exception.Message
    $script:slotPullHeads = @{ Ok = $false; Error = $msg }
    throw
  }
}
function Test-SlotPullHeadCached($sha) {
  if ($sha -cnotmatch '\A[0-9a-f]{40}\z') { return $false }
  $ref = "refs/slot-pr-head/$sha"
  $res = Get-PCGitOutput $gitExe @('--git-dir', $mirror, 'rev-parse', '--verify', '-q', "$ref^{commit}")
  return ($res.Code -eq 0 -and $res.Stdout.Count -eq 1 -and $res.Stdout[0] -ceq $sha)
}
function Remove-SlotPullStageRef([string]$ref, [string]$context) {
  $del = Get-PCGitOutput $gitExe @('--git-dir', $mirror, 'update-ref', '-d', $ref)
  if ($del.Code -ne 0) {
    $first = @($del.Stderr | Where-Object { "$_".Trim() }) | Select-Object -First 1
    if ($first -and $first.Length -gt 120) { $first = $first.Substring(0, 117) + '...' }
    $detail = if ($first) { ": $first" } else { '' }
    [Console]::Error.WriteLine("slot pull-head ref delete failed for $ref ($context, exit $($del.Code))$detail")
    return $false
  }
  return $true
}
function Confirm-SlotPullHead($sha, [switch]$ReadOnly) {
  if ($sha -cnotmatch '\A[0-9a-f]{40}\z') { return $false }
  $heads = Get-SlotPullHeads
  if (-not $heads.ContainsKey($sha)) { return $false }
  $pullRef = $heads[$sha]
  if ($ReadOnly -or $script:mirrorReadOnly) { return $true }
  $destRef = "refs/slot-pr-head/$sha"
  $stageRef = "refs/slot-pr-stage/$sha"
  $lock = $null
  if (-not $script:mirrorLock) { $lock = Lock-Mirror }
  try {
    if (-not (Test-Path -LiteralPath (Join-Path $mirror 'HEAD'))) { throw 'shared repo copy is missing' }
    if ((Run-Git --git-dir $mirror config --get remote.origin.url) -ne $source) { throw 'shared repo copy has an unexpected origin' }
    if (Test-SlotPullHeadCached $sha) { return $true }
    if (-not (Remove-SlotPullStageRef $stageRef "pre-fetch for $pullRef")) {
      throw "could not clear staging ref $stageRef before fetching $pullRef"
    }
    try {
      $words = @('--git-dir', $mirror) + @(PCGitNetworkOptions) + @(
        'fetch', '-q', '--no-prune', '--no-prune-tags', '--no-auto-maintenance', '--no-tags', '--no-write-fetch-head', '--refmap=',
        'origin', "+${pullRef}:${stageRef}")
      $res = Invoke-BoundedSlotGit $words 120 "git fetch $pullRef"
      if ($res.Code -ne 0) {
        $first = @(($res.Stderr -split '\r?\n') | Where-Object { $_.Trim() }) | Select-Object -First 1
        if ($first -and $first.Length -gt 120) { $first = $first.Substring(0, 117) + '...' }
        $detail = if ($first) { ": $first" } else { '' }
        throw "git fetch $pullRef failed (exit $($res.Code))$detail"
      }
      $fetched = Get-PCGitOutput $gitExe @('--git-dir', $mirror, 'rev-parse', '--verify', '-q', "$stageRef^{commit}")
      if ($fetched.Code -ne 0 -or $fetched.Stdout.Count -ne 1 -or $fetched.Stdout[0] -cne $sha) {
        $got = if ($fetched.Code -eq 0 -and $fetched.Stdout.Count -eq 1) { $fetched.Stdout[0] } else { 'unreadable' }
        [Console]::Error.WriteLine("slot pull-head mismatch for ${pullRef}: expected $sha, fetched $got")
        $null = $heads.Remove($sha)
        return $false
      }
      $promoted = Get-PCGitOutput $gitExe @('--git-dir', $mirror, 'update-ref', $destRef, $sha)
      if ($promoted.Code -ne 0) {
        $first = @($promoted.Stderr | Where-Object { "$_".Trim() }) | Select-Object -First 1
        if ($first -and $first.Length -gt 120) { $first = $first.Substring(0, 117) + '...' }
        $detail = if ($first) { ": $first" } else { '' }
        throw "git update-ref $destRef failed (exit $($promoted.Code))$detail"
      }
      return $true
    } finally {
      $null = Remove-SlotPullStageRef $stageRef "cleanup after $pullRef"
    }
  } finally {
    if ($lock) { $lock.Dispose() }
  }
}
function Test-InMirror($sha, [switch]$Slot, [switch]$LocalOnly) {
  # The commit is on a branch or tag the shared mirror keeps, not merely an object in it: an object no ref reaches is
  # pruned in time (Artoo on PR 1498).
  if ($Slot) {
    $ErrorActionPreference = 'Continue'
    $refs = @(& $gitExe --git-dir $mirror for-each-ref --contains $sha '--format=%(refname)' refs/heads refs/tags refs/slot-published 2>$null)
    $code = $LASTEXITCODE
    $ErrorActionPreference = 'Stop'
    if ($code -eq 0 -and @($refs | Where-Object { $_ -cnotlike 'refs/heads/board/pc-out-*' }).Count -gt 0) { return $true }
    if (Test-SlotPullHeadCached $sha) { return $true }
    if ($LocalOnly) { return $false }
    return (Confirm-SlotPullHead $sha)
  }
  # A checkout's or helper clone's own hold ref (issue 3180) goes with it, so it never proves the commit rebuildable.
  # PR-head cache refs are exact-tip only and staging refs are unverified, so neither counts through ancestry.
  $ErrorActionPreference = 'Continue'
  $refs = @(& $gitExe --git-dir $mirror for-each-ref --contains $sha '--format=%(refname)' 2>$null)
  $code = $LASTEXITCODE
  $ErrorActionPreference = 'Stop'
  if ($code -eq 0 -and @($refs | Where-Object {
    "$_".Trim() -and
    -not "$_".StartsWith('refs/voidsworn/checkouts/') -and
    -not "$_".StartsWith('refs/voidsworn/helpers/') -and
    -not "$_".StartsWith('refs/slot-pr-head/') -and
    -not "$_".StartsWith('refs/slot-pr-stage/')
  }).Count -gt 0) { return $true }
  return (Test-SlotPullHeadCached $sha)
}
function Get-CheckoutHoldRef($attempt, $name) {
  # Issue 3180 (Artoo on PR 3181): a fresh checkout borrows the mirror's objects, so the mirror keeps one ref per checkout
  # on its pin for as long as the checkout is kept, even when the pin was already cached on a branch that may later be
  # deleted, force-pushed and pruned. Dropped with the checkout (Drop-Proven); the mirror fetches never touch refs/voidsworn.
  $job = Split-Path -Leaf (Split-Path -Parent $attempt)
  $leaf = Split-Path -Leaf $attempt
  if ("$job/$leaf/$name" -notmatch '\A[A-Za-z0-9_-]+/[A-Za-z0-9_.-]+/[A-Za-z0-9_-]{1,40}\z' -or $leaf.EndsWith('.')) { throw "no hold ref name for checkout $attempt $name" }
  return "refs/voidsworn/checkouts/$job/$leaf/$name"
}
function Assert-Rebuildable($repo) {
  # Every local branch and HEAD is a commit the shared mirror holds, or a two-parent merge (PAINT_BASE) of mirror commits
  # that git merges again to exactly the same tree (Artoo on PR 1498: a merge with its own conflict edits is work).
  # Every ref the checkout has (branches, tags, notes, any other; HEAD too) is checked, peeled to its commit. Only
  # refs/remotes/ is left out: those are copies of the mirror's own refs, never local work. A ref that is not a branch
  # (a tag, notes, anything else) carries its own name and object (an annotated tag's message), so the mirror must hold
  # that same ref name with that exact object, or the checkout stays (Artoo on PR 1498).
  $stash = @(Run-Git -C $repo for-each-ref '--format=%(objectname)' refs/stash | Where-Object { $_ })
  if ($stash.Count) { throw 'it has a stash' }
  $tips = @((Run-Git -C $repo rev-parse HEAD) | Select-Object -Last 1)
  # Issue 1396 (review of PR 1592): a detached checkout can go back to its pin and look clean while its reflog still holds
  # a commit made there, and a linked worktree can hold work under this .git. Every commit in the reflog of HEAD and of
  # each local branch counts as a tip (remote-tracking reflogs are copies of the mirror's history), and a second
  # worktree keeps the checkout.
  $worktrees = @(Run-Git -C $repo worktree list --porcelain | Where-Object { "$_".StartsWith('worktree ') })
  if ($worktrees.Count -ne 1) { throw "it has $($worktrees.Count) worktrees, not 1" }
  $logged = @('HEAD') + @(Run-Git -C $repo for-each-ref '--format=%(refname)' refs/heads/ | Where-Object { $_ })
  foreach ($ref in $logged) {
    if (-not (Test-Path -LiteralPath (Join-Path (Join-Path $repo '.git') (Join-Path 'logs' $ref)) -PathType Leaf)) { continue }
    $tips += @(Run-Git -C $repo reflog show '--format=%H' $ref -- | Where-Object { "$_" -match '\A[0-9a-f]{40}\z' })
  }
  foreach ($line in @(Run-Git -C $repo for-each-ref '--format=%(objectname) %(refname)' | Where-Object { $_ })) {
    $own, $name = "$line".Trim() -split ' ', 2
    if ($name.StartsWith('refs/remotes/') -or $name.StartsWith('refs/heads/')) { continue }
    $ErrorActionPreference = 'Continue'
    $theirs = @(& $gitExe --git-dir $mirror show-ref --verify $name 2>$null)
    $ErrorActionPreference = 'Stop'
    if ($LASTEXITCODE -ne 0 -or -not $theirs.Count -or "$($theirs[0])".Trim() -ne "$own $name") { throw "ref $name is not in the shared mirror with the same object" }
  }
  foreach ($ref in @(Run-Git -C $repo for-each-ref '--format=%(refname)' | Where-Object { $_ -and -not "$_".StartsWith('refs/remotes/') })) {
    $peeled = $null
    try { $peeled = (Run-Git -C $repo rev-parse --verify -q "$ref^{commit}") | Select-Object -Last 1 } catch { $peeled = $null }
    if (-not $peeled) { throw "ref $ref does not name a commit" }
    $tips += $peeled
  }
  foreach ($t in ($tips | Sort-Object -Unique)) {
    if (Test-InMirror $t) { continue }
    # not on a mirror ref: only a two-parent merge git rebuilds exactly (below) may go
    $parents = @(((Run-Git -C $repo rev-list --parents -n 1 $t) | Select-Object -Last 1) -split ' ' | Select-Object -Skip 1)
    if ($parents.Count -ne 2) { throw "commit $t is on no branch or tag of the shared mirror" }
    foreach ($p in $parents) { if (-not (Test-InMirror $p)) { throw "commit $p (a parent of $t) is on no branch or tag of the shared mirror" } }
    $tree = (Run-Git -C $repo rev-parse "$t^{tree}") | Select-Object -Last 1
    $again = $null
    try { $again = (Run-Git -C $repo merge-tree --write-tree $parents[0] $parents[1]) | Select-Object -First 1 } catch { $again = $null }
    if ("$again".Trim() -ne $tree) { throw "merge $t is on no branch or tag of the shared mirror and git does not rebuild its exact tree from its parents" }
  }
}
function Get-TreeBytes($path) {
  # read only, links not followed. Issue 1739: with disk_space.ps1, the bytes removal would really free (a hard link
  # shared with a file outside the tree counts nothing).
  $tally = $null; if (Get-Command New-FreeTally -ErrorAction SilentlyContinue) { $tally = New-FreeTally }
  $bytes = [long]0
  $pending = New-Object 'Collections.Generic.Stack[IO.DirectoryInfo]'
  $pending.Push((Get-Item -LiteralPath $path -Force))
  while ($pending.Count) {
    foreach ($e in @($pending.Pop().EnumerateFileSystemInfos())) {
      if ($e.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
      if ($e -is [IO.DirectoryInfo]) { $pending.Push($e) } else { $bytes += $e.Length; if ($tally) { Add-FreeTally $tally $e } }
    }
  }
  if ($tally) { return (Complete-FreeTally $tally).Free }
  return $bytes
}
function Invoke-WithPinnedMirror($pin, [scriptblock]$then) {
  # Under the mirror writers' lock: make the shared mirror on first use, fetch it only when the pin is missing, then run
  # $then (a clone or a slot fetch from the mirror) while the lock is still held.
  $lock = $null; $deadline = [DateTime]::UtcNow.AddMinutes(30)
  while (-not $lock) {
    try { $lock = [IO.File]::Open($mirror + '.lock', 'OpenOrCreate', 'ReadWrite', 'None') }
    catch [IO.IOException] { if ([DateTime]::UtcNow -ge $deadline) { throw 'shared repo copy stayed locked for 30 minutes' }; Start-Sleep -Milliseconds 500 }
  }
  try {
    if (-not (Test-Path -LiteralPath (Join-Path $mirror 'HEAD'))) { Run-Git init -q --bare $mirror | Out-Null; Run-Git --git-dir $mirror remote add --mirror=fetch origin $source | Out-Null }
    if ((Run-Git --git-dir $mirror config --get remote.origin.url) -ne $source) { throw 'shared repo copy has an unexpected origin; kept unchanged' }
    $ErrorActionPreference = 'Continue'
    & $gitExe --git-dir $mirror cat-file -e "$pin^{commit}" 2>$null
    $have = $LASTEXITCODE -eq 0
    $ErrorActionPreference = 'Stop'
    if (-not $have) {
      Write-Output "fetching the shared mirror for $pin"
      Run-Git --git-dir $mirror -c http.lowSpeedLimit=1000 -c http.lowSpeedTime=60 fetch -q --no-prune --no-prune-tags --no-auto-maintenance --no-tags --refmap= origin '+refs/heads/main:refs/heads/main' "+${pin}:refs/voidsworn/pins/$pin" | Out-Null
      Run-Git --git-dir $mirror symbolic-ref HEAD refs/heads/main | Out-Null
    }
    Run-Git --git-dir $mirror cat-file -e "$pin^{commit}" | Out-Null
    & $then
  } finally { $lock.Dispose() }
}

# ---------------------------------------------------------------------------------------------- warm slots (issue 1659)
# Ryan, Nov 22 2026 (Wave 2.1): a job resets a warm slot to its pin instead of making a fresh checkout per attempt (about
# one slot's worth of real space: the ships copy and import cache are not linked). The names and buffer come
# from facts.json; slot_cpu is for CPU jobs.
# Each holds one reused `clone --local` of repo-mirror.git in repo\,
# so git objects stay hardlinked and the mirror's locking is unchanged. A slot's lease (.slot-lease) is held open by a
# hidden holder process for the whole job; it lets go when the job's cmd exits or the tail asks (slotrelease). Before a
# reset, anything not explained by the last attempt's write ledger is saved into that job's attempt.
# When that cannot be done the slot is set aside with hold.txt
# for the Board and another slot is used. The reset keeps the import cache, non-ship *.import sidecars and the
# unchanged fleet with its local sidecars. It deletes only inside voidsworn_test\slots.
$slotsRoot = Join-Path $vt 'slots'
function Get-SlotNames($kind) {
  if ($kind -eq 'gpu') { return (Get-PcGpuFacts).warmSlots }
  if ($kind -eq 'cpu') { return @('slot_cpu') }
  throw "OJ_SLOT_KIND must be gpu or cpu, got: $kind"
}
function Get-AllWarmSlotNames { (Get-SlotNames gpu) + (Get-SlotNames cpu) }
function Get-WarmSlotLabel($name) { if ($name -ceq 'slot_cpu') { 'CPU slot' } else { 'GPU slot' } }
function Get-CheckedCacheSlot($attempt) {
  $held = Get-HeldSlot $attempt
  if (-not $held -or (Split-Path -Parent $held.Dir) -ine $slotsRoot -or
      (Split-Path -Leaf $held.Dir) -notin (Get-AllWarmSlotNames)) { throw 'no matching warm slot' }
  Assert-SlotDir $held.Dir
  return $held.Dir
}
function Write-SlotLedger($dir, $ledger) {
  $file = Join-Path $dir 'write_ledger.json'
  $temp = Join-Path $dir ("write_ledger_" + [guid]::NewGuid().ToString('N') + '.tmp')
  Assert-NoLinks $file
  try {
    [IO.File]::WriteAllText($temp, ($ledger | ConvertTo-Json -Depth 8 -Compress))
    if ([IO.File]::Exists($file)) { [IO.File]::Replace($temp, $file, "$temp.old") }
    else { [IO.File]::Move($temp, $file) }
  } finally { [IO.File]::Delete($temp); [IO.File]::Delete("$temp.old") }
}
function Read-SlotLedger($dir) {
  $file = Join-Path $dir 'write_ledger.json'
  Assert-NoLinks $file
  if (-not [IO.File]::Exists($file)) { return }
  try {
    $ledger = [IO.File]::ReadAllText($file) | ConvertFrom-Json
    if ($ledger.clean -ceq (Get-SlotUseStamp $dir) -and $ledger.head -cmatch '\A[0-9a-f]{40}\z' -and
        $ledger.token -cmatch '\A[0-9a-f]{32}\z') { return $ledger }
  } catch { Write-Warning "slot ledger unreadable: $file" }
}
function Add-SlotWrites($ledger, $writer, $writes) {
  # One latest write per path. Replacing its bytes also replaces its earlier proof.
  $entries = [Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal)
  $changed = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
  foreach ($entry in $ledger.entries) { if ($entry) { $entries[$entry.path] = $entry } }
  foreach ($entry in $writes) {
    $entries[$entry.path] = @{
      path = $entry.path; hash = $entry.hash; size = $entry.size; writer = $writer; rebuildable = [bool]$entry.rebuildable
    }
    if ($entry.rollback_hull) { $entries[$entry.path].rollback_hull = $entry.rollback_hull }
    $null = $changed.Add($entry.path)
  }
  $ledger.entries = @($entries.Values)
  $ledger.receipts = @($ledger.receipts | Where-Object { $_.path -and -not $changed.Contains($_.path) })
}
function Assert-SlotWritePath($root, $rel) {
  if ($rel -match '[\\:\x00-\x1f]|(?:^|/)\.git(?:/|$)') { throw "invalid slot write path: $rel" }
  return Assert-PayloadPath $root $rel
}
function Test-Stage7RollbackPath($rel) {
  return $rel -cmatch '\Agodot/\.stage7-replaced-[^/]+/'
}
function Test-SlotCachePath($rel) {
  return ($rel -cmatch '\Agodot/\.godot/|(?:\A|/)__pycache__/|\.(?:import|uid|pyc)\z' -and
    -not (Test-Stage7RollbackPath $rel))
}
function Get-SlotStatusRows($repo) {
  $status = @(Run-Git --no-optional-locks -C $repo -c core.quotepath=false status --porcelain=v1 -z --no-renames --untracked-files=all --ignored=traditional)
  foreach ($row in (($status -join "`n") -split "`0")) {
    if (-not $row) { continue }
    if ($row.Length -lt 4) { throw 'invalid slot status row' }
    @{ code = $row.Substring(0, 2); path = $row.Substring(3) }
  }
}
function Get-SlotWriteFiles($repo, [string[]]$scopes, [switch]$SkipGenerated) {
  # Writers name exact files/trees, or a final-component glob for the writer's own temporary directories.
  $files = [Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal)
  $pending = [Collections.Generic.Stack[IO.FileSystemInfo]]::new()
  foreach ($rel in $scopes) {
    if ($rel -match '[*?]') {
      if ($rel -notmatch '\A([^*?]+)/([^/\\:\x00-\x1f]+)\z') { throw "invalid slot write scope: $rel" }
      $parent = Assert-SlotWritePath $repo $Matches[1]
      $pattern = Split-Path -Leaf $rel
      if ([IO.Directory]::Exists($parent)) {
        foreach ($item in [IO.DirectoryInfo]::new($parent).EnumerateFileSystemInfos($pattern)) { $pending.Push($item) }
      }
    } else {
      $file = Assert-SlotWritePath $repo $rel
      $item = Get-Item -LiteralPath $file -Force -ErrorAction SilentlyContinue
      if ($item) { $pending.Push($item) }
    }
  }
  while ($pending.Count) {
    $item = $pending.Pop()
    if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint -or $item.Name -ieq '.git') { throw "unexpected link or Git metadata in slot write scope: $($item.FullName)" }
    if ($item -is [IO.DirectoryInfo]) {
      foreach ($child in $item.EnumerateFileSystemInfos()) { $pending.Push($child) }
    } else {
      $rel = $item.FullName.Substring($repo.Length + 1).Replace('\', '/')
      if ($SkipGenerated -and (Test-SlotCachePath $rel)) {
        $ignored = Get-PCGitOutput $gitExe @('-C', $repo, 'check-ignore', '--quiet', '--', $rel)
        if ($ignored.Code -eq 0) { continue }
        if ($ignored.Code -ne 1) { throw "could not check the cache rule for $rel" }
      }
      $files[$rel] = @{ path = $rel; hash = Hash $item.FullName; size = $item.Length }
    }
  }
  return $files
}
function Get-SlotWriteSnapshot($repo, [string[]]$scopes) {
  if ($scopes.Count -ne 1 -or $scopes[0] -cne '.') { return (Get-SlotWriteFiles $repo $scopes -SkipGenerated) }
  # A hook can write anywhere in its own checkout. Snapshot non-cache changes on both sides of the hook,
  # without hashing the clean tree. A dirty path that already had the same bytes is not a hook write.
  $files = [Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal)
  foreach ($row in (Get-SlotStatusRows $repo)) {
    $rel = $row.path
    if ($row.code -ceq '!!' -and (Test-SlotCachePath $rel)) { continue }
    $file = Assert-SlotWritePath $repo $rel
    $item = Get-Item -LiteralPath $file -Force -ErrorAction SilentlyContinue
    if ($item -is [IO.FileInfo]) { $files[$rel] = @{ path = $rel; hash = Hash $file; size = $item.Length } }
    elseif (-not $item -and $row.code[1] -ceq 'D') { $files[$rel] = @{ path = $rel; hash = 'deleted'; size = 0 } }
  }
  return $files
}
function Get-SlotOutputRoot($path) {
  if (-not $path -or -not [IO.Path]::IsPathRooted($path)) { throw 'slot output path must be absolute' }
  $out = [IO.Path]::GetFullPath($path).TrimEnd('\', '/')
  Assert-NoLinks $out
  if ($out -ieq $slotsRoot -or $out.StartsWith($slotsRoot + $sep, [StringComparison]::OrdinalIgnoreCase) -or
      -not (Test-PlainDir (Get-Item -LiteralPath $out -Force))) { throw 'slot outputs must be saved outside slots on the PC' }
  return $out
}
function Test-SlotShipOutput($out, $stamp) {
  try {
    $root = Get-SlotOutputRoot $out
    $marker = Assert-SlotWritePath $root 'slot_output_stamp.txt'
    return ([IO.File]::Exists($marker) -and [IO.File]::ReadAllText($marker) -ceq $stamp)
  } catch { return $false }
}
function Find-SlotShipOutput($out, $stamp) {
  try {
    if ((Split-Path -Leaf $out) -cne 'out') { return }
    if (Test-SlotShipOutput $out $stamp) { return $out }
    $job = Get-SlotOutputRoot (Split-Path -Parent $out)
    $match = $null
    foreach ($archive in (Get-ChildItem -LiteralPath $job -Directory -Filter 'out_before_*' -Force)) {
      if ($archive.Name -cnotmatch '\Aout_before_[0-9]{8}_[0-9]{6}_[0-9]{7}\z' -or
          -not (Test-SlotShipOutput $archive.FullName $stamp)) { continue }
      if ($match) { return } # More than one archived folder claims this attempt.
      $match = $archive.FullName
    }
    return $match
  } catch { return } # An unreadable output cannot prove a saved copy.
}
function Test-SlotSavedCopy($receipt, $entry, $size) {
  if (-not $receipt -or $receipt.writer -cne $entry.writer -or $receipt.hash -cne $entry.hash) { return $false }
  $out = Get-SlotOutputRoot $receipt.output
  $copy = Assert-SlotWritePath $out $receipt.saved_path
  $item = Get-Item -LiteralPath $copy -Force -ErrorAction SilentlyContinue
  return ($item -is [IO.FileInfo] -and $item.Length -eq $size -and (Hash $copy) -ceq $entry.hash)
}
function Get-Stage7WriteHull($scopes) {
  $hulls = @($scopes -cmatch '\Agodot/assets/ships/[A-Za-z0-9_-]+\z')
  if ($hulls.Count -eq 1) { return $hulls[0].Substring('godot/assets/ships/'.Length) }
}
function Test-SlotRebuildableWrite($rel, $pending, $hull) {
  if (Test-Stage7RollbackPath $rel) { return $false }
  if ($pending.writer -ceq 'bench-hook') { return $rel -cin $pending.hook_inputs }
  # Only the three generated scenes for the hull named by this install, not the whole gen tree.
  return ($hull -and $rel -cin @("godot/gen/ships/$hull.scn", "godot/gen/damage/${hull}_damage.scn", "godot/gen/wreck/${hull}_wreck.scn"))
}
function Test-Stage7RollbackBlob($repo, $head, $rel, $hull) {
  if ($rel -cnotmatch '\Agodot/\.stage7-replaced-[^/]+/(?:previous|failed)/(.+)\z') { return $false }
  $tail = $Matches[1]
  # These are the backup names used by tools/recipe/manifest_merge.py.
  $original = switch -CaseSensitive -Regex ($tail) {
    '\Aasset_manifest\.json\z' { 'godot/assets/ships/manifest.json'; break }
    '\Acache_manifest\.json\z' { 'godot/gen/manifest.json'; break }
    '\Aship\.scn\z' { if ($hull -cmatch '\A[A-Za-z0-9_-]+\z') { "godot/gen/ships/$hull.scn" }; break }
    '\A[A-Za-z0-9_-]+/.+\z' { "godot/assets/ships/$tail"; break }
  }
  if (-not $original) { return $false }
  $tree = Get-PCGitOutput $gitExe @('--no-replace-objects', '-C', $repo, 'ls-tree', '--full-tree', $head, '--', ":(top,literal)$original")
  if ($tree.Code -ne 0 -or $tree.Stdout.Count -ne 1 -or $tree.Stdout[0] -cnotmatch '\A100[0-7]{3} blob ([0-9a-f]{40})\t') { return $false }
  $blob = $Matches[1]
  $raw = Get-PCGitOutput $gitExe @('-C', $repo, 'hash-object', '--no-filters', '--', $rel)
  return ($raw.Code -eq 0 -and $raw.Stdout.Count -eq 1 -and $raw.Stdout[0] -ceq $blob)
}
function Update-SlotWrites($attempt, $mode, $writer, $arg) {
  if ($writer -cnotmatch '\A[a-z][a-z0-9_-]*\z' -or $writer -eq 'fleet') { throw 'invalid slot writer name' }
  Assert-NoLinks (Join-Path $attempt 'slot.txt')
  $held = Get-HeldSlot $attempt
  $dir = Get-CheckedCacheSlot $attempt
  $repo = Join-Path $dir 'repo'
  Assert-NoLinks $repo
  $lock = Open-SlotReviewLock (Join-Path $dir '.slot-reset') $false
  try {
    if (-not (Test-SlotHeld $dir $held.Token) -or (Test-SlotHold $dir)) { throw 'slot write lease lost or held' }
    $last = Get-SlotLastUse $dir
    $ledger = Read-SlotLedger $dir
    if ($last.attempt -cne $attempt -or -not $ledger -or $ledger.token -cne $held.Token) { throw 'slot write ledger does not match this lease' }
    switch ($mode) {
      'begin' {
        if ($ledger.pending) { throw "unfinished slot write: $($ledger.pending.writer)" }
        $scopes = @($Paths + @($arg -split ';') | Where-Object { $_ } | Select-Object -Unique)
        if (-not $scopes.Count) { throw 'slot write needs at least one path' }
        $inputs = @()
        if ($writer -ceq 'bench-hook') {
          # Snapshot all hook writes, but only exact inputs declared before it runs can be rebuilt.
          $inputs = @($env:LB_PRE_SCOPE -split ';' | Where-Object { $_ })
          foreach ($inputPath in $inputs) {
            if ($inputPath -match '[*?]') { throw "bench input must be an exact path: $inputPath" }
            $null = Assert-SlotWritePath $repo $inputPath
          }
        }
        $before = Get-SlotWriteSnapshot $repo $scopes
        $ledger.pending = @{ writer = $writer; scopes = $scopes; before = @($before.Values); hook_inputs = $inputs }
      }
      'end' {
        if (-not $ledger.pending -or $ledger.pending.writer -cne $writer) { throw 'slot write did not begin for this writer' }
        $scopes = $ledger.pending.scopes
        $dirtyOnly = $scopes.Count -eq 1 -and $scopes[0] -ceq '.'
        $after = Get-SlotWriteSnapshot $repo $scopes
        $writes = [Collections.Generic.List[object]]::new()
        foreach ($entry in $ledger.pending.before) {
          if (-not $after.ContainsKey($entry.path)) {
            # In a dirty-only snapshot a path can disappear because the hook restored the pin's bytes.
            if (-not $dirtyOnly) { $writes.Add(@{ path = $entry.path; hash = 'deleted'; size = 0 }) }
            continue
          }
          if ($entry.hash -cne $after[$entry.path].hash) { $writes.Add($after[$entry.path]) }
          $null = $after.Remove($entry.path)
        }
        foreach ($entry in $after.Values) { $writes.Add($entry) }
        $hull = if ($writer -ceq 'stage7') { Get-Stage7WriteHull $scopes }
        foreach ($entry in $writes) {
          $entry.rebuildable = Test-SlotRebuildableWrite $entry.path $ledger.pending $hull
          if ($hull -and $entry.path -cmatch '\Agodot/\.stage7-replaced-[^/]+/(?:previous|failed)/ship\.scn\z') { $entry.rollback_hull = $hull }
        }
        Add-SlotWrites $ledger $writer $writes
        $ledger.pending = $null
      }
      'saved' {
        if ($ledger.pending -or -not $arg) { throw 'cannot seal unfinished slot writes or missing outputs' }
        $out = Get-SlotOutputRoot $arg
        $proof = [Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal)
        foreach ($pair in @($Evidence | ForEach-Object { $_ -split ';' })) {
          $from, $to = $pair -split '=', 2
          if (-not $from -or -not $to) { throw 'slot save evidence needs a checkout path and an output path' }
          $sourcePath = Assert-SlotWritePath $repo $from
          $targetPath = Assert-SlotWritePath $out $to
          $live = Get-SlotWriteFiles $repo @($from)
          $saved = Get-SlotWriteFiles $out @($to)
          if (-not $live.Count -or $live.Count -ne $saved.Count) { throw "slot output copy does not match $from" }
          foreach ($entry in $live.Values) {
            $key = $to + $entry.path.Substring($from.Length)
            if (-not $saved.ContainsKey($key) -or $saved[$key].hash -cne $entry.hash) { throw "slot output copy differs for $($entry.path)" }
            $proof[$entry.path] = @{ writer = $writer; path = $entry.path; hash = $entry.hash; output = $out; saved_path = $key }
          }
        }
        if (-not $proof.Count) { throw 'slot save receipt has no verified files' }
        if ($writer -ceq 'stage7' -and $last.name -ceq 'ship' -and
            (Split-Path -Leaf $attempt) -cmatch '\Aout_slot_[0-9]{8}_[0-9]{6}_[0-9]{7}\z' -and
            $out -ieq (Join-Path (Split-Path -Parent $attempt) 'out')) {
          # The ship wrapper renames the whole out folder before the next lease. The stamp moves with it.
          $marker = Assert-SlotWritePath $out 'slot_output_stamp.txt'
          if (-not [IO.File]::Exists($marker)) {
            $bytes = [Text.Encoding]::ASCII.GetBytes($ledger.clean)
            $stream = [IO.File]::Open($marker, 'CreateNew', 'Write', 'None')
            try { $stream.Write($bytes, 0, $bytes.Length) } finally { $stream.Dispose() }
          }
          if ([IO.File]::ReadAllText($marker) -cne $ledger.clean) { throw 'ship output belongs to a different slot checkout' }
          foreach ($receipt in $proof.Values) { $receipt.ship_output = $true }
        }
        $ledger.receipts = @($ledger.receipts | Where-Object { $_.path -and -not $proof.ContainsKey($_.path) }) + @($proof.Values)
      }
      'published' {
        $pin = $arg
        $branch = $Paths[0]
        if ($pin -cnotmatch '\A[0-9a-f]{40}\z' -or $branch -cnotmatch '\Acodex/issue-[1-9][0-9]*(?:-partial)?\z' -or
            (Run-Git -C $repo rev-parse HEAD) -cne $pin -or -not (Test-InMirror $pin -Slot -LocalOnly)) { throw 'slot publication is not confirmed' }
        # Committed writes use Git blob hashes. This receipt never authorizes discarding dirty worktree/index bytes.
        $hashes = @(Run-Git -C $repo -c core.quotepath=false diff --raw --no-renames --no-abbrev $ledger.head $pin --)
        $ledger.publication = @{ writer = $writer; head = $pin; ref = "refs/heads/$branch"; changes = $hashes }
      }
      default { throw 'slotwrite expects begin, end, saved or published' }
    }
    if (-not (Test-SlotHeld $dir $held.Token)) { throw 'slot write lease lost before recording' }
    Write-SlotLedger $dir $ledger
  } finally { $lock.Dispose() }
}
function Update-WorldCache($attempt, $mode) {
  if ($mode -notin 'open', 'save') { throw 'worldcache expects open or save' }
  $slot = Get-CheckedCacheSlot $attempt
  # Old Godot pins write key.tmp and used.json.tmp by fixed names. Share only completed
  # maps, via hard links, with a private writer directory per checkout lease.
  $root = Join-Path $slotsRoot 'world_bakes_v3'
  $local = Join-Path $slot 'world_bakes_v3'
  foreach ($dir in $root, $local) {
    $null = [IO.Directory]::CreateDirectory($dir)
    if (-not (Test-PlainDir (Get-Item -LiteralPath $dir -Force))) { throw "not a plain world cache: $dir" }
  }
  try { $lock = [IO.File]::Open((Join-Path $root '.lock'), 'OpenOrCreate', 'ReadWrite', 'None') }
  catch [IO.IOException] { return $local } # Use the warm local view if another slot is publishing.
  try {
    $from, $to = if ($mode -eq 'open') { $root, $local } else { $local, $root }
    $maps = { param($folder)
      Get-ChildItem -LiteralPath $folder -File | Where-Object {
        $_.Name -cmatch '\A[0-9a-f]{64}\.(?:bake|bc7|png)\z' -and
        -not ($_.Attributes -band [IO.FileAttributes]::ReparsePoint)
      }
    }
    $known = @(& $maps $to)
    $bytes = [long](($known | Measure-Object Length -Sum).Sum)
    $cap = 500MB # world_bake.gd CACHE_CAP_BYTES
    foreach ($file in @(& $maps $from) | Sort-Object LastWriteTimeUtc -Descending) {
      $dst = Join-Path $to $file.Name
      if ((Test-Path -LiteralPath $dst) -or $file.Length -gt $cap) { continue }
      if ($mode -eq 'save') {
        while ($bytes + $file.Length -gt $cap -and $known.Count) {
          $old = $known | Sort-Object LastWriteTimeUtc | Select-Object -First 1
          [IO.File]::Delete($old.FullName)
          $bytes -= $old.Length
          $known = @($known | Where-Object Name -cne $old.Name)
        }
      }
      if ($bytes + $file.Length -gt $cap) { continue }
      $null = New-Item -ItemType HardLink -Path $dst -Target $file.FullName
      $bytes += $file.Length
      if ($mode -eq 'save') { $known += Get-Item -LiteralPath $dst }
    }
  } finally { $lock.Dispose() }
  return $local
}
function Get-ColdGpuSlotHold($dir, $facts) {
  $name = Split-Path -Leaf $dir
  if ([array]::IndexOf($facts.warmSlots, $name) -lt $facts.alwaysAvailableWarmSlots -or
      (Test-Path -LiteralPath (Join-Path $dir 'repo'))) { return }
  $disk = Get-PcDiskSettings (Join-Path $vt 'work217/runner_settings.txt')
  $need = $disk.Floor + $facts.warmSlotGiB
  $drive = New-Object IO.DriveInfo([IO.Path]::GetPathRoot($vt))
  $free = Read-PcFreeBytes $drive
  if ($free -le $need * 1GB) { return ('{0}: disk has {1:F2} GiB free, need > {2} GiB to seed' -f $name, ($free / 1GB), $need) }
}
function Get-OwnerProcess {
  # The cmd.exe running the job bat is this script's parent; its exit ends the lease.
  if ($test -and $env:PC_TEST_SLOT_OWNER_PID) { return [int]$env:PC_TEST_SLOT_OWNER_PID }
  if ($unix) { return (Get-Process -Id $PID).Parent.Id }
  return [int](Get-CimInstance Win32_Process -Filter "ProcessId=$PID").ParentProcessId
}
function Invoke-DiskProgress($phase) {
  # Issue 3759: after a write-heavy step finished, lower this job's setup disk lease to what it still has to write
  # (gpu_slots.js after_checkout, after_import, after_export). Lower only, never a new lease, never a GPU claim.
  # Best effort: any refusal keeps the larger lease and never fails the step. The lease and the marker belong to the
  # head's attempt (OJ_OUT, or the queue token); a slot or ship_job folder passed to the caller is not that attempt.
  # The head re-reserves the full checkout envelope before a later checkout when <OJ_OUT>\disk_lowered.txt exists, so the
  # marker is written BEFORE the lease is lowered (Artoo on PR 3761): a marker that cannot be written keeps the lease.
  $savedExit = $global:LASTEXITCODE
  $marker = $null; $created = $false; $unchanged = $false
  try {
    if ($env:OJ_OUT) {
      $marker = Join-Path $env:OJ_OUT 'disk_lowered.txt'
      $created = -not [IO.File]::Exists($marker)
      [IO.File]::WriteAllText($marker, "$phase $([DateTime]::UtcNow.ToString('o'))`r`n")
    } elseif (-not $env:PC_GPU_QUEUE_TOKEN) { return }
    $helper = Join-Path (Split-Path -Parent $PSScriptRoot) 'gpu_slots.js'
    $lines = @(& node $helper disk-guard $vt $phase (Get-OwnerProcess) '' 2>&1 | ForEach-Object { [string]$_ })
    $text = $lines -join ' '
    $unchanged = $LASTEXITCODE -eq 0 -and $text -match '\ADISK_OK .*"lowered":false'
    Write-Output "disk lease ${phase}: $text"
  } catch { Write-Output "disk lease ${phase}: kept, $($_.Exception.Message)" }
  finally {
    # Drop a marker this call armed only when the helper said plainly that nothing was lowered. Any doubt keeps it:
    # the cost is one needless recheck before a later checkout.
    if ($created -and $unchanged) { try { [IO.File]::Delete($marker) } catch { } }
    $global:LASTEXITCODE = $savedExit
  }
}
function Get-ProcStart($id) {
  # tests (Linux): a killed process nobody has reaped yet still lists; it has ended all the same
  if ($unix -and (Test-Path -LiteralPath "/proc/$id/status") -and ([IO.File]::ReadAllText("/proc/$id/status") -match '(?m)^State:\s+Z')) { return [long]0 }
  try { return (Get-Process -Id $id -ErrorAction Stop).StartTime.ToUniversalTime().Ticks } catch { return [long]0 }
}
function Test-SameProcess($id, $start) {
  # still the job's own process, not a later one given the same id (Linux reads start times to about a second)
  $now = Get-ProcStart $id
  return $now -and [Math]::Abs($now - $start) -lt 20000000
}
function Assert-SlotDir($dir) {
  # The slots folder and the slot itself are plain folders (a link would send the reset's deletes elsewhere).
  foreach ($p in @($slotsRoot, $dir)) {
    $i = Get-Item -LiteralPath $p -Force
    if (-not ($i -is [IO.DirectoryInfo]) -or ($i.Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw "not a plain folder: $p" }
  }
}
function Start-SlotHolder($dir, $owner, $ownerStart, $token, $attempt) {
  $env:OJ_SLOT_DIR = $dir; $env:OJ_SLOT_OWNER = "$owner"; $env:OJ_SLOT_OWNER_START = "$ownerStart"; $env:OJ_SLOT_TOKEN = $token
  $env:OJ_SLOT_ATTEMPT = $attempt
  $exe = (Get-Process -Id $PID).Path
  $argList = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $PSCommandPath, 'slothold')
  # tests (Linux): the holder must not keep the caller's output pipes open
  if ($unix) { $null = Start-Process -FilePath $exe -ArgumentList $argList -RedirectStandardOutput '/dev/null' -RedirectStandardError (Join-Path $dir "holder_$token.err") }
  else { $null = Start-Process -WindowStyle Hidden -FilePath $exe -ArgumentList ($argList | ForEach-Object { if ($_ -match '\s') { '"' + $_ + '"' } else { $_ } }) }
}
function Get-SlotWaitMinutes { if ($env:OJ_SLOT_WAIT_MINUTES -match '\A[0-9]{1,4}\z') { return [int]$env:OJ_SLOT_WAIT_MINUTES }; return 360 }
function Get-SlotHoldMarker($dir) {
  # A daemon marker being cleared still holds the slot, just like hold.txt.
  $file = Get-Item -LiteralPath (Join-Path $dir 'hold.txt') -Force -ErrorAction SilentlyContinue
  if ($file) { return $file }
  return Get-ChildItem -LiteralPath $dir -Force -File -Filter 'hold.txt.*.clearing' -ErrorAction SilentlyContinue | Select-Object -First 1
}
function Get-SlotHoldInfo($dir, $file) {
  $age = [long][Math]::Max(0, [Math]::Floor(([DateTime]::UtcNow - $file.LastWriteTimeUtc).TotalSeconds))
  $reason = 'hold marker unreadable'
  $ledgerHold = $false
  if ($file -is [IO.FileInfo] -and -not ($file.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
    try {
      $reader = [IO.File]::OpenText($file.FullName)
      try { $line = $reader.ReadLine(); $ledgerHold = $reader.ReadToEnd() -cmatch '(?m)^Write ledger hold\.\r?$' } finally { $reader.Dispose() }
      if ($line) { $reason = $line }
    } catch { }
  }
  $old = $age -ge (Get-PcGpuFacts).holdAlertSeconds
  return @{ slot = (Split-Path -Leaf $dir); reason = $reason; age_seconds = $age; old = $old;
    held_at = $file.LastWriteTimeUtc.ToString('o'); marker = $file.Name; ledger_hold = $ledgerHold }
}
function Write-SlotBoardEvent($kind, $hold, $job, $archive = '') {
  $board = Join-Path $vt 'board'
  $log = Join-Path $board 'ALERT_gpu_slots.jsonl'
  try {
    Assert-NoLinks $log
    $null = [IO.Directory]::CreateDirectory($board)
    Assert-NoLinks $log
    $event = @{} + $hold
    $event.kind = $kind; $event.job = $job; $event.at = [DateTime]::UtcNow.ToString('o')
    if ($archive) { $event.archive = $archive }
    $bytes = [Text.Encoding]::UTF8.GetBytes(($event | ConvertTo-Json -Compress) + "`r`n")
    for ($i = 0; $i -lt 10; $i++) {
      try { $stream = [IO.File]::Open($log, 'Append', 'Write', 'Read'); break }
      catch [IO.IOException] { if ($i -eq 9) { throw }; Start-Sleep -Milliseconds 50 }
    }
    try { $stream.Write($bytes, 0, $bytes.Length) } finally { $stream.Dispose() }
    Write-Host "GPU slot $kind for ${job}: $($hold.slot), $($hold.age_seconds)s old, $($hold.reason)"
    return $true
  } catch {
    [Console]::Error.WriteLine("GPU slot $kind for ${job}: $($hold.slot), $($hold.age_seconds)s old, $($hold.reason) (board event write failed: $($_.Exception.Message))")
    return $false
  }
}
function Save-SlotReceipt($path, $data) {
  # The queue or slot reset lock serializes access. A receipt interrupted by a crash is not proof.
  Assert-NoLinks $path
  [IO.File]::WriteAllText($path, ($data | ConvertTo-Json -Compress))
}
function Read-SlotNote($path) {
  Assert-NoLinks $path
  if (Test-Path -LiteralPath $path -PathType Leaf) { return [IO.File]::ReadAllText($path).Trim() }
  return ''
}
function Get-LiveSlotOwner($dir) {
  $prev = Join-Path $dir 'owner.txt'
  if (Test-Path -LiteralPath $prev -PathType Leaf) {
    Assert-NoLinks $prev
    $txt = [IO.File]::ReadAllText($prev)
    if ($txt -notmatch '(?m)^released' -and $txt -match '(?m)^job process ([0-9]+) ([0-9]+)\r?$' -and
        (Test-SameProcess ([int]$Matches[1]) ([long]$Matches[2]))) { return [int]$Matches[1] }
  }
}
function Open-GpuWarmGate {
  Assert-NoLinks $slotsRoot
  $null = [IO.Directory]::CreateDirectory($slotsRoot)
  # The dispatcher and direct checkout both use this lock before selecting from the same capacity.
  return Open-SlotReviewLock (Join-Path $slotsRoot '.gpu-warm-admit') $false
}
function Get-GpuWarmSlotState {
  # Call under .gpu-warm-admit. A reservation covers only the gap between worker dispatch and the real lease.
  $facts = Get-PcGpuFacts
  $holds = @(); $free = @(); $reserved = @()
  foreach ($name in (Get-SlotNames gpu)) {
    $dir = Join-Path $slotsRoot $name
    Assert-NoLinks $dir
    if (Get-ColdGpuSlotHold $dir $facts) { continue }
    if ($file = Get-SlotHoldMarker $dir) { $holds += Get-SlotHoldInfo $dir $file; continue }
    $lease = $null
    try {
      $lease = Open-SlotReviewLock (Join-Path $dir '.slot-lease') $true
      if ($file = Get-SlotHoldMarker $dir) { $holds += Get-SlotHoldInfo $dir $file }
      elseif (-not (Get-LiveSlotOwner $dir)) { $free += $name }
    } catch [IO.IOException] { } finally { if ($lease) { $lease.Dispose() } }
  }
  foreach ($file in (Get-ChildItem -LiteralPath $slotsRoot -Force -File -Filter '.gpu-reserve-*')) {
    if ($file.Name -cnotmatch '\A\.gpu-reserve-([0-9a-f-]{36})\z') { continue }
    $token = $Matches[1]
    Assert-NoLinks $file.FullName
    $line = [IO.File]::ReadAllText($file.FullName)
    if ($line -match '\A([0-9]+) ([0-9]+)\z' -and (Test-SameProcess ([int]$Matches[1]) ([long]$Matches[2]))) {
      $reserved += $token
    } else { [IO.File]::Delete($file.FullName) } # Only the dead worker's reservation, never a checkout.
  }
  return @{ Free = $free; Holds = $holds; Reserved = $reserved }
}
function Test-GpuWarmQueueSlot($queue, $job, $worker, $token) {
  if ((Split-Path -Parent $queue) -ine $vt -or (Split-Path -Leaf $queue) -ne 'queue') { throw 'not the GPU watcher queue' }
  $batch = [IO.File]::ReadAllText((Join-Path $queue $job))
  # The GPU queue defaults to warm. Leave explicit fresh and CPU jobs to their own checkout paths.
  if ($batch -match '(?im)^[ \t]*set[ \t]+(?:"OJ_SLOTS=0"|"OJ_SLOT_KIND=cpu"|OJ_SLOTS=0|OJ_SLOT_KIND=cpu)[ \t]*\r?$') { return $true }
  try { $gate = Open-GpuWarmGate } catch [IO.IOException] { return $false }
  try {
    $state = Get-GpuWarmSlotState
    $holds = $state.Holds
    $free = $state.Free.Count -gt $state.Reserved.Count
    if ($free -and $token) {
      if ($token -cnotmatch '\A[0-9a-f-]{36}\z' -or $worker -notmatch '\A[1-9][0-9]*\z') { throw 'invalid warm reservation owner' }
      $start = Get-ProcStart ([int]$worker)
      if (-not $start) { return $false }
      $receipt = Join-Path $slotsRoot ".gpu-reserve-$token"
      Assert-NoLinks $receipt
      [IO.File]::WriteAllText($receipt, "$worker $start")
    }
  } finally { $gate.Dispose() }
  # Keep one poll receipt so a 5-second retry does not flood the Board. A new job, new hold, or old-age crossing reports again.
  $receipt = Join-Path $queue 'logs/gpu_warm_wait.json'
  Assert-NoLinks $receipt
  $seen = @()
  if (Test-Path -LiteralPath $receipt) {
    try { $seen = @((ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($receipt))).keys) }
    catch { Write-Warning 'GPU queue wait receipt unreadable, reporting current holds again' }
  }
  $next = @()
  foreach ($hold in $holds) {
    if ($hold.ledger_hold) { continue }
    if ($free -and -not $hold.old) { continue }
    $kind = if ($free) { 'hold-aged' } else { 'queue-wait' }
    $key = "$kind|$job|$($hold.slot)|$($hold.marker)|$($hold.held_at)|$($hold.old)|$($hold.reason)"
    if ($key -cin $seen -or (Write-SlotBoardEvent $kind $hold $job)) { $next += $key }
  }
  if (-not $free -and -not $holds.Count) {
    $key = "busy|$job"
    if ($key -cnotin $seen) { Write-Host "GPU queue waiting for ${job}: no free warm slot (leases or cold-slot disk floor)" }
    $next += $key
  }
  if (($next -join "`n") -cne ($seen -join "`n")) { Save-SlotReceipt $receipt @{ keys = $next } }
  return $free
}
function Enter-Slot($attempt) {
  # Takes a free slot of OJ_SLOT_KIND for this attempt (waits up to OJ_SLOT_WAIT_MINUTES, 360) and records it in the
  # attempt's slot.txt: "<slot folder>|<token>". Returns the slot folder.
  $kind = if ($env:OJ_SLOT_KIND) { $env:OJ_SLOT_KIND } else { 'gpu' }
  $names = Get-SlotNames $kind
  if ($env:OJ_SLOT_AVOID) {
    if ($env:OJ_SLOT_AVOID -notin $names) { throw 'slot to avoid is not in this slot group' }
    $names = @($names | Where-Object { $_ -ne $env:OJ_SLOT_AVOID })
    if (-not $names.Count) { throw 'comparison needs another slot in this group' }
  }
  if ($kind -eq 'gpu' -and $env:PC_GPU_QUEUE_RESUME -eq '1' -and $env:PC_GPU_QUEUE_JOB) {
    $previous = @(foreach ($name in $names) {
      try {
        $import = Get-SlotImportProof (Join-Path (Join-Path $slotsRoot $name) 'repo')
        if ($import.checkpoint -and $import.queue_job -ceq $env:PC_GPU_QUEUE_JOB) { $name }
      } catch { Write-Verbose "slot checkpoint not eligible: $name" }
    })
    $names = @($previous) + @($names | Where-Object { $_ -notin $previous })
  }
  $facts = if ($kind -eq 'gpu') { Get-PcGpuFacts }
  if (-not (Test-Path -LiteralPath $slotsRoot)) { $null = New-Item -ItemType Directory -Path $slotsRoot }
  $owner = Get-OwnerProcess; $ownerStart = Get-ProcStart $owner
  if (-not $ownerStart) { throw "cannot read the job's own process ($owner)" }
  $deadline = [DateTime]::UtcNow.AddMinutes((Get-SlotWaitMinutes)); $said = $false; $seen = @{}
  while ($true) {
    $diskHold = ''; $holds = @()
    $gate = $null; $candidates = $names; $reservation = $null
    try {
      if ($facts) {
        try { $gate = Open-GpuWarmGate } catch [IO.IOException] { $candidates = @() }
        if ($gate) {
          $state = Get-GpuWarmSlotState
          $holds = $state.Holds
          $token = $env:PC_GPU_QUEUE_TOKEN
          $otherReservations = @($state.Reserved | Where-Object { $_ -cne $token }).Count
          $candidates = if ($state.Free.Count -gt $otherReservations) { @($names | Where-Object { $_ -in $state.Free }) }
          if ($token -cin $state.Reserved) { $reservation = Join-Path $slotsRoot ".gpu-reserve-$token" }
        }
      }
      foreach ($n in $candidates) {
        $dir = Join-Path $slotsRoot $n
        if ($facts) {
          $why = Get-ColdGpuSlotHold $dir $facts
          if ($why) { $diskHold = $why; continue }
        }
        if (-not (Test-Path -LiteralPath $dir)) { $null = New-Item -ItemType Directory -Path $dir }
        Assert-SlotDir $dir
        if ($file = Get-SlotHoldMarker $dir) { $holds += Get-SlotHoldInfo $dir $file; continue }
        try { ([IO.File]::Open((Join-Path $dir '.slot-lease'), 'OpenOrCreate', 'ReadWrite', 'None')).Dispose() } catch [IO.IOException] { continue }
        $token = [guid]::NewGuid().ToString('N')
        Start-SlotHolder $dir $owner $ownerStart $token $attempt
        $ready = Join-Path $dir "holder_$token.txt"; $until = [DateTime]::UtcNow.AddSeconds(60); $got = ''
        while ([DateTime]::UtcNow -lt $until) {
          if (Test-Path -LiteralPath $ready) { $got = [IO.File]::ReadAllText($ready).Trim(); if ($got) { break } }
          Start-Sleep -Milliseconds 200
        }
        # Holds are read again under the new lease (Astra run 5 on PR 1835): a hold the PC daemon restored while this
        # claimant was between its two looks is seen here, and the slot is let go untouched.
        if ($got -like 'held *' -and (Test-SlotHeld $dir $token) -and (Test-SlotHold $dir)) {
          if ($file = Get-SlotHoldMarker $dir) { $holds += Get-SlotHoldInfo $dir $file }
          [IO.File]::WriteAllText((Join-Path $dir "release_$token"), 'held by hold.txt'); continue
        }
        if ($got -like 'held *' -and (Test-SlotHeld $dir $token)) {
          [IO.File]::WriteAllText((Join-Path $attempt 'slot.txt'), "$dir|$token`r`n")
          if ($reservation) { [IO.File]::Delete($reservation) }
          Write-Output "slot $n taken for $attempt (holder $($got.Substring(5)), job process $owner)"
          return $dir
        }
        if (-not $got) { [IO.File]::WriteAllText((Join-Path $dir "release_$token"), 'no answer') }
      }
    } finally { if ($gate) { $gate.Dispose() } }
    if ($kind -eq 'gpu') {
      foreach ($hold in $holds) {
        if ($hold.ledger_hold) { continue }
        $key = "$($hold.slot)|$($hold.held_at)|$($hold.old)|$($hold.reason)"
        if (-not $seen[$key] -and (Write-SlotBoardEvent 'runner-wait' $hold $attempt)) { $seen[$key] = $true }
      }
    }
    if ([DateTime]::UtcNow -ge $deadline) { throw "no free $kind slot after $(Get-SlotWaitMinutes) minutes ($($names -join ', '))" }
    if (-not $said) { Write-Output "waiting for a free $kind slot ($($names -join ', ')) $diskHold"; $said = $true }
    Start-Sleep -Seconds $(if ($test) { 1 } else { 15 })
  }
}
function Test-SlotHold($dir) {
  return [bool](Get-SlotHoldMarker $dir)
}
function Test-SlotHeld($dir, $token) {
  # Artoo on PR 1728: a holder stopped abruptly leaves its marker behind, so the marker alone proves nothing. All three
  # must hold: the marker names a holder process that still runs (same start time), owner.txt names this token (a later
  # holder rewrites it), and the lease file is locked right now.
  $ready = Join-Path $dir "holder_$token.txt"
  if (-not (Test-Path -LiteralPath $ready -PathType Leaf)) { return $false }
  if ([IO.File]::ReadAllText($ready).Trim() -notmatch '\Aheld ([0-9]+) ([0-9]+)\z') { return $false }
  if (-not (Test-SameProcess ([int]$Matches[1]) ([long]$Matches[2]))) { return $false }
  $own = Join-Path $dir 'owner.txt'
  if (-not (Test-Path -LiteralPath $own -PathType Leaf) -or -not ([IO.File]::ReadAllText($own) -match "(?m)^token $token\r?$")) { return $false }
  try { ([IO.File]::Open((Join-Path $dir '.slot-lease'), 'OpenOrCreate', 'ReadWrite', 'None')).Dispose(); return $false } catch [IO.IOException] { return $true }
}
function Get-HeldSlot($attempt) {
  # The slot this attempt holds, checked: its holder still answers for the token in slot.txt.
  $f = Join-Path $attempt 'slot.txt'
  if (-not (Test-Path -LiteralPath $f -PathType Leaf)) { return $null }
  $parts = [IO.File]::ReadAllText($f).Trim().Split('|')
  if ($parts.Count -ne 2) { throw "slot.txt not readable in $attempt" }
  if (-not (Test-SlotHeld $parts[0] $parts[1])) { throw "the lease on $($parts[0]) is no longer held for this attempt; nothing in it was touched" }
  return @{ Dir = $parts[0]; Token = $parts[1] }
}
function Get-HeldRecoveryFiles($repo, $relative) {
  if ([IO.Path]::IsPathRooted($relative) -or $relative -match '[:\\]|(?:^|/)\.\.?(/|$)') { throw "unsafe recovery path: $relative" }
  $path = Join-Path $repo $relative
  Assert-NoLinks $path
  $file = Get-Item -LiteralPath $path -Force -ErrorAction SilentlyContinue
  if ($file -is [IO.DirectoryInfo]) {
    foreach ($child in (Get-ChildItem -LiteralPath $path -Force)) { Get-HeldRecoveryFiles $repo "$relative/$($child.Name)" }
  } elseif ($file -is [IO.FileInfo]) {
    if ($relative.StartsWith('.git/objects/', [StringComparison]::Ordinal)) {
      # Exact mirror objects can be reused by recovery. Include every object the mirror does not have.
      $shared = Join-Path $mirror $relative.Substring(5)
      Assert-NoLinks $shared
      $copy = Get-Item -LiteralPath $shared -Force -ErrorAction SilentlyContinue
      if ($copy -is [IO.FileInfo] -and $copy.Length -eq $file.Length) {
        if (Get-Command Get-FileIdentity -ErrorAction SilentlyContinue) {
          $identity = Get-FileIdentity $path
          if ($identity -and $identity.Id -eq (Get-FileIdentity $copy.FullName).Id) { return }
        }
        if ((Hash $copy.FullName) -eq (Hash $path)) { return }
      }
    }
    @{ Path = $relative; File = $file }
  }
}
function Get-SlotUseStamp($dir) {
  $last = Join-Path $dir 'last_use.txt'
  Assert-NoLinks $last
  if (Test-Path -LiteralPath $last -PathType Leaf) { return Hash $last }
  return 'missing'
}
function Save-HeldSlotRecovery($dir, $why, $u, $jobHome = '') {
  $repo = Join-Path $dir 'repo'
  Assert-NoLinks (Join-Path $repo '.git')
  if (-not (Test-PlainDir (Get-Item -LiteralPath (Join-Path $repo '.git') -Force))) { throw 'slot Git directory is not plain' }
  if (Test-Path -LiteralPath (Join-Path $repo '.git/objects/info/alternates')) { throw 'slot objects depend on an alternate directory' }
  # Keep the index, merge state, refs and private objects, including staged-only and conflict-stage bytes.
  # Use the normal leftover classifier for working files so verified ship copies and the warm cache stay out.
  $stamp = Get-SlotUseStamp $dir
  $work = @(Get-SlotUnexplained $repo $dir)
  $files = [Collections.Generic.List[object]]::new()
  $files.AddRange([object[]]@(Get-HeldRecoveryFiles $repo '.git'))
  foreach ($line in $work) {
    if ($line -notmatch '^(?:new|changed|staged): (.+)$') { throw "could not list recovery files: $line" }
    $files.AddRange([object[]]@(Get-HeldRecoveryFiles $repo $Matches[1].TrimEnd('/')))
  }
  $floor = (Get-PcDiskSettings (Join-Path $vt 'work217/runner_settings.txt')).Floor
  $drive = New-Object IO.DriveInfo([IO.Path]::GetPathRoot($vt))
  $bytes = [long](($files | ForEach-Object { $_.File.Length } | Measure-Object -Sum).Sum)
  if ((Read-PcFreeBytes $drive) - $bytes -le $floor * 1GB) { throw 'recovery ZIP would cross the PC disk floor' }
  $key = (Split-Path -Leaf $dir) + '_' + [guid]::NewGuid().ToString('N')
  $dest = if ($jobHome) { $jobHome } else { Join-Path $vt "board/gpu_slot_recovery/$key" }
  Assert-NoLinks $dest
  $null = [IO.Directory]::CreateDirectory($dest)
  Assert-NoLinks $dest
  Add-Type -AssemblyName System.IO.Compression.FileSystem
  $partial = Join-Path $dest $(if ($jobHome) { "leftovers.$([guid]::NewGuid().ToString('N')).zip.partial" } else { 'leftovers.zip.partial' })
  $zip = Join-Path $dest 'leftovers.zip'
  $archive = [IO.Compression.ZipFile]::Open($partial, 'Create')
  try {
    $recovery = $archive.CreateEntry('recovery.txt').Open()
    try {
      $note = @($why, "last use: $($u.attempt) $($u.name)", "mirror: $mirror", 'Overlay repo/ on the slot HEAD checkout using the mirror objects.', 'Missing tracked work files are recorded by worktree.status.')
      $bytes = [Text.Encoding]::UTF8.GetBytes(($note -join "`n") + "`n")
      $recovery.Write($bytes, 0, $bytes.Length)
    } finally { $recovery.Dispose() }
    $status = $archive.CreateEntry('worktree.status').Open()
    try {
      $lines = @(Run-Git --no-optional-locks -C $repo status --porcelain=v1 --no-renames --untracked-files=all)
      $bytes = [Text.Encoding]::UTF8.GetBytes(($lines -join "`n") + "`n")
      $status.Write($bytes, 0, $bytes.Length)
    } finally { $status.Dispose() }
    foreach ($entry in $files) {
      $null = [IO.Compression.ZipFileExtensions]::CreateEntryFromFile($archive, $entry.File.FullName, "repo/$($entry.Path)", 'Fastest')
    }
  } finally { $archive.Dispose() }
  $archive = [IO.Compression.ZipFile]::OpenRead($partial)
  $sha = [Security.Cryptography.SHA256]::Create()
  try {
    if ($archive.Entries.Count -ne $files.Count + 2) { throw 'recovery ZIP file count differs' }
    foreach ($entry in $files) {
      $stream = $archive.GetEntry("repo/$($entry.Path)").Open()
      try { $digest = [BitConverter]::ToString($sha.ComputeHash($stream)).Replace('-', '') } finally { $stream.Dispose() }
      if ($digest -ne (Hash $entry.File.FullName)) { throw "recovery ZIP read-back differs for $($entry.Path)" }
    }
  } finally { $sha.Dispose(); $archive.Dispose() }
  [IO.File]::Move($partial, $zip)
  if (-not $jobHome) { Save-SlotReceipt (Join-Path $dir 'hold_recovery.json') @{ key = $key; last_use = $stamp } }
  return $zip
}
function Move-ReleasedSlotRepo($dir) {
  # Only after the Board removed the hold and normal reuse still refuses the old work. Retain the original repo
  # beside the verified ZIP, without deleting anything or treating the archive as approval to clean the old tree.
  $receipt = Join-Path $dir 'hold_recovery.json'
  Assert-NoLinks $receipt
  if (-not (Test-Path -LiteralPath $receipt -PathType Leaf) -or (Test-SlotHold $dir)) { return $false }
  try { $state = ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($receipt)) } catch { return $false }
  $key = $state.key
  $pattern = '\A' + [regex]::Escape((Split-Path -Leaf $dir)) + '_[0-9a-f]{32}\z'
  if ($key -cnotmatch $pattern -or $state.last_use -cne (Get-SlotUseStamp $dir)) { return $false }
  $dest = Join-Path $vt "board/gpu_slot_recovery/$key"
  $keep = Join-Path $dest 'original_repo'
  $zip = Join-Path $dest 'leftovers.zip'
  $repo = Join-Path $dir 'repo'
  Assert-NoLinks $zip; Assert-NoLinks $keep; Assert-NoLinks $repo
  if (-not (Test-Path -LiteralPath $zip -PathType Leaf) -or (Test-Path -LiteralPath $keep)) { return $false }
  if (Test-SlotHold $dir) { return $false }
  [IO.Directory]::Move($repo, $keep)
  Write-Host "GPU slot $(Split-Path -Leaf $dir) released, original checkout kept in $keep"
  return $true
}
function Set-SlotHold($dir, $why, $u, $attempt, $details, [switch]$OverflowFailure) {
  $why = $why -replace '[\r\n]+', ' '
  $marker = Join-Path $dir 'hold.txt'
  try { $stream = [IO.File]::Open($marker, 'CreateNew', 'Write', 'Read') }
  catch [IO.IOException] { if (Test-SlotHold $dir) { throw 'slot held: a hold already exists' }; throw }
  try {
    $note = @($why, "last use: $($u.attempt) $($u.name)")
    foreach ($detail in $details) { $note += 'unexplained: ' + ($detail -replace '[\r\n]+', ' ') }
    $next = if ($OverflowFailure) { 'The watcher retries this hold automatically.' } else { 'The Board removes this file once it has looked.' }
    $note += 'Write ledger hold.', $next
    $bytes = [Text.Encoding]::UTF8.GetBytes(($note -join "`r`n") + "`r`n")
    $stream.Write($bytes, 0, $bytes.Length)
  } finally { $stream.Dispose() }
  # The legacy recovery ZIP and Board GPU-capacity alert are only for the GPU queue.
  # CPU holds use the same watcher repair and overflow store without the extra ZIP.
  if ((Split-Path -Leaf $dir) -in (Get-SlotNames gpu)) {
    $hold = Get-SlotHoldInfo $dir (Get-Item -LiteralPath $marker -Force)
    $hold.attempt = $u.attempt; $hold.checkout = $u.name; $hold.paths = @($details.ToArray()); $hold.blocked_job = $attempt
    $saved = ''
    try {
      $receipt = Join-Path $dir 'hold_recovery.json'
      Save-SlotReceipt $receipt @{ key = '' }
      # The overflow copy already failed. Do not spend the same disk budget on a second recovery format.
      if (-not $OverflowFailure) { $saved = Save-HeldSlotRecovery $dir $why $u }
    } catch {
      $hold.recovery_error = $_.Exception.Message
      [Console]::Error.WriteLine("GPU slot recovery ZIP failed: $($hold.recovery_error). The original checkout is kept.")
    }
    $job = if ($u.attempt) { $u.attempt } else { $attempt }
    $null = Write-SlotBoardEvent 'hold-set' $hold $job $saved
  }
  throw "slot held: $why"
}
function Exit-Slot($attempt, $expect = $null, [switch]$BeforeRelay) {
  $f = Join-Path $attempt 'slot.txt'
  if (-not (Test-Path -LiteralPath $f -PathType Leaf)) {
    # a caller that was given a lease (the PC daemon) never takes a missing receipt as a release (Artoo on 7fd738f2)
    if ($expect) { throw "slot kept: no slot.txt in $attempt for the lease it was given ($expect); nothing was released" }
    Write-Output "no slot held by $attempt"; return
  }
  $receipt = [IO.File]::ReadAllText($f).Trim()
  $parts = $receipt.Split('|')
  # Artoo on PR 1835 (Astra run 6): a release only ever touches the slot this attempt holds. The receipt must be one slot
  # and one token, match the lease the caller was given (the PC daemon passes it), and owner.txt must name exactly this
  # attempt and this token; anything else keeps the slot as it is and fails, so a stale or edited receipt can never
  # release another job's slot.
  if ($parts.Count -ne 2 -or $parts[1] -notmatch '\A[0-9a-f]{32}\z' -or -not [IO.Path]::IsPathRooted($parts[0])) { throw "slot kept: slot.txt not readable in $attempt" }
  if ($expect -and $receipt -ne $expect) { throw "slot kept: slot.txt in $attempt no longer matches the lease it was given ($expect); nothing was released" }
  $ready = Join-Path $parts[0] "holder_$($parts[1]).txt"
  # Artoo on PR 1728: on the PC the recorded job process is the long-lived watcher shell, so a dead holder would keep the
  # slot busy until the watcher ends. The tail therefore marks its own token released itself, only while owner.txt still
  # names that attempt and token (a later job's owner.txt is never touched); the holder, when alive, ends on the release file.
  $ownerTxt = Join-Path $parts[0] 'owner.txt'
  $txt = if (Test-Path -LiteralPath $ownerTxt -PathType Leaf) { [IO.File]::ReadAllText($ownerTxt) } else { '' }
  $mine = ($txt -match ('(?m)^attempt ' + [regex]::Escape($attempt) + '\r?$')) -and ($txt -match ('(?m)^token ' + [regex]::Escape($parts[1]) + '\r?$'))
  if (-not $mine) {
    if ($expect) { throw "slot kept: owner.txt in $($parts[0]) does not name this attempt and token; nothing was released" }
    Write-Output "slot $($parts[0]) already let go (owner.txt names another attempt or token; it was left alone)"; return
  }
  if ($txt -notmatch '(?m)^released') {
    if ($BeforeRelay -and (Read-SlotNote (Join-Path $attempt 'done.txt')) -ceq 'PASS') {
      try {
        $held = Get-HeldSlot $attempt
        if ($held) { Save-SlotBeforeRelay $held.Dir $attempt }
      } catch { Write-Output "slot work could not be saved before relay; normal slot reset still checks it: $($_.Exception.Message)" }
    }
    if ((Split-Path -Parent $parts[0]) -ieq $slotsRoot -and (Split-Path -Leaf $parts[0]) -cin (Get-SlotNames gpu)) {
      $done = Join-Path $attempt 'done.txt'
      if ((Read-SlotNote $done) -match '^FAILED\b' -and -not (Test-QueuedToolsRequeue)) { Set-FailedWarmSlot $parts[0] $attempt $parts[1] }
    }
    [IO.File]::AppendAllText($ownerTxt, "released $([DateTime]::UtcNow.ToString('o'))`r`n")
  }
  if (-not (Test-Path -LiteralPath $ready)) { Write-Output "slot $($parts[0]) already let go"; return }
  [IO.File]::WriteAllText((Join-Path $parts[0] "release_$($parts[1])"), "release`r`n")
  $until = [DateTime]::UtcNow.AddSeconds(30)
  while ((Test-Path -LiteralPath $ready) -and [DateTime]::UtcNow -lt $until) {
    # A killed holder cannot remove its marker. Check the actual lease without changing the marker.
    try {
      ([IO.File]::Open((Join-Path $parts[0] '.slot-lease'), 'Open', 'ReadWrite', 'None')).Dispose()
      Write-Output "slot $($parts[0]) let go (lease already free)"; return
    } catch [IO.IOException] {}
    Start-Sleep -Milliseconds 250
  }
  if (Test-Path -LiteralPath $ready) { Write-Output "slot $($parts[0]): the holder did not end within 30 s; it ends with the job's process" }
  else { Write-Output "slot $($parts[0]) let go" }
}
function Reset-Slot($dir, $attempt, $name, [ref]$pin, [scriptblock]$prepare) {
  # Artoo on PR 1728: the lease is held by the holder process, so a holder that dies mid-reset would free the slot while
  # this process is still checking out and cleaning. Every reset therefore also holds the slot's own reset lock
  # (.slot-reset) from before its first check to after its last write, and proves the lease is still this attempt's both
  # after taking that lock and before letting it go. A claimant that got the lease in between waits on the reset lock;
  # this reset then fails at its last check, and the claimant starts from the state this reset left.
  $token = ([IO.File]::ReadAllText((Join-Path $attempt 'slot.txt')).Trim().Split('|'))[1]
  $lock = $null; $deadline = [DateTime]::UtcNow.AddMinutes(30)
  $contended = if ($test) { $env:PC_TEST_SLOT_RESET_CONTENDED }
  while (-not $lock) {
    try { $lock = [IO.File]::Open((Join-Path $dir '.slot-reset'), 'OpenOrCreate', 'ReadWrite', 'None') }
    catch [IO.IOException] {
      if ($contended) { [IO.File]::WriteAllText($contended, ''); $contended = $null }
      if ([DateTime]::UtcNow -ge $deadline) { throw "the reset lock of $dir stayed held for 30 minutes" }
      Start-Sleep -Milliseconds 500
    }
  }
  try {
    if (-not (Test-SlotHeld $dir $token)) { throw "the lease on $dir is no longer held for this attempt; nothing in it was touched" }
    if ($test -and $env:PC_TEST_SLOT_RESET_GATE) {
      # The race fixture releases the gate after provoking the competing action under the real lock.
      $gate = $env:PC_TEST_SLOT_RESET_GATE
      [IO.File]::WriteAllText("$gate.ready", '')
      $until = [DateTime]::UtcNow.AddSeconds(60)
      while (-not [IO.File]::Exists($gate)) {
        if ([DateTime]::UtcNow -ge $until) { throw "test reset gate did not open: $gate" }
        Start-Sleep -Milliseconds 25
      }
    }
    # and once more under the lease and the reset lock, right before anything in the slot is touched
    if (Test-SlotHold $dir) { throw "slot held: $dir was set aside (hold.txt) after this attempt took it; nothing in it was touched" }
    $why = Get-ColdGpuSlotHold $dir (Get-PcGpuFacts)
    if ($why) { throw "slot held: $why" }
    Reset-SlotInner $dir $attempt $name $pin $prepare $token
    if (-not (Test-SlotHeld $dir $token)) { throw "the lease on $dir was lost during the reset; this checkout is not used" }
  } finally { $lock.Dispose() }
}
function Get-SlotLastUse($dir) {
  $last = Get-Item -LiteralPath (Join-Path $dir 'last_use.txt') -Force -ErrorAction SilentlyContinue
  $u = @{}
  if ($last) {
    if ($last -isnot [IO.FileInfo] -or ($last.Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw 'slot last_use.txt is not a plain file' }
    foreach ($l in [IO.File]::ReadAllLines($last.FullName)) { if ($l -match '\A(attempt|name) (.+)\z') { $u[$Matches[1]] = $Matches[2] } }
  }
  return $u
}
function Get-SlotOptionalField($obj, [string]$name) {
  if ($null -eq $obj) { return $null }
  if ($obj -is [hashtable]) {
    if ($obj.ContainsKey($name)) { return $obj[$name] }
    return $null
  }
  $prop = $obj.PSObject.Properties[$name]
  if ($null -ne $prop) { return $prop.Value }
  return $null
}
function Get-SlotResultRoot($use) {
  if (-not ($use -is [hashtable]) -or -not $use.ContainsKey('attempt') -or -not $use.ContainsKey('name')) { return }
  if (-not ($use['attempt'] -is [string]) -or -not $use['attempt'] -or -not [IO.Path]::IsPathRooted($use['attempt']) -or
      -not ($use['name'] -is [string]) -or $use['name'] -cnotmatch '\A[A-Za-z0-9_-]{1,40}\z') { return }
  if (Get-AttemptProblem $use['attempt']) {
    # Ship pilots may put each hull's attempt one level inside the job folder.
    $hull = Split-Path -Parent $use['attempt']
    if (-not $hull) { return }
    $job = Split-Path -Parent $hull
    if (-not $job) { return }
    if ($use['name'] -cne 'ship' -or (Split-Path -Leaf $use['attempt']) -cnotmatch '\Aout_slot_[A-Za-z0-9_-]+\z' -or
        (Split-Path -Leaf $hull) -cnotmatch '\Aship_[A-Za-z0-9_-]+\z' -or
        (Split-Path -Leaf $job) -cnotmatch '\A[A-Za-z0-9_-]+\z' -or (Split-Path -Parent $job) -ine $vt -or
        -not (Test-PlainDir (Get-Item -LiteralPath $use['attempt'] -Force -ErrorAction SilentlyContinue))) { return }
  }
  Assert-NoLinks $use['attempt']
  return (Join-Path $use['attempt'] "out_$($use['name'])")
}
function Get-SlotRelayProbeTable {
  $var = Get-Variable -Name 'slotRelayProbes' -Scope Script -ErrorAction SilentlyContinue
  if (-not $var -or -not ($var.Value -is [Runtime.CompilerServices.ConditionalWeakTable[object,object]])) {
    $script:slotRelayProbes = [Runtime.CompilerServices.ConditionalWeakTable[object,object]]::new()
  }
  return ,$script:slotRelayProbes
}
function Test-SlotRelayProbeUnchanged($probe, $state) {
  if (-not ($state -is [hashtable]) -or -not [object]::ReferenceEquals($state['Probe'], $probe)) { return $false }
  if (-not [object]::ReferenceEquals($state['Use'], $probe['Use'])) { return $false }
  $use = $probe['Use']
  if ($use -is [hashtable]) {
    $attempt = if ($use.ContainsKey('attempt')) { $use['attempt'] } else { $null }
    $name = if ($use.ContainsKey('name')) { $use['name'] } else { $null }
    if ($null -eq $state['Attempt']) { if ($null -ne $attempt) { return $false } }
    elseif (-not ($attempt -is [string]) -or $attempt -cne $state['Attempt']) { return $false }
    if ($null -eq $state['Name']) { if ($null -ne $name) { return $false } }
    elseif (-not ($name -is [string]) -or $name -cne $state['Name']) { return $false }
  }
  if (-not ($probe['Looked'] -is [bool]) -or $probe['Looked'] -ne $state['Looked']) { return $false }
  if (-not ($probe['Checked'] -is [bool]) -or $probe['Checked'] -ne $state['Checked']) { return $false }
  if (-not ($probe['Confirmed'] -is [bool]) -or $probe['Confirmed'] -ne $state['Confirmed']) { return $false }
  if (-not [object]::ReferenceEquals($probe['Blobs'], $state['PublicBlobs'])) { return $false }
  if ($null -ne $state['Blobs']) {
    if (-not ($state['Blobs'] -is [Collections.Generic.Dictionary[string,string]]) -or
        -not ($probe['Blobs'] -is [Collections.Generic.Dictionary[string,string]]) -or
        $probe['Blobs'].Count -ne $state['Blobs'].Count) { return $false }
    foreach ($k in $state['Blobs'].Keys) {
      if (-not $probe['Blobs'].ContainsKey($k) -or $probe['Blobs'][$k] -cne $state['Blobs'][$k]) { return $false }
    }
  }
  if ($null -eq $state['Tip']) { if ($null -ne $probe['Tip']) { return $false } }
  elseif (-not ($probe['Tip'] -is [string]) -or $probe['Tip'] -cne $state['Tip']) { return $false }
  if ($null -eq $state['Ref']) { if ($null -ne $probe['Ref']) { return $false } }
  elseif (-not ($probe['Ref'] -is [string]) -or $probe['Ref'] -cne $state['Ref']) { return $false }
  return $true
}
function New-SlotRelayProbe($use) {
  $attempt = if ($use -is [hashtable] -and $use.ContainsKey('attempt')) { $use['attempt'] } else { $null }
  $name = if ($use -is [hashtable] -and $use.ContainsKey('name')) { $use['name'] } else { $null }
  $probe = @{
    Use = $use
    Looked = $false
    Blobs = $null
    Tip = $null
    Ref = $null
    Checked = $false
    Confirmed = $false
  }
  $state = @{
    Probe = $probe
    Use = $use
    Attempt = $attempt
    Name = $name
    Root = $null
    Looked = $false
    Blobs = $null
    PublicBlobs = $null
    Tip = $null
    Ref = $null
    Checked = $false
    Confirmed = $false
  }
  $table = Get-SlotRelayProbeTable
  $table.Add($probe, $state)
  return $probe
}
function Test-SlotRecoveryRelayCopy($file, $rel, $probe) {
  # A relay receipt is only a place to look. Check exact bytes at the source attempt's saved path,
  # and consult origin only if the cached relay actually has a matching regular file.
  if (-not ($probe -is [hashtable])) { return $false }
  foreach ($key in @('Use', 'Looked', 'Blobs', 'Tip', 'Ref', 'Checked', 'Confirmed')) {
    if (-not $probe.ContainsKey($key)) { return $false }
  }
  $table = Get-SlotRelayProbeTable
  if (-not ($table -is [Runtime.CompilerServices.ConditionalWeakTable[object,object]])) { return $false }
  $state = $null
  if (-not $table.TryGetValue($probe, [ref]$state)) { return $false }
  if (-not (Test-SlotRelayProbeUnchanged $probe $state)) { return $false }
  if (-not $state['Looked']) {
    $state['Looked'] = $true; $probe['Looked'] = $true
    $state['Root'] = $null; $state['Blobs'] = $null; $state['PublicBlobs'] = $null; $state['Tip'] = $null; $state['Ref'] = $null
    $state['Checked'] = $false; $state['Confirmed'] = $false
    $probe['Blobs'] = $null; $probe['Tip'] = $null; $probe['Ref'] = $null
    $probe['Checked'] = $false; $probe['Confirmed'] = $false
    $use = $state['Use']
    $root = Get-SlotResultRoot $use
    if (-not $root) { return $false }
    $job = Split-Path -Leaf (Split-Path -Parent $use['attempt'])
    $place = Get-RelayPlace $use['attempt'] $job (Split-Path -Leaf $use['attempt'])
    if (-not $place) { return $false }
    $relay = Get-RelayRepo $place.Ref
    if (-not $relay.Source -or -not [IO.Directory]::Exists($relay.Mirror)) { return $false }
    Assert-NoLinks $relay.Mirror
    $ref = "refs/heads/$($relay.Ref)"
    $tip = Get-PCGitOutput $gitExe @('--no-replace-objects', '--git-dir', $relay.Mirror, 'rev-parse', '--verify', '-q', "$ref^{commit}")
    if ($tip.Code -ne 0 -or $tip.Stdout.Count -ne 1 -or $tip.Stdout[0] -cnotmatch '\A[0-9a-f]{40}\z') { return $false }
    $prefix = "$($place.Path)/out_$($use['name'])/slot_leftovers/files/"
    $tree = Get-PCGitOutput $gitExe @('--no-replace-objects', '--git-dir', $relay.Mirror, '-c', 'core.quotepath=false',
      'ls-tree', '-r', $tip.Stdout[0], '--', ":(top,literal)$prefix")
    if ($tree.Code -ne 0) { return $false }
    $blobs = [Collections.Generic.Dictionary[string,string]]::new([StringComparer]::Ordinal)
    foreach ($row in $tree.Stdout) {
      if ($row -cmatch '\A100(?:644|755) blob ([0-9a-f]{40})\t(.+)\z' -and $Matches[2].StartsWith($prefix, [StringComparison]::Ordinal)) {
        $blobs[$Matches[2].Substring($prefix.Length)] = $Matches[1]
      }
    }
    $publicBlobs = [Collections.Generic.Dictionary[string,string]]::new($blobs, [StringComparer]::Ordinal)
    $state['Root'] = $root; $state['Blobs'] = $blobs; $state['PublicBlobs'] = $publicBlobs
    $state['Tip'] = $tip.Stdout[0]; $state['Ref'] = $place.Ref
    $probe['Blobs'] = $publicBlobs; $probe['Tip'] = $state['Tip']; $probe['Ref'] = $state['Ref']
  }
  if ($null -eq $state['Blobs'] -or -not ($state['Blobs'] -is [Collections.Generic.Dictionary[string,string]]) -or
      -not $state['Blobs'].ContainsKey($rel)) { return $false }
  if (-not ($probe['Blobs'] -is [Collections.Generic.Dictionary[string,string]]) -or
      -not $probe['Blobs'].ContainsKey($rel) -or $probe['Blobs'][$rel] -cne $state['Blobs'][$rel]) { return $false }
  if ($state['Blobs'][$rel] -cne (Get-BlobSha $file.FullName)) { return $false }
  if (-not ($state['Tip'] -is [string]) -or $state['Tip'] -cnotmatch '\A[0-9a-f]{40}\z' -or
      -not ($state['Ref'] -is [string]) -or $state['Ref'] -cnotmatch ('\A' + $relayPattern + '\z') -or
      -not ($state['Root'] -is [string]) -or -not $state['Root'] -or
      (Get-SlotResultRoot $state['Use']) -cne $state['Root']) {
    return $false
  }
  if (-not $state['Checked']) {
    $state['Checked'] = $true; $probe['Checked'] = $true
    $confirmed = [bool]((Invoke-LsRemote $state['Ref'] 15) -ceq $state['Tip'])
    $state['Confirmed'] = $confirmed; $probe['Confirmed'] = $confirmed
  }
  return [bool]$state['Confirmed']
}
function Test-SlotRecoveryCopy($file, $rel, $livePc, $relayProbe = $null) {
  if ($rel -cnotmatch '\Agodot/(?:gen|assets/ships)/' -or (Test-Stage7RollbackPath $rel)) { return $false }
  $original = $rel -creplace '/manifest\.json\.bak_[^/]+\z', '/manifest.json' -creplace '/manifest\.bak_[^/]+/', '/'
  $hash = $null
  foreach ($candidate in (@($rel, $original) | Select-Object -Unique)) {
    foreach ($root in @((Join-Path $vt 'build'), $livePc)) {
      if (-not $root) { continue }
      $copy = Join-Path $root $candidate
      Assert-NoLinks $copy
      $item = Get-Item -LiteralPath $copy -Force -ErrorAction SilentlyContinue
      if ($item -is [IO.FileInfo] -and $item.Length -eq $file.Length) {
        if (-not $hash) { $hash = Hash $file.FullName }
        if ((Hash $item.FullName) -ceq $hash) { return $true }
      }
    }
    if (-not [IO.Directory]::Exists($mirror)) { continue }
    Assert-NoLinks $mirror
    $blob = & $gitExe --git-dir $mirror rev-parse --verify -q "refs/heads/main:$candidate"
    if ($LASTEXITCODE -eq 0 -and $blob -ceq ((Run-Git hash-object --no-filters -- $file.FullName) | Select-Object -Last 1)) { return $true }
  }
  return (Test-SlotRecoveryRelayCopy $file $rel $relayProbe)
}
function Get-SlotOverflowDirs($dir) {
  $root = Join-Path $dir 'saved-leftovers'
  Assert-NoLinks $root
  if (Test-Path -LiteralPath $root) {
    if (-not [IO.Directory]::Exists($root)) { throw "saved-leftovers is not a folder: $root" }
    Get-ChildItem -LiteralPath $root -Force -Filter 'overflow-*' | Where-Object Name -cmatch '\Aoverflow-[0-9a-f]{32}\z'
  }
}
function Get-SlotSavedLoose($repo, [string[]]$work, $use) {
  $dir = Split-Path -Parent $repo
  $results = Get-SlotResultRoot $use
  $candidates = @(
    if ($results) { Join-Path $results 'slot_leftovers' }
    foreach ($saved in (Get-SlotOverflowDirs $dir)) { $saved.FullName }
    foreach ($saved in (Get-ChildItem -LiteralPath $dir -Directory -Force -Filter 'leftovers_*')) {
      if ($saved.Name -cmatch '\Aleftovers_[0-9a-f]{32}\z') { $saved.FullName }
    }
  ) | Where-Object {
    $manifest = Join-Path $_ 'leftovers.txt'
    Assert-NoLinks $manifest
    Assert-NoLinks (Join-Path $_ 'files')
    [IO.File]::Exists($manifest)
  }
  $pending = [Collections.Generic.List[string]]::new()
  $copies = [Collections.Generic.List[object]]::new()
  foreach ($row in $work) {
    $proof = $null
    if ($row.StartsWith('new: ') -and -not $row.EndsWith('/')) {
      $rel = $row.Substring(5)
      $file = Assert-SlotWritePath $repo $rel
      $item = Get-Item -LiteralPath $file -Force -ErrorAction SilentlyContinue
      if ($item -is [IO.FileInfo]) {
        $hash = $null
        foreach ($candidate in $candidates) {
          $copy = Assert-SlotWritePath (Join-Path $candidate 'files') $rel
          $savedFile = Get-Item -LiteralPath $copy -Force -ErrorAction SilentlyContinue
          if ($savedFile -isnot [IO.FileInfo] -or $savedFile.Length -ne $item.Length) { continue }
          if (-not $hash) { $hash = Hash $file }
          if ((Hash $copy) -ceq $hash) {
            $proof = @{ Path = $file; Copy = $copy; Hash = $hash }
            break
          }
        }
      }
    }
    if ($proof) { $copies.Add($proof) } else { $pending.Add($row) }
  }
  return @{ Pending = $pending.ToArray(); Copies = $copies.ToArray() }
}
function Remove-SavedSlotLoose($copies) {
  if (-not $copies.Count) { return }
  if (Test-Paused) { throw 'PC pause is active' }
  # Under the slot locks. Recheck both sides before removing any source, including ignored ship paths Git keeps.
  foreach ($entry in $copies) {
    Assert-NoLinks $entry.Path; Assert-NoLinks $entry.Copy
    if ((Hash $entry.Path) -cne $entry.Hash -or (Hash $entry.Copy) -cne $entry.Hash) {
      throw "saved leftover changed during proof: $($entry.Path)"
    }
  }
  if (Test-Paused) { throw 'PC pause is active' }
  foreach ($entry in $copies) { [IO.File]::Delete($entry.Path) }
}
function Save-SlotOverflow($dir, $repo, $work, $use) {
  # Ignore the old evidence folders, which may contain whole quarantined repos. The new copy store has its own bound.
  $root = Join-Path $dir 'saved-leftovers'
  $existing = @(Get-SlotOverflowDirs $dir)
  $budget = [long]8GB
  if ($existing.Count -ge 32) { throw 'saved-leftovers has reached its 32-copy limit for this slot' }
  foreach ($item in $existing) {
    Assert-NoLinks $item.FullName
    if (-not (Test-PlainDir $item)) { throw "not a plain saved-leftovers folder: $($item.FullName)" }
    $budget -= Get-TreeBytes $item.FullName
  }
  if ($budget -le 0) { throw 'saved-leftovers has reached its 8 GiB limit for this slot' }
  $partial = Join-Path $root 'overflow.partial'
  Assert-NoLinks $partial
  if (Test-Paused) { throw 'PC pause is active' }
  # No source is removed until the final directory exists. A killed writer can leave this one expendable scratch tree.
  if ([IO.Directory]::Exists($partial)) { $null = Remove-LinkSafeTree $partial }
  $dest = Join-Path $root ('overflow-' + [guid]::NewGuid().ToString('N'))
  $patches = @()
  try {
    # Leave room for the source receipt. The published folder is renamed on the same drive under the slot reset lock.
    $results = Get-SlotResultRoot $use
    $place = if ($results) { Get-RelayPlace $use.attempt (Split-Path -Leaf (Split-Path -Parent $use.attempt)) (Split-Path -Leaf $use.attempt) }
    $receipt = [Text.Encoding]::UTF8.GetBytes((@{ attempt = $use.attempt; name = $use.name; relay = $place } | ConvertTo-Json -Compress))
    $drive = New-Object IO.DriveInfo([IO.Path]::GetPathRoot($dest))
    $floor = (Get-PcDiskSettings (Join-Path $vt 'work217/runner_settings.txt')).Floor * 1GB
    if ((Read-PcFreeBytes $drive) - $receipt.Length -le $floor) { Stop-SlotSaveAtDiskFloor 'slot save would cross the PC disk floor' }
    $null = Save-Leftovers $repo $work $partial ([ref]$patches) -Overflow @{ Cap = $budget - $receipt.Length }
    if ((Read-PcFreeBytes $drive) - $receipt.Length -le $floor) { Stop-SlotSaveAtDiskFloor 'slot receipt would cross the PC disk floor' }
    [IO.File]::WriteAllBytes((Join-Path $partial 'source.json'), $receipt)
    [IO.Directory]::Move($partial, $dest)
  } finally {
    if ([IO.Directory]::Exists($partial)) { $null = Remove-LinkSafeTree $partial }
  }
  return $dest
}
function Get-SlotOverflowFailure($failure) {
  $reason = $failure.Message -replace '[\r\n]+', ' '
  if ($failure.Data['slot_disk_floor']) { $reason += '. Free disk space and the watcher will retry automatically' }
  return "slot overflow save failed: $reason"
}
function Save-SlotWithOverflow($dir, $repo, $work, $dest, $use, [ref]$patches, [switch]$Stage7Rollback) {
  $existed = Test-Path -LiteralPath $dest
  try { return Save-Leftovers $repo $work $dest $patches -Stage7Rollback:$Stage7Rollback }
  catch {
    if (-not $_.Exception.Data['leftover_cap']) { throw }
    if (-not $existed -and [IO.Directory]::Exists($dest)) { $null = Remove-LinkSafeTree $dest }
    $patches.Value = @()
    try { $saved = Save-SlotOverflow $dir $repo $work $use }
    catch { throw (Get-SlotOverflowFailure $_.Exception) }
    return "slot overflow saved and verified in $saved"
  }
}
function Save-SlotBeforeRelay($dir, $attempt) {
  Assert-SlotDir $dir
  $use = Get-SlotLastUse $dir
  if ($use.attempt -ine $attempt) { return }
  $results = Get-SlotResultRoot $use
  if (-not $results) { return }
  $dest = Join-Path $results 'slot_leftovers'
  Assert-NoLinks $dest
  if (Test-Path -LiteralPath $dest) { return }
  $repo = Join-Path $dir 'repo'
  $fleetSource = Join-Path $vt 'build/godot'
  $snapshotDir = Join-Path $attempt 'ships_snapshot'
  if ((Test-Path -LiteralPath (Join-Path $snapshotDir '.opus-ships-snapshot') -PathType Leaf)) {
    Assert-NoLinks $snapshotDir
    $fleetSource = $snapshotDir
  }
  $snapHashes = $null
  $snapHashFile = Join-Path $attempt 'ships_snapshot_hashes.txt'
  if ((Test-Path -LiteralPath $snapHashFile -PathType Leaf)) {
    Assert-NoLinks $snapHashFile
    $snapHashes = Read-ShipRecord $snapHashFile
  }
  $work = @(Get-SlotWork $repo (Get-WarmFleet $fleetSource) -CheckRecoveryCopies -SnapshotHashes $snapHashes)
  $work = (Get-SlotSavedLoose $repo $work $use).Pending
  if ($work.Count) {
    $patches = @()
    try { Write-Output (Save-Leftovers $repo $work $dest ([ref]$patches) -Stage7Rollback) }
    catch {
      if ($_.Exception.Data['leftover_cap'] -and [IO.Directory]::Exists($dest) -and -not (Test-Paused)) { $null = Remove-LinkSafeTree $dest }
      throw
    }
  } else {
    $null = [IO.Directory]::CreateDirectory($dest)
    [IO.File]::WriteAllText((Join-Path $dest 'leftovers.txt'), "slot had no work to save before relay`r`n")
  }
}
function Test-SameSlotLeftovers($first, $second) {
  Assert-NoLinks $first
  Assert-NoLinks $second
  if (-not (Test-Path -LiteralPath (Join-Path $first 'leftovers.txt') -PathType Leaf)) { return $false }
  $files = [Collections.Generic.Dictionary[string,string]]::new([StringComparer]::Ordinal)
  $pending = [Collections.Generic.Stack[IO.DirectoryInfo]]::new()
  $pending.Push((Get-Item -LiteralPath $first -Force))
  while ($pending.Count) {
    foreach ($f in $pending.Pop().EnumerateFileSystemInfos()) {
      if ($f.Attributes -band [IO.FileAttributes]::ReparsePoint) { return $false }
      if ($f -is [IO.DirectoryInfo]) { $pending.Push($f) }
      else { $files.Add($f.FullName.Substring($first.Length + 1), (Hash $f.FullName)) }
    }
  }
  foreach ($f in @(Get-ChildItem -LiteralPath $second -File -Recurse -Force)) {
    $rel = $f.FullName.Substring($second.Length + 1)
    if ($files[$rel] -cne (Hash $f.FullName)) { return $false }
    $null = $files.Remove($rel)
  }
  return $files.Count -eq 0
}
function Get-SlotUnexplained($repo, $dir, $warm = $null, $details = $null, [switch]$CheckRecoveryCopies, $BenchLeaseToken, $CheckoutHead, $SnapshotHashes = $null) {
  $livePc = $null; $relayProbe = $null
  if ($CheckRecoveryCopies) {
    $pointer = Join-Path $vt 'tools_live/current.txt'
    $v = Read-SlotNote $pointer
    if ($v -cmatch '\A[0-9a-f]{12}\z') { $livePc = Join-Path $vt "tools_live/$v" }
    $relayProbe = New-SlotRelayProbe (Get-SlotLastUse $dir)
  }
  $ledger = Read-SlotLedger $dir
  $sameBenchCheckout = $BenchLeaseToken -and $ledger -and -not (Get-SlotOptionalField $ledger 'pending') -and
    (Get-SlotOptionalField $ledger 'token') -ceq $BenchLeaseToken -and (Get-SlotOptionalField $ledger 'head') -ceq $CheckoutHead
  $known = [Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal)
  $saved = [Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal)
  if ($ledger) {
    $resolved = @{}
    foreach ($receipt in @(Get-SlotOptionalField $ledger 'receipts')) {
      $receiptPath = Get-SlotOptionalField $receipt 'path'
      if (-not $receiptPath) { continue }
      if (Get-SlotOptionalField $receipt 'ship_output') {
        $out = Get-SlotOptionalField $receipt 'output'
        if (-not $out -or (Get-SlotOptionalField $receipt 'writer') -cne 'stage7') { continue }
        if (-not $resolved.ContainsKey($out)) { $resolved[$out] = Find-SlotShipOutput $out $ledger.clean }
        if (-not $resolved[$out]) { continue }
        $receipt.output = $resolved[$out]
      }
      $saved[$receiptPath] = $receipt
    }
    foreach ($entry in @(Get-SlotOptionalField $ledger 'entries')) {
      if ($entry) {
        $entryPath = Get-SlotOptionalField $entry 'path'
        if ($entryPath) { $known[$entryPath] = $entry }
      }
    }
  } else {
    # A slot already in service at rollout may still have its copy-time fleet receipt.
    $rec = Read-ShipRecord (Join-Path $dir 'ships_copied.txt') (Get-SlotUseStamp $dir)
    if (-not $rec.Count) {
      $old = Get-SlotLastUse $dir
      if ($old -is [hashtable] -and $old.ContainsKey('attempt') -and $old.ContainsKey('name') -and
          ($old['attempt'] -is [string]) -and $old['attempt'] -and [IO.Path]::IsPathRooted($old['attempt']) -and
          ($old['name'] -is [string]) -and $old['name'] -match '\A[A-Za-z0-9_-]+\z' -and
          -not (Get-AttemptProblem $old['attempt'])) {
        $rec = Read-ShipRecord (Join-Path $old['attempt'] "$($old['name'])_ships_copied.txt")
      }
    }
    foreach ($rel in $rec.Keys) { $known[$rel] = @{ hash = $rec[$rel]; writer = 'fleet'; rebuildable = $false; rollback_hull = $null } }
  }
  if (-not $SnapshotHashes) {
    $old = Get-SlotLastUse $dir
    if ($old -is [hashtable] -and $old.ContainsKey('attempt') -and
        ($old['attempt'] -is [string]) -and $old['attempt'] -and [IO.Path]::IsPathRooted($old['attempt']) -and
        -not (Get-AttemptProblem $old['attempt'])) {
      $oldSnapHashes = Join-Path $old['attempt'] 'ships_snapshot_hashes.txt'
      if ((Test-Path -LiteralPath $oldSnapHashes -PathType Leaf)) {
        Assert-NoLinks $oldSnapHashes
        $SnapshotHashes = Read-ShipRecord $oldSnapHashes
      }
    }
  }
  if ($SnapshotHashes) {
    foreach ($k in $SnapshotHashes.Keys) {
      $gKey = if ($k.StartsWith('godot/', [StringComparison]::Ordinal)) { $k } else { "godot/$k" }
      if (-not $known.ContainsKey($gKey)) { $known[$gKey] = @{ hash = $SnapshotHashes[$k]; writer = 'fleet'; rebuildable = $false; rollback_hull = $null } }
    }
  }
  foreach ($row in (Get-SlotStatusRows $repo)) {
    $code = $row['code']; $rel = $row['path']
    $loose = $code -in '??', '!!'
    $ship = $rel -cmatch '\Agodot/(?:gen|assets/ships)/'
    $rollback = Test-Stage7RollbackPath $rel
    if ($warm -and $loose -and $ship) { $warm.Old.Add($rel) }
    if ($code -ceq '!!' -and (Test-SlotCachePath $rel)) {
      if ($warm -and $ship -and $rel -cmatch '\.(?:import|uid)\z') {
        $owner = $rel -replace '\.(?:import|uid)\z', ''
        if ($warm.Source.ContainsKey($owner) -and $known.ContainsKey($owner) -and (Get-SlotOptionalField $known[$owner] 'writer') -ceq 'fleet') {
          $warm.Sidecars[$rel] = $owner
        }
      }
      continue
    }
    $item = $null; $explained = $false
    try {
      $file = Assert-SlotWritePath $repo $rel.TrimEnd('/')
      $item = Get-Item -LiteralPath $file -Force -ErrorAction SilentlyContinue
      if ($known.ContainsKey($rel) -and ($loose -or $code[0] -eq ' ')) {
        $entry = $known[$rel]
        # Fleet inputs are the exact loose copies recorded at checkout, not outputs from job writers.
        # Old ledgers can mark the whole rollback tree rebuildable. Check the original Git blob at reset instead.
        # A pin switch can unwind completed hook writes in its own live lease, but still needs matching bytes.
        $entryWriter = Get-SlotOptionalField $entry 'writer'
        $entryHash = Get-SlotOptionalField $entry 'hash'
        $ownHook = $sameBenchCheckout -and $entryWriter -ceq 'bench-hook'
        $rebuildable = -not $rollback -and ($ownHook -or (Get-SlotOptionalField $entry 'rebuildable') -eq $true -or ($entryWriter -ceq 'fleet' -and $loose -and $ship))
        $rollbackWrite = $rollback -and $entryWriter -ceq 'stage7'
        if (-not $item) { $explained = $rebuildable -and $entryHash -ceq 'deleted' }
        elseif ($item -is [IO.FileInfo] -and ($rebuildable -or $rollbackWrite -or $saved.ContainsKey($rel))) {
          $hash = Hash $file
          $explained = $hash -ceq $entryHash -and ($rebuildable -or
            ($rollbackWrite -and (Test-Stage7RollbackBlob $repo $ledger.head $rel (Get-SlotOptionalField $entry 'rollback_hull'))) -or
            ($saved.ContainsKey($rel) -and (Test-SlotSavedCopy $saved[$rel] $entry $item.Length)))
          if ($explained -and $warm -and $loose -and $ship -and $warm.Source.ContainsKey($rel)) {
            $installed = $warm.Source[$rel]
            if ($item.Length -eq $installed.Length -and $hash -ceq (Hash $installed.FullName)) { $warm.Keep[$rel] = $hash }
          }
        }
      }
      if (-not $explained -and $CheckRecoveryCopies -and $loose -and $item -is [IO.FileInfo]) {
        $explained = Test-SlotRecoveryCopy $item $rel $livePc $relayProbe
      }
    } catch { $explained = $false }
    if ($explained) { continue }
    if ($details) {
      $bytes = if ($item -is [IO.FileInfo]) { "$($item.Length) bytes" } elseif ($item -is [IO.DirectoryInfo]) { 'folder, size unknown' } else { '0 bytes in worktree' }
      $details.Value.Add("$rel [$code] ($bytes)")
    }
    if ($loose) { "new: $rel" }
    elseif ($code[0] -ne ' ') { "staged: $rel" }
    else { "changed: $rel" }
  }
}
function Update-SlotOrigin($heads, $ledger) {
  # Query named branches first (including a confirmed partial publication). Detached or moved refs fall back
  # to the heads/tags namespace, so an ancestor on another branch is still safe.
  $refs = @($heads | ForEach-Object { ($_ -split ' ', 2)[1] } | Where-Object { $_ -clike 'refs/heads/*' -and $_ -cnotlike 'refs/heads/board/pc-out-*' })
  if ($ledger.publication.ref) { $refs += $ledger.publication.ref }
  $refs = @($refs | Select-Object -Unique)
  if ($refs.Count) {
    $lock = Lock-Mirror
    try {
      if ((Run-Git --git-dir $mirror config --get remote.origin.url) -ne $source) { throw 'shared repo copy has an unexpected origin' }
      $network = @('--git-dir', $mirror, '-c', 'http.lowSpeedLimit=1000', '-c', 'http.lowSpeedTime=60')
      $named = @(Run-Git @network ls-remote --refs origin @refs)
      $specs = @(foreach ($row in $named) {
        $ref = ($row -split '\s+', 2)[1]
        if ($ref -cin $refs) { "+${ref}:${ref}" }
      })
      if ($specs.Count) {
        Run-Git @network fetch -q --no-prune --no-prune-tags --no-auto-maintenance --no-tags --refmap= origin @specs | Out-Null
        $missing = @($heads | Where-Object { $_ -cnotlike '* refs/stash' -and -not (Test-InMirror ($_ -split ' ', 2)[0] -Slot -LocalOnly) })
        if (-not $missing.Count) { return }
      }
    } finally { $lock.Dispose() }
  }
  Update-Mirror -SkipLegacyRelay
}
function Get-SlotWork($repo, $warm, $details, [switch]$CheckOrigin, [switch]$CheckRecoveryCopies, $BenchLeaseToken, $SnapshotHashes = $null) {
  $ri = Get-Item -LiteralPath $repo -Force
  if (-not ($ri -is [IO.DirectoryInfo]) -or ($ri.Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw "the slot repo is not a plain folder: $repo" }
  if (-not (Test-PlainDir (Get-Item -LiteralPath (Join-Path $repo '.git') -Force))) { throw 'slot .git is not a plain directory' }
  $origin = ''
  try { $origin = (Run-Git -C $repo config --get remote.origin.url) | Select-Object -Last 1 } catch { $origin = '' }
  if ($origin -ne $mirror) { throw "the slot repo $repo does not come from the shared mirror" }
  $nested = @(Get-ChildItem -LiteralPath $repo -Recurse -Force -Filter '.git' | Where-Object { $_.FullName -ne (Join-Path $repo '.git') } | Select-Object -First 1)
  if ($nested.Count) { throw "a repo inside the slot repo: $($nested[0].FullName)" }
  $dir = Split-Path -Parent $repo
  foreach ($state in 'MERGE_HEAD', 'CHERRY_PICK_HEAD', 'REVERT_HEAD', 'rebase-apply', 'rebase-merge', 'sequencer', 'BISECT_START') {
    if (Test-Path -LiteralPath (Join-Path $repo ".git/$state")) { throw "a Git operation is still in progress ($state)" }
  }
  # A stash or unpublished commit is never reset away. Refresh only on a mirror miss, and only on the reset path.
  $own = @()
  $originChecked = $false
  $heads = @(Run-Git -C $repo for-each-ref '--format=%(objectname) %(refname)' refs/heads refs/stash)
  $headSha = (Run-Git -C $repo rev-parse HEAD) | Select-Object -Last 1
  $tips = @("$headSha HEAD") + $heads
  foreach ($h in $tips) {
    $parts = "$h".Split(' ')
    if ($parts[1] -eq 'refs/stash') { $own += 'a stash'; continue }
    if (Test-InMirror $parts[0] -Slot -LocalOnly) { continue }
    if ($CheckOrigin -and -not $originChecked) {
      try { Update-SlotOrigin $tips (Read-SlotLedger $dir) }
      catch {
        $failure = [InvalidOperationException]::new("could not check origin for $($parts[1]) at $($parts[0]); the checkout was left alone", $_.Exception)
        $failure.Data['slot_origin_check_failed'] = $true
        throw $failure
      }
      $originChecked = $true
    }
    try {
      if (Test-InMirror $parts[0] -Slot) { continue }
    } catch {
      $failure = [InvalidOperationException]::new("could not check origin pull heads for $($parts[1]) at $($parts[0]) ($($_.Exception.Message)); the checkout was left alone", $_.Exception)
      if ($CheckOrigin) { $failure.Data['slot_origin_check_failed'] = $true }
      throw $failure
    }
    $proof = if ($originChecked) { 'not found after checking origin' } else { 'which no mirror branch holds' }
    $own += "$($parts[1]) at $($parts[0]), $proof"
  }
  if ($own.Count) { throw "the last job left $($own -join '; ') in $repo; the slot is kept as it is" }
  Get-SlotUnexplained $repo $dir $warm $details -CheckRecoveryCopies:$CheckRecoveryCopies -BenchLeaseToken $BenchLeaseToken -CheckoutHead $headSha -SnapshotHashes $SnapshotHashes
}
function Get-WarmFleet($source) {
  $fleet = @{ Source = @{}; Imports = @{}; Keep = @{}; Sidecars = @{}; Old = New-Object 'Collections.Generic.List[string]' }
  $manifest = Join-Path $source 'gen/manifest.json'
  Assert-NoLinks $manifest
  if (-not [IO.File]::Exists($manifest)) {
    # Loose files in build/godot are not an installed fleet without its manifest.
    return $fleet
  }
  $fleet.ManifestHash = Hash $manifest
  # Use one installed fleet. The pin always owns tracked files and the slot owns Godot's generated sidecars.
  foreach ($sub in 'gen', 'assets/ships') {
    $dir = Join-Path $source $sub
    Assert-NoLinks $dir
    if (-not [IO.Directory]::Exists($dir)) { continue }
    $pending = New-Object 'Collections.Generic.Stack[IO.DirectoryInfo]'
    $pending.Push([IO.DirectoryInfo]::new($dir))
    while ($pending.Count) {
      foreach ($item in $pending.Pop().EnumerateFileSystemInfos()) {
        if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw "installed fleet has a link: $($item.FullName)" }
        if ($item.Name -eq '.git') { throw "installed fleet contains a nested repo: $($item.FullName)" }
        $rel = $item.FullName.Substring($source.Length + 1).Replace('\', '/')
        if ($rel -match '^assets/ships/(?:(?:test|previews|detail|manifest\.bak_[^/]*)(?:/|$)|(?:manifest\.json|README\.md|a4_props\.gd)$)') { continue }
        if ($item -is [IO.DirectoryInfo]) { $pending.Push($item); continue }
        if ($rel -match '\.import$') { $fleet.Imports["godot/$rel"] = $item; continue }
        if ($rel -match '\.uid$' -or $rel -match '^assets/ships/manifest\.json\.bak_') { continue }
        $fleet.Source["godot/$rel"] = $item
      }
    }
  }
  return $fleet
}
function Clear-SlotShipPaths($repo, [string[]]$paths) {
  # Exact Git pathspecs in small batches keep the Windows command line short and never clean a kept sibling.
  $batch = New-Object 'Collections.Generic.List[string]'
  $chars = 0
  foreach ($rel in $paths) {
    if ($rel.EndsWith('/')) { throw "expected a file in the slot ships tree: $rel" }
    if ($chars + $rel.Length -gt 6000 -and $batch.Count) {
      Run-Git --literal-pathspecs -C $repo clean -q -ffx -- @batch | Out-Null
      $batch.Clear(); $chars = 0
    }
    $batch.Add($rel); $chars += $rel.Length + 3
  }
  if ($batch.Count) { Run-Git --literal-pathspecs -C $repo clean -q -ffx -- @batch | Out-Null }
  # Exact file pathspecs leave their parents behind, and the broad clean excludes the fleet trees.
  # Remove only empty parents of the cleared files, stopping at the roots or a surviving sibling.
  $seen = @{}
  foreach ($rel in $paths) {
    $parent = $rel -replace '/[^/]+$', ''
    while ($parent -match '^godot/(?:gen|assets/ships)/' -and -not $seen.ContainsKey($parent)) {
      $dir = Assert-PayloadPath $repo $parent
      if ([IO.Directory]::Exists($dir)) {
        if ([IO.Directory]::GetFileSystemEntries($dir).Length) { break }
        [IO.Directory]::Delete($dir)
      }
      $seen[$parent] = $true
      $parent = $parent -replace '/[^/]+$', ''
    }
  }
}
function Reset-SlotImportFingerprint($repo, $rel) {
  # Godot names the stamp by resource path, not file content. If a publish changes bytes without changing mtime,
  # dropping just this generated stamp makes the editor reimport without losing the sidecar's options or UID.
  $md5 = [Security.Cryptography.MD5]::Create()
  try { $digest = $md5.ComputeHash([Text.Encoding]::UTF8.GetBytes('res://' + $rel.Substring(6))) }
  finally { $md5.Dispose() }
  $hex = [BitConverter]::ToString($digest).Replace('-', '').ToLowerInvariant()
  $leaf = [IO.Path]::GetFileName($rel)
  $stamp = Assert-PayloadPath $repo "godot/.godot/imported/$leaf-$hex.md5"
  if ([IO.File]::Exists($stamp)) { [IO.File]::Delete($stamp) }
  # The editor uses whole-second source and sidecar times to decide whether to look at the stamp.
  $sidecar = Assert-PayloadPath $repo "$rel.import"
  $now = [DateTime]::UtcNow
  $next = [IO.File]::GetLastWriteTimeUtc($sidecar).AddSeconds(1)
  [IO.File]::SetLastWriteTimeUtc($sidecar, $(if ($next -gt $now) { $next } else { $now }))
}
function Sync-SlotFleet($repo, $dir, $warm, $installed, $writes, [switch]$UseSnapshot) {
  Write-Output "[$([DateTime]::UtcNow.ToString('o'))] ships copy start gpu=none source=$installed"
  $copied = 0; $kept = 0; $rc = 1
  try {
    $tracked = @{}
    foreach ($rel in (Run-Git -C $repo -c core.quotepath=false ls-files -- godot/gen godot/assets/ships)) { $tracked[$rel] = $true }
    $orphaned = @(foreach ($rel in $warm.Sidecars.Keys) {
      $owner = $warm.Sidecars[$rel]
      if (-not $warm.Source.ContainsKey($owner) -and -not [IO.File]::Exists((Join-Path $repo $owner))) { $rel }
    })
    Clear-SlotShipPaths $repo $orphaned
    if (-not $unix -and $env:OJ_LEAN_SLOT -eq '1' -and $warm.Source.Count) {
      Seed-SlotShipPayloads $dir $repo $installed $warm.Source
    }
    foreach ($rel in $warm.Source.Keys) {
      if ($tracked.ContainsKey($rel)) { continue }
      $src = $warm.Source[$rel]
      $dst = Assert-PayloadPath $repo $rel
      $sha = $warm.Keep[$rel]
      $unchanged = $sha -and [IO.File]::Exists($dst)
      if ($unchanged) { $kept++ }
      else {
        if (-not [IO.File]::Exists($dst)) {
          [void][IO.Directory]::CreateDirectory((Split-Path -Parent $dst))
          # Never overwrite. Only the reset may remove a saved/proven old file, and the pin may own this path.
          [IO.File]::Copy($src.FullName, $dst)
          [IO.File]::SetLastWriteTimeUtc($dst, $src.LastWriteTimeUtc)
          $copied++
        }
        $sha = Hash $dst
        if ($sha -ne (Hash $src.FullName)) { throw "installed fleet changed while copying $rel" }
      }
      $seededImport = $false
      if (-not $tracked.ContainsKey("$rel.import") -and $warm.Imports.ContainsKey("$rel.import")) {
        $importSrc = $warm.Imports["$rel.import"]
        $importDst = Assert-PayloadPath $repo "$rel.import"
        $needCopyImport = -not [IO.File]::Exists($importDst)
        if (-not $needCopyImport -and $UseSnapshot) {
          $existingImport = Get-Item -LiteralPath $importDst -Force
          if ($existingImport -isnot [IO.FileInfo] -or ($existingImport.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
            throw "slot import sidecar is not a plain file: $importDst"
          }
          if ($existingImport.Length -ne $importSrc.Length -or (Hash $importDst) -cne (Hash $importSrc.FullName)) {
            [IO.File]::Delete($importDst)
            $needCopyImport = $true
          }
        }
        if ($needCopyImport) {
          [void][IO.Directory]::CreateDirectory((Split-Path -Parent $importDst))
          [IO.File]::Copy($importSrc.FullName, $importDst)
          [IO.File]::SetLastWriteTimeUtc($importDst, $importSrc.LastWriteTimeUtc)
          if ((Hash $importDst) -cne (Hash $importSrc.FullName)) { throw "installed fleet changed while copying $rel.import" }
          $seededImport = $true
        }
      }
      if ((-not $unchanged -or $seededImport) -and [IO.File]::Exists("$dst.import")) {
        Reset-SlotImportFingerprint $repo $rel
      }
      $writes.Add(@{ path = $rel; hash = $sha; size = $src.Length })
    }
    if ($UseSnapshot) {
      foreach ($impRel in $warm.Imports.Keys) {
        if ($tracked.ContainsKey($impRel)) { continue }
        $owner = $impRel.Substring(0, $impRel.Length - 7)
        if ($warm.Source.ContainsKey($owner) -and -not $tracked.ContainsKey($owner)) { continue }
        $importSrc = $warm.Imports[$impRel]
        $importDst = Assert-PayloadPath $repo $impRel
        $needCopyImport = -not [IO.File]::Exists($importDst)
        if (-not $needCopyImport) {
          $existingImport = Get-Item -LiteralPath $importDst -Force
          if ($existingImport -isnot [IO.FileInfo] -or ($existingImport.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
            throw "slot import sidecar is not a plain file: $importDst"
          }
          if ($existingImport.Length -ne $importSrc.Length -or (Hash $importDst) -cne (Hash $importSrc.FullName)) {
            [IO.File]::Delete($importDst)
            $needCopyImport = $true
          }
        }
        if ($needCopyImport) {
          [void][IO.Directory]::CreateDirectory((Split-Path -Parent $importDst))
          [IO.File]::Copy($importSrc.FullName, $importDst)
          [IO.File]::SetLastWriteTimeUtc($importDst, $importSrc.LastWriteTimeUtc)
          if ((Hash $importDst) -cne (Hash $importSrc.FullName)) { throw "installed fleet changed while copying $impRel" }
        }
      }
    }
    if ($warm.ManifestHash -and $warm.ManifestHash -ne (Hash (Join-Path $installed 'gen/manifest.json'))) {
      throw 'installed fleet manifest changed during checkout; retry with one published fleet'
    }
    $rc = 0
  } finally {
    Write-Output "[$([DateTime]::UtcNow.ToString('o'))] ships copy end gpu=none exit=$rc copied=$copied unchanged=$kept retained_sidecars=$($warm.Sidecars.Count - $orphaned.Count)"
  }
}
function Reset-SlotInner($dir, $attempt, $name, [ref]$jobPin, [scriptblock]$prepare, $token) {
  # The slot's repo at exactly $pin, the last job's own leftovers saved first, ready for the ships step.
  Assert-SlotDir $dir
  $repo = Join-Path $dir 'repo'
  $last = Join-Path $dir 'last_use.txt'
  $installed = Join-Path $vt 'build/godot'
  $snapshotDir = Join-Path $attempt 'ships_snapshot'
  $useSnapshot = $false
  if ((Test-Path -LiteralPath (Join-Path $snapshotDir '.opus-ships-snapshot') -PathType Leaf)) {
    Assert-NoLinks $snapshotDir
    $installed = $snapshotDir
    $useSnapshot = $true
  }
  $warm = Get-WarmFleet $installed
  $exists = Test-Path -LiteralPath $repo
  $benchLeaseToken = $null
  if ($exists) {
    $u = @{}; $work = @()
    $details = [Collections.Generic.List[string]]::new()
    try {
      $u = Get-SlotLastUse $dir
      if ($name -ceq 'bench' -and $u.name -ceq 'bench' -and $u.attempt -ceq $attempt -and
          (Test-SlotHeld $dir $token) -and (Get-LiveSlotOwner $dir)) { $benchLeaseToken = $token }
      $work = @(Get-SlotWork $repo $warm ([ref]$details) -CheckOrigin -CheckRecoveryCopies -BenchLeaseToken $benchLeaseToken)
    }
    catch {
      # A failed fetch is not proof the commit is missing. Stop this checkout without creating a hold.
      if ($_.Exception.Data['slot_origin_check_failed']) { throw }
      $reason = $_.Exception.Message
      if (-not $details.Count) { try { $null = Get-SlotUnexplained $repo $dir $null ([ref]$details) } catch {} }
      if (-not (Move-ReleasedSlotRepo $dir)) { Set-SlotHold $dir $reason $u $attempt $details }
      $exists = $false
    }
    if ($exists -and $work.Count) {
      $patches = @()
      $resultLease = $null
      try {
        $results = Get-SlotResultRoot $u
        $previous = if ($results) { Join-Path $results 'slot_leftovers' }
        if ($results) {
          $guard = Split-Path -Parent $u.attempt
          $leasePath = Join-Path $guard '.voidsworn-run-active'
          try {
            Assert-NoLinks $leasePath
            $resultLease = [IO.File]::Open($leasePath, 'OpenOrCreate', 'ReadWrite', 'None')
          }
          catch [IO.IOException] { $results = $null }
          if (-not (Test-Path -LiteralPath $u.attempt -PathType Container)) { $results = $null }
        }
        # If a pre-relay save exists, keep any later changes in slot-owned recovery, not in the finished relay tree.
        $alreadySaved = $results -and (Test-Path -LiteralPath $previous)
        $dest = if ($results -and -not $alreadySaved) { $previous }
          else { Join-Path $dir ('leftovers_' + [guid]::NewGuid().ToString('N')) }
        $prior = Get-SlotSavedLoose $repo $work $u
        if ($prior.Pending.Count) {
          $saved = Save-SlotWithOverflow $dir $repo $prior.Pending $dest $u ([ref]$patches) -Stage7Rollback:([bool]$results)
          if ($saved.StartsWith('slot overflow saved')) {
            $check = Get-SlotSavedLoose $repo $prior.Pending $u
            if (@($check.Pending | Where-Object { $_.StartsWith('new: ') }).Count) { throw 'slot overflow save failed: one or more loose copies did not verify' }
            Remove-SavedSlotLoose $check.Copies
            Write-Output $saved
          } elseif ($alreadySaved -and -not (Test-Paused) -and (Test-SameSlotLeftovers $previous $dest)) {
            $null = Remove-LinkSafeTree $dest
            Write-Output "slot work already saved before relay: $previous"
          } else { Write-Output $saved }
        }
        Remove-SavedSlotLoose $prior.Copies
        if ($prior.Copies.Count) {
          $when = if ($previous -and -not @($prior.Copies | Where-Object { -not $_.Copy.StartsWith($previous + $sep, [StringComparison]::OrdinalIgnoreCase) }).Count) { ' before relay' } else { '' }
          Write-Output "slot work already saved${when}: $($prior.Copies.Count) verified file(s) removed from the checkout"
        }
      }
      catch {
        $reason = $_.Exception.Message
        $overflowFailed = $reason.StartsWith('slot overflow save failed:')
        $saved = if ($patches.Count) { "; saved patches: $($patches -join ', ')" }
        if (-not (Move-ReleasedSlotRepo $dir)) { Set-SlotHold $dir "the last job's leftovers in $repo could not be saved ($reason$saved); the slot is kept as it is" $u $attempt $details -OverflowFailure:$overflowFailed }
        $exists = $false
      } finally { if ($resultLease) { $resultLease.Dispose() } }
    }
  }
  if ($prepare) {
    # Codex prepares all needed refs and objects while we hold the slot reset lock. Do not take the mirror lock again.
    $jobPin.Value = & $prepare $repo
  }
  $pin = $jobPin.Value
  if ($pin -cnotmatch '\A[0-9a-f]{40}\z') { throw 'slot preparation did not return a commit pin' }
  if ($exists) {
    if ((Get-PCGitOutput $gitExe @('-C',$repo,'cat-file','-e',"$pin^{commit}")).Code -ne 0) {
      if ($prepare) { throw 'prepared slot is missing its commit pin' }
      Invoke-WithPinnedMirror $pin {
        Run-Git -C $repo fetch -q --no-prune --no-prune-tags --no-auto-maintenance --no-tags --refmap= $mirror $pin | Out-Null
      }
    }
    Write-Output "slot repo reused: $repo"
  } else {
    if (-not $prepare) {
      Invoke-WithPinnedMirror $pin { Run-Git -c core.autocrlf=false clone --local -q --no-checkout $mirror $repo | Out-Null }
    }
    Run-Git -C $repo config gc.auto 0 | Out-Null
    Write-Output "slot repo seeded: $repo"
    if ($env:OJ_LEAN_SLOT -eq '1') {
      try { Initialize-SlotTrackedTree $dir $repo $pin }
      catch { Write-Output "slot tracked seed not reused: $($_.Exception.Message)" }
    }
  }
  Run-Git -C $repo cat-file -e "$pin^{commit}" | Out-Null
  if ($benchLeaseToken -and (-not (Test-SlotHeld $dir $token) -or -not (Get-LiveSlotOwner $dir))) {
    throw "the lease on $dir was lost before resetting the bench checkout"
  }
  if ($exists -and $warm.ManifestHash) {
    $remove = @(foreach ($rel in $warm.Old) {
      if ($warm.Keep.ContainsKey($rel)) { continue }
      if ($warm.Sidecars.ContainsKey($rel)) {
        if ($useSnapshot -and $rel -match '\.import\z' -and -not $warm.Imports.ContainsKey($rel)) {
          $warm.Sidecars.Remove($rel)
          $rel
        }
        continue
      }
      $rel
    })
    Clear-SlotShipPaths $repo $remove
  } else { $warm.Keep.Clear(); $warm.Sidecars.Clear() }
  Run-Git -C $repo -c core.autocrlf=false -c advice.detachedHead=false checkout -q -f --detach $pin | Out-Null
  if ($warm.ManifestHash) {
    Run-Git -C $repo clean -q -ffdx -e /godot/.godot/ -e '*.import' -e '!/godot/.stage7-replaced-*/**/*.import' -e /godot/gen/ -e /godot/assets/ships/ | Out-Null
  } else {
    Run-Git -C $repo clean -q -ffdx -e /godot/.godot/ -e '*.import' -e '!/godot/.stage7-replaced-*/**/*.import' -e '!/godot/gen/**/*.import' -e '!/godot/assets/ships/**/*.import' | Out-Null
  }
  $writes = [Collections.Generic.List[object]]::new()
  Sync-SlotFleet $repo $dir $warm $installed $writes -UseSnapshot:$useSnapshot
  if ($env:OJ_LEAN_SLOT -ne '1' -and (Test-Path -LiteralPath (Join-Path $dir 'shared_payloads.txt'))) {
    Materialize-SlotPayloads $dir $repo
  }
  $head = (Run-Git -C $repo rev-parse HEAD) | Select-Object -Last 1
  if ($head -ne $pin) { throw "slot repo $repo is at $head, not the pin $pin" }
  $changed = @(Run-Git -C $repo status --porcelain --untracked-files=no | Where-Object { $_ })
  if ($changed.Count) { throw "slot repo $repo still differs from the pin after the reset: $($changed[0])" }
  Assert-NoLinks $last
  [IO.File]::WriteAllLines($last, [string[]]@("attempt $attempt", "name $name", "pin $pin", "at $([DateTime]::UtcNow.ToString('o'))"))
  $ledger = @{ token = $token; head = $head; clean = Get-SlotUseStamp $dir; entries = @(); pending = $null; receipts = @(); publication = $null }
  Add-SlotWrites $ledger 'fleet' $writes
  Write-SlotLedger $dir $ledger
  return $repo
}
function Open-SlotReviewLock($path, $dryRun) {
  $file = Get-Item -LiteralPath $path -Force -ErrorAction SilentlyContinue
  if ($file -and ($file -isnot [IO.FileInfo] -or ($file.Attributes -band [IO.FileAttributes]::ReparsePoint))) {
    throw 'slot lock is not a plain file'
  }
  if ($dryRun) {
    if ($file) { return [IO.File]::Open($path, 'Open', 'Read', 'None') }
  } else { return [IO.File]::Open($path, 'OpenOrCreate', 'ReadWrite', 'None') }
}
function Get-AutomaticSlotHold($text, $use, $owner) {
  $lastUse = [regex]::Escape("last use: $($use.attempt) $($use.name)")
  if ($text -cmatch ('\A(?<reason>Failed GPU attempt (?<token>[0-9a-f]{32})\.)\r?\n' + $lastUse + '\r?\n\z')) {
    $reason = $Matches['reason']; $token = $Matches['token']
    if ($owner -cmatch "(?m)^token $token\r?$" -and (Get-SlotResultRoot $use)) {
      return @{ reason = $reason; failed = $true; ledger = $false }
    }
    return
  }
  if ($text -cmatch ('\A(?<reason>[^\r\n]+)\r?\n' + $lastUse +
      '\r?\n(?:unexplained: [^\r\n]+\r?\n)*(?<ledger>Write ledger hold\.\r?\n)?(?:The Board removes this file once it has looked|The watcher retries this hold automatically)\.\r?\n\z')) {
    return @{ reason = $Matches['reason']; failed = $false; ledger = $Matches.ContainsKey('ledger') }
  }
}
function Assert-DeadSlotOwner($dir, $owner, $hold = '', $aged = $false) {
  # Use the job's PID and start time, like Clear-SlotHold. The exclusive lease
  # also covers a holder between starting up and publishing its ready receipt.
  # Audit Dec 8: past two hours ($aged) a missing or unclear owner, receipt or identity no longer keeps the hold
  # forever; every process record that can be read must still be dead (Move-SlotHoldEvidence also refuses a live
  # process naming the slot).
  $ready = ''
  if ($owner -cmatch '(?m)^token ([0-9a-f]{32})\r?$') {
    $ready = Read-SlotNote (Join-Path $dir "holder_$($Matches[1]).txt")
    if ($ready -and $ready -cnotmatch '\Aheld [1-9][0-9]* [0-9]+\z' -and -not $aged) { throw 'slot holder receipt is unclear' }
  } elseif (-not $aged) { throw 'slot owner token is missing' }
  if ($owner -notmatch '(?m)^job process [1-9][0-9]* [0-9]+\r?$' -and -not $aged) { throw 'slot job identity is missing' }
  $records = @([regex]::Matches("$owner`n$hold`n$ready", '(?im)^(?:job process|holder|held|pid)\b[^\r\n]*') |
    Where-Object { $_.Value -match '^(?:job process|holder|held|pid) ([1-9][0-9]*)(?: ([0-9]+))?$' -or -not $aged })
  $known = @{}
  foreach ($record in $records) {
    if ($record.Value -notmatch '^(?:job process|holder|held|pid) ([1-9][0-9]*)(?: ([0-9]+))?$') { throw 'slot process identity is unclear' }
    if ($Matches[2]) { $known[[int]$Matches[1]] = [long]$Matches[2] }
  }
  foreach ($record in $records) {
    $null = $record.Value -match '^\D+([0-9]+)(?: ([0-9]+))?$'
    $id = [int]$Matches[1]
    $start = if ($Matches[2]) { [long]$Matches[2] } else { $known[$id] }
    $proc = Get-Process -Id $id -ErrorAction SilentlyContinue
    if (-not $proc) { continue }
    # A killed Linux job can stay a zombie until its parent reaps it; it holds nothing (same test as the start-time helper).
    if ($unix -and (Test-Path -LiteralPath "/proc/$id/status") -and ([IO.File]::ReadAllText("/proc/$id/status") -match '(?m)^State:\s+Z')) { $proc.Dispose(); continue }
    try {
      if (-not $proc.HasExited -and (-not $start -or [Math]::Abs($proc.StartTime.ToUniversalTime().Ticks - $start) -lt 20000000)) {
        throw "slot process $id may still run"
      }
    } finally { $proc.Dispose() }
  }
}
function Get-HoldBlockReason($dir) {
  if (Test-Paused) { return 'PC pause is active' }
  Get-JobKeepReason $dir $dir
}
function Write-SlotHealLog($line) {
  # The watcher captures slotqueueheal output. The explicit legacy sweep has no scanner to forward it.
  if ($Action -eq 'slotqueuesweep') {
    $log = Join-Path $vt 'queue/logs/watcher.log'
    Assert-NoLinks $log
    $null = [IO.Directory]::CreateDirectory((Split-Path -Parent $log))
    [IO.File]::AppendAllText($log, "[$([DateTime]::UtcNow.ToString('o'))] $line`r`n")
  }
  Write-Output $line
}
function Write-HoldKept($dir, $why) {
  $name = Split-Path -Leaf $dir
  $kind = if ($name -ceq 'slot_cpu') { 'CPU' } else { 'GPU' }
  Write-SlotHealLog "$kind warm slot kept: $name ($why)"
}
function Assert-NoSlotProcess($dir) {
  $processes = if ($unix) { @(& (Get-Command ps -CommandType Application | Select-Object -First 1).Source -eo 'pid=,args=') } else {
    @(Get-CimInstance Win32_Process -OperationTimeoutSec 5 | Where-Object { $_.ProcessId -ne $PID } |
      ForEach-Object { "$($_.ProcessId) $($_.CommandLine)" })
  }
  if ($unix -and $LASTEXITCODE -ne 0) { throw 'could not list processes naming the slot' }
  $pattern = [regex]::Escape($dir.Replace('\', '/')) + '(?=[/\s"'']|$)'
  foreach ($line in $processes) {
    if ("$line".Replace('\', '/') -match $pattern -and $line -match '^\s*([0-9]+)\s' -and [int]$Matches[1] -ne $PID) {
      throw "live process $($Matches[1]) names the slot folder"
    }
  }
}
function Move-SlotHoldEvidence($dir, $file, $owner, $hold, $reason, [switch]$PreserveRepo) {
  Assert-NoSlotProcess $dir
  $dest = Join-Path $dir ('saved-leftovers/' + [guid]::NewGuid().ToString('N'))
  Assert-NoLinks $dest
  $null = [IO.Directory]::CreateDirectory($dest)
  $hashes = [ordered]@{}
  foreach ($name in @($file.Name, 'owner.txt', 'last_use.txt', 'write_ledger.json')) {
    $src = Join-Path $dir $name
    Assert-NoLinks $src
    if (-not (Test-Path -LiteralPath $src)) { $hashes[$name] = $null; continue }
    $copy = Join-Path $dest $name
    [IO.File]::Copy($src, $copy)
    $hashes[$name] = Hash $copy
    if ((Hash $src) -ne $hashes[$name]) { throw "slot evidence changed: $name" }
  }
  Save-SlotReceipt (Join-Path $dest 'sha256.json') $hashes
  $blocked = Get-HoldBlockReason $dir
  if ($blocked) { throw $blocked }
  $ownerFile = Join-Path $dir 'owner.txt'
  if ((Read-SlotNote $ownerFile) -cne $owner -or (Read-SlotNote $file.FullName) -cne $hold -or
      (Hash $file.FullName) -ne $hashes[$file.Name]) { throw 'slot evidence changed during proof' }
  $repo = Join-Path $dir 'repo'
  Assert-NoLinks $repo
  # Issue 4219: on a clean read-only Failed GPU attempt, keep the warm checkout and its .godot/imported BPTC cache
  # in place. Only the hold text, owner, last use and ledger are archived so the next lease starts warm.
  if ($PreserveRepo) {
    if ([IO.Directory]::Exists($repo)) {
      Save-SlotReceipt (Join-Path $dest 'preserved_repo.json') @{ path = $repo; reason = 'clean_failed_gpu_attempt' }
    } elseif (Test-Path -LiteralPath $repo) { throw 'repo is not a folder' }
  } elseif ([IO.Directory]::Exists($repo)) { [IO.Directory]::Move($repo, (Join-Path $dest 'original_repo')) }
  elseif (Test-Path -LiteralPath $repo) { throw 'repo is not a folder' }
  if ($owner -and $owner -notmatch '(?m)^released ') {
    [IO.File]::AppendAllText($ownerFile, "`r`nreleased $([DateTime]::UtcNow.ToString('o')) ($reason; evidence kept)`r`n")
  }
  [IO.File]::Move($file.FullName, (Join-Path $dest 'released_hold.txt'))
  $name = Split-Path -Leaf $dir
  $kept = if ($PreserveRepo) { '; repo kept warm (clean failed GPU attempt)' } else { '' }
  Write-SlotHealLog "$(Get-WarmSlotLabel $name) $name released: $reason; evidence kept in $dest$kept"
}
function Test-CleanFailedGpuRepo($dir) {
  # Issue 4219 / Issue 4206: a GPU slot whose last job failed read-only (perf gate miss, look check non-zero) has no
  # unexplained edits and a valid .git checkout; its warm BPTC .godot/imported cache must survive the hold so the
  # next lease does not pay for a 58 minute cold --import. Any throw, unexplained edit or missing repo keeps the
  # historical quarantine behavior (evidence moved into saved-leftovers/original_repo).
  if ((Split-Path -Leaf $dir) -cnotin (Get-SlotNames gpu)) { return $false }
  $repo = Join-Path $dir 'repo'
  if (-not [IO.Directory]::Exists($repo)) { return $false }
  try { Assert-NoLinks $repo } catch { return $false }
  try {
    $unexplained = @(Get-SlotWork $repo -CheckRecoveryCopies)
    return ($unexplained.Count -eq 0)
  } catch { return $false }
}
function Save-DeadSlotHold($dir) {
  Assert-SlotDir $dir
  $lease = $null; $reset = $null
  try {
    $lease = Open-SlotReviewLock (Join-Path $dir '.slot-lease') $false
    $reset = Open-SlotReviewLock (Join-Path $dir '.slot-reset') $false
    $blocked = Get-HoldBlockReason $dir
    if ($blocked) { Write-HoldKept $dir $blocked; return }
    $file = Get-SlotHoldMarker $dir
    if (-not $file) { Write-HoldKept $dir 'hold marker is gone'; return }
    $markers = @(Get-ChildItem -LiteralPath $dir -Force -Filter 'hold.txt.*.clearing')
    if ($markers.Count -gt 1 -or ($markers.Count -and $file.Name -ceq 'hold.txt')) { Write-HoldKept $dir 'multiple hold markers'; return }
    Assert-NoLinks $file.FullName
    $owner = Read-SlotNote (Join-Path $dir 'owner.txt')
    $hold = Read-SlotNote $file.FullName
    $info = Get-SlotHoldInfo $dir $file
    if ($info.slot -ceq 'slot_cpu' -and -not $info.ledger_hold) {
      Write-HoldKept $dir 'not a CPU write-ledger hold'; return
    }
    $aged = $info.age_seconds -ge 7200
    # Older heads, including the CPU slot's 200 MB hold, wrote the original cap error verbatim.
    $capHold = $info.ledger_hold -and $info.reason -match 'could not be saved \((?:slot overflow save failed:|new files (?:subject to the results cap )?total |(?:index|changes)\.patch (?:would exceed the save limit|brings the saved files to))'
    if (Get-LiveSlotOwner $dir) { Write-HoldKept $dir 'slot owner is still running'; return }
    if (-not $aged -and $file.Name -cne 'hold.txt') { Write-HoldKept $dir 'hold review marker is younger than two hours'; return }
    $preserveRepo = $false
    if ($hold.StartsWith('Failed GPU attempt ', [StringComparison]::Ordinal)) {
      $automatic = Get-AutomaticSlotHold ([IO.File]::ReadAllText($file.FullName)) (Get-SlotLastUse $dir) $owner
      # Audit Dec 8: a failed attempt that no longer matches its owner is released once it is two hours old, like
      # every other unowned hold (evidence kept), instead of holding the slot forever.
      if (-not $automatic.failed -and -not $aged) { Write-HoldKept $dir 'failed attempt does not match the slot owner and last use'; return }
      Assert-DeadSlotOwner $dir $owner $hold $aged
      # Issue 4219: a clean read-only Failed GPU attempt keeps the warm repo; only the hold evidence is archived.
      $preserveRepo = Test-CleanFailedGpuRepo $dir
    } elseif (-not $aged) {
      if (-not ($info.ledger_hold -and ($info.old -or $capHold))) {
        Write-HoldKept $dir 'hold is not a failed attempt or an aged write-ledger hold, and is younger than two hours'; return
      }
      if ($owner -notmatch '(?m)^released ') { Assert-DeadSlotOwner $dir $owner $hold }
    }
    $reason = if ($aged) { 'unowned hold aged at least two hours' } else { 'dead owner' }
    if ($info.ledger_hold) {
      $repo = Join-Path $dir 'repo'
      Assert-NoLinks $repo
      if ([IO.Directory]::Exists($repo)) {
        $work = @(Get-SlotWork $repo -CheckRecoveryCopies)
        $use = Get-SlotLastUse $dir
        $prior = Get-SlotSavedLoose $repo $work $use
        if ($prior.Pending.Count -and -not $capHold) {
          Write-HoldKept $dir "$($prior.Pending.Count) unique or unproven leftover(s): $($prior.Pending[0])"; return
        }
        Assert-NoSlotProcess $dir
        if ($prior.Pending.Count) {
          try {
            $saved = Save-SlotOverflow $dir $repo $prior.Pending $use
            $check = Get-SlotSavedLoose $repo $prior.Pending $use
            if (@($check.Pending | Where-Object { $_.StartsWith('new: ') }).Count) { throw 'one or more loose copies did not verify' }
            Remove-SavedSlotLoose $check.Copies
            $name = Split-Path -Leaf $dir
            Write-SlotHealLog "$(Get-WarmSlotLabel $name) $name overflow saved and verified in $saved"
          } catch {
            $failure = Get-SlotOverflowFailure $_.Exception
            if ($file.Name -ceq 'hold.txt') {
              $first = "the last job's leftovers in $repo could not be saved ($failure); the slot is kept as it is"
              if ($first -cne $info.reason -and (Read-SlotNote $file.FullName) -ceq $hold) {
                $note = Join-Path $dir 'overflow-hold-note.tmp'
                $backup = Join-Path $dir 'overflow-hold-previous.txt'
                Assert-NoLinks $note; Assert-NoLinks $backup
                $tail = $hold.Substring($info.reason.Length) -creplace 'The Board removes this file once it has looked\.\z', 'The watcher retries this hold automatically.'
                [IO.File]::WriteAllText($note, $first + $tail + "`r`n")
                [IO.File]::Replace($note, $file.FullName, $backup)
              }
            }
            Write-HoldKept $dir $failure; return
          }
        }
        Remove-SavedSlotLoose $prior.Copies
      }
      $reason = 'only rebuildable or already saved leftovers'
    }
    if ($preserveRepo) { $reason = "$reason; clean read-only failed GPU attempt" }
    Move-SlotHoldEvidence $dir $file $owner $hold $reason -PreserveRepo:$preserveRepo
  } catch {
    Write-HoldKept $dir $_.Exception.Message
  } finally { if ($reset) { $reset.Dispose() }; if ($lease) { $lease.Dispose() } }
}
function Clear-SlotHold($name, $dryRun, $mergeRelease = $false) {
  if ($name -cnotin (Get-AllWarmSlotNames)) { throw 'not a warm slot' }
  # The explicit Board merge abort uses the legacy GPU recovery ZIP, not overflow repair.
  if ($mergeRelease -and $name -cnotin (Get-SlotNames gpu)) { throw 'merge release is only for a warm GPU slot' }
  $dir = Join-Path $slotsRoot $name
  Assert-SlotDir $dir
  $lease = $null; $reset = $null
  try {
    $lease = Open-SlotReviewLock (Join-Path $dir '.slot-lease') $dryRun
    $reset = Open-SlotReviewLock (Join-Path $dir '.slot-reset') $dryRun
    $owner = Get-Item -LiteralPath (Join-Path $dir 'owner.txt') -Force -ErrorAction SilentlyContinue
    $txt = ''
    if ($owner) {
      if ($owner -isnot [IO.FileInfo] -or ($owner.Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw 'slot owner record is not a plain file' }
      $txt = [IO.File]::ReadAllText($owner.FullName)
    }
    if (Get-ChildItem -LiteralPath $dir -Force -Filter 'hold.txt.*.clearing') { throw 'a slot hold review is already in flight' }
    $hold = Get-Item -LiteralPath (Join-Path $dir 'hold.txt') -Force
    if ($hold -isnot [IO.FileInfo] -or ($hold.Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw 'slot hold is not a plain file' }
    $u = Get-SlotLastUse $dir
    $repo = Join-Path $dir 'repo'
    $text = [IO.File]::ReadAllText($hold.FullName)
    $automatic = Get-AutomaticSlotHold $text $u $txt
    if (-not $automatic -or ($mergeRelease -and $automatic.failed)) { throw 'not an automatic slot hold' }
    # A release receipt is not proof that the job or a spawned process stopped.
    if ($automatic.failed -or ($owner -and $txt -notmatch '(?m)^released ')) { Assert-DeadSlotOwner $dir $txt $text }
    $keep = Get-JobKeepReason $dir $dir
    if ($keep) { throw $keep }
    if (Test-Paused) { throw 'PC pause is active' }
    $script:mirrorLock = Open-SlotReviewLock ($mirror + '.lock') $dryRun
    $script:mirrorReadOnly = [bool]$dryRun
    $result = 'only rebuildable leftovers'
    if (-not $mergeRelease) {
      Assert-NoLinks $repo
      $work = @(if (Test-Path -LiteralPath $repo) { Get-SlotWork $repo -CheckRecoveryCopies })
      if ($work.Count) {
        $pending = (Get-SlotSavedLoose $repo $work $u).Pending
        if ($pending.Count) { throw "$($pending.Count) leftover(s) not proven by the write ledger or a saved copy" }
        Assert-NoSlotProcess $dir
        $result = 'only rebuildable or already saved leftovers'
      }
    } else {
      $mergeHead = Join-Path $repo '.git/MERGE_HEAD'
      Assert-NoLinks $mergeHead
      if (-not (Test-Path -LiteralPath $mergeHead -PathType Leaf)) { throw 'no in-progress merge; the slot was left alone' }
      if (-not $dryRun) {
        # Explicit Board recovery for a conflict, never part of normal release.
        $saved = Save-HeldSlotRecovery $dir $automatic.reason $u
        $info = Get-SlotHoldInfo $dir $hold
        $null = Write-SlotBoardEvent 'hold-saved' $info 'board-release' $saved
        Write-Output "GPU slot recovery ZIP: $saved"
        Run-Git -C $repo merge --abort | Out-Null
        Run-Git -C $repo restore --source=HEAD --staged --worktree -- . | Out-Null
        if ((Test-Path -LiteralPath $mergeHead) -or
            @(Run-Git --no-optional-locks -C $repo status --porcelain --untracked-files=no | Where-Object { $_ }).Count) {
          throw 'merge or tracked changes remain; the slot is still held'
        }
      }
      $result = 'merge aborted, tracked files restored'
    }
    if (Test-Paused) { throw 'PC pause is active' }
    if ($automatic.failed) { Assert-NoSlotProcess $dir }
    $label = Get-WarmSlotLabel $name
    if ($dryRun) { Write-Output "$label hold would release: $name ($result)"; return }
    $current = Get-Item -LiteralPath $hold.FullName -Force
    if ($current -isnot [IO.FileInfo] -or ($current.Attributes -band [IO.FileAttributes]::ReparsePoint) -or
        [IO.File]::ReadAllText($current.FullName) -cne $text) { throw 'slot hold changed during proof' }
    [IO.File]::Delete($hold.FullName)
    Write-Output "$label hold released: $name ($result)"
  } finally {
    $script:mirrorReadOnly = $false
    if ($script:mirrorLock) { $script:mirrorLock.Dispose(); $script:mirrorLock = $null }
    if ($reset) { $reset.Dispose() }
    if ($lease) { $lease.Dispose() }
  }
}
function Get-SlotDeletingDirs($dir) {
  $root = Join-Path $dir 'saved-leftovers'
  Assert-NoLinks $root
  if (Test-Path -LiteralPath $root) {
    if (-not [IO.Directory]::Exists($root)) { throw "saved-leftovers is not a folder: $root" }
    Get-ChildItem -LiteralPath $root -Force -Filter '.deleting-*' | Where-Object Name -cmatch '\A\.deleting-[0-9a-f]{32}\z'
  }
}
function Confirm-VerifiedDeleteReceipt([string]$slotName, [string]$deletingName) {
  $savesRoot = Join-Path $vt 'board/saved_slot_leftovers'
  Assert-NoLinks $savesRoot
  $rootItem = Get-Item -LiteralPath $savesRoot -Force -ErrorAction SilentlyContinue
  if ($rootItem -isnot [IO.DirectoryInfo] -or ($rootItem.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
    throw "no verified quarantine delete receipt outside .deleting-* for $deletingName"
  }
  $matched = $false
  $lastFailure = "no verified quarantine delete receipt outside .deleting-* for $deletingName"
  foreach ($saveDir in @($rootItem.EnumerateDirectories())) {
    if ($saveDir.Name -cnotmatch '\A[0-9a-f]{32}\z') { continue }
    if ($saveDir.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
    $receiptPath = Join-Path $saveDir.FullName 'quarantine/delete_receipt.json'
    if (-not [IO.File]::Exists($receiptPath)) { continue }
    try {
      Assert-NoLinks $receiptPath
      $receiptItem = Get-Item -LiteralPath $receiptPath -Force
      if ($receiptItem -isnot [IO.FileInfo] -or ($receiptItem.Attributes -band [IO.FileAttributes]::ReparsePoint)) { continue }
      $receipt = ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($receiptPath))
      if ($null -eq $receipt -or $receipt -isnot [pscustomobject]) { continue }
      if ((Get-SlotOptionalField $receipt 'schema') -cne 'voidsworn-quarantine-delete-receipt-v1') { continue }
      if ((Get-SlotOptionalField $receipt 'slot') -cne $slotName) { continue }
      if ((Get-SlotOptionalField $receipt 'deleting_name') -cne $deletingName) { continue }
      $matched = $true
      $archiveId = Get-SlotOptionalField $receipt 'archive_id'
      if (-not ($archiveId -is [string]) -or $archiveId -cnotmatch '\A[0-9a-f]{32}\z') {
        throw 'invalid archive_id in quarantine delete receipt'
      }
      $leftoversPath = Join-Path $saveDir.FullName 'leftovers.txt'
      Assert-NoLinks $leftoversPath
      $leftoversItem = Get-Item -LiteralPath $leftoversPath -Force -ErrorAction SilentlyContinue
      if ($leftoversItem -isnot [IO.FileInfo] -or ($leftoversItem.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
        throw 'saved leftovers.txt is missing outside .deleting-*'
      }
      $wantLeftSha = Get-SlotOptionalField $receipt 'leftovers_sha256'
      if (-not ($wantLeftSha -is [string]) -or $wantLeftSha -cnotmatch '\A[0-9a-f]{64}\z' -or (Hash $leftoversPath) -cne $wantLeftSha) {
        throw 'saved leftovers.txt hash does not match delete receipt'
      }
      $relHoldPath = Join-Path $saveDir.FullName 'quarantine/released_hold.txt'
      Assert-NoLinks $relHoldPath
      $relHoldItem = Get-Item -LiteralPath $relHoldPath -Force -ErrorAction SilentlyContinue
      if ($relHoldItem -isnot [IO.FileInfo] -or ($relHoldItem.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
        throw 'saved quarantine/released_hold.txt is missing outside .deleting-*'
      }
      $needIndexPatch = $false; $needChangesPatch = $false
      foreach ($line in [IO.File]::ReadAllLines($leftoversPath)) {
        if ($line -cmatch '\Acopied ([0-9a-f]{64}) ([0-9]+) (.+)\z') {
          $wantHash = $Matches[1]; $wantLen = [long]$Matches[2]; $rel = $Matches[3]
          $savedCopy = Assert-SlotWritePath (Join-Path $saveDir.FullName 'files') $rel
          Assert-NoLinks $savedCopy
          $copyItem = Get-Item -LiteralPath $savedCopy -Force -ErrorAction SilentlyContinue
          if ($copyItem -isnot [IO.FileInfo] -or ($copyItem.Attributes -band [IO.FileAttributes]::ReparsePoint) -or
              $copyItem.Length -ne $wantLen -or (Hash $copyItem.FullName) -cne $wantHash) {
            throw "saved leftover copy failed verification: $rel"
          }
        } elseif ($line.StartsWith('staged (in index.patch): ', [StringComparison]::Ordinal)) {
          $needIndexPatch = $true
        } elseif ($line.StartsWith('changed (in changes.patch): ', [StringComparison]::Ordinal)) {
          $needChangesPatch = $true
        }
      }
      foreach ($pair in @(
        @{ need = $needIndexPatch; name = 'index.patch'; key = 'index_patch_sha256' },
        @{ need = $needChangesPatch; name = 'changes.patch'; key = 'changes_patch_sha256' }
      )) {
        $wantPatchSha = Get-SlotOptionalField $receipt $pair.key
        if ($pair.need -or $null -ne $wantPatchSha) {
          $pp = Join-Path $saveDir.FullName $pair.name
          Assert-NoLinks $pp
          $pi = Get-Item -LiteralPath $pp -Force -ErrorAction SilentlyContinue
          if ($pi -isnot [IO.FileInfo] -or ($pi.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
            throw "saved $($pair.name) is missing outside .deleting-*"
          }
          if ($null -ne $wantPatchSha) {
            if (-not ($wantPatchSha -is [string]) -or $wantPatchSha -cnotmatch '\A[0-9a-f]{64}\z' -or (Hash $pp) -cne $wantPatchSha) {
              throw "saved $($pair.name) hash does not match delete receipt"
            }
          }
        }
      }
      $proofKind = Get-SlotOptionalField $receipt 'proof'
      if ($proofKind -cnotin @('github', 'closed_issue_squash_merge')) {
        throw "invalid proof kind in delete receipt: $proofKind"
      }
      $receiptIssue = Get-SlotOptionalField $receipt 'issue'
      if ($proofKind -ceq 'closed_issue_squash_merge') {
        $proofPath = Join-Path $saveDir.FullName 'quarantine/squash_merge_proof.json'
        Assert-NoLinks $proofPath
        $proofItem = Get-Item -LiteralPath $proofPath -Force -ErrorAction SilentlyContinue
        if ($proofItem -isnot [IO.FileInfo] -or ($proofItem.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
          throw 'saved quarantine/squash_merge_proof.json is missing outside .deleting-*'
        }
        $proofDoc = ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($proofPath))
        $pIssue = Get-SlotOptionalField $proofDoc 'issue'
        $pPr = Get-SlotOptionalField $proofDoc 'merged_pr'
        $pBundle = Get-SlotOptionalField $proofDoc 'bundle_file'
        $pBundleSha = Get-SlotOptionalField $proofDoc 'bundle_sha256'
        if ("$pIssue" -cnotmatch '\A[1-9][0-9]*\z' -or "$pPr" -cnotmatch '\A[1-9][0-9]*\z') {
          throw 'invalid issue or merged_pr in squash_merge_proof.json'
        }
        if ($null -eq $receiptIssue -or [int]$receiptIssue -ne [int]$pIssue) {
          throw 'delete receipt issue does not match squash_merge_proof.json'
        }
        if (-not ($pBundle -is [string]) -or $pBundle -cne 'unconfirmed_commits.bundle' -or
            -not ($pBundleSha -is [string]) -or $pBundleSha -cnotmatch '\A[0-9a-f]{64}\z') {
          throw 'invalid bundle record in squash_merge_proof.json'
        }
        if ((Get-SlotOptionalField $receipt 'bundle_sha256') -cne $pBundleSha) {
          throw 'delete receipt bundle_sha256 does not match squash_merge_proof.json'
        }
        $bundlePath = Join-Path $saveDir.FullName "quarantine/$pBundle"
        Assert-NoLinks $bundlePath
        $bundleItem = Get-Item -LiteralPath $bundlePath -Force -ErrorAction SilentlyContinue
        if ($bundleItem -isnot [IO.FileInfo] -or ($bundleItem.Attributes -band [IO.FileAttributes]::ReparsePoint) -or
            (Hash $bundleItem.FullName) -cne $pBundleSha) {
          throw 'saved unconfirmed_commits.bundle is missing or hash mismatch outside .deleting-*'
        }
      }
      if ($null -ne $receiptIssue) {
        if ("$receiptIssue" -cnotmatch '\A[1-9][0-9]*\z') { throw 'invalid issue in delete receipt' }
        if ((Get-SlotOptionalField $receipt 'issue_state') -cne 'closed') {
          throw "delete receipt issue #$receiptIssue is not marked closed"
        }
        Assert-QuarantineIssueClosed ([int]$receiptIssue)
      } else {
        $qDir = Join-Path $saveDir.FullName 'quarantine'
        foreach ($metaFile in @('sha256.json', 'owner.txt', 'last_use.txt', 'write_ledger.json', 'hold.txt')) {
          if ([IO.File]::Exists((Join-Path $qDir $metaFile))) {
            throw "delete receipt has null issue despite quarantine metadata file: $metaFile"
          }
        }
        if (@([IO.DirectoryInfo]::new($qDir).EnumerateFiles('hold.txt.*.clearing')).Count) {
          throw 'delete receipt has null issue despite hold clearing metadata'
        }
        foreach ($rl in [IO.File]::ReadAllLines($relHoldPath)) {
          if ($rl -imatch '\Alast use:') { throw 'delete receipt has null issue despite released_hold last use metadata' }
        }
      }
      return
    } catch {
      if ($matched) { throw }
      $lastFailure = $_.Exception.Message
    }
  }
  throw $lastFailure
}
function Clear-RelayedSlotOverflow($name, $dryRun) {
  if ($name -cnotin (Get-AllWarmSlotNames)) { throw 'not a warm slot' }
  $dir = Join-Path $slotsRoot $name
  $overflowDirs = @(Get-SlotOverflowDirs $dir)
  $deletingDirs = @(Get-SlotDeletingDirs $dir)
  if (-not $overflowDirs.Count -and -not $deletingDirs.Count) { return }
  Assert-SlotDir $dir
  $lease = $null; $reset = $null
  try {
    $lease = Open-SlotReviewLock (Join-Path $dir '.slot-lease') $dryRun
    $reset = Open-SlotReviewLock (Join-Path $dir '.slot-reset') $dryRun
    $blocked = Get-HoldBlockReason $dir
    if ($blocked) { throw $blocked }
    if (Test-SlotHold $dir) { throw 'the slot is still held' }
    Assert-NoSlotProcess $dir
    foreach ($orphan in $deletingDirs) {
      try {
        Assert-NoLinks $orphan.FullName
        if (-not (Test-PlainDir $orphan)) { throw 'not a plain interrupted delete folder' }
        Assert-NoReparseDescendants $orphan.FullName
        Confirm-VerifiedDeleteReceipt $name $orphan.Name
        $blocked = Get-HoldBlockReason $dir
        if ($blocked) { throw $blocked }
        if ($dryRun) { Write-Output "would remove interrupted saved-leftovers delete: $($orphan.FullName)"; continue }
        if (Test-Paused) { throw 'PC pause is active' }
        $freed = Remove-LinkSafeTree $orphan.FullName
        Write-Output "removed interrupted saved-leftovers delete: $($orphan.FullName)"
        if ($freed -gt 0) { Write-Output "relay trim freed bytes: $freed" }
      } catch {
        Write-Output "kept interrupted saved-leftovers delete: $($orphan.FullName) ($($_.Exception.Message))"
      }
    }
    foreach ($archive in $overflowDirs) {
      if ($archive.LastWriteTimeUtc -gt [DateTime]::UtcNow.AddHours(-24)) { continue }
      $jobLock = $null; $relayLock = $null
      try {
        Assert-NoLinks $archive.FullName
        if (-not (Test-PlainDir $archive)) { throw 'not a plain overflow folder' }
        $use = ConvertFrom-Json -InputObject (Read-SlotNote (Join-Path $archive.FullName 'source.json'))
        if ($use.name -cnotmatch '\A[A-Za-z0-9_-]{1,40}\z' -or -not $use.attempt) { throw 'no source attempt receipt' }
        $attempt = [IO.Path]::GetFullPath($use.attempt)
        $job = Split-Path -Parent $attempt
        if ((Split-Path -Leaf $attempt) -cmatch '\Aout_slot_[A-Za-z0-9_-]+\z' -and
            (Split-Path -Leaf $job) -cmatch '\Aship_[A-Za-z0-9_-]+\z') { $job = Split-Path -Parent $job }
        if ((Split-Path -Parent $job) -ine $vt -or (Split-Path -Leaf $job) -cnotmatch '\A[A-Za-z0-9_-]+\z' -or
            (Split-Path -Leaf $attempt) -cnotmatch '\Aout_[A-Za-z0-9_-]+\z') { throw 'invalid source attempt path' }
        Assert-NoLinks $attempt
        $keep = Get-JobKeepReason $attempt $job
        if ($keep) { throw $keep }
        if ([IO.Directory]::Exists($job)) {
          $jobLock = Open-SlotReviewLock (Join-Path $job '.voidsworn-run-active') $dryRun
          Assert-NoSlotProcess $job
        }
        $place = if ([IO.Directory]::Exists($attempt)) {
          Get-RelayPlace $attempt (Split-Path -Leaf $job) (Split-Path -Leaf $attempt)
        } else { $use.relay }
        if (-not $place -or $place.Ref -cnotmatch ('\A' + $relayPattern + '\z') -or
            $place.Path -cnotmatch '\A[A-Za-z0-9._-]+(?:/[A-Za-z0-9._-]+)*\z' -or $place.Path.Contains('..')) {
          throw 'no source job relay place'
        }
        $relay = Get-RelayRepo $place.Ref
        $relayLock = Open-SlotReviewLock $relay.Lock $dryRun
        $want = Get-ResultWant $archive.FullName @($archive.FullName) @()
        $null = $want.Want.Remove('source.json')
        if ($want.Want.Count -lt 2 -or -not $want.Want.ContainsKey('leftovers.txt')) { throw 'incomplete overflow save' }
        $proof = Test-ReceiptTree $place $archive.FullName @($archive.FullName) @() $want
        if (-not $proof) { throw 'source job relay tip is not confirmed on origin' }
        # A job's pictures alone cannot prove its overflow, and skipped large files are not proof for deletion.
        $prefix = "$($place.Path)/out_$($use.name)/slot_leftovers/"
        foreach ($key in $want.Want.Keys) {
          if ($proof.Have[$prefix + $key] -cne $want.Want[$key]) { throw "saved file not proven on the source relay: $key" }
        }
        $blocked = Get-HoldBlockReason $dir
        if ($blocked) { throw $blocked }
        if ($dryRun) { Write-Output "would remove relayed saved-leftovers: $($archive.FullName)"; continue }
        $again = Get-ResultWant $archive.FullName @($archive.FullName) @()
        if ($again.Want.Count -ne $want.Want.Count + 1) { throw 'overflow save changed during proof' }
        foreach ($key in $want.Want.Keys) {
          if ($again.Want[$key] -cne $want.Want[$key]) { throw "saved copy changed during proof: $key" }
        }
        if (Test-Paused) { throw 'PC pause is active' }
        $freed = Remove-LinkSafeTree $archive.FullName
        Write-Output "removed relayed saved-leftovers: $($archive.FullName)"
        Write-Output "relay trim freed bytes: $freed"
      } catch {
        Write-Output "kept saved-leftovers: $($archive.FullName) ($($_.Exception.Message))"
      } finally {
        if ($relayLock) { $relayLock.Dispose() }
        if ($jobLock) { $jobLock.Dispose() }
      }
    }
  } finally {
    if ($reset) { $reset.Dispose() }
    if ($lease) { $lease.Dispose() }
  }
}
function Invoke-SlotGh([string]$Method, [string]$Endpoint, [switch]$Paginate) {
  $isTest = $test -or [bool]$env:PC_RUNNER_TEST
  $exe = 'gh'
  if ($isTest) {
    if (-not $env:PC_TEST_GH) { throw 'GitHub lookup unavailable (PC_TEST_GH not set in test mode)' }
    $exe = $env:PC_TEST_GH
  }
  $command = Get-Command $exe -ErrorAction SilentlyContinue
  if (-not $command -and -not $isTest) {
    foreach ($install in @(
      @{ root = $env:ProgramFiles; relative = 'GitHub CLI/gh.exe' },
      @{ root = $env:LOCALAPPDATA; relative = 'Programs/GitHub CLI/gh.exe' }
    )) {
      if (-not $install.root) { continue }
      $candidate = Join-Path $install.root $install.relative
      if (Test-Path -LiteralPath $candidate -PathType Leaf) {
        $exe = $candidate
        $command = Get-Command $exe -ErrorAction SilentlyContinue
        if ($command) { break }
      }
    }
  }
  if (-not $command) { throw 'GitHub CLI gh is missing' }
  if ($command.CommandType -eq 'Application') { $exe = $command.Source }
  $route = "repos/rcbailey12/voidsworn/$Endpoint"
  $words = @('api', '--method', $Method, $route)
  if ($Paginate) { $words += @('--paginate', '--slurp') }
  $ea = $ErrorActionPreference
  try {
    $ErrorActionPreference = 'Continue'
    $lines = @(& $exe @words 2>&1)
    $code = $LASTEXITCODE
  } finally { $ErrorActionPreference = $ea }
  if ($code -ne 0) {
    $first = @($lines | ForEach-Object { "$_" } | Where-Object { $_.Trim() }) | Select-Object -First 1
    if ($first -and $first.Length -gt 120) { $first = $first.Substring(0, 117) + '...' }
    throw "GitHub API $Method $Endpoint failed (exit $code): $first"
  }
  $raw = ($lines | ForEach-Object { "$_" }) -join "`n"
  try { return (ConvertFrom-Json -InputObject $raw) }
  catch { throw "invalid JSON from GitHub API $Method $Endpoint" }
}
function Get-SlotGhPages([string]$Endpoint) {
  $rawPages = Invoke-SlotGh 'GET' $Endpoint -Paginate
  $stack = [Collections.Generic.Stack[object]]::new()
  $stack.Push($rawPages)
  $flat = [Collections.Generic.List[object]]::new()
  while ($stack.Count) {
    $cur = $stack.Pop()
    if ($null -eq $cur) { continue }
    if ($cur -is [Array]) {
      for ($i = $cur.Length - 1; $i -ge 0; $i--) { $stack.Push($cur[$i]) }
    } else {
      $flat.Add($cur)
    }
  }
  foreach ($item in $flat) { $item }
}
function Get-StrictIssueFromAttemptPath([string]$AttemptPath) {
  if ([string]::IsNullOrWhiteSpace($AttemptPath) -or $AttemptPath -match '[\x00-\x1f]' -or $AttemptPath.Contains('..')) { return $null }
  if (-not [IO.Path]::IsPathRooted($AttemptPath)) { return $null }
  $parts = @($AttemptPath.Replace('\', '/').TrimEnd('/') -split '/' | Where-Object { $_ })
  if ($parts.Count -lt 2) { return $null }
  $leaf = $parts[$parts.Count - 1]
  $parent = $parts[$parts.Count - 2]
  if ($leaf -cmatch '\Aissue-([1-9][0-9]*)(?:-[a-z0-9]+)?\z') {
    $cand = [int]$Matches[1]
    if ($parent -cmatch '\A(?:board(?:_[b-l])?|work217)\z') { return $cand }
  }
  $jobSeg = $null
  $jobParent = $null
  if ($leaf -cmatch '\Aout_[A-Za-z0-9_.-]+\z') {
    if ($parent -cmatch '\Aship_[A-Za-z0-9_-]+\z' -and $parts.Count -ge 3) {
      $jobSeg = $parts[$parts.Count - 3]
      if ($parts.Count -ge 4) { $jobParent = $parts[$parts.Count - 4] }
    } else {
      $jobSeg = $parent
      if ($parts.Count -ge 3) { $jobParent = $parts[$parts.Count - 3] }
    }
  } elseif ($leaf -cmatch '\A[0-9]{8}_[0-9]{6}\z' -and $parts.Count -ge 3) {
    $jobSeg = $parent
    $jobParent = $parts[$parts.Count - 3]
  }
  if (-not $jobSeg) { return $null }
  if ($jobSeg -imatch '\A(?:job|opus)([1-9][0-9]*)(?:[a-z_-][a-z0-9_-]*)?\z') { return [int]$Matches[1] }
  if ($jobSeg -cmatch '\Aissue-([1-9][0-9]*)(?:-[a-z0-9]+)?\z') {
    $cand = [int]$Matches[1]
    if ($jobParent -cmatch '\A(?:board(?:_[b-l])?|work217)\z') { return $cand }
  }
  return $null
}
function Test-QuarantineHasJobMetadata($archive) {
  foreach ($metaFile in @('sha256.json', 'owner.txt', 'last_use.txt', 'write_ledger.json', 'hold.txt')) {
    if ([IO.File]::Exists((Join-Path $archive $metaFile))) { return $true }
  }
  if (@([IO.DirectoryInfo]::new($archive).EnumerateFiles('hold.txt.*.clearing')).Count) { return $true }
  $relPath = Join-Path $archive 'released_hold.txt'
  if ([IO.File]::Exists($relPath)) {
    Assert-NoLinks $relPath
    foreach ($line in [IO.File]::ReadAllLines($relPath)) {
      if ($line -imatch '\Alast use:') { return $true }
    }
  }
  return $false
}
function Get-QuarantineVerifiedIssue($archive, $repo) {
  # Issue 4092 (Root Cause B): extract the owning issue strictly from the leftovers' own metadata
  # (last_use.txt, released_hold.txt last use line, and write_ledger.json publication.ref).
  # Never use owner.txt to authorize deletion (it names the next job that hit the slot reset).
  # Require sha256.json integrity verification and verifiable leftovers issue attribution whenever
  # any job metadata (including owner.txt or sha256.json) exists in the quarantine.
  if (-not $archive -or -not [IO.Directory]::Exists($archive)) { return $null }
  if (-not (Test-QuarantineHasJobMetadata $archive)) { return $null }
  $shaPath = Join-Path $archive 'sha256.json'
  if (-not [IO.File]::Exists($shaPath)) {
    throw 'quarantine sha256.json is missing for quarantine metadata'
  }
  Assert-NoLinks $shaPath
  try { $shaDoc = ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($shaPath)) }
  catch { throw 'quarantine sha256.json is unreadable' }
  if ($null -eq $shaDoc -or $shaDoc -isnot [pscustomobject]) { throw 'quarantine sha256.json is not a JSON object' }
  $shaProps = @($shaDoc.PSObject.Properties)
  if (-not $shaProps.Count) { throw 'quarantine sha256.json is empty' }
  $verifiedMap = [Collections.Generic.Dictionary[string,string]]::new([StringComparer]::OrdinalIgnoreCase)
  foreach ($prop in $shaProps) {
    if ([string]::IsNullOrWhiteSpace($prop.Name) -or $prop.Name -match '[\\/]' -or $prop.Name -in @('.', '..')) {
      throw "invalid sha256.json entry: $($prop.Name)"
    }
    $entryPath = Join-Path $archive $prop.Name
    Assert-NoLinks $entryPath
    $entryItem = Get-Item -LiteralPath $entryPath -Force -ErrorAction SilentlyContinue
    if ($null -eq $prop.Value) {
      # Move-SlotHoldEvidence records $null only for optional metadata files absent at quarantine time.
      if ($prop.Name -cin @('owner.txt', 'last_use.txt', 'write_ledger.json') -and $null -eq $entryItem) { continue }
      throw "invalid null sha256.json digest for $($prop.Name)"
    }
    if (-not ($prop.Value -is [string])) { throw "invalid sha256.json hash for $($prop.Name)" }
    $expected = $prop.Value.ToLowerInvariant()
    if ($expected -cnotmatch '\A[0-9a-f]{64}\z') { throw "invalid sha256.json hash for $($prop.Name)" }
    if ($entryItem -isnot [IO.FileInfo] -or ($entryItem.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
      throw "quarantine metadata missing for sha256.json entry: $($prop.Name)"
    }
    if ((Hash $entryItem.FullName) -cne $expected) { throw "quarantine metadata hash mismatch: $($prop.Name)" }
    $verifiedMap[$prop.Name] = $expected
  }
  if (-not $verifiedMap.Count) { throw 'quarantine sha256.json has no verified digests' }
  foreach ($reqName in @('hold.txt', 'last_use.txt', 'owner.txt', 'write_ledger.json')) {
    if ([IO.File]::Exists((Join-Path $archive $reqName)) -and -not $verifiedMap.ContainsKey($reqName)) {
      throw "quarantine sha256.json is missing entry for $reqName"
    }
  }
  foreach ($clearing in @([IO.DirectoryInfo]::new($archive).EnumerateFiles('hold.txt.*.clearing'))) {
    if (-not $verifiedMap.ContainsKey($clearing.Name)) {
      throw "quarantine sha256.json is missing entry for $($clearing.Name)"
    }
  }
  $relHoldCheck = Join-Path $archive 'released_hold.txt'
  if ([IO.File]::Exists($relHoldCheck)) {
    Assert-NoLinks $relHoldCheck
    if (-not $verifiedMap.ContainsKey('released_hold.txt')) {
      $holdHashes = @($verifiedMap.Keys | Where-Object { $_ -ceq 'hold.txt' -or $_ -cmatch '\Ahold\.txt\.[^\\/]+\.clearing\z' } | ForEach-Object { $verifiedMap[$_] })
      if (-not $holdHashes.Count) { throw 'quarantine sha256.json is missing hold digest for released_hold.txt' }
      if ($holdHashes -cnotcontains (Hash $relHoldCheck)) { throw 'quarantine metadata hash mismatch: released_hold.txt' }
    }
  }
  $issues = [Collections.Generic.HashSet[int]]::new()
  $pubBranch = ''
  $lastUsePath = Join-Path $archive 'last_use.txt'
  if ([IO.File]::Exists($lastUsePath)) {
    Assert-NoLinks $lastUsePath
    $sawAttempt = $false
    foreach ($line in [IO.File]::ReadAllLines($lastUsePath)) {
      if ($line -cmatch '\Aattempt ([^\r\n]+)\z') {
        $sawAttempt = $true
        $attemptVal = $Matches[1].Trim()
        $n = Get-StrictIssueFromAttemptPath $attemptVal
        if ($null -eq $n) { throw "unparseable quarantine job metadata in last_use.txt: $attemptVal" }
        $null = $issues.Add($n)
      }
    }
    if (-not $sawAttempt) { throw 'unparseable quarantine last_use.txt (missing attempt path)' }
  }
  $releasedPath = Join-Path $archive 'released_hold.txt'
  if ([IO.File]::Exists($releasedPath)) {
    Assert-NoLinks $releasedPath
    foreach ($line in [IO.File]::ReadAllLines($releasedPath)) {
      if ($line -imatch '\Alast use:') {
        if ($line -cmatch '\Alast use: (.+) [A-Za-z0-9_-]{1,40}\z') {
          $attemptVal = $Matches[1].Trim()
          $n = Get-StrictIssueFromAttemptPath $attemptVal
          if ($null -eq $n) { throw "unparseable quarantine job metadata in released_hold.txt: $attemptVal" }
          $null = $issues.Add($n)
        } else {
          throw "unparseable quarantine last use line in released_hold.txt: $line"
        }
      }
    }
  }
  $ledgerPath = Join-Path $archive 'write_ledger.json'
  if ([IO.File]::Exists($ledgerPath)) {
    Assert-NoLinks $ledgerPath
    try { $ledger = ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($ledgerPath)) }
    catch { throw 'quarantine write_ledger.json is unreadable' }
    $pub = Get-SlotOptionalField $ledger 'publication'
    $pubRef = Get-SlotOptionalField $pub 'ref'
    if ($null -ne $pubRef) {
      if ($pubRef -is [string] -and $pubRef -cmatch '\Arefs/heads/((?:codex|neon|opus|work|muse)/issue-([1-9][0-9]*)(?:-[A-Za-z0-9._-]+)?)\z') {
        $pubBranch = $Matches[1]
        $null = $issues.Add([int]$Matches[2])
      } else {
        throw "unparseable quarantine publication.ref in write_ledger.json: $pubRef"
      }
    }
  }
  if ($issues.Count -eq 0) {
    throw 'quarantine metadata is present without verifiable leftovers issue attribution'
  }
  if ($issues.Count -gt 1) {
    $ordered = @($issues | Sort-Object | ForEach-Object { "#$_" })
    throw "quarantine metadata names conflicting issues ($($ordered -join ', '))"
  }
  $single = @($issues)[0]
  return @{ Issue = $single; PublicationBranch = $pubBranch }
}
function Assert-QuarantineIssueClosed([int]$Issue) {
  $record = Invoke-SlotGh 'GET' "issues/$Issue"
  if ($null -eq $record -or $record.number -ne $Issue -or $record.pull_request -or $record.state -cnotin @('open', 'closed')) {
    throw "GitHub could not confirm the state of issue #$Issue"
  }
  $labels = @($record.labels | Where-Object { $_ -and $_.name -ceq 'running' })
  if ($labels.Count) { throw "issue #$Issue is running" }
  if ($record.state -cne 'closed') { throw "issue #$Issue is open" }
}
function Confirm-QuarantineClosedIssueSquashMerge($issueInfo, [string[]]$unconfirmedShas) {
  $issue = [int]$issueInfo.Issue
  $mergedPr = $null
  $mergedAt = ''
  $events = @(Get-SlotGhPages "issues/$issue/timeline?per_page=100")
  foreach ($ev in $events) {
    if ($null -eq $ev -or $ev.event -cne 'cross-referenced') { continue }
    $src = Get-SlotOptionalField $ev 'source'
    $srcIssue = Get-SlotOptionalField $src 'issue'
    $prObj = Get-SlotOptionalField $srcIssue 'pull_request'
    $prRepo = Get-SlotOptionalField $srcIssue 'repository'
    $repoName = Get-SlotOptionalField $prRepo 'full_name'
    $prNum = Get-SlotOptionalField $srcIssue 'number'
    $mAt = Get-SlotOptionalField $prObj 'merged_at'
    if ($null -ne $prObj -and -not [string]::IsNullOrWhiteSpace([string]$mAt) -and
        $repoName -ceq 'rcbailey12/voidsworn' -and "$prNum" -cmatch '\A[1-9][0-9]*\z') {
      $mergedPr = [int]$prNum
      $mergedAt = [string]$mAt
      break
    }
  }
  if ($null -eq $mergedPr -and $issueInfo.PublicationBranch) {
    $headQuery = [uri]::EscapeDataString("rcbailey12:$($issueInfo.PublicationBranch)")
    $pulls = @(Get-SlotGhPages "pulls?state=closed&head=$headQuery&per_page=100")
    foreach ($pr in $pulls) {
      if ($null -eq $pr) { continue }
      $mAt = Get-SlotOptionalField $pr 'merged_at'
      $prHead = Get-SlotOptionalField $pr 'head'
      $prBase = Get-SlotOptionalField $pr 'base'
      $baseRepo = Get-SlotOptionalField $prBase 'repo'
      $baseRepoName = Get-SlotOptionalField $baseRepo 'full_name'
      if (-not [string]::IsNullOrWhiteSpace([string]$mAt) -and
          (Get-SlotOptionalField $prHead 'ref') -ceq $issueInfo.PublicationBranch -and
          $baseRepoName -ceq 'rcbailey12/voidsworn' -and "$($pr.number)" -cmatch '\A[1-9][0-9]*\z') {
        $mergedPr = [int]$pr.number
        $mergedAt = [string]$mAt
        break
      }
    }
  }
  if ($null -eq $mergedPr) {
    throw "issue #$issue is closed but no merged PR referencing #$issue was confirmed on GitHub"
  }
  return [ordered]@{
    issue = $issue
    merged_pr = $mergedPr
    merged_at = $mergedAt
    unconfirmed_commits = @($unconfirmedShas)
  }
}
function Save-QuarantineUnconfirmedBundle($repo, $outDir, [string[]]$unconfirmedShas, [string[]]$mirrorPublishedTips, [long]$budgetBytes) {
  $uniqueShas = @($unconfirmedShas | Sort-Object -Unique)
  if (-not $uniqueShas.Count) { throw 'no unconfirmed commits provided for bundle save' }
  if ($budgetBytes -le 0) { Stop-LeftoverCap 'unconfirmed_commits.bundle would exceed the save limit' }
  foreach ($sha in $uniqueShas) {
    if ($sha -cnotmatch '\A[0-9a-f]{40}\z') { throw "invalid unconfirmed commit SHA: $sha" }
    $objType = ((Run-Git -C $repo cat-file -t $sha) | Select-Object -Last 1).Trim()
    if ($objType -cne 'commit') { throw "unconfirmed object $sha is not a commit ($objType)" }
  }
  $repoObjects = Join-Path $repo '.git/objects'
  $mirrorObjects = Join-Path $mirror 'objects'
  Assert-NoLinks $repoObjects
  Assert-NoLinks $mirrorObjects
  $repoObjItem = Get-Item -LiteralPath $repoObjects -Force
  $mirrorObjItem = Get-Item -LiteralPath $mirrorObjects -Force
  if ($repoObjItem -isnot [IO.DirectoryInfo] -or ($repoObjItem.Attributes -band [IO.FileAttributes]::ReparsePoint) -or
      $mirrorObjItem -isnot [IO.DirectoryInfo] -or ($mirrorObjItem.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
    throw 'quarantine or mirror objects directory is not a plain folder'
  }
  $scratchRoot = Join-Path ([IO.Path]::GetTempPath()) ('vs-qbundle-' + [guid]::NewGuid().ToString('N'))
  $utf8NoBom = New-Object Text.UTF8Encoding($false)
  try {
    $null = [IO.Directory]::CreateDirectory($scratchRoot)
    $objectFormat = ((Run-Git -C $repo rev-parse --show-object-format) | Select-Object -Last 1).Trim()
    if ($objectFormat -cnotmatch '\Asha(?:1|256)\z') { throw "unexpected git object format: $objectFormat" }
    $scratchGit = Join-Path $scratchRoot 'scratch.git'
    Run-Git init --quiet --bare "--object-format=$objectFormat" $scratchGit | Out-Null
    $altText = $repoObjItem.FullName.Replace('\', '/') + "`n" + $mirrorObjItem.FullName.Replace('\', '/') + "`n"
    [IO.File]::WriteAllText((Join-Path $scratchGit 'objects/info/alternates'), $altText, $utf8NoBom)
    $qRefDir = Join-Path $scratchGit 'refs/quarantine'
    $null = [IO.Directory]::CreateDirectory($qRefDir)
    $expectedHeads = [Collections.Generic.List[string]]::new()
    foreach ($sha in $uniqueShas) {
      [IO.File]::WriteAllText((Join-Path $qRefDir $sha), "$sha`n", $utf8NoBom)
      $expectedHeads.Add("$sha refs/quarantine/$sha")
    }
    $pubTips = @($mirrorPublishedTips | Where-Object { $_ -cmatch '\A[0-9a-f]{40}\z' } | Sort-Object -Unique)
    $revArgs = @('-C', $scratchGit, 'rev-list', '--parents', '--glob=refs/quarantine/*')
    if ($pubTips.Count) {
      $pubRefDir = Join-Path $scratchGit 'refs/quarantine-pub'
      $null = [IO.Directory]::CreateDirectory($pubRefDir)
      foreach ($pt in $pubTips) {
        [IO.File]::WriteAllText((Join-Path $pubRefDir $pt), "$pt`n", $utf8NoBom)
      }
      $revArgs += @('--not', '--glob=refs/quarantine-pub/*')
    }
    $revLines = @(Run-Git @revArgs | Where-Object { $_ })
    $localSet = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    foreach ($line in $revLines) {
      $cols = $line -split ' '
      if ($cols.Count -ge 1 -and $cols[0] -cmatch '\A[0-9a-f]{40}\z') { $null = $localSet.Add($cols[0]) }
    }
    if (-not $localSet.Count) { throw 'no unconfirmed commits found to bundle' }
    $parents = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    foreach ($line in $revLines) {
      $cols = $line -split ' '
      for ($i = 1; $i -lt $cols.Count; $i++) {
        if ($cols[$i] -cmatch '\A[0-9a-f]{40}\z' -and -not $localSet.Contains($cols[$i])) {
          $null = $parents.Add($cols[$i])
        }
      }
    }
    $bundleArgs = @('-C', $scratchGit, 'bundle', 'create', '-', '--glob=refs/quarantine/*')
    if ($parents.Count) {
      $baseRefDir = Join-Path $scratchGit 'refs/quarantine-base'
      $null = [IO.Directory]::CreateDirectory($baseRefDir)
      foreach ($p in $parents) {
        [IO.File]::WriteAllText((Join-Path $baseRefDir $p), "$p`n", $utf8NoBom)
      }
      $bundleArgs += @('--not', '--glob=refs/quarantine-base/*')
    }
    $bundlePath = Join-Path $outDir 'unconfirmed_commits.bundle'
    Write-BoundedSlotPatch $bundlePath $bundleArgs $budgetBytes $null 0 'git bundle create'
    Run-Git --git-dir $mirror bundle verify $bundlePath | Out-Null
    $foundHeads = @(Run-Git -C $scratchGit bundle list-heads $bundlePath | Where-Object { $_ } | Sort-Object)
    $wantHeads = @($expectedHeads | Sort-Object)
    if (($foundHeads -join "`n") -cne ($wantHeads -join "`n")) {
      throw 'unconfirmed commit bundle refs differ from unconfirmed commits'
    }
    # Unpack without original_repo objects (mirror alternates only) and run fsck to prove full recovery.
    $verifyGit = Join-Path $scratchRoot 'verify.git'
    Run-Git init --quiet --bare "--object-format=$objectFormat" $verifyGit | Out-Null
    [IO.File]::WriteAllText((Join-Path $verifyGit 'objects/info/alternates'), ($mirrorObjItem.FullName.Replace('\', '/') + "`n"), $utf8NoBom)
    Run-Git -C $verifyGit bundle unbundle $bundlePath | Out-Null
    foreach ($sha in $uniqueShas) {
      Run-Git -C $verifyGit update-ref "refs/quarantine/$sha" $sha | Out-Null
    }
    Run-Git -C $verifyGit fsck --connectivity-only --no-reflogs | Out-Null
    foreach ($sha in $uniqueShas) {
      $vtType = ((Run-Git -C $verifyGit cat-file -t $sha) | Select-Object -Last 1).Trim()
      if ($vtType -cne 'commit') { throw "unbundled commit $sha failed verification ($vtType)" }
    }
    $bundleFileItem = Get-Item -LiteralPath $bundlePath -Force
    $bundleSha = Hash $bundlePath
    if ($bundleSha -cnotmatch '\A[0-9a-f]{64}\z') { throw 'could not hash unconfirmed commit bundle' }
    return @{
      Path = $bundlePath
      FileName = 'unconfirmed_commits.bundle'
      Bytes = [long]$bundleFileItem.Length
      Sha256 = $bundleSha
      Commits = $uniqueShas
    }
  } finally {
    if ([IO.Directory]::Exists($scratchRoot)) {
      try { $null = Remove-LinkSafeTree $scratchRoot } catch { }
    }
  }
}
function Test-QuarantineLiveBuildGodotMatch($file, [string]$rel) {
  # Issue 4092 (Root Cause A): exclude plain files under godot/ (excluding stage7 rollback trees)
  # only when live build\godot holds a plain non-linked file at the same path with identical length
  # and SHA-256. Never swallow IO, lock, or link errors: fail closed so the quarantine stays kept.
  if (-not $rel.StartsWith('godot/', [StringComparison]::Ordinal) -or (Test-Stage7RollbackPath $rel)) { return $false }
  if ($file -isnot [IO.FileInfo] -or ($file.Attributes -band [IO.FileAttributes]::ReparsePoint)) { return $false }
  $livePath = Assert-PayloadPath (Join-Path $vt 'build') $rel
  Assert-NoLinks $livePath
  $liveItem = Get-Item -LiteralPath $livePath -Force -ErrorAction SilentlyContinue
  if ($null -eq $liveItem) { return $false }
  if ($liveItem -isnot [IO.FileInfo] -or ($liveItem.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
    throw "live build file is not a plain file: $livePath"
  }
  if ($liveItem.Length -ne $file.Length) { return $false }
  $fileHash = Hash $file.FullName
  $liveHash = Hash $liveItem.FullName
  if ([string]::IsNullOrWhiteSpace($liveHash) -or $liveHash -cnotmatch '\A[0-9a-f]{64}\z') {
    throw "could not verify SHA-256 of live build file: $livePath"
  }
  return ($liveHash -ceq $fileHash)
}
function Assert-NoReparseDescendants([string]$rootPath) {
  $stack = [Collections.Generic.Stack[IO.DirectoryInfo]]::new()
  $top = Get-Item -LiteralPath $rootPath -Force
  if ($top -isnot [IO.DirectoryInfo] -or ($top.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
    throw "linked quarantine root: $rootPath"
  }
  $stack.Push($top)
  while ($stack.Count) {
    foreach ($entry in $stack.Pop().EnumerateFileSystemInfos()) {
      if ($entry.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw "linked quarantine entry: $($entry.FullName)" }
      if ($entry -is [IO.DirectoryInfo]) { $stack.Push($entry) }
    }
  }
}
function Get-QuarantineWork($repo) {
  $proven = @{}
  $sidecars = [Collections.Generic.List[string]]::new()
  $out = [Collections.Generic.List[string]]::new()
  foreach ($row in (Get-SlotStatusRows $repo)) {
    $rel = $row.path
    if ($row.code -in @('??','!!')) {
      if ($rel -cmatch '(?:\A|/)\.godot/(.+)\z' -and (Test-GeneratedImportFile $Matches[1])) { continue }
      if ($rel.EndsWith('/')) { $out.Add("new: $rel"); continue }
      # Never exclude non-ignored (??) .import/.uid files (such as custom LUT imports un-ignored by godot/.gitignore).
      if ($row.code -ceq '??' -and $rel -cmatch '\.(?:import|uid)\z') {
        $out.Add("new: $rel")
        continue
      }
      if ($row.code -ceq '!!' -and $rel.StartsWith('godot/', [StringComparison]::Ordinal) -and
          -not (Test-Stage7RollbackPath $rel) -and $rel -cmatch '\.(?:import|uid)\z') {
        $sidecars.Add($rel)
        continue
      }
      if ($rel.StartsWith('godot/', [StringComparison]::Ordinal) -and -not (Test-Stage7RollbackPath $rel)) {
        $path = Assert-SlotWritePath $repo $rel
        $file = Get-Item -LiteralPath $path -Force -ErrorAction SilentlyContinue
        if ($file -is [IO.FileInfo] -and -not ($file.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
          if (Test-QuarantineLiveBuildGodotMatch $file $rel) { $proven[$rel] = $true; continue }
          if ($rel -cmatch '\Agodot/(?:gen|assets/ships)/' -and (Test-SlotRecoveryCopy $file $rel '' $null)) {
            $proven[$rel] = $true; continue
          }
        }
      }
      $out.Add("new: $rel")
    } else {
      if ($row.code[0] -ne ' ') { $out.Add("staged: $rel") }
      if ($row.code[1] -ne ' ') {
        $matchedBuild = $false
        if ($row.code[0] -eq ' ' -and $row.code[1] -eq 'M' -and
            $rel -cmatch '\Agodot/(?:gen|assets/ships)/' -and -not (Test-Stage7RollbackPath $rel)) {
          $path = Assert-SlotWritePath $repo $rel
          $file = Get-Item -LiteralPath $path -Force -ErrorAction SilentlyContinue
          if ($file -is [IO.FileInfo] -and -not ($file.Attributes -band [IO.FileAttributes]::ReparsePoint) -and
              (Test-QuarantineLiveBuildGodotMatch $file $rel)) {
            $matchedBuild = $true
          }
        }
        if (-not $matchedBuild) { $out.Add("changed: $rel") }
      }
    }
  }
  if ($sidecars.Count) {
    $trackedPaths = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    foreach ($tp in @(Run-Git --no-optional-locks -C $repo -c core.quotepath=false ls-files)) {
      if ($tp) { $null = $trackedPaths.Add($tp) }
    }
    foreach ($rel in $sidecars) {
      $own = $rel -replace '\.(?:import|uid)\z', ''
      if ($trackedPaths.Contains($own) -or $proven.ContainsKey($own)) { continue }
      $path = Assert-SlotWritePath $repo $rel
      $file = Get-Item -LiteralPath $path -Force -ErrorAction SilentlyContinue
      if ($file -is [IO.FileInfo] -and -not ($file.Attributes -band [IO.FileAttributes]::ReparsePoint) -and
          (Test-QuarantineLiveBuildGodotMatch $file $rel)) { continue }
      $out.Add("new: $rel")
    }
  }
  foreach ($line in $out) { $line }
}
function Assert-QuarantineWorkWithinCap($repo, [string[]]$work, $pub, [long]$evidenceBytes = 0) {
  $cap = Get-LeftoverCap
  $bytes = [long]$evidenceBytes
  if ($bytes -gt $cap) {
    Stop-LeftoverCap ("quarantine evidence files total {0} bytes, more than the {1} bytes the save may take" -f $bytes, $cap)
  }
  $staged = @(); $changed = @()
  foreach ($w in $work) {
    if ($w.StartsWith('new: ')) {
      $rel = $w.Substring(5)
      if ($rel.EndsWith('/') -or $rel.Contains('..')) { throw "a folder of its own (a nested repo?) or odd path: $rel" }
      $path = Assert-SlotWritePath $repo $rel
      $f = Get-Item -LiteralPath $path -Force -ErrorAction SilentlyContinue
      if ($f -isnot [IO.FileInfo] -or ($f.Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw "not a plain file: $rel" }
      $bytes += $f.Length
    } elseif ($w.StartsWith('staged: ')) {
      $staged += $w.Substring(8)
    } elseif ($w.StartsWith('changed: ')) {
      $changed += $w.Substring(9)
    } else {
      throw $w
    }
  }
  if ($bytes -gt $cap) {
    Stop-LeftoverCap ("new files total {0} bytes, more than the {1} bytes the save may take" -f $bytes, $cap)
  }
  $needBundle = ($null -ne $pub -and $pub.Proof -ceq 'closed_issue_squash_merge')
  if (-not $staged.Count -and -not $changed.Count -and -not $needBundle) { return }
  $dryScratch = Join-Path ([IO.Path]::GetTempPath()) ('vs-qcap-' + [guid]::NewGuid().ToString('N'))
  try {
    $null = [IO.Directory]::CreateDirectory($dryScratch)
    $diff = @('-C', $repo, '-c', 'core.quotepath=false', 'diff', '--binary', '--no-ext-diff', '--no-textconv', '--no-color')
    $trackedPaths = @(($staged + $changed) | Select-Object -Unique | ForEach-Object { ':(top,literal)' + $_ })
    if ($staged.Count) {
      $unmerged = @(Run-Git -C $repo ls-files --unmerged | Where-Object { $_ })
      if ($unmerged.Count) { throw 'staged: unresolved index entries cannot be saved as a patch' }
      $idxPatch = Join-Path $dryScratch 'index.patch'
      $indexPaths = @($staged | ForEach-Object { ':(top,literal)' + $_ })
      Write-BoundedSlotPatch $idxPatch ($diff + @('--cached', 'HEAD', '--') + $indexPaths) ($cap - $bytes) $null 0
      $indexBytes = (Get-Item -LiteralPath $idxPatch -ErrorAction Stop).Length
      if (-not $indexBytes) { throw 'no staged changes were written to index.patch' }
      $bytes += $indexBytes
    }
    if ($changed.Count -or $staged.Count) {
      $chgPatch = Join-Path $dryScratch 'changes.patch'
      $worktreeDiff = $diff
      if (-not $staged.Count) { $worktreeDiff += 'HEAD' }
      $worktreeDiff += @('--') + $trackedPaths
      Write-BoundedSlotPatch $chgPatch $worktreeDiff ($cap - $bytes) $null 0
      if (-not (Test-Path -LiteralPath $chgPatch -PathType Leaf)) { throw 'no changes.patch was written' }
      $bytes += (Get-Item -LiteralPath $chgPatch).Length
    }
    if ($needBundle) {
      $null = Save-QuarantineUnconfirmedBundle $repo $dryScratch $pub.SquashProof.unconfirmed_commits $pub.MirrorStableTips ($cap - $bytes)
    }
  } finally {
    if ([IO.Directory]::Exists($dryScratch)) {
      try { $null = Remove-LinkSafeTree $dryScratch } catch { }
    }
  }
}
function Get-QuarantineRepoRefSnapshot($repo) {
  $head = (Run-Git -C $repo rev-parse HEAD) | Select-Object -Last 1
  $tips = @(Run-Git -C $repo for-each-ref '--format=%(refname) %(objectname)' refs/heads refs/stash refs/tags)
  $history = @(Run-Git -C $repo reflog show --all '--format=%H')
  return (@("HEAD $head") + $tips + @('--reflog--') + $history) -join "`n"
}
function Assert-QuarantinePublished($repo, [switch]$ReadOnly, $archive = $null, $at = $null, $latestUtc = $null) {
  if ((Run-Git -C $repo config --get remote.origin.url) -ine $mirror) { throw 'quarantine is not a slot checkout from the shared mirror' }
  foreach ($state in @('MERGE_HEAD','CHERRY_PICK_HEAD','REVERT_HEAD','rebase-apply','rebase-merge','sequencer','BISECT_START','index.lock','worktrees')) {
    if (Test-Path -LiteralPath (Join-Path $repo ".git/$state")) { throw "checkout has Git state: $state" }
  }
  if (@(Run-Git -C $repo ls-files -v | Where-Object { $_ -cmatch '\A(?:[a-z]|S) ' }).Count) { throw 'the checkout has hidden or sparse tracked files' }
  if (@(Run-Git -C $repo ls-files --stage | Where-Object { $_ -match '^160000 ' }).Count) { throw 'the checkout contains a submodule' }
  $head = (Run-Git -C $repo rev-parse HEAD) | Select-Object -Last 1
  $tips = @(Run-Git -C $repo for-each-ref '--format=%(objectname)' refs/heads refs/stash refs/tags)
  $history = @(Run-Git -C $repo reflog show --all '--format=%H')
  $repoRefs = Get-QuarantineRepoRefSnapshot $repo
  $words = @(PCGitNetworkOptions) + @('ls-remote','--heads','--tags',$source)
  $refs = @(Run-Git @words)
  $published = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
  $stablePublished = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
  foreach ($ref in $refs) {
    if ($ref -cmatch '\A([0-9a-f]{40})\trefs/(?:heads/(?!board/pc-out-)|tags/)\S+\z') { $null = $published.Add($Matches[1]) }
    if ($ref -cmatch '\A([0-9a-f]{40})\trefs/(?:heads/main|tags/\S+)\z') { $null = $stablePublished.Add($Matches[1]) }
  }
  if (-not $published.Count) { throw 'no current GitHub branch tips could be read' }
  # Bundle exclusions use ONLY main and tags (never ephemeral non-main feature branches) so bundles stay
  # self-contained against a main-only clone even if a non-main base branch is later deleted on GitHub.
  $mirrorStableTips = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
  $mRefs = Get-PCGitOutput $gitExe @('--git-dir', $mirror, 'for-each-ref', '--format=%(objectname)', 'refs/heads/main', 'refs/remotes/origin/main', 'refs/tags')
  if ($mRefs.Code -eq 0) {
    foreach ($mt in $mRefs.Stdout) {
      if ($stablePublished.Contains($mt)) { $null = $mirrorStableTips.Add($mt) }
    }
  }
  $unconfirmed = [Collections.Generic.List[string]]::new()
  foreach ($sha in (@($head) + $tips + $history | Select-Object -Unique)) {
    if ($published.Contains($sha)) { continue }
    $found = $false
    $contains = Get-PCGitOutput $gitExe @('--git-dir',$mirror,'for-each-ref','--contains',$sha,'--format=%(objectname)','refs/heads','refs/tags','refs/slot-published')
    if ($contains.Code -eq 0) {
      foreach ($tip in $contains.Stdout) { if ($published.Contains($tip)) { $found = $true; break } }
    }
    if (-not $found) { $found = Confirm-SlotPullHead $sha -ReadOnly:$ReadOnly }
    if (-not $found) { $unconfirmed.Add($sha) }
  }
  # Apply structured metadata validation and open/running/unavailable issue safety checks on BOTH release paths
  # whenever the quarantine carries any job metadata (including owner.txt or sha256.json).
  $issueInfo = if ($archive) { Get-QuarantineVerifiedIssue $archive $repo } else { $null }
  if ($null -ne $issueInfo) {
    Assert-QuarantineIssueClosed $issueInfo.Issue
  }
  if (-not $unconfirmed.Count) {
    return @{
      Head = $head
      Proof = 'github'
      Issue = $(if ($null -ne $issueInfo) { [int]$issueInfo.Issue } else { $null })
      SquashProof = $null
      MirrorStableTips = @()
      RepoRefs = $repoRefs
    }
  }
  # Issue 4092 (Root Cause B): fail-closed closed-issue squash-merge proof fallback strictly for
  # quarantined slot archives strictly older than 48 hours whose verified leftovers metadata names
  # one closed issue with a confirmed merged PR on rcbailey12/voidsworn (and no local stash), with
  # every unconfirmed commit saved and verified in a self-contained git bundle before removal.
  if (-not $archive -or $null -eq $at) {
    throw "checkout commit $($unconfirmed[0]) is not confirmed on GitHub"
  }
  $stashes = @(Run-Git -C $repo for-each-ref '--format=%(objectname)' refs/stash)
  if ($stashes.Count) {
    throw "checkout commit $($unconfirmed[0]) is not confirmed on GitHub (local stash present)"
  }
  if ($null -eq $issueInfo) {
    throw "checkout commit $($unconfirmed[0]) is not confirmed on GitHub"
  }
  $ageRef = if ($null -ne $latestUtc) { $latestUtc } else { (Get-Item -LiteralPath $archive -Force).LastWriteTimeUtc }
  if ($ageRef -ge $at.AddHours(-48)) {
    throw "checkout commit $($unconfirmed[0]) is not confirmed on GitHub (quarantine must be strictly older than 48 hours for closed-issue squash-merge proof)"
  }
  $squashProof = Confirm-QuarantineClosedIssueSquashMerge $issueInfo $unconfirmed.ToArray()
  return @{
    Head = $head
    Proof = 'closed_issue_squash_merge'
    Issue = [int]$issueInfo.Issue
    SquashProof = $squashProof
    MirrorStableTips = @($mirrorStableTips)
    RepoRefs = $repoRefs
  }
}
function Get-QuarantineTrackedStamp($repo, $work) {
  # A reverse apply checks the saved hunks. Also prove that no other bytes in those files changed during the save.
  $paths = @($work | Where-Object { $_ -match '^(?:staged|changed): ' } |
    ForEach-Object { $_.Substring($_.IndexOf(': ') + 2) } | Sort-Object -Unique)
  foreach ($rel in $paths) {
    $file = Assert-SlotWritePath $repo $rel
    $stamp = if ([IO.File]::Exists($file)) { Hash $file } else { 'deleted' }
    $words = @('-C',$repo,'ls-files','--stage','--',":(top,literal)$rel")
    $entry = @(Run-Git @words)
    "$rel $stamp $($entry -join ' ')"
  }
}
function Confirm-QuarantineSave($repo, $dest, $work, $patches) {
  foreach ($patch in $patches) {
    $words = @('-C',$repo,'apply','--check','-R')
    if ((Split-Path -Leaf $patch) -ceq 'index.patch') { $words += '--cached' }
    try { Run-Git @words $patch | Out-Null }
    catch { throw "saved $(Split-Path -Leaf $patch) failed reverse verification: $($_.Exception.Message)" }
  }
  foreach ($row in $work) {
    if (-not $row.StartsWith('new: ')) { continue }
    $rel = $row.Substring(5)
    $original = Assert-SlotWritePath $repo $rel
    $saved = Assert-SlotWritePath (Join-Path $dest 'files') $rel
    if ((Hash $original) -cne (Hash $saved)) { throw "saved file does not match: $rel" }
  }
}
function Clear-QuarantinedSlot($name, $id, $mode, $at) {
  if ($name -cnotin (@(Get-SlotNames gpu) + @(Get-SlotNames cpu)) -or $id -cnotmatch '\A[0-9a-f]{32}\z' -or $mode -cnotin @('dry','live')) { throw 'invalid quarantine scope' }
  $dry = $mode -eq 'dry'
  $dir = Join-Path $slotsRoot $name
  $archive = Join-Path $dir "saved-leftovers/$id"
  if (-not (Test-PlainDir (Get-Item -LiteralPath $vt -Force))) { throw 'not a plain PC root' }
  Assert-SlotDir $dir
  Assert-NoLinks $archive
  $di = Get-Item -LiteralPath $dir -Force
  $item = Get-Item -LiteralPath $archive -Force
  $lease = $null; $reset = $null
  $dest = ''; $removing = $false
  try {
    if (-not (Test-PlainDir $item)) { throw 'not a plain quarantine folder' }
    if ($item.LastWriteTimeUtc -gt $at.AddHours(-24)) { throw 'quarantine is younger than 24 hours' }
    $lease = Open-SlotReviewLock (Join-Path $dir '.slot-lease') $dry
    $reset = Open-SlotReviewLock (Join-Path $dir '.slot-reset') $dry
    if ((Get-HoldBlockReason $dir) -or (Test-SlotHold $dir) -or (Get-LiveSlotOwner $dir)) { throw 'slot has an owner, hold, keep note or pause' }
    $processes = Get-CommandLines
    Assert-NoCleanupScriptReference $vt @($di,$item) @($dir,$archive) $processes
    Assert-NoProcessUses $di $processes
    $repo = Join-Path $archive 'original_repo'
    $repoGit = Join-Path $repo '.git'
    if (-not (Test-PlainDir (Get-Item -LiteralPath $repo -Force)) -or
        -not (Test-PlainDir (Get-Item -LiteralPath $repoGit -Force))) { throw 'no plain original slot checkout' }
    $evidence = @()
    $latestUtc = $item.LastWriteTimeUtc
    $gitPrefix = $repoGit + $sep
    $pending = [Collections.Generic.Stack[IO.DirectoryInfo]]::new()
    $pending.Push($item)
    $tally = New-FreeTally
    while ($pending.Count) {
      $folder = $pending.Pop()
      $inGit = $folder.FullName.Equals($repoGit, [StringComparison]::OrdinalIgnoreCase) -or
        $folder.FullName.StartsWith($gitPrefix, [StringComparison]::OrdinalIgnoreCase)
      if (-not $inGit -and $folder.LastWriteTimeUtc -gt $latestUtc) { $latestUtc = $folder.LastWriteTimeUtc }
      foreach ($entry in $folder.EnumerateFileSystemInfos()) {
        if ($entry.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw "linked quarantine entry: $($entry.FullName)" }
        if ($entry -is [IO.DirectoryInfo]) {
          if ($folder.FullName -eq $archive -and $entry.FullName -ne $repo) { throw "unexpected quarantine folder: $($entry.Name)" }
          if ($entry.Name -eq '.git' -and $folder.FullName -ne $repo) { throw 'nested checkout in quarantine' }
          $pending.Push($entry)
        } else {
          if ($entry.Name -eq '.git') { throw 'nested Git worktree in quarantine' }
          if (-not $inGit -and $entry.LastWriteTimeUtc -gt $latestUtc) { $latestUtc = $entry.LastWriteTimeUtc }
          if ($folder.FullName -eq $archive) { $evidence += $entry }
          Add-FreeTally $tally $entry
        }
      }
    }
    if (-not [IO.File]::Exists((Join-Path $archive 'released_hold.txt'))) { throw 'no released hold receipt' }
    $evidenceBytes = [long]0
    foreach ($evFile in $evidence) {
      if ($evFile.Name -cin @('delete_receipt.json', 'squash_merge_proof.json', 'unconfirmed_commits.bundle')) {
        throw "unexpected reserved quarantine file: $($evFile.Name)"
      }
      if ($evFile -isnot [IO.FileInfo] -or ($evFile.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
        throw "not a plain quarantine evidence file: $($evFile.Name)"
      }
      $evidenceBytes += $evFile.Length
    }
    $pub = Assert-QuarantinePublished $repo -ReadOnly:$dry -archive $archive -at $at -latestUtc $latestUtc
    $head = $pub.Head
    $work = @(Get-QuarantineWork $repo)
    if ($dry) {
      Assert-QuarantineWorkWithinCap $repo $work $pub $evidenceBytes
    } else {
      $capNow = Get-LeftoverCap
      if ($evidenceBytes -gt $capNow) {
        Stop-LeftoverCap ("quarantine evidence files total {0} bytes, more than the {1} bytes the save may take" -f $evidenceBytes, $capNow)
      }
    }
    $stats = Complete-FreeTally $tally
    $proofDry = if ($pub.Proof -ceq 'closed_issue_squash_merge') {
      "HEAD $head confirmed via closed issue #$($pub.SquashProof.issue) merged PR #$($pub.SquashProof.merged_pr)"
    } else {
      "HEAD $head confirmed on GitHub"
    }
    if ($dry) {
      Write-Output "would save and verify quarantined slot: $archive ($($stats.Free) bytes would be freed, $($stats.Listed) listed; $proofDry)"
      return
    }
    $tracked = @(Get-QuarantineTrackedStamp $repo $work)
    $dest = Join-Path $vt "board/saved_slot_leftovers/$([guid]::NewGuid().ToString('N'))"
    $patches = @()
    $note = Save-Leftovers $repo $work $dest ([ref]$patches) -ReservedBytes $evidenceBytes
    $records = Join-Path $dest 'quarantine'
    $null = [IO.Directory]::CreateDirectory($records)
    $evidenceHashes = [Collections.Generic.Dictionary[string,string]]::new([StringComparer]::OrdinalIgnoreCase)
    $copiedEvidenceBytes = [long]0
    $saveCap = Get-LeftoverCap
    $usedWorkBytes = [long]0
    foreach ($p in $patches) { $usedWorkBytes += (Get-Item -LiteralPath $p -Force).Length }
    foreach ($w in $work) {
      if ($w.StartsWith('new: ')) {
        $savedNew = Assert-SlotWritePath (Join-Path $dest 'files') $w.Substring(5)
        $usedWorkBytes += (Get-Item -LiteralPath $savedNew -Force).Length
      }
    }
    foreach ($file in $evidence) {
      $liveEv = Get-Item -LiteralPath $file.FullName -Force
      if ($liveEv -isnot [IO.FileInfo] -or ($liveEv.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
        throw "not a plain quarantine evidence file: $($file.Name)"
      }
      if ($usedWorkBytes + $copiedEvidenceBytes + $liveEv.Length -gt $saveCap) {
        Stop-LeftoverCap ("quarantine save totals {0} bytes (including root evidence), more than the {1} bytes the save may take" -f ($usedWorkBytes + $copiedEvidenceBytes + $liveEv.Length), $saveCap)
      }
      $copy = Join-Path $records $file.Name
      [IO.File]::Copy($file.FullName, $copy, $false)
      $copyItem = Get-Item -LiteralPath $copy -Force
      $copiedEvidenceBytes += $copyItem.Length
      if ($usedWorkBytes + $copiedEvidenceBytes -gt $saveCap) {
        Stop-LeftoverCap ("quarantine save totals {0} bytes (including root evidence), more than the {1} bytes the save may take" -f ($usedWorkBytes + $copiedEvidenceBytes), $saveCap)
      }
      $evHash = Hash $file.FullName
      if ($evHash -cne (Hash $copy)) { throw "quarantine evidence differs: $($file.Name)" }
      $evidenceHashes[$file.Name] = $evHash
    }
    $utf8NoBom = New-Object Text.UTF8Encoding($false)
    $bundleInfo = $null
    if ($pub.Proof -ceq 'closed_issue_squash_merge') {
      $bundleBudget = $saveCap - ($usedWorkBytes + $copiedEvidenceBytes)
      $bundleInfo = Save-QuarantineUnconfirmedBundle $repo $records $pub.SquashProof.unconfirmed_commits $pub.MirrorStableTips $bundleBudget
      $proofRecord = [ordered]@{
        schema = 'voidsworn-quarantine-squash-proof-v1'
        issue = $pub.SquashProof.issue
        merged_pr = $pub.SquashProof.merged_pr
        merged_at = $pub.SquashProof.merged_at
        head = $head
        unconfirmed_commits = $pub.SquashProof.unconfirmed_commits
        bundle_file = $bundleInfo.FileName
        bundle_bytes = $bundleInfo.Bytes
        bundle_sha256 = $bundleInfo.Sha256
        verified_at_utc = $at.ToString('o')
      }
      $proofJson = ($proofRecord | ConvertTo-Json -Depth 5) + "`n"
      $proofFile = Join-Path $records 'squash_merge_proof.json'
      [IO.File]::WriteAllText($proofFile, $proofJson, $utf8NoBom)
      if ([IO.File]::ReadAllText($proofFile) -cne $proofJson) { throw 'squash merge proof read-back differs' }
    }
    # Perform final GitHub REST check BEFORE final local re-verification so no edit during the network call escapes.
    if ($null -ne $pub.Issue) {
      Assert-QuarantineIssueClosed $pub.Issue
    }
    $currentWork = @(Get-QuarantineWork $repo)
    $currentTracked = @(Get-QuarantineTrackedStamp $repo $currentWork)
    $currentRefs = Get-QuarantineRepoRefSnapshot $repo
    if (($currentWork -join "`n") -cne ($work -join "`n") -or ($tracked -join "`n") -cne ($currentTracked -join "`n") -or
        ((Run-Git -C $repo rev-parse HEAD) | Select-Object -Last 1) -cne $head -or
        $currentRefs -cne $pub.RepoRefs) { throw 'checkout changed during save' }
    $currentEvidence = @([IO.DirectoryInfo]::new($archive).EnumerateFileSystemInfos())
    $curEvCount = 0
    foreach ($ce in $currentEvidence) {
      if ($ce.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw "linked quarantine entry: $($ce.FullName)" }
      if ($ce -is [IO.DirectoryInfo]) {
        if ($ce.FullName -ne $repo) { throw "unexpected quarantine folder: $($ce.Name)" }
      } else {
        if (-not $evidenceHashes.ContainsKey($ce.Name) -or (Hash $ce.FullName) -cne $evidenceHashes[$ce.Name]) {
          throw "quarantine evidence changed during save: $($ce.Name)"
        }
        $curEvCount++
      }
    }
    if ($curEvCount -ne $evidenceHashes.Count) { throw 'quarantine evidence changed during save' }
    Confirm-QuarantineSave $repo $dest $work $patches
    if ($null -ne $bundleInfo -and (Hash $bundleInfo.Path) -cne $bundleInfo.Sha256) {
      throw 'saved unconfirmed_commits.bundle changed before removal'
    }
    if ((Get-HoldBlockReason $dir) -or (Test-SlotHold $dir) -or (Get-LiveSlotOwner $dir)) { throw 'slot became active during proof' }
    $processes = Get-CommandLines
    Assert-NoCleanupScriptReference $vt @($di,$item) @($dir,$archive) $processes
    Assert-NoProcessUses $di $processes
    Assert-NoLinks $archive
    Assert-NoReparseDescendants $archive
    $deletingName = '.deleting-' + [guid]::NewGuid().ToString('N')
    $deleting = Join-Path (Split-Path -Parent $archive) $deletingName
    Assert-NoLinks $deleting
    $indexPatchPath = Join-Path $dest 'index.patch'
    $changesPatchPath = Join-Path $dest 'changes.patch'
    $deleteReceipt = [ordered]@{
      schema = 'voidsworn-quarantine-delete-receipt-v1'
      slot = $name
      archive_id = $id
      deleting_name = $deletingName
      head = $head
      proof = $pub.Proof
      issue = $pub.Issue
      issue_state = $(if ($null -ne $pub.Issue) { 'closed' } else { $null })
      leftovers_sha256 = (Hash (Join-Path $dest 'leftovers.txt'))
      index_patch_sha256 = $(if ([IO.File]::Exists($indexPatchPath)) { Hash $indexPatchPath } else { $null })
      changes_patch_sha256 = $(if ([IO.File]::Exists($changesPatchPath)) { Hash $changesPatchPath } else { $null })
      bundle_file = $(if ($null -ne $bundleInfo) { $bundleInfo.FileName } else { $null })
      bundle_sha256 = $(if ($null -ne $bundleInfo) { $bundleInfo.Sha256 } else { $null })
      verified_at_utc = $at.ToString('o')
    }
    $receiptJson = ($deleteReceipt | ConvertTo-Json -Depth 5) + "`n"
    $receiptFile = Join-Path $records 'delete_receipt.json'
    [IO.File]::WriteAllText($receiptFile, $receiptJson, $utf8NoBom)
    if ([IO.File]::ReadAllText($receiptFile) -cne $receiptJson) { throw 'delete receipt read-back differs' }
    [IO.Directory]::Move($archive, $deleting)
    $removing = $true
    $null = Remove-LinkSafeTree $deleting
    $freed = $stats.Free
    $proofLive = if ($pub.Proof -ceq 'closed_issue_squash_merge') {
      "quarantined slot aged 48 hours, HEAD $head confirmed via closed issue #$($pub.SquashProof.issue) merged PR #$($pub.SquashProof.merged_pr)"
    } else {
      "quarantined slot aged 24 hours, HEAD $head on GitHub"
    }
    Write-Output "removed $archive ($freed bytes freed, $($tally.Listed) bytes listed; $proofLive; $note)"
    Write-Output "slot quarantine freed bytes: $freed"
  } catch {
    # A rejected proof must not fill the disk with another partial save every ten minutes. Once original removal
    # starts the verified save stays, even if a later unlink fails.
    if ($dest -and -not $removing -and -not (Test-Paused) -and [IO.Directory]::Exists($dest)) {
      try { Assert-NoLinks $dest; $null = Remove-LinkSafeTree $dest }
      catch { Write-Output "kept partial quarantine save: $dest ($($_.Exception.Message))" }
    }
    throw
  } finally { if ($reset) { $reset.Dispose() }; if ($lease) { $lease.Dispose() } }
}
function Write-Free($freed) {
  $root = [IO.Path]::GetPathRoot($vt)
  $free = ''
  try { $free = ', C: {0:N1} GB free' -f ((New-Object IO.DriveInfo($root)).AvailableFreeSpace / 1GB) } catch { }
  Write-Output ("disk: checkouts freed {0:N1} GB in all{1}" -f ($freed / 1GB), $free)
}

function Set-FailedWarmSlot($dir, $attempt, $token) {
  if (Test-SlotHold $dir) { return }
  $use = Get-SlotLastUse $dir
  if ($use.attempt -cne $attempt -or -not (Get-SlotResultRoot $use)) { return }
  $marker = Join-Path $dir 'hold.txt'
  $stream = [IO.File]::Open($marker, 'CreateNew', 'Write', 'Read')
  try {
    $note = "Failed GPU attempt $token.`r`nlast use: $attempt $($use.name)`r`n"
    $bytes = [Text.Encoding]::UTF8.GetBytes($note)
    $stream.Write($bytes, 0, $bytes.Length)
  } finally { $stream.Dispose() }
}
function Test-QueuedToolsRequeue {
  $token = $env:PC_GPU_QUEUE_TOKEN
  if ($token -cnotmatch '\A[0-9a-f-]{36}\z' -or -not $env:PC_GPU_QUEUE_JOB) { return $false }
  $file = Join-Path $vt "gpu_requeue_$token.json"
  try {
    $data = Read-SlotNote $file | ConvertFrom-Json
    return $data.jobKey -ceq $env:PC_GPU_QUEUE_JOB
  } catch { return $false }
}
function Set-FailedQueueSlots($queueToken) {
  if ($queueToken -cnotmatch '\A[0-9a-f-]{36}\z') { throw 'invalid GPU queue token' }
  foreach ($name in (Get-SlotNames gpu)) {
    $dir = Join-Path $slotsRoot $name
    if (-not (Test-Path -LiteralPath $dir -PathType Container)) { continue }
    Assert-SlotDir $dir
    $lease = $null; $reset = $null
    try {
      $lease = Open-SlotReviewLock (Join-Path $dir '.slot-lease') $false
      $reset = Open-SlotReviewLock (Join-Path $dir '.slot-reset') $false
      $file = Join-Path $dir 'owner.txt'
      $owner = Read-SlotNote $file
      if ($owner -notmatch "(?m)^queue token $queueToken\r?$" -or
          $owner -match '(?m)^released ' -or (Get-LiveSlotOwner $dir) -or
          $owner -notmatch '(?m)^token ([0-9a-f]{32})\r?$') { continue }
      $token = $Matches[1]
      if ($owner -match '(?m)^attempt (.+?)\r?$') { Set-FailedWarmSlot $dir $Matches[1] $token }
    } catch [IO.IOException] {
      # An alive holder records the failure from the same queue token's verdict before it lets go.
    } finally { if ($reset) { $reset.Dispose() }; if ($lease) { $lease.Dispose() } }
  }
}
function Repair-GpuWarmSlot($dir) {
  Assert-SlotDir $dir
  $lease = $null; $reset = $null
  try {
    $lease = Open-SlotReviewLock (Join-Path $dir '.slot-lease') $false
    $reset = Open-SlotReviewLock (Join-Path $dir '.slot-reset') $false
    $blocked = Get-HoldBlockReason $dir
    if ($blocked) { Write-HoldKept $dir $blocked; return }
    if (Get-LiveSlotOwner $dir) { Write-HoldKept $dir 'slot owner is still running'; return }
    $ownerFile = Join-Path $dir 'owner.txt'
    $owner = Read-SlotNote $ownerFile
    $file = Get-SlotHoldMarker $dir
    if (-not $file -or $file.Name -cne 'hold.txt') {
      if ($owner -and $owner -notmatch '(?m)^released ') {
        Assert-DeadSlotOwner $dir $owner
        Assert-NoSlotProcess $dir
        [IO.File]::AppendAllText($ownerFile, "`r`nreleased $([DateTime]::UtcNow.ToString('o')) (owner and holder ended)`r`n")
      }
      Write-HoldKept $dir 'no regular hold marker to sweep'; return
    }
    Assert-NoLinks $file.FullName
    $hold = Get-SlotHoldInfo $dir $file
    if (-not $hold.old) { Write-HoldKept $dir 'hold is younger than the sweep age'; return }
    $use = Get-SlotLastUse $dir
    $text = [IO.File]::ReadAllText($file.FullName)
    $automatic = Get-AutomaticSlotHold $text $use $owner
    if (-not $automatic.failed) { Write-HoldKept $dir 'not a recognized failed attempt'; return }
    Assert-DeadSlotOwner $dir $owner $text
    $key = (Split-Path -Leaf $dir) + '_' + $file.LastWriteTimeUtc.Ticks
    $dest = Join-Path $use.attempt "gpu_slot_recovery/$key"
    $repo = Join-Path $dir 'repo'
    $original = Join-Path $dest 'original_repo'
    $zip = Join-Path $dest 'leftovers.zip'
    Assert-NoLinks $dest; Assert-NoLinks $repo; Assert-NoLinks $original; Assert-NoLinks $zip
    if (-not (Test-Path -LiteralPath $repo) -and -not (Test-Path -LiteralPath $original)) {
      Move-SlotHoldEvidence $dir $file $owner $text.Trim() 'failed hold with no repo'
      return
    }
    if (Test-Path -LiteralPath $repo) {
      if (-not (Test-Path -LiteralPath $zip)) { $zip = Save-HeldSlotRecovery $dir $hold.reason $use $dest }
      if ([IO.File]::ReadAllText($file.FullName) -cne $text -or (Test-Paused)) { Write-HoldKept $dir 'hold changed or PC paused during ZIP proof'; return }
      # Keep the original exactly as it was. A later lease seeds a new checkout rather than cleaning this one.
      Assert-NoSlotProcess $dir
      [IO.Directory]::Move($repo, $original)
    }
    if (-not (Test-Path -LiteralPath $zip -PathType Leaf) -or
        -not (Test-Path -LiteralPath $original -PathType Container) -or
        [IO.File]::ReadAllText($file.FullName) -cne $text) { Write-HoldKept $dir 'ZIP, original repo or hold proof is incomplete'; return }
    Assert-NoSlotProcess $dir
    if ($owner -notmatch '(?m)^released ') {
      [IO.File]::AppendAllText($ownerFile, "`r`nreleased $([DateTime]::UtcNow.ToString('o')) (owner and holder ended)`r`n")
    }
    [IO.File]::Move($file.FullName, (Join-Path $dest 'hold.txt'))
    Write-SlotHealLog "GPU slot $(Split-Path -Leaf $dir) released: failed hold; evidence kept in $dest"
    $null = Write-SlotBoardEvent 'hold-saved' $hold $use.attempt $zip
  } catch {
    Write-HoldKept $dir $_.Exception.Message
  } finally { if ($reset) { $reset.Dispose() }; if ($lease) { $lease.Dispose() } }
}

function Assert-CheckoutDiskSpace($attempt, $name, [switch]$FloorOnly, [switch]$Explicit) {
  if (-not $Explicit -and $test -and $unix -and [string]::IsNullOrEmpty($env:PC_TEST_SPACE_FREE_MB) -and -not $script:spaceSequence) {
    # On Linux CI, unrelated helper fixtures (such as provenance multi-checkout tests) do not stub PC_TEST_SPACE_FREE_MB,
    # and the hosted runner root volume may have less free space than Ryan's Windows disk threshold. Explicit diskcheck
    # calls, Windows runs, and any Linux fixture setting PC_TEST_SPACE_FREE_MB always run the full threshold check.
    Write-Output "disk check skipped on Linux test host without PC_TEST_SPACE_FREE_MB (checkout $name)"
    return
  }
  $driveRoot = [IO.Path]::GetPathRoot($attempt)
  if ($driveRoot -and $driveRoot.StartsWith('\\')) {
    Write-Output "disk check skipped for UNC path root $driveRoot (checkout $name)"
    return
  }
  $disk = Get-PcDiskSettings (Join-Path $vt 'work217/runner_settings.txt')
  $gpuFacts = Get-PcGpuFacts
  $headroomGb = if ($FloorOnly) { 0 } else { [int]$gpuFacts.warmSlotGiB }
  $needGb = $disk.Floor + $headroomGb
  $drive = New-Object IO.DriveInfo($driveRoot)
  $freeBytes = Read-PcFreeBytes $drive
  if ($freeBytes -lt ($needGb * 1GB)) {
    throw ('not enough free disk space for second checkout {0}: {1:F2} GiB free on {2}, need >= {3} GiB (floor {4} GiB + checkout headroom {5} GiB)' -f $name, ($freeBytes / 1GB), $driveRoot, $needGb, $disk.Floor, $headroomGb)
  }
  Write-Output ('disk ok for checkout {0}: {1:F2} GiB free on {2} (need >= {3} GiB)' -f $name, ($freeBytes / 1GB), $driveRoot, $needGb)
}

function Invoke-ShipCheck($godotRoot, $outFile, $needCodes = '', [hashtable]$Stats = $null) {
  $manPath = Join-Path (Join-Path $godotRoot 'gen') 'manifest.json'
  if (-not (Test-Path -LiteralPath $manPath -PathType Leaf)) { throw "no $manPath" }
  $man = [IO.File]::ReadAllText($manPath) | ConvertFrom-Json
  if (-not $man.ships) { throw "$manPath lists no ships" }
  $shipsDir = Join-Path (Join-Path $godotRoot 'assets') 'ships'
  $bad = @(); $lines = @(); $matched = @{}; $noGlb = 0
  foreach ($prop in $man.ships.PSObject.Properties) {
    $code = $prop.Name; $e = $prop.Value
    $dir = Join-Path $shipsDir $code
    $res = [string]$e.res
    $resFile = ''
    if ($res.StartsWith('res://')) { $resFile = Join-Path $godotRoot $res.Substring(6).Replace('/', $sep) }
    $hasRes = $resFile -and (Test-Path -LiteralPath $resFile -PathType Leaf)
    if ((Test-Path -LiteralPath $dir -PathType Container) -and -not (Test-Path -LiteralPath (Join-Path $dir "$code.glb") -PathType Leaf)) {
      # a copied ship folder without its main glb is a broken copy, never an older cache entry (Artoo on PR 2009)
      $bad += "$code ship folder was copied but $code.glb is missing"; $lines += "$code no-glb-in-folder $res"; continue
    }
    if (-not (Test-Path -LiteralPath (Join-Path $dir "$code.glb") -PathType Leaf)) {
      # an older cache entry with no ship folder: not checked, but listed, so two checkouts must still agree on it
      $noGlb++; $lines += "$code no-glb $res scene=$([int][bool]$hasRes)"; continue
    }
    $stamp = ''
    foreach ($suf in '', '_damage', '_wreck') {
      $f = Join-Path $dir "$code$suf.glb"
      if ((Test-Path -LiteralPath $f -PathType Leaf)) {
        $i = Get-Item -LiteralPath $f
        $stamp += '{0}:{1};' -f ([DateTimeOffset]$i.LastWriteTimeUtc).ToUnixTimeSeconds(), $i.Length
      }
    }
    $srcText = [string]$e.src
    $srcOk = ($srcText -eq $stamp)
    if (-not $srcOk -and $srcText.StartsWith('{')) {
      # Since issue 1678 the game stamps each source file as [mtime, size, sha256] in JSON (build_assets.gd source_stamp),
      # glbs and their external maps. Check size and hash of every listed file, and that no glb is missing from the list.
      $why = ''
      try { $sj = $srcText | ConvertFrom-Json } catch { $sj = $null; $why = 'unreadable stamp' }
      if ($sj) {
        $names = @($sj.PSObject.Properties | ForEach-Object { $_.Name })
        foreach ($suf in '', '_damage', '_wreck') {
          $gn = "$code$suf.glb"
          if ((Test-Path -LiteralPath (Join-Path $dir $gn) -PathType Leaf) -and ($names -notcontains $gn)) { $why = "$gn not in the stamp" }
        }
        foreach ($sp in $sj.PSObject.Properties) {
          if ($why) { break }
          $sf = Join-Path $dir ($sp.Name.Replace('/', $sep)); $want = @($sp.Value)
          $there = (Test-Path -LiteralPath $sf -PathType Leaf)
          # [] = missing when cached; [mtime, size] (older stamps, glbs) = time and size as before; [mtime, size, sha256] adds the hash
          if ($want.Count -eq 0) { if ($there) { $why = "$($sp.Name) exists but was missing when cached" }; continue }
          if (-not $there) { $why = "$($sp.Name) missing"; continue }
          $fi = Get-Item -LiteralPath $sf
          if ($fi.Length -ne [long]$want[1]) { $why = "$($sp.Name) size differs"; continue }
          if ($want.Count -ge 3) {
            if ((Get-FileHash -LiteralPath $sf -Algorithm SHA256).Hash -ne [string]$want[2]) { $why = "$($sp.Name) hash differs" }
          } elseif (([DateTimeOffset]$fi.LastWriteTimeUtc).ToUnixTimeSeconds() -ne [long]$want[0]) { $why = "$($sp.Name) time differs" }
        }
      }
      if (-not $why) { $srcOk = $true; $stamp = 'json:' + (@($sj.PSObject.Properties | ForEach-Object { '{0}={1}' -f $_.Name, (@($_.Value) -join ',') }) -join ';') }
      else { $stamp = "json mismatch: $why" }
    }
    if (-not $hasRes) { $bad += "$code cached scene missing: $res" }
    elseif (-not $srcOk) { $bad += "$code cache was built from other files (stamp $srcText, copied files $stamp)" }
    else { $matched[$code] = $true }
    $lines += "$code $stamp $res"
  }
  foreach ($need in @($needCodes -split '[\s,]+' | Where-Object { $_ })) {
    if (-not $matched.ContainsKey($need)) { $bad += "$need is needed by this job but is not a copied ship matching its cache" }
  }
  $sorted = [string[]]($lines | Sort-Object)
  if ($outFile) { [IO.File]::WriteAllLines($outFile, $sorted) }
  if ($bad.Count) { $bad | ForEach-Object { Write-Output "ship mismatch: $_" }; throw "$($bad.Count) ship problem(s); was a ship published during the copy?" }
  if (-not $matched.Count) { throw "no ship in $manPath has a copied glb that matches its cache" }
  if ($null -ne $Stats) {
    $Stats['Matched'] = $matched.Count
    $Stats['NoGlb'] = $noGlb
    $Stats['Lines'] = $sorted
  }
}

function Write-ExclusiveLines([string]$path, [string[]]$lines, [Collections.Generic.List[string]]$Created = $null) {
  $fs = [IO.File]::Open($path, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write, [IO.FileShare]::None)
  if ($null -ne $Created) { $Created.Add($path) }
  try {
    $sw = New-Object IO.StreamWriter($fs, (New-Object Text.UTF8Encoding($false)))
    try {
      foreach ($line in @($lines)) {
        $sw.WriteLine([string]$line)
      }
    } finally { $sw.Dispose() }
  } finally { $fs.Dispose() }
}

function Get-SnapshotShipFiles($srcFull) {
  $srcItem = Get-Item -LiteralPath $srcFull -Force -ErrorAction SilentlyContinue
  if (-not (Test-PlainDir $srcItem)) { throw "ships source is not a plain folder: $srcFull" }
  $files = New-Object 'Collections.Generic.List[object]'
  foreach ($sub in 'gen', 'assets/ships') {
    $dirPath = Join-Path $srcFull ($sub.Replace('/', $sep))
    if (-not (Test-Path -LiteralPath $dirPath)) { continue }
    $dirItem = Get-Item -LiteralPath $dirPath -Force
    if (-not (Test-PlainDir $dirItem)) { throw "ships source folder is a link or not a folder: $dirPath" }
    $pending = New-Object 'Collections.Generic.Stack[IO.DirectoryInfo]'
    $pending.Push($dirItem)
    while ($pending.Count) {
      foreach ($entry in @($pending.Pop().EnumerateFileSystemInfos())) {
        if ($entry.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw "ships source contains a link: $($entry.FullName)" }
        if ($entry.Name -eq '.git') { throw "ships source contains a nested repo: $($entry.FullName)" }
        $rel = $entry.FullName.Substring($srcFull.Length + 1).Replace('\', '/')
        if ($rel -match '^assets/ships/(?:(?:test|previews|detail|manifest\.bak_[^/]*)(?:/|$)|(?:manifest\.json|README\.md|a4_props\.gd)$)') { continue }
        if ($entry -is [IO.DirectoryInfo]) { $pending.Push($entry); continue }
        if ($rel -match '\.uid$' -or $rel -match '^assets/ships/manifest\.json\.bak_') { continue }
        $files.Add(@{ Rel = $rel; Item = $entry })
      }
    }
  }
  return $files
}

function New-ShipsSnapshot($attempt, $liveSource, $needCodes = '') {
  $attemptFull = [IO.Path]::GetFullPath($attempt).TrimEnd('\', '/')
  if ($problem = Get-AttemptProblem $attemptFull) { throw $problem }
  Assert-NoLinks $attemptFull
  $srcFull = [IO.Path]::GetFullPath($liveSource).TrimEnd('\', '/')
  $srcManifest = Join-Path (Join-Path $srcFull 'gen') 'manifest.json'
  if (-not (Test-Path -LiteralPath $srcManifest -PathType Leaf)) { throw "no built ships manifest at $srcManifest" }
  $manItem = Get-Item -LiteralPath $srcManifest -Force
  if ($manItem.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw "ships manifest is a link: $srcManifest" }
  $snapDir = Join-Path $attemptFull 'ships_snapshot'
  $snapStage = Join-Path $attemptFull 'ships_snapshot.staging'
  $identStage = Join-Path $attemptFull 'ships_snapshot_identity.staging.txt'
  $hashFile = Join-Path $attemptFull 'ships_snapshot_hashes.txt'
  $identFile = Join-Path $attemptFull 'ships_snapshot_identity.txt'
  $sourceFile = Join-Path $attemptFull 'ships_snapshot_source.txt'
  foreach ($p in $snapDir, $snapStage, $identStage, $hashFile, $identFile, $sourceFile) {
    Assert-NoLinks $p
    if ((Test-Path -LiteralPath $p) -or $null -ne (Get-Item -LiteralPath $p -Force -ErrorAction SilentlyContinue)) {
      throw "ships snapshot already exists: $p"
    }
  }
  $manifestBefore = Hash $srcManifest
  $files = Get-SnapshotShipFiles $srcFull
  $totalBytes = [long]0
  foreach ($f in $files) { $totalBytes += [long]$f.Item.Length }
  $driveRoot = [IO.Path]::GetPathRoot($attemptFull)
  if ($driveRoot -and $driveRoot.StartsWith('\\')) {
    Write-Output "disk check skipped for UNC path root $driveRoot (ships snapshot)"
  } else {
    $disk = Get-PcDiskSettings (Join-Path $vt 'work217/runner_settings.txt')
    $drive = New-Object IO.DriveInfo($driveRoot)
    $freeBytes = Read-PcFreeBytes $drive
    if (($freeBytes - $totalBytes) -le ($disk.Floor * 1GB)) {
      throw ('not enough free disk space for ships snapshot: {0:F2} GiB free, snapshot needs {1:F2} GiB, disk floor is {2} GiB' -f ($freeBytes / 1GB), ($totalBytes / 1GB), $disk.Floor)
    }
  }
  $createdFiles = New-Object 'Collections.Generic.List[string]'
  $createdStageDir = $false
  $createdSnapDir = $false
  try {
    $null = New-Item -Path ([Management.Automation.WildcardPattern]::Escape($attemptFull)) -Name 'ships_snapshot.staging' -ItemType Directory -ErrorAction Stop
    $createdStageDir = $true
    $hashMap = [Collections.Generic.Dictionary[string,string]]::new([StringComparer]::Ordinal)
    foreach ($f in $files) {
      $dst = Join-Path $snapStage ($f.Rel.Replace('/', $sep))
      $null = [IO.Directory]::CreateDirectory((Split-Path -Parent $dst))
      [IO.File]::Copy($f.Item.FullName, $dst, $false)
      [IO.File]::SetLastWriteTimeUtc($dst, $f.Item.LastWriteTimeUtc)
      $dstInfo = Get-Item -LiteralPath $dst -Force
      if ($dstInfo.Length -ne $f.Item.Length) { throw "ships source changed while snapshotting: $($f.Rel)" }
      $h = Hash $dst
      $hashMap[$f.Rel] = ('{0} {1} {2}' -f $h, $dstInfo.Length, $f.Rel)
    }
    if ((Hash $srcManifest) -cne $manifestBefore) {
      throw 'installed fleet manifest changed during ships snapshot (a ship publish ran mid-copy); retry'
    }
    $check = @{}
    Invoke-ShipCheck $snapStage '' $needCodes $check
    $sortedKeys = [string[]]@($hashMap.Keys)
    [Array]::Sort($sortedKeys, [StringComparer]::Ordinal)
    $hashLines = [string[]]@(foreach ($k in $sortedKeys) { $hashMap[$k] })
    Write-ExclusiveLines $hashFile $hashLines $createdFiles
    $hashListSha = Hash $hashFile
    Write-ExclusiveLines $identFile $check['Lines'] $createdFiles
    Write-ExclusiveLines $sourceFile ([string[]]@($srcFull)) $createdFiles
    $marker = Join-Path $snapStage '.opus-ships-snapshot'
    Write-ExclusiveLines $marker ([string[]]@(
      "attempt $attemptFull",
      "source $srcFull",
      "hashes $hashListSha",
      "created $([DateTime]::UtcNow.ToString('o'))"
    ))
    [IO.Directory]::Move($snapStage, $snapDir)
    $createdStageDir = $false
    $createdSnapDir = $true
    Write-Output ("ships snapshot frozen: {0} file(s), {1} hull(s), source {2}, hashes in {3}, identity in {4}" -f $hashLines.Count, $check['Matched'], $srcFull, $hashFile, $identFile)
  } catch {
    if ($createdStageDir -and (Test-Path -LiteralPath $snapStage)) { try { $null = Remove-LinkSafeTree $snapStage } catch { } }
    if ($createdSnapDir -and (Test-Path -LiteralPath $snapDir)) { try { $null = Remove-LinkSafeTree $snapDir } catch { } }
    foreach ($tmpFile in $createdFiles) {
      if ((Test-Path -LiteralPath $tmpFile -PathType Leaf)) { try { [IO.File]::Delete($tmpFile) } catch { } }
    }
    throw
  }
}

function Test-ShipsAgainstSnapshot($repo, $hashFile, $snapIdentFile, $sideIdentFile) {
  foreach ($f in $hashFile, $snapIdentFile, $sideIdentFile) {
    if (-not (Test-Path -LiteralPath $f -PathType Leaf)) { throw "missing ship snapshot verification file: $f" }
    $fi = Get-Item -LiteralPath $f -Force
    if ($fi.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw "ship snapshot verification file is a link: $f" }
  }
  $snapIdent = [IO.File]::ReadAllLines($snapIdentFile)
  $sideIdent = [IO.File]::ReadAllLines($sideIdentFile)
  $identDiffs = @()
  $max = [Math]::Max($snapIdent.Count, $sideIdent.Count)
  for ($i = 0; $i -lt $max; $i++) {
    $a = if ($i -lt $snapIdent.Count) { $snapIdent[$i] } else { '<missing>' }
    $b = if ($i -lt $sideIdent.Count) { $sideIdent[$i] } else { '<missing>' }
    if ($a -cne $b) { $identDiffs += "snapshot=[$a] vs checkout=[$b]" }
  }
  if ($identDiffs.Count) {
    $sample = ($identDiffs | Select-Object -First 3) -join '; '
    throw "ship identity in $repo differs from the job snapshot ($snapIdentFile): $sample"
  }
  $want = [Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal)
  foreach ($line in [IO.File]::ReadAllLines($hashFile)) {
    if (-not $line.Trim()) { continue }
    if ($line -cnotmatch '\A([0-9a-f]{64}) (\d+) (.+)\z') { throw "malformed snapshot hash line in ${hashFile}: $line" }
    $want[$Matches[3]] = @{ Hash = $Matches[1]; Length = [long]$Matches[2] }
  }
  if (-not $want.Count -or -not $want.ContainsKey('gen/manifest.json')) { throw "snapshot hash list is empty or missing gen/manifest.json: $hashFile" }
  $tracked = @{}
  foreach ($l in (Run-Git -C $repo -c core.quotepath=false ls-files -- godot/gen godot/assets/ships)) { $tracked["$l"] = $true }
  $repoFull = [IO.Path]::GetFullPath($repo).TrimEnd('\', '/')
  $godotFull = Join-Path $repoFull 'godot'
  $bad = New-Object 'Collections.Generic.List[string]'
  $checked = 0
  foreach ($rel in $want.Keys) {
    $repoRel = "godot/$rel"
    if ($tracked.ContainsKey($repoRel)) { continue }
    $dst = Join-Path $godotFull ($rel.Replace('/', $sep))
    $entry = $want[$rel]
    $fi = Get-Item -LiteralPath $dst -Force -ErrorAction SilentlyContinue
    if ($fi -isnot [IO.FileInfo] -or ($fi.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
      $bad.Add("missing or linked: $rel"); continue
    }
    if ($fi.Length -ne $entry.Length) {
      $bad.Add("size differs: $rel (got $($fi.Length), snapshot $($entry.Length))"); continue
    }
    $gotHash = Hash $fi.FullName
    if ($gotHash -cne $entry.Hash) {
      $bad.Add("sha256 differs: $rel (got $gotHash, snapshot $($entry.Hash))"); continue
    }
    $checked++
  }
  foreach ($sub in 'gen', 'assets/ships') {
    $dirPath = Join-Path $godotFull ($sub.Replace('/', $sep))
    if (-not (Test-Path -LiteralPath $dirPath -PathType Container)) { continue }
    $pending = New-Object 'Collections.Generic.Stack[IO.DirectoryInfo]'
    $pending.Push((Get-Item -LiteralPath $dirPath -Force))
    while ($pending.Count) {
      foreach ($e in @($pending.Pop().EnumerateFileSystemInfos())) {
        $rel = $e.FullName.Substring($godotFull.Length + 1).Replace('\', '/')
        if ($rel -match '^assets/ships/(?:(?:test|previews|detail|manifest\.bak_[^/]*)(?:/|$)|(?:manifest\.json|README\.md|a4_props\.gd)$)') { continue }
        if ($e.Attributes -band [IO.FileAttributes]::ReparsePoint) { $bad.Add("unexpected link in ship tree: $rel"); continue }
        if ($e -is [IO.DirectoryInfo]) { $pending.Push($e); continue }
        if ($rel -match '\.uid\z' -or $rel -match '^assets/ships/manifest\.json\.bak_') { continue }
        if ($tracked.ContainsKey("godot/$rel")) { continue }
        if (-not $want.ContainsKey($rel)) { $bad.Add("unexpected untracked ship file not in snapshot: $rel") }
      }
    }
  }
  if ($bad.Count) {
    foreach ($m in ($bad | Select-Object -First 10)) { Write-Output "snapshot mismatch: $m" }
    throw "$($bad.Count) file(s) in $repo differ from the job snapshot $hashFile"
  }
  Write-Output "ships verified against snapshot: $checked file(s) and hull identity match $hashFile"
}

function Remove-ShipsSnapshot($attempt) {
  $attemptFull = [IO.Path]::GetFullPath($attempt).TrimEnd('\', '/')
  if ($problem = Get-AttemptProblem $attemptFull) { Write-Output "ships snapshot kept: $problem"; return }
  Assert-NoLinks $attemptFull
  $snapDir = Join-Path $attemptFull 'ships_snapshot'
  if (-not (Test-Path -LiteralPath $snapDir)) { return }
  $item = Get-Item -LiteralPath $snapDir -Force -ErrorAction SilentlyContinue
  if (-not (Test-PlainDir $item)) { Write-Output "ships snapshot kept: not a plain folder: $snapDir"; return }
  Assert-NoLinks $snapDir
  $marker = Join-Path $snapDir '.opus-ships-snapshot'
  $hashFile = Join-Path $attemptFull 'ships_snapshot_hashes.txt'
  if (-not (Test-Path -LiteralPath $marker -PathType Leaf) -or -not (Test-Path -LiteralPath $hashFile -PathType Leaf)) {
    Write-Output "ships snapshot kept: missing marker or hash list in $attemptFull"; return
  }
  $markerItem = Get-Item -LiteralPath $marker -Force
  if ($markerItem.Attributes -band [IO.FileAttributes]::ReparsePoint) { Write-Output "ships snapshot kept: marker is a link"; return }
  $meta = @{}
  foreach ($line in [IO.File]::ReadAllLines($marker)) {
    if ($line -match '\A([a-z]+) (.+)\z') { $meta[$Matches[1]] = $Matches[2] }
  }
  if (-not $meta['attempt'] -or -not $meta['attempt'].Equals($attemptFull, [StringComparison]::OrdinalIgnoreCase)) {
    Write-Output "ships snapshot kept: marker attempt does not match $attemptFull"; return
  }
  if (-not $meta['hashes'] -or $meta['hashes'] -cne (Hash $hashFile)) {
    Write-Output "ships snapshot kept: marker hash does not match $hashFile"; return
  }
  $pending = New-Object 'Collections.Generic.Stack[IO.DirectoryInfo]'
  $pending.Push($item)
  while ($pending.Count) {
    foreach ($e in @($pending.Pop().EnumerateFileSystemInfos())) {
      if ($e.Name -eq '.git') { Write-Output "ships snapshot kept: contains .git entry: $($e.FullName)"; return }
      if (-not ($e.Attributes -band [IO.FileAttributes]::ReparsePoint) -and $e -is [IO.DirectoryInfo]) { $pending.Push($e) }
    }
  }
  try {
    $gone = Remove-Owned $snapDir -InPlace
    Write-Output ("ships snapshot removed after the job ({0:N2} GB): {1} (hash list and identity kept)" -f ($gone / 1GB), $snapDir)
  } catch {
    Write-Output "ships snapshot kept: $snapDir ($($_.Exception.Message))"
  }
}

switch ($Action) {
  'disk_guard' {
    try {
      $owner = Get-OwnerProcess
      $helper = Join-Path (Split-Path -Parent $PSScriptRoot) 'gpu_slots.js'
      & node $helper disk-guard $vt $A $owner $B
      if ($LASTEXITCODE -ne 0) { throw "admission exited $LASTEXITCODE" }
    } catch { Write-Output "DISK_HOLD phase=$A $($_.Exception.Message)"; exit 3 }
  }
  'disk_release' {
    & node (Join-Path (Split-Path -Parent $PSScriptRoot) 'gpu_slots.js') disk-release $vt direct (Get-OwnerProcess)
    if ($LASTEXITCODE -ne 0) { throw 'direct disk lease retained for recovery' }
  }
  'slotqueuecheck' {
    if (Test-GpuWarmQueueSlot $A $B $C $D) { exit 0 }
    exit 3
  }
  'slotqueuesweep' {
    # The legacy sweep also handles GPU failed attempts and the GPU recovery ZIP.
    foreach ($name in (Get-SlotNames gpu)) {
      $dir = Join-Path $slotsRoot $name
      if (-not (Test-Path -LiteralPath $dir -PathType Container)) { continue }
      try {
        $marker = Get-SlotHoldMarker $dir
        if ($marker -and (Get-SlotHoldInfo $dir $marker).ledger_hold) { Save-DeadSlotHold $dir }
        else { Repair-GpuWarmSlot $dir }
      } catch { Write-HoldKept $dir $_.Exception.Message }
    }
  }
  'slotqueueheal' {
    if (-not [IO.Directory]::Exists($slotsRoot)) { return }
    # A verified large copy can outlast the scanner's minute cooldown. Keep only one healer in flight.
    $sweep = $null
    try {
      $sweepPath = Join-Path $slotsRoot '.slot-queue-heal'
      Assert-NoLinks $sweepPath
      $sweep = Open-SlotReviewLock $sweepPath $false
      foreach ($name in (Get-AllWarmSlotNames)) {
        $dir = Join-Path $slotsRoot $name
        try { if (Get-SlotHoldMarker $dir) { Save-DeadSlotHold $dir } }
        catch { Write-HoldKept $dir $_.Exception.Message }
      }
    } catch {
      Write-SlotHealLog "GPU warm slot heal will retry: $($_.Exception.Message)"
    } finally { if ($sweep) { $sweep.Dispose() } }
  }
  'slotleftovertrim' {
    try { Clear-RelayedSlotOverflow $A ($B -eq 'dry') }
    catch { Write-Output "kept saved-leftovers in $A ($($_.Exception.Message))" }
  }
  'slotquarantinetrim' {
    try { Clear-QuarantinedSlot $A $B $C ([DateTimeOffset]::Parse($D).UtcDateTime) }
    catch { Write-Output "kept quarantined slot $A/$B ($($_.Exception.Message))" }
  }
  'slotqueuefailed' { Set-FailedQueueSlots $A }
  'slotgpuend' {
    $attempt = [IO.Path]::GetFullPath($A).TrimEnd('\', '/')
    if ($B -notin @('passed', 'failed')) { throw 'slotgpuend expects passed or failed' }
    if (-not (Test-Path -LiteralPath (Join-Path $attempt 'slot.txt') -PathType Leaf)) { return }
    $held = Get-HeldSlot $attempt
    if ((Split-Path -Parent $held.Dir) -ine $slotsRoot -or (Split-Path -Leaf $held.Dir) -cnotin (Get-SlotNames gpu)) { return }
    Assert-SlotDir $held.Dir
    $reset = Open-SlotReviewLock (Join-Path $held.Dir '.slot-reset') $false
    try {
      if (-not (Test-SlotHeld $held.Dir $held.Token)) { throw 'last GPU step lost its warm lease' }
      if ($B -eq 'failed') { Set-FailedWarmSlot $held.Dir $attempt $held.Token }
      Exit-Slot $attempt "$($held.Dir)|$($held.Token)"
    } finally { $reset.Dispose() }
  }
  'live' {
    $here = [IO.Path]::GetFullPath($A).TrimEnd('\', '/')
    $want = Get-JobToolsPc
    if (-not $here.Equals((Join-Path $want 'jobs'), [StringComparison]::OrdinalIgnoreCase)) { throw "not the selected tools_live head: $here (selected tools are $want)" }
    Write-Output "head runs from the selected tools_live copy: $here"
  }
  'bundle' {
    $pc = Get-JobToolsPc
    $version = Split-Path -Parent $pc
    $here = [IO.Path]::GetFullPath($A).TrimEnd('\', '/')
    if ($D -ne '1' -and -not $here.Equals((Join-Path $pc 'jobs'), [StringComparison]::OrdinalIgnoreCase)) {
      throw "head is $here, not the selected version's jobs folder"
    }
    $tools = [IO.Path]::GetFullPath($B).TrimEnd('\', '/')
    $hashFile = [IO.Path]::GetFullPath($C)
    if (-not $tools.Equals($pc, [StringComparison]::OrdinalIgnoreCase)) { throw "job_wrap tools are $tools, not the selected $pc" }
    if (-not $hashFile.Equals((Join-Path $version 'hashes.txt'), [StringComparison]::OrdinalIgnoreCase)) { throw "job_wrap hashes are $hashFile, not the selected version's hashes.txt" }
    $listed = @{}
    foreach ($line in [IO.File]::ReadAllLines($hashFile)) { if ($line -match '\A([0-9a-f]{64})  (\S+)\z') { $listed[$Matches[2].Replace('/', '\')] = $Matches[1] } }
    $names = @('tmo.bat', 'run_timeout.ps1')
    if ($D -ne '1') { $names += @('jobs\opus_job_head.bat', 'jobs\opus_job_head.ps1') }
    if ($D -ne '1' -and $env:OJ_LEAN_SLOT -eq '1') { $names += 'jobs\slot_payloads.ps1' }
    foreach ($name in $names) {
      $file = Join-Path $pc $name.Replace('\', $sep)
      if (-not $listed.ContainsKey($name)) { throw "hashes.txt does not list $name" }
      if (-not (Test-Path -LiteralPath $file -PathType Leaf)) { throw "missing $file" }
      if ((Hash $file) -ne $listed[$name]) { throw "$file differs from hashes.txt" }
      Write-Output "verified $($listed[$name]) $file"
    }
  }
  'watchdog' {
    foreach ($name in @('tmo.bat', 'run_timeout.ps1')) {
      $path = Join-Path $A $name
      if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { throw "no watchdog file $path" }
      Write-Output "watchdog $(Hash $path) $path"
    }
  }
  'checkpin' {
    $ver = $env:PC_PREPARED_TOOLS_VERSION
    if (-not (Test-PreparedToolsVersionValue $ver)) {
      throw "opus_job_head: refused, invalid PC_PREPARED_TOOLS_VERSION"
    }
  }
  'provenance' {
    # Issue 4085: stamp and verify wrapper pin provenance (PC_PREPARED_TOOLS_VERSION + target 40-hex game SHA)
    # without ever silently drifting to tools_live\current.txt.
    $mode = $A
    $receiptPath = $B
    if ($mode -notin @('stamp', 'verify', 'init')) { throw "provenance expects stamp, verify or init, got: $mode" }
    if (-not $receiptPath) { throw 'provenance requires a receipt path' }
    $fullReceipt = [IO.Path]::GetFullPath($receiptPath)
    if ($mode -eq 'verify') {
      $bundle = Read-VerifiedToolsLiveBundle $env:PC_PREPARED_TOOLS_VERSION
      $verified = Read-VerifiedWrapperProvenanceReceipt $fullReceipt $bundle
      $doc = $verified.Doc
      $boundCheckouts = @($verified.Entries)
      if ($C) {
        $expectedSha = Normalize-Hex40Sha $C
        if ($expectedSha -cnotmatch '\A[0-9a-f]{40}\z') { throw "expected game_sha must be 40-hex, got: $C" }
        if ($D) {
          $matched = @($boundCheckouts | Where-Object { $_.role -ieq $D })
          if (-not $matched.Count) { throw "provenance receipt has no checkout binding for role '$D'" }
          if ($matched[0].game_sha -cne $expectedSha) { throw "game_sha mismatch for role '$D': receipt has $($matched[0].game_sha), expected $expectedSha" }
        } elseif ($doc.game_sha -cne $expectedSha) {
          throw "game_sha mismatch: receipt has $($doc.game_sha), expected $expectedSha"
        }
      }
      Write-Output "provenance verified: tools_version=$($bundle.Version) game_sha=$($doc.game_sha) checkouts=$($boundCheckouts.Count) hashes=$($bundle.HashesSha)"
    } else {
      $src = if ($mode -eq 'init' -and $env:OJ_TOOLS_SOURCE) { $env:OJ_TOOLS_SOURCE } else { 'PC_PREPARED_TOOLS_VERSION' }
      $payload = Write-WrapperProvenanceFile $fullReceipt $C $D $src
      Write-Output "provenance stamped: tools_version=$($payload.tools_version) game_sha=$($payload.game_sha) hashes=$($payload.tools_hashes_sha256)"
    }
  }
  'checkout' {
    $C = Normalize-Hex40Sha $C
    if ($C -cnotmatch '\A[0-9a-f]{40}\z') { throw "a pin must be a full 40-character commit, got: $C" }
    if ($B -notmatch '\A[A-Za-z0-9_-]{1,40}\z') { throw "checkout name not accepted: $B" }
    $attempt = [IO.Path]::GetFullPath($A).TrimEnd('\', '/')
    if (-not $attempt.StartsWith($vt + $sep, [StringComparison]::OrdinalIgnoreCase)) { throw "attempt folder must be under $vt" }
    $repo = Join-Path $attempt $B
    if ((Test-Path -LiteralPath $repo)) { throw "checkout $repo already exists; every attempt gets a new folder" }
    # Preflight existing provenance receipt before mutating the mirror, checkout folder, or checkouts.txt.
    Assert-AttemptProvenanceReady $attempt $C $B
    # Issue 3504: check free disk before creating a second checkout so a low-disk pair fails early instead of after an import.
    $checkoutsList = Join-Path $attempt 'checkouts.txt'
    $priorCheckouts = 0
    if ((Test-Path -LiteralPath $checkoutsList -PathType Leaf)) {
      foreach ($cl in [IO.File]::ReadAllLines($checkoutsList)) {
        if ($cl -match '\A[A-Za-z0-9_-]{1,40} [0-9a-f]{40}\z') { $priorCheckouts++ }
      }
    }
    if ($priorCheckouts -ge 1) { Assert-CheckoutDiskSpace $attempt $B }
    # Issue 3180: borrow the mirror's objects (objects\info\alternates) instead of hard-linking its packs. A `clone
    # --local` checkout shared its packs only until the nightly mirror repack replaced them; after that every checkout
    # held its own full copy of the history (26.6 GB each, 53 GB for TRIM3065R2's two). Under the same lock the mirror
    # gets a hold ref on the pin for this checkout (Get-CheckoutHoldRef), so no branch prune or mirror gc can take an
    # object it borrows; the clone takes only the mirror's HEAD branch, no tags. Nothing in a job repacks the checkout:
    # gc and maintenance are off in it, and a gc there would still pack local objects only. Deleting the folder leaves
    # the mirror untouched (the link points one way); Drop-Proven then drops the hold ref.
    $hold = Get-CheckoutHoldRef $attempt $B
    Invoke-WithPinnedMirror $C {
      Run-Git --git-dir $mirror update-ref $hold $C | Out-Null
      Run-Git -c core.autocrlf=false clone --shared -q --no-checkout --single-branch --no-tags $mirror $repo | Out-Null
    }
    Run-Git -C $repo config gc.auto 0 | Out-Null
    Run-Git -C $repo config maintenance.auto false | Out-Null
    Run-Git -C $repo -c core.autocrlf=false -c advice.detachedHead=false checkout -q --detach $C | Out-Null
    $head = (Run-Git -C $repo rev-parse HEAD) | Select-Object -Last 1
    if ($head -ne $C) { throw "checkout $repo is at $head, not the pin $C" }
    [IO.File]::AppendAllText((Join-Path $attempt 'checkouts.txt'), "$B $C`r`n")
    Bind-AttemptProvenanceIfPinned $attempt $C $B
    Write-Output "checkout $B $C $repo"
    Invoke-DiskProgress after_checkout
  }
  'slot' {
    # Issue 1659: the warm-slot form of checkout (OJ_SLOTS=1 in the job bat). The first call of an attempt takes a slot;
    # every call resets that slot's repo to the pin. Writes <attempt>\slot_repo.txt (the repo path, for the bat) and
    # appends "<name> <pin> <repo>" to <attempt>\slots.txt. No checkouts.txt line: nothing per attempt to remove later.
    if ($PrepareSlot) {
      if ($B -cne 'codex' -or $C) { throw 'only a Codex slot can prepare its own pin' }
    } else {
      $C = Normalize-Hex40Sha $C
      if ($C -cnotmatch '\A[0-9a-f]{40}\z') { throw "a pin must be a full 40-character commit, got: $C" }
    }
    if ($B -notmatch '\A[A-Za-z0-9_-]{1,40}\z') { throw "checkout name not accepted: $B" }
    $attempt = [IO.Path]::GetFullPath($A).TrimEnd('\', '/')
    if (-not $attempt.StartsWith($vt + $sep, [StringComparison]::OrdinalIgnoreCase)) { throw "attempt folder must be under $vt" }
    if (-not (Test-Path -LiteralPath $attempt -PathType Container)) { throw "no attempt folder $attempt" }
    if ($C -cmatch '\A[0-9a-f]{40}\z') { Assert-AttemptProvenanceReady $attempt $C $B }
    $checkoutRc = 1
    Write-Output "[$([DateTime]::UtcNow.ToString('o'))] checkout $B start gpu=none"
    try {
      $held = Get-HeldSlot $attempt
      # Issue 3504: check free disk before a paired warm-slot second checkout as well as fresh checkouts.
      $slotsList = Join-Path $attempt 'slots.txt'
      $priorSlots = 0
      $priorSlotNames = @()
      if ((Test-Path -LiteralPath $slotsList -PathType Leaf)) {
        foreach ($sl in [IO.File]::ReadAllLines($slotsList)) {
          if ($sl -match '\A([A-Za-z0-9_-]{1,40}) [0-9a-f]{40} .+\z') {
            $priorSlots++
            if ($priorSlotNames -cnotcontains $Matches[1]) { $priorSlotNames += $Matches[1] }
          }
        }
      }
      if ($priorSlots -ge 1) {
        $sameBench = $held -and ($B -ceq 'bench') -and ($priorSlotNames.Count -eq 1) -and ($priorSlotNames[0] -ceq 'bench')
        if ($sameBench) { Assert-CheckoutDiskSpace $attempt $B -FloorOnly }
        else { Assert-CheckoutDiskSpace $attempt $B }
      }
      if ($held) { Reset-Slot $held.Dir $attempt $B ([ref]$C) $PrepareSlot; $dir = $held.Dir }
      else {
        # Skip slots held for the Board. An already-held slot cannot move to another path during checkout.
        while ($true) {
          Enter-Slot $attempt
          $dir = (Get-HeldSlot $attempt).Dir
          try { Reset-Slot $dir $attempt $B ([ref]$C) $PrepareSlot; break }
          catch {
            if ($_.Exception.Data['slot_origin_check_failed']) { Exit-Slot $attempt; throw }
            if ($_.Exception.Message -notlike 'slot held:*') { throw }
            Write-Output $_.Exception.Message
            Exit-Slot $attempt
            [IO.File]::Delete((Join-Path $attempt 'slot.txt'))
          }
        }
      }
      $repo = Join-Path $dir 'repo'
      [IO.File]::WriteAllText((Join-Path $attempt 'slot_repo.txt'), "$repo`r`n")
      [IO.File]::AppendAllText((Join-Path $attempt 'slots.txt'), "$B $C $repo`r`n")
      Bind-AttemptProvenanceIfPinned $attempt $C $B
      Write-Output "slot checkout $B $C $repo"
      $checkoutRc = 0
    } finally { Write-Output "[$([DateTime]::UtcNow.ToString('o'))] checkout $B end gpu=none exit=$checkoutRc" }
    Invoke-DiskProgress after_checkout
  }
  'slotcompare' {
    # Preflight both sky legs before the first render. Reuse a slot for code-only changes, but do not flip
    # the imported assets in place for unrelated asset trees. The second lease never overlaps the first.
    if ($B -notmatch '\A[0-9a-f]{40}\z' -or ($C -and $C -notmatch '\A[0-9a-f]{40}\z')) { throw 'comparison needs full commit pins' }
    $B = $B.ToLowerInvariant(); $C = $C.ToLowerInvariant()
    Invoke-WithPinnedMirror $B {}
    if (-not $C) { $C = Run-Git --git-dir $mirror merge-base $B refs/heads/main }
    Invoke-WithPinnedMirror $C {}
    foreach ($pin in $B, $C) {
      if ((Run-Git --git-dir $mirror rev-parse "$pin^{commit}") -cne $pin) { throw "not an exact commit pin: $pin" }
    }
    $delta = Get-PCGitOutput $gitExe @('--git-dir', $mirror, 'diff', '--quiet', $B, $C, '--', 'godot',
      ':(exclude,glob)godot/**/*.gd', ':(exclude,glob)godot/**/*.md')
    if ($delta.Code -notin 0,1) { throw "cannot compare Godot input trees for $B and $C" }
    $layout = if ($delta.Code -eq 0) { 'same' } else { 'split' }
    [IO.File]::WriteAllLines($A, [string[]]@("$B $C $layout"))
    Write-Output "comparison pins: after=$B before=$C slots=$layout"
  }
  'slothold' {
    # Internal (Start-SlotHolder): hold one slot's lease while the job's process lives, until slotrelease or 48 hours.
    $dir = $env:OJ_SLOT_DIR; $token = $env:OJ_SLOT_TOKEN
    $owner = [int]$env:OJ_SLOT_OWNER; $ownerStart = [long]$env:OJ_SLOT_OWNER_START
    $ready = Join-Path $dir "holder_$token.txt"; $release = Join-Path $dir "release_$token"
    $lease = $null
    try { $lease = [IO.File]::Open((Join-Path $dir '.slot-lease'), 'OpenOrCreate', 'ReadWrite', 'None') }
    catch { [IO.File]::WriteAllText($ready, "busy`r`n"); exit 1 }
    # Artoo on PR 1728: the lease alone is not the job. A holder can die while its job still copies ships or runs Godot in
    # the slot, so the slot stays the last job's until that job's own process has ended or its tail let the slot go.
    if ($previousOwner = Get-LiveSlotOwner $dir) {
      $lease.Dispose(); [IO.File]::WriteAllText($ready, "busy: the last job's process $previousOwner still runs`r`n"); exit 1
    }
    $released = $false
    $ownerProcess = $null
    try {
      if (-not $unix -and $env:PC_GPU_QUEUE_TOKEN -and (Test-SameProcess $owner $ownerStart)) {
        try {
          $ownerProcess = Get-Process -Id $owner -ErrorAction Stop
          $null = $ownerProcess.Handle # Keep the exit code available after cmd.exe exits.
          if (-not (Test-SameProcess $owner $ownerStart)) { $ownerProcess.Dispose(); $ownerProcess = $null }
        } catch { if ($ownerProcess) { $ownerProcess.Dispose(); $ownerProcess = $null } }
      }
      # markers of earlier holders are stale now that this one holds the lease
      foreach ($old in @(Get-ChildItem -LiteralPath $dir -Force -File | Where-Object { $_.Name -match '\A(holder|release)_[0-9a-f]{32}(\.txt|\.err)?\z' -and $_.Name -notlike "*$token*" })) { [IO.File]::Delete($old.FullName) }
      $queue = if ($env:PC_GPU_QUEUE_TOKEN -cmatch '\A[0-9a-f-]{36}\z') { "queue token $env:PC_GPU_QUEUE_TOKEN`r`n" } else { '' }
      [IO.File]::WriteAllText((Join-Path $dir 'owner.txt'), "attempt $env:OJ_SLOT_ATTEMPT`r`ntoken $token`r`njob process $owner $ownerStart`r`nholder $PID`r`n${queue}since $([DateTime]::UtcNow.ToString('o'))`r`n")
      [IO.File]::WriteAllText($ready, "held $PID $(Get-ProcStart $PID)`r`n")
      $end = [DateTime]::UtcNow.AddHours(48)
      while ([DateTime]::UtcNow -lt $end -and -not (Test-Path -LiteralPath $release) -and (Test-SameProcess $owner $ownerStart)) { Start-Sleep -Milliseconds 1000 }
      $released = Test-Path -LiteralPath $release
      if (-not $released -and $ownerProcess -and $ownerProcess.HasExited -and $ownerProcess.ExitCode -ne 0 -and
          -not (Test-QueuedToolsRequeue) -and
          (Split-Path -Leaf $dir) -cin (Get-SlotNames gpu)) { Set-FailedWarmSlot $dir $env:OJ_SLOT_ATTEMPT $token }
    } finally {
      if ($ownerProcess) { $ownerProcess.Dispose() }
      # the tail's release frees the slot even while the job's cmd still runs its last lines
      if ($released -and [IO.File]::ReadAllText((Join-Path $dir 'owner.txt')) -notmatch '(?m)^released') { [IO.File]::AppendAllText((Join-Path $dir 'owner.txt'), "released $([DateTime]::UtcNow.ToString('o'))`r`n") }
      foreach ($f in @($ready, $release, (Join-Path $dir "holder_$token.err"))) { if (Test-Path -LiteralPath $f) { [IO.File]::Delete($f) } }
      $lease.Dispose()
    }
  }
  'slotrelease' {
    if ($B -eq 'merge') { Clear-SlotHold $A $false $true; break }
    # The tail: lets this attempt's slot go (the holder ends) and waits up to 30 s for the lease to be free. The PC daemon
    # passes the lease it was given as OJ_SLOT_EXPECT (<slot>|<token>); a receipt that no longer matches keeps the slot.
    $expect = $env:OJ_SLOT_EXPECT; $env:OJ_SLOT_EXPECT = $null
    Exit-Slot ([IO.Path]::GetFullPath($A).TrimEnd('\', '/')) $expect -BeforeRelay:($B -ceq 'relay')
  }
  'worldcache' {
    $attempt = [IO.Path]::GetFullPath($A).TrimEnd('\', '/')
    if ($problem = Get-AttemptProblem $attempt) { throw $problem }
    $local = Update-WorldCache $attempt $B
    if ($B -eq 'open') { [IO.File]::WriteAllText((Join-Path $attempt 'world_cache.txt'), "$local`r`n") }
    Write-Output "world cache ${B}: $local"
  }
  'slotpayloads' {
    if ($B -notin 'tracked', 'ships', 'imports', 'seedships', 'seedimports') { throw 'unknown slot payload group' }
    $attempt = [IO.Path]::GetFullPath($A).TrimEnd('\', '/')
    if ($problem = Get-AttemptProblem $attempt) { throw $problem }
    $dir = Get-CheckedCacheSlot $attempt
    $repo = Join-Path $dir 'repo'
    if (-not (Test-PlainDir (Get-Item -LiteralPath $repo -Force))) { throw "not a plain slot repo: $repo" }
    if ($unix) { return }
    if ($B -eq 'seedships') {
      $source = [IO.Path]::GetFullPath($C)
      if (-not (Test-PlainDir (Get-Item -LiteralPath $source -Force))) { throw "not a plain ships source: $source" }
      Seed-SlotShipPayloads $dir $repo $source
    } elseif ($B -in 'imports', 'seedimports') {
      $fleet = [IO.Path]::GetFullPath($C)
      if ((Split-Path -Parent $fleet) -ine $attempt -or (Split-Path -Leaf $fleet) -notmatch '\A[A-Za-z0-9_-]+_ships_identity\.txt\z') {
        throw 'expected the checked fleet identity in this attempt'
      }
      $key = Get-SlotImportKey $repo $fleet $D
      if ($B -eq 'imports') {
        if (@(Run-Git -C $repo status --porcelain --untracked-files=no | Where-Object { $_ }).Count) {
          Write-Output 'slot payloads: import receipt not published because tracked inputs differ from the pin'
          $key = ''
        }
        Share-SlotPayloads $dir $repo $B $key
      } else { Seed-SlotImports $dir $repo $key }
    } else { Share-SlotPayloads $dir $repo $B }
  }
  'slotwrite' {
    Update-SlotWrites ([IO.Path]::GetFullPath($A).TrimEnd('\', '/')) $B $C $D
    # ship_job's Stage 7 export and slot install are on disk once their write ledger closes.
    if ($B -ceq 'end' -and $C -ceq 'stage7') { Invoke-DiskProgress after_export }
  }
  'slotimport' {
    if ($B -notin 'begin', 'complete', 'resume', 'checkpoint') { throw 'unknown slot import phase' }
    $attempt = [IO.Path]::GetFullPath($A).TrimEnd('\', '/')
    if ($problem = Get-AttemptProblem $attempt) { throw $problem }
    Assert-NoLinks (Join-Path $attempt 'slot.txt')
    $held = Get-HeldSlot $attempt
    $dir = Get-CheckedCacheSlot $attempt
    $repo = Join-Path $dir 'repo'
    $project = [IO.Path]::GetFullPath($C).TrimEnd('\', '/')
    if ((Split-Path -Leaf $dir) -notin (Get-SlotNames gpu) -or $project -ine (Join-Path $repo 'godot')) { return }
    $lock = Open-SlotReviewLock (Join-Path $dir '.slot-reset') $false
    try {
      if (-not (Test-SlotHeld $dir $held.Token) -or (Test-SlotHold $dir)) { throw 'slot import lease lost or held' }
      $last = Get-SlotLastUse $dir
      $ledger = Read-SlotLedger $dir
      if ($last.attempt -cne $attempt -or -not $ledger -or $ledger.token -cne $held.Token) { throw 'slot import ledger does not match this lease' }
      Update-SlotImport $dir $repo $D $B $ledger
    } finally { $lock.Dispose() }
    if ($B -in 'complete', 'checkpoint') { Invoke-DiskProgress after_import }
  }
  'attemptimport' {
    if ($B -notin 'begin', 'complete', 'resume', 'checkpoint') { throw 'unknown attempt import phase' }
    $attempt = [IO.Path]::GetFullPath($A).TrimEnd('\', '/')
    if ($problem = Get-AttemptProblem $attempt) { throw $problem }
    Assert-NoLinks $attempt
    $attemptDir = Get-Item -LiteralPath $attempt -Force
    if ($attemptDir.Name -cnotmatch '\Aout_\d{8}_\d{6}_\d+\z') { return }
    $jobHome = $attemptDir.Parent
    if (-not (Test-PlainDir $jobHome) -or $jobHome.Name -ieq 'slots') { return }
    if ((Test-Path -LiteralPath (Join-Path $attempt 'slot.txt')) -or
        (Test-Path -LiteralPath (Join-Path $attempt 'slots.txt'))) { return }
    $checkoutsFile = Join-Path $attempt 'checkouts.txt'
    Assert-NoLinks $checkoutsFile
    if (-not (Test-Path -LiteralPath $checkoutsFile -PathType Leaf)) { return }
    $project = [IO.Path]::GetFullPath($C).TrimEnd('\', '/')
    $repo = Split-Path -Parent $project
    $checkoutName = Split-Path -Leaf $repo
    if ((Split-Path -Leaf $project) -ine 'godot' -or (Split-Path -Parent $repo) -ine $attempt -or
        $checkoutName -cnotmatch '\A[A-Za-z0-9_-]{1,40}\z') { return }
    Assert-NoLinks $project
    if (-not (Test-PlainDir (Get-Item -LiteralPath $repo -Force -ErrorAction SilentlyContinue)) -or
        -not (Test-PlainDir (Get-Item -LiteralPath $project -Force -ErrorAction SilentlyContinue)) -or
        -not (Test-Path -LiteralPath (Join-Path $project 'project.godot') -PathType Leaf)) { return }
    $pins = @()
    foreach ($line in [IO.File]::ReadAllLines($checkoutsFile)) {
      if ($line -imatch '\A([A-Za-z0-9_-]{1,40}) ([0-9a-f]{40})\z' -and $Matches[1] -ceq $checkoutName) {
        $pins += $Matches[2].ToLowerInvariant()
      }
    }
    $uniquePins = @($pins | Select-Object -Unique)
    if ($uniquePins.Count -ne 1) { return }
    $repoGitDir = (Run-Git -C $repo rev-parse --git-dir) | Select-Object -Last 1
    $head = (Run-Git -C $repo rev-parse HEAD) | Select-Object -Last 1
    if ($repoGitDir -cne '.git' -or $head -cne $uniquePins[0]) { return }
    Update-AttemptImport $jobHome $attempt $checkoutName $repo $D $B
    if ($B -in 'complete', 'checkpoint') { Invoke-DiskProgress after_import }
  }
  'slotdropcache' {
    $held = Get-HeldSlot ([IO.Path]::GetFullPath($A).TrimEnd('\', '/'))
    if (-not $held -or (Join-Path $held.Dir 'repo') -ne $B -or
        (Split-Path -Leaf $held.Dir) -notin (Get-SlotNames gpu)) { throw 'no matching GPU slot lease for import cache removal' }
    Assert-SlotDir $held.Dir
    if (Test-SlotHold $held.Dir) { throw 'slot held: import cache kept' }
    $cache = Join-Path $B 'godot/.godot'
    if (Test-Path -LiteralPath $cache) {
      if (-not (Test-PlainDir (Get-Item -LiteralPath $cache -Force))) { throw "$cache is not a plain folder" }
      Assert-NoLinks $cache
      $gone = Remove-Owned $cache -InPlace
      Write-Output ("import cache removed below the disk floor ({0:N1} GB): {1}" -f ($gone / 1GB), $cache)
    }
  }
  'slotcheck' {
    # Read only (issue 1662, the PC daemon): the live proof that this attempt still holds its slot (Test-SlotHeld: the
    # holder process with its start time, owner.txt naming the token, the lease file locked now). Prints
    # "held <slot>|<token>"; fails otherwise.
    $h = Get-HeldSlot ([IO.Path]::GetFullPath($A).TrimEnd('\', '/'))
    if (-not $h) { throw "no slot recorded for $A" }
    Write-Output "held $($h.Dir)|$($h.Token)"
  }
  'slotrehabilitate' {
    try { Clear-SlotHold $A ($B -eq 'dry') }
    catch { Write-Output "GPU slot hold kept: $A ($($_.Exception.Message))" }
  }

  'diskcheck' {
    if ($B -notmatch '\A[A-Za-z0-9_-]{1,40}\z') { throw "checkout name not accepted: $B" }
    $attempt = [IO.Path]::GetFullPath($A).TrimEnd('\', '/')
    if (-not $attempt.StartsWith($vt + $sep, [StringComparison]::OrdinalIgnoreCase)) { throw "attempt folder must be under $vt" }
    Assert-CheckoutDiskSpace $attempt $B -Explicit
  }
  'tracked' {
    $changed = @(Run-Git -C $A status --porcelain --untracked-files=no | Where-Object { $_ })
    if ($changed.Count) { $changed | ForEach-Object { Write-Output "tracked change: $_" }; throw "$($changed.Count) tracked file(s) differ from the pin in $A" }
    Write-Output "tracked files match the pin: $A"
  }
  'shipcheck' {
    $res = @{}
    Invoke-ShipCheck (Join-Path $A 'godot') $B $C $res
    Write-Output "ships match their cache: $($res['Matched']) hull(s), $($res['NoGlb']) older entr(ies) with no ship folder listed unchecked; identity in $B"
  }
  'shipsnapshot' {
    New-ShipsSnapshot $A $B $C
  }
  'shipverify' {
    Test-ShipsAgainstSnapshot $A $B $C $D
  }
  'dropships' {
    Remove-ShipsSnapshot $A
  }
  'dropcheckouts' {
    # The tail and, after the Board relays the results, the Board itself: this attempt and the same job's earlier ones,
    # each only once it passed and every result file is on a relay branch (Drop-Attempt).
    $attempt = [IO.Path]::GetFullPath($A).TrimEnd('\', '/')
    $problem = Get-AttemptProblem $attempt
    if ($problem) { Write-Output "checkouts kept: $problem"; break }
    $script:freed = [long]0
    $place = $null
    if ($B -like 'relay/*' -or $B -like 'relay2/*') {
      if ("$B $C" -notmatch ('\A' + $relayPattern + ' [A-Za-z0-9._-]+(?:/[A-Za-z0-9._-]+)*\z') -or "$B $C".Contains('..')) {
        Write-Output "checkouts kept: relay receipt not accepted: $B $C"; break
      }
      $place = @{ Ref = $B; Path = $C; From = 'the given relay place' }
    } elseif ($B) { try { Write-RelayReceipt $attempt $B $C } catch { Write-Output "checkouts kept: $($_.Exception.Message)"; break } }
    # This attempt only (review of PR 1644): earlier attempts of the job are cleared by their own relay waiter or the
    # janitor's relay sweep, which hold the job lease, the issue lock and the keep-list and process checks; an unguarded
    # sibling sweep here could race them.
    Drop-Attempt $attempt $place
    Write-Free $script:freed
  }
  'dropwait' {
    # Issue 1396 (Board, Nov 22): the PC relays an attempt only after its tail, so the tail's dropcheckouts finds no branch,
    # and with a new job name every night no later attempt of the same job clears it (20 checkouts of about 8 GB each in
    # one night). The tail starts this in a hidden window, with the attempt in OJ_DROPWAIT_ATTEMPT (not on its command
    # line, so the janitor's and its own process checks never see it as a user of the job folder). For a passed attempt
    # only, it asks origin (git ls-remote, prompts off, 120 s limit) for the attempt's relay branch every
    # OJ_DROPWAIT_POLL_SECONDS (300). When the branch is there it takes the job lease and the issue lock, runs the
    # janitor's checks (Get-WaitGuard), and runs dropcheckouts' own proof and drop for this attempt only (Drop-Attempt:
    # mirror lock, fresh relay proof, then any earlier unfinished removal, then each checkout, with the checks once more
    # before each rename). Any refusal is tried again: at once when the branch moves, else after a wait that doubles from
    # one poll to an hour. Nothing new starts after OJ_DROPWAIT_SECONDS (43200, 12 hours) and the mirror wait ends there
    # too; only a removal already under way finishes. The janitor's relay sweep covers anything later. dry: one look,
    # the dry proof, no lock, log, fetch or removal.
    $given = if ($A) { $A } else { "$env:OJ_DROPWAIT_ATTEMPT" }
    if (-not $given) { throw 'dropwait needs the attempt folder (argument or OJ_DROPWAIT_ATTEMPT)' }
    $attempt = [IO.Path]::GetFullPath($given).TrimEnd('\', '/')
    $problem = Get-AttemptProblem $attempt
    if ($problem) { Write-Output "checkouts kept: $problem"; break }
    $script:dropDry = $B -eq 'dry'
    if ($B -and -not $script:dropDry) { throw "dropwait takes only dry after the attempt folder, got: $B" }
    $script:freed = [long]0
    $env:GIT_TERMINAL_PROMPT = '0'; $env:GCM_INTERACTIVE = 'never'
    $jobDir = Split-Path -Parent $attempt
    $leaf = Split-Path -Leaf $attempt
    if ($env:OJ_DROPWAIT_LOG -eq '1' -and -not $script:dropDry) {
      # The log sits beside the attempt, named from it; an existing link or folder there is never written through.
      $log = Join-Path $jobDir "dropwait_$leaf.txt"
      $logItem = Get-Item -LiteralPath $log -Force -ErrorAction SilentlyContinue
      if (-not $logItem -or (($logItem -is [IO.FileInfo]) -and -not ($logItem.Attributes -band [IO.FileAttributes]::ReparsePoint))) {
        try { $null = Start-Transcript -LiteralPath $log -Append } catch { }
      }
    }
    if ((Get-AttemptState $attempt) -ne 'PASS') { Write-Output "checkouts kept: $attempt is not a passed attempt; nothing to wait for"; break }
    $place = Get-RelayPlace $attempt (Split-Path -Leaf $jobDir) $leaf
    if (-not $place) { Write-Output "checkouts kept: no relay branch named for $attempt"; break }
    $issueLockPath = ''
    if ((Split-Path -Leaf $jobDir) -match '\Aopus([1-9][0-9]*)') {
      $runTemp = if ($env:PC_RUN_TEMP) { $env:PC_RUN_TEMP } else { [IO.Path]::GetTempPath() }
      $issueLockPath = Join-Path $runTemp "voidsworn-runner-issue-$($Matches[1]).lock"
    }
    $poll = 300; if ("$env:OJ_DROPWAIT_POLL_SECONDS" -match '\A[1-9][0-9]{0,4}\z') { $poll = [int]$env:OJ_DROPWAIT_POLL_SECONDS }
    $limit = 43200; if ("$env:OJ_DROPWAIT_SECONDS" -match '\A[0-9]{1,6}\z') { $limit = [int]$env:OJ_DROPWAIT_SECONDS }
    $script:waitUntil = [DateTime]::UtcNow.AddSeconds($limit)
    Write-Output "waiting for $($place.Ref) on origin (from $($place.From)) to clear $attempt; every $poll s for up to $limit s"
    $seen = ''; $nextTry = [DateTime]::MinValue; $backoff = $poll
    $script:beforeRemove = {
      $w = Get-WaitGuard $attempt
      if ($w) { throw "held back: $w" }
    }
    while ($true) {
      if (-not @(Get-ListedLeft $attempt).Count) { Write-Output "no listed checkout left in $attempt"; break }
      $left = ($script:waitUntil - [DateTime]::UtcNow).TotalSeconds
      if ($left -le 0) { Write-Output "checkouts kept: $attempt still lists checkouts after $limit s; the janitor's relay sweep handles it later"; break }
      $tip = ''
      # A relay query can outlast the pause. Wait here first, and still recheck under the locks before dropping.
      if (-not $script:dropDry -and (Test-Paused)) {
        Write-Output "checkouts kept for now: $attempt (the Board PC pause is active); tried again at the next look"
        $nextTry = [DateTime]::MinValue
      } else {
        # Dec 7 2026: look again each time, so an old relay/ init guess moves to relay2/ once the relay lands there.
        $now2 = Get-RelayPlace $attempt (Split-Path -Leaf $jobDir) $leaf
        if ($now2 -and $now2.Ref -cne $place.Ref) { Write-Output "relay place is now $($now2.Ref) (from $($now2.From))"; $place = $now2; $seen = '' }
        try { $tip = Invoke-LsRemote $place.Ref ([Math]::Min(120, [Math]::Ceiling($left))) }
        catch { Write-Output "relay check failed, tried again later: $($_.Exception.Message)" }
      }
      if ($tip -and ($tip -ne $seen -or [DateTime]::UtcNow -ge $nextTry)) {
        if ($tip -ne $seen) { Write-Output "relay branch $($place.Ref) is on origin at $tip"; $backoff = $poll }
        $seen = $tip
        $lease = $null; $issueLock = $null; $why = ''
        if (-not $script:dropDry) {
          try { $lease = Open-PlainLock (Join-Path $jobDir '.voidsworn-run-active') } catch { $why = "the job folder's lease is held or not a plain file" }
          if (-not $why -and $issueLockPath) {
            try { $issueLock = Open-PlainLock $issueLockPath } catch { $why = "the issue lock $issueLockPath is held or not a plain file" }
          }
        }
        # Checked after the locks are held, so nothing new can claim the folder between the check and the drop.
        if (-not $why) { $why = Get-WaitGuard $attempt }
        try {
          if ($why) { Write-Output "checkouts kept for now: $attempt ($why); tried again at the next look" }
          else { Drop-Attempt $attempt }
        } finally { if ($issueLock) { $issueLock.Dispose() }; if ($lease) { $lease.Dispose() } }
        if ($why) { $nextTry = [DateTime]::MinValue }
        elseif (@(Get-ListedLeft $attempt).Count -and -not $script:dropDry) {
          $nextTry = [DateTime]::UtcNow.AddSeconds($backoff)
          Write-Output "checkouts kept: tried again on this relay in $backoff s, or at once if the branch moves"
          $backoff = [Math]::Min(3600, $backoff * 2)
        }
      }
      if ($script:dropDry) { if (-not $tip) { Write-Output "checkouts kept: $($place.Ref) is not on origin yet (dry: one look)" }; break }
      $left = ($script:waitUntil - [DateTime]::UtcNow).TotalSeconds
      if ($left -le 0) { continue }
      Start-Sleep -Seconds ([Math]::Max(1, [Math]::Min($poll, [Math]::Ceiling($left))))
    }
    if (-not $script:dropDry) { Write-Free $script:freed }
  }
  'dropjobs' {
    # Issue 1396 (Board, Nov 22): the relay always lands after a job's tail, and no session runs dropcheckouts by hand, so
    # the janitor calls this hourly and after jobs. Every PASS attempt <job>\out_* that still lists a
    # checkout gets the same proof as dropcheckouts (origin's relay branch holds every out file byte for byte); anything
    # else is logged as kept. dry (a janitor dry run) removes nothing, finishes no earlier removal and fetches nothing.
    # One job folder per call (A): the janitor takes that folder's lease, issue lock, keep list and process checks
    # first and holds them through this call (Artoo on PR 1592), so this never sweeps folders it was not handed.
    $script:dropDry = $B -eq 'dry'
    if ($B -and -not $script:dropDry) { throw "dropjobs takes only dry after the job folder, got: $B" }
    $script:freed = [long]0
    $one = Get-Item -LiteralPath ([IO.Path]::GetFullPath($A).TrimEnd('\', '/')) -Force -ErrorAction SilentlyContinue
    if (-not $A -or -not (Test-PlainDir $one) -or $one.Name -notmatch '\A[A-Za-z0-9_-]+\z' -or
        -not (Split-Path -Parent $one.FullName).Equals($vt, [StringComparison]::OrdinalIgnoreCase)) { throw "dropjobs needs a job folder voidsworn_test\<job>, got: $A" }
    foreach ($job in @($one)) {
      foreach ($att in @($job.EnumerateDirectories('out_*'))) {
        if (-not (Test-PlainDir $att) -or (Get-AttemptState $att.FullName) -ne 'PASS') { continue }
        $list = Join-Path $att.FullName 'checkouts.txt'
        if (-not (Test-Path -LiteralPath $list -PathType Leaf)) { continue }
        $left = @(Get-ListedLeft $att.FullName)
        if (-not $left.Count) { continue }
        $problem = Get-AttemptProblem $att.FullName
        if ($problem) { Write-Output "checkouts kept: $problem"; continue }
        Drop-Attempt $att.FullName
      }
    }
    if (-not $script:dropDry) {
      Write-Free $script:freed
      Write-Output "relay trim freed bytes: $($script:freed)"
    }
  }
  'relayfind' {
    # Issue 1695 (Board, Nov 22): attempts relayed before PR 1644 under another branch name or folder (board/pc-out-1547c
    # and so on) name no place the proof finds, so their checkouts never clear. For each passed attempt that still lists
    # a checkout and whose own place (Get-RelayPlace) does not prove, with no relay_receipt.txt or relay_branch.txt of its
    # own, this looks through every board/pc-out-* branch in the shared mirror for the folder holding one of its result
    # files, then runs the same byte check as the drop (Test-PlaceProof: every result file at that folder with the same
    # blob, or a listed skip). Only a place that proves is written, as the attempt's relay_found.txt
    # (a new file, never over an existing one; issue 1739: a relay_branch.txt from init does not stop the search). It is only a place to look: the waiter and the janitor's relay sweep prove
    # the bytes again under the mirror lock before any removal. Writes nothing else and removes nothing. <attempt> or all
    # (every voidsworn_test\<job>\out_*); dry writes nothing and fetches nothing; live fetches the mirror once first.
    $live = $B -ne 'dry'
    if ($B -and $live) { throw "relayfind takes only dry after the attempt folder or all, got: $B" }
    if (-not $A) { throw 'relayfind needs an attempt folder voidsworn_test\<job>\out_* or all' }
    $sweep = $A -eq 'all'
    $atts = if ($sweep) {
      @(foreach ($j in @((Get-Item -LiteralPath $vt -Force).EnumerateDirectories())) { if (Test-PlainDir $j) { foreach ($x in @($j.EnumerateDirectories('out_*'))) { $x.FullName } } })
    } else { @([IO.Path]::GetFullPath($A).TrimEnd('\', '/')) }
    $script:dropDry = $true
    if ($live) { Update-Mirror }
    $todo = @()
    foreach ($att in $atts) {
      $problem = Get-AttemptProblem $att
      if ($problem) { Write-Output "relay place not looked for: $problem"; continue }
      if ((Get-AttemptState $att) -ne 'PASS') { if (-not $sweep) { Write-Output "relay place not looked for: $att is not a passed attempt" }; continue }
      if (-not (Test-Path -LiteralPath (Join-Path $att 'checkouts.txt') -PathType Leaf) -or -not @(Get-ListedLeft $att).Count) {
        if (-not $sweep) { Write-Output "relay place not looked for: no listed checkout left in $att" }; continue
      }
      $job = Split-Path -Leaf (Split-Path -Parent $att); $leaf = Split-Path -Leaf $att
      $outs = @((Get-Item -LiteralPath $att -Force).EnumerateDirectories('out_*') | ForEach-Object { $_.FullName })
      $place = Get-RelayPlace $att $job $leaf
      $why = if ($place) { Test-PlaceProof $place $att $outs @('checkout_leftovers') } else { 'no place named' }
      if (-not $why) { Write-Output "relay place already proven: $att ($($place.Ref) $($place.Path), from $($place.From))"; continue }
      $own = @(foreach ($n in 'relay_receipt.txt', 'relay_found.txt') { if (Test-Path -LiteralPath (Join-Path $att $n)) { $n } })
      if ($own.Count) { Write-Output "relay place left alone: $att has its own $($own[0]), which does not prove ($why)"; continue }
      try { $got = Get-ResultWant $att $outs @('checkout_leftovers') } catch { Write-Output "relay place not looked for: $att ($($_.Exception.Message))"; continue }
      if (-not $got.Want.Count) { Write-Output "relay place not looked for: no result files under $att"; continue }
      # One result file of 10 MB or less to search for (a larger one may be left off the relay).
      $anchor = @($got.Want.Keys | Sort-Object | Where-Object { (Get-Item -LiteralPath $got.Files[$_] -Force).Length -le 10000000 } | Select-Object -First 1)
      if (-not $anchor.Count) { Write-Output "relay place not looked for: every result file under $att is over 10 MB"; continue }
      $todo += @{ Attempt = $att; Outs = $outs; Got = $got; Anchor = $anchor[0]; Blob = $got.Want[$anchor[0]]; Why = $why }
    }
    if (-not $todo.Count) { Write-Output 'relay places to look for: none'; break }
    # One pass over the relay branches in the shared mirror: every path that holds one of the searched blobs.
    $blobs = @{}; foreach ($t in $todo) { $blobs[$t.Blob] = @() }
    $refs = @(Run-Git --git-dir $mirror for-each-ref '--format=%(refname:strip=2)' refs/heads/board/ | Where-Object { "$_" -match '\Aboard/pc-out-[A-Za-z0-9._-]+\z' })
    Write-Output "looking through $($refs.Count) relay branch(es) for $($todo.Count) attempt(s)"
    foreach ($ref in $refs) {
      foreach ($l in @(Run-Git --git-dir $mirror -c core.quotepath=false ls-tree -r "refs/heads/$ref")) {
        if ("$l" -match '\A\d+ blob ([0-9a-f]{40})\t(.+)\z' -and $blobs.ContainsKey($Matches[1])) { $blobs[$Matches[1]] += , @{ Ref = $ref; Path = $Matches[2] } }
      }
    }
    foreach ($t in $todo) {
      $att = $t.Attempt; $tail = '/' + $t.Anchor
      $cands = @(foreach ($h in $blobs[$t.Blob]) {
        if (-not $h.Path.EndsWith($tail, [StringComparison]::Ordinal)) { continue }
        $p = $h.Path.Substring(0, $h.Path.Length - $tail.Length)
        if ("$($h.Ref) $p" -notmatch '\Aboard/pc-out-[A-Za-z0-9._-]+ [A-Za-z0-9._-]+(?:/[A-Za-z0-9._-]+)*\z' -or $p.Contains('..')) { continue }
        @{ Ref = $h.Ref; Path = $p; From = 'the relay search' }
      })
      $found = $null; $near = ''
      foreach ($cand in $cands) {
        $w = Test-PlaceProof $cand $att $t.Outs @('checkout_leftovers') $t.Got
        if (-not $w) { $found = $cand; break }
        if (-not $near) { $near = "closest $($cand.Ref) $($cand.Path): $w" }
      }
      if (-not $found) {
        if (-not $near) { $near = "no relay branch holds $($t.Anchor) with its bytes" }
        Write-Output "relay place not found: $att (own place: $($t.Why); $near)"; continue
      }
      $line = "$($found.Ref) $($found.Path)"
      if (-not $live) { Write-Output "relay place would be written: $(Join-Path $att 'relay_found.txt') = $line ($($cands.Count) folder(s) hold $($t.Anchor))"; continue }
      try {
        $fs = [IO.File]::Open((Join-Path $att 'relay_found.txt'), 'CreateNew', 'Write', 'None')
        try { $bytes = [Text.Encoding]::ASCII.GetBytes("$line`r`n"); $fs.Write($bytes, 0, $bytes.Length) } finally { $fs.Dispose() }
        Write-Output "relay place written: $(Join-Path $att 'relay_found.txt') = $line"
      } catch { Write-Output "relay place not written: $att ($($_.Exception.Message))" }
    }
  }
  'dropcache' {
    try {
      $repo = Test-ShipClone ([IO.Path]::GetFullPath($A).TrimEnd('\', '/'))
      $cache = Join-Path (Join-Path $repo 'godot') '.godot'
      # (not $c: PowerShell names are case-blind, and $C is the [string] parameter)
      $cacheDir = Get-Item -LiteralPath $cache -Force -ErrorAction SilentlyContinue
      if ($null -eq $cacheDir) { Write-Output "no import cache in $repo"; break }
      if (-not (Test-PlainDir $cacheDir)) { throw "$cache is not a plain folder" }
      Assert-NoLinks $cache
      $gone = Remove-Owned $cache -InPlace
      Write-Output ("import cache removed after the PASS ({0:N1} GB): {1}; the clone stays for the publish" -f ($gone / 1GB), $cache)
      Write-Free $gone
    } catch { Write-Output "import cache kept: $($_.Exception.Message)" }
  }
  'droprepo' {
    try {
      if ($B -notmatch '\A[0-9a-f]{40}\z') { throw "a commit must be a full 40-character commit, got: $B" }
      if ($C -notmatch '\A[A-Za-z0-9_]+\z') { throw "not a hull code: $C" }
      $jobDir = [IO.Path]::GetFullPath($A).TrimEnd('\', '/')
      if (Test-Path -LiteralPath (Join-Path $jobDir 'repo.removing')) {
        Assert-NoLinks $jobDir
        foreach ($o in @(Complete-Removing $jobDir @('repo'))) { if ($o -is [long]) { Write-Free $o } else { Write-Output $o } }
      }
      $repo = Test-ShipClone $jobDir
      $head = (Run-Git -C $repo rev-parse HEAD) | Select-Object -Last 1
      if ($head -ne $B) { throw "HEAD is $head, not the published commit $B" }
      $script:mirrorLock = Lock-Mirror; $script:relayLock = Lock-RelayMirror; $script:relay2Lock = Lock-RelayMirror -Second
      Assert-Rebuildable $repo
      $export = Join-Path (Join-Path (Join-Path (Join-Path $jobDir 'out') 'recipe') 'export') $C
      if (-not (Test-Path -LiteralPath $export -PathType Container)) { throw "no collected export $export" }
      Write-RelayReceipt (Join-Path $jobDir 'out') $D $Folder
      Assert-Relayed (Join-Path $jobDir 'out') @((Join-Path $jobDir 'out')) @('checkout_leftovers_repo') (Split-Path -Leaf $jobDir) "$(Split-Path -Leaf $jobDir)_out"
      $work = @(Get-KeptWork $repo $null @{} "godot/assets/ships/$C/" $export)
      if (Test-Paused) { throw 'the Board PC pause is active' }
      if ($work.Count) {
        $dest = Join-Path (Join-Path $jobDir 'out') 'checkout_leftovers_repo'
        try { Write-Output (Save-Leftovers $repo $work $dest) }
        catch { throw ("it holds {0} path(s) that are not rebuildable leftovers and could not be saved ({1}), e.g. {2}" -f $work.Count, $_.Exception.Message, (($work | Select-Object -First 5) -join '; ')) }
      }
      $gone = Remove-Owned $repo -Commit $B
      Write-Output ("ship clone removed after the publish ({0:N1} GB): {1}" -f ($gone / 1GB), $repo)
      Write-Free $gone
    } catch { Write-Output "ship clone kept: $($_.Exception.Message)" }
    finally {
      if ($script:relay2Lock) { $script:relay2Lock.Dispose(); $script:relay2Lock = $null }
      if ($script:relayLock) { $script:relayLock.Dispose(); $script:relayLock = $null }
      if ($script:mirrorLock) { $script:mirrorLock.Dispose(); $script:mirrorLock = $null } }
  }
  'survey' {
    # Read only. What the job rules would do with every attempt and ship clone already on the PC (for a Board one-off).
    $total = [long]0
    foreach ($job in @((Get-Item -LiteralPath $vt -Force).EnumerateDirectories())) {
      if (-not (Test-PlainDir $job) -or $job.Name -notmatch '\A[A-Za-z0-9_-]+\z') { continue }
      foreach ($att in @($job.EnumerateDirectories('out_*'))) {
        if (Get-AttemptProblem $att.FullName) { continue }
        $list = Join-Path $att.FullName 'checkouts.txt'
        if (-not (Test-Path -LiteralPath $list -PathType Leaf)) { continue }
        $state = Get-AttemptState $att.FullName; if (-not $state) { $state = 'unfinished' }
        foreach ($line in [IO.File]::ReadAllLines($list)) {
          if ($line -notmatch '\A([A-Za-z0-9_-]{1,40}) ([0-9a-f]{40})\z') { continue }
          $repo = Join-Path $att.FullName $Matches[1]
          if (-not (Test-Path -LiteralPath $repo -PathType Container)) { continue }
          $gb = (Get-TreeBytes $repo) / 1GB; $total += [long]($gb * 1GB)
          Write-Output ("attempt checkout {0:N1} GB {1} {2}" -f $gb, $state, $repo)
        }
      }
      $repo = Join-Path $job.FullName 'repo'
      if ((Test-Path -LiteralPath (Join-Path $repo '.git') -PathType Container)) {
        $gb = (Get-TreeBytes $repo) / 1GB; $total += [long]($gb * 1GB)
        $cache = Join-Path (Join-Path $repo 'godot') '.godot'
        $cgb = 0; if (Test-Path -LiteralPath $cache -PathType Container) { $cgb = (Get-TreeBytes $cache) / 1GB }
        $res = Join-Path (Join-Path $job.FullName 'out') 'result.txt'
        $state = 'no result'
        if (Test-Path -LiteralPath $res -PathType Leaf) { $state = if (Select-String -LiteralPath $res -SimpleMatch 'done PASS' -Quiet) { 'PASS' } else { 'FAILED or unfinished' } }
        Write-Output ("ship clone {0:N1} GB (import cache {1:N1} GB) {2} {3}" -f $gb, $cgb, $state, $repo)
      }
    }
    Write-Output ("survey: {0:N1} GB in job checkouts and ship clones (what removal would free: hard links shared with the mirror or another checkout are not counted); nothing was removed" -f ($total / 1GB))
  }
  'shiprecord' {
    # sha256 of every untracked file the ships step put under godot\gen and godot\assets\ships, as copied
    $ErrorActionPreference = 'Continue'
    $tracked = @{}
    foreach ($l in (& $gitExe -C $A -c core.quotepath=false ls-files 2>$null)) { $tracked["$l"] = $true }
    $ErrorActionPreference = 'Stop'
    $lines = New-Object 'Collections.Generic.List[string]'
    $skipped = 0
    $root = [IO.Path]::GetFullPath($A).TrimEnd('\', '/')
    foreach ($sub in 'gen', 'assets\ships') {
      $dir = Join-Path (Join-Path $root 'godot') $sub.Replace('\', $sep)
      if (-not (Test-Path -LiteralPath $dir -PathType Container)) { continue }
      $pending = New-Object 'Collections.Generic.Stack[IO.DirectoryInfo]'
      $pending.Push((Get-Item -LiteralPath $dir -Force))
      while ($pending.Count) {
        foreach ($e in @($pending.Pop().EnumerateFileSystemInfos())) {
          if ($e.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
          if ($e -is [IO.DirectoryInfo]) { $pending.Push($e); continue }
          $rel = $e.FullName.Substring($root.Length + 1).Replace('\', '/')
          if ($tracked.ContainsKey($rel)) { continue }
          # Only a file the copy brought: the same bytes at the same path in the ships source (Artoo on PR 1498; robocopy
          # skips some files, and a file only in the checkout is never a copy).
          if (-not $C) { $skipped++; continue }
          $from = Get-Item -LiteralPath (Join-Path $C ($rel.Substring(6).Replace('/', $sep))) -Force -ErrorAction SilentlyContinue
          if ($from -isnot [IO.FileInfo] -or ($from.Attributes -band [IO.FileAttributes]::ReparsePoint) -or $from.Length -ne $e.Length) { $skipped++; continue }
          $h = Hash $e.FullName
          if ((Hash $from.FullName) -ne $h) { $skipped++; continue }
          $lines.Add(('{0} {1} {2}' -f $h, $e.Length, $rel))
        }
      }
    }
    [IO.File]::WriteAllLines($B, [string[]]$lines)
    Write-Output "ships copy recorded: $($lines.Count) file(s) matching $C in $B; $skipped untracked file(s) there did not match the source and are not recorded"
  }
  'hashes' {
    if ($test) { $realu = $env:PC_TEST_REALU } else { $realu = Join-Path $env:APPDATA 'Godot\app_userdata\Voidsworn' }
    $lines = foreach ($f in 'battle_opts.json', 'board_look.cfg') {
      $p = Join-Path $realu $f
      if (Test-Path -LiteralPath $p) { (Hash $p) + ' ' + $f } else { 'absent ' + $f }
    }
    [IO.File]::WriteAllLines($A, [string[]]$lines)
  }
}
