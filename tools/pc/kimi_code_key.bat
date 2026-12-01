@echo off
setlocal EnableExtensions DisableDelayedExpansion
powershell -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "%~dp0key_prompt_guard.ps1" "%~f0" >nul 2>&1 || (echo Open this key setup from the PC root with a console. & exit /b 1)
title Save your Kimi Code key
echo.
echo  Saves your Kimi Code plan key on this PC as a user setting (never in a file).
echo  Get it at https://www.kimi.com/code/console  (a key made there, not on platform.moonshot.ai).
echo  To paste: right-click in this window, then press Enter.
echo.
powershell -NoProfile -Command "$ErrorActionPreference = 'Stop'; try { $s = Read-Host -AsSecureString '  Kimi Code key (hidden)'; if ($s.Length -eq 0) { exit 1 }; $b = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($s); try { $key = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($b); [Environment]::SetEnvironmentVariable('KIMI_CODE_API_KEY', $key, 'User') } finally { $key = $null; [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($b) } } catch { exit 1 }; exit 0"
if errorlevel 1 (echo  Nothing saved. Check your paste and try again. & pause & exit /b 1)
echo.
echo  Saved. You can close this window. Claude takes it from here.
pause
exit /b 0
