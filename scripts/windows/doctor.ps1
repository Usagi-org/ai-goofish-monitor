# =============================================================================
# 闲鱼智能监控系统 - 一键诊断（生成体检报告，便于排查/反馈问题）
# 用法：双击项目根目录的「一键诊断.bat」
# 报告位置：logs\doctor-<时间>.txt
# 说明：报告只记录“是否已配置”，不会输出 API Key / 密码等敏感值
# =============================================================================

[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '_common.ps1')
Initialize-ConsoleEnvironment

$Root = Get-ProjectRoot
Resolve-MirrorPreference
$lines = New-Object System.Collections.ArrayList

function Add-Report {
    param([string]$Text = '', [string]$Color = 'White')
    [void]$lines.Add($Text)
    if ($Text -eq '') {
        Write-Host ''
    } else {
        Write-Host $Text -ForegroundColor $Color
    }
}

function Add-ReportSection {
    param([string]$Title)
    Add-Report ''
    Add-Report ('=' * 62) 'DarkCyan'
    Add-Report ("  $Title") 'Cyan'
    Add-Report ('=' * 62) 'DarkCyan'
}

function Add-ReportItem {
    param([string]$Key, [string]$Value)
    Add-Report ("  " + (Format-PaddedKey $Key) + $Value)
}

