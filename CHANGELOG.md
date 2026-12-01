# 更新日志（Changelog）

本项目遵循 [Keep a Changelog](https://keepachangelog.com/zh-CN/1.1.0/) 与 [语义化版本（SemVer）](https://semver.org/lang/zh-CN/) 规范。

## [0.2.0] - 2026-12-01

多端协同一致性、内嵌桌面连接器零依赖开箱与正式分发工程化版本。

### 新增与优化
- **跨端快照语义安全合并与稳定 `deviceId`（TS / Dart 双端一致）**：
  - 在 [`packages/engine`](./packages/engine/src/snapshotMerge.ts) 与 [`apps/mobile`](./apps/mobile/lib/engine/snapshot_merge.dart) 双端实现纯函数 `mergeRemoteSnapshot` 与 `canonicalPetSyncKey`，新增 [`packages/protocol/merge-golden-cases.json`](./packages/protocol/merge-golden-cases.json) 跨语言 Golden Tests；
  - 全端持久化稳定 `deviceId`，连接器与客户端切换为语义安全合并，彻底避免离线出游明信片/轻成就被覆盖、旧快照刷币与同步回环。
- **桌面连接器真零依赖开箱（内嵌 Node 22 + 稳定目录增量同步）**：
  - macOS `.dmg` 与 Windows 安装包均内嵌官方 Node 22 运行时及 `esbuild` 单目录自包含 `mac-bridge`（无需本机预先安装 Node.js 或拉取源码依赖）；
  - macOS（`AppDelegate`）与 Windows / Linux（`pet_file_store_io`）在桌面应用启动或拉起连接器时按 `.bundle-stamp` 自动将连接器原子增量同步至 `~/.pocket-pet/runtime/mac-bridge/`，外部 AI 工具的 MCP / Hook 配置指向该固定路径，跨版本覆盖安装不失联。
- **Windows 标准 `.exe` 安装向导**：
  - 新增 Inno Setup 6.3+ 脚本 [`apps/mobile/windows/installer/pocket_pet.iss`](./apps/mobile/windows/installer/pocket_pet.iss)，Windows CI 改为产出带固定 `AppId`、桌面/开始菜单快捷方式与增量覆盖升级能力的 `pocket-pet-windows-x64-setup-v*.exe` 安装器，并调整客户端自动更新首选匹配 `.exe`。
- **Android 正式签名与多端一致性门禁**：
  - [`apps/mobile/android/app/build.gradle.kts`](./apps/mobile/android/app/build.gradle.kts) 支持外置正式 Release Keystore 与 GitHub Secrets 签名注入；
  - 新增 [`scripts/check-sync-consistency.mjs`](./scripts/check-sync-consistency.mjs) 与 CI Android Kotlin 单元测试门禁（`verify-android-unit`），在发版前强制校验背屏资产同步、三份跨语言 Golden Tests、连接器自包含产物与安装器配置。

## [0.1.0] - 2026-11-27

首个公开发布的开源版本（代码采用 Apache-2.0，原创角色「釉丸 / Youwan」及视听资产采用 CC BY-NC-SA 4.0）。

### 新增与核心能力
- **跨端主应用（Android / iOS / macOS / Windows 桌面版，`apps/mobile`）**：
  - 原创角色「釉丸 / Youwan」7 态 3D 陶瓷分层渲染、眼窝动态五官、3D 微配饰试穿与 4 条窑变成长路线；
  - 纯函数离线时间戳状态机（饱食、清洁、心情、健康、打工、学习、出游明信片、轻成就与虚弱保护底线），与 TypeScript 端共享跨语言 Golden Tests；
  - 决策与审批中心（多 Agent 透视、Diff 预览、高危 1s 长按蓄力、极高危防误触与附注拍板）、双路语音交互、OpenAI 兼容大模型直连（支持本机 Ollama 免 Key）与温润窑瓷音效系统；
  - macOS 原生桌面工作台 + 独立透明自由桌宠双窗口并存（支持菜单栏常驻、自主漫步、跨屏拖拽、全局目光追随与传送门特效）；
  - Windows x64 绿色便携桌面工作台（Win32 极薄原生桥接支持浏览器外链跳转、窑瓷 WAV 音效与窗口置顶，采用 `%LOCALAPPDATA%\PocketPet\` 原子 JSON 本地持久化与本机连接器自动探测）；
  - JSON 存档主权导出/导入（自动剥离密钥）与内置 **GitHub Releases 检查更新**（设置 -> 关于与检查更新）。
- **跨平台桌面连接器 & 内置 Web 控制中心（`apps/mac-bridge`）**：
  - Fastify + WebSocket 私网安全网关（默认仅放行回环、局域网与 Tailscale 私网，0600 落盘随机 Bearer Token，支持在线密钥轮换）；
  - 零框架方向 A Web 控制中心（本机回环一键解锁、高清 SVG 扫码配对、跨端宠物快照双向同步、脱敏日志流与内置 GitHub 版本检查）；
  - 一键安全接入 8 大 AI 生态（Claude Code、Codex CLI、Cursor、Windsurf、OpenCode、Antigravity、DeepSeek Harness、T3 Code）及跨平台开机守护（launchd / systemd / Windows Startup）。
- **小米 17 Pro 妙享背屏模块（`apps/rearscreen`）**：
  - `904×572` / `976×596` 纯黑 OLED 单文件离线包、双摄禁区避让、AOD 防烧屏偏移、高危两段错位 4 秒复位确认，以及桌面 1:1 交互模拟器；
  - Android 端零第三方中间件自有 `PocketPetContentProvider`（零冷启 Flutter Engine 直读快照与息屏异步回传）+ 免 Root 导出 / Shizuku 双通道。
- **小米手环腕上延伸端（`apps/band`）**：
  - L0 全系手环高优震动提醒（零侧载主力模式）+ 可选 Xiaomi Vela 快应用（手环 9 / 9 Pro / 10）与三机型桌面 1:1 模拟器；
  - 闭源小米互联 SDK（`xms-wearable-lib*.aar`）隔离于仓库外，缺失时自动降级为 `StubBandTransport`。
- **开源治理与自动化**：
  - 双协议许可（`LICENSE`、`NOTICE`、`ASSETS_LICENSE.md`）、`CONTRIBUTING.md`（协作组 PR 政策）、`SECURITY.md`、`CODE_OF_CONDUCT.md`、`.env.example` 与 GitHub Actions CI / PR 策略 / 自动发版工作流。
