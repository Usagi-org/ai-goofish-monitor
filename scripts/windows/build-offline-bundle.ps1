# =============================================================================
# 闲鱼智能监控系统 - 生成 Windows 离线便携包（作者/维护者使用）
#
# 产物：ai-goofish-monitor-windows-<版本>-<时间>.zip
#   - 项目源码 + 已构建好的前端 dist\
#   - tools\python\  自带 Python 3.12 运行时与全部依赖（目标机器无需装任何环境）
#   - tools\ms-playwright\  可选，自带 Chromium（-WithChromium，用于机器上没有 Chrome/Edge）
#   - 一键部署.bat / 一键启动.bat / 一键停止.bat / 一键更新.bat / 一键诊断.bat
#
# 目标机器只需要：Windows 10/11 x64 + 能解压 zip。双击「一键部署.bat」即可启动。
#
# 用法（在项目根目录）：
#   powershell -ExecutionPolicy Bypass -File scripts\windows\build-offline-bundle.ps1
#   ... -WithChromium           同时打包 Chromium（体积 +150MB，全离线可用）
#   ... -OutDir D:\release      指定输出目录（默认 dist-release\）
#   ... -NoMirror               使用官方源下载
# =============================================================================

[CmdletBinding()]
param(
    [string]$OutDir = '',
    [switch]$WithChromium,
    [switch]$NoMirror,
    [switch]$SkipFrontend,
    [switch]$KeepStaging
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '_common.ps1')
Initialize-ConsoleEnvironment

$Root = Get-ProjectRoot
Resolve-MirrorPreference -NoMirror:$NoMirror
$logPath = Start-DeployLog -Root $Root -Prefix 'bundle'
$script:StepTotal = 6

$pythonVersion = '3.12.10'

function Invoke-Robocopy {
    param([string]$Source, [string]$Destination, [string[]]$ExcludeDirs, [string[]]$ExcludeFiles)
    $args = @($Source, $Destination, '/E', '/R:1', '/W:1', '/NFL', '/NDL', '/NJH', '/NJS', '/NP')
    if ($ExcludeDirs.Count -gt 0) { $args += '/XD'; $args += $ExcludeDirs }
    if ($ExcludeFiles.Count -gt 0) { $args += '/XF'; $args += $ExcludeFiles }
    Add-Log ("robocopy: " + ($args -join ' '))
    $code = Invoke-NativeCommand -FilePath 'robocopy' -Arguments $args -LogPrefix 'robocopy'
    # robocopy 返回 0-7 都算成功（1 表示有文件被复制）
    if ($code -ge 8) { throw "复制项目文件失败（robocopy 返回码 $code）" }
}