Add-Report '闲鱼智能监控系统 · 环境体检报告' 'Cyan'
Add-Report ("生成时间：{0}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'))
Add-Report ("项目目录：{0}" -f $Root)

# ---- 系统 -------------------------------------------------------------------
Add-ReportSection '1. 操作系统与 PowerShell'
try {
    $os = Get-CimInstance -ClassName Win32_OperatingSystem -ErrorAction Stop
    Add-ReportItem '系统' ("{0} {1}" -f $os.Caption, $os.Version)
    Add-ReportItem '内存' ("{0:N1} GB" -f ($os.TotalVisibleMemorySize / 1MB))
} catch {
    Add-ReportItem '系统' ([Environment]::OSVersion.VersionString)
}
Add-ReportItem 'CPU 架构' (Get-MachineArchitecture)
Add-ReportItem 'PowerShell' ("$($PSVersionTable.PSVersion) ($($PSVersionTable.PSEdition))")
try { Add-ReportItem '系统区域' ((Get-WinSystemLocale).Name) } catch { }
Add-ReportItem '镜像加速' $(if ($script:MirrorEnabled) { '启用（zh 区域默认）' } else { '未启用' })

# ---- 项目结构 ---------------------------------------------------------------
Add-ReportSection '2. 项目文件'
foreach ($item in @(
        @('src\app.py', '后端入口'),
        @('web-ui\package.json', '前端工程'),
        @('requirements.txt', '依赖清单'),
        @('.env.example', '配置模板'),
        @('.env', '实际配置'),
        @('dist\index.html', '前端产物'),
        @('.venv\Scripts\python.exe', '虚拟环境'),
        @('tools\python\python.exe', '便携运行时'),
        @('.git', 'git 仓库')
    )) {
    $path = Join-Path $Root $item[0]
    $exists = Test-Path -LiteralPath $path
    $mark = '缺失'
    if ($exists) { $mark = '正常' }
    Add-ReportItem $item[1] ("{0}  ({1})" -f $mark, $item[0])
}
if (Test-Path -LiteralPath (Join-Path $Root 'dist\assets')) {
    $assets = @(Get-ChildItem -LiteralPath (Join-Path $Root 'dist\assets') -File -ErrorAction SilentlyContinue)
    Add-ReportItem 'dist\assets 文件数' "$($assets.Count)"
}
if ($Root -match '[\u4e00-\u9fa5]') {
    Add-ReportItem '路径含中文' '是（一般可用，若异常建议换英文路径）'
}
if ($Root -match ' ') {
    Add-ReportItem '路径含空格' '是'
}

# ---- Python -----------------------------------------------------------------
Add-ReportSection '3. Python 运行环境'
$found = Get-InstalledPythons
if ($found.Count -eq 0) {
    Add-ReportItem '系统 Python' '未检测到 3.10+'
} else {
    foreach ($c in $found) {
        Add-ReportItem "Python $($c.VersionText)" $c.Exe
    }
}
$bundlePython = Join-Path $Root 'tools\python\python.exe'
$venvPython = Join-Path $Root '.venv\Scripts\python.exe'
$runtimePython = $venvPython
$runtimeLabel = '项目虚拟环境'
if (Test-Path -LiteralPath $bundlePython) {
    $runtimePython = $bundlePython
    $runtimeLabel = '包内便携运行时'
}
if (Test-Path -LiteralPath $runtimePython) {
    $venvInfo = Get-PythonCandidate -FilePath $runtimePython
    if ($venvInfo) { Add-ReportItem $runtimeLabel "Python $($venvInfo.VersionText)" }
    $pipVersion = Invoke-NativeCapture -FilePath $runtimePython -Arguments @('-m', 'pip', '--version')
    Add-ReportItem 'pip' $pipVersion.Output
    $frozen = Invoke-NativeCapture -FilePath $runtimePython -Arguments @('-m', 'pip', 'freeze')
    $interesting = @('fastapi', 'uvicorn', 'playwright', 'openai', 'apscheduler', 'httpx', 'pillow', 'python-dotenv', 'pydantic-settings', 'pyzbar')
    $rows = @()
    foreach ($pkg in $interesting) {
        $hit = $frozen.Lines | Where-Object { $_ -match ('^' + [regex]::Escape($pkg) + '==') } | Select-Object -First 1
        if ($hit) { $rows += $hit } else { $rows += "$pkg==(未安装)" }
    }
    Add-ReportItem '关键依赖' ''
    foreach ($r in $rows) { Add-Report("    - $r") }
    $pkgCount = @($frozen.Lines | Where-Object { $_.Trim() -ne '' }).Count
    Add-ReportItem '已安装包总数' "$pkgCount"
} else {
    Add-ReportItem '项目虚拟环境' '缺失（需运行「一键部署.bat」）'
}

# ---- Node / 前端 ------------------------------------------------------------
Add-ReportSection '4. Node.js 与前端'
$nodePath = Get-CommandPath 'node'
if ($nodePath) {
    $nodeInfo = Get-NodeVersionInfo $nodePath
    if ($nodeInfo) {
        $okText = '可用'
        if (-not (Test-NodeVersionOk $nodeInfo)) { $okText = '版本偏低（需 20.19+ / 22.12+）' }
        Add-ReportItem '系统 Node.js' ("{0} {1}" -f $nodeInfo.VersionText, $okText)
    }
} else {
    Add-ReportItem '系统 Node.js' '未安装（仅前端构建需要）'
}
$portableNode = Get-PortableNode -Root $Root
if ($portableNode) { Add-ReportItem '内置便携 Node' $portableNode.VersionText }
if (Test-Path -LiteralPath (Join-Path $Root 'web-ui\node_modules')) {
    Add-ReportItem 'web-ui\node_modules' '存在'
} else {
    Add-ReportItem 'web-ui\node_modules' '不存在（重建前端时会自动安装）'
}

# ---- 配置 -------------------------------------------------------------------
Add-ReportSection '5. 配置（.env）'
$envPath = Join-Path $Root '.env'
if (Test-Path -LiteralPath $envPath) {
    Add-ReportItem '.env' '存在'
    Add-ReportItem 'SERVER_PORT' (Get-DotEnvValue -Path $envPath -Key 'SERVER_PORT' -Default '(默认 8000)')
    Add-ReportItem 'OPENAI_BASE_URL' (Get-DotEnvValue -Path $envPath -Key 'OPENAI_BASE_URL' -Default '(未配置)')
    Add-ReportItem 'OPENAI_MODEL_NAME' (Get-DotEnvValue -Path $envPath -Key 'OPENAI_MODEL_NAME' -Default '(未配置)')
    if (Test-DotEnvKeyConfigured -Path $envPath -Key 'OPENAI_API_KEY') {
        Add-ReportItem 'OPENAI_API_KEY' '已设置（内容不显示）'
    } else {
        Add-ReportItem 'OPENAI_API_KEY' '未设置'
    }
    Add-ReportItem 'LOGIN_IS_EDGE' (Get-DotEnvValue -Path $envPath -Key 'LOGIN_IS_EDGE' -Default 'false')
    Add-ReportItem 'RUN_HEADLESS' (Get-DotEnvValue -Path $envPath -Key 'RUN_HEADLESS' -Default 'true')
    if (Test-DotEnvKeyConfigured -Path $envPath -Key 'WEB_PASSWORD') {
        Add-ReportItem 'WEB_PASSWORD' '已设置（内容不显示）'
    }
    $notifyKeys = @('NTFY_TOPIC_URL', 'BARK_URL', 'WX_BOT_URL', 'PUSHPLUS_TOKEN', 'TELEGRAM_BOT_TOKEN', 'WEBHOOK_URL', 'GOTIFY_URL')
    $enabled = @()
    foreach ($k in $notifyKeys) {
        if (Test-DotEnvKeyConfigured -Path $envPath -Key $k) { $enabled += $k }
    }
    if ($enabled.Count -gt 0) {
        Add-ReportItem '已启用通知渠道' ($enabled -join ', ')
    } else {
        Add-ReportItem '已启用通知渠道' '无'
    }
} else {
    Add-ReportItem '.env' '缺失（需运行「一键部署.bat」）'
}

# ---- 浏览器 -----------------------------------------------------------------
Add-ReportSection '6. 浏览器内核（爬虫依赖）'
$browser = Get-SystemBrowser
Add-ReportItem 'Google Chrome' $(if ($browser.Chrome) { $browser.Chrome } else { '未安装' })
Add-ReportItem 'Microsoft Edge' $(if ($browser.Edge) { $browser.Edge } else { '未安装' })
if (-not $browser.Chrome -and $browser.Edge) {
    Add-ReportItem '建议' '在 .env 中设置 LOGIN_IS_EDGE=true'
}

# ---- 运行状态 ---------------------------------------------------------------
Add-ReportSection '7. 运行状态'
$port = Get-ServicePort -Root $Root
Add-ReportItem '配置端口' $port
$listeners = @(Get-ListeningProcess -Port $port)
if ($listeners.Count -eq 0) {
    Add-ReportItem "端口 $port" '空闲（服务未启动）'
} else {
    foreach ($l in $listeners) {
        Add-ReportItem "端口 $port" ("被 {0}(PID {1}) 占用" -f $l.Name, $l.Id)
    }
    try {
        $health = Invoke-RestMethod -Uri "http://127.0.0.1:$port/health" -TimeoutSec 5
        Add-ReportItem '健康检查' ("正常（status={0}）" -f $health.status)
    } catch {
        Add-ReportItem '健康检查' "失败：$($_.Exception.Message)"
    }
}

$stateDir = Join-Path $Root 'state'
if (Test-Path -LiteralPath $stateDir) {
    $stateFiles = @(Get-ChildItem -LiteralPath $stateDir -File -Filter '*.json' -ErrorAction SilentlyContinue)
    Add-ReportItem '闲鱼账号登录态' "$($stateFiles.Count) 个文件"
}
$dbPath = Join-Path $Root 'data\app.sqlite3'
if (Test-Path -LiteralPath $dbPath) {
    $dbSize = [math]::Round((Get-Item -LiteralPath $dbPath).Length / 1KB, 1)
    Add-ReportItem '数据库 app.sqlite3' "$dbSize KB"
} else {
    Add-ReportItem '数据库 app.sqlite3' '尚未创建（首次启动时自动生成）'
}
$logDir = Join-Path $Root 'logs'
if (Test-Path -LiteralPath $logDir) {
    $logFiles = @(Get-ChildItem -LiteralPath $logDir -File -Filter '*.log' -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending)
    Add-ReportItem '日志文件数' "$($logFiles.Count)"
    if ($logFiles.Count -gt 0) {
        Add-ReportSection "8. 最近日志（$($logFiles[0].Name) 末尾 25 行）"
        Get-Content -LiteralPath $logFiles[0].FullName -Tail 25 | ForEach-Object { Add-Report "  $_" 'DarkGray' }
    }
}

Add-Report ''
Add-Report ('=' * 62) 'DarkCyan'
Add-Report '  报告结束。反馈问题时请附上本文件与 logs\ 下最新的 deploy-*.log' 'Cyan'
Add-Report ('=' * 62) 'DarkCyan'

# ---- 写文件 -----------------------------------------------------------------
$logDir = Join-Path $Root 'logs'
New-DirectoryIfMissing $logDir | Out-Null
$reportPath = Join-Path $logDir ('doctor-' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '.txt')
$encoding = New-Object System.Text.UTF8Encoding($true)
[System.IO.File]::WriteAllText($reportPath, ($lines -join "`r`n"), $encoding)

Write-Host ''
Write-Ok "体检报告已保存：$reportPath"
Write-Info '反馈问题时，请把该报告和 logs\ 下的部署日志一起提供'
exit 0