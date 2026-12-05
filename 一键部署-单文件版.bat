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
# =============================================================================
# 闲鱼智能监控系统 - Windows 一键部署公共函数库
# 被 deploy.ps1 / start.ps1 / stop.ps1 / update.ps1 / doctor.ps1 共同引用
# 兼容 Windows PowerShell 5.1（Windows 10/11 自带）与 PowerShell 7+
# =============================================================================

$script:LogFile = $null
$script:StepIndex = 0
$script:StepTotal = 0
$script:MirrorEnabled = $true

# -----------------------------------------------------------------------------
# 输出与日志
# -----------------------------------------------------------------------------

function Initialize-ConsoleEnvironment {
    try { $null = & chcp 65001 2>$null } catch { }
    try { [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false) } catch { }
    # 让 Python 子进程统一按 UTF-8 输出，避免中文日志在 GBK 控制台下乱码或抛异常
    $env:PYTHONUTF8 = '1'
    $env:PYTHONIOENCODING = 'utf-8'
    $env:PYTHONUNBUFFERED = '1'
    try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 } catch { }
}

function Start-DeployLog {
    param([string]$Root, [string]$Prefix = 'deploy')
    $dir = Join-Path $Root 'logs'
    if (-not (Test-Path -LiteralPath $dir)) {
        New-Item -ItemType Directory -Force -Path $dir | Out-Null
    }
    $name = "$Prefix-" + (Get-Date -Format 'yyyyMMdd-HHmmss') + '.log'
    $script:LogFile = Join-Path $dir $name
    Add-Content -LiteralPath $script:LogFile -Value ('=' * 72) -Encoding UTF8
    Add-Content -LiteralPath $script:LogFile -Value ("[$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')] 闲鱼监控系统 Windows 部署日志") -Encoding UTF8
    Add-Content -LiteralPath $script:LogFile -Value ("PowerShell: $($PSVersionTable.PSVersion)  系统: $([Environment]::OSVersion.VersionString)") -Encoding UTF8
    return $script:LogFile
}

function Add-Log {
    param([string]$Text)
    if (-not $script:LogFile) { return }
    try {
        Add-Content -LiteralPath $script:LogFile -Value ("{0} {1}" -f (Get-Date -Format 'HH:mm:ss'), $Text) -Encoding UTF8
    } catch { }
}

function Write-Head {
    param([string]$Text)
    Write-Host ''
    Write-Host ('  ' + ('-' * 68)) -ForegroundColor DarkCyan
    Write-Host ("  $Text") -ForegroundColor Cyan
    Write-Host ('  ' + ('-' * 68)) -ForegroundColor DarkCyan
    Add-Log "== $Text"
}

function Write-Step {
    param([string]$Text)
    $prefix = '[*]'
    if ($script:StepTotal -gt 0) {
        $script:StepIndex = $script:StepIndex + 1
        $prefix = "[$($script:StepIndex)/$($script:StepTotal)]"
    }
    Write-Host ''
    Write-Host ("$prefix $Text") -ForegroundColor Yellow
    Add-Log "$prefix $Text"
}

function Write-Ok {
    param([string]$Text)
    Write-Host ("   [OK]  $Text") -ForegroundColor Green
    Add-Log "  [OK] $Text"
}

function Write-Warn {
    param([string]$Text)
    Write-Host ("   [!]   $Text") -ForegroundColor DarkYellow
    Add-Log "  [WARN] $Text"
}

function Write-Fail {
    param([string]$Text)
    Write-Host ("   [X]   $Text") -ForegroundColor Red
    Add-Log "  [FAIL] $Text"
}

function Write-Info {
    param([string]$Text)
    Write-Host ("         $Text") -ForegroundColor Gray
    Add-Log "        $Text"
}

function Get-DisplayWidth {
    param([string]$Text)
    # 中文/全角字符在控制台占两列，'-f' 的宽度对齐会错位，这里按显示宽度计算
    if (-not $Text) { return 0 }
    $width = 0
    foreach ($ch in $Text.ToCharArray()) {
        $code = [int]$ch
        if (($code -ge 0x1100 -and $code -le 0x115F) -or
            ($code -ge 0x2E80 -and $code -le 0xA4CF) -or
            ($code -ge 0xAC00 -and $code -le 0xD7A3) -or
            ($code -ge 0xF900 -and $code -le 0xFAFF) -or
            ($code -ge 0xFE30 -and $code -le 0xFE6F) -or
            ($code -ge 0xFF00 -and $code -le 0xFF60) -or
            ($code -ge 0xFFE0 -and $code -le 0xFFE6)) {
            $width += 2
        } else {
            $width += 1
        }
    }
    return $width
}

function Format-PaddedKey {
    param([string]$Key, [int]$Width = 22)
    $pad = $Width - (Get-DisplayWidth $Key)
    if ($pad -lt 1) { $pad = 1 }
    return ($Key + (' ' * $pad))
}

function Write-KeyValue {
    param([string]$Key, [string]$Value, [string]$Color = 'White')
    Write-Host ("         {0}{1}" -f (Format-PaddedKey $Key), $Value) -ForegroundColor $Color
    Add-Log "        $Key $Value"
}

# -----------------------------------------------------------------------------
# 原生命令调用
# Windows PowerShell 5.1 在 $ErrorActionPreference='Stop' 时，会把原生程序的
# stderr 当作终止错误抛出（NativeCommandError），pip/npm/git 都会踩到。
# 所以所有外部命令统一走下面两个包装函数。
# -----------------------------------------------------------------------------

