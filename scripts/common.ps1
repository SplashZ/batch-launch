#requires -Version 5.1
Set-StrictMode -Version Latest

function Initialize-ConsoleEnvironment {
    try {
        [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false)
        $script:OutputEncoding = New-Object System.Text.UTF8Encoding($false)
    } catch {
        # 非交互控制台可能不支持设置 OutputEncoding，安全忽略
    }
}

function Get-ProjectRoot {
    param(
        [string]$ScriptDir = $PSScriptRoot
    )
    return [System.IO.Path]::GetDirectoryName($ScriptDir)
}

function Read-Utf8Text {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Path
    )
    $utf8 = New-Object System.Text.UTF8Encoding($false)
    return [System.IO.File]::ReadAllText($Path, $utf8)
}

function Write-Utf8Text {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Path,
        [Parameter(Mandatory = $true)]
        [string]$Content
    )
    $dir = [System.IO.Path]::GetDirectoryName($Path)
    if ($dir -and -not (Test-Path -LiteralPath $dir -PathType Container)) {
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
    }
    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText($Path, $Content, $utf8NoBom)
}

function Test-PropertyExists {
    param(
        [Parameter(Mandatory = $true)]
        $Object,
        [Parameter(Mandatory = $true)]
        [string]$Name
    )
    if ($null -eq $Object) { return $false }
    if ($Object -is [System.Collections.IDictionary]) {
        return $Object.Contains($Name)
    }
    return ($null -ne $Object.PSObject.Properties[$Name])
}

function Get-OptionalPropertyValue {
    param(
        $Object,
        [Parameter(Mandatory = $true)]
        [string]$Name,
        $DefaultValue = $null
    )
    if (-not (Test-PropertyExists -Object $Object -Name $Name)) {
        return $DefaultValue
    }
    $val = $Object.$Name
    if ($null -eq $val) {
        return $DefaultValue
    }
    return $val
}

function Resolve-AppPath {
    param(
        [string]$RawPath
    )
    if ([string]::IsNullOrWhiteSpace($RawPath)) {
        return ''
    }
    $cleaned = $RawPath.Trim().Trim('"')
    $expanded = [Environment]::ExpandEnvironmentVariables($cleaned)
    $normalized = $expanded -replace '/', '\'
    return $normalized
}

function Get-NormalizedComparisonPath {
    param(
        [string]$Path
    )
    $resolved = Resolve-AppPath -RawPath $Path
    if ([string]::IsNullOrWhiteSpace($resolved)) {
        return ''
    }
    try {
        return [System.IO.Path]::GetFullPath($resolved).ToLowerInvariant()
    } catch {
        return $resolved.ToLowerInvariant()
    }
}

function Get-ShortcutInfo {
    param(
        [Parameter(Mandatory = $true)]
        [string]$ShortcutPath
    )
    $shell = $null
    $shortcut = $null
    try {
        $shell = New-Object -ComObject WScript.Shell
        $shortcut = $shell.CreateShortcut($ShortcutPath)
        return [PSCustomObject]@{
            TargetPath       = [string]$shortcut.TargetPath
            Arguments        = [string]$shortcut.Arguments
            WorkingDirectory = [string]$shortcut.WorkingDirectory
            Description      = [string]$shortcut.Description
        }
    } finally {
        if ($null -ne $shortcut) {
            [void][System.Runtime.InteropServices.Marshal]::ReleaseComObject($shortcut)
        }
        if ($null -ne $shell) {
            [void][System.Runtime.InteropServices.Marshal]::ReleaseComObject($shell)
        }
    }
}

function Normalize-ProcessName {
    param(
        [string]$Name
    )
    if ([string]::IsNullOrWhiteSpace($Name)) {
        return $null
    }
    $trimmed = $Name.Trim().Trim('"')
    if ($trimmed.EndsWith('.exe', [System.StringComparison]::OrdinalIgnoreCase)) {
        $trimmed = $trimmed.Substring(0, $trimmed.Length - 4)
    }
    if ([string]::IsNullOrWhiteSpace($trimmed)) {
        return $null
    }
    return $trimmed
}

