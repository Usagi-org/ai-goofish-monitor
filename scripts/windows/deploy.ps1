# =============================================================================
# 闲鱼智能监控系统 - Windows 一键部署
# 用法：双击项目根目录的「一键部署.bat」，或在本目录执行：
#   powershell -ExecutionPolicy Bypass -File deploy.ps1
# 可选参数：
#   -NoMirror        使用官方源（pypi.org / npmjs.org），不使用国内镜像
#   -Mirror          强制使用国内镜像
#   -SkipFrontend    跳过前端构建（已自带 dist/ 时可用）
#   -ForceFrontend   强制重新构建前端（更新代码后建议）
#   -WithChromium    额外下载 Playwright 自带 Chromium（非必需，默认使用系统 Chrome/Edge）
#   -Port 8000       指定服务端口
#   -Yes             非交互模式：不弹配置向导，全部使用默认值
#   -NoStart         只部署，不启动服务
# =============================================================================

[CmdletBinding()]
param(
    [string]$PythonPath = '',
    [int]$Port = 0,
    [switch]$NoMirror,
    [switch]$Mirror,
    [switch]$SkipFrontend,
    [switch]$ForceFrontend,
    [switch]$WithChromium,
    [switch]$Yes,
    [switch]$NoStart,
    [switch]$NoBrowser
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '_common.ps1')

Initialize-ConsoleEnvironment

# -----------------------------------------------------------------------------
# 交互输入
# -----------------------------------------------------------------------------
function Read-Answer {
    param([string]$Prompt, [string]$Default = '')
    $hint = ''
    if ($Default -ne '') { $hint = " [$Default]" }
    $text = Read-Host ("   " + $Prompt + $hint)
    if ([string]::IsNullOrWhiteSpace($text)) { return $Default }
    return $text.Trim()
}

function Invoke-ConfigWizard {
    param([string]$EnvPath, [int]$DefaultPort = 8000)

    Write-Host ''
    Write-Host '  ------------------- 首次配置向导 -------------------' -ForegroundColor Cyan
    Write-Host '   直接回车可使用方括号内的默认值；' -ForegroundColor Gray
    Write-Host '   这里跳过的项，之后可以在 Web 界面「系统设置」里补填。' -ForegroundColor Gray
    Write-Host ''

    $baseUrl = Read-Answer 'AI 接口地址 OPENAI_BASE_URL' (Get-DotEnvValue -Path $EnvPath -Key 'OPENAI_BASE_URL' -Default 'https://api-inference.modelscope.cn/v1/')
    $apiKey = Read-Answer 'AI 接口密钥 OPENAI_API_KEY（可留空）' ''
    $modelName = Read-Answer '模型名称 OPENAI_MODEL_NAME（需支持图片）' (Get-DotEnvValue -Path $EnvPath -Key 'OPENAI_MODEL_NAME' -Default 'XiaomiMiMo/MiMo-V2-Flash')
    $portText = Read-Answer 'Web 访问端口' "$DefaultPort"
    $username = Read-Answer 'Web 登录账号' 'admin'
    $password = Read-Answer 'Web 登录密码' 'admin123'

    Set-DotEnvValue -Path $EnvPath -Key 'OPENAI_BASE_URL' -Value $baseUrl
    if (-not [string]::IsNullOrWhiteSpace($apiKey)) {
        Set-DotEnvValue -Path $EnvPath -Key 'OPENAI_API_KEY' -Value $apiKey
    }
    Set-DotEnvValue -Path $EnvPath -Key 'OPENAI_MODEL_NAME' -Value $modelName
    if ($portText -match '^\d+$') {
        Set-DotEnvValue -Path $EnvPath -Key 'SERVER_PORT' -Value $portText
    }
    Set-DotEnvValue -Path $EnvPath -Key 'WEB_USERNAME' -Value $username
    Set-DotEnvValue -Path $EnvPath -Key 'WEB_PASSWORD' -Value $password

    Write-Host ''
    Write-Ok '配置已写入 .env'
}

