@echo off
rem Import in a CPU-only watchdog step. Call from an initialized job, with a full-pin LB_IMPORT_KEY.
rem LB_IMPORT_STATE is optional and private to the live checkout lease. Reuse it only if no project inputs changed.
rem A caller that changes project files between legs must clear the state or leave it unset.
setlocal EnableExtensions DisableDelayedExpansion
set "PC_GPU_MODE=none"
set "LB_IMPORT_EXPECTED=%LB_IMPORT_KEY%;%~f1;%JW_GODOT%"
set "LB_IMPORTED="
>> "%JW_ST%" echo [%date% %time%] import start gpu=none %LB_IMPORT_KEY%
if not defined LB_IMPORT_KEY goto import
if not defined LB_IMPORT_STATE goto import
if not exist "%LB_IMPORT_STATE%" goto import
if not exist "%~1\.godot\global_script_class_cache.cfg" goto import
set /p "LB_IMPORTED="<"%LB_IMPORT_STATE%"
if not "%LB_IMPORTED%"=="%LB_IMPORT_EXPECTED%" goto import
> "%~2" echo reused import for %LB_IMPORT_KEY%
>> "%JW_ST%" echo [%date% %time%] import end gpu=none reused %LB_IMPORT_KEY% reimported=0
endlocal & exit /b 0
:import
if defined LB_IMPORT_STATE if exist "%LB_IMPORT_STATE%" del /q "%LB_IMPORT_STATE%"
set "JW_STEP=import %LB_IMPORT_KEY%"
if not defined LB_IMPORT_LIMIT set "LB_IMPORT_LIMIT=1800"
call "%JW%" run %LB_IMPORT_LIMIT% "%JW_GODOT%" --headless --path "%~1" --import > "%~2" 2>&1
set "LB_IMPORT_RC=%ERRORLEVEL%"
if "%LB_IMPORT_RC%"=="0" if defined LB_IMPORT_KEY if defined LB_IMPORT_STATE (
  setlocal EnableDelayedExpansion
  > "!LB_IMPORT_STATE!" echo(!LB_IMPORT_EXPECTED!
  endlocal
)
>> "%JW_ST%" echo [%date% %time%] import end gpu=none exit=%LB_IMPORT_RC% %LB_IMPORT_KEY%
endlocal & set "JW_FAILED=%JW_FAILED%" & set "JW_FAILURE_EXIT=%JW_FAILURE_EXIT%" & set "JW_STOP=%JW_STOP%" & exit /b %LB_IMPORT_RC%
