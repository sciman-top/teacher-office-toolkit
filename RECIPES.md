# 教师日常办公与素材处理配方（RECIPES）

## 1. 音视频素材采集协调路由（仅限非 DRM 内容）

按以下顺序选择最短路径，避免重复试错：

1. **普通直链 / 常规文件（`.mp4`、`.mp3`、安装包）**
   → 直接使用 **IDM** 多线程下载。
2. **主流视频/音频站点页面（B 站、YouTube 等）**
   → 使用 **`yt-dlp`**（自动调用 `ffmpeg` 混流）：
   ```powershell
   yt-dlp "页面URL"
   # 需要登录态或防盗链时：
   yt-dlp --cookies cookies.txt --referer "页面URL" "页面URL"
   ```
3. **网页内嵌流媒体（`.m3u8` / `.mpd`、分片伪装、非 DRM 加密流）**
   → 使用 Chrome **猫抓（Cat-Catch）** 扩展嗅探真实流地址与请求头（`Referer` / `Cookie` / `User-Agent`）：
   - 简单小流：猫抓内直接下载合并；
   - 大文件、多音轨或合并失败：用猫抓导出参数或复制 URL，交给 **`N_m3u8DL-RE`**：
     ```powershell
     N_m3u8DL-RE "流地址" -H "Referer: 页面URL" --save-name "输出文件名"
     ```
4. **受 DRM（Widevine / PlayReady）保护内容**
   → 停止嗅探与下载器尝试，改用平台官方客户端离线缓存或授权渠道。

---

## 2. 实战避坑与精简配置经验

- **Chrome 扩展最小组合（避免冗余与付费墙）**：
  - 日常仅常驻 **猫抓（Cat-Catch）** 即可，搭配桌面端 **IDM** 与本地 CLI；
  - 无需安装功能重叠且有付费/水印限制的 `CocoCut`、`Video DownloadHelper`、`Live Stream Downloader`；
  - 仅在极少数既无直链也无 `.m3u8` 的非 DRM 网页播放场景，才按需临时启用 `FetchV` 录制模式。
- **IDM 弹出“由于法律原因，IDM 无法下载此受保护的数据”**：
  - 表示资源受 DRM 或受保护加密机制限制；不要继续换下载器强行抓取，直接停止并走官方离线缓存/授权渠道。
- **Windows 版 Chrome 读取 Cookie 失败**：
  - 新版 Windows Chrome 对本地 Cookie 数据库启用了加密保护，直接运行 `yt-dlp --cookies-from-browser chrome` 常会报错；
  - 稳妥做法：通过浏览器扩展导出 Netscape 格式 `cookies.txt`，传给 `yt-dlp --cookies cookies.txt ...`（用完后及时删除 `cookies.txt`，仓库 `.gitignore` 已忽略该文件）。
- **遇到 `403 Forbidden` 或只下到几 KB 的小文件**：
  - 通常是缺少 `Referer` / `User-Agent` / `Cookie` 或遇到了伪装后缀分片（如伪装成 `.png`/`.jpg` 的 `.ts`）；
  - 用 **猫抓** 或 Chrome `F12 -> Network` 复制完整请求头，改用 `N_m3u8DL-RE` 并带上 `-H "Referer: 页面URL"` 下载。

---

## 2. 课堂播放与 PPT 嵌入常用 `ffmpeg` 处理

也可直接调用 [scripts/media-helper.ps1](./scripts/media-helper.ps1)：

- **截取实验/教学片段**（无损快速裁剪，或精确重编码裁剪）：
  ```powershell
  pwsh -NoProfile -File .\scripts\media-helper.ps1 -Action clip -InputFile "input.mp4" -StartTime "00:01:10" -EndTime "00:02:05"
  ```
- **转为教室电脑 / PPT 高兼容 MP4（H.264 + AAC + `yuv420p`）**：
  解决教室希沃白板或老版本 PowerPoint 插入视频黑屏、无声或无法拖动的问题：
  ```powershell
  pwsh -NoProfile -File .\scripts\media-helper.ps1 -Action ppt-mp4 -InputFile "input.mkv"
  ```
