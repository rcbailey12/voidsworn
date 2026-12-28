@echo off & setlocal EnableExtensions DisableDelayedExpansion & set "VS_SELF=%~f0"
rem R604: only Ryan runs this, once. It makes the cloud bake accounts, no VM, and then signs its own Google sign-in out.
powershell -NoProfile -ExecutionPolicy Bypass -Command "$source=[IO.File]::ReadAllText($env:VS_SELF); & ([scriptblock]::Create(($source -split '(?m)^:powershell\r?$', 2)[1]))"
if "%ERRORLEVEL%"=="0" (pause & exit /b 0) else (echo Setup stopped. Send a picture of this window to the Board.& pause & exit /b 1)
:powershell
$ErrorActionPreference = 'Stop'; $state = (New-Item -ItemType Directory -Force "$env:USERPROFILE\.config\voidsworn").FullName  # outside the repo, like the key
if (Test-Path "$state\gcp_bake_config.json") { Remove-Item "$state\gcp_bake_config.json" }  # no launch until this run ends well. The next file is never reset
if (-not (Test-Path "$state\gcp_spend_ledger.json")) { [IO.File]::WriteAllText("$state\gcp_spend_ledger.json", '[]') }
$project = Read-Host 'Google Cloud project ID (press Enter for embers-517219)'; if (-not $project) { $project = 'embers-517219' }
if ((Read-Host "Agents will be able to see and create VMs anywhere in $project. Type yes if that project is only for these bakes") -ne 'yes') { throw 'Make a Google Cloud project just for the bakes, then run this file again with its ID.' }
$bucket = "gs://$project-vs-bakes"; $mail = "@$project.iam.gserviceaccount.com"; $launcher = "vs-bake-launcher$mail"; $env:CLOUDSDK_CONFIG = "$state\gcloud"  # its own sign-ins, so any other Google Cloud account on this PC stays as it is
function Save-Json($name, $value) { [IO.File]::WriteAllText("$state\$name", (ConvertTo-Json $value -Depth 5)) }; function Test-Cloud { $ErrorActionPreference = 'Continue'; & $gcloud @args *> $null; $LASTEXITCODE -eq 0 }
function Invoke-Cloud { foreach ($try in 1..6) { & $gcloud @args; if ($LASTEXITCODE -eq 0) { return }; Start-Sleep 10 }; throw "Google refused: gcloud $args" }
$env:Path += ";$env:LOCALAPPDATA\Google\Cloud SDK\google-cloud-sdk\bin;${env:ProgramFiles(x86)}\Google\Cloud SDK\google-cloud-sdk\bin"
if (-not (Get-Command gcloud.cmd -ErrorAction SilentlyContinue)) { winget install --id Google.CloudSDK --exact --source winget --accept-package-agreements --accept-source-agreements }; $gcloud = (Get-Command gcloud.cmd).Source
try {
  Write-Host '1 of 4. Your browser opens. Sign in with the Google account that owns the project.'; & $gcloud auth login
  if ($LASTEXITCODE -ne 0) { throw 'The sign-in did not finish.' }; $owner = '--all'  # everyone signed in here, until the name is known
  $found = & $gcloud config get-value account; if ($LASTEXITCODE -ne 0 -or -not $found) { throw 'Google did not say which account signed in.' }; $owner = $found
  Write-Host '2 of 4. Turning on three Google services and making a private bucket that empties itself after 7 days.'
  $env:CLOUDSDK_CORE_DISABLE_PROMPTS = '1'; $env:CLOUDSDK_CORE_PROJECT = $project; Invoke-Cloud services enable compute.googleapis.com storage.googleapis.com iam.googleapis.com
  if ($others = Invoke-Cloud compute instances list '--format=value(name)' | Where-Object { $_ -notlike 'vs-bake-*' }) { throw "$project has other VMs: $others. Use a project that is only for the bakes." }
  if (-not (Test-Cloud storage buckets describe $bucket)) { Invoke-Cloud storage buckets create $bucket '--location=us-central1' '--soft-delete-duration=0' }
  Save-Json 'gcp_bucket_rule.json' @{ rule = @(@{ action = @{ type = 'Delete' }; condition = @{ age = 7 } }) }; Invoke-Cloud storage buckets update $bucket "--lifecycle-file=$state\gcp_bucket_rule.json" '--uniform-bucket-level-access' '--public-access-prevention'
  Write-Host '3 of 4. Making two small accounts. They open only that bucket and delete only VMs named vs-bake-.'
  Save-Json 'gcp_vs_bake_only.json' @{ title = 'vs-bake-only'; expression = "resource.type != 'compute.googleapis.com/Instance' || resource.name.extract('/instances/{name}').startsWith('vs-bake-')" }
  $delete = 'compute.instances.get,compute.instances.delete,compute.zoneOperations.get'; $create = '.create.list.setLabels.setMetadata.setServiceAccount.getSerialPortOutput' -replace '\.', ',compute.instances.'  # Google grants list and create on the whole project
  $roles = @{ 'vs-bake-vm' = 'vsBakeVm', $delete; 'vs-bake-launcher' = 'vsBakeLauncher', "$delete$create,compute.disks.create,compute.subnetworks.use,compute.subnetworks.useExternalIp,compute.projects.get,compute.zones.get" }
  foreach ($name in $roles.Keys) {
    $role, $allowed = $roles[$name]; if (-not (Test-Cloud iam service-accounts describe "$name$mail")) { Invoke-Cloud iam service-accounts create $name }
    Invoke-Cloud iam roles $(if (Test-Cloud iam roles describe $role "--project=$project") { 'update' } else { 'create' }) $role "--project=$project" "--permissions=$allowed" '--stage=GA'
    Invoke-Cloud projects add-iam-policy-binding $project "--member=serviceAccount:$name$mail" "--role=projects/$project/roles/$role" "--condition-from-file=$state\gcp_vs_bake_only.json" '--format=none'
    Invoke-Cloud storage buckets add-iam-policy-binding $bucket "--member=serviceAccount:$name$mail" '--role=roles/storage.objectUser' '--format=none'
  }
  Invoke-Cloud iam service-accounts add-iam-policy-binding "vs-bake-vm$mail" "--member=serviceAccount:$launcher" '--role=roles/iam.serviceAccountUser' '--format=none'
  if (-not (Test-Path "$state\gcp_launcher_key.json")) { Invoke-Cloud iam service-accounts keys create "$state\gcp_launcher_key.json" "--iam-account=$launcher" }; Invoke-Cloud auth activate-service-account $launcher "--key-file=$state\gcp_launcher_key.json"
} finally {
  Write-Host '4 of 4. Signing out the account from step 1, so no agent can use it.'; if ($owner) { & $gcloud auth revoke $owner }
  if ($owner -and $LASTEXITCODE -ne 0) { throw "Google did not sign the account out ($owner). Run this file again with that account before any agent works." }
}
$left = & $gcloud auth list '--format=value(account)'; if ($LASTEXITCODE -ne 0 -or "$left" -ne $launcher) { throw "Only $launcher may stay signed in here, and Google lists: $left. Run this file again with the other account before any agent works." }
Save-Json 'gcp_bake_config.json' @{ project = $project; bucket = $bucket; launcher = $launcher; vm = "vs-bake-vm$mail"; gcloud = $gcloud }  # the launcher waits for this
Write-Host "PASS. Two last steps, in tools\colab\README.md: https://console.cloud.google.com/iam-admin/quotas?project=$project and https://console.cloud.google.com/billing/budgets"
