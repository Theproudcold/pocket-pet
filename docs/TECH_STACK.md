# 技术选型与工程基线（Tech Stack）

> 本文档为 Pocket Pet 全链路技术栈定案，作为 M1~M3 工程落地、资产交付与跨端接口实现的唯一基准。

## 1. 全链路技术栈总览

| 模块 | 选定技术栈 | 核心定位与选型依据 |
| :--- | :--- | :--- |
| **主屏 App（`apps/mobile`）** | **Flutter 3.38+（Dart）** + Riverpod + Drift（SQLite）+ GoRouter | 同步交付 Android + iOS；Impeller 自绘引擎确保方向 A 温润极简的微立体光影、毛玻璃与物理弹簧手感在双端像素一致 |
| **Android 极薄原生层** | Kotlin（~300 行）+ `ContentProvider` + `ForegroundService` + **Shizuku API** | 专职背屏直读快照、动作入队与轻 HTTP 回调（不冷启 Flutter Engine）、离桌前台录音保活与背屏免 Root 一键写入 |
| **iOS 极薄原生层** | Swift（~200 行）+ **WidgetKit** + **Live Activities（灵动岛）** + `AVAudioSession` | 与小米 17 Pro 背屏对应的 iOS 原生硬件延伸入口，展示宠物伴工态与待决策提醒，轻点直达主屏 App 拍板 |
| **宠物渲染与动画管线** | **Rive 状态机（`.riv`）**（Flutter `rive` + 背屏 `@rive-app/canvas`） | 体积小、内置交互状态机与平滑混合，主屏与背屏共用同一份 `.riv` 资产；M2 真机验证背屏 WASM，并保留导出 WebP/APNG 序列帧降级兜底 |
| **小米背屏模块（`apps/rearscreen`）** | **TypeScript + Vite + `vite-plugin-singlefile`** + 原生 DOM/Canvas | 零重型前端框架（不上 React/Vue），打成单文件内联包，最大化降低背屏受限 WebView 的冷启耗时与内存占用 |
| **Mac 协同桥接（`apps/mac-bridge`）** | **Node.js 22+ + TypeScript + Fastify + `ws`** | 直接复用 `packages/protocol` 契约，零类型转换；集成本地 Webhook、Claude Code Hooks 与轻量 MCP Server |
| **双路语音与对话大脑** | **OpenAI 兼容 LLM** + 可切换 STT（默认先配云端 API，预留本地 `mlx-whisper`）+ `flutter_tts` / 系统 `say` | 不绑定单一模型厂商，Structured Outputs 统一完成意图分流；默认遵守「办公静音仅字幕」 |
| **Monorepo 与契约同步** | **pnpm workspace**（TS 模块）+ 标准 Flutter 工程（`apps/mobile`）+ **JSON Golden Tests** | 用统一 JSON 测试集校验 TS（模拟器）与 Dart（真机主引擎）的离线时间戳结算 100% 一致，拒绝过度引入 KMP/WASM 跨语言编译链 |

---

## 2. 主屏 App 与双端原生硬件层（`apps/mobile`）

### 2.1 Flutter 核心依赖规划

- **状态管理**：`flutter_riverpod`（无 Context 依赖、易于分层测试养宠引擎与网络状态）
- **本地存储**：`drift` + `sqlite3_flutter_libs`（强类型 SQLite，同时供 Android 原生 `ContentProvider` 同文件读取快照表）
- **路由导航**：`go_router`（支持深度链接：从小米背屏或 iOS 灵动岛轻点直接跳到指定 `decisionId` 审批详情页）
- **宠物渲染**：`rive`（官方 Flutter Runtime，驱动 `.riv` 状态机）
- **网络通信**：`dio`（HTTP 配对/拉取）+ `web_socket_channel`（与 `mac-bridge` 长连接及指数退避重连）
- **语音与播报**：`record`（前台录音）+ `flutter_tts`（离桌 TTS 兜底）

### 2.2 解决 Flutter 与小米背屏的「单真相源」架构