function Invoke-NativeCommand {
    param(
        [Parameter(Mandatory = $true)][string]$FilePath,
        [string[]]$Arguments = @(),
        [string]$LogPrefix = '',
        [scriptblock]$OnLine = $null
    )
    $previous = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        & $FilePath @Arguments 2>&1 | ForEach-Object {
            $line = "$_"
            if ($LogPrefix) { Add-Log ("{0}: {1}" -f $LogPrefix, $line) }
            if ($OnLine) { & $OnLine $line }
        }
        return [int]$LASTEXITCODE
    } finally {
        $ErrorActionPreference = $previous
    }
}

function Invoke-NativeCapture {
    param(
        [Parameter(Mandatory = $true)][string]$FilePath,
        [string[]]$Arguments = @()
    )
    $previous = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    $collected = @()
    try {
        $collected = @(& $FilePath @Arguments 2>&1 | ForEach-Object { "$_" })
        $code = $LASTEXITCODE
    } catch {
        return [pscustomobject]@{ Output = $_.Exception.Message; ExitCode = -1 }
    } finally {
        $ErrorActionPreference = $previous
    }
    return [pscustomobject]@{
        Output   = ($collected -join "`n")
        Lines    = $collected
        ExitCode = [int]$code
    }
}

# -----------------------------------------------------------------------------
# 基础工具
# -----------------------------------------------------------------------------

function Get-ProjectRoot {
    # 单文件模式：没有 $PSScriptRoot，用启动器传进来的 AIGF_ROOT（.bat 所在目录）
    if ($env:AIGF_ROOT) {
        return (Resolve-Path -LiteralPath $env:AIGF_ROOT).Path.TrimEnd('\')
    }
    return (Get-Location).Path
}

function Test-IsWindows {
    return ([Environment]::OSVersion.Platform -eq [PlatformID]::Win32NT)
}

function Get-CommandPath {
    param([string]$Name)
    $cmd = Get-Command $Name -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    return $null
}

function Test-CommandExists {
    param([string]$Name)
    return ($null -ne (Get-CommandPath $Name))
}

function New-DirectoryIfMissing {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) {
        New-Item -ItemType Directory -Force -Path $Path | Out-Null
    }
    return $Path
}

function Invoke-FileDownload {
    param(
        [string[]]$Urls,
        [string]$Destination,
        [string]$Label = '文件'
    )
    try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 } catch { }
    $dir = Split-Path -Parent $Destination
    if ($dir) { New-DirectoryIfMissing $dir | Out-Null }

    $lastError = ''
    $oldProgress = $ProgressPreference
    $ProgressPreference = 'SilentlyContinue'
    try {
        foreach ($url in $Urls) {
            if ([string]::IsNullOrWhiteSpace($url)) { continue }
            Write-Info "下载 $Label ：$url"
            Add-Log "download $url -> $Destination"
            try {
                if (Test-Path -LiteralPath $Destination) { Remove-Item -LiteralPath $Destination -Force }
                Invoke-WebRequest -Uri $url -OutFile $Destination -UseBasicParsing -TimeoutSec 900
                if ((Test-Path -LiteralPath $Destination) -and ((Get-Item -LiteralPath $Destination).Length -gt 0)) {
                    $sizeMb = [math]::Round((Get-Item -LiteralPath $Destination).Length / 1MB, 1)
                    Write-Ok "$Label 下载完成（$sizeMb MB）"
                    return $true
                }
                $lastError = '下载得到的文件为空'
            } catch {
                $lastError = $_.Exception.Message
                Write-Warn "$Label 下载失败：$lastError"
                Add-Log "download error: $url :: $lastError"
            }
        }
    } finally {
        $ProgressPreference = $oldProgress
    }
    throw "$Label 下载失败：$lastError"
}

function Expand-ZipArchive {
    param(
        [Parameter(Mandatory = $true)][string]$ZipPath,
        [Parameter(Mandatory = $true)][string]$Destination,
        [switch]$Force
    )
    # 不用 Expand-Archive：Windows PowerShell 5.1 在 .NET Framework < 4.7.2 上
    # 带 -Force 会抛 "Cannot find an overload for ExtractToDirectory"，
    # 直接用 ZipFile（.NET 4.5 起就有）并把"覆盖"自己实现，兼容性更稳。
    Add-Type -AssemblyName System.IO.Compression.FileSystem -ErrorAction SilentlyContinue
    if ($Force -and (Test-Path -LiteralPath $Destination)) {
        Remove-Item -LiteralPath $Destination -Recurse -Force -ErrorAction SilentlyContinue
    }
    New-DirectoryIfMissing $Destination | Out-Null

    try {
        [System.IO.Compression.ZipFile]::ExtractToDirectory($ZipPath, $Destination)
        return $true
    } catch {
        Add-Log "ExtractToDirectory failed: $($_.Exception.Message) -> fallback to per-entry"
    }

    $zip = [System.IO.Compression.ZipFile]::OpenRead($ZipPath)
    try {
        foreach ($entry in $zip.Entries) {
            $target = Join-Path $Destination $entry.FullName
            if ([string]::IsNullOrEmpty($entry.Name)) {
                New-DirectoryIfMissing $target | Out-Null
                continue
            }
            $parent = Split-Path -Parent $target
            if ($parent) { New-DirectoryIfMissing $parent | Out-Null }
            [System.IO.Compression.ZipFileExtensions]::ExtractToFile($entry, $target, $true)
        }
    } finally {
        $zip.Dispose()
    }
    return $true
}

