# 更新日志（Changelog）

本项目遵循 [Keep a Changelog](https://keepachangelog.com/zh-CN/1.1.0/) 与 [语义化版本（SemVer）](https://semver.org/lang/zh-CN/) 规范。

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
