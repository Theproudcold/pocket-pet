# 里程碑与实施路线图

## M0 · 项目立项与基线确立（已完成）
- [x] 完成小米 17 Pro 妙享背屏技术路线与开源项目调研
- [x] 确立「主屏 App 为主体 + 小米 17 Pro 背屏 / iOS 灵动岛为原生延伸入口」产品形态
- [x] 锁定「方向 A · 温润极简」视觉基调与零外部中间件架构
- [x] 锁定全链路技术栈（Flutter 跨 Android/iOS + Rive 状态机 + 双通道免 Root/Shizuku + OpenAI 兼容 LLM / 可插拔 STT），详见 [`docs/TECH_STACK.md`](./TECH_STACK.md)
- [x] 建立项目仓库、核心文档与跨端共享协议（`packages/protocol`）

## M1 · 宠物形象定稿与可交互双端模拟器
- [x] 定稿原创宠物角色「釉丸」（详见 [`design/pet-concepts/youwan-rive-spec.md`](../design/pet-concepts/youwan-rive-spec.md)；7 态 3D 陶瓷分层主渲染线与背屏矢量主线已于 M4/M6 落地，终稿 `.riv` 降级为可选皮肤/动画扩展，通过 `pnpm import:riv` 接入）
- [x] 完成 `apps/rearscreen` 桌面 1:1 背屏调试模拟器（含双摄遮罩、安全区标尺、时间快进、触摸手势、Rive Inputs 驱动与长按 1s 防误触）
- [x] 跑通纯函数离线时间戳养宠状态机（`packages/engine` TS + `apps/mobile` Dart）与跨语言 JSON Golden Tests
- [x] 补齐方向 A 完整双端高保真界面（主屏客厅/商场/决策中心/设备联动校准/语音字幕 + 背屏常态/工作/审批/多选/语音/AOD）

## M2 · Flutter 双端主屏 App 与硬件延伸真机联调
- [x] 初始化 `apps/mobile` Flutter（Android + iOS）工程骨架、共享 `pocket_pet.db`（WAL 模式 SQLite）持久化与 App 生命周期离线动作合并
- [x] 实现 Android 极薄原生层：零引擎唤醒的 `ContentProvider`（`content://com.pocketpet.provider/*`）、线性马达波形驱动与背屏 MAML 双通道导出（Download 引导 + Shizuku 检测写入），已通过 Android Debug APK 完整编译验证
- [x] 实现 iOS 极薄原生层：App Group 快照同步、WidgetKit/Live Activities（灵动岛）共享契约、Deep Link 与 Taptic Engine 触觉桥接
- [x] 小米 17 Pro 真机实测：免 Root 替换上屏、背屏渲染与触控热区、息屏恢复及状态回流已跑通（iPhone 灵动岛真机联调待后续 Xcode 挂载后验收）

## M3 · Mac 协同桥接、AI 决策中心与双路语音
- [x] 实现 `apps/mac-bridge`（Fastify + `ws` + 私网隔离与 Bearer Token 二维码配对 + 通用 Webhook / Claude Code Hooks / 内置轻量 MCP Server）
- [x] 打通主屏 App、小米背屏原生息屏直回通道与 `mac-bridge` 的双向审批/多选决策闭环（含高危防误触与 `critical` 背屏拦截红线、幂等防重放、主屏完整 Diff 查看与归档）
- [x] 接入双路语音与 OpenAI 兼容 LLM 意图分流（支持云端 Whisper API 与 Mac 本地 `mlx-whisper` 一键切换、办公静音仅字幕优先、离线安全规则兜底与高危防绕过）
- [ ] 真机跨局域网 / Tailscale 联调与本机实采音频（Mac 麦 / 手机前台录音 + `flutter_tts` 外放）端到端实测