为避免背屏触控每次冷启 Flutter Engine 造成卡顿和耗电，Android 端采用 **SQLite 快照表 + 动作出队表** 的极薄原生桥接模式：

1. **常态读数（零引擎唤醒）**：Flutter 每次状态变更时，将最新 `PocketPetSnapshot` 序列化写入 SQLite 的 `rearscreen_snapshot` 单行记录并调用 `ContentResolver.notifyChange()`；小米背屏 MAML 通过 `content://com.pocketpet.provider/state` 毫秒级直读，全程不拉起 Flutter UI。
2. **背屏触控提交（极速响应 + 异步回执）**：
   - 养宠轻交互（抚摸、喂食、清理）：Kotlin `ContentProvider` 将动作写入 `pending_rearscreen_actions` 表并做轻量乐观快照更新，下一次 App 唤醒或后台 Worker 执行完整 `settleState` 结算对齐；
   - 决策拍板（批准/拒绝/多选）：Kotlin 原生层在落盘的同时，直接用轻量化 `HttpURLConnection` / `OkHttp` 向 `mac-bridge` 发送携带 `Bearer Token` 的幂等回执，确保手机息屏反扣桌面时 1 秒内回传电脑端。

### 2.3 小米 17 Pro 背屏免 Root 双通道部署

针对 Android 11+ 对 `Android/data/com.android.thememanager/...` 的分区存储限制，采用双通道兼容方案：

- **默认兜底通道（零特殊权限）**：主屏 App 根据机型校准参数动态生成定制 `manifest.xml` 与内联 WebView 静态资源包，导出至公共目录 `Download/PocketPet/rearscreen/`，内置 3 步图文引导由用户覆盖至系统 AI 壁纸目录；
- **Shizuku 自动通道（免 Root 一键写入）**：集成 Shizuku SDK；当检测到设备已授权 Shizuku（无线调试一次激活）时，主屏 App 解锁「一键部署并刷新背屏」按钮，全自动覆写目标 MAML 目录。

### 2.4 iOS 原生延伸入口（Swift）

- **WidgetKit 桌面小组件**：展示宠物最新表情快照、陪伴时长与待办数；
- **Live Activities + 灵动岛**：连上 `mac-bridge` 且有 Agent 运行或待决策任务时，在锁屏与灵动岛实时展示紧凑进度与待办徽标，轻点经 Deep Link 直达主屏 App 审阅 Diff 并拍板。

---

## 3. 宠物渲染与 Rive 状态机契约

为保证后续重新设计宠物形象时「设计产出」与「双端代码」无缝衔接，Rive 源文件（`pet.riv`）必须遵循以下统一状态机接口：

- **Artboard 命名**：`PetStage`（支持透明背景，适配主屏 `#F7F6F2` 瓷白与背屏 `#000000` 纯黑两种极端底色）
- **State Machine 命名**：`PetStateMachine`
- **标准 Inputs 契约**：
  - `mood`（Number，0~8，严格映射 `PetMoodExpression`：`idle / happy / hungry / sleepy / sick / working / waiting_decision / listening / speaking`）
  - `stage`（Number，0~3，映射 `PetStage`：`egg / baby / teen / adult`）
  - `isDarkCanvas`（Boolean，切换主屏暖调环境反光 vs 背屏纯黑边缘轮廓微光，保证黑底不隐身）
  - `isAod`（Boolean，切换至 AOD 极细单色睡姿线稿，总亮像素 `< 8%`）
  - `tapTrigger`（Trigger，轻触抚摸/连戳回弹）
  - `feedTrigger`（Trigger，喂食咀嚼与满足反馈）
  - `lookX` / `lookY`（Number，-100 ~ 100，视线轻微跟随触点或决策卡片方向）
