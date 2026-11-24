# apps/mobile（主屏 App）

全机型通用的手机端主体应用，负责：
- 养宠核心客厅、商店、背包、相册与离线时间戳状态机；
- 决策与审批中心（完整命令与 Diff 预览、多方案详情对比）；
- 本机前台语音录音与 TTS 播报；
- 本地 Drift/SQLite 存档与预序列化快照表；
- Android 极薄原生层（Kotlin）：自有 `ContentProvider`（供小米 17 Pro 妙享背屏零引擎唤醒直读）、离桌前台语音保活与背屏 MAML 双通道导出（Download 引导 + Shizuku 可选一键直写）；
- iOS 极薄原生层（Swift）：WidgetKit 桌面小组件与 Live Activities / 灵动岛伴工态及待决策提醒。

**技术栈已锁定**：Flutter（Dart + Riverpod + Drift + GoRouter + Rive）+ 极薄 Android（Kotlin）/ iOS（Swift）原生硬件适配层，详见 [`docs/TECH_STACK.md`](../../docs/TECH_STACK.md)。
