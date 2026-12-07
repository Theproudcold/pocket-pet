# 技术选型与工程基线（Tech Stack）

> 本文档记录 Pocket Pet 全链路技术栈架构基线与当前落地状态。

## 1. 全链路技术栈总览

| 模块 | 当前已落地实现 | 规划/可选扩展 |
| :--- | :--- | :--- |
| **主屏 App（`apps/mobile`）** | **Flutter 3.38+（Dart）** + `sqflite`（WAL 模式 SQLite）+ `dart:io` HTTP/WS + 原生 `MethodChannel`（零多余重型三方依赖） | 后续按需评估引入 Riverpod / Drift / GoRouter |
| **Android 极薄原生层** | Kotlin：`PocketPetContentProvider` + `HardwareActionDispatcher` + `LinearHapticPlayer` + `LocalNotificationScheduler` + `RearScreenPackageExporter`（Shizuku AIDL 原位无损写入/自愈/备份还原 + MediaStore 兼容包导出） | 持续适配 HyperOS 后续系统更新 |
| **iOS 极薄原生层** | Swift：App Group 快照同步 + Keychain 安全存 Token + Deep Link（`pocketpet://`）+ `SFSpeechRecognizer` / `AVSpeechSynthesizer` + Taptic Engine | 新增 WidgetKit / Live Activities Extension Target |
| **宠物渲染与动画管线** | 主屏：7 态 3D 棚拍透明陶瓷主体 PNG + 动态五官 `CustomPainter` + 3D 配饰贴合；背屏：834 行轻量 SVG 矢量渲染器（`CeramicSvgPetRenderer`） | 已预留 `PetStateMachine` Inputs 契约与 `pnpm import:riv` 校验脚本，终稿 `pet.riv` 就绪后引入 `rive` / `@rive-app/canvas` |
| **小米背屏模块（`apps/rearscreen`）** | **TypeScript + Vite + `vite-plugin-singlefile`** + 原生 DOM/SVG；构建期自动切换 `entry-prod.ts`（零模拟器代码进入真机单文件包），开发期使用 `entry-sim.ts` 1:1 模拟器 | 真机 MAML WebView WASM 帧率与内存实测 |
| **小米手环模块（`apps/band`）** | TypeScript + Vite 桌面三机型 1:1 模拟器 + Xiaomi Vela `manifest.json` + ≤1.2 KB 精简投影 `projectBandSnapshot` | 接入 `xms-wearable-lib` Interconnect AAR 与 `.rpk` 侧载实测 |
| **Mac 协同桥接（`apps/mac-bridge`）** | **Node.js 22+ + TypeScript + Fastify + `ws`**；支持通用 Webhook、Claude Code Hooks、内置 stdio MCP Server、T3 Code 双向同步适配器（`T3_ACP_MCP_NODE`）与双路语音管线 | 真机跨局域网 / Tailscale 联调收口 |
| **Monorepo 与契约同步** | **pnpm workspace** + 标准 Flutter 工程 + **跨端 JSON Golden Tests**（`golden-cases.json`、`band-golden-cases.json`、`merge-golden-cases.json`、`log-sanitizer-cases.json`） | 保持零跨语言编译链，TS / Dart / Kotlin / Swift 核心状态机与日志脱敏 100% 一致 |

---

## 2. 主屏 App 与双端原生硬件层（`apps/mobile`）

### 2.1 Flutter 核心实现与依赖边界

> 当前工程严格保持零重型三方框架，仅使用轻量核心库与自有原生通道：

- **状态与页面组织**：原生 `StatefulWidget` + `ValueListenable` / 分域 Coordinator（无第三方全局状态框架开销）
- **本地存储**：`sqflite`（WAL 模式 SQLite，同时供 Android 原生 `ContentProvider` 同文件读取预序列化快照表）
- **导航与深链**：`Navigator` + 原生 Deep Link（`pocketpet://`）与自定义 Tab 容器
- **宠物渲染**：7 态 3D 棚拍透明陶瓷主体 PNG + 动态五官 `CustomPainter` + 3D 配饰贴合（预留 `PetStateMachine` Inputs 契约支持后续可选接入 `rive`）
- **网络通信**：Dart 标准库 `dart:io` `HttpClient` / `WebSocket`（配对轮询、实时长连接及指数退避重连，无重型拦截器依赖）
- **语音与播报**：自有 `NativeBridge` MethodChannel 直调原生系统能力（Android `RecognizerIntent` / `TextToSpeech`、iOS `SFSpeechRecognizer` / `AVSpeechSynthesizer`）
- **后续按需评估扩展**：`flutter_riverpod`、`drift`、`go_router`、`rive` 等仅作为后续规模扩张时的可选评估项，当前不阻塞任何主流程。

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

