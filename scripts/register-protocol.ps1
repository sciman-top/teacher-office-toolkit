<#
.SYNOPSIS
    在当前用户（HKCU）注册、备份、卸载或恢复猫抓 m3u8dl: 与 m3u8dlre: 自定义协议（无需管理员权限）。
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [ValidateSet('install', 'uninstall', 'restore', 'status')]
    [string]$Action,

    [ValidateSet('m3u8dl', 'm3u8dlre')]
    [string[]]$Schemes = @('m3u8dl', 'm3u8dlre'),

    [string]$BackupFile
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$backupDir = Join-Path $env:LOCALAPPDATA 'TeacherToolkitMedia\backups'

function Backup-ProtocolRegistry {
    param([Parameter(Mandatory = $true)][string]$Scheme)
    $regRoot = "HKCU:\Software\Classes\$Scheme"
    if (-not (Test-Path -LiteralPath $regRoot)) {
        return $null
    }
    if (-not (Test-Path -LiteralPath $backupDir)) {
        $null = New-Item -ItemType Directory -Path $backupDir -Force
    }
    $stamp = Get-Date -Format 'yyyyMMdd_HHmmss'
    $outFile = Join-Path $backupDir "${Scheme}_$stamp.reg"
    & reg.exe export "HKCU\Software\Classes\$Scheme" $outFile /y | Out-Null
    if ($LASTEXITCODE -ne 0) {
        throw "备份协议 $Scheme 注册表失败（退出码 $LASTEXITCODE）。"
    }
    return $outFile
}

switch ($Action) {
    'status' {
        $statusList = foreach ($s in $Schemes) {
            $regRoot = "HKCU:\Software\Classes\$s"
            $exists = Test-Path -LiteralPath $regRoot
            $cmdPath = Join-Path $regRoot 'shell\open\command'
            $cmdVal = if (Test-Path -LiteralPath $cmdPath) { (Get-ItemProperty -LiteralPath $cmdPath).'(default)' } else { '' }
            [PSCustomObject]@{
                Scheme     = $s
                Registered = $exists
                Command    = $cmdVal
            }
        }
        $statusList | Format-Table -AutoSize
        $backups = if (Test-Path -LiteralPath $backupDir) {
            Get-ChildItem -LiteralPath $backupDir -Filter '*.reg' | Sort-Object LastWriteTime -Descending | Select-Object -ExpandProperty FullName
        } else { @() }
        Write-Host "BackupDir: $backupDir ($(@($backups).Count) 个备份)" -ForegroundColor DarkCyan
        exit 0
    }

    'install' {
        $pwshCmd = Get-Command pwsh -ErrorAction SilentlyContinue
        if (-not $pwshCmd) {
            throw '未找到 PowerShell 7 (pwsh.exe)。'
        }
        $handlerPath = Join-Path $PSScriptRoot 'protocol-handler.ps1'
        if (-not (Test-Path -LiteralPath $handlerPath)) {
            throw "未找到协议处理脚本：$handlerPath"
        }

        foreach ($s in $Schemes) {
            $regRoot = "HKCU:\Software\Classes\$s"
            $bak = Backup-ProtocolRegistry -Scheme $s
            if ($bak) {
                Write-Host "[已备份原注册表 $s] $bak" -ForegroundColor Yellow
            }

            $commandKey = Join-Path $regRoot 'shell\open\command'
            $null = New-Item -Path $commandKey -Force
            Set-ItemProperty -Path $regRoot -Name '(default)' -Value "URL:CatCatch $s Protocol"
            Set-ItemProperty -Path $regRoot -Name 'URL Protocol' -Value ''

            $launchCmd = "`"$($pwshCmd.Source)`" -NoProfile -ExecutionPolicy Bypass -File `"$handlerPath`" -Uri `"%1`""
            Set-ItemProperty -Path $commandKey -Name '(default)' -Value $launchCmd

            Write-Host "[已注册 HKCU 协议] ${s}: -> $handlerPath" -ForegroundColor Green
        }
        exit 0
    }

    'uninstall' {
        foreach ($s in $Schemes) {
            $regRoot = "HKCU:\Software\Classes\$s"
            if (-not (Test-Path -LiteralPath $regRoot)) {
                Write-Host "未检测到 ${s}: 协议注册项，跳过。" -ForegroundColor Yellow
                continue
            }
            $bak = Backup-ProtocolRegistry -Scheme $s
            if ($bak) {
                Write-Host "[已备份 $s] $bak" -ForegroundColor Yellow
            }
            Remove-Item -LiteralPath $regRoot -Recurse -Force
            Write-Host "[已卸载] HKCU\Software\Classes\$s" -ForegroundColor Green
        }
        exit 0
    }

    'restore' {
        if ([string]::IsNullOrWhiteSpace($BackupFile)) {
            if (-not (Test-Path -LiteralPath $backupDir)) {
                throw '未找到任何备份目录。'
            }
            $latest = Get-ChildItem -LiteralPath $backupDir -Filter '*.reg' | Sort-Object LastWriteTime -Descending | Select-Object -First 1
            if (-not $latest) {
                throw '备份目录中没有任何 .reg 文件。'
            }
            $BackupFile = $latest.FullName
        }
        if (-not (Test-Path -LiteralPath $BackupFile)) {
            throw "备份文件不存在：$BackupFile"
        }
        & reg.exe import $BackupFile | Out-Null
        if ($LASTEXITCODE -ne 0) {
            throw "恢复注册表失败（退出码 $LASTEXITCODE）。"
        }
        Write-Host "[已恢复] $BackupFile" -ForegroundColor Green
        exit 0
    }
}
