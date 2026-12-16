<#
.SYNOPSIS
    猫抓剪贴板一键批量下载入口（供 Ctrl+Alt+D 全局快捷键与桌面快捷方式调用）。
.DESCRIPTION
    读取剪贴板中的 tkv1: 结构化资源列表或纯 URL 列表，防重复触发，自动识别剧名与子目录，
    调用 media-helper.ps1 依次下载并无损封装为 MP4。
#>
[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

if ($env:TEMP -and (Test-Path -LiteralPath $env:TEMP)) {
    Set-Location -LiteralPath $env:TEMP
}

. (Join-Path $PSScriptRoot 'common.ps1')

$lockDir = Join-Path $env:LOCALAPPDATA 'TeacherToolkitMedia\queue'
if (-not (Test-Path -LiteralPath $lockDir)) {
    $null = New-Item -ItemType Directory -Path $lockDir -Force
}
$batchLockPath = Join-Path $lockDir 'quick_batch.lock'
$batchLockStream = $null

try {
    try {
        $batchLockStream = [System.IO.File]::Open(
            $batchLockPath,
            [System.IO.FileMode]::OpenOrCreate,
            [System.IO.FileAccess]::ReadWrite,
            [System.IO.FileShare]::None
        )
    }
    catch {
        Write-Host '[防重提示] 已有剪贴板批量下载任务正在运行，请勿重复按快捷键。' -ForegroundColor Yellow
        Start-Sleep -Seconds 2
        exit 0
    }

    $clip = Get-Clipboard -Raw -ErrorAction SilentlyContinue
    if ([string]::IsNullOrWhiteSpace($clip)) {
        throw '剪贴板为空。请先在猫抓中勾选视频并点击“复制”，再按 Ctrl+Alt+D。'
    }

    $lines = @($clip -split "`r?`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ -and -not $_.StartsWith('#') })
    $structuredLines = @($lines | Where-Object { $_ -match '^(?:tkv1:|m3u8dl:|m3u8dlre:|open\?)' })
    $plainUrlLines = @($lines | Where-Object { $_ -match '^https?://' })

    if ($structuredLines.Count -eq 0 -and $plainUrlLines.Count -eq 0) {
        throw '剪贴板中未检测到有效的猫抓结构化数据（tkv1:）或 http/https 媒体链接。'
    }

    $helperPath = Join-Path $PSScriptRoot 'media-helper.ps1'
    $invokeParams = @{
        Action        = 'download'
        FromClipboard = $true
        Mp4           = $true
    }

    # 仅当剪贴板全是裸 URL（无结构化标题）且多于 1 条时，提示是否输入统一剧名（存在歧义才询问）
    if ($structuredLines.Count -eq 0 -and $plainUrlLines.Count -gt 0) {
        Write-Host "检测到 $($plainUrlLines.Count) 条纯 URL（不含猫抓标题信息）。" -ForegroundColor Cyan
        $customName = Read-Host '请输入统一剧名/前缀（直接回车则按各链接默认名称下载）'
        if (-not [string]::IsNullOrWhiteSpace($customName)) {
            $invokeParams['Name'] = $customName.Trim()
            if ($plainUrlLines.Count -gt 1) {
                $startRaw = Read-Host '请输入起始集数编号（默认 1）'
                if ($startRaw -match '^\d+$' -and [int]$startRaw -ge 1) {
                    $invokeParams['StartIndex'] = [int]$startRaw
                }
            }
        }
    }

    & $helperPath @invokeParams
    $code = [int]$LASTEXITCODE
    if ($code -ne 0) {
        throw "批量下载部分或全部失败（退出码 $code），请查看上方错误信息。"
    }

    Write-Host "`n[全部完成] 已保存至：$(Resolve-BaseOutputDir)" -ForegroundColor Green
    Start-Sleep -Seconds 3
    exit 0
}
catch {
    Write-Host "`n[错误] $($_.Exception.Message)" -ForegroundColor Red
    $null = Read-Host '按回车键关闭窗口'
    exit 1
}
finally {
    if ($null -ne $batchLockStream) {
        $batchLockStream.Dispose()
    }
}