## M4 · 养宠深化、实采语音闭环、Mac 协同增强与 Rive 渲染管线
- [x] **M4-1 养宠内容深化**：出游明信片相册（TS/Dart 双端离线确定性签发 + 跨语言 Golden Tests + 成长档案相册展示）、商场明信片进度联动、日常轻成就徽章
- [x] **M4-2 端到端语音与配对闭环**：Mac 端实时录音采音（`MacMicRecorder` 自动探测 `sox`/`ffmpeg` + `POST /v1/voice/capture-mac` + `GET /v1/voice/capabilities`）、移动端原生 TTS 播报桥接（Android `TextToSpeech` + iOS `AVSpeechSynthesizer`）与语音抽屉 Mac 麦一键实采
- [x] **M4-3 Mac 协同体验增强**：Claude Code Hooks & MCP Server 一键安装/安全合并与环境自检 CLI（`pocket-pet-bridge setup [--write-claude] [--doctor]`）、多 Agent 活跃列表与决策历史本地落盘持久化（`GET /v1/decisions/history`）
- [x] **M4-4 Rive 渲染管线与背屏降级适配**：双端 Rive `PetStateMachine` 标准 Inputs 契约抽象（`PetRiveInputs` + `RearPetRenderer`）、背屏 WASM 探测与 `.riv` 异常自动降级陶瓷矢量渲染器
- [x] **M4 真机与资产收尾（主渲染线定稿）**：正式确立「7 态 3D 陶瓷分层 + 背屏矢量」为默认主渲染线，终稿 `.riv` 作为可选皮肤/动画扩展不再阻塞发版；小米 17 Pro 背屏真机日常主链路已跑通（iPhone 真机实采与 Tailscale 专项待后续收口）

## M5 · 离桌语音直采、多 Agent 协同透视、背屏实战联调与存档主权
- [x] **M5-1 离桌本机语音直采与历史时间轴**：Android 原生 `RecognizerIntent` 与 iOS `SFSpeechRecognizer` 零插件本机语音直采通道（`NativeBridge.capturePhoneVoice`）、主屏语音抽屉双路采音（Mac 麦 / 本机麦）与持久化「历史语音时间轴」
- [x] **M5-2 多 Agent 实时透视与跨端决策闭环**：`mac-bridge` `GET /v1/agents` 与 WS `bridge.state` / `agent.status` 广播多 Agent 活跃清单，主屏信箱展示多 Agent 伴工卡片、自动合并 Mac 端历史归档（含来源设备标识）并支持附注一句给 Agent（`voiceNote`）拍板
- [x] **M5-3 背屏单击语音闭环与桌面真实桥接联调**：小米背屏照料栏接入单击「语音」触发（`ContentProvider` 轻 HTTP 直调 `POST /v1/voice/capture-mac`，严禁背屏调浏览器麦克风与原地长按）、桌面 1:1 背屏模拟器支持粘贴配对码直连本机 `mac-bridge` 实时演练审批与语音字幕、监视面板展示渲染后端与 WASM 探测状态
- [x] **M5-4 宠物存档主权与陪伴总览**：纯函数 `PetBackupCodec`（JSON 备份导出自动剥离 Token/密钥、导入严格结构校验与数值钳位并经 `settleState` 归一化）、设置页存档复制/恢复入口与成长档案「陪伴与伴工总览」统计卡
- [ ] **M5 真机专项实测**：在小米 17 Pro / iPhone 真机实测背屏单击触发 Mac 麦收音、本机离桌语音识别与跨设备存档导入迁移