- **直接调用 `yt-dlp` / `N_m3u8DL-RE` 下载到独立目录（支持 `-Mp4` 封装、批量清单与 `-NameMode`）**：
  ```powershell
  # 单条下载并直接无损封装为 MP4（默认输出到 Desktop\TeacherToolkitMedia，或读取 config.local.json）
  pwsh -NoProfile -File .\scripts\media-helper.ps1 -Action download -Url "视频或流URL" -Referer "页面URL" -Name "演示视频" -Mp4

  # 批量下载（支持 .json / .csv / 每行一条 URL 的 .txt 清单；已存在的 .mp4 自动跳过，加 -Force 覆盖）
  # JSON 示例：[{"Url":"https://.../1.m3u8","Name":"《实验课》第01集","Referer":"https://..."}]
  pwsh -NoProfile -File .\scripts\media-helper.ps1 -Action download -BatchFile ".\tasks.json" -Mp4

  # 配合猫抓：在浏览器复制多条流地址到剪贴板后直接开下（支持 -StartIndex 指定续集起始编号）
  pwsh -NoProfile -File .\scripts\media-helper.ps1 -Action download -FromClipboard -Name "实验课" -StartIndex 7 -Referer "页面URL" -Mp4

  # 需要登录态或基础浏览器会话校验的站点，直接复用本机浏览器 Cookie（如 edge / chrome）
  pwsh -NoProfile -File .\scripts\media-helper.ps1 -Action download -Url "页面URL" -CookiesFromBrowser edge -Mp4
  ```

- **猫抓（Cat-Catch）+ 全局快捷键 `Ctrl+Alt+D` 批量下载（推荐，零弹窗、零常驻进程）**：
  1. 创建桌面快捷方式与全局快捷键（已自动检查无冲突）：
     ```powershell
     pwsh -NoProfile -File .\scripts\install-shortcut.ps1 -Action install
     # 卸载 / 状态：-Action uninstall | status
     ```
  2. 打开 **猫抓设置 → 其他设置 / 复制选项**，将 **复制 M3U8** 与 **复制 MPD** 模板统一设置为：
     ```text
     tkv1:u=${url|to:base64}&t=${title|to:base64}&r=${referer|to:base64}&ua=${userAgent|to:base64}
     ```
  3. **日常批量使用**：在猫抓列表多选资源 → 点 **“复制”** → 按 **`Ctrl+Alt+D`**（或双击桌面 `猫抓批量下载` 图标），即在单窗口自动排队下载、按 `《剧名》` 子目录归档并无损封装为 MP4。

- **猫抓（Cat-Catch）单条一键调用（`m3u8dl:` + `m3u8dlre:` 双协议）**：
  1. 注册当前用户双协议（无需管理员权限，自动备份）：
     ```powershell
     pwsh -NoProfile -File .\scripts\register-protocol.ps1 -Action install
     # 卸载 / 查看状态 / 恢复：-Action uninstall | status | restore
     ```
  2. **多选批量下载（`m3u8dl:`，猫抓底部“下载”按钮）**：
     - 在猫抓设置中**关闭 Aria2 RPC**（`popup.js` 中 Aria2 RPC 会抢占 `m3u8dl` 优先级）；
     - 将 **m3u8dl 自定义协议** 设为 **`N_m3u8DL-RE`**，在 **参数设置** 粘贴：
       ```text
       open?u=${url|to:base64}&t=${title|to:base64}&r=${referer|to:base64}&ua=${userAgent|to:base64}
       ```
     - 若单条参数总长接近 Chrome `2046` 字符上限，可精简为 `open?u=${url|to:base64}&t=${title|to:base64}&r=${referer|to:base64}`。
  3. **单条“调用”图标（`m3u8dlre:`）**：
     - 打开 **猫抓设置 → 调用程序 → 开启“调用本地程序”**，在 **参数设置** 粘贴：
       ```text
       m3u8dlre:open?u=${url|to:base64}&t=${title|to:base64}&r=${referer|to:base64}&ua=${userAgent|to:base64}
       ```
  4. **队列与并发**：默认最多同时下载 `2` 个视频、每任务 `8` 线程（可在 `config.local.json` 中通过 `MaxConcurrentDownloads` / `ThreadCount` 调整），自动去重并无损封装为 MP4。

---

## 3. OneDrive 下 PPTX 超链接变成 `https://d.docs.live.net/` 排障与最佳实践

### 根因与官方机制
- `https://d.docs.live.net/<CID>/...` 是个人版 OneDrive 的官方云端端点；只要 `.pptx` 位于 OneDrive 同步目录，Office 就会在活动文档上下文中把路径映射到该 URL。
- 新版 OneDrive 桌面版已移除「使用 Office 应用程序同步我打开的 Office 文件」GUI 开关；旧版 Office 的 `Hyperlink Base` 在 Microsoft 365 中也已基本失效。
- **实测结论**：在 OneDrive 目录里通过 PowerPoint 插入/编辑同目录 `.html` 超链接并点击「确定」保存时，弹窗既可能只做 UI 拼接显示，也确实可能把 `https://d.docs.live.net/...` **真实写进** `ppt/slides/_rels/*.rels`，导致拷到 U 盘或断网教室电脑后无法打开。

