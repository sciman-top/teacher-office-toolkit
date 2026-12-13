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
- **直接调用 `yt-dlp` / `N_m3u8DL-RE` 下载到统一目录**：
  ```powershell
  pwsh -NoProfile -File .\scripts\media-helper.ps1 -Action download -Url "视频或流URL" -Referer "页面URL" -Name "演示视频"
  ```
