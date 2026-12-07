@echo off
rem PC_GPU_QUEUE=solo
rem Refs #1502 run 2. Measures the cost of the RGBA16F battle sky bake against the old RGBA8 one, and draws both.
rem Usage: sky_hdr_ab.bat PIN   (PIN = the PR head commit; it carries the look bench part "sky_hdr")
rem One look bench run on PIN. For two battle skies (nebula_storm, deep_storm) it builds the battle world on the old RGBA8
rem bake (VS_SKY_HDR_BAKE=0) and on the new RGBA16F default, then records a cold sky bake and a warm disk load, the
rem panorama size and the renderer's texture and video memory, and draws full 1920x1080 frames at cameras 26 and 170.
rem The whole job books the GPU alone (solo above): the bake and load times are timing numbers. It is short (4 worlds).
rem Output: %VT%\board\sky_hdr_1502\shots\  (8 frames + summary.json, rgba16f_minus_rgba8 per sky)
setlocal EnableExtensions DisableDelayedExpansion
for %%R in ("%~dp0..\..\..\..") do set "SRC=%%~fR"
set "PIN=%~1"
if not defined PIN (echo FAILED: pass the PR head commit & exit /b 2)
set "VT=%USERPROFILE%\Downloads\voidsworn_test"
set "LB_HOME=%VT%\look_bench_1502_r2"
set "LB_SHIPS=%VT%\build\godot"
set "LB_SHEETS=%LB_HOME%\sheets"
set "LB_TOOL_REF=%PIN%"
set "LB_RUN_NAME="
set "LB_PRE_RUN="
set "LB_MOMENTS="
set "LB_VIDEO="
set "LB_QUIET=1"
set "LB_ARGS=--part sky_hdr"
set "PC_GPU_ISSUE=1502"
rem The bench sets each arm itself; a value left in this shell must not leak into the RGBA16F arm.
set "VS_SKY_HDR_BAKE="
set "SHOTS=%VT%\board\sky_hdr_1502\shots"

pushd "%SRC%" || exit /b 1
call "%SRC%\tools\pc\jobs\look_bench.bat" "%PIN%" none
set "BENCH_RC=%ERRORLEVEL%"
popd
if not "%BENCH_RC%"=="0" (echo FAILED: look bench exit %BENCH_RC%, see "%LB_HOME%\status.txt" & exit /b %BENCH_RC%)

set "RUN="
for /d %%D in ("%LB_HOME%\runs\*") do if exist "%%~fD\sky_hdr\summary.json" set "RUN=%%~fD"
if not defined RUN (echo FAILED: no sky_hdr\summary.json under "%LB_HOME%\runs" & exit /b 1)
if not exist "%SHOTS%" mkdir "%SHOTS%"
copy /y "%RUN%\sky_hdr\*.*" "%SHOTS%\" > nul || (echo FAILED: copy sky_hdr results & exit /b 1)
for %%S in (nebula_storm deep_storm) do for %%A in (rgba8 rgba16f) do for %%C in (26 170) do (
  if not exist "%SHOTS%\%%S_%%A_c%%C.png" (echo FAILED: missing %%S_%%A_c%%C.png & exit /b 1)
)
findstr /c:"\"battle_bound_rgbah\": true" "%SHOTS%\summary.json" > nul || (echo FAILED: no battle bound an RGBA16F sky & exit /b 1)
echo Sky HDR A/B ready in "%SHOTS%" (summary.json has the numbers)
exit /b 0
