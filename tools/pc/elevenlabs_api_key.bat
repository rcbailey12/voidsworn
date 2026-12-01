@echo off
setlocal EnableExtensions DisableDelayedExpansion
powershell -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "%~dp0key_prompt_guard.ps1" "%~f0" >nul 2>&1 || (echo Open this key setup from the PC root with a console. & exit /b 1)
rem Issue 1585 (Artoo and Neon on PR 1577): the key is typed into a hidden PowerShell prompt and saved as a Windows
rem user setting by that same PowerShell process. It is never shown, never put on a command line, never in a file.
rem   ELEVENLABS_API_KEY.bat            Ryan's normal use: paste the key, press Enter.
title Save your ElevenLabs API key for the sound jobs
  echo.
  echo  Saves the API key from elevenlabs.io ^(Settings, API keys^) for the sound jobs on this PC,
  echo  as a user setting named VOIDSWORN_ELEVENLABS_API_KEY. Typing stays hidden.
  echo  Tip: when you make the key, allow only Sound Effects and Music, and set a credit cap.
  echo  To paste: RIGHT-CLICK in this window ^(Ctrl+V does not work here^), then press Enter.
  echo.
powershell -NoProfile -ExecutionPolicy Bypass -Command "& { $n = 'VOIDSWORN_ELEVENLABS_API_KEY'; $save = { param($sec, $name) $b = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($sec); try { $v = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($b).Trim(); if ($v.Length -lt 20) { $v = $null; return $false }; [Environment]::SetEnvironmentVariable($name, $v, 'User'); $v = $null; return $true } finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($b) } }; $s = Read-Host '  ElevenLabs API key (hidden)' -AsSecureString; if ($s.Length -eq 0) { Write-Host '  Nothing pasted, nothing saved.'; exit 1 }; if (-not (& $save $s $n)) { Write-Host ''; Write-Host '  The paste did not take, nothing saved. Ctrl+V does not work here.'; Write-Host '  Run this again, RIGHT-CLICK in the window to paste, then press Enter.'; exit 1 }; Write-Host '  Saved. You can close this window. The Board takes it from here.'; exit 0 }"
set "RC=%ERRORLEVEL%"
pause
exit /b %RC%
