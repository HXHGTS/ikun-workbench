# ikun新媒体制作中心 (v2 · Flutter + Rust 原生双端)

AI 图像/视频生成原生工作台（**无浏览器 / 无 WebView / 零 CORS**）。

## ✨ 核心架构与特性
- **Flutter 原生渲染 + Rust (`reqwest` + `socks5`) 核心**：通过 Dart `dart:ffi` 调用 Rust 异步网络栈，媒体流式下载直写本地盘。
- **五家官方/聚合平台**：`OpenRouter` / `CherryIN` (`open.cherryin.net/v1`) / `AIHubMix` (`api.inferera.com/v1`) / `AkileAI` / `Gemini 官方`（原生 `x-goog-api-key` + Nano Banana 生图 + Omni Flash 视频）。
- **双端代理控制**：支持读取 Android / Windows 系统代理、自定义 `HTTP / HTTPS / SOCKS5 / SOCKS5H`（含账密）、以及强制直连。
- **提示词润色**：输入框下方提供当前平台对话模型列表 + **中/英文切换** + 一键优化 + 撤销还原。
- **古见同学主题壁纸**：内置 3 套双比例古见壁纸（PC 横屏 16:9 / 手机竖屏 9:16 自动匹配）与轻磨砂调节。
- **原生历史管理**：SQLite 索引 + 原文件本地存储，支持单条与多选批量直接写入系统相册。

## 🔍 Gemini 官方：提示词优化与搜索工具

生图任务选择 **Gemini 官方**时，输入提示词后点击「✨ 优化提示词」：应用使用当前平台选定的**对话模型**，同步调用 Gemini `generateContent`，将优化结果填回输入框；支持中英文切换和撤销。带参考图时，优化模型必须具备视觉能力。

- **优化时联网搜索**：打开「🔍 优化时联网搜索」后，在优化请求中启用 Google Search grounding，由模型按需检索并结合结果补充画面细节；默认关闭。搜索可能产生额外费用，具体以 Google 当期价格及账户配额为准。
- **优化时读取 URL**：输入包含 `http://` 或 `https://` 链接时，优化请求自动附带 URL context，与搜索开关相互独立。网页是否能读取取决于 Gemini 服务、模型及目标网站；访问受限、付费墙等可能导致失败。网页内容可能产生 token 费用。
- **使用方式**：先点击「优化提示词」，确认或修改优化结果后再点击生成。直接生成不会自动执行优化，也不会在生图请求中启用网页搜索或 URL context。联网与 URL 工具是否实际调用及读取成功由模型和服务决定；不应视为已核实的保证。
- **接口模式**：生图只提供「实时」与「队列」两个选项。选实时模式时，支持的 Gemini 图像模型会自动使用官方推荐的 Interactions API，Imagen 等仅支持 `:predict` 的模型仍走原生接口；提示词优化始终固定使用 `:generateContent`，不受该自动切换影响。
- **生图时图片搜索**：提示词中须包含至少一个语法合法的 `http://` 或 `https://` 网址才能开启；生成前再次检查。图搜开启时固定走同步 `generateContent`（该接口返回 `groundingMetadata`，来源可展示）；未开启图搜时实时模式可自动选择 Interactions 或其他接口；队列模式不支持图搜。网址随提示词发送；图搜开启时优化模型若遗漏原网址，应用会补回。语法检查不保证网址可访问，也不保证图搜会使用该网址。应用会在结果大图中列出图搜来源（指向原网页的可点击链接）并支持直接打开。
- **适用范围**：上述联网搜索和 URL 读取只接入 Gemini 官方的生图提示词优化；其他平台的优化请求和视频提示词优化不会自动获得这两项工具。优化模型不支持工具或服务调用失败时，请更换支持的 Gemini 对话模型或检查返回的错误信息。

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
