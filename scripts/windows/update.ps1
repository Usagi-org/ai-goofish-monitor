# =============================================================================
# 闲鱼智能监控系统 - 一键更新（拉取最新代码 → 更新依赖 → 重建前端 → 重启）
# 用法：双击项目根目录的「一键更新.bat」
# 要求：项目是通过 git clone 得到的；否则请下载新版本压缩包覆盖安装
# =============================================================================

[CmdletBinding()]
param(
    [switch]$Force,
    [switch]$NoStart
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '_common.ps1')
Initialize-ConsoleEnvironment

$Root = Get-ProjectRoot
$logPath = Start-DeployLog -Root $Root -Prefix 'update'

Write-Head '闲鱼智能监控系统 · 一键更新'
Write-KeyValue '项目目录' $Root
Write-KeyValue '日志文件' $logPath

try {
    if (-not (Test-Path -LiteralPath (Join-Path $Root '.git'))) {
        Write-Warn '当前目录不是 git 仓库，无法自动更新'
        Write-Info '请到 GitHub 下载最新版本压缩包，解压后仅替换代码文件；'
        Write-Info '注意保留自己的 .env、state\、data\、config.json、prompts\ 目录。'
        Write-Info '下载地址：https://github.com/Usagi-org/ai-goofish-monitor  →  Code  →  Download ZIP'
        exit 1
    }

    $git = Get-CommandPath 'git'
    if (-not $git) {
        throw '未检测到 git。请安装 Git for Windows 后重试：https://git-scm.com/download/win'
    }

    Push-Location $Root
    try {
        $before = (Invoke-NativeCapture -FilePath $git -Arguments @('rev-parse', '--short', 'HEAD')).Output.Trim()
        Write-KeyValue '当前版本' $before

        $status = (Invoke-NativeCapture -FilePath $git -Arguments @('status', '--porcelain')).Output
        $dirty = @($status -split "`n" | Where-Object { $_.Trim() -ne '' })
        if ($dirty.Count -gt 0) {
            Write-Warn "检测到 $($dirty.Count) 个本地改动文件："
            $dirty | Select-Object -First 8 | ForEach-Object { Write-Host "         $_" -ForegroundColor DarkGray }
            if (-not $Force) {
                Write-Warn '为保护你的改动，已停止更新（可先提交/备份这些改动，或加 -Force 强制覆盖）'
                exit 1
            }
            Write-Warn '已指定 -Force，将丢弃本地改动后继续'
            Invoke-NativeCommand -FilePath $git -Arguments @('checkout', '--', '.') -LogPrefix 'git' | Out-Null
        }

        Write-Info '正在拉取最新代码 ...'
        $pullCode = Invoke-NativeCommand -FilePath $git -Arguments @('pull', '--ff-only') -LogPrefix 'git' -OnLine {
            param($line)
            if ($line.Trim() -ne '') { Write-Host "         $line" -ForegroundColor DarkGray }
        }
        if ($pullCode -ne 0) {
            throw 'git pull 失败。请检查网络（或代理）后重试；若提示存在冲突，可删除项目目录重新下载。'
        }

        $after = (Invoke-NativeCapture -FilePath $git -Arguments @('rev-parse', '--short', 'HEAD')).Output.Trim()
        if ($after -eq $before) {
            Write-Ok "已是最新版本（$after）"
            Write-Info '依赖与前端仍会重新校验一次'
        } else {
            Write-Ok "代码已更新：$before → $after"
        }
    } finally {
        Pop-Location
    }

    # 停掉正在运行的服务，避免旧进程占用端口
    $port = Get-ServicePort -Root $Root
    if (Test-PortInUse $port) {
        Write-Info '停止正在运行的服务 ...'
        & (Join-Path $PSScriptRoot 'stop.ps1') -Force | Out-Null
        Start-Sleep -Seconds 1
    }

    Write-Info '开始同步依赖与前端（复用一键部署流程）...'
    $deployScript = Join-Path $PSScriptRoot 'deploy.ps1'
    $deployArgs = @('-ForceFrontend', '-Yes')
    if ($NoStart) { $deployArgs += '-NoStart' }
    & $deployScript @deployArgs
    exit $LASTEXITCODE
} catch {
    Write-Fail $_.Exception.Message
    Add-Log "FATAL: $($_.Exception.Message)"
    Write-Host ''
    Write-Host "  更新未完成，完整日志：$logPath" -ForegroundColor Gray
    exit 1
}