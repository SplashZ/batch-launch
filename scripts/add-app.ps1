#requires -Version 5.1
[CmdletBinding(PositionalBinding = $false)]
param(
    [Parameter()]
    [string]$ConfigPath,
    [Parameter()]
    [switch]$NoPause,
    [Parameter()]
    [switch]$NoGui,
    [Parameter(ValueFromRemainingArguments = $true)]
    [string[]]$InputPaths
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

. (Join-Path -Path $PSScriptRoot -ChildPath 'common.ps1')
Initialize-ConsoleEnvironment

$projectRoot = Get-ProjectRoot -ScriptDir $PSScriptRoot
if ([string]::IsNullOrWhiteSpace($ConfigPath)) {
    $ConfigPath = Join-Path -Path $projectRoot -ChildPath 'apps.json'
}

function Get-OrCreateAppConfig {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Path
    )
    if (Test-Path -LiteralPath $Path -PathType Leaf) {
        return (Read-AppConfig -ConfigPath $Path)
    }
    return [PSCustomObject]@{
        settings = [ordered]@{
            defaultDelaySeconds = 1.5
            autoCloseSeconds    = 3
            logRetentionDays    = 30
        }
        apps     = @()
    }
}

function Copy-AppEntry {
    param(
        [Parameter(Mandatory = $true)]
        $Entry
    )
    $copy = [ordered]@{
        name    = [string](Get-OptionalPropertyValue -Object $Entry -Name 'name' -DefaultValue '')
        path    = [string](Get-OptionalPropertyValue -Object $Entry -Name 'path' -DefaultValue '')
        enabled = [bool](Get-OptionalPropertyValue -Object $Entry -Name 'enabled' -DefaultValue $true)
    }

    if (Test-PropertyExists -Object $Entry -Name 'processName') {
        $pn = $Entry.processName
        if ($null -ne $pn) {
            if ($pn -is [string]) {
                if (-not [string]::IsNullOrWhiteSpace($pn)) {
                    $copy['processName'] = [string]$pn
                }
            } else {
                $arr = @($pn | Where-Object { -not [string]::IsNullOrWhiteSpace([string]$_) } | ForEach-Object { [string]$_ })
                if ($arr.Count -gt 0) {
                    $copy['processName'] = $arr
                }
            }
        }
    }

    if (Test-PropertyExists -Object $Entry -Name 'delaySeconds') {
        $ds = $Entry.delaySeconds
        if ($null -ne $ds) {
            $copy['delaySeconds'] = [double]$ds
        }
    }

    if (Test-PropertyExists -Object $Entry -Name 'allowDuplicate') {
        $ad = $Entry.allowDuplicate
        if ($null -ne $ad) {
            $copy['allowDuplicate'] = [bool]$ad
        }
    }

    return [PSCustomObject]$copy
}

function Copy-AppList {
    param(
        $Apps
    )
    $result = New-Object System.Collections.ArrayList
    foreach ($item in @($Apps)) {
        if ($null -eq $item) { continue }
        [void]$result.Add((Copy-AppEntry -Entry $item))
    }
    return ,$result
}

function Format-ProcessNameDisplay {
    param(
        $Entry
    )
    $pn = Get-OptionalPropertyValue -Object $Entry -Name 'processName' -DefaultValue $null
    if ($null -eq $pn) {
        return ''
    }
    if ($pn -is [string]) {
        return $pn
    }
    return ((@($pn | ForEach-Object { [string]$_ }) -join ', '))
}

function Import-AppPaths {
    param(
        [Parameter(Mandatory = $true)]
        [AllowEmptyCollection()]
        [System.Collections.ArrayList]$AppsList,
        [string[]]$Paths
    )

    $existingIndexByPath = New-Object 'System.Collections.Generic.Dictionary[string,int]' ([System.StringComparer]::OrdinalIgnoreCase)
    for ($i = 0; $i -lt $AppsList.Count; $i++) {
        $existing = $AppsList[$i]
        if ($null -eq $existing) { continue }
        $existingNorm = Get-NormalizedComparisonPath -Path ([string](Get-OptionalPropertyValue -Object $existing -Name 'path' -DefaultValue ''))
        if (-not [string]::IsNullOrWhiteSpace($existingNorm) -and -not $existingIndexByPath.ContainsKey($existingNorm)) {
            $existingIndexByPath[$existingNorm] = $i
        }
    }

    $added = New-Object System.Collections.ArrayList
    $duplicates = New-Object System.Collections.ArrayList
    $invalid = New-Object System.Collections.ArrayList

    foreach ($rawInput in @($Paths)) {
        if ([string]::IsNullOrWhiteSpace($rawInput)) { continue }

        $inputPath = Resolve-AppPath -RawPath $rawInput
        if ([string]::IsNullOrWhiteSpace($inputPath)) {
            [void]$invalid.Add([PSCustomObject]@{ InputPath = $rawInput; Reason = '路径为空' })
            continue
        }

        if (Test-Path -LiteralPath $inputPath -PathType Container) {
            [void]$invalid.Add([PSCustomObject]@{ InputPath = $inputPath; Reason = '不支持文件夹（请拖入 .exe 或 .lnk）' })
            continue
        }

        if (-not (Test-Path -LiteralPath $inputPath -PathType Leaf)) {
            [void]$invalid.Add([PSCustomObject]@{ InputPath = $inputPath; Reason = '文件不存在' })
            continue
        }

        $fullInputPath = [System.IO.Path]::GetFullPath($inputPath)
        $ext = [System.IO.Path]::GetExtension($fullInputPath).ToLowerInvariant()
        if ($ext -ne '.exe' -and $ext -ne '.lnk') {
            [void]$invalid.Add([PSCustomObject]@{ InputPath = $fullInputPath; Reason = '仅支持 .exe 或 .lnk' })
            continue
        }

        $appName = [System.IO.Path]::GetFileNameWithoutExtension($fullInputPath)
        $storePath = $fullInputPath
        $processName = $null
        $sourceNote = ''

        if ($ext -eq '.lnk') {
            try {
                $lnkInfo = Get-ShortcutInfo -ShortcutPath $fullInputPath
                $targetPath = Resolve-AppPath -RawPath $lnkInfo.TargetPath
                $targetExt = if ($targetPath) { [System.IO.Path]::GetExtension($targetPath).ToLowerInvariant() } else { '' }

                if (-not [string]::IsNullOrWhiteSpace($targetPath) -and
                    $targetExt -eq '.exe' -and
                    (Test-Path -LiteralPath $targetPath -PathType Leaf) -and
                    [string]::IsNullOrWhiteSpace($lnkInfo.Arguments)) {
                    # 快捷方式无额外启动参数，直接保存目标 .exe 路径，避免日后清理桌面快捷方式导致失效
                    $storePath = [System.IO.Path]::GetFullPath($targetPath)
                    $processName = Infer-ProcessName -AppPath $storePath
                    $sourceNote = '（已自动解析为目标 .exe）'
                } else {
                    # 含启动参数（例如 Squirrel Update.exe --processStart 或浏览器配置参数），保留 .lnk 路径
                    $storePath = $fullInputPath
                    $processName = Infer-ProcessName -AppPath $fullInputPath
                    $sourceNote = '（含启动参数，保留 .lnk 路径）'
                }
            } catch {
                $storePath = $fullInputPath
                $processName = Infer-ProcessName -AppPath $fullInputPath
                $sourceNote = '（未能解析快捷方式目标，已保留 .lnk）'
            }
        } else {
            $processName = Infer-ProcessName -AppPath $storePath
        }

        $normStorePath = Get-NormalizedComparisonPath -Path $storePath
        if ($existingIndexByPath.ContainsKey($normStorePath)) {
            $dupIdx = $existingIndexByPath[$normStorePath]
            [void]$duplicates.Add([PSCustomObject]@{
                Index     = $dupIdx
                Entry     = $AppsList[$dupIdx]
                InputPath = $fullInputPath
                Name      = $appName
                StorePath = $storePath
            })
            continue
        }

        $newEntry = [ordered]@{
            name    = $appName
            path    = $storePath
            enabled = $true
        }
        if (-not [string]::IsNullOrWhiteSpace($processName)) {
            $newEntry['processName'] = $processName
        }

        $entryObj = [PSCustomObject]$newEntry
        $newIdx = $AppsList.Add($entryObj)
        $existingIndexByPath[$normStorePath] = $newIdx

        [void]$added.Add([PSCustomObject]@{
            Index       = $newIdx
            Entry       = $entryObj
            SourceNote  = $sourceNote
            ProcessName = $processName
        })
    }

    return [PSCustomObject]@{
        Added      = @($added.ToArray())
        Duplicates = @($duplicates.ToArray())
        Invalid    = @($invalid.ToArray())
    }
}

