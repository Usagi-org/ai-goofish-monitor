# =============================================================================
# 闲鱼智能监控系统 - 一键启动（已部署过时使用）
# 用法：双击项目根目录的「一键启动.bat」
# =============================================================================

[CmdletBinding()]
param(
    [int]$Port = 0,
    [switch]$NoBrowser
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '_common.ps1')
Initialize-ConsoleEnvironment

if (-not (Test-IsWindows)) {
    Write-Fail '本脚本仅支持 Windows 系统。'
    exit 1
}

$Root = Get-ProjectRoot
$venvPython = Join-Path $Root '.venv\Scripts\python.exe'
$bundledPython = Join-Path $Root 'tools\python\python.exe'
if (Test-Path -LiteralPath $bundledPython) { $venvPython = $bundledPython }
$envPath = Join-Path $Root '.env'
$distIndex = Join-Path $Root 'dist\index.html'

Write-Head '闲鱼智能监控系统 · 启动'

# ---- 前置检查：没部署过就自动走一键部署 -------------------------------------
$needDeploy = $false
if (-not (Test-Path -LiteralPath $venvPython)) {
    Write-Warn '未找到运行环境（Python 运行时），需要先执行一键部署'
    $needDeploy = $true
}
if (-not (Test-Path -LiteralPath $distIndex)) {
    Write-Warn '未找到 Web 前端产物（dist\），需要先执行一键部署'
    $needDeploy = $true
}
if ($needDeploy) {
    Write-Info '即将自动转入「一键部署」流程 ...'
    $deployScript = Join-Path $PSScriptRoot 'deploy.ps1'
    & $deployScript
    exit $LASTEXITCODE
}

if (-not (Test-Path -LiteralPath $envPath)) {
    Write-Warn '未找到 .env 配置，将使用默认配置启动（AI 功能不可用）'
}

# ---- 端口与已运行检测 -------------------------------------------------------
$portResolved = Get-ServicePort -Root $Root
if ($Port -gt 0) { $portResolved = $Port }
$url = "http://127.0.0.1:$portResolved"

$runningOurs = @(Find-OurServiceProcesses -Root $Root)
if ($runningOurs.Count -gt 0) {
    Write-Ok "服务已在运行（PID $($runningOurs[0].Id)）"
    if (Wait-ServiceHealthy -Url $url -TimeoutSeconds 5) {
        Write-Host ("  访问地址：{0}" -f $url) -ForegroundColor Green
        if (-not $NoBrowser) { Start-Process $url }
    } else {
        Write-Warn "进程在运行，但 $url 暂时没有响应，请稍等几秒后刷新浏览器"
    }
    exit 0
}

$existing = @(Get-ListeningProcess -Port $portResolved)
if ($existing.Count -gt 0) {
    $names = ($existing | ForEach-Object { "$($_.Name)($($_.Id))" }) -join ', '
    Write-Warn "端口 $portResolved 被其它程序占用：$names"
    $portResolved = Find-FreePort -StartPort ($portResolved + 1)
    $url = "http://127.0.0.1:$portResolved"
    Write-Warn "本次改用端口 $portResolved（如需固定请修改 .env 的 SERVER_PORT）"
}

# ---- 启动服务 ---------------------------------------------------------------
Write-Info '启动后端服务 ...'
$serveCmd = Write-ServeLauncher -Root $Root -VenvPython $venvPython -Port $portResolved `
    -BindHost (Get-DotEnvValue -Path $envPath -Key 'SERVER_HOST' -Default '127.0.0.1')
$serverProc = Start-Process -FilePath $serveCmd -WorkingDirectory $Root -PassThru
Write-Ok "服务窗口已启动（进程 $($serverProc.Id)）"

$healthy = Wait-ServiceHealthy -Url $url -TimeoutSeconds 90
if ($healthy) {
    Write-Ok '服务就绪'
    Write-Host ''
    Write-Host ("  访问地址：{0}" -f $url) -ForegroundColor Green
    Write-Host '  停止服务：关闭「服务运行中」窗口，或双击「一键停止.bat」' -ForegroundColor Gray
    Write-Host ''
    if (-not $NoBrowser) { Start-Process $url }
    exit 0
}

Write-Warn '服务启动超时（90 秒内未通过健康检查）'
Write-Info '请查看「服务运行中」窗口中的报错信息'
Write-Info '如需重新部署：双击「一键部署.bat」；生成体检报告：双击「一键诊断.bat」'
exit 1