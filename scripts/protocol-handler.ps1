<#
.SYNOPSIS
    猫抓（Cat-Catch）m3u8dl: / m3u8dlre: 自定义协议统一安全分发与轻量队列入口。
.DESCRIPTION
    1. 同时兼容 m3u8dl: 与 m3u8dlre: 协议（及 Base64 结构化参数 / 整串 Base64）；
    2. 执行严格协议与防注入校验，脱敏保护敏感令牌；
    3. 基于 OS 文件独占锁实现轻量级多任务并发队列（默认最多 2 个同时下载，每任务 8 线程）与任务去重，无需常驻服务；
    4. 复用 media-helper.ps1 执行下载、无损封装 MP4、重命名与临时文件清理。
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

# Chrome 唤起外部协议时默认 CWD 为 C:\Windows\System32，立即切到可写临时目录
if ($env:TEMP -and (Test-Path -LiteralPath $env:TEMP)) {
    Set-Location -LiteralPath $env:TEMP
}

function Decode-Base64Param {
    param([string]$Encoded)
    if ([string]::IsNullOrWhiteSpace($Encoded)) {
        return ''
    }
    $raw = [Uri]::UnescapeDataString($Encoded.Trim())
    $normalized = $raw.Replace('-', '+').Replace('_', '/')
    $mod = $normalized.Length % 4
    if ($mod -gt 0) {
        $normalized = $normalized.PadRight($normalized.Length + (4 - $mod), '=')
    }
    try {
        $bytes = [Convert]::FromBase64String($normalized)
        $text = [System.Text.Encoding]::UTF8.GetString($bytes)
        return ($text -replace '[\x00-\x1F\x7F]', '').Trim()
    }
    catch {
        throw "协议参数 Base64 解码失败。"
    }
}

function Get-RepoLocalConfig {
    $repoRoot = Split-Path -Parent $PSScriptRoot
    $cfgPath = Join-Path $repoRoot 'config.local.json'
    if (Test-Path -LiteralPath $cfgPath) {
        try {
            return (Get-Content -LiteralPath $cfgPath -Raw -Encoding UTF8 | ConvertFrom-Json)
        }
        catch {
            return $null
        }
    }
    return $null
}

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
    catch {
        # 忽略日志写入异常
    }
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
                return [PSCustomObject]@{
                    SlotIndex = $s
                    Stream    = $stream
                }
            }
        }
        if (-not $waited) {
            Write-Host "[队列等待] 当前已有 $Limit 个下载任务运行中，等待空闲槽位..." -ForegroundColor Yellow
            $waited = $true
        }
        Start-Sleep -Seconds 2
    }
}

function Get-UrlFingerprint {
    param([Parameter(Mandatory = $true)][string]$RawUrl)
    $base = ($RawUrl -split '\?')[0]
    $bytes = [System.Text.Encoding]::UTF8.GetBytes($base)
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try {
        $hash = $sha.ComputeHash($bytes)
        return ([BitConverter]::ToString($hash) -replace '-', '').Substring(0, 16).ToLowerInvariant()
    }
    finally {
        $sha.Dispose()
    }
}

$dedupStream = $null
$slotHandle = $null