function Infer-ProcessName {
    param(
        [Parameter(Mandatory = $true)]
        [string]$AppPath
    )
    $resolved = Resolve-AppPath -RawPath $AppPath
    if ([string]::IsNullOrWhiteSpace($resolved)) {
        return $null
    }

    $ext = [System.IO.Path]::GetExtension($resolved).ToLowerInvariant()
    if ($ext -eq '.exe') {
        return (Normalize-ProcessName -Name ([System.IO.Path]::GetFileNameWithoutExtension($resolved)))
    }

    if ($ext -eq '.lnk' -and (Test-Path -LiteralPath $resolved -PathType Leaf)) {
        try {
            $info = Get-ShortcutInfo -ShortcutPath $resolved
            $targetPath = Resolve-AppPath -RawPath $info.TargetPath
            $targetFileName = if ($targetPath) { [System.IO.Path]::GetFileName($targetPath) } else { '' }

            # 兼容 Squirrel / Electron 应用（如 Update.exe --processStart Discord.exe）
            if ($targetFileName -ieq 'Update.exe' -and -not [string]::IsNullOrWhiteSpace($info.Arguments)) {
                $match = [regex]::Match(
                    $info.Arguments,
                    '--processStart(?:AndWait)?\s+(?:"([^"]+)"|(\S+))',
                    [System.Text.RegularExpressions.RegexOptions]::IgnoreCase
                )
                if ($match.Success) {
                    $argExe = if ($match.Groups[1].Success) { $match.Groups[1].Value } else { $match.Groups[2].Value }
                    $argExeName = [System.IO.Path]::GetFileName($argExe)
                    return (Normalize-ProcessName -Name $argExeName)
                }
            }

            if ($targetPath -and ([System.IO.Path]::GetExtension($targetPath).ToLowerInvariant() -eq '.exe')) {
                return (Normalize-ProcessName -Name ([System.IO.Path]::GetFileNameWithoutExtension($targetPath)))
            }
        } catch {
            return $null
        }
    }

    return $null
}

function Test-AppRunning {
    param(
        [Parameter(Mandatory = $true)]
        [string[]]$ProcessNames
    )
    $currentSessionId = $null
    try {
        $currentSessionId = [System.Diagnostics.Process]::GetCurrentProcess().SessionId
    } catch {
        $currentSessionId = $null
    }

    foreach ($rawName in $ProcessNames) {
        $name = Normalize-ProcessName -Name $rawName
        if ([string]::IsNullOrWhiteSpace($name)) { continue }

        $procs = @(Get-Process -Name $name -ErrorAction SilentlyContinue)
        if ($procs.Count -eq 0) { continue }

        if ($null -eq $currentSessionId) {
            return $name
        }

        foreach ($p in $procs) {
            try {
                if ($p.SessionId -eq $currentSessionId) {
                    return $name
                }
            } catch {
                # 无法读取 SessionId 时保守视为正在运行
                return $name
            }
        }
    }

    return $null
}

function Read-AppConfig {
    param(
        [Parameter(Mandatory = $true)]
        [string]$ConfigPath
    )
    if (-not (Test-Path -LiteralPath $ConfigPath -PathType Leaf)) {
        throw [System.IO.FileNotFoundException]::new("未找到配置文件: $ConfigPath")
    }

    $rawText = Read-Utf8Text -Path $ConfigPath
    if ([string]::IsNullOrWhiteSpace($rawText)) {
        throw [System.FormatException]::new("配置文件内容为空: $ConfigPath")
    }

    try {
        $parsed = $rawText | ConvertFrom-Json -ErrorAction Stop
    } catch {
        $msg = @(
            "配置文件 JSON 格式解析失败: $ConfigPath"
            "错误详情: $($_.Exception.Message)"
            "常见排查方向:"
            "  1. Windows 路径中的反斜杠请写成双反斜杠（例如 C:\\Program Files\\...），或直接使用正斜杠（C:/Program Files/...）。"
            "  2. 检查数组或对象最后一项后面是否多写了英文逗号（,）。"
            "  3. 检查双引号、括号是否成对闭合。"
        ) -join [Environment]::NewLine
        throw [System.FormatException]::new($msg, $_.Exception)
    }

    $settingsObj = Get-OptionalPropertyValue -Object $parsed -Name 'settings' -DefaultValue $null
    $defaultDelay = [double](Get-OptionalPropertyValue -Object $settingsObj -Name 'defaultDelaySeconds' -DefaultValue 1.5)
    $autoClose = [int](Get-OptionalPropertyValue -Object $settingsObj -Name 'autoCloseSeconds' -DefaultValue 3)
    $logRetention = [int](Get-OptionalPropertyValue -Object $settingsObj -Name 'logRetentionDays' -DefaultValue 30)

    if ($defaultDelay -lt 0) { $defaultDelay = 0 }
    if ($autoClose -lt 0) { $autoClose = 0 }
    if ($logRetention -lt 0) { $logRetention = 0 }

    $rawApps = Get-OptionalPropertyValue -Object $parsed -Name 'apps' -DefaultValue @()
    $appsList = @()
    if ($null -ne $rawApps) {
        $appsList = @($rawApps)
    }

    return [PSCustomObject]@{
        settings = [ordered]@{
            defaultDelaySeconds = $defaultDelay
            autoCloseSeconds    = $autoClose
            logRetentionDays    = $logRetention
        }
        apps     = $appsList
    }
}

