$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

$Root = Split-Path -Parent $MyInvocation.MyCommand.Path
Set-Location $Root

$SystemPython = (Get-Command python -ErrorAction Stop).Source
$Npm = (Get-Command npm -ErrorAction Stop).Source
$VenvPython = Join-Path $Root '.venv-build\Scripts\python.exe'

Write-Host '[1/6] Building frontend...'
if (-not (Test-Path 'web-ui\node_modules')) {
    & $Npm ci --prefix 'web-ui'
    if ($LASTEXITCODE -ne 0) { throw 'npm ci failed.' }
}
& $Npm run build --prefix 'web-ui'
if ($LASTEXITCODE -ne 0) { throw 'Frontend build failed.' }

Write-Host '[2/6] Preparing isolated build environment (.venv-build)...'
if (-not (Test-Path $VenvPython)) {
    & $SystemPython -m venv (Join-Path $Root '.venv-build')
    if ($LASTEXITCODE -ne 0) { throw 'Failed to create the isolated build virtualenv.' }
}
& $VenvPython -m pip install --upgrade pip --quiet
& $VenvPython -m pip install -r requirements-runtime.txt pyinstaller
if ($LASTEXITCODE -ne 0) { throw 'Python dependency installation failed.' }

Write-Host '[3/6] Installing bundled Playwright Chromium...'
$env:PLAYWRIGHT_BROWSERS_PATH = Join-Path $Root 'build\playwright-browsers'
& $VenvPython -m playwright install chromium
if ($LASTEXITCODE -ne 0) { throw 'Playwright Chromium installation failed.' }

Write-Host '[4/6] Packaging desktop application...'
if (Test-Path 'release') { Remove-Item 'release' -Recurse -Force }
& $VenvPython -m PyInstaller --noconfirm --clean --distpath 'release' --workpath 'build\pyinstaller' 'desktop.spec'
if ($LASTEXITCODE -ne 0) { throw 'PyInstaller packaging failed.' }

Write-Host '[5/6] Adding Chromium runtime and launch helpers...'
$AppDir = Join-Path $Root 'release\XianyuMonitor'
if (-not (Test-Path $AppDir)) { throw "Expected app directory not found: $AppDir" }
$ExeName = 'XianyuMonitor.exe'

$BrowserDir = Join-Path $AppDir 'ms-playwright'
New-Item -ItemType Directory -Force -Path $BrowserDir | Out-Null
$InstalledBrowserDir = Join-Path $Root 'build\playwright-browsers'
if (Test-Path $InstalledBrowserDir) {
    Copy-Item -Path (Join-Path $InstalledBrowserDir '*') -Destination $BrowserDir -Recurse -Force
}

$launchLines = @(
    '@echo off',
    'setlocal',
    'cd /d "%~dp0"',
    'set PLAYWRIGHT_BROWSERS_PATH=%~dp0ms-playwright',
    'start "" "%~dp0XianyuMonitor.exe"'
)
Set-Content -Value $launchLines -Encoding Ascii (Join-Path $AppDir 'StartMonitor.bat')

$debugLines = @(
    '@echo off',
    'setlocal',
    'set PLAYWRIGHT_BROWSERS_PATH=%~dp0ms-playwright',
    '"%~dp0XianyuMonitor.exe"',
    'pause'
)
Set-Content -Value $debugLines -Encoding Ascii (Join-Path $AppDir 'StartMonitor-debug.bat')

$helpLines = @(
    'Xianyu Monitor - Desktop Edition',
    '',
    '1. Double-click StartMonitor.bat (or XianyuMonitor.exe).',
    '2. Your browser opens http://127.0.0.1:8000 automatically.',
    '3. Default login: admin / admin123 - change it after first login.',
    '4. Open Settings -> AI Model to pick a provider and paste your own API key.',
    '   The key is stored only on this machine in %LOCALAPPDATA%\AiGoofishMonitor\.env',
    '5. To configure Xianyu login state, use Accounts and the Chrome extension JSON.',
    '6. Close the console window to stop the local service.',
    '',
    'Included: Python backend, built web UI and Playwright Chromium.',
    'Not required: Python, Node.js, Chrome.'
)
Set-Content -Value $helpLines -Encoding UTF8 (Join-Path $AppDir 'README.txt')

Write-Host '[6/6] Done.'
$files = Get-ChildItem $AppDir -Recurse -File
$sizeMb = [math]::Round((($files | Measure-Object -Property Length -Sum).Sum / 1MB), 1)
Write-Host "Desktop package: $AppDir ($sizeMb MB, $($files.Count) files)"