function Write-Summary {
    param([string]$Url, [string]$EnvPath, [string]$LogPath, [string]$Username, [string]$Password, [string]$AiState = 'none', [switch]$ServiceRunning)
    Write-Head '部署完成'
    Write-KeyValue '访问地址' $Url 'Green'
    Write-KeyValue '登录账号' "$Username / $Password"
    $aiText = '未配置（Web 界面「系统设置」中可填）'
    if ($AiState -eq 'ready') { $aiText = '已就绪' }
    if ($AiState -eq 'nokey') { $aiText = '接口就绪，密钥为空（部分服务商不需要）' }
    Write-KeyValue 'AI 配置' $aiText
    Write-KeyValue '配置文件' $EnvPath
    Write-KeyValue '部署日志' $LogPath
    if (-not $ServiceRunning) {
        Write-KeyValue '服务状态' '未启动（可用「一键启动.bat」）'
    }
    Write-Host ''
    Write-Host '  接下来：' -ForegroundColor Cyan
    Write-Host '    1. 浏览器打开上面的地址，用账号密码登录' -ForegroundColor Gray
    Write-Host '    2. 进入「闲鱼账号管理」，粘贴 Chrome 扩展导出的登录态 JSON' -ForegroundColor Gray
    Write-Host '    3. 进入「任务管理」创建监控任务' -ForegroundColor Gray
    Write-Host ''
    Write-Host '  以后启动：双击「一键启动.bat」；停止：关闭服务窗口或双击「一键停止.bat」' -ForegroundColor Gray
    if (-not (Test-Path -LiteralPath (Join-Path $Root '一键启动.bat'))) {
        # 只发了单文件版 bat 的场景：项目里没有那套脚本
        Write-Host '  （当前目录没有「一键启动.bat」：再次双击「一键部署-单文件版.bat」即可直接启动；停止请关闭服务窗口）' -ForegroundColor DarkGray
    }
    Write-Host '  遇到问题：双击「一键诊断.bat」生成体检报告' -ForegroundColor Gray
    Write-Host ''
}

if (-not (Test-IsWindows)) {
    Write-Fail '本脚本仅支持 Windows 系统。Linux / macOS 请使用 ./start.sh 或 Docker 部署。'
    exit 1
}

$Root = Get-ProjectRoot
Resolve-MirrorPreference -NoMirror:$NoMirror -ForceMirror:$Mirror
$logPath = Start-DeployLog -Root $Root -Prefix 'deploy'
$script:StepTotal = 8