## M6 · 安全存储加固、可观测诊断与运维工具链
- [x] **M6-1 Mac 桥接热持久化、Token 安全轮换与可观测诊断**：`PATCH /v1/voice/config` 自动热落盘 `0600` 配置文件；新增 `POST /v1/pairing/rotate` 与 `rotate-token` CLI 一键轮换凭据并强制踢出旧 WS 会话；新增 `GET /v1/diagnostics`（零凭据泄露运行态体检）与 `smoke` CLI 端到端安全冒烟命令
- [x] **M6-2 iOS Keychain、Deep Link 扫码配对与灵动岛摘要预提取**：iOS `AppDelegate.swift` 将 `Bearer Token` 迁入系统 Keychain（移除明文 `UserDefaults`），补齐 `application(_:open:options:)` 与冷启动 `pocketpet://` Deep Link 扫码直达，并为 WidgetKit / Live Activities 预写精简 `widget_summary_json`
- [x] **M6-3 移动端离线语音规则对齐、剪贴板快捷配对与诊断看板**：修复 Dart 侧 `routeVoiceLocally()` 与 Mac 端规则差异（补齐学习/出游口令及多选按序号/名称精确选型），配对弹窗新增一键剪贴板粘贴解析，设置页接入「桥接运行诊断」一键自检面板
- [x] **M6-4 Android 原生告警清零与导出路径一致化**：清零 `PocketPetContentProvider.kt` KT-71420 intersection type 编译警告，`RearScreenPackageExporter.kt` 同步输出 `DEPLOY_STEPS.txt` 上屏指引并统一 `rearscreen.zip` 路径反馈
- [x] **M6-5 终稿 `pet.riv` 一键导入与双端自动加载/降级管线**：新增 `scripts/import-riv-asset.mjs`（`pnpm import:riv` 校验 RIVE 魔数、体积红线与 `PetStage`/`PetStateMachine` 契约符号并同步双端）、背屏接入 `createRearPetRenderer` 异步升级 + 强制矢量降级对比开关、MAML 打包器（`deploy-rearscreen.py` 与 `RearScreenPackageExporter.kt`）自动打入可选 `web/pet.riv`、主屏设置页展示 Rive 资产就绪态
- [x] **M6-6 釉丸 3D 棚拍陶瓷主体分层实体化（7 态全覆盖）**：依据 `youwan-rive-spec.md` 完成 7 组无脸 3D 磨砂陶瓷雕塑分件（雏蛋 / 雏雀 / 少年 / 素釉晨雀 / 墨窑守夜枭雀 / 金缮晴冠雀 / 云团静眠雀）512px 透明底裁切（`scripts/build-pet-3d-sprites.py` → `apps/mobile/assets/pet/body_*.png`），主屏 `PetStageView` 与 `PromotionCeremonyOverlay` 升级为「3D 陶瓷主体 + 眼窝 AO 活体动态五官（9 表情/眨眼/视线视差）+ 3D 配饰精准贴合」，瓷白与纯黑双画布零白边且缺失时自动降级矢量
- [x] **M6-7 主屏全链路体验深化**：成长档案接入 4 条窑变路径 3D 实体缩略图与零存档污染「3D 试妆工坊」（`PetStudioPreviewSheet`，7 态 × 6 表情 × 瓷白/纯黑双画布 × 6 件 3D 配饰自由试穿）；商场入口升级 3D 当前形态缩略图并补齐外出日程纯时间戳倒计时与进度条；设置页新增 iOS 灵动岛实时可视化预览胶囊；决策信箱补齐高频快捷附注芯片与归档筛选胶囊
- [x] **M6 阶段收口（渲染主线与真机主链路）**：小米 17 Pro 妙享背屏已真机跑通；默认主渲染线锁定「3D 陶瓷分层 + 背屏矢量」，可选终稿 `pet.riv` 导入（`pnpm import:riv`）保留为后续扩展；iPhone 真机灵动岛与 Keychain 联调待 iOS 挂载后验收

## M7 · 小米手环腕上适配（L0 全系提醒 + Vela 快应用双向交互）
> 完整设计方案见 [`docs/XIAOMI_BAND_DESIGN.md`](./XIAOMI_BAND_DESIGN.md)（按阶段推进，不阻塞 M6 真机收口）。

