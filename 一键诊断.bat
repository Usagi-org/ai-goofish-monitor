@echo off
chcp 65001 >nul
setlocal
pushd "%~dp0"

powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\windows\doctor.ps1" %*
set "RC=%ERRORLEVEL%"

popd
echo.
echo Press any key to close this window...
pause >nul
endlocal & exit /b %RC%