function Test-PortInUse {
    param([int]$Port)
    try {
        $conn = Get-NetTCPConnection -LocalPort $Port -State Listen -ErrorAction Stop
        if ($conn) { return $true }
    } catch { }
    return $false
}

function Get-ListeningProcess {
    param([int]$Port)
    $result = @()
    try {
        $conns = Get-NetTCPConnection -LocalPort $Port -State Listen -ErrorAction SilentlyContinue
        foreach ($c in $conns) {
            $procId = $c.OwningProcess
            if (-not $procId) { continue }
            $proc = Get-Process -Id $procId -ErrorAction SilentlyContinue
            if ($proc) {
                $exePath = $null
                try { $exePath = $proc.Path } catch { }
                $result += [pscustomobject]@{
                    Id   = $proc.Id
                    Name = $proc.ProcessName
                    Path = $exePath
                }
            }
        }
    } catch { }
    return $result
}

function Find-FreePort {
    param([int]$StartPort = 8000, [int]$MaxTries = 50)
    $candidate = $StartPort
    for ($i = 0; $i -lt $MaxTries; $i++) {
        if (-not (Test-PortInUse $candidate)) { return $candidate }
        $candidate = $candidate + 1
    }
    return $StartPort
}

function Get-MachineArchitecture {
    $arch = $env:PROCESSOR_ARCHITECTURE
    if ($env:PROCESSOR_ARCHITEW6432) { $arch = $env:PROCESSOR_ARCHITEW6432 }
    if (-not $arch) { $arch = 'AMD64' }
    return $arch
}

function Get-TextFileLines {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) { return @() }
    return @(Get-Content -LiteralPath $Path -Encoding UTF8)
}

function Save-TextFileLines {
    param([string]$Path, [string[]]$Lines)
    # 统一写 UTF-8 无 BOM：.env / .cmd 带 BOM 会导致首个键名或首行命令解析失败
    $encoding = New-Object System.Text.UTF8Encoding($false)
    $content = ($Lines -join "`r`n") + "`r`n"
    [System.IO.File]::WriteAllText($Path, $content, $encoding)
}

# -----------------------------------------------------------------------------
# .env 读写（保留注释结构，只改目标键）
# -----------------------------------------------------------------------------

function Get-DotEnvValue {
    param([string]$Path, [string]$Key, [string]$Default = '')
    foreach ($line in (Get-TextFileLines $Path)) {
        $trimmed = $line.Trim()
        if ($trimmed -match ('^\s*' + [regex]::Escape($Key) + '\s*=\s*(.*)$')) {
            $value = $matches[1].Trim()
            if ($value.Length -ge 2) {
                if (($value.StartsWith('"') -and $value.EndsWith('"')) -or ($value.StartsWith("'") -and $value.EndsWith("'"))) {
                    $value = $value.Substring(1, $value.Length - 2)
                }
            }
            return $value
        }
    }
    return $Default
}

function Set-DotEnvValue {
    param([string]$Path, [string]$Key, [string]$Value)
    $lines = @(Get-TextFileLines $Path)
    if (-not (Test-Path -LiteralPath $Path)) {
        New-Item -ItemType File -Force -Path $Path | Out-Null
    }

    $pattern = '^\s*#?\s*' + [regex]::Escape($Key) + '\s*='
    $replacement = "$Key=$Value"
    $updated = New-Object System.Collections.ArrayList
    $replaced = $false

    foreach ($line in $lines) {
        if (-not $replaced -and ($line -match $pattern)) {
            [void]$updated.Add($replacement)
            $replaced = $true
        } else {
            [void]$updated.Add($line)
        }
    }
    if (-not $replaced) {
        [void]$updated.Add($replacement)
    }

    Save-TextFileLines -Path $Path -Lines $updated.ToArray()
    Add-Log "env set: $Key"
}

function Test-DotEnvKeyConfigured {
    param([string]$Path, [string]$Key)
    $value = Get-DotEnvValue -Path $Path -Key $Key
    if ([string]::IsNullOrWhiteSpace($value)) { return $false }
    if ($value -match '^(sk-\.\.\.|your|xxx|\.\.\.)$') { return $false }
    return $true
}

# -----------------------------------------------------------------------------
# 镜像源
# -----------------------------------------------------------------------------

function Resolve-MirrorPreference {
    param([switch]$NoMirror, [switch]$ForceMirror)
    if ($NoMirror) { $script:MirrorEnabled = $false; return }
    if ($ForceMirror) { $script:MirrorEnabled = $true; return }

    $culture = ''
    try { $culture = (Get-Culture).Name } catch { }
    $locale = ''
    try { $locale = (Get-WinSystemLocale).Name } catch { }
    if ($culture -like 'zh-*' -or $locale -like 'zh-*') {
        $script:MirrorEnabled = $true
    } else {
        $script:MirrorEnabled = $false
    }
}

function Get-PipIndexes {
    if ($script:MirrorEnabled) {
        return @(
            'https://pypi.tuna.tsinghua.edu.cn/simple',
            'https://mirrors.aliyun.com/pypi/simple',
            'https://pypi.org/simple'
        )
    }
    return @('https://pypi.org/simple')
}

function Get-NpmRegistries {
    if ($script:MirrorEnabled) {
        return @('https://registry.npmmirror.com', 'https://registry.npmjs.org')
    }
    return @('https://registry.npmjs.org')
}

# -----------------------------------------------------------------------------
# Python 探测与安装
# -----------------------------------------------------------------------------

