@echo off
rem PC_GPU_QUEUE=staged 9 8
rem Refs #3878. One local packet, no checkout, export, queue writes or relay.
setlocal EnableExtensions DisableDelayedExpansion
set "VT=%USERPROFILE%\Downloads\voidsworn_test"
set "TLV=%PC_PREPARED_TOOLS_VERSION%"
if not defined TLV if exist "%VT%\tools_live\current.txt" set /p TLV=<"%VT%\tools_live\current.txt"
if not defined TLV exit /b 2
set "HEAD=%VT%\tools_live\%TLV%\pc\jobs\opus_job_head.bat"
if not exist "%HEAD%" exit /b 2
set "OJ_SLOTS=0"
set "OJ_DEFER_RELAY=1"
set "OJ_KEEP_CHECKOUTS=1"
set "JW_CAPTURE_FIRST=1"
call "%HEAD%" init "first10min_3878" "3878" "godot ffmpeg"
if errorlevel 1 exit /b %ERRORLEVEL%

rem CPU coordinator. Each game process gets its own job_wrap run and GPU claim.
set "PC_GPU_MODE="
set "TMO_STEP_OUT=%OJ_OUT%"
set "TMO_IDLE_S=3600"
set "JW_STEP=record and verify shared first ten minutes"
set "JW_EXPECT=%OJ_OUT%\capture_manifest.json"
call "%JW%" run 10800 powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "%JW_TOOLS%\first10min_3878.ps1" > "%OJ_OUT%\packet.log" 2>&1
call "%HEAD%" tail
exit /b %ERRORLEVEL%
