@echo off
rem Overnight Nov 30 2026: the two GPU solo proof jobs, one after the other, call style (the GPU sequencer's pattern).
rem 1. OPUS2357_BENCH5080B.bat: PR 2357 frame bench re-pinned after issue 2336 run 11.
rem 2. OPUS2302_BC7PAIR.bat: Off against BC7 world texture compression, 4K Max, cold and warm.
rem Both bats sit beside this file in Downloads\voidsworn_test. Every Codex lane is paused first (R293). A job that fails
rem does not stop the next one; each logs its own result. Nothing starts while Voidsworn.exe runs (Ryan playing).
setlocal EnableExtensions
set "VT=%USERPROFILE%\Downloads\voidsworn_test"
set "QL=%VT%\queue_log_q_overnight_1130.txt"
tasklist /fi "imagename eq Voidsworn.exe" 2>nul | findstr /i /c:"Voidsworn.exe" > nul
if not errorlevel 1 (>> "%QL%" echo [%date% %time%] not started: Voidsworn.exe is running & exit /b 2)
>> "%QL%" echo [%date% %time%] OPUS2357_BENCH5080B start
call "%VT%\OPUS2357_BENCH5080B.bat"
>> "%QL%" echo [%date% %time%] OPUS2357_BENCH5080B exit %ERRORLEVEL%
tasklist /fi "imagename eq Voidsworn.exe" 2>nul | findstr /i /c:"Voidsworn.exe" > nul
if not errorlevel 1 (>> "%QL%" echo [%date% %time%] BC7PAIR not started: Voidsworn.exe is running & exit /b 2)
>> "%QL%" echo [%date% %time%] OPUS2302_BC7PAIR start
call "%VT%\OPUS2302_BC7PAIR.bat"
>> "%QL%" echo [%date% %time%] OPUS2302_BC7PAIR exit %ERRORLEVEL%
exit /b 0
