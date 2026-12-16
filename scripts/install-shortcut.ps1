<#
.SYNOPSIS
    安装或卸载 Windows 原生“猫抓批量下载”桌面快捷方式（绑定全局快捷键 Ctrl+Alt+D，零常驻进程）。
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [ValidateSet('install', 'uninstall', 'status')]
    [string]$Action,

    [string]$Hotkey = 'Ctrl+Alt+D'
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$desktop = [Environment]::GetFolderPath('Desktop')
if ([string]::IsNullOrWhiteSpace($desktop)) { $desktop = Join-Path $HOME 'Desktop' }
$lnkPath = Join-Path $desktop '猫抓批量下载.lnk'

switch ($Action) {
    'status' {
        $exists = Test-Path -LiteralPath $lnkPath
        $hk = ''
        $target = ''
        if ($exists) {
            $ws = New-Object -ComObject WScript.Shell
            $sc = $ws.CreateShortcut($lnkPath)
            $hk = $sc.Hotkey
            $target = "$($sc.TargetPath) $($sc.Arguments)"
        }
        [PSCustomObject]@{
            Exists = $exists
            Path   = $lnkPath
            Hotkey = $hk
            Target = $target
        } | Format-List
        exit 0
    }

    'install' {
        $pwshCmd = Get-Command pwsh -ErrorAction SilentlyContinue
        if (-not $pwshCmd) {
            throw '未找到 PowerShell 7 (pwsh.exe)。'
        }
        $quickScript = Join-Path $PSScriptRoot 'quick-batch.ps1'
        if (-not (Test-Path -LiteralPath $quickScript)) {
            throw "未找到入口脚本：$quickScript"
        }

        $ws = New-Object -ComObject WScript.Shell
        $sc = $ws.CreateShortcut($lnkPath)
        $sc.TargetPath = $pwshCmd.Source
        $sc.Arguments = "-NoProfile -ExecutionPolicy Bypass -File `"$quickScript`""
        $sc.WorkingDirectory = (Split-Path -Parent $PSScriptRoot)
        $sc.Description = '读取剪贴板中的猫抓批量链接并无损下载为 MP4'
        $sc.Hotkey = $Hotkey
        $sc.Save()

        Write-Host "[已创建快捷方式] $lnkPath (全局快捷键: $Hotkey)" -ForegroundColor Green
        exit 0
    }

    'uninstall' {
        if (Test-Path -LiteralPath $lnkPath) {
            Remove-Item -LiteralPath $lnkPath -Force
            Write-Host "[已删除快捷方式] $lnkPath" -ForegroundColor Green
        }
        else {
            Write-Host '未检测到桌面快捷方式，无需卸载。' -ForegroundColor Yellow
        }
        exit 0
    }
}
