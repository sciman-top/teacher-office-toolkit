<#
.SYNOPSIS
    新电脑 / GitHub 拉取同步后的一键环境对齐脚本（幂等、无需管理员权限）。
.DESCRIPTION
    1. 检查本机 yt-dlp、N_m3u8DL-RE、ffmpeg、ffprobe 是否就绪（加 -InstallMissing 可自动通过 winget 补齐，加 -UpgradeTools 可升级）；
    2. 幂等注册 HKCU 的 m3u8dl: 与 m3u8dlre: 协议指向当前电脑的仓库路径；
    3. 幂等创建桌面“猫抓批量下载.lnk”并绑定 Ctrl+Alt+D 全局快捷键；
    4. 检查并提示 config.local.json 状态。
#>
[CmdletBinding()]
param(
    [switch]$InstallMissing,
    [switch]$UpgradeTools,
    [switch]$SkipProtocol,
    [switch]$SkipShortcut
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Sync-SessionPath {
    $machinePath = [Environment]::GetEnvironmentVariable('Path', 'Machine')
    $userPath = [Environment]::GetEnvironmentVariable('Path', 'User')
    $env:Path = "$machinePath;$userPath"
}

$tools = @(
    @{ Name = 'yt-dlp'; Winget = 'yt-dlp.yt-dlp' },
    @{ Name = 'N_m3u8DL-RE'; Winget = 'nilaoda.N_m3u8DL-RE' },
    @{ Name = 'ffmpeg'; Winget = 'Gyan.FFmpeg' },
    @{ Name = 'ffprobe'; Winget = 'Gyan.FFmpeg' }
)

Write-Host '=== 1. 检查本机工具链 ===' -ForegroundColor Cyan
Sync-SessionPath
$missingWingetIds = [System.Collections.Generic.HashSet[string]]::new()
foreach ($t in $tools) {
    $cmd = Get-Command $t.Name -ErrorAction SilentlyContinue
    if ($cmd) {
        Write-Host "  [OK] $($t.Name) -> $($cmd.Source)" -ForegroundColor Green
    }
    else {
        Write-Host "  [缺失] $($t.Name) (winget: $($t.Winget))" -ForegroundColor Yellow
        $null = $missingWingetIds.Add($t.Winget)
    }
}

if ($missingWingetIds.Count -gt 0) {
    if ($InstallMissing) {
        foreach ($id in $missingWingetIds) {
            Write-Host "正在通过 winget 安装：$id ..." -ForegroundColor Cyan
            & winget install --id $id --exact --accept-package-agreements --accept-source-agreements
        }
        Sync-SessionPath
    }
    else {
        Write-Warning "存在缺失工具，可加 -InstallMissing 自动安装：pwsh -NoProfile -File .\scripts\setup.ps1 -InstallMissing"
    }
}

if ($UpgradeTools) {
    $uniqueIds = @($tools | ForEach-Object { $_.Winget } | Select-Object -Unique)
    foreach ($id in $uniqueIds) {
        Write-Host "正在检查升级：$id ..." -ForegroundColor Cyan
        & winget upgrade --id $id --exact --accept-package-agreements --accept-source-agreements
    }
    Sync-SessionPath
}

if (-not $SkipProtocol) {
    Write-Host "`n=== 2. 对齐当前用户自定义协议 (m3u8dl / m3u8dlre) ===" -ForegroundColor Cyan
    & (Join-Path $PSScriptRoot 'register-protocol.ps1') -Action install
}

if (-not $SkipShortcut) {
    Write-Host "`n=== 3. 对齐桌面快捷方式与全局快捷键 (Ctrl+Alt+D) ===" -ForegroundColor Cyan
    & (Join-Path $PSScriptRoot 'install-shortcut.ps1') -Action install
}

Write-Host "`n=== 4. 检查本地配置与最终门禁 ===" -ForegroundColor Cyan
$repoRoot = Split-Path -Parent $PSScriptRoot
$localCfg = Join-Path $repoRoot 'config.local.json'
if (Test-Path -LiteralPath $localCfg) {
    Write-Host "  [OK] 已存在本地配置：$localCfg" -ForegroundColor Green
}
else {
    Write-Host "  [提示] 未配置 config.local.json，将默认输出到当前电脑桌面 TeacherToolkitMedia。" -ForegroundColor DarkCyan
}

& (Join-Path $PSScriptRoot 'media-helper.ps1') -Action check
exit $LASTEXITCODE
