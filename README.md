# ikun新媒体制作中心 (v2 · Flutter + Rust 原生双端)

AI 图像/视频生成原生工作台（**无浏览器 / 无 WebView / 零 CORS**）。

## ✨ 核心架构与特性
- **Flutter 原生渲染 + Rust (`reqwest` + `socks5`) 核心**：通过 Dart `dart:ffi` 调用 Rust 异步网络栈，媒体流式下载直写本地盘。
- **五家官方/聚合平台**：`OpenRouter` / `CherryIN` (`open.cherryin.net/v1`) / `AIHubMix` (`api.inferera.com/v1`) / `AkileAI` / `Gemini 官方`（原生 `x-goog-api-key` + Nano Banana 生图 + Omni Flash 视频）。
- **双端代理控制**：支持读取 Android / Windows 系统代理、自定义 `HTTP / HTTPS / SOCKS5 / SOCKS5H`（含账密）、以及强制直连。
- **提示词润色**：输入框下方提供当前平台对话模型列表 + **中/英文切换** + 一键优化 + 撤销还原。
- **古见同学主题壁纸**：内置 3 套双比例古见壁纸（PC 横屏 16:9 / 手机竖屏 9:16 自动匹配）与轻磨砂调节。
- **原生历史管理**：SQLite 索引 + 原文件本地存储，支持单条与多选批量直接写入系统相册。