- **背屏真机兜底预案**：M2 阶段将第一时间在小米 17 Pro 真机实测背屏 MAML WebView 加载 `@rive-app/canvas`（WASM）的帧率与内存占用；若系统背屏 WebView 限制 WASM 执行，则从同一份 `.riv` 工程通过脚本导出轻量化 WebP 序列帧 + CSS 呼吸/弹性形变层作为背屏自动降级渲染器，主屏与桌面模拟器仍保持完整 Rive 实时渲染。

---

## 4. 背屏前端与 1:1 模拟器（`apps/rearscreen`）

- **构建工具**：Vite + TypeScript + `vite-plugin-singlefile`（生产产物打包为极简 `index.html` + 独立 `pet.riv` 资产，供 MAML `manifest.xml` 离线加载）。
- **视图分层**：
  - 核心渲染层：无框架原生 DOM + CSS Glassmorphism + Rive Canvas；
  - 桥接适配层：抽象统一 `RearScreenBridge` 接口，真机注入 `MamlBridge`（对接 `window.maml` / `ContentProviderBinder`），桌面浏览器注入 `SimulatorBridge`（支持双摄遮罩切换、安全区标尺、时间快进、模拟决策推送与长按 1s 防误触调试）。

---

## 5. Mac 协同桥接与 Agent 接入（`apps/mac-bridge`）

- **服务框架**：Node.js 22+ / TypeScript / Fastify / `ws`。
- **安全与配对**：
  - 仅监听局域网或 Tailscale 私网地址，不暴露公网；
  - 首次启动生成高强度随机 `Bearer Token` 并输出配对二维码（包含 `lanUrl`、`tailscaleUrl`、`token`），主屏 App 扫码后持久化于系统安全存储（Android Keystore / iOS Keychain）。
- **三合一 Agent 接入架构**：
  1. **通用 HTTP Webhook**：`POST /v1/decisions`（创建待决策任务，支持长轮询或回调 URL）与 `POST /v1/agent-status`（同步伴工状态）；
  2. **Claude Code Hooks 适配器**：提供标准 Hook 脚本对接 `PreToolUse` / `Notification` / `Stop`；
  3. **内置轻量 MCP Server**：暴露 `report_agent_status` 与 `request_human_decision` 工具，直接兼容 T3 Code、Codex 与 Claude Code。

---

## 6. 双路语音与 AI 对话大脑

- **LLM 接入（OpenAI 兼容层）**：
  - 配置文件支持任意 OpenAI 兼容服务（DeepSeek / Gemini / OpenAI / 本地 Ollama 等），密钥仅保存于本机安全存储或环境变量，禁止硬编码；
  - 通过 Structured Outputs（JSON Schema）将转写文本一次性分流为两类结构化指令：
    - 存在 `pendingDecisions` 时：`{ intent: "decision", action: "approve" | "deny" | "select" | "note", optionId?, note? }`；
    - 无待办任务时：`{ intent: "pet", action?: "feed" | "clean" | "work" | "chat", replyText }`。
- **STT（可插拔 Provider）**：
  - 默认优先对接云端兼容 Whisper/ASR 接口跑通（对中英代码术语混说准确率最高）；
  - Mac 端同步预留 `mlx-whisper` / `whisper.cpp` 本地离线 Provider 实现，用户在设置中一键切换；
  - 手机离桌无网或未配云端 Key 时降级到系统原生语音识别。
- **TTS**：默认开启「办公静音仅字幕」，开启语音播报时 Mac 端支持系统 `say` / 云端 TTS，移动端由 `flutter_tts` 兜底。

---

## 7. 跨语言契约与测试策略

- **共享契约真相源**：[`packages/protocol/types.ts`](../packages/protocol/types.ts) 定义跨端数据结构，配套导出 `schema.json` 与 `golden-cases.json`；
- **纯函数离线状态机测试**：`settleState(state, nowMs)` 逻辑精简且确定性高，通过同一份 `golden-cases.json`（覆盖离线 1 小时、12 小时、48 小时虚弱保护、打工结算、生病衰减等边界用例）同时驱动 TypeScript（`vitest`）与 Dart（`flutter test`）单测，确保多端数值结算零偏差。
