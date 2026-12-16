<#
.SYNOPSIS
    教师日常媒体素材采集与课堂兼容处理薄封装脚本（仅限非 DRM 公开/授权资料）。
.DESCRIPTION
    协调调用本机 yt-dlp、N_m3u8DL-RE 与 ffmpeg，支持环境检测、单条/批量音视频下载（含猫抓 tkv1 结构化剪贴板）、片段裁剪与 PPT 兼容转码。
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

. (Join-Path $PSScriptRoot 'common.ps1')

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
        [string]$DefaultUserAgent,
        [int]$StartNum = 1
    )
    $valid = @($Lines | ForEach-Object { $_.Trim() } | Where-Object { $_ -and -not $_.StartsWith('#') })
    $plainCount = @($valid | Where-Object { $_ -notmatch '^(?:tkv1:|m3u8dl:|m3u8dlre:|open\?)' }).Count
    $multiPlain = ($plainCount -gt 1) -or ($StartNum -gt 1)
    $plainIdx = 0

    foreach ($line in $valid) {
        if ($line -match '^(?:tkv1:|m3u8dl:|m3u8dlre:|open\?)') {
            try {
                $parsed = ConvertFrom-StructuredPayload -InputLine $line
                $Target.Add([PSCustomObject]@{
                    Url          = $parsed.Url
                    Name         = $parsed.Title
                    Referer      = if ($parsed.Referer) { $parsed.Referer } else { $DefaultReferer }
                    UserAgent    = if ($parsed.UserAgent) { $parsed.UserAgent } else { $DefaultUserAgent }
                    IsStructured = $true
                })
            }
            catch {
                Write-Warning "已跳过无效结构化条目：$($_.Exception.Message)"
            }
        }
        elseif ($line -match '^https?://') {
            $itemName = if ($DefaultName) {
                if ($multiPlain) { Format-SeriesEpisodeName -BaseName $DefaultName -Index ($StartNum + $plainIdx) } else { $DefaultName }
            } else { '' }
            $plainIdx++
            $Target.Add([PSCustomObject]@{
                Url          = $line
                Name         = $itemName
                Referer      = $DefaultReferer
                UserAgent    = $DefaultUserAgent
                IsStructured = $false
            })
        }
        else {
            Write-Warning "已忽略非 HTTP/HTTPS 行：$line"
        }
    }
}

