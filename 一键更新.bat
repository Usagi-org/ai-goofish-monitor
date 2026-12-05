@echo off
chcp 65001 >nul
setlocal
pushd "%~dp0"

powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\windows\update.ps1" %*
set "RC=%ERRORLEVEL%"

popd
echo.
if not "%RC%"=="0" (
    echo [!] Update did not finish. Please read the messages above.
)
echo Press any key to close this window...
pause >nul
endlocal & exit /b %RC%