- [x] **M7-1 L0 全系手环腕上提醒增强**：优化 `NotificationPlanner` 窄屏首屏紧凑文案，确认穿戴通知镜像不被 `setLocalOnly` 拦截，在主屏设备联动页增加小米运动健康检测与 2 步转发引导（Android + iOS 全代际手环立即可用）
- [x] **M7-2 跨端协议扩展与原生动作分发器复用**：`packages/protocol` / Dart / `mac-bridge` 同步扩展 `resolvedFrom: 'band'` 及 `critical` 三重拦截；实现 `projectBandSnapshot` 纯函数与跨语言 JSON Golden Tests，落盘预序列化 `band_snapshot_lite_json`；从 `PocketPetContentProvider.kt` 抽取共享 `HardwareActionDispatcher.kt`
- [x] **M7-3 `apps/band` Vela 快应用与三机型桌面 1:1 模拟器**：搭建 `apps/band`（`BandBridge` 抽象、默认小米手环 9 `192×490` 与 10 / 9 Pro 断点 UI、完整 VelaJS 4 页快应用源码 `apps/band/vela/src/{app.ux,common/bandStore.js,pages/*}`、10 张 `144×144` 轻量化 3D 陶瓷表情静帧导出脚本 `scripts/export-band-sprites.py`、高危两段错位 4s 复位确认与桌面模拟器直连本机 `mac-bridge` 实时联调）
- [x] **M7-4 Android `XiaomiBandBridge`（Interconnect）与同源签名工具链**：以可选 AAR 隔离方式接入 `xms-wearable-lib`（`BandTransport` / `XmsInterconnectTransport` / `StubBandTransport` + `BandPacketProcessor` 报文幂等与极高危拦截 + `XiaomiBandBridge` 零引擎唤醒协调，无 AAR 自动降级不阻塞常规构建），补齐本地同源签名导出脚本（`scripts/sync-band-signing.sh` 严格 `.gitignore` 校验）、打包契约自检工具（`scripts/check-band-package.mjs`）与主屏 `.rpk`/AstroBox 侧载指引导出及互联状态面板
- [ ] **M7-5 小米手环 9 真机实测收口**：已完成小米 17 Pro + 小米手环 9 的 L0 零侧载高优腕上震动提醒（确立为默认主力模式，永不掉小米运动健康绑定）、官方 `xms-wearable-lib_1.4_release.aar` 真机集成与 `NodeApi`/`AuthApi`/`MessageApi` 握手联调、同源签名 `.rpk` 编译（`v0.1.1`，已修复 `connect.send` 对象载荷、跨页 Store、15s 推送去重与 `192×490` 胶囊屏遮挡）；可选进阶 L1 `.rpk` 待以「强行停止小米运动健康 + AuthKey 无损覆盖」完成 `v0.1.1` 手环端双向操作与息屏直回 Mac 终验

## M8 · iOS 灵动岛完整扩展与多 Agent 生态一键接入
- [x] **M8-1 iOS WidgetKit 与灵动岛完整 SwiftUI 扩展**：在 `apps/mobile/ios/Shared/` 补齐 `PocketPetWidgetSummary.swift`（App Group `widget_summary_json` 读取与 Deep Link 路由）与 `PocketPetLiveActivityWidget.swift`（方向 A 极简桌面小组件 `systemSmall`/`systemMedium` + iOS 16.2+ 灵动岛 `ActivityConfiguration` + 3 步 Xcode 挂载文档），通过 `swiftc -parse` 语法校验
- [x] **M8-2 多 Agent 生态一键配置器扩展**：`apps/mac-bridge` `setup` 子命令扩展支持 Codex CLI（`--write-codex`，幂等合并 `~/.codex/config.toml`）、Cursor（`--write-cursor`，安全合并 `~/.cursor/mcp.json`）与全量写入（`--write-all`），`--doctor` 自动检测三端接入态，零明文 Token 泄露且全量覆盖单元测试
- [x] **M8-3 MCP 决策查询/静默消单与手机端自检联动**：`apps/mac-bridge` 补齐 `DELETE /v1/decisions/:id`、MCP `get_decision_status` / `dismiss_decision` 双后端工具并在 `GET /v1/diagnostics` 输出只读 `agentIntegrations`；移动端 `MacBridgeDiagnostics` 与「Mac 协同」一键自检卡片同步展示已接入 Agent 生态