function Resolve-DownloadItems {
    param(
        [string[]]$Urls,
        [string]$BatchPath,
        [switch]$UseClipboard,
        [string]$DefaultName,
        [string]$DefaultReferer,
        [string]$DefaultUserAgent,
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
                    Url          = $entry.Url.Trim()
                    Name         = if ($entry.PSObject.Properties['Name']) { [string]$entry.Name } else { '' }
                    Referer      = if ($entry.PSObject.Properties['Referer'] -and $entry.Referer) { [string]$entry.Referer } else { $DefaultReferer }
                    UserAgent    = if ($entry.PSObject.Properties['UserAgent'] -and $entry.UserAgent) { [string]$entry.UserAgent } else { $DefaultUserAgent }
                    IsStructured = $true
                })
            }
        }
        elseif ($ext -eq '.csv') {
            $rows = Import-Csv -LiteralPath $BatchPath -Encoding UTF8
            foreach ($row in $rows) {
                if ([string]::IsNullOrWhiteSpace($row.Url)) { continue }
                $items.Add([PSCustomObject]@{
                    Url          = $row.Url.Trim()
                    Name         = if ($row.PSObject.Properties['Name']) { [string]$row.Name } else { '' }
                    Referer      = if ($row.PSObject.Properties['Referer'] -and $row.Referer) { [string]$row.Referer } else { $DefaultReferer }
                    UserAgent    = if ($row.PSObject.Properties['UserAgent'] -and $row.UserAgent) { [string]$row.UserAgent } else { $DefaultUserAgent }
                    IsStructured = $true
                })
            }
        }
        else {
            $lines = Get-Content -LiteralPath $BatchPath -Encoding UTF8
            Add-LineUrlItems -Target $items -Lines $lines -DefaultName $DefaultName -DefaultReferer $DefaultReferer -DefaultUserAgent $DefaultUserAgent -StartNum $StartNum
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
                            Url          = $entry.Url.Trim()
                            Name         = if ($entry.PSObject.Properties['Name']) { [string]$entry.Name } else { '' }
                            Referer      = if ($entry.PSObject.Properties['Referer'] -and $entry.Referer) { [string]$entry.Referer } else { $DefaultReferer }
                            UserAgent    = if ($entry.PSObject.Properties['UserAgent'] -and $entry.UserAgent) { [string]$entry.UserAgent } else { $DefaultUserAgent }
                            IsStructured = $true
                        })
                    }
                }
                catch {
                    Add-LineUrlItems -Target $items -Lines ($clipText -split "`r?`n") -DefaultName $DefaultName -DefaultReferer $DefaultReferer -DefaultUserAgent $DefaultUserAgent -StartNum ($StartNum + $items.Count)
                }
            }
            else {
                Add-LineUrlItems -Target $items -Lines ($clipText -split "`r?`n") -DefaultName $DefaultName -DefaultReferer $DefaultReferer -DefaultUserAgent $DefaultUserAgent -StartNum ($StartNum + $items.Count)
            }
        }
    }

    if ($Urls -and $Urls.Count -gt 0) {
        Add-LineUrlItems -Target $items -Lines $Urls -DefaultName $DefaultName -DefaultReferer $DefaultReferer -DefaultUserAgent $DefaultUserAgent -StartNum ($StartNum + $items.Count)
    }

    # 按 URL 指纹去重
    $seen = [System.Collections.Generic.HashSet[string]]::new()
    $deduped = [System.Collections.Generic.List[PSCustomObject]]::new()
    foreach ($it in $items) {
        $fp = Get-UrlFingerprint -RawUrl $it.Url
        if ($seen.Add($fp)) {
            $deduped.Add($it)
        }
        else {
            Write-Host "[批内去重] 已跳过重复媒体：$(Protect-LogUrl -RawUrl $it.Url)" -ForegroundColor Yellow
        }
    }

    return $deduped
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

    if (-not (Test-Path -LiteralPath $DestDir)) {
        $null = New-Item -ItemType Directory -Path $DestDir -Force
    }

    $fp = Get-UrlFingerprint -RawUrl $TargetUrl
    $queueDir = Join-Path $env:LOCALAPPDATA 'TeacherToolkitMedia\queue'
    if (-not (Test-Path -LiteralPath $queueDir)) {
        $null = New-Item -ItemType Directory -Path $queueDir -Force
    }
    $doneIndexFile = Join-Path $queueDir 'done_fingerprints.tsv'

    $safeName = Get-SafeFileName -RawName $ItemName -Mode $Mode
    if ($ForceMp4 -and $safeName -and -not $Overwrite) {
        $expectedMp4 = Join-Path $DestDir "$safeName.mp4"
        if ((Test-Path -LiteralPath $expectedMp4) -and ((Get-Item -LiteralPath $expectedMp4).Length -gt 0)) {
            $isSameUrlDone = $false
            if (Test-Path -LiteralPath $doneIndexFile) {
                $isSameUrlDone = [bool](Select-String -LiteralPath $doneIndexFile -SimpleMatch "$fp`t" -Quiet)
            }
            if ($isSameUrlDone -or -not $ItemName) {
                Write-Host "[跳过] 目标文件已存在：$expectedMp4" -ForegroundColor Yellow
                return 0
            }
            # 若存在同名文件但非同一 URL 指纹（且来自外部结构化采集），检查是否同一天同片重复，如用户显式命名则跳过
            $safeName = "$safeName [$($fp.Substring(0,6))]"
            $expectedWithFp = Join-Path $DestDir "$safeName.mp4"
            if ((Test-Path -LiteralPath $expectedWithFp) -and ((Get-Item -LiteralPath $expectedWithFp).Length -gt 0)) {
                Write-Host "[跳过] 目标文件已存在：$expectedWithFp" -ForegroundColor Yellow
                return 0
            }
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
        $code = [int]$LASTEXITCODE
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
        $code = [int]$LASTEXITCODE
    }

    if ($code -eq 0) {
        Add-Content -LiteralPath $doneIndexFile -Value "$fp`t$safeName" -Encoding UTF8
    }
    return $code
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
        $items = Resolve-DownloadItems -Urls $Url -BatchPath $BatchFile -UseClipboard:$FromClipboard -DefaultName $Name -DefaultReferer $Referer -DefaultUserAgent $UserAgent -StartNum $StartIndex
        if ($items.Count -eq 0) {
            throw 'download 操作需要提供 -Url、-BatchFile 或 -FromClipboard（剪贴板中无有效 URL）。'
        }
        $baseOutputDir = Resolve-BaseOutputDir -ExplicitDir $OutputDir
        $null = Assert-Tool -ToolName 'ffmpeg' -WingetId 'Gyan.FFmpeg'
        Write-Host "[基准输出目录] $baseOutputDir（共 $($items.Count) 项任务）" -ForegroundColor DarkCyan

        $failed = 0
        foreach ($item in $items) {
            $itemDest = $baseOutputDir
            if ($item.IsStructured -and $item.Name) {
                $seriesDir = Get-SeriesOutputDir -BaseDir $baseOutputDir -Title $item.Name
                if ((Split-Path -Leaf $baseOutputDir) -ne (Split-Path -Leaf $seriesDir)) {
                    $itemDest = $seriesDir
                }
            }
            $code = Invoke-SingleDownload `
                -TargetUrl $item.Url `
                -ItemName $item.Name `
                -Mode $NameMode `
                -ItemReferer $item.Referer `
                -ItemUserAgent $item.UserAgent `
                -CookiePath $Cookies `
                -BrowserCookies $CookiesFromBrowser `
                -Workers $ThreadCount `
                -DestDir $itemDest `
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
