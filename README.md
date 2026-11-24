# Pocket Pet

温润极简的个人数字宠物伴侣与桌面 AI 协作终端：以**完整主屏 App** 为核心主体（全机型通用），并为**小米 17 Pro 系列妙享背屏（904×572 / 976×596）**提供原生延伸入口。

## 核心定位

- **日常陪伴**：融合经典 QQ 宠物的真实离线时间养成循环（饱食、清洁、心情、健康、成长、打工、出游），常态极简、信息按需浮现。
- **决策终端**：将电脑端 AI Agent（T3 Code / Codex / Claude Code / 通用 Webhook）需要人工拍板的轻决策无缝同步到手机主屏与背屏，支持分级防误触（普通选择单击，高危操作长按 1s 确认或翻回主屏审完整 Diff）。
- **双路语音**：桌边优先调用 Mac 麦克风，离桌无缝切换 App 本机前台录音与 TTS；有待办自动转为决策回复，空闲自动转为逗宠或口头照料。
- **零外部中间件**：Android 主屏 App 内置 SQLite 与自有 `ContentProvider`，直接向背屏 MAML WebView 供数，不依赖第三方 `UriRoute`。

## 仓库结构

```text
pocket-pet/
├── docs/
│   ├── PRD.md                  # 产品需求与功能方案定稿
│   ├── ARCHITECTURE.md         # 系统架构、ContentProvider 与桥接协议
│   ├── TECH_STACK.md           # 全链路技术选型与工程基线（已锁定）
│   ├── DESIGN_SYSTEM.md        # 方向 A（温润极简）视觉与交互规范
│   └── ROADMAP.md              # 分阶段里程碑与验收标准
├── design/
│   ├── style-tile-a.html       # 方向 A 视觉定调基准稿（待迭代宠物形象）
│   └── research-comparison.html# 小米 17 Pro 背屏路线与开源项目调研存档
├── packages/
│   └── protocol/               # 跨端共享 TypeScript 契约（状态/决策/语音/校准）
└── apps/
    ├── mobile/                 # 主屏 App（Flutter Android + iOS + 极薄原生适配层）
    ├── rearscreen/             # 小米 17 Pro 妙享背屏 MAML + 本地 WebView 包（Rive）
    └── mac-bridge/             # Mac 端协同守护进程（Fastify + ws + Webhook/Hooks/MCP）
```

## 当前阶段

- **当前状态**：M0 立项与技术选型基线全部完成。视觉基调已锁定为「方向 A · 温润极简」，技术栈已锁定为 **Flutter（Android + iOS）+ Rive 状态机 + 双通道免 Root/Shizuku + OpenAI 兼容 LLM / 可插拔 STT**。
- **下一步（M1 启动）**：
  1. 宠物主体形象重新设计（物种、轮廓、磨砂微立体光影与 Rive 状态机拆解）；
  2. 初始化 Monorepo 基建（`pnpm workspace`、`packages/engine` 离线状态机与 Golden Tests、`apps/rearscreen` 1:1 模拟器、以及 `apps/mobile` Flutter 骨架）。
