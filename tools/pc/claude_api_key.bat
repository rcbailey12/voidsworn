@echo off
setlocal EnableExtensions DisableDelayedExpansion
powershell -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "%~dp0key_prompt_guard.ps1" "%~f0" >nul 2>&1 || (echo Open this key setup from the PC root with a console. & exit /b 1)
title Save your Claude API key for the game runner
echo.
echo  Saves the API key from platform.claude.com (Ryan's Individual Org, the Max plan's $100 a month of credits)
echo  on this PC as a user setting named VOIDSWORN_CLAUDE_API_KEY (never in a file).
echo  It is NOT saved as ANTHROPIC_API_KEY on purpose: that name would switch your own Claude Code to API billing.
echo  To paste: right-click in this window, then press Enter.
echo.
powershell -NoProfile -Command "$ErrorActionPreference = 'Stop'; try { $s = Read-Host -AsSecureString '  Claude API key (hidden)'; if ($s.Length -eq 0) { exit 1 }; $b = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($s); try { $key = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($b); [Environment]::SetEnvironmentVariable('VOIDSWORN_CLAUDE_API_KEY', $key, 'User') } finally { $key = $null; [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($b) } } catch { exit 1 }; exit 0"
if errorlevel 1 (echo  Nothing saved. Check your paste and try again. & pause & exit /b 1)
echo.
echo  Saved. You can close this window. Claude takes it from here.
pause
exit /b 0
