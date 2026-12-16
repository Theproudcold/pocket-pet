# Pocket Pet

[![Code License: Apache-2.0](https://img.shields.io/badge/Code%20License-Apache--2.0-D97736.svg)](./LICENSE)
[![Assets License: CC BY-NC-SA 4.0](https://img.shields.io/badge/Assets%20License-CC%20BY--NC--SA%204.0-5C5750.svg)](./ASSETS_LICENSE.md)
[![Node.js](https://img.shields.io/badge/Node.js-%3E%3D22-339933.svg)](https://nodejs.org/)
[![Flutter](https://img.shields.io/badge/Flutter-%3E%3D3.38-02569B.svg)](https://flutter.dev/)
[![PRs](https://img.shields.io/badge/External%20PRs-Closed%20(Collaborators%20Only)-6E6A63.svg)](./CONTRIBUTING.md)

> 温润极简的跨端个人数字宠物伴侣（原创角色「釉丸 / Youwan」）与桌面 AI Agent 轻决策协同终端。  
> *A minimalist cross-platform digital pet companion ("Youwan") and local-first human-in-the-loop decision terminal for desktop AI coding agents.*

<p align="center">
  <img src="./docs/media/hero-cover.webp" alt="Pocket Pet · 釉丸 主视觉预览" width="100%" />
</p>

以**全机型通用主应用（Android / iOS / macOS / Windows 桌面版）**为核心主体，并原生延伸至 **小米 17 Pro 系列妙享背屏（免 Root MAML 单文件离线包）** 与 **小米手环（L0 全系腕上提醒 + 可选 Xiaomi Vela 快应用）**。

---

## 演示视频与界面预览

<p align="center">
  <a href="https://github.com/Theproudcold/pocket-pet/releases/download/v0.1.0/pocket-pet-demo-v0.1.0.mp4">
    <img src="./docs/media/demo-preview.webp" alt="Pocket Pet 全链路动图预览（点击观看 1080p 完整演示视频）" width="100%" />
  </a>
</p>

<p align="center">
  <a href="https://github.com/Theproudcold/pocket-pet/releases/download/v0.1.0/pocket-pet-demo-v0.1.0.mp4"><strong>观看 / 下载 1080p 完整演示视频（40s · 含窑瓷音效 · 7.2 MB）</strong></a>
  &nbsp;·&nbsp;
  <a href="https://github.com/Theproudcold/pocket-pet/releases">下载 v0.7.0 多端发行包（Android APK / macOS DMG / Windows 安装包 .exe / 背屏离线包）</a>
</p>

| 小米 17 Pro 妙享背屏 · 高危两段错位二次确认 | 息屏直回 Mac · 审批完成与静音字幕 |
| :---: | :---: |
| <img src="./docs/media/preview-rearscreen-confirm.webp" alt="小米 17 Pro 背屏两段错位确认" width="100%" /> | <img src="./docs/media/preview-rearscreen-approved.webp" alt="背屏息屏直回 Mac 完成反馈" width="100%" /> |

| 全端协同 · iOS 灵动岛、小米手环与桌面连接器 | 性格驱动成长 · 四条窑变路线与六阶晋升 |
| :---: | :---: |
| <img src="./docs/media/preview-multi-device.webp" alt="全端协同画廊" width="100%" /> | <img src="./docs/media/preview-kiln-evolution.webp" alt="四条窑变成长形态" width="100%" /> |

| 无焦虑日常陪伴 · 东方窑韵明信片与高定微配饰 | 工程底线 · 0 唤醒直读、AOD 防烧屏与私网隔离 |
| :---: | :---: |
| <img src="./docs/media/preview-postcards-accessories.webp" alt="出游明信片与微配饰" width="100%" /> | <img src="./docs/media/preview-architecture.webp" alt="底层架构与防烧屏护栏" width="100%" /> |

---

## 核心特性

- **真实离线时间养成（零常驻计时器）**：融合经典桌面宠物的饱食、清洁、心情、健康、窑变成长、打工/学习/出游明信片与轻成就体系；所有数值由纯函数 `settleState(snapshot, nowMs)` 按时间戳差分结算并持久化分段衰减整数余量与掉落周期进度，TypeScript 与 Dart 双端共享 [Golden Tests](./packages/protocol/golden-cases.json) 确保 100% 数值一致；自带时钟回拨保护、虚弱底线（不设永久死亡）与桌面存档损坏保护及备份恢复。
- **AI Agent 轻决策终端（8 大生态一键接入）**：通过跨平台桌面连接器（`apps/mac-bridge`，内置零框架 Web 控制中心）支持 **Claude Code、Codex CLI、Cursor、Windsurf、OpenCode、Antigravity、DeepSeek Harness (`dsh`)、T3 Code** 以及通用 HTTP Webhook / stdio MCP Server，提供待办队列持久化、低/中危审批白名单减噪、伴工复盘与实时同步。
- **分级防误触与安全红线**：
  - `low / medium`：快速确认 / 拒绝 / 多选（支持低/中危白名单减噪，硬件级禁止高危与壳链式注入进入白名单）；
  - `high`：严禁单击批准，主屏与桌面控制台采用 **1 秒长按蓄力**，小米背屏与手环采用 **两段错位 4 秒自动复位二次确认**（规避 HyperOS 原生长按切壁纸冲突，并在切页/息屏/过期时自动复位），高危多选与复杂选择（超出 2～3 项、选项过长或含详细说明）统一回主屏审阅；
  - `critical`：服务端硬性拦截背屏与手环批准回执（`403`），强制回主屏或桌面端审阅完整 Diff 后手动确认；语音与 LLM 意图分流同样无法绕过高危拦截。
- **双路语音与本地优先隐私**：支持内置端侧离线识别（`sherpa_onnx` / SenseVoice-Small int8 模型）、自定义 OpenAI 兼容 STT 接口（独立密钥隔离）与系统原生三模式切换，四端统一 `16kHz / Mono / 16-bit PCM WAV` 采音；桌边可调用电脑麦克风直录或本地 `mlx-whisper`；默认「办公静音仅字幕」，支持任意 OpenAI 兼容模型（含本地 Ollama 离线直连）。
- **零外部中间件硬件协同**：Android 端内置共享 SQLite（WAL 模式，单事务原子写入主档、手环投影、背屏脱敏投影与持久化动作队列）与自有 `PocketPetContentProvider` + `HardwareActionDispatcher`，供小米 17 Pro / 17 Pro Max 妙享背屏 MAML WebView 事件驱动直读、息屏零业务轮询与离线动作恢复，不依赖第三方 `UriRoute` 且不冷启 Flutter Engine；提供原壁纸 SHA-256 备份还原与七阶段部署诊断，完整支持 JSON 存档主权导出/导入（自动剥离密钥）与内置 **GitHub Releases 检查更新**（设置 -> 关于与检查更新）。

---

## 多端能力矩阵

| 端侧模块 | 目录 | 核心能力 | 当前状态 |
| :--- | :--- | :--- | :--- |
| **跨端主应用（Android / iOS / macOS / Windows）** | [`apps/mobile`](./apps/mobile/README.md) | 3D 陶瓷分层养宠客厅、窑变成长、商场、明信片相册、决策信箱与低/中危白名单、内置离线/自定义 STT、macOS 双窗桌宠 / Windows `.exe` 安装向导与桌面工作台、全端原生安全凭据仓与存档损坏保护 | 核心完成（Windows 提供完整桌面工作台与标准安装器，iOS WidgetKit 需 Xcode 挂载扩展） |
| **桌面连接器 & Web 控制中心** | [`apps/mac-bridge`](./apps/mac-bridge/README.md) | Fastify + `ws` 私网网关、随机 Bearer Token 扫码配对、8 大 AI 工具一键合并、MCP Server、Claude Code Hooks、跨平台开机守护（launchd / systemd / Windows Startup） | 核心完成（内嵌官方 Node 22 并自动同步至 `~/.pocket-pet/runtime/mac-bridge`，桌面端零依赖开箱） |
| **小米 17 Pro 妙享背屏** | [`apps/rearscreen`](./apps/rearscreen/README.md) | `904×572` / `976×596` 纯黑 OLED 单文件离线包、四样式 3D 分层与跨端布局校准、脱敏精简投影与锁屏隐私开关、AOD 单色防烧屏、待机互动与伴工切看板、免 Root 导出/Shizuku 原壁纸备份还原与部署诊断 + 桌面 1:1 模拟器 | 工程全量门禁与离线 AOD 巡检通过（v0.7.0 五阶段改造待小米 17 Pro / 17 Pro Max 真机复测；旧包升级需重装） |
| **小米手环腕上延伸端** | [`apps/band`](./apps/band/README.md) | L0 全系高优震动提醒（零侧载默认主力）+ 可选 Xiaomi Vela 快应用（手环 9 / 9 Pro / 10）与三机型桌面 1:1 模拟器 | L0 真机通过；L1 模拟器与 `.rpk` 工具链就绪 |
| **共享协议与纯函数状态机** | [`packages/protocol`](./packages/protocol) / [`packages/engine`](./packages/engine) | 跨端 TypeScript 数据契约、离线状态机、≤ 1.2 KB 手环投影与 TS/Dart 双端 Golden Tests | 完成并由 CI 强制守护 |

---

## 仓库结构

```text
pocket-pet/
├── docs/                   # PRD、三层架构、技术基线、设计系统、通知/音效/手环规范与路线图
├── design/                 # 釉丸角色 Rive 契约、应用图标母稿与方向 A 视觉基准
├── packages/
│   ├── protocol/           # 跨端共享 TypeScript 契约与 TS/Dart Golden Tests 样本
│   └── engine/             # 纯函数离线时间戳养宠状态机与手环精简投影
├── apps/
│   ├── mobile/             # Flutter 跨端主应用（Android + iOS + macOS + Windows 桌面版 + 极薄原生层）
│   ├── rearscreen/         # 小米 17 Pro 背屏单文件离线包（entry-prod）+ 桌面 1:1 模拟器（entry-sim）
│   ├── band/               # 小米手环 Vela 快应用源码与三机型桌面 1:1 模拟器
│   └── mac-bridge/         # 跨平台桌面连接器（Fastify + ws + Web 控制中心 + MCP / Hooks）
└── scripts/                # 背屏部署、pet.riv 校验导入、音效合成、手环 SDK 拉取与签名脚本
```

---

## 快速开始

### 前置环境
- **Node.js** `>= 22.0.0`
- **pnpm** `10.30.x`
- **Flutter** `>= 3.38.0`（Dart SDK `>= 3.10.7`，仅构建或测试 `apps/mobile` 时需要）
- **Python 3**（可选，仅运行背屏 ADB 部署或素材/音效生成脚本时需要）

### 安装与运行

```bash
# 1. 安装 Node / TypeScript 工作区依赖
pnpm install

# 2. 安装 Flutter 依赖（如需运行移动端 / macOS 桌面版）
cd apps/mobile && flutter pub get && cd ../..

# 3. 运行全仓双端自测门禁（TS 单测/类型/构建 + Flutter analyze/test）
pnpm verify
```

### 常用开发命令

```bash
# 一键开箱（推荐）：初始化 0600 配置 + 自动接入本机已装 AI 工具 + 探测免 Key 本地模型 + 启动控制中心
pnpm quickstart

# 启动桌面连接器与内置 Web 控制中心（首次自动生成 0600 随机 Bearer Token 与扫码二维码）
pnpm dev:bridge
# 或生产构建并自动打开控制台：
pnpm console:bridge

# 智能仅接入本机已安装的 AI 工具（推荐，不污染未装目录）；或使用 --write-all 全量写入
pnpm --filter @pocket-pet/mac-bridge start -- setup --write-detected
pnpm --filter @pocket-pet/mac-bridge start -- setup --write-all

# 启动小米 17 Pro 背屏 1:1 桌面模拟器 / 小米手环三机型桌面模拟器
pnpm dev:rearscreen
pnpm dev:band

# 启动 Flutter macOS 原生桌面版
pnpm dev:desktop

# 构建背屏生产单文件包并同步至主屏内嵌资产
pnpm sync:rearscreen-assets
```

更多环境变量说明见 [`.env.example`](./.env.example) 与 [`apps/mac-bridge/README.md`](./apps/mac-bridge/README.md)。

---

## 安全与隐私设计

- **私网隔离**：桌面连接器默认仅接受回环、RFC1918 局域网与 Tailscale（`100.64.0.0/10`）访问，绝不默认暴露公网。
- **凭据安全**：Bearer Token、AI API Key 与自定义 STT Key 存入各端原生安全凭据仓（iOS / macOS Keychain、Android Keystore AES-256-GCM、Windows DPAPI）与 `0600` 本机配置；存档导出与全链路排查日志自动脱敏剥离敏感字段，支持一键轮换密钥。
- **背屏锁屏脱敏与调用鉴权**：`PocketPetContentProvider` 按调用方身份与锁屏状态分流预序列化投影；默认关闭「解锁后显示任务和字幕」，锁屏态与系统预览不暴露任务正文、语音字幕或决策回执。
- **闭源 SDK 隔离**：小米手环可选闭源互联 SDK（`xms-wearable-lib*.aar`）与签名私钥均不在仓库分发，由用户按需通过带双层 SHA-256 校验的 `pnpm band:fetch-sdk` 自行拉取。

完整安全边界、已知平台权衡与漏洞私密上报方式请参阅 [`SECURITY.md`](./SECURITY.md)。

---

## 深入文档

- 产品需求与功能边界：[`docs/PRD.md`](./docs/PRD.md)
- 三层架构与通信协议：[`docs/ARCHITECTURE.md`](./docs/ARCHITECTURE.md)
- 全链路技术栈与工程基线：[`docs/TECH_STACK.md`](./docs/TECH_STACK.md)
- 方向 A 视觉与背屏人机规范：[`docs/DESIGN_SYSTEM.md`](./docs/DESIGN_SYSTEM.md)
- 小米妙享背屏优化与五阶段验收记录：[`docs/REARSCREEN_OPTIMIZATION_PLAN.md`](./docs/REARSCREEN_OPTIMIZATION_PLAN.md) · [`docs/REARSCREEN_PHASE_FIVE.md`](./docs/REARSCREEN_PHASE_FIVE.md)
- 温润窑瓷音效设计规范：[`docs/SOUND_DESIGN.md`](./docs/SOUND_DESIGN.md)
- 小米手环腕上适配方案：[`docs/XIAOMI_BAND_DESIGN.md`](./docs/XIAOMI_BAND_DESIGN.md)
- 里程碑与进度追踪：[`docs/ROADMAP.md`](./docs/ROADMAP.md)
- 版本更新日志与发行包：[`CHANGELOG.md`](./CHANGELOG.md) · [GitHub Releases](https://github.com/Theproudcold/pocket-pet/releases)

---

## 参与与反馈政策

本仓库对外开源全部源码与技术文档，但**暂不开放外部 Pull Request，代码合入仅限协作组（Collaborators）成员**。

- 欢迎通过 **Issues** 反馈 Bug、提出建议或回报小米背屏/手环/各系统机型兼容性；
- 欢迎在遵守双协议的前提下自由 Fork、学习与二次开发；
- 详细说明请参阅 [`CONTRIBUTING.md`](./CONTRIBUTING.md) 与 [`CODE_OF_CONDUCT.md`](./CODE_OF_CONDUCT.md)。

---

## 开源许可（双协议）与免责声明

本项目采用**代码与原创资产双协议**：

1. **源代码、脚本、协议契约、测试与技术文档**：采用 [**Apache License 2.0**](./LICENSE)（附 [`NOTICE`](./NOTICE)）。
2. **原创角色「釉丸 / Youwan」及视觉/音效资产**（3D 陶瓷主体图、配饰、徽章、明信片、应用图标、窑瓷音效与角色设计稿）：采用 [**CC BY-NC-SA 4.0**](./ASSETS_LICENSE.md)（署名-非商业性使用-相同方式共享）。若需基于本项目代码进行商业分发，须替换掉 [`ASSETS_LICENSE.md`](./ASSETS_LICENSE.md) 列出的受保护角色与视听资产，或另行获取书面授权。

**商标免责声明**：本项目为独立开源项目，与小米（Xiaomi / HyperOS / Xiaomi Vela）、Apple（iOS / macOS）、Google（Android / Flutter）及所适配的各 AI 工具厂商均无隶属或官方背书关系，文中提及的所有商标归其各自所有者所有。