function Get-PythonCandidate {
    param([string]$FilePath, [string[]]$CommandArgs = @())

    if ([string]::IsNullOrWhiteSpace($FilePath)) { return $null }
    # 跳过 Microsoft Store 的 python.exe 占位程序（运行会弹应用商店）
    if ($FilePath -like '*\Microsoft\WindowsApps\*') { return $null }
    if (-not (Test-Path -LiteralPath $FilePath)) { return $null }

    $probe = "import sys;print('%d.%d.%d' % sys.version_info[:3]);print(sys.executable)"
    $invokeArgs = @()
    foreach ($a in $CommandArgs) { $invokeArgs += $a }
    $invokeArgs += @('-c', $probe)

    $result = Invoke-NativeCapture -FilePath $FilePath -Arguments $invokeArgs
    if ($result.ExitCode -ne 0) { return $null }

    $lines = @($result.Lines | ForEach-Object { "$_".Trim() } | Where-Object { $_ -ne '' })
    if ($lines.Count -lt 2) { return $null }
    if ($lines[0] -notmatch '^\d+\.\d+\.\d+$') { return $null }

    return [pscustomobject]@{
        Exe         = $lines[1]
        Version     = (New-Object System.Version $lines[0])
        VersionText = $lines[0]
        InvokePath  = $FilePath
        InvokeArgs  = $CommandArgs
    }
}

function Add-PythonCandidate {
    param($Found, [string]$FilePath, [string[]]$CommandArgs = @())
    $candidate = Get-PythonCandidate -FilePath $FilePath -CommandArgs $CommandArgs
    if ($candidate) { [void]$Found.Add($candidate) }
}

function Get-InstalledPythons {
    $found = New-Object System.Collections.ArrayList

    # 1) py launcher：可拿到多个已安装版本
    $pyLauncher = Get-CommandPath 'py'
    if ($pyLauncher) {
        foreach ($tag in @('-3.12', '-3.11', '-3.10', '-3.13', '-3')) {
            Add-PythonCandidate -Found $found -FilePath $pyLauncher -CommandArgs @($tag)
        }
    }

    # 2) PATH 上的 python / python3
    foreach ($name in @('python', 'python3')) {
        $exe = Get-CommandPath $name
        if ($exe) { Add-PythonCandidate -Found $found -FilePath $exe }
    }

    # 3) 常见安装目录（静默安装后 PATH 可能还没刷新）
    $searchRoots = @(
        (Join-Path $env:LOCALAPPDATA 'Programs\Python'),
        'C:\',
        'C:\Program Files',
        'C:\Program Files (x86)'
    )
    foreach ($root in $searchRoots) {
        if (-not $root -or -not (Test-Path -LiteralPath $root)) { continue }
        try {
            $dirs = Get-ChildItem -LiteralPath $root -Directory -Filter 'Python3*' -ErrorAction SilentlyContinue
        } catch { $dirs = @() }
        foreach ($d in $dirs) {
            $exe = Join-Path $d.FullName 'python.exe'
            if (Test-Path -LiteralPath $exe) { Add-PythonCandidate -Found $found -FilePath $exe }
        }
    }

    # 去重（同一个解释器可能被多个来源发现）
    $unique = New-Object System.Collections.ArrayList
    $seen = @{}
    foreach ($c in $found) {
        $key = ($c.Exe).ToLower()
        if (-not $seen.ContainsKey($key)) {
            $seen[$key] = $true
            [void]$unique.Add($c)
        }
    }
    return $unique
}

function Select-PreferredPython {
    param($Candidates)
    $supported = @($Candidates | Where-Object {
            $_.Version.Major -eq 3 -and $_.Version.Minor -ge 10 -and $_.Version.Minor -le 13
        })
    if ($supported.Count -eq 0) { return $null }

    # 优先级：3.12 > 3.11 > 3.10 > 3.13
    foreach ($minor in @(12, 11, 10, 13)) {
        $hit = @($supported | Where-Object { $_.Version.Minor -eq $minor } | Sort-Object -Property Version -Descending)
        if ($hit.Count -gt 0) { return $hit[0] }
    }
    return $supported[0]
}

function Install-PythonRuntime {
    param([string]$Root, [string]$TargetVersion = '3.12.10')

    $installed = $false

    # 方案 A：winget（Windows 10 1809+ / Windows 11 自带）
    if (Test-CommandExists 'winget') {
        Write-Info '尝试通过 winget 安装 Python 3.12 ...'
        $wingetArgs = @(
            'install', '--id', 'Python.Python.3.12', '-e',
            '--scope', 'user',
            '--accept-package-agreements', '--accept-source-agreements',
            '--disable-interactivity'
        )
        $code = Invoke-NativeCommand -FilePath 'winget' -Arguments $wingetArgs -LogPrefix 'winget'
        if ($code -eq 0) {
            Write-Ok 'winget 安装完成'
            $installed = $true
        } else {
            Write-Warn "winget 返回码 $code，改用官方安装包"
        }
    }

    # 方案 B：官方安装包静默安装到当前用户目录（不需要管理员权限）
    if (-not $installed) {
        $installer = Join-Path $env:TEMP "python-$TargetVersion-amd64.exe"
        $urls = @()
        if ($script:MirrorEnabled) {
            $urls += "https://mirrors.huaweicloud.com/python/$TargetVersion/python-$TargetVersion-amd64.exe"
        }
        $urls += "https://www.python.org/ftp/python/$TargetVersion/python-$TargetVersion-amd64.exe"

        Invoke-FileDownload -Urls $urls -Destination $installer -Label 'Python 安装包' | Out-Null

        $minor = ($TargetVersion -split '\.')[1]
        $targetDir = Join-Path $env:LOCALAPPDATA "Programs\Python\Python3$minor"
        Write-Info "静默安装到：$targetDir（仅当前用户，不需要管理员权限）"
        Add-Log "python installer target: $targetDir"

        $argList = @(
            '/quiet',
            'InstallAllUsers=0',
            'PrependPath=1',
            'Include_launcher=1',
            'Include_pip=1',
            'Include_test=0',
            'SimpleInstall=1',
            "TargetDir=$targetDir"
        )
        $proc = Start-Process -FilePath $installer -ArgumentList $argList -Wait -PassThru
        Add-Log "python installer exit code: $($proc.ExitCode)"
        if ($proc.ExitCode -eq 0) {
            Write-Ok 'Python 安装完成'
            $installed = $true
        } else {
            throw "Python 安装程序返回错误码 $($proc.ExitCode)"
        }
    }

    # 刷新 PATH，让本次会话能直接找到新装的 Python
    $machinePath = [Environment]::GetEnvironmentVariable('Path', 'Machine')
    $userPath = [Environment]::GetEnvironmentVariable('Path', 'User')
    $env:Path = "$machinePath;$userPath"

    Start-Sleep -Seconds 2
    return (Select-PreferredPython (Get-InstalledPythons))
}