## M9 · 决策全生命周期管理、远程密钥轮换与 Mac 开机自启守护
- [x] **M9-1 Mac 桥接 `launchd` 开机常驻守护服务**：新增 `apps/mac-bridge/src/launchd.ts` 与 CLI `service install|uninstall|status` 子命令，安全生成零明文密钥的 `com.pocketpet.mac-bridge.plist` 并接管日志与 `launchctl` 生命周期
- [x] **M9-2 移动端待办静默撤单与过期倒计时**：`MacBridgeClient.dismissDecision` 接通 `DELETE /v1/decisions/:id`，决策信箱卡片展示纯时间戳剩余有效期标签并支持一键安全忽略（同步清除背屏与手环待办，不误批且不刷金币）
- [x] **M9-3 移动端一键远程轮换 Mac 密钥**：`MacBridgeClient.rotateBearerToken` 接通 `POST /v1/pairing/rotate`，「Mac 协同 -> 连接管理」支持二次确认轮换密钥并自动写入 Keychain/安全存储无缝重连
- [x] **M9-4 客厅按需状态与窑变倾向微抽屉**：轻触客厅状态轻语呼出 `PetStatusDetailSheet`（展示四维进度条、当前外出日程倒计时与召回、以及当前行为权重指向的成年窑变倾向），常态客厅保持零视觉负担
- [x] **M9-5 方向 A 温润窑瓷音效系统（跨端零重型依赖）**：编写 [`docs/SOUND_DESIGN.md`](./SOUND_DESIGN.md) 与交互试听展板 [`design/sound-lab.html`](../design/sound-lab.html)；通过 `scripts/build-sound-assets.py`（`pnpm build:sounds`）确定性合成 19 组五声白瓷/暖琥珀陶铃 WAV（共 420.7 KB，峰值 -6 dBFS）；主屏落地 `SoundDirector` + Android `CeramicSoundPlayer`（`SoundPool`）+ iOS `AVAudioPlayer`（`.ambient` 遵循静音开关与混音）及设置二级页「音效反馈」试听台；背屏模拟器新增纯 Web Audio API 物理模态合成器（零资产内联、MAML 真机默认静音）

## M10 · Flutter macOS 桌面版与全平台可视化桌面连接器
- [x] **M10-1 桌面连接器内置方向 A Web 控制中心与管理 API**：`apps/mac-bridge` 新增零框架静态控制中心（`GET /`、`/console`、受 `LOOPBACK_ONLY` 严格守卫的 `/v1/local-session` 与矢量 SVG 二维码 `/v1/pairing/qr.svg`）、脱敏结构化日志环（`GET/DELETE /v1/logs` + WS `bridge.log`）以及桌面端直接审批（高危 1s 长按蓄力 / 极高危二次确认 / 忽略撤单）与语音调试面板
- [x] **M10-2 跨平台桌面连接器与 8 大 AI 生态一键接入**：扩展 `setup.ts` 与 `GET /v1/integrations` / `POST /v1/integrations/apply`，全面支持 Claude Code / Codex CLI / Cursor / Windsurf / OpenCode / Antigravity / DeepSeek Harness (`dsh`) 安全合并（`.bak` 备份、零明文密钥）与 T3 Code 自动感知；新增 `platform.ts` 与 `serviceManager.ts` 覆盖 macOS `launchd`、Linux `systemd --user` 与 Windows Startup 守护及跨平台 `where`/`which` 采音与 TTS 兼容
- [x] **M10-3 跨端宠物快照双向同步与协议缺陷修复**：`BridgeStore` 新增单调时间戳防倒灌的 `petSnapshot` 同步与落盘（`GET/PUT /v1/pet/snapshot` + WS `pet.sync_snapshot`/`pet.snapshot`）；修复 `MacBridgeClient.rotateBearerToken()` 解析真实服务端 `payload.token` 失败的回归缺陷，补齐 CORS `DELETE`/`PUT` 支持
- [x] **M10-4 Flutter macOS / Windows 桌面端与自适应工作台**：启用 `apps/mobile/macos/`（含菜单栏常驻 `NSStatusItem`、标准工作台 `980×680` 与迷你置顶桌宠浮窗 `348×488` 切换、`AVAudioPlayer` 窑瓷音效、macOS Keychain、本地 `~/.pocket-pet/bridge-config.json` 一键直连、`sqflite` 本地持久化与釉丸原生应用图标）与 `apps/mobile/windows/`（原子 JSON 文件持久化、Win32 原生桥接与自动打版发版），在 Flutter 侧落地方向 A 左侧导航轨、宽屏伴工侧栏、桌面平台自适应设置页与全生态桌面连接器管理界面

