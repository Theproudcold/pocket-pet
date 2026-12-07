# 更新日志（Changelog）

本项目遵循 [Keep a Changelog](https://keepachangelog.com/zh-CN/1.1.0/) 与 [语义化版本（SemVer）](https://semver.org/lang/zh-CN/) 规范。

## [0.6.0] - 2026-12-07

内置离线语音识别引擎、自定义 STT 接口全端落地与小米 17 Pro 背屏多槽位体验优化版本。

### 新增与优化
- **内置离线 STT 与四端 16kHz 统一采音**：
  - 移动端/桌面端引入 [`sherpa_onnx`](https://pub.dev/packages/sherpa_onnx) 端侧离线推理引擎（[`SherpaOnnxWorkerEngine`](./apps/mobile/lib/services/stt/sherpa_onnx_engine_io.dart)）与 [`IoSttModelManager`](./apps/mobile/lib/services/stt/stt_model_io.dart)，支持按需下载 SenseVoice-Small int8 模型（ModelScope 国内源优先 / HuggingFace 自动回退）、流式 SHA-256 校验、断点清理与本地目录导入；
  - 新增 [`WavAudioUtils`](./apps/mobile/lib/services/stt/wav_audio_utils.dart) 与 [`SttCoordinator`](./apps/mobile/lib/services/stt/stt_coordinator.dart)，统一执行全静音拦截、首尾静音裁剪与 `<|lang|><|emotion|>` 标签清洗；冷启动改为后台异步探测本地模型就绪态；
  - Android（[`NativeAudioRecorder.kt`](./apps/mobile/android/app/src/main/kotlin/com/pocketpet/pocket_pet_mobile/NativeAudioRecorder.kt)）、iOS / macOS（`AVAudioEngine` + `AVAudioConverter`）与 Windows（[`pocket_pet_bridge.cpp`](./apps/mobile/windows/runner/pocket_pet_bridge.cpp) Win32 `waveInOpen`）统一采集 `16kHz / Mono / 16-bit PCM WAV`。
- **自定义 OpenAI 兼容 STT 接口与密钥隔离**：
  - 设置页新增独立「语音识别」二级页（[`stt_settings_page.dart`](./apps/mobile/lib/screens/settings/stt_settings_page.dart)）与语音抽屉快捷交互（[`voice_overlay_sheet.dart`](./apps/mobile/lib/widgets/voice_overlay_sheet.dart)），支持「内置离线 / 自定义接口 / 系统原生」三模式切换及硅基流动、Groq、OpenAI、本机回环预设；
  - 独立 `stt_api_key` 仅存入各端原生安全凭据仓（[`PetRepository`](./apps/mobile/lib/storage/pet_repository.dart) / [`SecureSecretStore`](./apps/mobile/lib/services/secure_secret_store.dart)），禁止明文落盘与进备份包；
  - 桌面连接器（[`aiVoiceRoutes.ts`](./apps/mac-bridge/src/routes/aiVoiceRoutes.ts) / [`config.ts`](./apps/mac-bridge/src/config.ts)）新增 `GET / PATCH /v1/stt/config`、`POST /v1/stt/test` 与回环免 Key 支持，并与非同源 LLM 凭据严格隔离。
- **小米 17 Pro 背屏多槽位抽屉交互与特征识别收紧**：
  - [`rear_screen_settings_page.dart`](./apps/mobile/lib/screens/settings/rear_screen_settings_page.dart) 将多槽位列表收束为底部抽屉，并在 [`RearScreenZipBuilder.kt`](./apps/mobile/android/app/src/main/kotlin/com/pocketpet/pocket_pet_mobile/RearScreenZipBuilder.kt) 收紧槽位特征识别逻辑。

## [0.5.0] - 2026-12-05

跨端审批白名单闭环、全端零插件原生安全凭据仓与桌面连接器模块化治理版本（M14）。

### 新增与优化
- **审批白名单跨端闭环（M14-1）**：
  - 移动端 [`mac_bridge_setup_api.dart`](./apps/mobile/lib/services/mac_bridge/mac_bridge_setup_api.dart) 接通 `/v1/approval-rules` CRUD；
  - 新增前端前置安全守卫 [`approval_rule_guard.dart`](./apps/mobile/lib/services/mac_bridge/approval_rule_guard.dart) 与服务端严格对齐，阻断 `high`/`critical`、`choice` 类型、壳链式注入与敏感路径进入白名单；
  - 设置页新增「低/中危白名单减噪」管理卡与规则弹窗（[`approval_rules_section.dart`](./apps/mobile/lib/screens/settings/approval_rules_section.dart)），决策信箱（[`decision_inbox_sheet.dart`](./apps/mobile/lib/screens/decision_inbox_sheet.dart)）支持对安全低/中危命令一键「批准并加白」。
- **全端零插件原生安全凭据存储（M14-2）**：
  - 在统一 `MethodChannel`（`com.pocketpet/native_bridge`）实现 `readSecureSecret` / `writeSecureSecret` / `deleteSecureSecret`：iOS Keychain、macOS Keychain、Android Keystore AES-256-GCM（[`SecureVaultStore.kt`](./apps/mobile/android/app/src/main/kotlin/com/pocketpet/pocket_pet_mobile/SecureVaultStore.kt)）与 Windows Win32 DPAPI（[`pocket_pet_bridge.cpp`](./apps/mobile/windows/runner/pocket_pet_bridge.cpp)）；
  - Android 息屏直回（[`MainActivity.kt`](./apps/mobile/android/app/src/main/kotlin/com/pocketpet/pocket_pet_mobile/MainActivity.kt) / [`HardwareActionDispatcher.kt`](./apps/mobile/android/app/src/main/kotlin/com/pocketpet/pocket_pet_mobile/HardwareActionDispatcher.kt)）彻底移除 `SharedPreferences` 明文 `bearerToken`；
  - [`PetRepository`](./apps/mobile/lib/storage/pet_repository.dart) 接入 [`SecureSecretStore`](./apps/mobile/lib/services/secure_secret_store.dart)，对 `bearerToken` 与 `aiModelApiKey` 进行磁盘脱敏与历史明文自动迁移，并防止后续保存快照重泄明文。
- **桌面连接器控制中心类型化与模块治理（M14-3）**：
  - 将 `consoleHtml.ts` 拆离为独立静态前端 [`apps/mac-bridge/src/console/client/`](./apps/mac-bridge/src/console/client/)（独立 HTML/CSS/TS + [`tsconfig.console.json`](./apps/mac-bridge/tsconfig.console.json) + 确定性生成器 [`build-console.mjs`](./apps/mac-bridge/scripts/build-console.mjs)），并纳入 `check-sync-consistency.mjs` 产物一致性门禁；
  - 将 `server.ts` 与 `store.ts` 按职责拆解为 `routes/*` 与 `storage/*`，同时修复 `QueuedJsonFileWriter.flush()` 循环等待与多写器并发测试清理竞争。

## [0.4.0] - 2026-12-04

小米 17 Pro 背屏四模式样式与 3D 陶瓷渲染重构、Shizuku AIDL 原位写入及全链路脱敏排查系统版本（注：`v0.3.0` 标签此前因 CI 构建阶段遭遇 Maven Central 瞬时 `429` 限流未产出公开 Release，本版本完整包含 `0.3.0` 及以下全新能力）。

### 新增与优化
- **小米 17 Pro 妙享背屏体验重构（四模式样式、3D 陶瓷渲染与同构暗刻 AOD）**：
  - 跨端协议（[`types.ts`](./packages/protocol/types.ts) / [`models.dart`](./apps/mobile/lib/protocol/models.dart)）与背屏设置页（[`rear_screen_settings_page.dart`](./apps/mobile/lib/screens/settings/rear_screen_settings_page.dart)）新增 4 种背屏样式（`杂志留白 editorial` / `极简伴宠 zen` / `伴工看板 companion` / `翻页时钟 flip`）与主屏 1:1 实时预览；
  - [`petCanvas.ts`](./apps/rearscreen/src/petCanvas.ts) 升级为 7 组 3D 棚拍透明 WebP 主体 + 12 件 3D 微配饰 + 眼窝 AO 活体五官合成渲染；
  - [`aodArt.ts`](./apps/rearscreen/src/stage/aodArt.ts) 新增与亮屏同构视口的黑瓷金线暗刻 AOD 细线稿，严守零位图与 `< 8%` 低亮像素防烧屏红线。
- **背屏 Shizuku AIDL 原位写入与槽位自愈**：
  - 新增 [`IRearScreenFileService.aidl`](./apps/mobile/android/app/src/main/aidl/com/pocketpet/pocket_pet_mobile/shizuku/IRearScreenFileService.aidl)、[`RearScreenShizukuService.kt`](./apps/mobile/android/app/src/main/kotlin/com/pocketpet/pocket_pet_mobile/shizuku/RearScreenShizukuService.kt) 与纯 JVM 包构建器 [`RearScreenZipBuilder.kt`](./apps/mobile/android/app/src/main/kotlin/com/pocketpet/pocket_pet_mobile/RearScreenZipBuilder.kt)，支持 AI 壁纸槽位探测、无损原位合并写入、损坏槽位自愈修复、原始壁纸备份还原与兼容手动导出兜底。
- **全链路脱敏运行日志与问题排查导出系统**：
  - Flutter（[`app_logger.dart`](./apps/mobile/lib/services/app_logger.dart) / [`diagnostic_bundle_service.dart`](./apps/mobile/lib/services/diagnostic_bundle_service.dart)）、Android（[`NativeFileLogger.kt`](./apps/mobile/android/app/src/main/kotlin/com/pocketpet/pocket_pet_mobile/NativeFileLogger.kt) / [`DiagnosticLogExporter.kt`](./apps/mobile/android/app/src/main/kotlin/com/pocketpet/pocket_pet_mobile/DiagnosticLogExporter.kt)）、macOS / iOS（`AppDelegate.swift`）、Windows（`pocket_pet_bridge.cpp`）及桌面连接器（[`logger.ts`](./apps/mac-bridge/src/logger.ts)、`/v1/logs`、Web 控制台）统一落地滚动脱敏日志与一键导出排查包，严格屏蔽 Bearer Token 与 API Key 明文。
- **核心架构减熵拆分与跨端确定性防线（M12-1）**：
  - 按职责域拆分 Flutter 主入口（`living_room/*`）、`PetStageView`、`MacBridgeClient`、`NativeBridge` 及 macOS 宿主（`AppDelegate.swift` 拆分为 6 个独立 Swift 模块并完成 Xcode 工程注册）；
  - 新增四端统一日志脱敏 Golden 契约 [`packages/protocol/log-sanitizer-cases.json`](./packages/protocol/log-sanitizer-cases.json)，并在 [`scripts/check-sync-consistency.mjs`](./scripts/check-sync-consistency.mjs) 落地多端版本号单一真相源、Xcode Swift 源码完备性与 `MacNativeLogger.swift` 编译期 Golden 门禁。
- **发版流水线加固**：
  - [`.github/workflows/release.yml`](./.github/workflows/release.yml) 为 Android Release APK 构建增加 Maven Central 瞬时 `429` 限流自动重试保护。

## [0.3.0] - 2026-12-01

Windows 二期宿主拉齐与 AI 协同深度提效版本。

### 新增与优化
- **Windows 原生宿主二期与 DirectShow 自动枚举（M12-2）**：
  - [`apps/mobile/windows/runner`](./apps/mobile/windows/runner/pocket_pet_bridge.cpp) 补齐 Win32 系统托盘常驻与关闭截留、单实例互斥锁唤醒、`NIF_INFO` 原生通知与定时提醒、无边框透明置顶迷你桌宠（60fps 拖拽 / 30Hz 悬停与视线追踪 / 右键快捷菜单）及瓷白圆角桌面图层保护；
  - [`MacMicRecorder`](./apps/mac-bridge/src/voice/micRecorder.ts) 在 Windows 下新增 DirectShow 真实音频设备动态枚举（支持 `POCKET_PET_WIN_AUDIO_DEVICE` 覆盖）。
- **AI 协同深度提效（M13）**：
  - **待办队列持久化**：未决审批自动落盘至 `0600` 权限 `pending-decisions.json`，连接器重启自动恢复未过期队列并保持 `409` 防重放；
  - **低/中危审批白名单减噪**：新增 [`approvalRules.ts`](./apps/mac-bridge/src/approvalRules.ts) 与 `/v1/approval-rules` CRUD 及控制台配置卡，硬件级禁止 `high` / `critical`、壳链式注入与路径越界进入白名单；
  - **伴工复盘与任务卡片**：新增 [`companionStats.ts`](./apps/mac-bridge/src/companionStats.ts) 与 `GET /v1/companion/summary`，Web 控制中心与 Flutter 成长档案同步展示按日与按 Agent 聚合的伴工专注时长及近期任务记录；
  - **多 Agent 运行态自动感知**：新增通用 [`agent-notify-hook.mjs`](./apps/mac-bridge/bin/agent-notify-hook.mjs) 与 `POST /v1/hooks/agent-notify`，升级 Codex CLI `config.toml` 与 Cursor `hooks.json` 安全合并并纳入自包含构建包。
- **CI 修复**：补齐 Android 单元测试前的 Gradle Wrapper 生成，确保多端 CI 门禁稳定通过。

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