# -----------------------------------------------------------------------------
# 虚拟环境与依赖
# -----------------------------------------------------------------------------

function New-ProjectVenv {
    param([string]$Root, $Python)
    $venvDir = Join-Path $Root '.venv'
    $venvPython = Join-Path $venvDir 'Scripts\python.exe'

    if (Test-Path -LiteralPath $venvPython) {
        $info = Get-PythonCandidate -FilePath $venvPython
        $verText = ''
        if ($info) { $verText = "（Python $($info.VersionText)）" }
        Write-Ok "已存在虚拟环境 .venv$verText"
        return $venvPython
    }

    if (Test-Path -LiteralPath $venvDir) {
        Write-Warn '虚拟环境目录不完整，正在重建 ...'
        Remove-Item -LiteralPath $venvDir -Recurse -Force -ErrorAction SilentlyContinue
    }

    $invokeArgs = @()
    foreach ($a in $Python.InvokeArgs) { $invokeArgs += $a }
    $invokeArgs += @('-m', 'venv', $venvDir)

    Write-Info "创建虚拟环境：$venvDir"
    Add-Log ("venv cmd: " + $Python.InvokePath + ' ' + ($invokeArgs -join ' '))
    $code = Invoke-NativeCommand -FilePath $Python.InvokePath -Arguments $invokeArgs -LogPrefix 'venv' -OnLine {
        param($line)
        if ($line -match 'Error|error|Traceback') { Write-Host "         $line" -ForegroundColor Red }
    }

    if (-not (Test-Path -LiteralPath $venvPython)) {
        throw "虚拟环境创建失败（返回码 $code，未生成 .venv\Scripts\python.exe）。请确认 Python 安装完整后重试。"
    }
    Write-Ok '虚拟环境创建完成'
    return $venvPython
}

function Invoke-PipInstall {
    param(
        [string]$VenvPython,
        [string[]]$PipArgs,
        [string]$StepLabel = '安装 Python 依赖'
    )
    $indexes = Get-PipIndexes
    $attempt = 0
    foreach ($index in $indexes) {
        $attempt = $attempt + 1
        Write-Info "使用 pip 源：$index"
        $cmdArgs = @('-m', 'pip') + $PipArgs + @(
            '-i', $index,
            '--disable-pip-version-check',
            '--no-warn-script-location',
            '--timeout', '60',
            '--retries', '3'
        )
        Add-Log ("pip: " + $VenvPython + ' ' + ($cmdArgs -join ' '))
        $code = Invoke-NativeCommand -FilePath $VenvPython -Arguments $cmdArgs -LogPrefix 'pip' -OnLine {
            param($line)
            if ($line -match '^(Collecting|Downloading|Installing|Successfully|Building|Using cached|ERROR|error:)') {
                Write-Host ("         $line") -ForegroundColor DarkGray
            }
        }
        if ($code -eq 0) {
            Write-Ok $StepLabel
            return $true
        }
        Write-Warn "第 $attempt 个源失败（返回码 $code）"
    }
    throw "$StepLabel 失败：所有 pip 源均不可用。请检查网络或代理设置后重试。"
}

# -----------------------------------------------------------------------------
# Node.js 与前端构建
# -----------------------------------------------------------------------------

function Get-NodeVersionInfo {
    param([string]$NodeExe)
    if (-not $NodeExe -or -not (Test-Path -LiteralPath $NodeExe)) { return $null }
    $result = Invoke-NativeCapture -FilePath $NodeExe -Arguments @('-v')
    if ($result.ExitCode -ne 0) { return $null }
    $text = "$($result.Output)".Trim()
    if ($text -notmatch '^v(\d+)\.(\d+)\.(\d+)$') { return $null }
    return [pscustomobject]@{
        Exe         = $NodeExe
        Version     = (New-Object System.Version ($text.Substring(1)))
        VersionText = $text
    }
}

function Test-NodeVersionOk {
    param($NodeInfo)
    if (-not $NodeInfo) { return $false }
    $major = $NodeInfo.Version.Major
    $minor = $NodeInfo.Version.Minor
    # web-ui 使用 Vite 7：要求 ^20.19.0 || >=22.12.0
    if ($major -eq 20) { return ($minor -ge 19) }
    if ($major -eq 22) { return ($minor -ge 12) }
    return ($major -ge 23)
}