function Invoke-CliMode {
    param(
        [Parameter(Mandatory = $true)]
        [string]$ConfigFile,
        [string[]]$Paths,
        [switch]$NoPauseFlag
    )

    Write-Host '========================================' -ForegroundColor Cyan
    Write-Host '         添加应用到日常启动清单         ' -ForegroundColor Cyan
    Write-Host '========================================' -ForegroundColor Cyan

    $selectedPaths = @($Paths | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
    if ($selectedPaths.Count -eq 0) {
        Write-Host '未提供要添加的 .exe 或 .lnk 路径。' -ForegroundColor Yellow
        Wait-KeyToExit -NoPause:$NoPauseFlag
        return 1
    }

    try {
        $config = Get-OrCreateAppConfig -Path $ConfigFile
    } catch {
        Write-Host ''
        Write-Host $_.Exception.Message -ForegroundColor Red
        Wait-KeyToExit -NoPause:$NoPauseFlag
        return 1
    }

    $appsList = Copy-AppList -Apps $config.apps
    $result = Import-AppPaths -AppsList $appsList -Paths $selectedPaths

    Write-Host ''
    foreach ($item in @($result.Added)) {
        $procHint = if (-not [string]::IsNullOrWhiteSpace($item.ProcessName)) { " | 进程名: $($item.ProcessName)" } else { '' }
        Write-Host ("[+] 已添加: {0}{1}{2}" -f $item.Entry.name, $item.SourceNote, $procHint) -ForegroundColor Green
        Write-Host ("    路径: {0}" -f $item.Entry.path) -ForegroundColor DarkGray
    }
    foreach ($dup in @($result.Duplicates)) {
        Write-Host ("[=] 已在清单中，跳过: {0} ({1})" -f $dup.Name, $dup.StorePath) -ForegroundColor DarkYellow
    }
    foreach ($inv in @($result.Invalid)) {
        Write-Host ("[-] 跳过（{0}）: {1}" -f $inv.Reason, $inv.InputPath) -ForegroundColor Yellow
    }

    if (@($result.Added).Count -gt 0) {
        $config.apps = @($appsList.ToArray())
        Save-AppConfig -ConfigPath $ConfigFile -Config $config
    }

    Write-Host ''
    Write-Host '----------------------------------------' -ForegroundColor DarkGray
    Write-Host ("处理完成：新增 {0} 个，已存在跳过 {1} 个，无效 {2} 个" -f @($result.Added).Count, @($result.Duplicates).Count, @($result.Invalid).Count) -ForegroundColor Cyan
    Write-Host ("配置文件：{0}" -f $ConfigFile) -ForegroundColor Gray

    Wait-KeyToExit -NoPause:$NoPauseFlag
    if (@($result.Invalid).Count -gt 0 -and @($result.Added).Count -eq 0 -and @($result.Duplicates).Count -eq 0) {
        return 1
    }
    return 0
}

function Show-RenameDialog {
    param(
        [Parameter(Mandatory = $true)]
        [string]$CurrentName,
        [System.Windows.Forms.IWin32Window]$Owner
    )

    $dlg = New-Object System.Windows.Forms.Form
    $dlg.Text = '重命名应用显示名称'
    $dlg.Size = New-Object System.Drawing.Size(420, 155)
    $dlg.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::FixedDialog
    $dlg.MaximizeBox = $false
    $dlg.MinimizeBox = $false
    $dlg.StartPosition = [System.Windows.Forms.FormStartPosition]::CenterParent
    $dlg.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 9.5)

    $lbl = New-Object System.Windows.Forms.Label
    $lbl.Text = '请输入新的显示名称：'
    $lbl.Location = New-Object System.Drawing.Point(16, 16)
    $lbl.AutoSize = $true
    $dlg.Controls.Add($lbl)

    $tb = New-Object System.Windows.Forms.TextBox
    $tb.Text = $CurrentName
    $tb.Location = New-Object System.Drawing.Point(16, 42)
    $tb.Size = New-Object System.Drawing.Size(372, 26)
    $dlg.Controls.Add($tb)

    $btnOk = New-Object System.Windows.Forms.Button
    $btnOk.Text = '确定'
    $btnOk.DialogResult = [System.Windows.Forms.DialogResult]::OK
    $btnOk.Location = New-Object System.Drawing.Point(226, 80)
    $btnOk.Size = New-Object System.Drawing.Size(76, 28)
    $dlg.Controls.Add($btnOk)

    $btnCancel = New-Object System.Windows.Forms.Button
    $btnCancel.Text = '取消'
    $btnCancel.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
    $btnCancel.Location = New-Object System.Drawing.Point(312, 80)
    $btnCancel.Size = New-Object System.Drawing.Size(76, 28)
    $dlg.Controls.Add($btnCancel)

    $dlg.AcceptButton = $btnOk
    $dlg.CancelButton = $btnCancel

    $dlg.Add_Shown({
        $tb.SelectAll()
        $tb.Focus()
    })

    $res = $dlg.ShowDialog($Owner)
    $newText = $tb.Text.Trim()
    $dlg.Dispose()

    if ($res -eq [System.Windows.Forms.DialogResult]::OK -and -not [string]::IsNullOrWhiteSpace($newText)) {
        return $newText
    }
    return $null
}

