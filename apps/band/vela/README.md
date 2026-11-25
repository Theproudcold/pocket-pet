# Pocket Pet 小米手环 9（Xiaomi Vela OS）真机编译与侧载手册

本目录是可直接导入 **Xiaomi AIoT-IDE**（或通过 `aiot-toolkit` CLI 编译）的 Vela 快应用工程，默认按 **小米手环 9（`192 × 490` 胶囊跑道屏，`designWidth: 192`）** 排版并兼容手环 10 / 9 Pro。

## 前置红线（缺一不可）

1. **同包名**：Android 端 `applicationId` 与 `src/manifest.json` 必须同为 `com.pocketpet.pocket_pet_mobile`。
2. **同源签名**：手环 `.rpk` 使用的 `sign/<debug|release>/{private.pem,certificate.pem}` 必须从当前编译 Android APK 的同一个 `.keystore` / `.jks` 导出，否则小米 Interconnect 底层会直接拦截通信。
3. **体积与内存红线**：总 `.rpk` 体积 `<= 500 KB`，10 张 `144×144` 表情静帧总计 `<= 150 KB`（当前约 `35.1 KB`），单页仅常驻 1 张图，严禁运行 Rive WASM 或后台 `setInterval`。

## 端到端真机上屏流程（小米手环 9 + Android）

### 第 1 步：导出同源签名证书（不会提交进 Git）
```bash
# 默认从 ~/.android/debug.keystore 导出到 apps/band/sign/debug/
pnpm band:sync-signing

# 若使用正式 Release keystore：
bash scripts/sync-band-signing.sh --mode release \
  --keystore /path/to/release.jks \
  --alias <key_alias> \
  --storepass <store_pass>
```

> 若使用 AIoT-IDE 打开 `apps/band/vela/` 目录，请将导出的 `apps/band/sign/` 软链或复制到 `apps/band/vela/sign/`（已在 `.gitignore` 中通过 `*.pem` 保护）。

### 第 2 步：放入小米穿戴互联 SDK（可选，启用双向 Interconnect）
1. 从小米 IoT 开发者平台 Vela `interconnect` 文档 Demo 中提取 `xms-wearable-lib_*.aar`。
2. 放入 `apps/mobile/android/app/libs/`（Gradle 自动识别编译；不放则自动降级为 L0 腕上通知提醒，零报错）。

### 第 3 步：编译 `.rpk` 并一键校验导入主屏 App
1. 用 **AIoT-IDE** 打开 `apps/band/vela/`（或在安装 `aiot-toolkit` 后运行 `npm run build` / `npm run release`），产出 `.rpk` 文件。
2. 运行仓库校验导入脚本（校验 ZIP 魔数、`<= 500 KB`、包名一致与 `system.interconnect` 声明，自动同步至 `apps/mobile/assets/band/pocket-pet-band.rpk`）：
```bash
pnpm band:import-rpk /path/to/com.pocketpet.pocket_pet_mobile.debug.rpk
```
3. 运行全链路自检确认所有绿灯：
```bash
pnpm band:check
```

### 第 4 步：编译 Android APK 并侧载到手环 9
1. 编译安装主屏 App：`cd apps/mobile && flutter build apk --debug`（安装到配对小米手环 9 的 Android 手机）。
2. 在主屏 App 进入 **「设置 → 小米手环」**，点击 **「导出侧载指引」**，系统会将同源签名的 `pocket-pet-band.rpk` 与指南导出至 `Download/PocketPet/band/`。
3. 使用 **AstroBox**（或小米运动健康 `我的 → 关于 → Debug → 第三方应用`）将 `pocket-pet-band.rpk` 侧载到小米手环 9。
4. 回到主屏 App 点击 **「检测并授权手环」** 批准 `Permission.DEVICE_MANAGER`，随后点击 **「立即同步快照」** 完成首次握手。

## 真机验收清单（M7-5）
- [ ] **L0 提醒**：关闭/开启通知转发，验证普通/高危待办在手环 9 震动送达且不泄露命令/Diff；
- [ ] **Interconnect 握手**：手环打开 Pocket Pet，进入「连接诊断」确认「手机通道：已连通」且修订号更新；
- [ ] **养宠轻交互**：主屏抚摸/照料页喂食/清理可毫秒级同步回主屏并更新数值；
- [ ] **高危防误触**：高危任务点击「准备批准」后按钮上下翻转，4 秒超时或抬腕息屏（`onHide`）自动复位；
- [ ] **极高危红线**：`critical` 任务手环仅显示「回主屏审阅」与「立即拒绝」，无批准按钮；
- [ ] **息屏直回 Mac**：手机息屏状态下在手环拍板普通审批或点击「Mac 收音」，Mac 端 `mac-bridge` 1~2 秒内收到回调；
- [ ] **稳定性**：反复切页（首页 ↔ 照料 ↔ 拍板 ↔ 诊断）不触发 Vela LMK 闪退，三选项多选与生病 4 按钮可流畅纵向滚动无裁切。
