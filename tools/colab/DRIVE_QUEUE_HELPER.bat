@echo off
setlocal EnableExtensions DisableDelayedExpansion
set "PY=%LOCALAPPDATA%\Programs\Python\Python312\python.exe"
if not exist "%PY%" set "PY=python"
if not "%~1"=="" goto :cli
set "DRV="
for %%L in (D E F G H I J K L M N O P Q R S T U V W X Y Z) do if not defined DRV if exist "%%L:\My Drive\voidsworn_queue\" set "DRV=%%L:\My Drive"
if not defined DRV for %%L in (D E F G H I J K L M N O P Q R S T U V W X Y Z) do if not defined DRV if exist "%%L:\My Drive\voidsworn_bakes\" set "DRV=%%L:\My Drive"
if not defined DRV for %%L in (D E F G H I J K L M N O P Q R S T U V W X Y Z) do if not defined DRV if exist "%%L:\My Drive\" set "DRV=%%L:\My Drive"
if not defined DRV if exist "%USERPROFILE%\Google Drive\My Drive\" set "DRV=%USERPROFILE%\Google Drive\My Drive"
if not defined DRV set /p "DRV=Enter My Drive path (e.g. G:\My Drive): "
if defined DRV if "%DRV:~-1%"=="\" set "DRV=%DRV:~0,-1%"
echo Drive root: %DRV% & echo [1] Queue status  [2] Enqueue job  [3] Pull finished bakes & set /p "ACT=Choose 1, 2, or 3: "
if "%ACT%"=="1" ( "%PY%" -I -B "%~dp0colab_queue.py" --drive-root "%DRV%" --status ) else if "%ACT%"=="2" ( call :enqueue ) else if "%ACT%"=="3" ( "%PY%" -I -B "%~dp0colab_queue.py" --drive-root "%DRV%" --pull ) else ( echo Cancelled. & exit /b 0 )
set "RC=%ERRORLEVEL%"
if not "%RC%"=="0" echo Command failed (%RC%).
pause & exit /b %RC%
:enqueue
set /p "JID=Job ID: " & set /p "FAC=Faction [all]: " & set /p "SHP=Ships (blank=all): " & set /p "PUR=Purpose [review]: "
(if not defined FAC set "FAC=all") & (if not defined PUR set "PUR=review")
"%PY%" -I -B "%~dp0colab_queue.py" --drive-root "%DRV%" --enqueue --job-id "%JID%" --faction "%FAC%" --ships "%SHP%" --purpose "%PUR%" & exit /b
:cli
"%PY%" -I -B "%~dp0colab_queue.py" %*
