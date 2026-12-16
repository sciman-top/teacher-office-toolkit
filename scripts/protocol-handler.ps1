<#
.SYNOPSIS
    猫抓（Cat-Catch）m3u8dlre: 自定义协议安全分发入口。
.DESCRIPTION
    解析猫抓传入的 Base64 结构化参数（u=URL, t=标题, r=Referer, ua=User-Agent），
    执行严格协议与防注入校验后，直接调用 media-helper.ps1 下载并无损封装为 MP4。
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$Uri,

    [switch]$DryRun
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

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
        # 忽略日志写入异常，避免掩盖主错误
    }
}

try {
    $trimmedUri = $Uri.Trim()
    if ($trimmedUri -notmatch '^m3u8dlre:(?://)?open\?(.*)$') {
        throw '非法协议格式：仅接受 m3u8dlre:open?u=... 结构化调用。'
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

    if ($DryRun) {
        $maskedUrl = $targetUrl -replace '(?i)([?&](?:auth_key|token|sig|signature|key|expires|cookie|session)=)[^&]+', '$1***'
        [PSCustomObject]@{
            Url       = $maskedUrl
            Title     = $title
            Referer   = $referer
            HasUA     = [bool]$userAgent
            Helper    = $helperPath
        } | Format-List
        exit 0
    }

    $invokeParams = @{
        Action = 'download'
        Url    = $targetUrl
        Mp4    = $true
    }
    if ($title) { $invokeParams['Name'] = $title }
    if ($referer) { $invokeParams['Referer'] = $referer }
    if ($userAgent) { $invokeParams['UserAgent'] = $userAgent }

    & $helperPath @invokeParams
    $exitCode = [int]$LASTEXITCODE
    if ($exitCode -ne 0) {
        throw "media-helper.ps1 返回非零退出码：$exitCode"
    }
    exit 0
}
catch {
    $errMsg = $_.Exception.Message
    Write-ProtocolErrorLog -Message $errMsg
    Write-Error $errMsg
    if (-not $DryRun) {
        Write-Host "`n按任意键关闭窗口..." -ForegroundColor Yellow
        $null = $Host.UI.RawUI.ReadKey('NoEcho,IncludeKeyDown')
    }
    exit 1
}