function Save-AppConfig {
    param(
        [Parameter(Mandatory = $true)]
        [string]$ConfigPath,
        [Parameter(Mandatory = $true)]
        $Config
    )
    $serializedApps = New-Object System.Collections.ArrayList
    foreach ($app in @($Config.apps)) {
        if ($null -eq $app) { continue }
        $entry = [ordered]@{
            name    = [string](Get-OptionalPropertyValue -Object $app -Name 'name' -DefaultValue '')
            path    = [string](Get-OptionalPropertyValue -Object $app -Name 'path' -DefaultValue '')
            enabled = [bool](Get-OptionalPropertyValue -Object $app -Name 'enabled' -DefaultValue $true)
        }

        if (Test-PropertyExists -Object $app -Name 'processName') {
            $pn = $app.processName
            if ($null -ne $pn -and -not (($pn -is [string]) -and [string]::IsNullOrWhiteSpace($pn))) {
                $entry['processName'] = $pn
            }
        }
        if (Test-PropertyExists -Object $app -Name 'delaySeconds') {
            $ds = $app.delaySeconds
            if ($null -ne $ds) {
                $entry['delaySeconds'] = [double]$ds
            }
        }
        if (Test-PropertyExists -Object $app -Name 'allowDuplicate') {
            $ad = $app.allowDuplicate
            if ($null -ne $ad) {
                $entry['allowDuplicate'] = [bool]$ad
            }
        }

        [void]$serializedApps.Add($entry)
    }

    $rootObj = [ordered]@{
        settings = [ordered]@{
            defaultDelaySeconds = [double](Get-OptionalPropertyValue -Object $Config.settings -Name 'defaultDelaySeconds' -DefaultValue 1.5)
            autoCloseSeconds    = [int](Get-OptionalPropertyValue -Object $Config.settings -Name 'autoCloseSeconds' -DefaultValue 3)
            logRetentionDays    = [int](Get-OptionalPropertyValue -Object $Config.settings -Name 'logRetentionDays' -DefaultValue 30)
        }
        apps     = [object[]]$serializedApps.ToArray()
    }

    $json = $rootObj | ConvertTo-Json -Depth 10
    Write-Utf8Text -Path $ConfigPath -Content ($json + [Environment]::NewLine)
}

function Get-LogFilePath {
    param(
        [Parameter(Mandatory = $true)]
        [string]$ProjectRoot
    )
    $logsDir = Join-Path -Path $ProjectRoot -ChildPath 'logs'
    if (-not (Test-Path -LiteralPath $logsDir -PathType Container)) {
        New-Item -ItemType Directory -Path $logsDir -Force | Out-Null
    }
    $dateStamp = (Get-Date).ToString('yyyy-MM-dd')
    return (Join-Path -Path $logsDir -ChildPath "launch-$dateStamp.log")
}

function Write-LaunchLog {
    param(
        [Parameter(Mandatory = $true)]
        [string]$LogFilePath,
        [Parameter(Mandatory = $true)]
        [ValidateSet('INFO', 'WARN', 'ERROR')]
        [string]$Level,
        [Parameter(Mandatory = $true)]
        [string]$Message
    )
    try {
        $timestamp = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss')
        $line = "[$timestamp] [$Level] $Message" + [Environment]::NewLine
        $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
        [System.IO.File]::AppendAllText($LogFilePath, $line, $utf8NoBom)
    } catch {
        # 日志写入异常不应中断主流程
    }
}

function Remove-ExpiredLogs {
    param(
        [Parameter(Mandatory = $true)]
        [string]$ProjectRoot,
        [int]$RetentionDays = 30
    )
    if ($RetentionDays -le 0) { return }
    try {
        $logsDir = Join-Path -Path $ProjectRoot -ChildPath 'logs'
        if (-not (Test-Path -LiteralPath $logsDir -PathType Container)) { return }
        $cutoff = (Get-Date).AddDays(-$RetentionDays)
        Get-ChildItem -LiteralPath $logsDir -Filter 'launch-*.log' -File -ErrorAction SilentlyContinue |
            Where-Object { $_.LastWriteTime -lt $cutoff } |
            Remove-Item -Force -ErrorAction SilentlyContinue
    } catch {
        # 忽略日志清理异常
    }
}

function Wait-KeyToExit {
    param(
        [string]$Prompt = '按任意键关闭窗口...',
        [switch]$NoPause
    )
    if ($NoPause) { return }
    Write-Host ''
    Write-Host $Prompt -ForegroundColor Gray
    try {
        if (-not [Console]::IsInputRedirected) {
            [void][Console]::ReadKey($true)
            return
        }
    } catch {
        # 回退到 Read-Host
    }
    try {
        Read-Host | Out-Null
    } catch {
        # 非交互环境下直接返回
    }
}

function Wait-AutoClose {
    param(
        [int]$Seconds = 3,
        [switch]$NoPause
    )
    if ($NoPause -or $Seconds -le 0) { return }

    Write-Host ''
    Write-Host ("将在 {0} 秒后自动关闭（按任意键立即关闭）..." -f $Seconds) -ForegroundColor Gray

    $deadline = (Get-Date).AddSeconds($Seconds)
    while ((Get-Date) -lt $deadline) {
        try {
            if (-not [Console]::IsInputRedirected -and [Console]::KeyAvailable) {
                [void][Console]::ReadKey($true)
                return
            }
        } catch {
            # 非交互宿主，正常按时间等待即可
        }
        Start-Sleep -Milliseconds 100
    }
}