function Show-AppManagerWindow {
    param(
        [Parameter(Mandatory = $true)]
        [string]$ConfigFile,
        [string[]]$InitialPaths
    )

    Add-Type -AssemblyName System.Windows.Forms -ErrorAction Stop
    Add-Type -AssemblyName System.Drawing -ErrorAction Stop
    [System.Windows.Forms.Application]::EnableVisualStyles()

    try {
        $loadedConfig = Get-OrCreateAppConfig -Path $ConfigFile
    } catch {
        [System.Windows.Forms.MessageBox]::Show(
            $_.Exception.Message,
            '无法读取配置文件 - batch-launch',
            [System.Windows.Forms.MessageBoxButtons]::OK,
            [System.Windows.Forms.MessageBoxIcon]::Error
        ) | Out-Null
        return 1
    }

    $script:ui = @{
        ConfigPath    = $ConfigFile
        Config        = $loadedConfig
        Apps          = Copy-AppList -Apps $loadedConfig.apps
        UndoStack     = New-Object System.Collections.ArrayList
        IsRefreshing  = $false
        IsDragActive  = $false
        Form          = $null
        DropPanel     = $null
        DropTitle     = $null
        DropSubTitle  = $null
        ListView      = $null
        StatusLabel   = $null
        CountLabel    = $null
        BtnRemove     = $null
        BtnUndo       = $null
        BtnClear      = $null
        BtnMoveUp     = $null
        BtnMoveDown   = $null
        BtnLocate     = $null
    }

    function Set-UiStatus {
        param(
            [Parameter(Mandatory = $true)]
            [string]$Message,
            [ValidateSet('Info', 'Success', 'Warn', 'Error')]
            [string]$Kind = 'Info'
        )
        $color = switch ($Kind) {
            'Success' { [System.Drawing.Color]::FromArgb(22, 128, 61) }
            'Warn'    { [System.Drawing.Color]::FromArgb(180, 100, 0) }
            'Error'   { [System.Drawing.Color]::FromArgb(190, 30, 30) }
            default   { [System.Drawing.Color]::FromArgb(75, 85, 99) }
        }
        $script:ui.StatusLabel.ForeColor = $color
        $script:ui.StatusLabel.Text = $Message
    }

    function Push-UndoSnapshot {
        param(
            [string]$Description = ''
        )
        $snapshot = [PSCustomObject]@{
            Description = $Description
            Apps        = Copy-AppList -Apps $script:ui.Apps
        }
        [void]$script:ui.UndoStack.Add($snapshot)
        while ($script:ui.UndoStack.Count -gt 30) {
            $script:ui.UndoStack.RemoveAt(0)
        }
    }

    function Save-UiConfig {
        $script:ui.Config.apps = @($script:ui.Apps.ToArray())
        Save-AppConfig -ConfigPath $script:ui.ConfigPath -Config $script:ui.Config
    }

    function Update-UiButtons {
        $lv = $script:ui.ListView
        $total = $script:ui.Apps.Count
        $selIndices = @($lv.SelectedIndices | ForEach-Object { [int]$_ } | Sort-Object)
        $selCount = $selIndices.Count

        $script:ui.BtnRemove.Enabled = ($selCount -gt 0)
        $script:ui.BtnClear.Enabled = ($total -gt 0)
        $script:ui.BtnUndo.Enabled = ($script:ui.UndoStack.Count -gt 0)
        $script:ui.BtnLocate.Enabled = ($selCount -eq 1)

        $canUp = ($selCount -gt 0 -and $selIndices[0] -gt 0)
        $canDown = ($selCount -gt 0 -and $selIndices[$selCount - 1] -lt ($total - 1))
        $script:ui.BtnMoveUp.Enabled = $canUp
        $script:ui.BtnMoveDown.Enabled = $canDown

        $enabledCount = 0
        foreach ($app in $script:ui.Apps) {
            if ([bool](Get-OptionalPropertyValue -Object $app -Name 'enabled' -DefaultValue $true)) {
                $enabledCount++
            }
        }
        $script:ui.CountLabel.Text = "共 $total 个应用（已启用 $enabledCount 个）"
    }

    function Resize-ListColumns {
        $lv = $script:ui.ListView
        if ($null -eq $lv -or $lv.Columns.Count -lt 4) { return }
        $clientW = $lv.ClientSize.Width
        $fixedW = $lv.Columns[0].Width + $lv.Columns[1].Width + $lv.Columns[2].Width
        $remaining = $clientW - $fixedW - 4
        if ($remaining -lt 220) { $remaining = 220 }
        $lv.Columns[3].Width = $remaining
    }

    function Refresh-AppListView {
        param(
            [int[]]$SelectIndices = @()
        )
        $lv = $script:ui.ListView
        $script:ui.IsRefreshing = $true
        $lv.BeginUpdate()
        try {
            $lv.Items.Clear()
            for ($i = 0; $i -lt $script:ui.Apps.Count; $i++) {
                $app = $script:ui.Apps[$i]
                $isEnabled = [bool](Get-OptionalPropertyValue -Object $app -Name 'enabled' -DefaultValue $true)
                $rawPath = [string](Get-OptionalPropertyValue -Object $app -Name 'path' -DefaultValue '')
                $resolvedPath = Resolve-AppPath -RawPath $rawPath
                $exists = (-not [string]::IsNullOrWhiteSpace($resolvedPath)) -and (Test-Path -LiteralPath $resolvedPath -PathType Leaf)

                $nameText = [string](Get-OptionalPropertyValue -Object $app -Name 'name' -DefaultValue '')
                if ([string]::IsNullOrWhiteSpace($nameText)) {
                    $nameText = if (-not [string]::IsNullOrWhiteSpace($resolvedPath)) { [System.IO.Path]::GetFileNameWithoutExtension($resolvedPath) } else { "未命名 #$($i + 1)" }
                }
                if (-not $exists) {
                    $nameText = "[文件缺失] $nameText"
                }

                $procText = Format-ProcessNameDisplay -Entry $app
                $item = New-Object System.Windows.Forms.ListViewItem([string]($i + 1))
                $item.Checked = $isEnabled
                [void]$item.SubItems.Add($nameText)
                [void]$item.SubItems.Add($procText)
                [void]$item.SubItems.Add($rawPath)

                if (-not $exists) {
                    $item.ForeColor = [System.Drawing.Color]::FromArgb(190, 45, 45)
                } elseif (-not $isEnabled) {
                    $item.ForeColor = [System.Drawing.Color]::FromArgb(145, 145, 145)
                } else {
                    $item.ForeColor = [System.Drawing.Color]::FromArgb(24, 24, 27)
                }

                [void]$lv.Items.Add($item)
            }

            $firstVisible = -1
            foreach ($idx in @($SelectIndices)) {
                if ($idx -ge 0 -and $idx -lt $lv.Items.Count) {
                    $lv.Items[$idx].Selected = $true
                    if ($firstVisible -lt 0) { $firstVisible = $idx }
                }
            }
            if ($firstVisible -ge 0) {
                $lv.EnsureVisible($firstVisible)
            }
        } finally {
            $lv.EndUpdate()
            $script:ui.IsRefreshing = $false
        }
        Update-UiButtons
    }

    function Set-DropHighlight {
        param([bool]$Active)
        if ($script:ui.IsDragActive -eq $Active) { return }
        $script:ui.IsDragActive = $Active
        if ($Active) {
            $script:ui.DropPanel.BackColor = [System.Drawing.Color]::FromArgb(219, 234, 254)
            $script:ui.DropTitle.Text = '松开鼠标即可添加到启动清单...'
            $script:ui.DropTitle.ForeColor = [System.Drawing.Color]::FromArgb(29, 78, 216)
        } else {
            $script:ui.DropPanel.BackColor = [System.Drawing.Color]::FromArgb(243, 248, 255)
            $script:ui.DropTitle.Text = '将 .exe 或 .lnk 快捷方式拖到窗口任意位置即可添加'
            $script:ui.DropTitle.ForeColor = [System.Drawing.Color]::FromArgb(30, 64, 175)
        }
        $script:ui.DropPanel.Invalidate()
    }

    function Add-PathsInGui {
        param([string[]]$Paths)
        $cleanPaths = @($Paths | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
        if ($cleanPaths.Count -eq 0) { return }

        $snapshotBefore = Copy-AppList -Apps $script:ui.Apps
        $res = Import-AppPaths -AppsList $script:ui.Apps -Paths $cleanPaths

        $addedArr = @($res.Added)
        $dupArr = @($res.Duplicates)
        $invArr = @($res.Invalid)

        if ($addedArr.Count -gt 0) {
            # 只有真正发生新增时才压入撤销栈并写盘
            $undoItem = [PSCustomObject]@{
                Description = "添加 $($addedArr.Count) 个应用"
                Apps        = $snapshotBefore
            }
            [void]$script:ui.UndoStack.Add($undoItem)
            while ($script:ui.UndoStack.Count -gt 30) {
                $script:ui.UndoStack.RemoveAt(0)
            }

            try {
                Save-UiConfig
            } catch {
                $script:ui.Apps = $snapshotBefore
                $script:ui.UndoStack.RemoveAt($script:ui.UndoStack.Count - 1)
                Set-UiStatus -Message ("保存配置失败：{0}" -f $_.Exception.Message) -Kind 'Error'
                return
            }

            $selectIdx = @($addedArr | ForEach-Object { [int]$_.Index })
            Refresh-AppListView -SelectIndices $selectIdx

            $namesPreview = (@($addedArr | Select-Object -First 3 | ForEach-Object { $_.Entry.name }) -join '、')
            if ($addedArr.Count -gt 3) { $namesPreview += ' 等' }

            $parts = New-Object System.Collections.ArrayList
            [void]$parts.Add("已添加 $($addedArr.Count) 个（$namesPreview）")
            if ($dupArr.Count -gt 0) { [void]$parts.Add("重复跳过 $($dupArr.Count) 个") }
            if ($invArr.Count -gt 0) { [void]$parts.Add("不支持跳过 $($invArr.Count) 个") }
            [void]$parts.Add('已自动保存（拖错了可按 Delete 删除或点「撤销」）')

            $kind = if ($invArr.Count -gt 0 -or $dupArr.Count -gt 0) { 'Warn' } else { 'Success' }
            Set-UiStatus -Message ($parts -join '，') -Kind $kind
            return
        }

        # 没有新增，仅重复或无效
        if ($dupArr.Count -gt 0 -and $invArr.Count -eq 0) {
            $dupIdx = @($dupArr | ForEach-Object { [int]$_.Index })
            Refresh-AppListView -SelectIndices $dupIdx
            $dupNames = (@($dupArr | Select-Object -First 3 | ForEach-Object { $_.Name }) -join '、')
            Set-UiStatus -Message ("已在清单中，未重复添加（已为你选中：{0}）" -f $dupNames) -Kind 'Warn'
        } elseif ($invArr.Count -gt 0) {
            $firstReason = $invArr[0].Reason
            $msg = "未添加：$($invArr.Count) 个文件被跳过（$firstReason）"
            if ($dupArr.Count -gt 0) {
                $msg += "；另有 $($dupArr.Count) 个已在清单中"
            }
            Set-UiStatus -Message $msg -Kind 'Error'
        }
    }

    function Remove-SelectedInGui {
        $lv = $script:ui.ListView
        $selIndices = @($lv.SelectedIndices | ForEach-Object { [int]$_ } | Sort-Object -Descending)
        if ($selIndices.Count -eq 0) { return }

        Push-UndoSnapshot -Description "删除 $($selIndices.Count) 个应用"
        foreach ($idx in $selIndices) {
            if ($idx -ge 0 -and $idx -lt $script:ui.Apps.Count) {
                $script:ui.Apps.RemoveAt($idx)
            }
        }
        Save-UiConfig

        $nextSelect = @()
        if ($script:ui.Apps.Count -gt 0) {
            $minIdx = $selIndices[$selIndices.Count - 1]
            if ($minIdx -ge $script:ui.Apps.Count) { $minIdx = $script:ui.Apps.Count - 1 }
            $nextSelect = @($minIdx)
        }
        Refresh-AppListView -SelectIndices $nextSelect
        Set-UiStatus -Message ("已移除 {0} 个应用并自动保存（可点「撤销」或 Ctrl+Z 恢复）" -f $selIndices.Count) -Kind 'Info'
    }

    function Clear-AllInGui {
        if ($script:ui.Apps.Count -eq 0) { return }
        $confirm = [System.Windows.Forms.MessageBox]::Show(
            "确定要清空全部 $($script:ui.Apps.Count) 个启动应用吗？`n（清空后仍可在关闭窗口前点击「撤销」恢复）",
            '确认清空列表',
            [System.Windows.Forms.MessageBoxButtons]::YesNo,
            [System.Windows.Forms.MessageBoxIcon]::Warning
        )
        if ($confirm -ne [System.Windows.Forms.DialogResult]::Yes) { return }

        $prevCount = $script:ui.Apps.Count
        Push-UndoSnapshot -Description "清空全部 $prevCount 个应用"
        $script:ui.Apps.Clear()
        Save-UiConfig
        Refresh-AppListView
        Set-UiStatus -Message ("已清空全部 {0} 个应用并自动保存（可点「撤销」恢复）" -f $prevCount) -Kind 'Warn'
    }

    function Invoke-UndoInGui {
        if ($script:ui.UndoStack.Count -eq 0) { return }
        $lastIdx = $script:ui.UndoStack.Count - 1
        $snap = $script:ui.UndoStack[$lastIdx]
        $script:ui.UndoStack.RemoveAt($lastIdx)

        $script:ui.Apps = Copy-AppList -Apps $snap.Apps
        Save-UiConfig
        Refresh-AppListView
        $desc = if (-not [string]::IsNullOrWhiteSpace($snap.Description)) { "（已撤销：$($snap.Description)）" } else { '' }
        Set-UiStatus -Message ("已恢复到上一步状态$desc，并自动保存") -Kind 'Success'
    }

    function Move-SelectedInGui {
        param(
            [Parameter(Mandatory = $true)]
            [ValidateSet(-1, 1)]
            [int]$Delta
        )
        $lv = $script:ui.ListView
        $selIndices = @($lv.SelectedIndices | ForEach-Object { [int]$_ } | Sort-Object)
        if ($selIndices.Count -eq 0) { return }

        if ($Delta -lt 0 -and $selIndices[0] -le 0) { return }
        if ($Delta -gt 0 -and $selIndices[$selIndices.Count - 1] -ge ($script:ui.Apps.Count - 1)) { return }

        Push-UndoSnapshot -Description '调整顺序'
        $newSelection = New-Object System.Collections.ArrayList

        if ($Delta -lt 0) {
            foreach ($idx in $selIndices) {
                $tmp = $script:ui.Apps[$idx - 1]
                $script:ui.Apps[$idx - 1] = $script:ui.Apps[$idx]
                $script:ui.Apps[$idx] = $tmp
                [void]$newSelection.Add($idx - 1)
            }
        } else {
            for ($k = $selIndices.Count - 1; $k -ge 0; $k--) {
                $idx = $selIndices[$k]
                $tmp = $script:ui.Apps[$idx + 1]
                $script:ui.Apps[$idx + 1] = $script:ui.Apps[$idx]
                $script:ui.Apps[$idx] = $tmp
                [void]$newSelection.Add($idx + 1)
            }
        }

        Save-UiConfig
        Refresh-AppListView -SelectIndices @($newSelection.ToArray())
        Set-UiStatus -Message '已调整启动顺序并自动保存' -Kind 'Info'
    }

    function Set-SelectedEnabledInGui {
        param([bool]$Enabled)
        $lv = $script:ui.ListView
        $selIndices = @($lv.SelectedIndices | ForEach-Object { [int]$_ } | Sort-Object)
        if ($selIndices.Count -eq 0) { return }

        $actionDesc = if ($Enabled) { '启用应用' } else { '禁用应用' }
        Push-UndoSnapshot -Description $actionDesc
        foreach ($idx in $selIndices) {
            $script:ui.Apps[$idx].enabled = $Enabled
        }
        Save-UiConfig
        Refresh-AppListView -SelectIndices $selIndices
        $verb = if ($Enabled) { '启用' } else { '禁用' }
        Set-UiStatus -Message ("已{0}选中的 {1} 个应用并自动保存" -f $verb, $selIndices.Count) -Kind 'Info'
    }

    function Rename-SelectedInGui {
        $lv = $script:ui.ListView
        if ($lv.SelectedIndices.Count -ne 1) { return }
        $idx = [int]$lv.SelectedIndices[0]
        $currentName = [string](Get-OptionalPropertyValue -Object $script:ui.Apps[$idx] -Name 'name' -DefaultValue '')
        $newName = Show-RenameDialog -CurrentName $currentName -Owner $script:ui.Form
        if ([string]::IsNullOrWhiteSpace($newName) -or $newName -ceq $currentName) { return }

        Push-UndoSnapshot -Description '重命名应用'
        $script:ui.Apps[$idx].name = $newName
        Save-UiConfig
        Refresh-AppListView -SelectIndices @($idx)
        Set-UiStatus -Message ("已重命名为「{0}」并自动保存" -f $newName) -Kind 'Success'
    }

    function Open-SelectedInExplorer {
        $lv = $script:ui.ListView
        if ($lv.SelectedIndices.Count -ne 1) { return }
        $idx = [int]$lv.SelectedIndices[0]
        $rawPath = [string](Get-OptionalPropertyValue -Object $script:ui.Apps[$idx] -Name 'path' -DefaultValue '')
        $resolved = Resolve-AppPath -RawPath $rawPath
        if (-not [string]::IsNullOrWhiteSpace($resolved) -and (Test-Path -LiteralPath $resolved -PathType Leaf)) {
            Start-Process -FilePath 'explorer.exe' -ArgumentList ('/select,"' + $resolved + '"') | Out-Null
        } else {
            Set-UiStatus -Message ("无法定位：文件不存在 ({0})" -f $resolved) -Kind 'Error'
        }
    }

    function Browse-AndAddInGui {
        $dialog = New-Object System.Windows.Forms.OpenFileDialog
        $dialog.Title = '选择要添加到日常启动清单的应用（可多选）'
        $dialog.Filter = '桌面应用或快捷方式 (*.exe;*.lnk)|*.exe;*.lnk|所有文件 (*.*)|*.*'
        $dialog.Multiselect = $true
        # 保留 .lnk 原始路径，避免系统自动解引用丢失快捷方式启动参数
        $dialog.DereferenceLinks = $false

        $res = $dialog.ShowDialog($script:ui.Form)
        if ($res -eq [System.Windows.Forms.DialogResult]::OK -and $dialog.FileNames.Count -gt 0) {
            Add-PathsInGui -Paths @($dialog.FileNames)
        }
        $dialog.Dispose()
    }

    # --- 构建窗体 ---
    $form = New-Object System.Windows.Forms.Form
    $form.Text = '日常启动应用管理 - batch-launch'
    $form.Size = New-Object System.Drawing.Size(880, 600)
    $form.MinimumSize = New-Object System.Drawing.Size(760, 480)
    $form.StartPosition = [System.Windows.Forms.FormStartPosition]::CenterScreen
    $form.BackColor = [System.Drawing.Color]::White
    $form.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 9.5)
    $form.AllowDrop = $true
    $form.KeyPreview = $true
    $script:ui.Form = $form

    # 1. 顶部拖放提示区
    $dropContainer = New-Object System.Windows.Forms.Panel
    $dropContainer.Dock = [System.Windows.Forms.DockStyle]::Top
    $dropContainer.Height = 96
    $dropContainer.Padding = New-Object System.Windows.Forms.Padding(14, 12, 14, 6)
    $dropContainer.BackColor = [System.Drawing.Color]::White
    $dropContainer.AllowDrop = $true

    $dropPanel = New-Object System.Windows.Forms.Panel
    $dropPanel.Dock = [System.Windows.Forms.DockStyle]::Fill
    $dropPanel.BackColor = [System.Drawing.Color]::FromArgb(243, 248, 255)
    $dropPanel.AllowDrop = $true
    $script:ui.DropPanel = $dropPanel

    $dropPanel.Add_Paint({
        param($sender, $e)
        $borderColor = if ($script:ui.IsDragActive) {
            [System.Drawing.Color]::FromArgb(37, 99, 235)
        } else {
            [System.Drawing.Color]::FromArgb(147, 197, 253)
        }
        $pen = New-Object System.Drawing.Pen($borderColor, 2)
        if (-not $script:ui.IsDragActive) {
            $pen.DashStyle = [System.Drawing.Drawing2D.DashStyle]::Dash
        }
        $rect = New-Object System.Drawing.Rectangle(1, 1, ($sender.Width - 3), ($sender.Height - 3))
        $e.Graphics.DrawRectangle($pen, $rect)
        $pen.Dispose()
    })

    $dropTitle = New-Object System.Windows.Forms.Label
    $dropTitle.Text = '将 .exe 或 .lnk 快捷方式拖到窗口任意位置即可添加'
    $dropTitle.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 11, [System.Drawing.FontStyle]::Bold)
    $dropTitle.ForeColor = [System.Drawing.Color]::FromArgb(30, 64, 175)
    $dropTitle.Dock = [System.Windows.Forms.DockStyle]::Top
    $dropTitle.Height = 38
    $dropTitle.TextAlign = [System.Drawing.ContentAlignment]::BottomCenter
    $dropTitle.AllowDrop = $true
    $script:ui.DropTitle = $dropTitle

    $dropSub = New-Object System.Windows.Forms.Label
    $dropSub.Text = '支持一次框选多个，也支持分批连续拖入 · 选中条目按 Delete 可直接移除 · 所有改动自动保存'
    $dropSub.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 8.75)
    $dropSub.ForeColor = [System.Drawing.Color]::FromArgb(100, 116, 139)
    $dropSub.Dock = [System.Windows.Forms.DockStyle]::Fill
    $dropSub.TextAlign = [System.Drawing.ContentAlignment]::TopCenter
    $dropSub.Padding = New-Object System.Windows.Forms.Padding(0, 4, 0, 0)
    $dropSub.AllowDrop = $true
    $script:ui.DropSubTitle = $dropSub

    $dropPanel.Controls.Add($dropSub)
    $dropPanel.Controls.Add($dropTitle)
    $dropContainer.Controls.Add($dropPanel)

    # 2. 操作工具栏
    $toolbarPanel = New-Object System.Windows.Forms.Panel
    $toolbarPanel.Dock = [System.Windows.Forms.DockStyle]::Top
    $toolbarPanel.Height = 46
    $toolbarPanel.Padding = New-Object System.Windows.Forms.Padding(14, 4, 14, 6)
    $toolbarPanel.BackColor = [System.Drawing.Color]::White
    $toolbarPanel.AllowDrop = $true

    $leftFlow = New-Object System.Windows.Forms.FlowLayoutPanel
    $leftFlow.Dock = [System.Windows.Forms.DockStyle]::Left
    $leftFlow.Width = 490
    $leftFlow.FlowDirection = [System.Windows.Forms.FlowDirection]::LeftToRight
    $leftFlow.WrapContents = $false
    $leftFlow.Padding = New-Object System.Windows.Forms.Padding(0, 2, 0, 0)
    $leftFlow.AllowDrop = $true

    $btnBrowse = New-Object System.Windows.Forms.Button
    $btnBrowse.Text = '+ 浏览添加...'
    $btnBrowse.Size = New-Object System.Drawing.Size(108, 30)
    $btnBrowse.BackColor = [System.Drawing.Color]::FromArgb(37, 99, 235)
    $btnBrowse.ForeColor = [System.Drawing.Color]::White
    $btnBrowse.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnBrowse.FlatAppearance.BorderSize = 0
    $btnBrowse.Margin = New-Object System.Windows.Forms.Padding(0, 0, 8, 0)
    $btnBrowse.Add_Click({ Browse-AndAddInGui })
    $leftFlow.Controls.Add($btnBrowse)

    $btnRemove = New-Object System.Windows.Forms.Button
    $btnRemove.Text = '删除选中 (Del)'
    $btnRemove.Size = New-Object System.Drawing.Size(118, 30)
    $btnRemove.Margin = New-Object System.Windows.Forms.Padding(0, 0, 8, 0)
    $btnRemove.Add_Click({ Remove-SelectedInGui })
    $leftFlow.Controls.Add($btnRemove)
    $script:ui.BtnRemove = $btnRemove

    $btnUndo = New-Object System.Windows.Forms.Button
    $btnUndo.Text = '撤销 (Ctrl+Z)'
    $btnUndo.Size = New-Object System.Drawing.Size(112, 30)
    $btnUndo.Margin = New-Object System.Windows.Forms.Padding(0, 0, 8, 0)
    $btnUndo.Add_Click({ Invoke-UndoInGui })
    $leftFlow.Controls.Add($btnUndo)
    $script:ui.BtnUndo = $btnUndo

    $btnClear = New-Object System.Windows.Forms.Button
    $btnClear.Text = '清空全部'
    $btnClear.Size = New-Object System.Drawing.Size(86, 30)
    $btnClear.ForeColor = [System.Drawing.Color]::FromArgb(185, 28, 28)
    $btnClear.Margin = New-Object System.Windows.Forms.Padding(0, 0, 0, 0)
    $btnClear.Add_Click({ Clear-AllInGui })
    $leftFlow.Controls.Add($btnClear)
    $script:ui.BtnClear = $btnClear

    $rightFlow = New-Object System.Windows.Forms.FlowLayoutPanel
    $rightFlow.Dock = [System.Windows.Forms.DockStyle]::Right
    $rightFlow.Width = 240
    $rightFlow.FlowDirection = [System.Windows.Forms.FlowDirection]::RightToLeft
    $rightFlow.WrapContents = $false
    $rightFlow.Padding = New-Object System.Windows.Forms.Padding(0, 2, 0, 0)
    $rightFlow.AllowDrop = $true

    $btnLocate = New-Object System.Windows.Forms.Button
    $btnLocate.Text = '定位文件'
    $btnLocate.Size = New-Object System.Drawing.Size(82, 30)
    $btnLocate.Margin = New-Object System.Windows.Forms.Padding(8, 0, 0, 0)
    $btnLocate.Add_Click({ Open-SelectedInExplorer })
    $rightFlow.Controls.Add($btnLocate)
    $script:ui.BtnLocate = $btnLocate

    $btnMoveDown = New-Object System.Windows.Forms.Button
    $btnMoveDown.Text = '↓ 下移'
    $btnMoveDown.Size = New-Object System.Drawing.Size(68, 30)
    $btnMoveDown.Margin = New-Object System.Windows.Forms.Padding(6, 0, 0, 0)
    $btnMoveDown.Add_Click({ Move-SelectedInGui -Delta 1 })
    $rightFlow.Controls.Add($btnMoveDown)
    $script:ui.BtnMoveDown = $btnMoveDown

    $btnMoveUp = New-Object System.Windows.Forms.Button
    $btnMoveUp.Text = '↑ 上移'
    $btnMoveUp.Size = New-Object System.Drawing.Size(68, 30)
    $btnMoveUp.Margin = New-Object System.Windows.Forms.Padding(0, 0, 0, 0)
    $btnMoveUp.Add_Click({ Move-SelectedInGui -Delta -1 })
    $rightFlow.Controls.Add($btnMoveUp)
    $script:ui.BtnMoveUp = $btnMoveUp

    $toolbarPanel.Controls.Add($rightFlow)
    $toolbarPanel.Controls.Add($leftFlow)

    # 3. 底部状态栏
    $bottomPanel = New-Object System.Windows.Forms.Panel
    $bottomPanel.Dock = [System.Windows.Forms.DockStyle]::Bottom
    $bottomPanel.Height = 44
    $bottomPanel.Padding = New-Object System.Windows.Forms.Padding(14, 6, 14, 8)
    $bottomPanel.BackColor = [System.Drawing.Color]::FromArgb(248, 250, 252)

    $bottomPanel.Add_Paint({
        param($sender, $e)
        $pen = New-Object System.Drawing.Pen([System.Drawing.Color]::FromArgb(226, 232, 240), 1)
        $e.Graphics.DrawLine($pen, 0, 0, $sender.Width, 0)
        $pen.Dispose()
    })

    $btnClose = New-Object System.Windows.Forms.Button
    $btnClose.Text = '完成关闭'
    $btnClose.Dock = [System.Windows.Forms.DockStyle]::Right
    $btnClose.Width = 86
    $btnClose.Add_Click({ $script:ui.Form.Close() })

    $countLabel = New-Object System.Windows.Forms.Label
    $countLabel.Text = '共 0 个应用'
    $countLabel.Dock = [System.Windows.Forms.DockStyle]::Right
    $countLabel.Width = 175
    $countLabel.TextAlign = [System.Drawing.ContentAlignment]::MiddleRight
    $countLabel.ForeColor = [System.Drawing.Color]::FromArgb(71, 85, 105)
    $countLabel.Padding = New-Object System.Windows.Forms.Padding(0, 0, 12, 0)
    $script:ui.CountLabel = $countLabel

    $statusLabel = New-Object System.Windows.Forms.Label
    $statusLabel.Text = '就绪：直接把应用图标拖进窗口即可添加（勾选框可控制启用/禁用）'
    $statusLabel.Dock = [System.Windows.Forms.DockStyle]::Fill
    $statusLabel.TextAlign = [System.Drawing.ContentAlignment]::MiddleLeft
    $statusLabel.AutoEllipsis = $true
    $statusLabel.ForeColor = [System.Drawing.Color]::FromArgb(75, 85, 99)
    $script:ui.StatusLabel = $statusLabel

    $bottomPanel.Controls.Add($statusLabel)
    $bottomPanel.Controls.Add($countLabel)
    $bottomPanel.Controls.Add($btnClose)

    # 4. 中间应用列表
    $listContainer = New-Object System.Windows.Forms.Panel
    $listContainer.Dock = [System.Windows.Forms.DockStyle]::Fill
    $listContainer.Padding = New-Object System.Windows.Forms.Padding(14, 2, 14, 10)
    $listContainer.BackColor = [System.Drawing.Color]::White
    $listContainer.AllowDrop = $true

    $lv = New-Object System.Windows.Forms.ListView
    $lv.Dock = [System.Windows.Forms.DockStyle]::Fill
    $lv.View = [System.Windows.Forms.View]::Details
    $lv.CheckBoxes = $true
    $lv.FullRowSelect = $true
    $lv.GridLines = $true
    $lv.HideSelection = $false
    $lv.MultiSelect = $true
    $lv.AllowDrop = $true
    $lv.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    $lv.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 9.25)

    [void]$lv.Columns.Add('启用', 62)
    [void]$lv.Columns.Add('应用名称', 180)
    [void]$lv.Columns.Add('进程名', 135)
    [void]$lv.Columns.Add('路径', 450)
    $script:ui.ListView = $lv

    # 右键菜单
    $ctxMenu = New-Object System.Windows.Forms.ContextMenuStrip
    $miRemove = $ctxMenu.Items.Add('删除选中 (Del)')
    $miRemove.Add_Click({ Remove-SelectedInGui })
    $miRename = $ctxMenu.Items.Add('重命名显示名称...')
    $miRename.Add_Click({ Rename-SelectedInGui })
    [void]$ctxMenu.Items.Add('-')
    $miEnable = $ctxMenu.Items.Add('启用选中项')
    $miEnable.Add_Click({ Set-SelectedEnabledInGui -Enabled $true })
    $miDisable = $ctxMenu.Items.Add('禁用选中项')
    $miDisable.Add_Click({ Set-SelectedEnabledInGui -Enabled $false })
    [void]$ctxMenu.Items.Add('-')
    $miUp = $ctxMenu.Items.Add('上移')
    $miUp.Add_Click({ Move-SelectedInGui -Delta -1 })
    $miDown = $ctxMenu.Items.Add('下移')
    $miDown.Add_Click({ Move-SelectedInGui -Delta 1 })
    [void]$ctxMenu.Items.Add('-')
    $miLocate = $ctxMenu.Items.Add('在资源管理器中定位')
    $miLocate.Add_Click({ Open-SelectedInExplorer })

    $ctxMenu.Add_Opening({
        $cnt = $script:ui.ListView.SelectedIndices.Count
        $miRemove.Enabled = ($cnt -gt 0)
        $miRename.Enabled = ($cnt -eq 1)
        $miEnable.Enabled = ($cnt -gt 0)
        $miDisable.Enabled = ($cnt -gt 0)
        $miUp.Enabled = $script:ui.BtnMoveUp.Enabled
        $miDown.Enabled = $script:ui.BtnMoveDown.Enabled
        $miLocate.Enabled = ($cnt -eq 1)
    })
    $lv.ContextMenuStrip = $ctxMenu

    $lv.Add_SelectedIndexChanged({ Update-UiButtons })
    $lv.Add_SizeChanged({ Resize-ListColumns })
    $lv.Add_ItemChecked({
        param($sender, $e)
        if ($script:ui.IsRefreshing) { return }
        $idx = $e.Item.Index
        if ($idx -lt 0 -or $idx -ge $script:ui.Apps.Count) { return }
        $newVal = [bool]$e.Item.Checked
        $oldVal = [bool](Get-OptionalPropertyValue -Object $script:ui.Apps[$idx] -Name 'enabled' -DefaultValue $true)
        if ($newVal -eq $oldVal) { return }

        $actionDesc = if ($newVal) { '启用应用' } else { '禁用应用' }
        Push-UndoSnapshot -Description $actionDesc
        $script:ui.Apps[$idx].enabled = $newVal
        Save-UiConfig

        $rawPath = [string](Get-OptionalPropertyValue -Object $script:ui.Apps[$idx] -Name 'path' -DefaultValue '')
        $resolved = Resolve-AppPath -RawPath $rawPath
        $exists = (-not [string]::IsNullOrWhiteSpace($resolved)) -and (Test-Path -LiteralPath $resolved -PathType Leaf)
        if (-not $exists) {
            $e.Item.ForeColor = [System.Drawing.Color]::FromArgb(190, 45, 45)
        } elseif (-not $newVal) {
            $e.Item.ForeColor = [System.Drawing.Color]::FromArgb(145, 145, 145)
        } else {
            $e.Item.ForeColor = [System.Drawing.Color]::FromArgb(24, 24, 27)
        }

        Update-UiButtons
        $verb = if ($newVal) { '已启用' } else { '已禁用' }
        Set-UiStatus -Message ("{0}：{1}（已自动保存）" -f $verb, $script:ui.Apps[$idx].name) -Kind 'Info'
    })

    $listContainer.Controls.Add($lv)

    # 统一注册拖放事件到所有顶层/内部容器，确保拖到窗口任何地方都能响应
    $dragEnterHandler = {
        param($sender, $e)
        if ($e.Data.GetDataPresent([System.Windows.Forms.DataFormats]::FileDrop)) {
            $e.Effect = [System.Windows.Forms.DragDropEffects]::Copy
            Set-DropHighlight -Active $true
        } else {
            $e.Effect = [System.Windows.Forms.DragDropEffects]::None
        }
    }

    $dragLeaveHandler = {
        param($sender, $e)
        # 光标移出窗口外部时取消高亮
        $pt = $script:ui.Form.PointToClient([System.Windows.Forms.Control]::MousePosition)
        if (-not $script:ui.Form.ClientRectangle.Contains($pt)) {
            Set-DropHighlight -Active $false
        }
    }

    $dragDropHandler = {
        param($sender, $e)
        Set-DropHighlight -Active $false
        if ($e.Data.GetDataPresent([System.Windows.Forms.DataFormats]::FileDrop)) {
            $files = @($e.Data.GetData([System.Windows.Forms.DataFormats]::FileDrop))
            if ($files.Count -gt 0) {
                Add-PathsInGui -Paths $files
            }
        }
    }

    $dropTargets = @($form, $dropContainer, $dropPanel, $dropTitle, $dropSub, $toolbarPanel, $leftFlow, $rightFlow, $listContainer, $lv)
    foreach ($ctrl in $dropTargets) {
        $ctrl.Add_DragEnter($dragEnterHandler)
        $ctrl.Add_DragLeave($dragLeaveHandler)
        $ctrl.Add_DragDrop($dragDropHandler)
    }

    # 全局快捷键
    $form.Add_KeyDown({
        param($sender, $e)
        if ($e.KeyCode -eq [System.Windows.Forms.Keys]::Delete) {
            if ($script:ui.ListView.SelectedIndices.Count -gt 0) {
                Remove-SelectedInGui
                $e.Handled = $true
            }
        } elseif ($e.Control -and $e.KeyCode -eq [System.Windows.Forms.Keys]::Z) {
            if ($script:ui.UndoStack.Count -gt 0) {
                Invoke-UndoInGui
                $e.Handled = $true
            }
        } elseif ($e.Control -and $e.KeyCode -eq [System.Windows.Forms.Keys]::A) {
            $script:ui.ListView.BeginUpdate()
            try {
                foreach ($it in $script:ui.ListView.Items) {
                    $it.Selected = $true
                }
            } finally {
                $script:ui.ListView.EndUpdate()
            }
            Update-UiButtons
            $e.Handled = $true
        }
    })

    # 按 Dock 顺序装配（Fill 先加，然后 Top/Bottom 按由内向外）
    $form.Controls.Add($listContainer)
    $form.Controls.Add($toolbarPanel)
    $form.Controls.Add($dropContainer)
    $form.Controls.Add($bottomPanel)

    $form.Add_Shown({
        Resize-ListColumns
        Refresh-AppListView
        $initArr = @($InitialPaths | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
        if ($initArr.Count -gt 0) {
            Add-PathsInGui -Paths $initArr
        }
        $form.Activate()
    })

    [void]$form.ShowDialog()
    $form.Dispose()
    return 0
}

$cleanInputPaths = @()
if ($null -ne $InputPaths -and $InputPaths.Count -gt 0) {
    $cleanInputPaths = @($InputPaths | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
}

if ($NoGui) {
    $exitCode = Invoke-CliMode -ConfigFile $ConfigPath -Paths $cleanInputPaths -NoPauseFlag:$NoPause
    exit $exitCode
}

try {
    $exitCode = Show-AppManagerWindow -ConfigFile $ConfigPath -InitialPaths $cleanInputPaths
    exit $exitCode
} catch {
    # 极端无界面环境下自动回退命令行模式
    if ($cleanInputPaths.Count -gt 0) {
        $exitCode = Invoke-CliMode -ConfigFile $ConfigPath -Paths $cleanInputPaths -NoPauseFlag:$NoPause
        exit $exitCode
    }
    Write-Host ("无法打开图形管理窗口：{0}" -f $_.Exception.Message) -ForegroundColor Red
    Wait-KeyToExit -NoPause:$NoPause
    exit 1
}