function New-BundledPython {
    param([string]$TargetDir, [string]$Version)

    New-DirectoryIfMissing $TargetDir | Out-Null
    $zipName = "python-$Version-embed-amd64.zip"
    $urls = @()
    if ($script:MirrorEnabled) {
        $urls += "https://mirrors.huaweicloud.com/python/$Version/$zipName"
    }
    $urls += "https://www.python.org/ftp/python/$Version/$zipName"

    $zipPath = Join-Path $env:TEMP $zipName
    Invoke-FileDownload -Urls $urls -Destination $zipPath -Label "Python $Version 便携运行时" | Out-Null
    Expand-ZipArchive -ZipPath $zipPath -Destination $TargetDir -Force | Out-Null
    Remove-Item -LiteralPath $zipPath -Force -ErrorAction SilentlyContinue

    $pythonExe = Join-Path $TargetDir 'python.exe'
    if (-not (Test-Path -LiteralPath $pythonExe)) { throw '便携 Python 解压失败：未找到 python.exe' }

    # 打开 site + site-packages，否则 pip 装的包无法 import。
    # ..\.. 指向包内项目根目录：便携版一旦存在 ._pth，cwd 与 PYTHONPATH 都不再生效，
    # 必须显式把项目根加进 sys.path，src 包才能被 import（uvicorn src.app:app 同理）。
    $minor = ($Version -split '\.')[1]
    $pthFile = Join-Path $TargetDir "python3$minor._pth"
    Save-TextFileLines -Path $pthFile -Lines @("python3$minor.zip", '.', 'Lib\site-packages', '..\..', 'import site')
    New-DirectoryIfMissing (Join-Path $TargetDir 'Lib\site-packages') | Out-Null

    # 便携版没有 ensurepip，且 Python 3.12 已移除 distutils，get-pip.py 会失败。
    # 直接把 pip 的 wheel 解压进 site-packages（wheel 本身就是 zip），效果等同安装。
    $sitePackages = Join-Path $TargetDir 'Lib\site-packages'
    $pipInstalled = $false
    foreach ($index in (Get-PipIndexes)) {
        try {
            $baseUri = [uri]($index.TrimEnd('/') + '/pip/')
            $html = (Invoke-WebRequest -Uri $baseUri -UseBasicParsing -TimeoutSec 60).Content
            $candidates = [regex]::Matches($html, 'href="([^"]*?/(pip-[0-9][^"/]*?-py3-none-any\.whl)[^"]*)"') |
                ForEach-Object {
                    $m = [regex]::Match($_.Groups[2].Value, '^pip-(\d+\.\d+(?:\.\d+)?)-py3-none-any\.whl$')
                    if ($m.Success) {
                        [pscustomobject]@{
                            Version = [version]$m.Groups[1].Value
                            Name    = $_.Groups[2].Value
                            Url     = ([uri]::new($baseUri, $_.Groups[1].Value)).AbsoluteUri
                        }
                    }
                }
            $pick = $candidates | Sort-Object Version -Descending | Select-Object -First 1
            if (-not $pick) { continue }

            Write-Info "安装 pip $($pick.Version)（源：$index）"
            $whl = Join-Path $env:TEMP $pick.Name
            Invoke-WebRequest -Uri $pick.Url -OutFile $whl -UseBasicParsing -TimeoutSec 180
            $zipCopy = ($whl -replace '\.whl$', '.zip')
            Copy-Item -LiteralPath $whl -Destination $zipCopy -Force
            Expand-ZipArchive -ZipPath $zipCopy -Destination $sitePackages -Force | Out-Null
            Remove-Item -LiteralPath $whl, $zipCopy -Force -ErrorAction SilentlyContinue
            $pipInstalled = $true
            break
        } catch {
            Write-Warn "从 $index 获取 pip 失败：$($_.Exception.Message)"
        }
    }
    if (-not $pipInstalled) { throw 'pip 引导失败：所有下载源均不可用' }

    $verify = Invoke-NativeCapture -FilePath $pythonExe -Arguments @('-m', 'pip', '--version')
    if ($verify.ExitCode -ne 0) { throw "pip 不可用：$($verify.Output)" }

    return $pythonExe
}

