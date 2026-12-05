# =============================================================================
# 生成「单文件版」一键部署脚本：一键部署-单文件版.bat
#
# 用途：把 _common.ps1 + deploy.ps1 合成一个 .bat，给下面两种人用：
#   1. 手上只有一个脚本文件、没有整个 scripts\windows 目录的人
#   2. 机器上被组策略/系统策略限制了脚本执行（running scripts is disabled）的人
#      —— 这个 .bat 用 powershell -Command 读取自身内容执行，不落地 .ps1 文件，
#         执行策略（ExecutionPolicy）管不到，也不需要改任何系统设置。
#
# 用法（在项目根目录）：
#   powershell -ExecutionPolicy Bypass -File scripts\windows\build-onefile-bat.ps1
# 产物：仓库根目录的 一键部署-单文件版.bat（放到项目根目录双击即可）
# =============================================================================

[CmdletBinding()]
param(
    [string]$OutputPath = ''
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '_common.ps1')
Initialize-ConsoleEnvironment

$Root = Get-ProjectRoot
$commonPath = Join-Path $PSScriptRoot '_common.ps1'
$deployPath = Join-Path $PSScriptRoot 'deploy.ps1'
if (-not $OutputPath) { $OutputPath = Join-Path $Root '一键部署-单文件版.bat' }

Write-Head '生成单文件版部署脚本'

$common = Get-Content -LiteralPath $commonPath -Raw -Encoding UTF8
$deploy = Get-Content -LiteralPath $deployPath -Raw -Encoding UTF8

# 1) 去掉 deploy.ps1 的头部（注释 + param 块），从第一行可执行语句开始
$marker = '$ErrorActionPreference = ''Stop'''
$markerIndex = $deploy.IndexOf($marker)
if ($markerIndex -lt 0) { throw "deploy.ps1 结构变化：找不到 $marker" }
$deployBody = $deploy.Substring($markerIndex)

# 2) 去掉 dot-source（单文件里已经没有 _common.ps1 可加载）
$dotSourcePattern = '(?m)^\. \(Join-Path \$PSScriptRoot ''_common\.ps1''\)\r?\n'
$deployBody = [regex]::Replace($deployBody, $dotSourcePattern, '')

# 3) 项目根：单文件模式下没有 $PSScriptRoot，用 .bat 传入的 AIGF_ROOT
$oldRootFunc = @'
function Get-ProjectRoot {
    # 本文件位于 <项目根>\scripts\windows\_common.ps1
    return (Split-Path -Parent (Split-Path -Parent $PSScriptRoot))
}
'@
$newRootFunc = @'
function Get-ProjectRoot {
    # 单文件模式：没有 $PSScriptRoot，用启动器传进来的 AIGF_ROOT（.bat 所在目录）
    if ($env:AIGF_ROOT) {
        return (Resolve-Path -LiteralPath $env:AIGF_ROOT).Path.TrimEnd('\')
    }
    return (Get-Location).Path
}
'@
$oldNorm = $oldRootFunc -replace "`r`n", "`n"
$commonNorm = $common -replace "`r`n", "`n"
if (-not $commonNorm.Contains($oldNorm)) { throw 'Get-ProjectRoot 结构变化：无法替换为单文件版本' }
$common = $commonNorm.Replace($oldNorm, ($newRootFunc -replace "`r`n", "`n"))

# 4) 单文件版的参数：param 声明 + 从 .bat 传来的 AIGF_ARGS 解析开关
#    为什么不在 .bat 里直接 -Yes -NoStart：数组 splat 是位置传参，会被当成 Port 的值。
$header = @'
param(
    [switch]$Yes,
    [switch]$NoStart,
    [switch]$NoBrowser,
    [switch]$NoMirror,
    [switch]$ForceFrontend,
    [int]$Port = 0
)

# 单文件模式：开关由 .bat 通过环境变量 AIGF_ARGS 传入，这里解析
if ($env:AIGF_ARGS) {
    $__tokens = @($env:AIGF_ARGS.Trim() -split '\s+' | Where-Object { $_ -ne '' })
    for ($__i = 0; $__i -lt $__tokens.Count; $__i++) {
        switch ($__tokens[$__i]) {
            '-Yes' { $Yes = $true }
            '-NoStart' { $NoStart = $true }
            '-NoBrowser' { $NoBrowser = $true }
            '-NoMirror' { $NoMirror = $true }
            '-ForceFrontend' { $ForceFrontend = $true }
            '-Port' {
                if (($__i + 1) -lt $__tokens.Count -and $__tokens[$__i + 1] -match '^\d+$') {
                    $Port = [int]$__tokens[$__i + 1]
                    $__i = $__i + 1
                }
            }
        }
    }
}

'@

$payload = ($header + $common + "`n" + $deployBody) -replace "`r`n", "`n"

# 5) 生成 .bat：cmd 只执行到 exit /b，后面的 PowerShell 内容由 -Command 读取自身执行
$stub = @'
@echo off
rem ===========================================================================
rem 本文件由 scripts\windows\build-onefile-bat.ps1 自动生成，请勿手改。
rem 改逻辑请改 scripts\windows\_common.ps1 / deploy.ps1，然后重新生成。
rem ===========================================================================
chcp 65001 >nul
setlocal
set "AIGF_ROOT=%~dp0"
set "AIGF_ARGS=%*"
title 闲鱼智能监控系统 - 一键部署
powershell -NoProfile -ExecutionPolicy Bypass -Command "$p='%~f0'; $env:AIGF_ROOT='%~dp0'; $env:AIGF_ARGS='%*'; $c=[Text.Encoding]::UTF8.GetString([IO.File]::ReadAllBytes($p)); $i=$c.LastIndexOf('#PS-BEGIN'); $t=$c.Substring($i+9).TrimStart(); $sb=[scriptblock]::Create($t); & $sb"
set "RC=%ERRORLEVEL%"
echo.
if not "%RC%"=="0" (
    echo [!] 部署未完成，请按上面提示处理，或查看 logs 目录下的日志。
) else (
    echo [OK] 完成。
)
echo.
echo 按任意键关闭本窗口...
pause >nul
endlocal & exit /b %RC%
exit /b 0
#PS-BEGIN

'@

$bat = ($stub -replace "`r`n", "`n") + $payload
$encoding = New-Object System.Text.UTF8Encoding($false)   # .bat 必须是 UTF-8 无 BOM
[System.IO.File]::WriteAllText($OutputPath, ($bat -replace "`n", "`r`n"), $encoding)

$sizeKb = [math]::Round((Get-Item -LiteralPath $OutputPath).Length / 1KB, 1)
Write-Ok "已生成：$OutputPath（$sizeKb KB）"
Write-Info '把它放到项目根目录，双击即可；也可以带参数运行：'
Write-Info '  一键部署-单文件版.bat -NoStart'
Write-Info '  一键部署-单文件版.bat -NoMirror -ForceFrontend'
exit 0