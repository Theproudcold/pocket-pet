# Pocket Pet

温润极简的个人数字宠物伴侣（角色「釉丸 / Youwan」）与桌面 AI 协作终端：以**完整主屏 App** 为核心主体（全机型通用），并为**小米 17 Pro 系列妙享背屏（904×572 / 976×596）**及**小米手环（L0 提醒 + Vela 快应用模拟器）**提供原生延伸入口。

## 核心定位

- **日常陪伴**：融合经典 QQ 宠物的真实离线时间养成循环（饱食、清洁、心情、健康、成长窑变、打工/学习/出游明信片与轻成就），全部基于纯函数 `settleState(snapshot, nowMs)` 结算。
- **决策终端**：将电脑端 AI Agent（T3 Code / Codex / Claude Code / 通用 Webhook / MCP）需要人工拍板的轻决策无缝同步到手机主屏与背屏，支持分级防误触（普通选择单击；高危操作主屏长按 1s、背屏与手环采用两段错位 4s 确认避开系统长按冲突；极高危操作强制回主屏审阅完整 Diff）。
- **双路语音**：桌边优先调用 Mac 麦克风（`sox`/`ffmpeg` + 云端或本地 `mlx-whisper` STT），离桌切换 App 本机原生语音识别与 TTS；有待办自动分流为决策指令（同样禁止语音绕过高危确认），空闲转为逗宠或口头照料。
- **零外部中间件**：Android 主屏 App 内置共享 SQLite（WAL 模式）与自有 `ContentProvider` + `HardwareActionDispatcher`，直接向背屏 MAML WebView 供数与异步回传决策，不依赖第三方 `UriRoute` 且不冷启 Flutter Engine。

## 仓库结构

```text
pocket-pet/
├── docs/                       # PRD、架构、技术基线、设计系统、通知/手环方案与路线图
├── design/                     # 釉丸角色与 Rive 契约规范、3D 原图与视觉基准稿
├── packages/
│   ├── protocol/               # 跨端共享 TypeScript 契约与 TS/Dart Golden Tests 样本
│   └── engine/                 # 纯函数离线时间戳养宠状态机与手环精简投影（≤1.2 KB）
├── apps/
│   ├── mobile/                 # 主屏 App（Flutter + 极薄 Kotlin/Swift 原生硬件层）
│   ├── rearscreen/             # 小米 17 Pro 背屏单文件离线包（entry-prod）+ 桌面 1:1 模拟器（entry-sim）
│   ├── band/                   # 小米手环 9 / 9 Pro / 10 Vela 快应用清单与三机型桌面 1:1 模拟器
│   └── mac-bridge/             # Mac 协同桥接守护进程（Fastify + ws + Webhook/Hooks/MCP/T3 同步）
└── scripts/                    # 背屏一键部署、pet.riv 导入校验与 3D 陶瓷主体裁切脚本
```

## 常用开发与验证命令

```bash
# 全仓自测门禁（TS 单测 + 类型检查 + 构建 + Flutter analyze + Flutter test）
pnpm verify

# 仅跑 TS 侧或 Flutter 侧快速反馈
pnpm verify:ts
pnpm verify:mobile

# 启动桌面 1:1 背屏模拟器 / Mac 协同桥接守护进程
pnpm dev:rearscreen
pnpm dev:bridge

# 构建纯真机背屏单文件包并同步到移动端内嵌资产
pnpm sync:rearscreen-assets
```

## 当前阶段

- **工程实现进度**：已完成 M1~M6 全链路核心软件实现（TS/Dart 双端离线状态机与 Golden Tests、主屏 3D 陶瓷分层渲染与成长档案/商场/决策信箱/双路语音/存档主权、背屏单文件离线包与桌面 1:1 模拟器、Mac 桥接多 Agent/T3 同步/Token 轮换与诊断）及 M7-1~M7-3（小米手环精简快照投影、共享 `HardwareActionDispatcher` 与 `apps/band` 模拟器），详见 [`docs/ROADMAP.md`](./docs/ROADMAP.md)。
- **待真机与终稿资产收口**：导入终稿 `pet.riv` 并在小米 17 Pro / iPhone / 小米手环真机完成端到端联调验收。
