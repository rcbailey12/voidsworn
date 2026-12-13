@echo off
rem PC_GPU_QUEUE=staged 4 8
setlocal EnableExtensions DisableDelayedExpansion
if "%~1"=="" goto usage
if defined CRB_BENCH_HOOK goto bench_hook
if "%~2"=="" goto usage
if not "%~3"=="" goto usage
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dpn0.ps1" -RunFolder "%~f1" -Selection "%~2"
exit /b %ERRORLEVEL%
:bench_hook
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dpn0.ps1" -BenchCheckout "%~f1"
exit /b %ERRORLEVEL%
:usage
echo Usage: %~nx0 "downloaded run folder" faction_or_recipe_ids
exit /b 2
