#requires -Version 5.1
param(
    [string]$ConfigPath,
    [switch]$NoPause
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

. (Join-Path -Path $PSScriptRoot -ChildPath 'common.ps1')
Initialize-ConsoleEnvironment

$projectRoot = Get-ProjectRoot -ScriptDir $PSScriptRoot
if ([string]::IsNullOrWhiteSpace($ConfigPath)) {
    $ConfigPath = Join-Path -Path $projectRoot -ChildPath 'apps.json'
}

$logFile = Get-LogFilePath -ProjectRoot $projectRoot

# 防止连续双击导致并发重入
$mutexName = 'Local\BatchLaunch_DailyApps_Lock'
$mutex = $null
$hasMutex = $false

try {
    $createdNew = $false
    $mutex = New-Object System.Threading.Mutex($false, $mutexName, [ref]$createdNew)
    try {
        $hasMutex = $mutex.WaitOne(0)
    } catch [System.Threading.AbandonedMutexException] {
        $hasMutex = $true
    }

    if (-not $hasMutex) {
        Write-Host '检测到另一个批量启动任务正在进行中，本次触发已自动跳过。' -ForegroundColor Yellow
        Write-LaunchLog -LogFilePath $logFile -Level 'WARN' -Message '跳过并发触发：已有启动任务在运行中。'
        Wait-AutoClose -Seconds 2 -NoPause:$NoPause
        exit 0
    }

    Write-Host '========================================' -ForegroundColor Cyan
    Write-Host '         日常应用批量启动助手           ' -ForegroundColor Cyan
    Write-Host '========================================' -ForegroundColor Cyan
    Write-LaunchLog -LogFilePath $logFile -Level 'INFO' -Message '========== 开始执行批量启动 =========='

    try {
        $config = Read-AppConfig -ConfigPath $ConfigPath
    } catch [System.IO.FileNotFoundException] {
        Write-Host ''
        Write-Host $_.Exception.Message -ForegroundColor Red
        Write-Host '提示：你可以把 .exe / .lnk 拖到 add-app.bat 上（或双击 add-app.bat）来生成清单，' -ForegroundColor Yellow
        Write-Host '      或直接手动创建 apps.json（格式参考 README）。' -ForegroundColor Yellow
        Write-LaunchLog -LogFilePath $logFile -Level 'ERROR' -Message $_.Exception.Message
        Wait-KeyToExit -NoPause:$NoPause
        exit 1
    } catch {
        Write-Host ''
        Write-Host $_.Exception.Message -ForegroundColor Red
        Write-LaunchLog -LogFilePath $logFile -Level 'ERROR' -Message $_.Exception.Message
        Wait-KeyToExit -NoPause:$NoPause
        exit 1
    }

    Remove-ExpiredLogs -ProjectRoot $projectRoot -RetentionDays $config.settings.logRetentionDays

    $allApps = @($config.apps)
    $enabledApps = @()
    $disabledCount = 0

    foreach ($app in $allApps) {
        if ($null -eq $app) { continue }
        $isEnabled = [bool](Get-OptionalPropertyValue -Object $app -Name 'enabled' -DefaultValue $true)
        if ($isEnabled) {
            $enabledApps += $app
        } else {
            $disabledCount++
        }
    }

    if ($enabledApps.Count -eq 0) {
        Write-Host ''
        if ($allApps.Count -eq 0) {
            Write-Host '当前应用清单为空。' -ForegroundColor Yellow
        } else {
            Write-Host ("清单中共有 {0} 个应用，但全部处于禁用状态（enabled: false）。" -f $allApps.Count) -ForegroundColor Yellow
        }
        Write-Host '添加方式：' -ForegroundColor Cyan
        Write-Host '  1. 将应用的 .exe 或 .lnk 快捷方式直接拖到 add-app.bat 上；'
        Write-Host '  2. 或直接双击 add-app.bat 弹窗多选应用；'
        Write-Host '  3. 或直接手动编辑 apps.json（格式参考 README）。'
        Write-LaunchLog -LogFilePath $logFile -Level 'INFO' -Message '清单中没有需要启动的已启用应用。'
        Wait-KeyToExit -NoPause:$NoPause
        exit 0
    }

    $total = $enabledApps.Count
    $defaultDelay = [double]$config.settings.defaultDelaySeconds
    $autoCloseSeconds = [int]$config.settings.autoCloseSeconds

    Write-Host ("共检测到 {0} 个待检查应用（另有 {1} 个已禁用）" -f $total, $disabledCount) -ForegroundColor Gray
    Write-Host ''

    $launchedCount = 0
    $skippedCount = 0
    $failedCount = 0
    $failedItems = New-Object System.Collections.ArrayList

    # 延迟策略：仅在“上一个应用确实被启动，且当前应用也需要启动”时补足等待时间，
    # 避免对已运行跳过项或最后一项造成无效空等。
    $pendingDelaySeconds = 0.0
    $lastLaunchTime = $null

    for ($i = 0; $i -lt $total; $i++) {
        $app = $enabledApps[$i]
        $indexLabel = "[{0}/{1}]" -f ($i + 1), $total

        $rawPath = [string](Get-OptionalPropertyValue -Object $app -Name 'path' -DefaultValue '')
        $resolvedPath = Resolve-AppPath -RawPath $rawPath
        $appName = [string](Get-OptionalPropertyValue -Object $app -Name 'name' -DefaultValue '')
        if ([string]::IsNullOrWhiteSpace($appName)) {
            if (-not [string]::IsNullOrWhiteSpace($resolvedPath)) {
                $appName = [System.IO.Path]::GetFileNameWithoutExtension($resolvedPath)
            } else {
                $appName = "未命名应用 #$($i + 1)"
            }
        }

        if ([string]::IsNullOrWhiteSpace($resolvedPath)) {
            $errMsg = '未配置 path 路径'
            Write-Host ("{0} {1} ... 失败（{2}）" -f $indexLabel, $appName, $errMsg) -ForegroundColor Red
            Write-LaunchLog -LogFilePath $logFile -Level 'ERROR' -Message "$appName 启动失败: $errMsg"
            $failedCount++
            [void]$failedItems.Add("$appName - $errMsg")
            continue
        }

        if (-not (Test-Path -LiteralPath $resolvedPath -PathType Leaf)) {
            $errMsg = "文件不存在: $resolvedPath"
            Write-Host ("{0} {1} ... 失败（{2}）" -f $indexLabel, $appName, $errMsg) -ForegroundColor Red
            Write-LaunchLog -LogFilePath $logFile -Level 'ERROR' -Message "$appName 启动失败: $errMsg"
            $failedCount++
            [void]$failedItems.Add("$appName - $errMsg")
            continue
        }

        $ext = [System.IO.Path]::GetExtension($resolvedPath).ToLowerInvariant()
        if ($ext -ne '.exe' -and $ext -ne '.lnk') {
            $errMsg = "不支持的文件类型（仅支持 .exe 或 .lnk）: $resolvedPath"
            Write-Host ("{0} {1} ... 失败（{2}）" -f $indexLabel, $appName, $errMsg) -ForegroundColor Red
            Write-LaunchLog -LogFilePath $logFile -Level 'ERROR' -Message "$appName 启动失败: $errMsg"
            $failedCount++
            [void]$failedItems.Add("$appName - $errMsg")
            continue
        }

        # 防重复启动检测
        $allowDuplicate = [bool](Get-OptionalPropertyValue -Object $app -Name 'allowDuplicate' -DefaultValue $false)
        if (-not $allowDuplicate) {
            $processCandidates = @()
            $configuredProc = Get-OptionalPropertyValue -Object $app -Name 'processName' -DefaultValue $null
            if ($null -ne $configuredProc) {
                if ($configuredProc -is [string]) {
                    if (-not [string]::IsNullOrWhiteSpace($configuredProc)) {
                        $processCandidates = @($configuredProc)
                    }
                } else {
                    $processCandidates = @($configuredProc | Where-Object { -not [string]::IsNullOrWhiteSpace([string]$_) } | ForEach-Object { [string]$_ })
                }
            }

            if ($processCandidates.Count -eq 0) {
                $inferred = Infer-ProcessName -AppPath $resolvedPath
                if (-not [string]::IsNullOrWhiteSpace($inferred)) {
                    $processCandidates = @($inferred)
                }
            }

            if ($processCandidates.Count -gt 0) {
                $runningProc = Test-AppRunning -ProcessNames $processCandidates
                if (-not [string]::IsNullOrWhiteSpace($runningProc)) {
                    Write-Host ("{0} {1} ... 已跳过（进程 {2} 运行中）" -f $indexLabel, $appName, $runningProc) -ForegroundColor DarkYellow
                    Write-LaunchLog -LogFilePath $logFile -Level 'INFO' -Message "$appName 已跳过（检测到进程 $runningProc 正在运行）"
                    $skippedCount++
                    continue
                }
            }
        }

        # 在真正启动下一个应用前，补足上一个应用要求的间隔等待
        if ($null -ne $lastLaunchTime -and $pendingDelaySeconds -gt 0) {
            $elapsed = ((Get-Date) - $lastLaunchTime).TotalSeconds
            $remaining = $pendingDelaySeconds - $elapsed
            if ($remaining -gt 0.05) {
                $waitMs = [int][Math]::Ceiling($remaining * 1000)
                Write-Host ("    等待 {0:N1} 秒后继续..." -f $remaining) -ForegroundColor DarkGray
                Start-Sleep -Milliseconds $waitMs
            }
        }

        # 执行启动
        try {
            $startParams = @{
                FilePath    = $resolvedPath
                ErrorAction = 'Stop'
            }

            if ($ext -eq '.exe') {
                $workDir = [System.IO.Path]::GetDirectoryName($resolvedPath)
                if (-not [string]::IsNullOrWhiteSpace($workDir) -and (Test-Path -LiteralPath $workDir -PathType Container)) {
                    $startParams['WorkingDirectory'] = $workDir
                }
            } elseif ($ext -eq '.lnk') {
                try {
                    $lnkInfo = Get-ShortcutInfo -ShortcutPath $resolvedPath
                    $lnkWorkDir = Resolve-AppPath -RawPath $lnkInfo.WorkingDirectory
                    if (-not [string]::IsNullOrWhiteSpace($lnkWorkDir) -and (Test-Path -LiteralPath $lnkWorkDir -PathType Container)) {
                        $startParams['WorkingDirectory'] = $lnkWorkDir
                    }
                } catch {
                    # 若无法解析快捷方式工作目录，回退至系统默认行为
                }
            }

            Start-Process @startParams | Out-Null

            Write-Host ("{0} {1} ... 启动成功" -f $indexLabel, $appName) -ForegroundColor Green
            Write-LaunchLog -LogFilePath $logFile -Level 'INFO' -Message "$appName 启动成功 ($resolvedPath)"
            $launchedCount++

            $itemDelay = Get-OptionalPropertyValue -Object $app -Name 'delaySeconds' -DefaultValue $null
            if ($null -ne $itemDelay) {
                $pendingDelaySeconds = [Math]::Max(0.0, [double]$itemDelay)
            } else {
                $pendingDelaySeconds = $defaultDelay
            }
            $lastLaunchTime = Get-Date
        } catch {
            $errMsg = $_.Exception.Message
            Write-Host ("{0} {1} ... 启动失败（{2}）" -f $indexLabel, $appName, $errMsg) -ForegroundColor Red
            Write-LaunchLog -LogFilePath $logFile -Level 'ERROR' -Message "$appName 启动失败 ($resolvedPath): $errMsg"
            $failedCount++
            [void]$failedItems.Add("$appName - $errMsg")
        }
    }

    Write-Host ''
    Write-Host '----------------------------------------' -ForegroundColor DarkGray
    $summaryText = "完成：启动成功 $launchedCount 个，已运行跳过 $skippedCount 个，已禁用 $disabledCount 个，失败 $failedCount 个"
    if ($failedCount -gt 0) {
        Write-Host $summaryText -ForegroundColor Red
        Write-Host ''
        Write-Host '失败明细：' -ForegroundColor Red
        foreach ($fi in $failedItems) {
            Write-Host "  - $fi" -ForegroundColor Red
        }
        Write-Host ''
        Write-Host ("日志文件：{0}" -f $logFile) -ForegroundColor Gray
        Write-LaunchLog -LogFilePath $logFile -Level 'WARN' -Message $summaryText
        Wait-KeyToExit -NoPause:$NoPause
        exit 1
    } else {
        Write-Host $summaryText -ForegroundColor Green
        Write-Host ("日志文件：{0}" -f $logFile) -ForegroundColor Gray
        Write-LaunchLog -LogFilePath $logFile -Level 'INFO' -Message $summaryText
        Wait-AutoClose -Seconds $autoCloseSeconds -NoPause:$NoPause
        exit 0
    }
} finally {
    if ($hasMutex -and $null -ne $mutex) {
        try { $mutex.ReleaseMutex() } catch {}
    }
    if ($null -ne $mutex) {
        try { $mutex.Dispose() } catch {}
    }
}
