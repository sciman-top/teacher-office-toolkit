<#
.SYNOPSIS
    教师日常媒体素材采集与课堂兼容处理薄封装脚本（仅限非 DRM 公开/授权资料）。
.DESCRIPTION
    协调调用本机 yt-dlp、N_m3u8DL-RE 与 ffmpeg，支持环境检测、单条/批量音视频下载、片段裁剪与 PPT 兼容转码。
    输出目录优先级：命令行 -OutputDir > 环境变量 TEACHER_TOOLKIT_OUTPUT > 仓库根 config.local.json > Desktop\TeacherToolkitMedia。
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [ValidateSet('check', 'download', 'clip', 'ppt-mp4')]
    [string]$Action,

    [string[]]$Url,
    [string]$BatchFile,
    [switch]$FromClipboard,
    [string]$Referer,
    [string]$UserAgent,
    [string]$Cookies,
    [string]$CookiesFromBrowser,
    [int]$ThreadCount = 8,
    [string]$Name,
    [int]$StartIndex = 1,
    [ValidateSet('Clean', 'Raw')]
    [string]$NameMode = 'Clean',
    [string]$OutputDir,
    [switch]$Mp4,
    [switch]$Force,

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

function Resolve-OutputDir {
    param(
        [string]$ExplicitDir
    )
    if (-not [string]::IsNullOrWhiteSpace($ExplicitDir)) {
        return $ExplicitDir
    }
    if (-not [string]::IsNullOrWhiteSpace($env:TEACHER_TOOLKIT_OUTPUT)) {
        return $env:TEACHER_TOOLKIT_OUTPUT.Trim()
    }
    $repoRoot = Split-Path -Parent $PSScriptRoot
    $localConfigPath = Join-Path $repoRoot 'config.local.json'
    if (Test-Path -LiteralPath $localConfigPath) {
        try {
            $cfg = Get-Content -LiteralPath $localConfigPath -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($cfg.PSObject.Properties['OutputDir'] -and -not [string]::IsNullOrWhiteSpace($cfg.OutputDir)) {
                return $cfg.OutputDir.Trim()
            }
        }
        catch {
            Write-Warning "读取本地配置失败，将回退默认输出目录：$localConfigPath"
        }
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

function Protect-LogUrl {
    param([string]$RawUrl)
    if ([string]::IsNullOrWhiteSpace($RawUrl)) { return '' }
    return ($RawUrl -replace '(?i)([?&](?:auth_key|token|sig|signature|key|expires|cookie|session)=)[^&]+', '$1***')
}

function Format-SeriesEpisodeName {
    param(
        [Parameter(Mandatory = $true)][string]$BaseName,
        [Parameter(Mandatory = $true)][int]$Index
    )
    $trimmed = $BaseName.Trim()
    if ($trimmed.StartsWith('《') -and $trimmed.EndsWith('》')) {
        return ('{0} 第{1:D2}集' -f $trimmed, $Index)
    }
    return ('《{0}》第{1:D2}集' -f $trimmed, $Index)
}

function Add-LineUrlItems {
    param(
        [Parameter(Mandatory = $true)][AllowEmptyCollection()][System.Collections.Generic.List[PSCustomObject]]$Target,
        [string[]]$Lines,
        [string]$DefaultName,
        [string]$DefaultReferer,
        [int]$StartNum = 1
    )
    $valid = @($Lines | ForEach-Object { $_.Trim() } | Where-Object { $_ -and -not $_.StartsWith('#') })
    $multi = ($valid.Count -gt 1) -or ($Target.Count -gt 0) -or ($StartNum -gt 1)
    for ($i = 0; $i -lt $valid.Count; $i++) {
        $itemName = if ($DefaultName) {
            if ($multi) { Format-SeriesEpisodeName -BaseName $DefaultName -Index ($StartNum + $i) } else { $DefaultName }
        } else { '' }
        $Target.Add([PSCustomObject]@{
            Url     = $valid[$i]
            Name    = $itemName
            Referer = $DefaultReferer
        })
    }
}

function Resolve-DownloadItems {
    param(
        [string[]]$Urls,
        [string]$BatchPath,
        [switch]$UseClipboard,
        [string]$DefaultName,
        [string]$DefaultReferer,
        [int]$StartNum = 1
    )
    $items = [System.Collections.Generic.List[PSCustomObject]]::new()

    if (-not [string]::IsNullOrWhiteSpace($BatchPath)) {
        if (-not (Test-Path -LiteralPath $BatchPath)) {
            throw "指定的 -BatchFile 不存在：$BatchPath"
        }
        $ext = [IO.Path]::GetExtension($BatchPath).ToLowerInvariant()
        if ($ext -eq '.json') {
            $raw = Get-Content -LiteralPath $BatchPath -Raw -Encoding UTF8 | ConvertFrom-Json
            foreach ($entry in @($raw)) {
                if ([string]::IsNullOrWhiteSpace($entry.Url)) { continue }
                $items.Add([PSCustomObject]@{
                    Url     = $entry.Url.Trim()
                    Name    = if ($entry.PSObject.Properties['Name']) { [string]$entry.Name } else { '' }
                    Referer = if ($entry.PSObject.Properties['Referer'] -and $entry.Referer) { [string]$entry.Referer } else { $DefaultReferer }
                })
            }
        }
        elseif ($ext -eq '.csv') {
            $rows = Import-Csv -LiteralPath $BatchPath -Encoding UTF8
            foreach ($row in $rows) {
                if ([string]::IsNullOrWhiteSpace($row.Url)) { continue }
                $items.Add([PSCustomObject]@{
                    Url     = $row.Url.Trim()
                    Name    = if ($row.PSObject.Properties['Name']) { [string]$row.Name } else { '' }
                    Referer = if ($row.PSObject.Properties['Referer'] -and $row.Referer) { [string]$row.Referer } else { $DefaultReferer }
                })
            }
        }
        else {
            $lines = Get-Content -LiteralPath $BatchPath -Encoding UTF8
            Add-LineUrlItems -Target $items -Lines $lines -DefaultName $DefaultName -DefaultReferer $DefaultReferer -StartNum $StartNum
        }
    }

    if ($UseClipboard) {
        $clipText = Get-Clipboard -Raw -ErrorAction SilentlyContinue
        if (-not [string]::IsNullOrWhiteSpace($clipText)) {
            $trimmedClip = $clipText.Trim()
            if ($trimmedClip.StartsWith('[') -or $trimmedClip.StartsWith('{')) {
                try {
                    $clipJson = $trimmedClip | ConvertFrom-Json
                    foreach ($entry in @($clipJson)) {
                        if ([string]::IsNullOrWhiteSpace($entry.Url)) { continue }
                        $items.Add([PSCustomObject]@{
                            Url     = $entry.Url.Trim()
                            Name    = if ($entry.PSObject.Properties['Name']) { [string]$entry.Name } else { '' }
                            Referer = if ($entry.PSObject.Properties['Referer'] -and $entry.Referer) { [string]$entry.Referer } else { $DefaultReferer }
                        })
                    }
                }
                catch {
                    Add-LineUrlItems -Target $items -Lines ($clipText -split "`r?`n") -DefaultName $DefaultName -DefaultReferer $DefaultReferer -StartNum ($StartNum + $items.Count)
                }
            }
            else {
                Add-LineUrlItems -Target $items -Lines ($clipText -split "`r?`n") -DefaultName $DefaultName -DefaultReferer $DefaultReferer -StartNum ($StartNum + $items.Count)
            }
        }
    }

    if ($Urls -and $Urls.Count -gt 0) {
        Add-LineUrlItems -Target $items -Lines $Urls -DefaultName $DefaultName -DefaultReferer $DefaultReferer -StartNum ($StartNum + $items.Count)
    }

    return $items
}

function Invoke-SingleDownload {
    param(
        [Parameter(Mandatory = $true)][string]$TargetUrl,
        [string]$ItemName,
        [ValidateSet('Clean', 'Raw')][string]$Mode = 'Clean',
        [string]$ItemReferer,
        [string]$ItemUserAgent,
        [string]$CookiePath,
        [string]$BrowserCookies,
        [int]$Workers = 8,
        [Parameter(Mandatory = $true)][string]$DestDir,
        [switch]$ForceMp4,
        [switch]$Overwrite
    )

    if ($TargetUrl -notmatch '^https?://') {
        throw "拒绝非 HTTP/HTTPS 地址：$(Protect-LogUrl -RawUrl $TargetUrl)"
    }

    $safeName = Get-SafeFileName -RawName $ItemName -Mode $Mode
    if ($ForceMp4 -and $safeName -and -not $Overwrite) {
        $expectedMp4 = Join-Path $DestDir "$safeName.mp4"
        if ((Test-Path -LiteralPath $expectedMp4) -and ((Get-Item -LiteralPath $expectedMp4).Length -gt 0)) {
            Write-Host "[跳过] 目标文件已存在：$expectedMp4" -ForegroundColor Yellow
            return 0
        }
    }

    $isStreamManifest = $TargetUrl -match '\.(m3u8|mpd)(\?|$)'
    if ($isStreamManifest) {
        $null = Assert-Tool -ToolName 'N_m3u8DL-RE' -WingetId 'nilaoda.N_m3u8DL-RE'
        $tmpDir = Join-Path $env:LOCALAPPDATA 'TeacherToolkitMedia\tmp'
        if (-not (Test-Path -LiteralPath $tmpDir)) {
            $null = New-Item -ItemType Directory -Path $tmpDir -Force
        }
        $dlArgs = @($TargetUrl, '--save-dir', $DestDir, '--tmp-dir', $tmpDir, '--auto-select', '--thread-count', "$Workers", '--download-retry-count', '5')
        if ($safeName) { $dlArgs += @('--save-name', $safeName) }
        if ($ItemReferer) { $dlArgs += @('-H', "Referer: $ItemReferer") }
        if ($ItemUserAgent) { $dlArgs += @('-H', "User-Agent: $ItemUserAgent") }
        if ($ForceMp4) { $dlArgs += @('-M', 'format=mp4') }
        Write-Host "[N_m3u8DL-RE] 开始下载流媒体到: $DestDir ($safeName)" -ForegroundColor Cyan
        & N_m3u8DL-RE @dlArgs | Out-Host
        return [int]$LASTEXITCODE
    }
    else {
        $null = Assert-Tool -ToolName 'yt-dlp' -WingetId 'yt-dlp.yt-dlp'
        $template = if ($safeName) { "$safeName.%(ext)s" } else { '%(title)s.%(ext)s' }
        $outPattern = Join-Path $DestDir $template
        $dlArgs = @('-o', $outPattern)
        if ($ItemReferer) { $dlArgs += @('--referer', $ItemReferer) }
        if ($ItemUserAgent) { $dlArgs += @('--user-agent', $ItemUserAgent) }
        if ($CookiePath) { $dlArgs += @('--cookies', $CookiePath) }
        if ($BrowserCookies) { $dlArgs += @('--cookies-from-browser', $BrowserCookies) }
        if ($ForceMp4) { $dlArgs += @('--merge-output-format', 'mp4', '--remux-video', 'mp4') }
        $dlArgs += $TargetUrl
        Write-Host "[yt-dlp] 开始下载到: $DestDir ($safeName)" -ForegroundColor Cyan
        & yt-dlp @dlArgs | Out-Host
        return [int]$LASTEXITCODE
    }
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
        $items = Resolve-DownloadItems -Urls $Url -BatchPath $BatchFile -UseClipboard:$FromClipboard -DefaultName $Name -DefaultReferer $Referer -StartNum $StartIndex
        if ($items.Count -eq 0) {
            throw 'download 操作需要提供 -Url、-BatchFile 或 -FromClipboard（剪贴板中无有效 URL）。'
        }
        $resolvedOutputDir = Resolve-OutputDir -ExplicitDir $OutputDir
        $null = Assert-Tool -ToolName 'ffmpeg' -WingetId 'Gyan.FFmpeg'
        if (-not (Test-Path -LiteralPath $resolvedOutputDir)) {
            $null = New-Item -ItemType Directory -Path $resolvedOutputDir -Force
        }
        Write-Host "[输出目录] $resolvedOutputDir" -ForegroundColor DarkCyan

        $failed = 0
        foreach ($item in $items) {
            $code = Invoke-SingleDownload `
                -TargetUrl $item.Url `
                -ItemName $item.Name `
                -Mode $NameMode `
                -ItemReferer $item.Referer `
                -ItemUserAgent $UserAgent `
                -CookiePath $Cookies `
                -BrowserCookies $CookiesFromBrowser `
                -Workers $ThreadCount `
                -DestDir $resolvedOutputDir `
                -ForceMp4:$Mp4 `
                -Overwrite:$Force
            if ($code -ne 0) {
                $failed++
                Write-Warning "下载失败（退出码 $code）：$($item.Name) -> $(Protect-LogUrl -RawUrl $item.Url)"
            }
        }

        if ($failed -gt 0) {
            Write-Error "共 $($items.Count) 项，失败 $failed 项。"
            exit 1
        }
        exit 0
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
