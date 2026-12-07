# Issue 3230: install the scheduled task that pushes the PC status file every 10 minutes (pc_status.bat from tools_live,
# so a tools refresh takes effect with no reinstall). Same account and launch shape as the janitor task (janitor.ps1).
param([string]$Mode = '')
$ErrorActionPreference = 'Stop'
$name = 'Voidsworn PC Status'
$launch = {
  $ErrorActionPreference = 'Stop'
  $env:GIT_TERMINAL_PROMPT = '0'
  $env:GCM_INTERACTIVE = 'never'
  $live = Join-Path $env:USERPROFILE 'Downloads/voidsworn_test/tools_live'
  $version = (Get-Content -LiteralPath (Join-Path $live 'current.txt') -Raw).Trim()
  if ($version -notmatch '\A[0-9a-f]{12}\z') { throw 'tools_live/current.txt does not name a tools version' }
  & (Join-Path (Join-Path $live $version) 'pc/pc_status.bat')
  exit $LASTEXITCODE
}
$encoded = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($launch.ToString().Trim()))
$execute = Join-Path $PSHOME 'powershell.exe'
$arguments = "-NoProfile -NonInteractive -WindowStyle Hidden -EncodedCommand $encoded"
$user = [Security.Principal.WindowsIdentity]::GetCurrent().Name
$every = New-TimeSpan -Minutes 10
if ($Mode -eq 'dry') {
  Write-Host "Task dry run: $name, every $([Xml.XmlConvert]::ToString($every)), account $user (Interactive, Limited)"
  Write-Host "Action: $execute $arguments"
  exit 0
}
$trigger = New-ScheduledTaskTrigger -Once -At ([DateTime]::Now.AddMinutes(1)) -RepetitionInterval $every
# Ryan's signed-in session, so Git uses its existing credentials for the private relay repo.
$principal = New-ScheduledTaskPrincipal -UserId $user -LogonType Interactive -RunLevel Limited
$settings = New-ScheduledTaskSettingsSet -StartWhenAvailable -MultipleInstances IgnoreNew -ExecutionTimeLimit (New-TimeSpan -Minutes 5)
Register-ScheduledTask -TaskName $name -Action (New-ScheduledTaskAction -Execute $execute -Argument $arguments) `
  -Trigger $trigger -Principal $principal -Settings $settings -Force | Out-Null
Write-Host "Installed ${name}: every 10 minutes it pushes pc_status.json to voidsworn-relay-2 branch pc-status."
