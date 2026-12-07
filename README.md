# ikun新媒体制作中心 (v2 · Flutter + Rust 原生双端)

AI 图像/视频生成原生工作台（**无浏览器 / 无 WebView / 零 CORS**）。

## ✨ 核心架构与特性
- **Flutter 原生渲染 + Rust (`reqwest` + `socks5`) 核心**：通过 Dart `dart:ffi` 调用 Rust 异步网络栈，媒体流式下载直写本地盘。
- **五家官方/聚合平台**：`OpenRouter` / `CherryIN` (`open.cherryin.net/v1`) / `AIHubMix` (`api.inferera.com/v1`) / `AkileAI` / `Gemini 官方`（原生 `x-goog-api-key` + Nano Banana 生图 + Omni Flash 视频）。
- **双端代理控制**：支持读取 Android / Windows 系统代理、自定义 `HTTP / HTTPS / SOCKS5 / SOCKS5H`（含账密）、以及强制直连。
- **提示词润色**：输入框下方提供当前平台对话模型列表 + **中/英文切换** + 一键优化 + 撤销还原。
- **古见同学主题壁纸**：内置 3 套双比例古见壁纸（PC 横屏 16:9 / 手机竖屏 9:16 自动匹配）与轻磨砂调节。
- **原生历史管理**：SQLite 索引 + 原文件本地存储，支持单条与多选批量直接写入系统相册。

## 🔖 版本与发布流程
- **`pubspec.yaml` 的 `version: X.Y.Z+N` 是版本号唯一事实源**，CI 只读不自行推算（不再以 GitHub Releases 里的 tag 作为推算依据）。
- 构建时由 `scripts/sync_version.py` 把版本号同步到 `rust_core/Cargo.toml` 与 `lib/core/app_version.dart`（仅在 runner 工作区内）。
- **发布成功后**，`writeback` 任务用 `scripts/bump_version.py` 把下一待发布版本（patch+1、build+1）自动提交并推回 `main`，因此仓库版本号会始终领先或等于已发布版本。
- 若某个版本因故未形成 Release、仓库版本号却没推进，CI 会检测到该 tag 已存在并自动顺延到下一个未发布 patch，属于自愈路径。
- 需要重跑某个历史版本时，手动触发并填写 `app_version` 输入框即可（会覆盖同名 Release 资产）。

```bash
# 手动触发一次构建（留空版本 = 读仓库 pubspec）
gh workflow run android.yml --repo HXHGTS/ikun-workbench
```