## M11 · 跨端语义安全同步、内嵌连接器真开箱与多端一致性门禁
- [x] **M11-1 跨端快照语义安全合并与稳定 `deviceId`**：在 `packages/engine`（`snapshotMerge.ts`）与 `apps/mobile/lib/engine/`（`snapshot_merge.dart`）双端实现纯函数 `mergeRemoteSnapshot` 与 `canonicalPetSyncKey` 并补齐 `packages/protocol/merge-golden-cases.json` 跨语言 Golden Tests；全端持久化生成唯一 `deviceId`，`BridgeStore` 与客户端全面切换语义合并，杜绝离线明信片/成就覆盖、旧快照刷币与同步回环
- [x] **M11-2 桌面连接器自包含打包与桌面发行包真开箱**：`apps/mac-bridge` 切换 `esbuild` 单目录自包含构建并新增脱离 `node_modules` 的独立运行集成测试（`standalone-bundle.test.ts`）；新增 `scripts/stage-bridge-bundle.mjs`（支持 `--node-bin` 内嵌官方 Node 22 运行时与 `.bundle-stamp` 指纹），macOS（`AppDelegate.swift`）与 Windows / Linux（`pet_file_store_io.dart`）启动时自动原子增量同步至 `~/.pocket-pet/runtime/mac-bridge` 并优先使用内嵌运行时；Windows 发行包升级为 Inno Setup `.exe` 安装向导（`apps/mobile/windows/installer/pocket_pet.iss`）
- [x] **M11-3 发布工程与多端一致性门禁**：Android `build.gradle.kts` 支持外置正式 Release Keystore 与 CI Secrets 注入（固定发布签名密钥）；新增 `scripts/check-sync-consistency.mjs` 纳入 `pnpm verify:ts` 强制校验背屏资产同步、Golden 契约、连接器产物与 Windows 安装器脚本；CI 增设 Android Kotlin 单测门禁（`verify-android-unit`）并完成默认渲染主线与小米 17 Pro 背屏真机跑通状态同步

## M12 · 桌面宿主持久化重构与 Windows 二期体验拉齐
- [x] **M12-1 桌面端超大文件结构拆解**：严守零行为变更红线将 `apps/mobile/lib/main.dart`（4918 行）瘦身为应用入口（65 行），抽离 `LivingRoomTabView`、`living_room_sheets` 与 `screens/living_room/` 5 个职责协调模块（`pet_session_coordinator` / `bridge_sync_coordinator` / `desktop_pet_coordinator` / `voice_decision_coordinator` / `settings_diagnostics_coordinator`）；将 macOS `AppDelegate.swift`（2337 行）拆分为 `MacMenuBarController`、`DesktopPetWindowController`、`MacBridgeProcessManager`、`MacNativeAudioNotifier` 与 `MacNativeLogger` 并同步 `Runner.xcodeproj/project.pbxproj`
- [x] **M12-2 Windows 原生宿主二期与 DirectShow 语音自动枚举（已合入 `main`）**：补齐 Windows Win32 托盘常驻与关闭截留、单实例互斥锁唤醒、`NIF_INFO` 原生通知与定时提醒、无边框透明置顶迷你桌宠（60fps 拖拽 / 30Hz 悬停与视线追踪 / 右键快捷菜单）及瓷白圆角桌面图层保护；`MacMicRecorder` 升级 DirectShow 动态音频设备枚举并支持环境变量覆盖

