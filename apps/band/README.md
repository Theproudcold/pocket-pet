# apps/band（小米手环腕上延伸端与桌面 1:1 模拟器）

面向 **小米手环 9（`192 × 490` 胶囊屏）**、**小米手环 10** 与 **小米手环 9 Pro** 的腕上延伸端模块，包含桌面三机型 1:1 交互模拟器与 Xiaomi Vela OS 快应用源码（[`vela/`](./vela/README.md)）。

## 双模式分级能力

- **L0 全系腕上提醒（零侧载，默认主力模式）**：通过手机主屏 App 的高优震动通知通道配合小米运动健康通知转发，支持全代际小米手环，无需侧载且永不掉绑定。
- **L1 Xiaomi Vela 快应用双向互联（可选进阶，Android + Vela 手环 9 / 9 Pro / 10）**：
  - 使用 ≤ 1.2 KB 精简快照投影（`projectBandSnapshot`），支持抬腕抚摸、精简喂食/清理/用药、遥控桌面麦克风语音收音、轻审批与高危两段错位 4 秒确认；
  - 严守安全红线：`riskLevel === "critical"` 极高危任务禁止手环直接批准，仅支持拒绝或回主屏审阅完整 Diff；
  - 闭源小米互联 SDK（`xms-wearable-lib*.aar`）与本地调试签名私钥均已隔离在 `.gitignore` 外，未引入时自动降级为 `StubBandTransport`，零报错不影响全仓构建。

## 常用命令

```bash
# 启动三机型 1:1 桌面模拟器（支持粘贴配对码直连本机 mac-bridge）
pnpm dev:band

# 按需从小米官方 CDN 拉取并双层 SHA-256 校验可选穿戴互联 SDK（不入 Git）
pnpm band:fetch-sdk

# 从本地 Android keystore 导出同源手环签名证书（不入 Git）
pnpm band:sync-signing

# 导出 144×144 轻量化表情静帧 / 打包 .rpk / 全链路契约自检
pnpm band:export-sprites
pnpm band:build-rpk
pnpm band:check
```

真机编译、签名与侧载步骤详见 [`vela/README.md`](./vela/README.md)，整体架构见 [`docs/XIAOMI_BAND_DESIGN.md`](../../docs/XIAOMI_BAND_DESIGN.md)。