try {
    # -------------------------------------------------------------------------
    Write-Head '闲鱼智能监控系统 · Windows 一键部署'
    Write-KeyValue '项目目录' $Root
    Write-KeyValue '日志文件' $logPath
    if ($script:MirrorEnabled) {
        Write-KeyValue '下载加速' '已启用（国内镜像源）'
    } else {
        Write-KeyValue '下载加速' '未启用（官方源）'
    }
    Add-Log "deploy start root=$Root mirror=$($script:MirrorEnabled)"

    # -------------------------------------------------------------------------
    Write-Step '检查系统环境与项目文件'
    $osVersion = [Environment]::OSVersion.Version
    $arch = Get-MachineArchitecture
    Write-KeyValue '系统版本' ([Environment]::OSVersion.VersionString)
    Write-KeyValue 'CPU 架构' $arch

    if ($osVersion.Major -lt 10) {
        throw '需要 Windows 10 或更高版本。'
    }
    if ($arch -notmatch 'AMD64|X64|ARM64') {
        throw "不支持的 CPU 架构：$arch（需要 64 位系统）"
    }
    if ($Root -match '[!#%^&]') {
        Write-Warn '项目路径包含特殊字符（! # % ^ &），少数命令可能解析异常，建议放到简单路径下'
    }
    if ($Root.Length -gt 120) {
        Write-Warn '项目路径较长，可能触发 Windows 路径长度限制，建议放到磁盘根目录附近'
    }
    Write-Ok '系统环境检查通过'

    # ---- 项目文件：必须在创建 venv 之前确认目录对不对 ----
    if (-not (Test-ProjectRoot $Root)) {
        $sub = Find-ProjectSubdirectory -Root $Root
        if ($sub) {
            Write-Warn "启动目录里没有项目文件，自动改用子目录：$sub"
            $Root = $sub
        } else {
            Write-Warn '当前目录不是项目根目录（找不到 src\app.py），开始下载项目源码 ...'
            Write-Info '来源：github.com/Usagi-org/ai-goofish-monitor（默认分支 master）'
            $installed = $false
            try {
                $installed = Install-ProjectSource -Root $Root
            } catch {
                Write-Warn "源码下载失败：$($_.Exception.Message)"
            }
            if (-not $installed) {
                throw ("这个目录里没有项目代码，自动下载也没成功。`n" +
                    "  请手动下载完整项目并解压到：$Root`n" +
                    "  https://github.com/Usagi-org/ai-goofish-monitor  →  Code  →  Download ZIP`n" +
                    "  然后把「一键部署.bat」放进解压出来的项目根目录（和 src、web-ui 同级）再运行。")
            }
            Write-Ok '项目源码已就位'
        }
    }
    if (-not (Test-ProjectRoot $Root)) {
        throw "目录里缺少项目文件（src\app.py / requirements*.txt）：$Root。请把脚本放进项目根目录后重试。"
    }
    Write-KeyValue '实际项目目录' $Root

    foreach ($d in @('data', 'state', 'logs', 'images', 'prompts', 'jsonl', 'price_history', 'static')) {
        New-DirectoryIfMissing (Join-Path $Root $d) | Out-Null
    }
    Write-Ok '运行目录已就绪（data / state / logs / images / prompts ...）'

    # -------------------------------------------------------------------------
    Write-Step '准备 Python 运行环境（3.10 ~ 3.13）'
    $python = $null
    $bundledPython = Join-Path $Root 'tools\python\python.exe'
    $usingBundle = Test-Path -LiteralPath $bundledPython

    if ($usingBundle) {
        # 便携包：Python 与依赖已随包分发，目标机器什么都不用装
        $bundleInfo = Get-PythonCandidate -FilePath $bundledPython
        if (-not $bundleInfo) { throw "内置 Python 运行时无法启动：$bundledPython" }
        $venvPython = $bundledPython
        Write-Ok "使用包内自带 Python $($bundleInfo.VersionText)（无需安装任何环境）"
    }

    if (-not $usingBundle) {
        if ($PythonPath) {
            $python = Get-PythonCandidate -FilePath $PythonPath
            if (-not $python) { throw "指定的 Python 不可用：$PythonPath" }
            Write-Ok "使用指定 Python：$($python.Exe)（$($python.VersionText)）"
        }

        if (-not $python) {
            $candidates = Get-InstalledPythons
            if ($candidates.Count -gt 0) {
                Write-Info '检测到以下 Python：'
                foreach ($c in $candidates) {
                    Write-Host ("         - {0}  ({1})" -f $c.VersionText, $c.Exe) -ForegroundColor DarkGray
                }
            }
            $python = Select-PreferredPython $candidates
            if ($python) {
                Write-Ok "使用 Python $($python.VersionText)：$($python.Exe)"
            } else {
                Write-Warn '未找到 Python 3.10 ~ 3.13，开始自动安装（仅当前用户，不需要管理员权限）'
                $python = Install-PythonRuntime -Root $Root
                if (-not $python) {
                    throw 'Python 自动安装失败。请手动安装 Python 3.12（安装时勾选 "Add python.exe to PATH"）后重新运行：https://www.python.org/downloads/windows/'
                }
                Write-Ok "Python $($python.VersionText) 安装完成：$($python.Exe)"
            }
        }
    }

    # -------------------------------------------------------------------------
    Write-Step '创建虚拟环境并安装 Python 依赖'
    if ($usingBundle) {
        Write-Ok '包内已包含全部依赖，跳过安装'
    } else {
        $venvPython = New-ProjectVenv -Root $Root -Python $python

        $requirementsFile = Join-Path $Root 'requirements-runtime.txt'
        if (-not (Test-Path -LiteralPath $requirementsFile)) {
            $requirementsFile = Join-Path $Root 'requirements.txt'
        }
        if (-not (Test-Path -LiteralPath $requirementsFile)) {
            throw '未找到 requirements.txt / requirements-runtime.txt，请确认下载的是完整项目。'
        }
        Write-Info "依赖清单：$(Split-Path -Leaf $requirementsFile)"

        Invoke-PipInstall -VenvPython $venvPython `
            -PipArgs @('install', '--upgrade', 'pip', 'setuptools', 'wheel') `
            -StepLabel '升级 pip 工具链' | Out-Null

        Invoke-PipInstall -VenvPython $venvPython `
            -PipArgs @('install', '-r', $requirementsFile) `
            -StepLabel '安装项目依赖' | Out-Null
    }

    if ($WithChromium) {
        Write-Info '下载 Playwright Chromium（约 150MB，可跳过）...'
        $env:PLAYWRIGHT_DOWNLOAD_HOST = ''
        if ($script:MirrorEnabled) { $env:PLAYWRIGHT_DOWNLOAD_HOST = 'https://cdn.npmmirror.com/binaries/playwright' }
        $code = Invoke-NativeCommand -FilePath $venvPython -Arguments @('-m', 'playwright', 'install', 'chromium') -LogPrefix 'playwright'
        if ($code -eq 0) { Write-Ok 'Playwright Chromium 安装完成' } else { Write-Warn 'Playwright Chromium 下载失败（不影响使用，默认调用系统 Chrome/Edge）' }
    }

    # -------------------------------------------------------------------------
    Write-Step '检查浏览器内核（爬虫需要 Chrome 或 Edge）'
    $browser = Get-SystemBrowser
    $envPath = Join-Path $Root '.env'
    $forceEdge = $false
    $useBundledChromium = $false

    if ($browser.Chrome) {
        Write-Ok "已检测到 Chrome：$($browser.Chrome)"
    } elseif ($browser.Edge) {
        Write-Warn '未检测到 Chrome，将改用系统自带 Edge 内核'
        $forceEdge = $true
    } else {
        Write-Warn '未检测到 Chrome / Edge，改用 Playwright 自带 Chromium（免安装、不需要管理员权限）'
        $useBundledChromium = $true
    }

    if ($useBundledChromium) {
        $scraperPath = Join-Path $Root 'src\scraper.py'
        $supportsChannel = $false
        if (Test-Path -LiteralPath $scraperPath) {
            $supportsChannel = (Get-Content -LiteralPath $scraperPath -Raw -Encoding UTF8) -match 'BROWSER_CHANNEL'
        }
        if (-not $supportsChannel) {
            throw '当前代码不支持 BROWSER_CHANNEL 内核开关，无法使用自带 Chromium。请先应用 docs\WINDOWS_DEPLOYMENT.md 中的内核补丁，或手动安装 Chrome。'
        }
        $env:PLAYWRIGHT_DOWNLOAD_HOST = ''
        if ($script:MirrorEnabled) { $env:PLAYWRIGHT_DOWNLOAD_HOST = 'https://cdn.npmmirror.com/binaries/playwright' }
        Write-Info '下载 Chromium（约 150MB，仅首次需要）...'
        $code = Invoke-NativeCommand -FilePath $venvPython `
            -Arguments @('-m', 'playwright', 'install', 'chromium') -LogPrefix 'playwright'
        if ($code -ne 0) {
            throw 'Chromium 下载失败。请手动安装 Chrome 后重新运行：https://www.google.com/chrome/'
        }
        Write-Ok 'Chromium 安装完成'
    }

    # -------------------------------------------------------------------------
    Write-Step '构建 Web 前端'
    if ($SkipFrontend) {
        if (-not (Test-Path -LiteralPath (Join-Path $Root 'dist\index.html'))) {
            throw '已指定 -SkipFrontend，但 dist\index.html 不存在，Web 界面无法打开。'
        }
        Write-Ok '已跳过前端构建（使用现有 dist/）'
    } else {
        $toolchain = $null
        try {
            $toolchain = Resolve-NodeToolchain -Root $Root
        } catch {
            Write-Warn "Node.js 准备失败：$($_.Exception.Message)"
        }
        Invoke-FrontendBuild -Root $Root -Toolchain $toolchain -Force:$ForceFrontend | Out-Null
    }

    # -------------------------------------------------------------------------
    Write-Step '生成配置文件（.env）'
    $isFirstTime = -not (Test-Path -LiteralPath $envPath)
    if ($isFirstTime) {
        $example = Join-Path $Root '.env.example'
        if (Test-Path -LiteralPath $example) {
            Copy-Item -LiteralPath $example -Destination $envPath -Force
            Write-Ok '已根据 .env.example 生成 .env'
        } else {
            Save-TextFileLines -Path $envPath -Lines @(
                'OPENAI_API_KEY=',
                'OPENAI_BASE_URL=https://api-inference.modelscope.cn/v1/',
                'OPENAI_MODEL_NAME=XiaomiMiMo/MiMo-V2-Flash',
                'SERVER_PORT=8000',
                'WEB_USERNAME=admin',
                'WEB_PASSWORD=admin123',
                'RUN_HEADLESS=true',
                'LOGIN_IS_EDGE=false'
            )
            Write-Ok '已生成基础 .env'
        }
    } else {
        Write-Ok '已存在 .env，保留原有配置'
    }

    if ($isFirstTime) {
        # 模板里的 sk-... 只是占位符，留着会让程序以为已经配置好密钥，直接清空更清楚
        if ((Get-DotEnvValue -Path $envPath -Key 'OPENAI_API_KEY' -Default '') -match '^sk-\.\.\.$') {
            Set-DotEnvValue -Path $envPath -Key 'OPENAI_API_KEY' -Value ''
        }
    }

    if ($forceEdge) {
        if ((Get-DotEnvValue -Path $envPath -Key 'LOGIN_IS_EDGE' -Default 'false') -ne 'true') {
            Set-DotEnvValue -Path $envPath -Key 'LOGIN_IS_EDGE' -Value 'true'
            Write-Ok '已在 .env 中启用 Edge 内核（LOGIN_IS_EDGE=true）'
        }
    }
    if ($useBundledChromium) {
        Set-DotEnvValue -Path $envPath -Key 'BROWSER_CHANNEL' -Value 'chromium'
        Write-Ok '已在 .env 中指定内核（BROWSER_CHANNEL=chromium）'
    }

    $portResolved = Get-ServicePort -Root $Root
    if ($Port -gt 0) { $portResolved = $Port }

    $aiReady = (Test-DotEnvKeyConfigured -Path $envPath -Key 'OPENAI_BASE_URL') -and
               (Test-DotEnvKeyConfigured -Path $envPath -Key 'OPENAI_MODEL_NAME')

    if ($isFirstTime -and -not $Yes -and [Environment]::UserInteractive) {
        Invoke-ConfigWizard -EnvPath $envPath -DefaultPort $portResolved
        $portResolved = Get-ServicePort -Root $Root
        $aiReady = (Test-DotEnvKeyConfigured -Path $envPath -Key 'OPENAI_BASE_URL') -and
                   (Test-DotEnvKeyConfigured -Path $envPath -Key 'OPENAI_MODEL_NAME')
    } elseif (-not $aiReady) {
        Write-Warn 'AI 模型尚未配置，AI 分析功能不可用（可稍后在 Web 界面「系统设置」中填写）'
    }
    if ($aiReady -and -not (Test-DotEnvKeyConfigured -Path $envPath -Key 'OPENAI_API_KEY')) {
        Write-Warn 'AI 接口地址与模型已填，但 OPENAI_API_KEY 为空（部分服务商不校验密钥，可忽略）'
    }
    if ($aiReady) { Write-Ok 'AI 模型配置已就绪' }

    $aiState = 'none'
    if ($aiReady) { $aiState = 'nokey' }
    if ($aiReady -and (Test-DotEnvKeyConfigured -Path $envPath -Key 'OPENAI_API_KEY')) { $aiState = 'ready' }

    # -------------------------------------------------------------------------
    Write-Step '启动前校验'
    $env:PYTHONPATH = $Root

    $depCheck = Invoke-NativeCapture -FilePath $venvPython -Arguments @(
        '-c', "import fastapi, uvicorn, playwright, openai, apscheduler, httpx, PIL, dotenv, pydantic_settings; print('deps-ok')"
    )
    Add-Log "dep check: $($depCheck.Output)"
    if ($depCheck.ExitCode -ne 0 -or $depCheck.Output -notmatch 'deps-ok') {
        throw "关键依赖导入失败：$($depCheck.Output)"
    }
    Write-Ok '关键依赖导入正常'

    Push-Location $Root
    try {
        $appCheck = Invoke-NativeCapture -FilePath $venvPython -Arguments @(
            '-c', "from src.app import app; print('app-ok')"
        )
    } finally {
        Pop-Location
    }
    Add-Log "app check: $($appCheck.Output)"
    if ($appCheck.ExitCode -ne 0 -or $appCheck.Output -notmatch 'app-ok') {
        throw "后端应用加载失败：$($appCheck.Output)"
    }
    Write-Ok '后端应用加载正常'

    if (-not (Test-Path -LiteralPath (Join-Path $Root 'dist\index.html'))) {
        throw '缺少 dist\index.html，Web 界面无法访问。请重新运行部署并允许构建前端。'
    }
    Write-Ok '前端构建产物正常（dist\）'

    $runningOurs = @(Find-OurServiceProcesses -Root $Root)
    if ($runningOurs.Count -gt 0) {
        $url = "http://127.0.0.1:$portResolved"
        Write-Ok "检测到本项目服务已在运行（PID $($runningOurs[0].Id)），跳过启动"
        if (-not $NoBrowser) {
            if (Wait-ServiceHealthy -Url $url -TimeoutSeconds 5) { Start-Process $url }
        }
        Write-Summary -Url $url -EnvPath $envPath -LogPath $logPath `
            -Username (Get-DotEnvValue -Path $envPath -Key 'WEB_USERNAME' -Default 'admin') `
            -Password (Get-DotEnvValue -Path $envPath -Key 'WEB_PASSWORD' -Default 'admin123') `
            -AiState $aiState -ServiceRunning
        exit 0
    }

    $existing = @(Get-ListeningProcess -Port $portResolved)
    if ($existing.Count -gt 0) {
        $names = ($existing | ForEach-Object { "$($_.Name)($($_.Id))" }) -join ', '
        Write-Warn "端口 $portResolved 已被其它程序占用：$names"
        $freePort = Find-FreePort -StartPort ($portResolved + 1)
        Write-Warn "已自动改用空闲端口：$freePort（并写入 .env）"
        $portResolved = $freePort
        Set-DotEnvValue -Path $envPath -Key 'SERVER_PORT' -Value "$portResolved"
    }
    Write-Ok "端口可用：$portResolved"

    # -------------------------------------------------------------------------
    Write-Step '启动服务'
    $browserUrl = "http://127.0.0.1:$portResolved"
    $startedOk = $false

    if ($NoStart) {
        Write-Ok '已跳过启动（-NoStart）'
    } else {
        $serveCmd = Write-ServeLauncher -Root $Root -VenvPython $venvPython -Port $portResolved `
            -BindHost (Get-DotEnvValue -Path $envPath -Key 'SERVER_HOST' -Default '127.0.0.1')
        $serverProc = Start-Process -FilePath $serveCmd -WorkingDirectory $Root -PassThru
        Add-Log "service launcher: $serveCmd (pid=$($serverProc.Id))"
        Write-Ok "服务已在独立窗口启动（进程 $($serverProc.Id)）"

        Write-Info '等待服务就绪（最多 90 秒）...'
        $startedOk = Wait-ServiceHealthy -Url $browserUrl -TimeoutSeconds 90
        if ($startedOk) {
            Write-Ok '服务健康检查通过'
            if (-not $NoBrowser) { Start-Process $browserUrl }
        } else {
            Write-Warn '服务启动超时'
            Write-Info '请查看弹出的「服务运行中」窗口里的报错信息'
            Write-Info '常见原因：端口被占用 / .env 配置错误 / 依赖安装不完整'
            Write-Info "本次日志：$logPath"
        }
    }

    Write-Summary -Url $browserUrl -EnvPath $envPath -LogPath $logPath `
        -Username (Get-DotEnvValue -Path $envPath -Key 'WEB_USERNAME' -Default 'admin') `
        -Password (Get-DotEnvValue -Path $envPath -Key 'WEB_PASSWORD' -Default 'admin123') `
        -AiState $aiState -ServiceRunning:(-not $NoStart)

    if (-not $NoStart -and -not $startedOk) { exit 1 }
    exit 0
} catch {
    $message = $_.Exception.Message
    Write-Fail $message
    Add-Log "FATAL: $message"
    Write-Host ''
    Write-Host '  部署未完成，请按上面的提示处理后重新运行「一键部署.bat」。' -ForegroundColor Yellow
    Write-Host "  完整日志：$logPath" -ForegroundColor Gray
    Write-Host '  需要帮助时：双击「一键诊断.bat」生成体检报告，连同日志一起反馈。' -ForegroundColor Gray
    Write-Host ''
    if ($logPath -and (Test-Path -LiteralPath $logPath)) {
        Write-Host '  ---- 日志最后 15 行 ----' -ForegroundColor DarkGray
        Get-Content -LiteralPath $logPath -Tail 15 | ForEach-Object { Write-Host "  $_" -ForegroundColor DarkGray }
    }
    exit 1
}