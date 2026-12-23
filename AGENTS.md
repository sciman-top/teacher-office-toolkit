# 项目级执行规则（teacher-office-toolkit）
**项目契约**: 2.0 | **全局规则复核**: 9.95

- **真源与入口**：项目定位与边界见 [README.md](./README.md)；工具协调与排障配方见 [RECIPES.md](./RECIPES.md)；媒体辅助脚本入口为 [scripts/media-helper.ps1](./scripts/media-helper.ps1)。
- **领域不变量**：
  - **薄封装、不造轮子**：优先复用已验证开源 CLI（`yt-dlp`、`N_m3u8DL-RE`、`ffmpeg`）与浏览器扩展（猫抓 / IDM），不堆砌重型框架或空壳任务。
  - **边界清晰**：不承接核心物理试卷/讲评交付链（归 `Teacher-AI-Workspace`）、旧课件局改（归 `physics-ppt-toolkit`）、物理交互动画（归 `PhysicsVizLab`）或课堂作答（归 `classroom-answer-toolkit`）。
  - **合规红线**：仅处理公开或已获授权的非 DRM 素材；严禁尝试绕过 DRM、付费墙或访问控制。
  - **增量生长**：仅针对真实高频办公/备课痛点按需新增脚本或配方，不提前预设计未验证功能。
- **沉淀去向**：可复用的备课与排障经验写回 `RECIPES.md`，可自动化的高频步骤进 `scripts/`；只出现一次的结论不记。
- **最低门禁与回滚**：
  - 改动后至少运行 `pwsh -NoProfile -File .\scripts\media-helper.ps1 -Action check`（或对应新增脚本的语法/最小功能自检）；
  - 回滚依赖 Git 历史（`git log` / `git revert`）。