## M13 · AI 协同深度提效（方向 A）
- [x] **M13-1 待办队列持久化**：`BridgeStore` 支持未决 `pendingDecisions` 自动落盘至 `pending-decisions.json`（`0600` 权限、队列化原子写入），连接器重启后恢复未过期、未消费待办并自动剔除过期项与守住防重放幂等
- [x] **M13-2 低/中危审批规则引擎（白名单减噪）**：新增 `approvalRules.ts` 与 `/v1/approval-rules` CRUD 及控制台配置卡，支持按来源 / 目录前缀 / 命令前缀自动放行 `low` / `medium` 级常规操作并记录免打扰次数；硬件级硬编码禁止 `high` / `critical`、壳链式注入与路径越界进入白名单
- [x] **M13-3 伴工复盘与任务卡片增强**：新增 `companionStats.ts` 与 `/v1/companion/summary`，按本地自然日持久化聚合各 Agent 专注时长（含实时在途叠加）、会话轮次、拍板/免打扰次数与时间线；同步上线 Web 控制中心与 Flutter 成长档案「伴工复盘」轻卡片
- [x] **M13-4 更多 Agent 运行态自动感知**：新增通用 `agentNotifyHook.ts`、`bin/agent-notify-hook.mjs` 与 `POST /v1/hooks/agent-notify`；`setup.ts` 升级 Codex CLI `config.toml`（根表 `notify =` + 保护用户自定义项）与 Cursor `hooks.json` 安全合并（零明文密钥），并纳入自包含构建打包与单测验证

## M14 · 跨端协同闭环、全端原生凭据加密与连接器模块治理
- [x] **M14-1 审批白名单跨端闭环（`apps/mobile`）**：补齐 `MacBridgeClient` `/v1/approval-rules` CRUD、客户端安全守卫（`approval_rule_guard.dart` 阻断 `high`/`critical`/`choice`、壳链式注入与敏感目录前缀）、设置页规则配置卡与管理弹窗，以及决策信箱符合条件的 `low`/`medium` 待办一键「批准并加白」
- [x] **M14-2 全端零插件原生安全凭据存储与脱敏持久化**：在 iOS Keychain、macOS Keychain、Android Keystore AES-256-GCM（`SecureVaultStore`）与 Windows Win32 DPAPI 统一接入 `readSecureSecret`/`writeSecureSecret`/`deleteSecureSecret`；`PetRepository` 对接 `SecureSecretStore` 对 `bearerToken` 与 `apiKey` 进行磁盘脱敏与历史明文自动迁移，Android 息屏直回（`MainActivity`/`HardwareActionDispatcher`）同步切入加密仓（Windows MSVC 编译与真机 Keychain/Keystore/DPAPI 联调待对应宿主实测）
- [x] **M14-3 连接器控制中心类型化与模块化拆解（`apps/mac-bridge`）**：将 `consoleHtml.ts` 抽离为 `src/console/client/*`（独立 CSS/HTML/TS + `tsconfig.console.json` + 确定性 `build-console.mjs` 与 `check-sync-consistency.mjs` 产物门禁），并按路由域与存储职责拆解 `server.ts`（`src/routes/*`）与 `store.ts`（`src/storage/*`）
