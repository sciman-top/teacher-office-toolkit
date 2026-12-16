<#
.SYNOPSIS
    teacher-office-toolkit 媒体脚本公共辅助函数库（解码、安全校验、脱敏、命名与归档）。
#>

function Get-RepoLocalConfig {
    param([string]$RepoRoot = (Split-Path -Parent $PSScriptRoot))
    $cfgPath = Join-Path $RepoRoot 'config.local.json'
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

function Resolve-BaseOutputDir {
    param(
        [string]$ExplicitDir,
        [string]$RepoRoot = (Split-Path -Parent $PSScriptRoot)
    )
    if (-not [string]::IsNullOrWhiteSpace($ExplicitDir)) {
        return $ExplicitDir
    }
    if (-not [string]::IsNullOrWhiteSpace($env:TEACHER_TOOLKIT_OUTPUT)) {
        return $env:TEACHER_TOOLKIT_OUTPUT.Trim()
    }
    $cfg = Get-RepoLocalConfig -RepoRoot $RepoRoot
    if ($cfg -and $cfg.PSObject.Properties['OutputDir'] -and -not [string]::IsNullOrWhiteSpace($cfg.OutputDir)) {
        return $cfg.OutputDir.Trim()
    }
    $desktop = [Environment]::GetFolderPath('Desktop')
    if ([string]::IsNullOrWhiteSpace($desktop)) {
        $desktop = Join-Path $HOME 'Desktop'
    }
    return (Join-Path $desktop 'TeacherToolkitMedia')
}

function Get-SafeFileName {
    param(
        [string]$RawName,
        [ValidateSet('Clean', 'Raw')][string]$Mode = 'Clean',
        [string]$Fallback = ''
    )
    if ([string]::IsNullOrWhiteSpace($RawName)) {
        return $Fallback
    }
    $working = $RawName
    if ($Mode -eq 'Clean') {
        $working = $working -replace '\s*-\s*[^-]*(?:在线观看|免费观看|高清完整版|成人短剧).*$', ''
        if ($working -match '^《([^》]+)》\s*第(\d+)集') {
            $epNum = [int]$Matches[2]
            $working = ('《{0}》第{1:D2}集' -f $Matches[1], $epNum)
        }
    }
    $invalidChars = [IO.Path]::GetInvalidFileNameChars()
    $sb = [System.Text.StringBuilder]::new()
    foreach ($ch in $working.ToCharArray()) {
        if ($invalidChars -contains $ch) {
            $null = $sb.Append('_')
        }
        else {
            $null = $sb.Append($ch)
        }
    }
    $cleaned = ($sb.ToString() -replace '\.\.+', '_' -replace '\s{2,}', ' ').Trim().TrimEnd('.')
    if ($cleaned.Length -gt 120) {
        $cleaned = $cleaned.Substring(0, 120).Trim().TrimEnd('.')
    }
    if ([string]::IsNullOrWhiteSpace($cleaned)) {
        return $Fallback
    }
    return $cleaned
}

function Get-SeriesOutputDir {
    param(
        [Parameter(Mandatory = $true)][string]$BaseDir,
        [string]$Title
    )
    if ($Title -match '^《([^》]+)》') {
        $seriesFolder = ($Matches[1] -replace '[<>:"/\\|?*\x00-\x1F]', '_').Trim()
        if (-not [string]::IsNullOrWhiteSpace($seriesFolder)) {
            return (Join-Path $BaseDir $seriesFolder)
        }
    }
    return $BaseDir
}

function Protect-LogUrl {
    param([string]$RawUrl)
    if ([string]::IsNullOrWhiteSpace($RawUrl)) { return '' }
    return ($RawUrl -replace '(?i)([?&](?:auth_key|token|sig|signature|key|expires|cookie|session)=)[^&]+', '$1***')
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
        throw '协议/结构化参数 Base64 解码失败。'
    }
}

function ConvertFrom-StructuredPayload {
    param([Parameter(Mandatory = $true)][string]$InputLine)

    $trimmed = $InputLine.Trim()
    $scheme = 'tkv1'
    $payload = $trimmed

    if ($trimmed -match '^(m3u8dl|m3u8dlre|tkv1):(?://)?(.*)$') {
        $scheme = $Matches[1].ToLowerInvariant()
        $payload = $Matches[2].Trim()
    }

    # 兼容猫抓 G.m3u8dl == 1 时整串 Base64 编码
    if ($payload -notmatch '^(?:open\?|u=)' -and $payload -match '^[A-Za-z0-9+/_=-]+$') {
        $decodedPayload = Decode-Base64Param -Encoded $payload
        if ($decodedPayload -match '^(?:open\?|u=)') {
            $payload = $decodedPayload
        }
    }

    if ($payload -match '^open\?(.*)$') {
        $query = $Matches[1]
    }
    elseif ($payload -match '^u=.*$') {
        $query = $payload
    }
    else {
        throw '非法结构化载荷：仅接受 tkv1:u=... 或 open?u=... 格式。'
    }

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

    return [PSCustomObject]@{
        Scheme    = $scheme
        Url       = $targetUrl
        Title     = $title
        Referer   = $referer
        UserAgent = $userAgent
    }
}
