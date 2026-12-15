@echo off
rem PC_GPU_QUEUE=staged 4 8
setlocal EnableExtensions DisableDelayedExpansion
if "%~1"=="" goto usage
if defined CRB_BENCH_HOOK goto bench_hook
if "%~2"=="" goto usage
if /i "%~1"=="--resume" goto resume
if not "%~6"=="" goto usage
if /i "%~3"=="-RuntimePin" goto runtime
if not "%~4"=="" goto usage
if /i "%~3"=="-RebuildStationDebris" goto debris
if not "%~3"=="" goto usage
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dpn0.ps1" -RunFolder "%~f1" -Selection "%~2"
exit /b %ERRORLEVEL%
:runtime
if "%~4"=="" goto usage
set "CRB_EXTRA="
if /i "%~5"=="-RebuildStationDebris" set "CRB_EXTRA=-RebuildStationDebris"
if not "%~5"=="" if not defined CRB_EXTRA goto usage
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dpn0.ps1" -RunFolder "%~f1" -Selection "%~2" -RuntimePin "%~4" %CRB_EXTRA%
exit /b %ERRORLEVEL%
:debris
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dpn0.ps1" -RunFolder "%~f1" -Selection "%~2" -RebuildStationDebris
exit /b %ERRORLEVEL%
:resume
if not "%~3"=="" goto usage
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dpn0.ps1" -Resume "%~f2"
exit /b %ERRORLEVEL%
:bench_hook
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dpn0.ps1" -BenchCheckout "%~f1"
exit /b %ERRORLEVEL%
:usage
echo Usage: %~nx0 "downloaded run folder" station_or_faction_or_recipe_ids [-RuntimePin SHA] [-RebuildStationDebris]
echo        %~nx0 --resume "failed bench home"
exit /b 2
