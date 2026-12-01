# apps/mobile（主屏 App）

全机型通用的手机与桌面端主体应用（Flutter 3.38+，Android + iOS + macOS + Windows），负责：
- 养宠核心客厅、商场、成长档案、出游明信片、轻成就与离线时间戳状态机（`lib/engine/pet_engine.dart`，与 `packages/engine` 通过 Golden Tests 保持 100% 数值一致）；
- 决策与审批中心（多 Agent 活跃透视、完整命令与 Diff 预览、高危长按 1s 确认、附注拍板与历史归档）；
- 双路语音交互（桌边直连 Mac 麦 + 离桌本机原生语音识别与 TTS 播报 + 历史语音时间轴）；
- 本地共享 SQLite（`sqflite` WAL 模式 `pocket_pet.db`）与 JSON 备份主权导出/导入（自动剥离 Token）；
- **Android 极薄原生层（Kotlin）**：自有 `PocketPetContentProvider` + 共享 `HardwareActionDispatcher`（零 Flutter Engine 唤醒供数与息屏直回）、线性马达波形、本地通知排程与背屏 MAML 包导出（MediaStore 下载导出 + Shizuku 安装探测与指引）；
- **iOS 极薄原生层（Swift）**：Keychain 安全存 Token、App Group 快照预写、Deep Link（`pocketpet://`）、`SFSpeechRecognizer` / `AVSpeechSynthesizer` 与 Taptic Engine（WidgetKit / Live Activities Extension Target 待后续真机阶段补建）。
- **macOS / Windows 桌面宿主**：macOS 支持双窗口并存（标准工作台 + 独立透明自由桌宠）与菜单栏常驻；Windows（`windows/runner/pocket_pet_bridge.cpp` 与 `windows/installer/pocket_pet.iss` 标准 `.exe` 安装向导）提供完整宽屏桌面工作台、Win32 窑瓷 WAV 音效、窗口置顶、浏览器外链打开、`%LOCALAPPDATA%\PocketPet\` 原子 JSON 持久化，且双端启动时均自动将内嵌 Node 22 连接器同步到 `~/.pocket-pet/runtime/mac-bridge` 实现真零依赖开箱。

## 当前实际依赖与架构说明

- **核心 Flutter 依赖**：仅依赖 `sqflite`、`path`、`cupertino_icons`（当前未引入 Riverpod / Drift / GoRouter / Rive，网络与原生能力基于 `dart:io` 和 `MethodChannel` 自研零重型依赖）。
- **宠物渲染**：当前使用 7 态 3D 棚拍透明陶瓷主体 PNG（`Pet3dBodyLayer`）+ 动态五官 `MatteCeramicPetPainter` + 3D 配饰贴合层，并在 PNG 缺失时自动回退无脸矢量主体；同时预留 `PetRiveInputs` / `PetRivAssetManifest` 契约待终稿 `pet.riv` 导入。
- **跨端同步边界**：改动 `lib/protocol/models.dart`、`lib/engine/pet_engine.dart`、`lib/engine/band_projection.dart` 时必须同步更新 `packages/protocol`、`packages/engine` 并通过 `pnpm verify`。