## 3. 宠物渲染主线与 Rive 可选状态机契约

- **默认主渲染线（已定稿）**：主屏采用 7 态 3D 棚拍透明陶瓷主体 PNG + 动态五官 `CustomPainter` + 3D 配饰贴合；背屏采用轻量 SVG 矢量渲染器（`CeramicSvgPetRenderer`），离线零 WASM 依赖且兼顾 AOD 低像素要求。
- **可选 Rive 扩展契约（`.riv`）**：为支持后续导入终稿 `pet.riv` 皮肤/动画扩展，`.riv` 资产须通过 `pnpm import:riv` 校验（RIVE 魔数、体积红线与符号校验）并遵循以下统一状态机接口；缺失或系统 WebView 受限时自动维持 3D 分层 / 矢量主线：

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
- **背屏渲染策略与自动降级**：`createRearPetRenderer` 默认以纯 SVG 矢量（`CeramicSvgPetRenderer`）稳定运行；存在合法 `pet.riv` 时异步探测并支持升级至 Rive Canvas，异常或关闭时自动回退至矢量主线。

---

## 4. 背屏前端与 1:1 模拟器（`apps/rearscreen`）

- **构建工具**：Vite + TypeScript + `vite-plugin-singlefile`（生产产物经 `entry-prod.ts` 打包为极简纯离线单文件 `index.html`，存在可选终稿 `pet.riv` 时随 MAML 打包自动打入）。
- **视图分层**：
  - 核心渲染层：无框架原生 DOM + CSS Glassmorphism + 轻量 SVG 矢量渲染器（`CeramicSvgPetRenderer`，可选扩展加载 Rive Canvas）；
  - 桥接适配层：抽象统一 `RearScreenBridge` 接口，真机注入 `MamlBridge`（对接 `window.maml` / `ContentProviderBinder`），桌面浏览器经 `entry-sim.ts` 注入 `SimulatorBridge`（支持双摄遮罩切换、安全区标尺、时间快进、直连本机 `mac-bridge` 演练决策推送与两段错位二次确认 / 4 秒自动复位调试）。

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
- **STT（三模式可插拔）**：
  - **内置离线引擎（默认，`local_sherpa`）**：移动端桌面/手机内置 `sherpa_onnx` FFI 推理引擎，按需从 ModelScope（国内优先）/ HuggingFace 下载 SenseVoice-Small int8（`2025-09-09`）模型并做流式 SHA-256 校验，支持本地目录导入与删除；Mac Bridge 保留本地 `mlx-whisper` / `whisper.cpp` 支持；
  - **自定义接口（`custom_openai`）**：支持任意 OpenAI 兼容 `POST {baseUrl}/audio/transcriptions` 接口（预置硅基流动 `FunAudioLLM/SenseVoiceSmall`、Groq、OpenAI、本地私网服务等），`stt_api_key` 独立存储于各端安全仓库，并支持一键连通性测试与连接 Mac Bridge 时自动下发同步；
  - **系统原生（`system_native`，可选兜底）**：保留 Android `RecognizerIntent` / iOS `SFSpeechRecognizer` 原生识别通道；
  - **统一采样链路**：Android（`AudioRecord`）、iOS/macOS（`AVAudioEngine`）、Windows（`waveInOpen`）统一输出 `16kHz / 单声道 / 16-bit PCM WAV` 供离线推理或自定义接口复用；背屏与手环端不直接录音。
- **TTS**：默认开启「办公静音仅字幕」，开启语音播报时 Mac 端支持系统 `say` / 云端 TTS，移动端由 `flutter_tts` 兜底。

---

## 7. 跨语言契约与测试策略

- **共享契约真相源**：[`packages/protocol/types.ts`](../packages/protocol/types.ts) 定义跨端数据结构，配套维护四份跨语言 Golden 契约（`golden-cases.json`、`band-golden-cases.json`、`merge-golden-cases.json`、`log-sanitizer-cases.json`）；
- **确定性 Golden 单测**：
  - 离线状态机（`golden-cases.json`）、手环精简投影（`band-golden-cases.json`）与跨端合并（`merge-golden-cases.json`）同时驱动 TypeScript（`vitest`）与 Dart（`flutter test`）单测，确保数值结算零偏差；
  - 日志脱敏契约（`log-sanitizer-cases.json`）统一驱动 TS（`vitest`）、Dart（`flutter test`）、Android Kotlin（`NativeFileLoggerTest`）与 macOS Swift（`check-sync-consistency.mjs` 编译实跑 `MacNativeLogger.swift`），杜绝四端正则漂移。
