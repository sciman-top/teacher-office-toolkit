# teacher-office-toolkit

面向教师日常通用办公与教学素材处理的轻量化工具箱（Windows + PowerShell 7 主力环境）。

## 定位与边界

本仓库专门承接核心教学系统之外的**日常通用办公与素材处理需求**，与以下平级项目互补、互不替代：
- **`Teacher-AI-Workspace`**：初中物理多源试题 → 选题/精简 → 学生卷/答案/讲评 PPT + 成绩分析核心交付链
- **`physics-ppt-toolkit`**：旧物理课件保真局改
- **`PhysicsVizLab`**：物理交互动画实验
- **`classroom-answer-toolkit`**：课堂作答工具

### 核心原则
1. **薄封装、不造轮子**：优先复用已验证的开源 CLI（`yt-dlp`、`N_m3u8DL-RE`、`ffmpeg` 等）与规范配方，不堆砌重型框架。
2. **可选外置、优雅降级**：作为 `Teacher-AI-Workspace` 的可选外置协同工具，缺失时不阻塞主仓核心链；缺工具时提示 `winget` 安装命令。
3. **合规边界**：音视频采集仅限公开或已获授权的非 DRM 教学资料，不提供任何绕过 DRM、付费墙或访问控制的功能。

### 项目规范（已固化）
1. **输出目录优先级**：命令行 `-OutputDir` > 环境变量 `TEACHER_TOOLKIT_OUTPUT` > 本地配置 `config.local.json`（参考 [config.local.example.json](./config.local.example.json)，已被 `.gitignore` 忽略）> 默认桌面独立目录 `Desktop\TeacherToolkitMedia`（不再混入系统 `Downloads\Video`）。
2. **文件命名约定**：
   - 多集/专题：`《<名称>》第<两位编号>集.mp4`（如 `《物理实验》第01集.mp4`），确保排序稳定且无冗余站点后缀；
   - `-NameMode Clean | Raw`：默认 `Clean` 剥离常见网页 SEO 后缀并过滤 Windows 非法字符，需完整标题时传 `-NameMode Raw`。
3. **脚本契约**：统一使用 `-Action`、`-OutputDir`、`-Force`，默认开启幂等跳过（已存在非空 `.mp4` 不重复下载）。

## 增量生长方向

按真实高频痛点逐步扩展（不提前写空代码）：
1. **教学多媒体素材工坊（首期已落地）**：公开音视频采集、`ffmpeg` 片段裁剪、教室/PPT 兼容转码（H.264 + AAC）、后续按需接入本地语音转文字与图片批处理。
2. **通用文档与 PDF 处理**：合并/拆分、扫描件 OCR、网页/微信乱码文本清洗。
3. **教务与行政表格批处理**：花名册核对、奖状/桌签/通知单批量生成。
4. **个人教学资料归档**：按学期/年级/章节规范重命名与检索摘要。

## 快速开始

### 1. 一键环境对齐（新电脑 / 多机拉取同步后推荐）
```powershell
# 自动检查工具链、注册当前电脑协议与 Ctrl+Alt+D 快捷键（加 -InstallMissing 可自动安装缺失的 winget 工具）
pwsh -NoProfile -File .\scripts\setup.ps1 -InstallMissing
```

### 2. 单独检查本机依赖
```powershell
pwsh -NoProfile -File .\scripts\media-helper.ps1 -Action check
```

### 2. 如缺少工具，通过 `winget` 一键安装
```powershell
winget install --id yt-dlp.yt-dlp --exact --accept-package-agreements --accept-source-agreements
winget install --id nilaoda.N_m3u8DL-RE --exact --accept-package-agreements --accept-source-agreements
winget install --id Gyan.FFmpeg --exact --accept-package-agreements --accept-source-agreements
```

详见 [RECIPES.md](./RECIPES.md)。