function Get-NpmCommandFor {
    param([string]$NodeExe)
    $dir = Split-Path -Parent $NodeExe
    $candidate = Join-Path $dir 'npm.cmd'
    if (Test-Path -LiteralPath $candidate) { return $candidate }
    return (Get-CommandPath 'npm.cmd')
}

function Get-PortableNode {
    param([string]$Root)
    $toolsDir = Join-Path $Root 'tools\node'
    if (-not (Test-Path -LiteralPath $toolsDir)) { return $null }
    $exe = Get-ChildItem -LiteralPath $toolsDir -Recurse -Filter 'node.exe' -ErrorAction SilentlyContinue |
        Select-Object -First 1
    if (-not $exe) { return $null }
    return (Get-NodeVersionInfo $exe.FullName)
}

function Install-PortableNode {
    param([string]$Root)
    $toolsDir = New-DirectoryIfMissing (Join-Path $Root 'tools\node')
    $versions = @('v22.20.0', 'v20.19.1')
    $archTag = 'win-x64'
    if ((Get-MachineArchitecture) -like 'ARM64') { $archTag = 'win-arm64' }

    foreach ($ver in $versions) {
        $zipName = "node-$ver-$archTag.zip"
        $urls = @()
        if ($script:MirrorEnabled) {
            $urls += "https://registry.npmmirror.com/-/binary/node/$ver/$zipName"
        }
        $urls += "https://nodejs.org/dist/$ver/$zipName"

        $zipPath = Join-Path $env:TEMP $zipName
        try {
            Invoke-FileDownload -Urls $urls -Destination $zipPath -Label "Node.js $ver" | Out-Null
        } catch {
            Write-Warn "Node.js $ver 下载失败，尝试下一个版本"
            continue
        }
        Write-Info "解压到：$toolsDir"
        Add-Log "expand $zipPath -> $toolsDir"
        Expand-ZipArchive -ZipPath $zipPath -Destination $toolsDir -Force | Out-Null
        Remove-Item -LiteralPath $zipPath -Force -ErrorAction SilentlyContinue
        $found = Get-PortableNode -Root $Root
        if ($found) { return $found }
    }
    return $null
}

function Resolve-NodeToolchain {
    param([string]$Root, [switch]$NoDownload)

    $pathNode = Get-CommandPath 'node'
    if ($pathNode) {
        $info = Get-NodeVersionInfo $pathNode
        if (Test-NodeVersionOk $info) {
            return [pscustomobject]@{ Node = $info; NpmCmd = (Get-NpmCommandFor $info.Exe); Source = '系统 PATH' }
        }
        if ($info) {
            Write-Warn "系统 Node.js 版本为 $($info.VersionText)，低于前端构建要求（需要 20.19+ 或 22.12+）"
        }
    }

    $portable = Get-PortableNode -Root $Root
    if ($portable -and (Test-NodeVersionOk $portable)) {
        return [pscustomobject]@{ Node = $portable; NpmCmd = (Get-NpmCommandFor $portable.Exe); Source = '内置便携版' }
    }

    if ($NoDownload) { return $null }

    Write-Info '未检测到可用的 Node.js，开始下载便携版（免安装，不写注册表）...'
    $installed = Install-PortableNode -Root $Root
    if (-not $installed) { return $null }
    Write-Ok "便携版 Node.js 就绪：$($installed.VersionText)"
    return [pscustomobject]@{ Node = $installed; NpmCmd = (Get-NpmCommandFor $installed.Exe); Source = '内置便携版' }
}

function Invoke-FrontendBuild {
    param([string]$Root, $Toolchain, [switch]$Force)

    $distIndex = Join-Path $Root 'dist\index.html'
    if ((Test-Path -LiteralPath $distIndex) -and -not $Force) {
        Write-Ok '前端构建产物已存在（dist\index.html），跳过构建'
        return $true
    }

    $webDir = Join-Path $Root 'web-ui'
    if (-not (Test-Path -LiteralPath $webDir)) {
        throw '未找到 web-ui 目录，无法构建前端。请确认下载的是完整项目。'
    }
    if (-not $Toolchain) {
        throw '未找到可用的 Node.js，无法构建前端。请安装 Node.js 20.19+/22.12+ 后重试。'
    }

    $nodeExe = $Toolchain.Node.Exe
    $env:Path = (Split-Path -Parent $nodeExe) + ';' + $env:Path

    $registries = Get-NpmRegistries
    $buildOk = $false
    foreach ($registry in $registries) {
        Push-Location $webDir
        try {
            $hasLock = Test-Path -LiteralPath (Join-Path $webDir 'package-lock.json')
            $installArgs = @()
            if ($hasLock) { $installArgs += 'ci' } else { $installArgs += 'install' }
            $installArgs += @('--registry', $registry, '--no-audit', '--no-fund', '--loglevel', 'error')

            Write-Info "安装前端依赖（npm $($installArgs[0])，源：$registry）"
            Add-Log ("npm: " + $Toolchain.NpmCmd + ' ' + ($installArgs -join ' '))
            $code = Invoke-NativeCommand -FilePath $Toolchain.NpmCmd -Arguments $installArgs -LogPrefix 'npm' -OnLine {
                param($line)
                if ($line -match '(added \d+|packages in|audited|ERR!|npm error)') {
                    Write-Host ("         $line") -ForegroundColor DarkGray
                }
            }
            if ($code -ne 0) {
                Write-Warn "npm 依赖安装失败（源：$registry，返回码 $code）"
                continue
            }
            Write-Ok '前端依赖安装完成'

            Write-Info '构建前端（vue-tsc + vite build，约 30-90 秒）'
            $buildCode = Invoke-NativeCommand -FilePath $Toolchain.NpmCmd -Arguments @('run', 'build') -LogPrefix 'build' -OnLine {
                param($line)
                if ($line -match '(built in|error|Error|modules transformed|vite v)') {
                    Write-Host ("         $line") -ForegroundColor DarkGray
                }
            }
            if ($buildCode -ne 0) {
                Write-Warn "前端构建失败（返回码 $buildCode）"
                continue
            }
            $buildOk = $true
        } finally {
            Pop-Location
        }
        if ($buildOk) { break }
    }

    if (-not $buildOk) {
        throw '前端构建失败。请查看上方 npm 输出，或手动执行：cd web-ui && npm install && npm run build'
    }

    if (-not (Test-Path -LiteralPath $distIndex)) {
        throw '前端构建完成但未找到 dist\index.html，请检查 vite.config.ts 的 outDir 配置。'
    }
    Write-Ok '前端构建完成（产物：dist\）'
    return $true
}

