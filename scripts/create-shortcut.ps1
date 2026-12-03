#requires -Version 5.1
param(
    [string]$ShortcutName,
    [string]$DestinationDir,
    [switch]$NoPause
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

. (Join-Path -Path $PSScriptRoot -ChildPath 'common.ps1')
Initialize-ConsoleEnvironment

$projectRoot = Get-ProjectRoot -ScriptDir $PSScriptRoot
$targetBat = Join-Path -Path $projectRoot -ChildPath 'launch.bat'

if (-not (Test-Path -LiteralPath $targetBat -PathType Leaf)) {
    Write-Host ("未找到启动入口文件：{0}" -f $targetBat) -ForegroundColor Red
    Wait-KeyToExit -NoPause:$NoPause
    exit 1
}

Write-Host '========================================' -ForegroundColor Cyan
Write-Host '           创建桌面快捷方式             ' -ForegroundColor Cyan
Write-Host '========================================' -ForegroundColor Cyan

$defaultName = '一键启动日常应用'
if ([string]::IsNullOrWhiteSpace($ShortcutName)) {
    $inputName = ''
    try {
        $inputName = Read-Host ("请输入桌面快捷方式名称（直接回车使用默认：{0}）" -f $defaultName)
    } catch {
        $inputName = ''
    }
    if ([string]::IsNullOrWhiteSpace($inputName)) {
        $ShortcutName = $defaultName
    } else {
        $ShortcutName = $inputName.Trim()
    }
}

# 过滤 Windows 文件名非法字符
$invalidChars = [System.IO.Path]::GetInvalidFileNameChars()
foreach ($ch in $invalidChars) {
    $ShortcutName = $ShortcutName.Replace([string]$ch, '_')
}
if ($ShortcutName.EndsWith('.lnk', [System.StringComparison]::OrdinalIgnoreCase)) {
    $ShortcutName = $ShortcutName.Substring(0, $ShortcutName.Length - 4)
}
if ([string]::IsNullOrWhiteSpace($ShortcutName)) {
    $ShortcutName = $defaultName
}

if ([string]::IsNullOrWhiteSpace($DestinationDir)) {
    $DestinationDir = [Environment]::GetFolderPath('Desktop')
}
if (-not (Test-Path -LiteralPath $DestinationDir -PathType Container)) {
    New-Item -ItemType Directory -Path $DestinationDir -Force | Out-Null
}

$shortcutPath = Join-Path -Path $DestinationDir -ChildPath ($ShortcutName + '.lnk')

$shell = $null
$shortcut = $null
try {
    $shell = New-Object -ComObject WScript.Shell
    $shortcut = $shell.CreateShortcut($shortcutPath)
    $shortcut.TargetPath = $targetBat
    $shortcut.WorkingDirectory = $projectRoot
    $shortcut.Description = '一键批量启动日常所需应用'
    # 使用 Windows 系统内置“运行/启动”图标，无需额外图标文件
    $shortcut.IconLocation = '%SystemRoot%\System32\shell32.dll,24'
    $shortcut.Save()

    Write-Host ''
    Write-Host '桌面快捷方式创建成功！' -ForegroundColor Green
    Write-Host ("位置：{0}" -f $shortcutPath) -ForegroundColor Gray
    Write-Host ("指向：{0}" -f $targetBat) -ForegroundColor Gray
} catch {
    Write-Host ''
    Write-Host ("创建桌面快捷方式失败：{0}" -f $_.Exception.Message) -ForegroundColor Red
    Wait-KeyToExit -NoPause:$NoPause
    exit 1
} finally {
    if ($null -ne $shortcut) {
        [void][System.Runtime.InteropServices.Marshal]::ReleaseComObject($shortcut)
    }
    if ($null -ne $shell) {
        [void][System.Runtime.InteropServices.Marshal]::ReleaseComObject($shell)
    }
}

Wait-KeyToExit -NoPause:$NoPause
exit 0
