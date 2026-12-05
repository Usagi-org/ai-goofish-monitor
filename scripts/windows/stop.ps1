# =============================================================================
# 闲鱼智能监控系统 - 一键停止
# 用法：双击项目根目录的「一键停止.bat」
#   结束本项目启动的后端服务（含它启动的爬虫子进程），并关闭「服务运行中」窗口
# =============================================================================

[CmdletBinding()]
param(
    [switch]$Force
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '_common.ps1')
Initialize-ConsoleEnvironment

$Root = Get-ProjectRoot
$port = Get-ServicePort -Root $Root

Write-Head '闲鱼智能监控系统 · 停止服务'
Write-KeyValue '配置端口' $port

# 按命令行匹配（src.app + 本项目路径），不依赖端口，避免临时改端口后找不到进程
$ours = @(Find-OurServiceProcesses -Root $Root)

if ($ours.Count -eq 0) {
    $listeners = @(Get-ListeningProcess -Port $port)
    if ($listeners.Count -eq 0) {
        Write-Ok "没有检测到正在运行的本项目服务（端口 $port 空闲）"
        Write-Info '如果还有残留窗口，直接关闭「服务运行中」窗口即可'
        exit 0
    }
    $names = ($listeners | ForEach-Object { "$($_.Name)($($_.Id))" }) -join ', '
    Write-Warn "端口 $port 被其它程序占用：$names"
    Write-Info '这不是本项目的服务，为避免误杀不做处理。如需换端口，请修改 .env 中的 SERVER_PORT'
    exit 1
}

foreach ($proc in $ours) {
    Write-Info "准备结束：$($proc.Name) (PID $($proc.Id))"
}

if (-not $Force) {
    $answer = Read-Host '   确认停止服务？(Y/n)'
    if ($answer -and $answer.Trim() -notmatch '^(y|Y|yes|YES|是)$') {
        Write-Warn '已取消'
        exit 0
    }
}

$failed = 0
foreach ($proc in $ours) {
    $code = Invoke-NativeCommand -FilePath 'taskkill' -Arguments @('/PID', "$($proc.Id)", '/T', '/F') -LogPrefix 'taskkill'
    if ($code -eq 0) {
        Write-Ok "已结束 PID $($proc.Id)（含子进程）"
    } else {
        $failed = $failed + 1
        Write-Warn "结束 PID $($proc.Id) 失败（返回码 $code），可手动关闭服务窗口"
    }
}

Start-Sleep -Seconds 2

# 顺手关掉「服务运行中」窗口，避免用户还要手动关一次
$serviceWindows = @(Get-Process cmd -ErrorAction SilentlyContinue |
    Where-Object { $_.MainWindowTitle -like '*闲鱼智能监控系统*' })
foreach ($win in $serviceWindows) {
    try {
        $null = $win.CloseMainWindow()
        Start-Sleep -Milliseconds 500
        if (-not $win.HasExited) { Stop-Process -Id $win.Id -Force -ErrorAction SilentlyContinue }
        Add-Log "closed service window pid=$($win.Id)"
    } catch { }
}

$remaining = @(Find-OurServiceProcesses -Root $Root)
if ($remaining.Count -eq 0) {
    Write-Ok '服务已停止'
    if (-not (Test-PortInUse $port)) { Write-Info "端口 $port 已释放" }
    exit 0
}

Write-Warn "仍有 $($remaining.Count) 个相关进程未结束，请关闭「服务运行中」窗口或重启电脑后重试"
exit 1