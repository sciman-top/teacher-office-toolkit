<#
.SYNOPSIS
    教师日常媒体素材采集与课堂兼容处理薄封装脚本（仅限非 DRM 公开/授权资料）。
.DESCRIPTION
    协调调用本机 yt-dlp、N_m3u8DL-RE 与 ffmpeg，支持环境检测、音视频下载、片段裁剪与 PPT 兼容转码。
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [ValidateSet('check', 'download', 'clip', 'ppt-mp4')]
    [string]$Action,

    [string]$Url,
    [string]$Referer,
    [string]$Cookies,
    [string]$Name,
    [string]$OutputDir = (Join-Path $HOME 'Downloads\Video'),

    [string]$InputFile,
    [string]$OutputFile,
    [string]$StartTime,
    [string]$EndTime,
    [switch]$Reencode
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Sync-SessionPath {
    $machinePath = [Environment]::GetEnvironmentVariable('Path', 'Machine')
    $userPath = [Environment]::GetEnvironmentVariable('Path', 'User')
    $env:Path = "$machinePath;$userPath"
}

function Assert-Tool {
    param(
        [Parameter(Mandatory = $true)][string]$ToolName,
        [Parameter(Mandatory = $true)][string]$WingetId
    )
    $cmd = Get-Command $ToolName -ErrorAction SilentlyContinue
    if (-not $cmd) {
        Sync-SessionPath
        $cmd = Get-Command $ToolName -ErrorAction SilentlyContinue
    }
    if (-not $cmd) {
        throw "未检测到 '$ToolName'。可执行以下指令安装：`n  winget install --id $WingetId --exact --accept-package-agreements --accept-source-agreements"
    }
    return $cmd.Source
}

switch ($Action) {
    'check' {
        Sync-SessionPath
        $tools = @(
            @{ Name = 'yt-dlp'; Winget = 'yt-dlp.yt-dlp' },
            @{ Name = 'N_m3u8DL-RE'; Winget = 'nilaoda.N_m3u8DL-RE' },
            @{ Name = 'ffmpeg'; Winget = 'Gyan.FFmpeg' },
            @{ Name = 'ffprobe'; Winget = 'Gyan.FFmpeg' }
        )
        $results = foreach ($t in $tools) {
            $cmd = Get-Command $t.Name -ErrorAction SilentlyContinue
            [PSCustomObject]@{
                Tool    = $t.Name
                Found   = [bool]$cmd
                Path    = if ($cmd) { $cmd.Source } else { "缺失 (winget install --id $($t.Winget) --exact)" }
            }
        }
        $results | Format-Table -AutoSize
        if ($results.Found -contains $false) {
            exit 1
        }
        exit 0
    }

    'download' {
        if ([string]::IsNullOrWhiteSpace($Url)) {
            throw 'download 操作需要提供 -Url 参数。'
        }
        $null = Assert-Tool -ToolName 'ffmpeg' -WingetId 'Gyan.FFmpeg'
        if (-not (Test-Path -LiteralPath $OutputDir)) {
            $null = New-Item -ItemType Directory -Path $OutputDir -Force
        }

        $isStreamManifest = $Url -match '\.(m3u8|mpd)(\?|$)'
        if ($isStreamManifest) {
            $null = Assert-Tool -ToolName 'N_m3u8DL-RE' -WingetId 'nilaoda.N_m3u8DL-RE'
            $args = @($Url, '--save-dir', $OutputDir)
            if ($Name) { $args += @('--save-name', $Name) }
            if ($Referer) { $args += @('-H', "Referer: $Referer") }
            Write-Host "[N_m3u8DL-RE] 开始下载流媒体到: $OutputDir" -ForegroundColor Cyan
            & N_m3u8DL-RE @args
            exit $LASTEXITCODE
        }
        else {
            $null = Assert-Tool -ToolName 'yt-dlp' -WingetId 'yt-dlp.yt-dlp'
            $template = if ($Name) { "$Name.%(ext)s" } else { '%(title)s.%(ext)s' }
            $outPattern = Join-Path $OutputDir $template
            $args = @('-o', $outPattern)
            if ($Referer) { $args += @('--referer', $Referer) }
            if ($Cookies) { $args += @('--cookies', $Cookies) }
            $args += $Url
            Write-Host "[yt-dlp] 开始下载到: $OutputDir" -ForegroundColor Cyan
            & yt-dlp @args
            exit $LASTEXITCODE
        }
    }

    'clip' {
        if ([string]::IsNullOrWhiteSpace($InputFile) -or -not (Test-Path -LiteralPath $InputFile)) {
            throw "clip 操作需要有效的 -InputFile。"
        }
        if ([string]::IsNullOrWhiteSpace($StartTime) -or [string]::IsNullOrWhiteSpace($EndTime)) {
            throw 'clip 操作需要提供 -StartTime 和 -EndTime（例如 00:01:10）。'
        }
        $null = Assert-Tool -ToolName 'ffmpeg' -WingetId 'Gyan.FFmpeg'
        $resolvedInput = (Resolve-Path -LiteralPath $InputFile).Path
        if ([string]::IsNullOrWhiteSpace($OutputFile)) {
            $dir = Split-Path -Parent $resolvedInput
            $base = [IO.Path]::GetFileNameWithoutExtension($resolvedInput)
            $ext = [IO.Path]::GetExtension($resolvedInput)
            $OutputFile = Join-Path $dir "${base}_clip$ext"
        }

        if ($Reencode) {
            & ffmpeg -y -ss $StartTime -to $EndTime -i $resolvedInput -c:v libx264 -pix_fmt yuv420p -c:a aac -movflags +faststart $OutputFile
        }
        else {
            & ffmpeg -y -ss $StartTime -to $EndTime -i $resolvedInput -c copy $OutputFile
        }
        exit $LASTEXITCODE
    }

    'ppt-mp4' {
        if ([string]::IsNullOrWhiteSpace($InputFile) -or -not (Test-Path -LiteralPath $InputFile)) {
            throw "ppt-mp4 操作需要有效的 -InputFile。"
        }
        $null = Assert-Tool -ToolName 'ffmpeg' -WingetId 'Gyan.FFmpeg'
        $resolvedInput = (Resolve-Path -LiteralPath $InputFile).Path
        if ([string]::IsNullOrWhiteSpace($OutputFile)) {
            $dir = Split-Path -Parent $resolvedInput
            $base = [IO.Path]::GetFileNameWithoutExtension($resolvedInput)
            $OutputFile = Join-Path $dir "${base}_ppt.mp4"
        }

        & ffmpeg -y -i $resolvedInput -c:v libx264 -pix_fmt yuv420p -c:a aac -movflags +faststart $OutputFile
        exit $LASTEXITCODE
    }
}