# -----------------------------------------------------------------------------
# 浏览器内核
# -----------------------------------------------------------------------------

function Get-SystemBrowser {
    $result = [pscustomobject]@{ Chrome = $null; Edge = $null }

    $chromePaths = @(
        (Join-Path $env:ProgramFiles 'Google\Chrome\Application\chrome.exe'),
        (Join-Path ${env:ProgramFiles(x86)} 'Google\Chrome\Application\chrome.exe'),
        (Join-Path $env:LOCALAPPDATA 'Google\Chrome\Application\chrome.exe')
    )
    foreach ($p in $chromePaths) {
        if ($p -and (Test-Path -LiteralPath $p)) { $result.Chrome = $p; break }
    }
    if (-not $result.Chrome) {
        try {
            $key = Get-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\chrome.exe' -ErrorAction Stop
            if ($key.'(default)' -and (Test-Path -LiteralPath $key.'(default)')) { $result.Chrome = $key.'(default)' }
        } catch { }
    }

    $edgePaths = @(
        (Join-Path ${env:ProgramFiles(x86)} 'Microsoft\Edge\Application\msedge.exe'),
        (Join-Path $env:ProgramFiles 'Microsoft\Edge\Application\msedge.exe')
    )
    foreach ($p in $edgePaths) {
        if ($p -and (Test-Path -LiteralPath $p)) { $result.Edge = $p; break }
    }
    if (-not $result.Edge) {
        try {
            $key = Get-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\msedge.exe' -ErrorAction Stop
            if ($key.'(default)' -and (Test-Path -LiteralPath $key.'(default)')) { $result.Edge = $key.'(default)' }
        } catch { }
    }

    return $result
}

# -----------------------------------------------------------------------------
# 项目源码定位与自动获取
# 场景：用户手里只有一个 .bat（或只把脚本放进了空目录），项目代码并不在。
# -----------------------------------------------------------------------------

function Test-ProjectRoot {
    param([string]$Path)
    if (-not $Path) { return $false }
    if (-not (Test-Path -LiteralPath (Join-Path $Path 'src\app.py'))) { return $false }
    if (Test-Path -LiteralPath (Join-Path $Path 'requirements-runtime.txt')) { return $true }
    if (Test-Path -LiteralPath (Join-Path $Path 'requirements.txt')) { return $true }
    return $false
}

function Find-ProjectSubdirectory {
    param([string]$Root)
    # 常见情况：用户把 bat 放在解压后的外层目录，项目其实在一层子目录里
    $hits = @()
    foreach ($dir in (Get-ChildItem -LiteralPath $Root -Directory -ErrorAction SilentlyContinue)) {
        if (Test-ProjectRoot $dir.FullName) { $hits += $dir.FullName }
    }
    if ($hits.Count -eq 1) { return $hits[0] }
    return $null
}

function Get-ProjectSourceArchiveUrls {
    # 注意：本仓库默认分支是 master，用 main 会 404
    $urls = @(
        'https://codeload.github.com/Usagi-org/ai-goofish-monitor/zip/refs/heads/master',
        'https://github.com/Usagi-org/ai-goofish-monitor/archive/refs/heads/master.zip'
    )
    if ($script:MirrorEnabled) {
        $urls += 'https://ghproxy.net/https://github.com/Usagi-org/ai-goofish-monitor/archive/refs/heads/master.zip'
        $urls += 'https://ghfast.top/https://github.com/Usagi-org/ai-goofish-monitor/archive/refs/heads/master.zip'
    }
    return $urls
}