try {
    $trimmedUri = $Uri.Trim()
    if ($trimmedUri -notmatch '^(m3u8dl|m3u8dlre):(?://)?(.*)$') {
        throw '非法协议格式：仅接受 m3u8dl: 或 m3u8dlre: 协议调用。'
    }

    $scheme = $Matches[1].ToLowerInvariant()
    $payload = $Matches[2].Trim()

    # 兼容猫抓 G.m3u8dl == 1 时对整个参数做 Base64 编码的情况
    if ($payload -notmatch '^open\?' -and $payload -match '^[A-Za-z0-9+/_=-]+$') {
        $decodedPayload = Decode-Base64Param -Encoded $payload
        if ($decodedPayload -match '^open\?') {
            $payload = $decodedPayload
        }
    }

    if ($payload -notmatch '^open\?(.*)$') {
        throw '非法协议载荷：仅接受 open?u=... 结构化参数，不接受任意命令行参数。'
    }

    $query = $Matches[1]
    $paramsMap = @{}
    foreach ($pair in ($query -split '&')) {
        if ([string]::IsNullOrWhiteSpace($pair)) { continue }
        $idx = $pair.IndexOf('=')
        if ($idx -lt 1) { continue }
        $k = $pair.Substring(0, $idx).Trim()
        $v = $pair.Substring($idx + 1)
        $paramsMap[$k] = $v
    }

    if (-not $paramsMap.ContainsKey('u') -or [string]::IsNullOrWhiteSpace($paramsMap['u'])) {
        throw '缺少必填媒体地址参数 u。'
    }

    $targetUrl = Decode-Base64Param -Encoded $paramsMap['u']
    if ($targetUrl -notmatch '^https?://') {
        throw '安全校验拒绝：目标地址必须以 http:// 或 https:// 开头。'
    }

    $title = if ($paramsMap.ContainsKey('t')) { Decode-Base64Param -Encoded $paramsMap['t'] } else { '' }
    $referer = if ($paramsMap.ContainsKey('r')) { Decode-Base64Param -Encoded $paramsMap['r'] } else { '' }
    if ($referer -and ($referer -notmatch '^https?://')) {
        Write-Warning '已忽略非 HTTP/HTTPS 的 Referer 参数。'
        $referer = ''
    }
    $userAgent = if ($paramsMap.ContainsKey('ua')) { Decode-Base64Param -Encoded $paramsMap['ua'] } else { '' }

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
    $baseOutputDir = if ($cfg -and $cfg.PSObject.Properties['OutputDir'] -and -not [string]::IsNullOrWhiteSpace($cfg.OutputDir)) {
        $cfg.OutputDir.Trim()
    } else {
        $desktop = [Environment]::GetFolderPath('Desktop')
        if ([string]::IsNullOrWhiteSpace($desktop)) { $desktop = Join-Path $HOME 'Desktop' }
        Join-Path $desktop 'TeacherToolkitMedia'
    }

    $targetOutputDir = $baseOutputDir
    if ($title -match '^《([^》]+)》') {
        $seriesFolder = ($Matches[1] -replace '[<>:"/\\|?*\x00-\x1F]', '_').Trim()
        if (-not [string]::IsNullOrWhiteSpace($seriesFolder)) {
            $targetOutputDir = Join-Path $baseOutputDir $seriesFolder
        }
    }

    $threads = if ($cfg -and $cfg.PSObject.Properties['ThreadCount'] -and [int]$cfg.ThreadCount -gt 0) {
        [int]$cfg.ThreadCount
    } else {
        8
    }

    $fingerprint = Get-UrlFingerprint -RawUrl $targetUrl

    if ($DryRun) {
        $maskedUrl = $targetUrl -replace '(?i)([?&](?:auth_key|token|sig|signature|key|expires|cookie|session)=)[^&]+', '$1***'
        [PSCustomObject]@{
            Scheme        = $scheme
            Url           = $maskedUrl
            Title         = $title
            OutputDir     = $targetOutputDir
            Referer       = $referer
            HasUA         = [bool]$userAgent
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

    # 任务去重锁：同一 URL 指纹若已在下载/排队，则直接跳过
    $dedupPath = Join-Path $queueDir "task_$fingerprint.lock"
    $dedupStream = Acquire-FileLock -Path $dedupPath
    if ($null -eq $dedupStream) {
        Write-Host "[去重跳过] 相同媒体任务已在队列或下载中（指纹 $fingerprint）。" -ForegroundColor Yellow
        exit 0
    }

    # 抢占并发槽位（默认最多 2 个同时下载）
    $slotHandle = Enter-DownloadSlot -QueueDir $queueDir -Limit $slotLimit
    Write-Host "[队列就绪] 协议=$scheme | 槽位=$($slotHandle.SlotIndex + 1)/$slotLimit | 线程=$threads" -ForegroundColor DarkCyan
    $maskedForLog = $targetUrl -replace '(?i)([?&](?:auth_key|token|sig|signature|key|expires|cookie|session)=)[^&]+', '$1***'

    # 若同目录下已存在同名 mp4 且不是当前 URL 指纹，则追加短指纹避免同页多集被误跳过
    $effectiveTitle = $title
    if ($effectiveTitle -and (Test-Path -LiteralPath $targetOutputDir)) {
        $cleanPreview = ($effectiveTitle -replace '\s*-\s*[^-]*(?:在线观看|免费观看|高清完整版|成人短剧).*$', '' -replace '[<>:"/\\|?*\x00-\x1F]', '_').Trim()
        if ($cleanPreview.Length -gt 120) { $cleanPreview = $cleanPreview.Substring(0, 120).Trim() }
        $candidateMp4 = Join-Path $targetOutputDir "$cleanPreview.mp4"
        $doneIndexFile = Join-Path $queueDir 'done_fingerprints.tsv'
        $isSameUrlDone = $false
        if (Test-Path -LiteralPath $doneIndexFile) {
            $isSameUrlDone = [bool](Select-String -LiteralPath $doneIndexFile -SimpleMatch "$fingerprint`t" -Quiet)
        }
        if ((Test-Path -LiteralPath $candidateMp4) -and -not $isSameUrlDone) {
            $effectiveTitle = "$cleanPreview [$($fingerprint.Substring(0,6))]"
        }
    }

    $invokeParams = @{
        Action      = 'download'
        Url         = $targetUrl
        OutputDir   = $targetOutputDir
        ThreadCount = $threads
        Mp4         = $true
    }
    if ($effectiveTitle) { $invokeParams['Name'] = $effectiveTitle }
    if ($referer) { $invokeParams['Referer'] = $referer }
    if ($userAgent) { $invokeParams['UserAgent'] = $userAgent }

    & $helperPath @invokeParams
    $exitCode = [int]$LASTEXITCODE
    if ($exitCode -ne 0) {
        throw "media-helper.ps1 返回非零退出码：$exitCode | Url=$maskedForLog | Referer=$referer | Title=$title"
    }
    $doneIndexPath = Join-Path $queueDir 'done_fingerprints.tsv'
    Add-Content -LiteralPath $doneIndexPath -Value "$fingerprint`t$effectiveTitle" -Encoding UTF8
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
