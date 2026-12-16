<#
.SYNOPSIS
    猫抓（Cat-Catch）m3u8dl: / m3u8dlre: 自定义协议统一安全分发与轻量队列入口。
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$Uri,

    [switch]$DryRun,
    [int]$MaxConcurrent = 0
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

if ($env:TEMP -and (Test-Path -LiteralPath $env:TEMP)) {
    Set-Location -LiteralPath $env:TEMP
}

. (Join-Path $PSScriptRoot 'common.ps1')

function Write-ProtocolErrorLog {
    param([string]$Message)
    try {
        $logDir = Join-Path $env:LOCALAPPDATA 'TeacherToolkitMedia\logs'
        if (-not (Test-Path -LiteralPath $logDir)) {
            $null = New-Item -ItemType Directory -Path $logDir -Force
        }
        $logFile = Join-Path $logDir 'protocol-error.log'
        $ts = Get-Date -Format 'yyyy-MM-dd HH:mm:ss'
        Add-Content -LiteralPath $logFile -Value "[$ts] $Message" -Encoding UTF8
    }
    catch {}
}

function Acquire-FileLock {
    param([Parameter(Mandatory = $true)][string]$Path)
    try {
        return [System.IO.File]::Open(
            $Path,
            [System.IO.FileMode]::OpenOrCreate,
            [System.IO.FileAccess]::ReadWrite,
            [System.IO.FileShare]::None
        )
    }
    catch {
        return $null
    }
}

function Enter-DownloadSlot {
    param(
        [Parameter(Mandatory = $true)][string]$QueueDir,
        [Parameter(Mandatory = $true)][int]$Limit
    )
    $waited = $false
    while ($true) {
        for ($s = 0; $s -lt $Limit; $s++) {
            $slotPath = Join-Path $QueueDir "slot_$s.lock"
            $stream = Acquire-FileLock -Path $slotPath
            if ($null -ne $stream) {
                return [PSCustomObject]@{ SlotIndex = $s; Stream = $stream }
            }
        }
        if (-not $waited) {
            Write-Host "[队列等待] 当前已有 $Limit 个下载任务运行中，等待空闲槽位..." -ForegroundColor Yellow
            $waited = $true
        }
        Start-Sleep -Seconds 2
    }
}

$dedupStream = $null
$slotHandle = $null

try {
    $trimmedUri = $Uri.Trim()
    if ($trimmedUri -notmatch '^(m3u8dl|m3u8dlre):') {
        throw '非法协议格式：仅接受 m3u8dl: 或 m3u8dlre: 协议调用。'
    }

    $parsed = ConvertFrom-StructuredPayload -InputLine $trimmedUri
    $helperPath = Join-Path $PSScriptRoot 'media-helper.ps1'
    if (-not (Test-Path -LiteralPath $helperPath)) {
        throw "未找到核心脚本：$helperPath"
    }

    $cfg = Get-RepoLocalConfig
    $slotLimit = if ($MaxConcurrent -gt 0) {
        $MaxConcurrent
    } elseif ($cfg -and $cfg.PSObject.Properties['MaxConcurrentDownloads'] -and [int]$cfg.MaxConcurrentDownloads -gt 0) {
        [int]$cfg.MaxConcurrentDownloads
    } else {
        2
    }
    $threads = if ($cfg -and $cfg.PSObject.Properties['ThreadCount'] -and [int]$cfg.ThreadCount -gt 0) {
        [int]$cfg.ThreadCount
    } else {
        8
    }

    $baseOutputDir = Resolve-BaseOutputDir
    $targetOutputDir = Get-SeriesOutputDir -BaseDir $baseOutputDir -Title $parsed.Title
    $fingerprint = Get-UrlFingerprint -RawUrl $parsed.Url

    if ($DryRun) {
        [PSCustomObject]@{
            Scheme        = $parsed.Scheme
            Url           = (Protect-LogUrl -RawUrl $parsed.Url)
            Title         = $parsed.Title
            OutputDir     = $targetOutputDir
            Referer       = $parsed.Referer
            HasUA         = [bool]$parsed.UserAgent
            Fingerprint   = $fingerprint
            MaxConcurrent = $slotLimit
            ThreadCount   = $threads
            Helper        = $helperPath
        } | Format-List
        exit 0
    }

    $queueDir = Join-Path $env:LOCALAPPDATA 'TeacherToolkitMedia\queue'
    if (-not (Test-Path -LiteralPath $queueDir)) {
        $null = New-Item -ItemType Directory -Path $queueDir -Force
    }

    $dedupPath = Join-Path $queueDir "task_$fingerprint.lock"
    $dedupStream = Acquire-FileLock -Path $dedupPath
    if ($null -eq $dedupStream) {
        Write-Host "[去重跳过] 相同媒体任务已在队列或下载中（指纹 $fingerprint）。" -ForegroundColor Yellow
        exit 0
    }

    $slotHandle = Enter-DownloadSlot -QueueDir $queueDir -Limit $slotLimit
    Write-Host "[队列就绪] 协议=$($parsed.Scheme) | 槽位=$($slotHandle.SlotIndex + 1)/$slotLimit | 线程=$threads" -ForegroundColor DarkCyan

    $invokeParams = @{
        Action      = 'download'
        Url         = $parsed.Url
        OutputDir   = $targetOutputDir
        ThreadCount = $threads
        Mp4         = $true
    }
    if ($parsed.Title) { $invokeParams['Name'] = $parsed.Title }
    if ($parsed.Referer) { $invokeParams['Referer'] = $parsed.Referer }
    if ($parsed.UserAgent) { $invokeParams['UserAgent'] = $parsed.UserAgent }

    & $helperPath @invokeParams
    $exitCode = [int]$LASTEXITCODE
    if ($exitCode -ne 0) {
        $maskedForLog = Protect-LogUrl -RawUrl $parsed.Url
        throw "media-helper.ps1 返回非零退出码：$exitCode | Url=$maskedForLog | Referer=$($parsed.Referer) | Title=$($parsed.Title)"
    }
    exit 0
}
catch {
    $errMsg = $_.Exception.Message
    Write-ProtocolErrorLog -Message $errMsg
    Write-Host "`n[错误] $errMsg" -ForegroundColor Red
    Write-Host "[日志] %LOCALAPPDATA%\TeacherToolkitMedia\logs\protocol-error.log" -ForegroundColor Yellow
    if (-not $DryRun) {
        $null = Read-Host "`n按回车键关闭窗口"
    }
    exit 1
}
finally {
    if ($null -ne $slotHandle -and $null -ne $slotHandle.Stream) {
        $slotHandle.Stream.Dispose()
    }
    if ($null -ne $dedupStream) {
        $dedupStream.Dispose()
    }
}
