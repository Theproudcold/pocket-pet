# 里程碑与实施路线图

## M0 · 项目立项与基线确立（已完成）
- [x] 完成小米 17 Pro 妙享背屏技术路线与开源项目调研
- [x] 确立「主屏 App 为主体 + 小米 17 Pro 背屏 / iOS 灵动岛为原生延伸入口」产品形态
- [x] 锁定「方向 A · 温润极简」视觉基调与零外部中间件架构
- [x] 锁定全链路技术栈（Flutter 跨 Android/iOS + Rive 状态机 + 双通道免 Root/Shizuku + OpenAI 兼容 LLM / 可插拔 STT），详见 [`docs/TECH_STACK.md`](./TECH_STACK.md)
- [x] 建立项目仓库、核心文档与跨端共享协议（`packages/protocol`）

## M1 · 宠物形象定稿与可交互双端模拟器
- [ ] 重新设计并定稿原创宠物角色（3D 磨砂软胶/陶瓷质感 + 遵循标准 Inputs 契约的 Rive `.riv` 状态机与 MVP 核心表情集，已开启并行设计会话）
- [x] 完成 `apps/rearscreen` 桌面 1:1 背屏调试模拟器（含双摄遮罩、安全区标尺、时间快进、触摸手势、Rive Inputs 驱动与长按 1s 防误触）
- [x] 跑通纯函数离线时间戳养宠状态机（`packages/engine` TS + `apps/mobile` Dart）与跨语言 JSON Golden Tests
- [x] 补齐方向 A 完整双端高保真界面（主屏客厅/商场/决策中心/设备联动校准/语音字幕 + 背屏常态/工作/审批/多选/语音/AOD）

## M2 · Flutter 双端主屏 App 与硬件延伸真机联调
- [x] 初始化 `apps/mobile` Flutter（Android + iOS）工程骨架、共享 `pocket_pet.db`（WAL 模式 SQLite）持久化与 App 生命周期离线动作合并
- [x] 实现 Android 极薄原生层：零引擎唤醒的 `ContentProvider`（`content://com.pocketpet.provider/*`）、线性马达波形驱动与背屏 MAML 双通道导出（Download 引导 + Shizuku 检测写入），已通过 Android Debug APK 完整编译验证
- [x] 实现 iOS 极薄原生层：App Group 快照同步、WidgetKit/Live Activities（灵动岛）共享契约、Deep Link 与 Taptic Engine 触觉桥接
- [ ] 小米 17 Pro / iPhone 真机实测：免 Root 替换上屏、Rive WASM 帧率与内存摸底（含降级预案验证）、触控热区、息屏恢复、AOD 防烧屏偏移与灵动岛真机联调

## M3 · Mac 协同桥接、AI 决策中心与双路语音
- [x] 实现 `apps/mac-bridge`（Fastify + `ws` + 私网隔离与 Bearer Token 二维码配对 + 通用 Webhook / Claude Code Hooks / 内置轻量 MCP Server）
- [x] 打通主屏 App、小米背屏原生息屏直回通道与 `mac-bridge` 的双向审批/多选决策闭环（含高危防误触与 `critical` 背屏拦截红线、幂等防重放、主屏完整 Diff 查看与归档）
- [x] 接入双路语音与 OpenAI 兼容 LLM 意图分流（支持云端 Whisper API 与 Mac 本地 `mlx-whisper` 一键切换、办公静音仅字幕优先、离线安全规则兜底与高危防绕过）
- [ ] 真机跨局域网 / Tailscale 联调与本机实采音频（Mac 麦 / 手机前台录音 + `flutter_tts` 外放）端到端实测

## M4 · 养宠深化、实采语音闭环、Mac 协同增强与 Rive 渲染管线
- [ ] **M4-1 养宠内容深化**：出游明信片相册（TS/Dart 双端离线确定性签发 + 跨语言 Golden Tests + 成长档案相册展示）、商场微配饰采买与解锁闭环、日常轻成就徽章
- [ ] **M4-2 端到端语音与配对闭环**：Mac 端实时录音采音（`sox` / `ffmpeg` / `avfoundation` 适配器 + HTTP/WS 触发）、移动端原生麦克风录音与系统 TTS 桥接（Android `MediaRecorder`/`TextToSpeech` + iOS `AVAudioRecorder`/`AVSpeechSynthesizer`）、配对 URI / 扫码直连与 Tailscale 一键探测
- [ ] **M4-3 Mac 协同体验增强**：Claude Code Hooks & MCP Server 一键安装/校验 CLI（`pocket-pet-bridge setup`）、多 Agent 会话聚合面板与决策历史持久化归档
- [ ] **M4-4 Rive 渲染管线与背屏降级适配**：抽象双端可插拔渲染器（`Rive` 运行时适配器 + 陶瓷矢量降级渲染器）、`.riv` 资产检测/加载与背屏 WASM 能力探测自动降级（含桌面模拟器切换验证）
