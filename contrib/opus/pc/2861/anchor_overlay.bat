@echo off
setlocal EnableExtensions
rem Board-only capture after merge. The look bench owns the PC slot, checkout, imports and watchdog.
set "VT=%USERPROFILE%\Downloads\voidsworn_test"
set "ROOT=%~dp0..\..\..\.."
set "PIN=%~1"
if not defined PIN set "PIN=origin/main"
set "PC_GPU_ISSUE=2861"
set "LB_HOME=%VT%\board_e\issue-2861\anchor_bench"
set "SHOTS=%VT%\board_e\issue-2861\shots"
set "LB_TOOL_REF=%PIN%"
set "LB_MOMENTS="
set "LB_QUIET=1"
set "LB_ARGS=--part anchors --moments res://bench/look_moments_anchors_2861.json --anchor-out "%SHOTS%""
call "%ROOT%\tools\pc\jobs\look_bench.bat" "%PIN%" none
if errorlevel 1 exit /b %ERRORLEVEL%
for %%C in (V16_37 H10_23 C14s_23 I15_11 D21_23 B20_11) do (
  if not exist "%SHOTS%\%%C_anchors.png" (
    echo Missing anchor sheet for %%C in "%SHOTS%"
    exit /b 1
  )
  if not exist "%SHOTS%\%%C_anchors.png.provenance.json" (
    echo Missing anchor sheet provenance for %%C in "%SHOTS%"
    exit /b 1
  )
)
echo Anchor sheets ready in "%SHOTS%"
exit /b 0