try {
    Write-Head '打包 Windows 离线便携版'
    Write-KeyValue '项目目录' $Root
    Write-KeyValue '日志文件' $logPath

    if (-not $OutDir) { $OutDir = Join-Path $Root 'dist-release' }
    New-DirectoryIfMissing $OutDir | Out-Null

    $stamp = Get-Date -Format 'yyyyMMdd'
    $version = 'dev'
    $git = Get-CommandPath 'git'
    if ($git) {
        $describe = Invoke-NativeCapture -FilePath $git -Arguments @('-C', $Root, 'describe', '--tags', '--always')
        if ($describe.ExitCode -eq 0 -and $describe.Output.Trim()) { $version = $describe.Output.Trim() }
    }
    $bundleName = "ai-goofish-monitor-windows-$version-$stamp"
    $staging = Join-Path $env:TEMP $bundleName
    $zipPath = Join-Path $OutDir "$bundleName.zip"
    Write-KeyValue '包名' (Split-Path -Leaf $zipPath)

    # -------------------------------------------------------------------------
    Write-Step '构建 Web 前端'
    if ($SkipFrontend -and (Test-Path -LiteralPath (Join-Path $Root 'dist\index.html'))) {
        Write-Ok '跳过构建（使用现有 dist\）'
    } else {
        $toolchain = $null
        try { $toolchain = Resolve-NodeToolchain -Root $Root } catch { Write-Warn $_.Exception.Message }
        Invoke-FrontendBuild -Root $Root -Toolchain $toolchain -Force | Out-Null
    }

    # -------------------------------------------------------------------------
    Write-Step '复制项目文件'
    if (Test-Path -LiteralPath $staging) { Remove-Item -LiteralPath $staging -Recurse -Force }
    New-DirectoryIfMissing $staging | Out-Null

    $excludeDirs = @(
        (Join-Path $Root '.git'),
        (Join-Path $Root '.venv'),
        (Join-Path $Root 'node_modules'),
        (Join-Path $Root 'web-ui\node_modules'),
        (Join-Path $Root 'tools'),
        (Join-Path $Root 'dist-release'),
        (Join-Path $Root '.runtime'),
        (Join-Path $Root 'data'),
        (Join-Path $Root 'logs'),
        (Join-Path $Root 'images'),
        (Join-Path $Root 'state'),
        (Join-Path $Root 'jsonl'),
        (Join-Path $Root 'price_history'),
        (Join-Path $Root '__pycache__')
    )
    $excludeFiles = @('.env', 'config.json', 'xianyu_state.json', '*.pyc', '*.log')
    Invoke-Robocopy -Source $Root -Destination $staging -ExcludeDirs $excludeDirs -ExcludeFiles $excludeFiles

    foreach ($d in @('data', 'state', 'logs', 'images', 'jsonl', 'price_history')) {
        New-DirectoryIfMissing (Join-Path $staging $d) | Out-Null
    }
    Write-Ok '项目文件已就位'

    # -------------------------------------------------------------------------
    Write-Step '打包 Python 运行时与依赖'
    $bundlePython = New-BundledPython -TargetDir (Join-Path $staging 'tools\python') -Version $pythonVersion
    Write-Ok "Python $pythonVersion 便携运行时已就位"

    $requirementsFile = Join-Path $Root 'requirements-runtime.txt'
    if (-not (Test-Path -LiteralPath $requirementsFile)) { $requirementsFile = Join-Path $Root 'requirements.txt' }
    $pipOk = $false
    foreach ($index in (Get-PipIndexes)) {
        Write-Info "安装依赖（源：$index）"
        $code = Invoke-NativeCommand -FilePath $bundlePython `
            -Arguments @('-m', 'pip', 'install', '-r', $requirementsFile, '-i', $index, '--no-warn-script-location', '--timeout', '60', '--retries', '3') `
            -LogPrefix 'bundle-pip' -OnLine {
                param($line)
                if ($line -match '^(Collecting|Installing|Successfully|ERROR)') { Write-Host "         $line" -ForegroundColor DarkGray }
            }
        if ($code -eq 0) { $pipOk = $true; break }
        Write-Warn "该源安装失败（返回码 $code），换下一个源"
    }
    if (-not $pipOk) { throw '依赖安装失败，请检查网络或代理' }

    $check = Invoke-NativeCapture -FilePath $bundlePython -Arguments @('-c', "import fastapi, uvicorn, playwright, openai, apscheduler, httpx, PIL, dotenv, pydantic_settings; print('bundle-ok')")
    if ($check.ExitCode -ne 0 -or $check.Output -notmatch 'bundle-ok') {
        throw "打包后的运行时自检失败：$($check.Output)"
    }
    Write-Ok '包内依赖自检通过'

    # -------------------------------------------------------------------------
    Write-Step '打包浏览器内核（可选）'
    if ($WithChromium) {
        $browserDir = Join-Path $staging 'tools\ms-playwright'
        New-DirectoryIfMissing $browserDir | Out-Null
        $env:PLAYWRIGHT_BROWSERS_PATH = $browserDir
        $env:PLAYWRIGHT_DOWNLOAD_HOST = ''
        if ($script:MirrorEnabled) { $env:PLAYWRIGHT_DOWNLOAD_HOST = 'https://cdn.npmmirror.com/binaries/playwright' }
        Write-Info '下载 Chromium（约 150MB）...'
        $code = Invoke-NativeCommand -FilePath $bundlePython -Arguments @('-m', 'playwright', 'install', 'chromium') -LogPrefix 'bundle-chromium'
        if ($code -ne 0) { throw 'Chromium 下载失败；可去掉 -WithChromium 后重新打包（目标机器需自备 Chrome/Edge）' }
        Write-Ok 'Chromium 已打包'
    } else {
        Write-Info '未打包 Chromium：目标机器需要 Chrome 或 Edge（Windows 10/11 一般自带 Edge）'
    }

    # -------------------------------------------------------------------------
    Write-Step '写入使用说明'
    $readme = @(
        '闲鱼智能监控系统 · Windows 便携版',
        '=================================',
        '',
        '这个包已经把 Python 运行时、项目依赖、Web 前端全部打进来了，',
        '目标电脑不需要安装 Python / Node.js / git，也不需要管理员权限。',
        '',
        '怎么用：',
        '  1. 把整个文件夹解压到任意目录，例如 D:\ai-goofish-monitor',
        '     （路径里尽量不要有空格和特殊符号）',
        '  2. 双击「一键部署.bat」，等进度跑完，浏览器会自动打开管理界面',
        '  3. 以后启动：双击「一键启动.bat」；停止：双击「一键停止.bat」',
        '',
        '首次配置：',
        '  - 部署向导会问 AI 接口地址 / 密钥 / 模型名，按提示填写即可',
        '  - 也可以先跳过，进 Web 界面「系统设置」里再填',
        '  - 闲鱼登录态：用 Chrome 扩展导出 JSON，在「闲鱼账号管理」里粘贴',
        '',
        '遇到问题：',
        '  - 双击「一键诊断.bat」，把 logs\ 下的 doctor-*.txt 和 deploy-*.log 一起反馈',
        '',
        '说明：',
        '  - 本包不含 .env / config.json / state 等个人配置，每台机器首次部署时生成',
        '  - 升级版本：下载新包解压覆盖，保留自己的 .env、state\、data\、prompts\ 即可'
    )
    Save-TextFileLines -Path (Join-Path $staging '使用说明.txt') -Lines $readme
    Write-Ok '使用说明已写入'

    # -------------------------------------------------------------------------
    Write-Step '压缩并校验'
    if (Test-Path -LiteralPath $zipPath) { Remove-Item -LiteralPath $zipPath -Force }
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    [System.IO.Compression.ZipFile]::CreateFromDirectory(
        $staging,
        $zipPath,
        [System.IO.Compression.CompressionLevel]::Optimal,
        $true
    )
    $sizeMb = [math]::Round((Get-Item -LiteralPath $zipPath).Length / 1MB, 1)
    Write-Ok "已生成：$zipPath（$sizeMb MB）"

    $hash = (Get-FileHash -LiteralPath $zipPath -Algorithm SHA256).Hash.ToLower()
    Save-TextFileLines -Path "$zipPath.sha256" -Lines @("$hash  $(Split-Path -Leaf $zipPath)")
    Write-KeyValue 'SHA256' $hash

    if (-not $KeepStaging) {
        Remove-Item -LiteralPath $staging -Recurse -Force -ErrorAction SilentlyContinue
    }

    Write-Head '打包完成'
    Write-KeyValue '输出文件' $zipPath 'Green'
    Write-KeyValue '体积' "$sizeMb MB"
    Write-KeyValue '含 Chromium' $(if ($WithChromium) { '是' } else { '否' })
    Write-Host ''
    exit 0
} catch {
    Write-Fail $_.Exception.Message
    Add-Log "FATAL: $($_.Exception.Message)"
    Write-Host "  完整日志：$logPath" -ForegroundColor Gray
    exit 1
}