function Install-ProjectSource {
    param([string]$Root)

    $zipPath = Join-Path $env:TEMP 'ai-goofish-monitor-source.zip'
    Invoke-FileDownload -Urls (Get-ProjectSourceArchiveUrls) -Destination $zipPath -Label '项目源码包' | Out-Null

    $extractDir = Join-Path $env:TEMP ('ai-goofish-src-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
    try {
        Expand-ZipArchive -ZipPath $zipPath -Destination $extractDir -Force | Out-Null
        $inner = Get-ChildItem -LiteralPath $extractDir -Directory -ErrorAction SilentlyContinue |
            Select-Object -First 1
        if (-not $inner -or -not (Test-ProjectRoot $inner.FullName)) {
            throw '源码包解压后没有找到项目文件（src\app.py）'
        }
        New-DirectoryIfMissing $Root | Out-Null
        # 用 robocopy 合并，避免 Move-Item 撞到已存在的目录（例如上次失败留下的 .venv）
        $code = Invoke-NativeCommand -FilePath 'robocopy' `
            -Arguments @($inner.FullName, $Root, '/E', '/R:1', '/W:1', '/NFL', '/NDL', '/NJH', '/NJS', '/NP') `
            -LogPrefix 'robocopy'
        if ($code -ge 8) { throw "复制项目文件失败（robocopy 返回码 $code）" }
    } finally {
        Remove-Item -LiteralPath $extractDir -Recurse -Force -ErrorAction SilentlyContinue
        Remove-Item -LiteralPath $zipPath -Force -ErrorAction SilentlyContinue
    }
    return (Test-ProjectRoot $Root)
}

# -----------------------------------------------------------------------------
# 服务进程管理
# -----------------------------------------------------------------------------

function Test-ProcessIsOurService {
    param([int]$ProcessId, [string]$Root)
    # 判断某个进程是不是本项目启动的后端（uvicorn src.app）
    # 注意：venv 的 python.exe 可能是符号链接，Get-Process.Path 会解析到基础解释器，
    #      因此不能只看可执行文件路径，必须看命令行。
    try {
        $cim = Get-CimInstance Win32_Process -Filter "ProcessId = $ProcessId" -ErrorAction Stop
    } catch {
        return $false
    }
    if (-not $cim -or -not $cim.CommandLine) { return $false }
    $cmdLine = $cim.CommandLine
    if ($cmdLine -notmatch 'src\.app') { return $false }
    if ($Root -and $cmdLine.ToLower().Contains($Root.ToLower())) { return $true }
    return ($cmdLine.ToLower().Contains('\.venv\scripts\python.exe'))
}

function Find-OurServiceProcesses {
    param([string]$Root, [int]$Port = 0)
    try {
        $candidates = Get-CimInstance Win32_Process -Filter "Name like '%python%'" -ErrorAction Stop
    } catch {
        $candidates = @()
    }

    $matched = @()
    foreach ($c in $candidates) {
        if (-not $c.CommandLine) { continue }
        if ($c.CommandLine -notmatch 'src\.app') { continue }
        if ($Root -and -not $c.CommandLine.ToLower().Contains($Root.ToLower())) { continue }
        $matched += [pscustomobject]@{
            Id     = [int]$c.ProcessId
            Parent = [int]$c.ParentProcessId
            Name   = [System.IO.Path]::GetFileNameWithoutExtension($c.Name)
            Path   = $c.ExecutablePath
        }
    }

    # Windows 下 venv 的 python.exe 是个转发器，会再起一个同命令行的子进程，
    # 只保留顶层进程，结束父进程时用 /T 连子进程一起收掉。
    $ids = @{}
    foreach ($m in $matched) { $ids[[string]$m.Id] = $true }

    $result = @()
    foreach ($m in $matched) {
        if ($ids.ContainsKey([string]$m.Parent)) { continue }
        $result += $m
    }
    return $result
}

function Get-ServicePort {
    param([string]$Root)
    $envPath = Join-Path $Root '.env'
    $port = 8000
    $fromEnv = Get-DotEnvValue -Path $envPath -Key 'SERVER_PORT' -Default ''
    if ($fromEnv -match '^\d+$' -and [int]$fromEnv -gt 0) { $port = [int]$fromEnv }
    return $port
}

function Get-RuntimeFile {
    param([string]$Root, [string]$Name)
    $dir = Join-Path $Root '.runtime'
    return (Join-Path $dir $Name)
}

function Write-ServeLauncher {
    param([string]$Root, [string]$VenvPython, [int]$Port = 0, [string]$BindHost = '127.0.0.1')
    $runtimeDir = New-DirectoryIfMissing (Join-Path $Root '.runtime')
    $serveCmd = Join-Path $runtimeDir 'serve.cmd'
    if ($Port -le 0) { $Port = 8000 }
    if ([string]::IsNullOrWhiteSpace($BindHost)) { $BindHost = '127.0.0.1' }
    $lines = @(
        '@echo off',
        'chcp 65001 >nul',
        'title 闲鱼智能监控系统 - 服务运行中（关闭本窗口即停止）',
        "cd /d `"$Root`"",
        'set PYTHONUTF8=1',
        'set PYTHONIOENCODING=utf-8',
        'set PYTHONUNBUFFERED=1'
    )

    # 便携包可能自带 Chromium：指定浏览器目录，避免去读用户目录
    $bundledBrowsers = Join-Path $Root 'tools\ms-playwright'
    if (Test-Path -LiteralPath $bundledBrowsers) {
        $lines += "set PLAYWRIGHT_BROWSERS_PATH=$bundledBrowsers"
    }

    $lines += @(
        "`"$VenvPython`" -m uvicorn src.app:app --host $BindHost --port $Port --log-level info",
        'echo.',
        'echo [服务已停止] 需要重新启动请双击「一键启动.bat」。按任意键关闭窗口。',
        'pause >nul'
    )
    Save-TextFileLines -Path $serveCmd -Lines $lines
    return $serveCmd
}

function Wait-ServiceHealthy {
    param([string]$Url, [int]$TimeoutSeconds = 90)
    $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
    while ((Get-Date) -lt $deadline) {
        Start-Sleep -Milliseconds 800
        try {
            $resp = Invoke-WebRequest -Uri "$Url/health" -UseBasicParsing -TimeoutSec 3
            if ($resp.StatusCode -eq 200) { return $true }
        } catch { }
    }
    return $false
}
$ErrorActionPreference = 'Stop'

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