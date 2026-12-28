@echo off
rem R604: only Ryan runs this, once. It makes the cloud bake accounts, no VM, and then signs its own Google sign-in out.
setlocal EnableExtensions DisableDelayedExpansion & set "VS_SELF=%~f0"
powershell -NoProfile -ExecutionPolicy Bypass -Command "$source=[IO.File]::ReadAllText($env:VS_SELF); & ([scriptblock]::Create(($source -split '(?m)^:powershell\r?$', 2)[1]))"
if not "%ERRORLEVEL%"=="0" (echo Setup stopped. Send a picture of this window to the Board.& pause & exit /b 1)
pause & exit /b 0
:powershell
$project = Read-Host 'Google Cloud project ID (press Enter for embers-517219)'; if (-not $project) { $project = 'embers-517219' }
$bucket = "gs://$project-vs-bakes"; $mail = "@$project.iam.gserviceaccount.com"; $launcher = "vs-bake-launcher$mail"
$state = (New-Item -ItemType Directory -Force "$env:USERPROFILE\.config\voidsworn").FullName  # outside the repo, like the key
$env:CLOUDSDK_CONFIG = "$state\gcloud"  # its own sign-ins, so any other Google Cloud account on this PC stays as it is
function Save-Json($name, $value) { [IO.File]::WriteAllText("$state\$name", (ConvertTo-Json $value -Depth 5)) }
function Test-Cloud { $ErrorActionPreference = 'Continue'; & $gcloud @args *> $null; $LASTEXITCODE -eq 0 }
function Invoke-Cloud { foreach ($try in 1..6) { & $gcloud @args; if ($LASTEXITCODE -eq 0) { return }; Start-Sleep 10 }; throw "Google refused: gcloud $args" }
$ErrorActionPreference = 'Stop'; $env:Path += ";$env:LOCALAPPDATA\Google\Cloud SDK\google-cloud-sdk\bin;${env:ProgramFiles(x86)}\Google\Cloud SDK\google-cloud-sdk\bin"
if (-not (Get-Command gcloud.cmd -ErrorAction SilentlyContinue)) { winget install --id Google.CloudSDK --exact --source winget --accept-package-agreements --accept-source-agreements }
$gcloud = (Get-Command gcloud.cmd).Source
try {
  Write-Host '1 of 4. Your browser opens. Sign in with the Google account that owns the project.'
  & $gcloud auth login; if ($LASTEXITCODE -ne 0) { throw 'The sign-in did not finish.' }; $owner = & $gcloud config get-value account
  $env:CLOUDSDK_CORE_DISABLE_PROMPTS = '1'; $env:CLOUDSDK_CORE_PROJECT = $project
  Write-Host '2 of 4. Turning on three Google services and making a private bucket that empties itself after 7 days.'; Invoke-Cloud services enable compute.googleapis.com storage.googleapis.com iam.googleapis.com
  Save-Json 'gcp_bucket_rule.json' @{ rule = @(@{ action = @{ type = 'Delete' }; condition = @{ age = 7 } }) }
  if (-not (Test-Cloud storage buckets describe $bucket)) { Invoke-Cloud storage buckets create $bucket '--location=us-central1' '--soft-delete-duration=0' }
  Invoke-Cloud storage buckets update $bucket "--lifecycle-file=$state\gcp_bucket_rule.json" '--uniform-bucket-level-access' '--public-access-prevention'
  Write-Host '3 of 4. Making two small accounts. They reach only that bucket and VMs named vs-bake-.'
  Save-Json 'gcp_vs_bake_only.json' @{ title = 'vs-bake-only'; expression = "resource.type != 'compute.googleapis.com/Instance' || resource.name.extract('/instances/{name}').startsWith('vs-bake-')" }
  $delete = 'compute.instances.get,compute.instances.delete,compute.zoneOperations.get'
  $create = '.create.list.setLabels.setMetadata.setServiceAccount.getSerialPortOutput' -replace '\.', ',compute.instances.'
  $roles = @{ 'vs-bake-vm' = 'vsBakeVm', $delete; 'vs-bake-launcher' = 'vsBakeLauncher', "$delete$create,compute.disks.create,compute.subnetworks.use,compute.subnetworks.useExternalIp,compute.projects.get,compute.zones.get" }
  foreach ($name in $roles.Keys) {
    $role, $allowed = $roles[$name]
    if (-not (Test-Cloud iam service-accounts describe "$name$mail")) { Invoke-Cloud iam service-accounts create $name }
    Invoke-Cloud iam roles $(if (Test-Cloud iam roles describe $role "--project=$project") { 'update' } else { 'create' }) $role "--project=$project" "--permissions=$allowed" '--stage=GA'
    Invoke-Cloud projects add-iam-policy-binding $project "--member=serviceAccount:$name$mail" "--role=projects/$project/roles/$role" "--condition-from-file=$state\gcp_vs_bake_only.json" '--format=none'
    Invoke-Cloud storage buckets add-iam-policy-binding $bucket "--member=serviceAccount:$name$mail" '--role=roles/storage.objectUser' '--format=none'
  }
  Invoke-Cloud iam service-accounts add-iam-policy-binding "vs-bake-vm$mail" "--member=serviceAccount:$launcher" '--role=roles/iam.serviceAccountUser' '--format=none'
  if (-not (Test-Path "$state\gcp_launcher_key.json")) { Invoke-Cloud iam service-accounts keys create "$state\gcp_launcher_key.json" "--iam-account=$launcher" }
  Invoke-Cloud auth activate-service-account $launcher "--key-file=$state\gcp_launcher_key.json"
  if (-not (Test-Path "$state\gcp_spend_ledger.json")) { [IO.File]::WriteAllText("$state\gcp_spend_ledger.json", '[]') }  # never reset
} finally {
  Write-Host '4 of 4. Signing out the account from step 1, so no agent can use it.'; if ($owner) { & $gcloud auth revoke $owner }
}
if ($left = & $gcloud auth list '--format=value(account)' | Where-Object { $_ -and $_ -ne $launcher }) { throw "$left is still signed in here. Run this file again with that account before any agent works." }
Save-Json 'gcp_bake_config.json' @{ project = $project; bucket = $bucket; launcher = $launcher; vm = "vs-bake-vm$mail"; gcloud = $gcloud }  # the launcher waits for this
Write-Host "PASS. Two last steps, in tools\colab\README.md: https://console.cloud.google.com/iam-admin/quotas?project=$project and https://console.cloud.google.com/billing/budgets"
