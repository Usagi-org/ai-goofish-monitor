@echo off
chcp 65001 >nul
setlocal
pushd "%~dp0"

powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\windows\deploy.ps1" %*
set "RC=%ERRORLEVEL%"

popd
echo.
if not "%RC%"=="0" (
    echo [!] Deployment did not finish. Please read the messages above and the logs\ folder.
) else (
    echo [OK] Done. The web UI should open in your browser.
)
echo.
echo Press any key to close this window...
pause >nul
endlocal & exit /b %RC%