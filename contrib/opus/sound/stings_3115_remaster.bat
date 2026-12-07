@echo off
setlocal enableextensions disabledelayedexpansion
rem Issue 3115 run 1 remaster: the 12 sting takes again through sting_master.py with the 32 Hz high-pass and the gentle
rem limiter (Neon ear review of PR 3117: defeat t2 sat at -18.7 LUFS behind one sub-bass drum hit). No ElevenLabs call,
rem no credits. CPU only, under a minute.
rem Fails unless all 12 take ids (victory, champion, lose t1 to t4) are found once each and mastered (Artoo, PR 3117).
rem   stings_3115_remaster.bat <folder with the raw take mp3s> [output folder]
rem The raw folder is the stings_3115.bat --live output folder (or a copy of relay pc-out-stings3115 stings_3115_r1_83855e72).
rem Output (default voidsworn_test\stings_3115_r2) must sit under voidsworn_test: page\*.mp3 (listening), game\*.ogg
rem (game format) and report.json. Writes nothing else and deletes nothing. Relay the output to voidsworn-relay
rem pc-out-stings3115r2. Python: Blender's bundled python (it has numpy), else BPY or python_path.txt if that has numpy.
rem ffmpeg: FFMPEG, then PATH, then the winget Gyan.FFmpeg install.
set "V=%USERPROFILE%\Downloads\voidsworn_test"
set "ROOT=%~dp0..\..\.."
set "MASTER=%ROOT%\contrib\opus\tools\sound\sting_master.py"
set "SRC=%~1"
set "OUT=%~2"
if "%SRC%"=="" goto :usage
if not exist "%SRC%\" (echo stings remaster: FAILED, no raw folder %SRC% & exit /b 2)
if "%OUT%"=="" set "OUT=%V%\stings_3115_r2"
for %%I in ("%OUT%") do set "OUT=%%~fI"
powershell -NoProfile -Command "$o = [IO.Path]::GetFullPath($env:OUT).TrimEnd('\') + '\'; $v = [IO.Path]::GetFullPath($env:V).TrimEnd('\') + '\'; if (($o -eq $v) -or -not $o.StartsWith($v, [StringComparison]::OrdinalIgnoreCase)) { exit 1 }"
if errorlevel 1 (echo stings remaster: FAILED, output must be a folder under %V% & exit /b 2)
if not exist "%MASTER%" (echo stings remaster: FAILED, no %MASTER% & exit /b 1)

if not defined BPY set "BPY=%V%\blender\blender-4.5.14-windows-x64\4.5\python\bin\python.exe"
set "PY="
if exist "%BPY%" set "PY=%BPY%"
if not defined PY if exist "%V%\python_path.txt" set /p PY=<"%V%\python_path.txt"
if not defined PY (echo stings remaster: FAILED, no python with numpy found & exit /b 1)
"%PY%" -c "import numpy" > nul 2>&1
if errorlevel 1 (echo stings remaster: FAILED, %PY% has no numpy & exit /b 1)

if defined FFMPEG if exist "%FFMPEG%" goto :ff_ok
set "FFMPEG="
for /f "delims=" %%F in ('where ffmpeg 2^>nul') do if not defined FFMPEG set "FFMPEG=%%F"
if defined FFMPEG goto :ff_ok
for /f "delims=" %%F in ('dir /s /b "%LOCALAPPDATA%\Microsoft\WinGet\Packages\ffmpeg.exe" 2^>nul ^| findstr /i "Gyan.FFmpeg"') do if not defined FFMPEG set "FFMPEG=%%F"
if not defined FFMPEG (echo stings remaster: FAILED, no ffmpeg found & exit /b 1)
:ff_ok

if not exist "%OUT%" mkdir "%OUT%"
echo stings remaster %DATE% %TIME% > "%OUT%\log_remaster.txt"
echo python %PY% >> "%OUT%\log_remaster.txt"
echo ffmpeg %FFMPEG% >> "%OUT%\log_remaster.txt"
set "PYTHONDONTWRITEBYTECODE=1"
"%PY%" -I "%MASTER%" "%SRC%" "%OUT%" --require-all >> "%OUT%\log_remaster.txt" 2>&1
set "RC=%errorlevel%"
type "%OUT%\log_remaster.txt"
if not "%RC%"=="0" (echo stings remaster: FAILED, exit %RC%, see %OUT%\log_remaster.txt & exit /b %RC%)
echo stings remaster: done, %OUT%\page has the mp3s
exit /b 0

:usage
echo Usage: stings_3115_remaster.bat raw-mp3-folder [output-folder under voidsworn_test]
exit /b 2
