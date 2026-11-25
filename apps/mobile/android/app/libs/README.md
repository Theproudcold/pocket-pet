# 可选第三方穿戴互联 SDK 目录（`xms-wearable-lib`）

本目录用于放置小米官方穿戴互联 SDK（`xms-wearable-lib_<version>.aar`），以便启用 Android 端与小米手环 9 / 9 Pro / 10（Vela OS）之间的真机 Interconnect 双向通信。

## 安全与构建隔离说明

- `apps/mobile/android/app/libs/*.aar` 已被根目录 `.gitignore` 忽略，**严禁将闭源第三方 AAR 提交到 Git 仓库**。
- **未放入 AAR 时**：Gradle 正常构建，Android 原生层自动降级为 `StubBandTransport`（返回 `sdk_unavailable`），不影响主屏 App、小米 17 Pro 妙享背屏、`pnpm verify` 与 L0 手环通知镜像。
- **放入 AAR 后**：
  1. 将从小米 IoT 开发者文档 Demo 获取的 `xms-wearable-lib_*.aar` 复制到本目录；
  2. 确认 Android `applicationId` 与 `apps/band/vela/src/manifest.json` 的 `package` 同为 `com.pocketpet.pocket_pet_mobile`；
  3. 运行 `pnpm band:sync-signing` 导出同源签名证书并构建签名 `.rpk`；
  4. 重新执行 `flutter build apk`，运行时将自动切换为 `XmsInterconnectTransport`。
