@echo off
chcp 65001 >nul
setlocal
pushd "%~dp0"

powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\windows\start.ps1" %*
set "RC=%ERRORLEVEL%"

popd
echo.
if not "%RC%"=="0" (
    echo [!] Service did not start. Please read the messages above and the logs\ folder.
    echo.
    echo Press any key to close this window...
    pause >nul
)
endlocal & exit /b %RC%