### 推荐方案：源头设置 + 习惯与分发兜底
1. **源头设置（一次配置，替代 `global.ini` 锁只读 hack）**
   可通过 PowerShell 一次写入以下 3 个官方注册表项（无需手动点 GUI；**建键前用 `Test-Path` 判断，勿对已有子键的父键用 `New-Item -Force` 以免清空子键**）：
   ```powershell
   # 1) 默认保存到计算机（等效「文件 → 选项 → 保存 → 默认情况下保存到计算机」）
   $g = "HKCU:\SOFTWARE\Microsoft\Office\16.0\Common\General"
   if (-not (Test-Path $g)) { New-Item -Path $g -Force | Out-Null }
   New-ItemProperty -Path $g -Name "PreferCloudSaveLocations" -Value 0 -PropertyType DWord -Force | Out-Null

   # 2) 默认关闭云端自动保存（等效取消勾选「默认情况下自动保存存储在云中的文件」）
   $p = "HKCU:\SOFTWARE\Policies\Microsoft\Office\16.0\powerpoint"
   if (-not (Test-Path $p)) { New-Item -Path $p -Force | Out-Null }
   New-ItemProperty -Path $p -Name "autosavebydefaultadminchoice" -Value 2 -PropertyType DWord -Force | Out-Null

   # 3) 禁止 PowerPoint 协作锁定
   $c = "$p\coauthoring"
   if (-not (Test-Path $c)) { New-Item -Path $c -Force | Out-Null }
   New-ItemProperty -Path $c -Name "PreventCoAuthoring" -Value 1 -PropertyType DWord -Force | Out-Null
   ```
   配置后重启 PowerPoint 生效（回滚：分别 `Remove-ItemProperty` 删除上述 3 个键值）。
   - **实测边界**：上述 3 个注册表项仅能统一默认保存/关闭自动保存/抑制协作锁定；**只要课件仍在 OneDrive 同步目录中，它们（以及修改 `global.ini` 锁只读）都无法阻止 PowerPoint 在超链接弹窗里把 `.html` 映射成 `https://d.docs.live.net/...`**。真正零翻车的做法只有「在地址框手动只填纯文件名并保存」或「将课件工作目录移出 OneDrive」。
   - 不再推荐修改 OneDrive `global.ini` 并设为只读（维护成本高，且无法阻止弹窗拼接云端路径）。
2. **编辑习惯与分发兜底**
   - **同文件夹打包**：`.pptx` 与配套 `.html` / `.mp4` 始终放在同一个文件夹（或固定子目录）中成组移动/复制。
   - **弹窗防误写**：在「插入/编辑超链接」弹窗里看到 `https://d.docs.live.net/...` 时，不要直接点「确定」——应删掉前缀只留相对文件名（如 `课件动画.html`），或先点取消。
   - **脱离 OneDrive 演示**：上课放映、拷 U 盘或发给同事前，把整个课件文件夹复制到**非 OneDrive 本地目录**（如 `D:\上课课件\` 或 U 盘）打开放映，避免点击相对路径时误跳 OneDrive 网页版。
   - **类型限制提醒**：指向 `.html` / `.mp4` / `.pdf` 的普通超链接支持相对路径；从 Excel/Word「选择性粘贴 → 粘贴链接」嵌入的 OLE 对象始终是绝对路径，移动目录必断。

### 偶发排障：只读核验 `.pptx` 内部真实 `Target`（按需使用）
当怀疑某份旧课件已被写死云端 URL 时，关闭 PowerPoint 后可用以下命令只读检查：
```powershell
Add-Type -AssemblyName System.IO.Compression.FileSystem
$zip = [IO.Compression.ZipFile]::OpenRead("你的课件.pptx")
try {
  $zip.Entries | Where-Object { $_.FullName -like "ppt/slides/_rels/*.rels" } | ForEach-Object {
    $sr = [IO.StreamReader]::new($_.Open()); [xml]$doc = $sr.ReadToEnd(); $sr.Close()
    $doc.Relationships.Relationship | Where-Object { $_.Type -like "*hyperlink*" } | Select-Object TargetMode, Target
  }
} finally { $zip.Dispose() }
```
