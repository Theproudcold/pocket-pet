# 系统架构与接口契约

> 详细技术栈与依赖选型见 [`docs/TECH_STACK.md`](./TECH_STACK.md)。

## 1. 总体三层架构（零外部中间件）

```text
┌───────────────────────────────────────────────────────────────────────────────────┐
│ 硬件延伸入口（多生态）                                                             │
│  [Android] 小米 17 Pro 妙享背屏（MAML manifest.xml + 单文件内联 WebView + 矢量/可选 Rive）│
│  [Android] 小米手环 9 / 9 Pro / 10（VelaJS .rpk + Interconnect · M7）             │
│  [iOS]     WidgetKit 桌面小组件 + Live Activities / 灵动岛                        │
│  [全系]    小米手环 L0 腕上提醒（复用本地通知渠道镜像）                           │
│   - 纯展示与轻触控，不保存核心存档，不直接调浏览器/手环麦克风                     │
└────────────────────────────────────┬──────────────────────────────────────────────┘
                                     │ Android 背屏: window.maml / ContentProviderBinder
                                     │               content://com.pocketpet.provider/state
                                     │ Android 手环: Xiaomi Interconnect (同包名同签名)
                                     │ iOS:          App Group 共享快照 + Deep Link
                                     ▼
┌───────────────────────────────────────────────────────────────────────────────────┐
│ 主屏 App（Flutter 跨端主体 + 极薄 Kotlin/Swift 原生适配层）                        │
│   - 唯一数据真相源：SQLite（sqflite WAL 模式）+ 预序列化快照表 + 动作出队表        │
│   - 养宠时间戳状态机引擎 + 7 态 3D 陶瓷分层渲染（预留 Rive 扩展）                  │
│   - 决策收件箱、完整 Diff 预览与历史归档                                          │
│   - 离桌本机录音与 TTS + 背屏 MAML 双通道导出（Download / Shizuku）               │
└────────────────────────────────────┬──────────────────────────────────────────────┘
                                     │ LAN / Tailscale WebSocket + HTTPS/HTTP
                                     │ Authorization: Bearer <token>
                                     ▼
┌───────────────────────────────────────────────────────────────────────────────────┐
│ Mac 协同桥接守护进程（apps/mac-bridge, Node 22 / TypeScript / Fastify）           │
│   - 通用 Webhook + Claude Code Hooks + 内置轻量 MCP Server                        │
│   - 桌边语音采集（云端/本地 STT 可切换）与 OpenAI 兼容 LLM 意图分流               │
│   - 电脑端 1:1 背屏调试模拟器                                                     │
└───────────────────────────────────────────────────────────────────────────────────┘
```

## 2. 背屏免 Root 部署与通信链路

### 2.1 免 Root 双通道上屏路径
1. 用户在小米妙享背屏中任意生成一张系统 AI 壁纸，获取系统自动创建的 MAML 目录：
   `Android/data/com.android.thememanager/files/MIUI/.ai_wallpaper/maml/<id>/rearscreen`
2. 主屏 App 根据用户机型（17 Pro / 17 Pro Max）与孔位校准参数，生成定制 `manifest.xml`、单文件内联 WebView 页面（矢量主线，存在终稿 `pet.riv` 时自动打入），并提供双通道落盘：
   - **默认兜底通道**：导出至公共目录 `Download/PocketPet/rearscreen/`，配合图文引导手动覆盖；
   - **Shizuku 自动通道**：检测到设备已授权 Shizuku（免 Root 无线调试）时一键自动覆写并刷新；
   - 若设备已 Root 并安装 `REAREye`，可直接作为独立卡片导入，业务代码完全一致。

### 2.2 自有 ContentProvider 替代第三方 UriRoute（零 Flutter 引擎唤醒）
- **读取状态**：Flutter 每次状态变更将最新 `PocketPetSnapshot` JSON 写入 SQLite 快照表；MAML 通过 `<ContentProviderBinder uri="content://com.pocketpet.provider/state">` 直接由 Kotlin 原生层秒读并注入 WebView，无需冷启 Flutter Engine。
- **提交动作**：背屏触控触发 `window.maml.doAction(...)` → 调用 `content://com.pocketpet.provider/action?type=<action>&payload=<encoded>` → Kotlin 原生层写入动作队列并做轻量乐观快照更新，若是决策拍板则直接由原生轻 HTTP 客户端异步回调 `mac-bridge`，App 唤醒后再由完整状态机对齐结算。

## 3. 核心离线时间结算原则

HyperOS 深度息屏会挂起背屏 JS/MAML 刷新，因此严禁使用前端 `setInterval` 累减状态：

- 所有状态变更前必须先执行纯函数 `settleState(state, nowMs)`：
  - 计算 `elapsedHours = max(0, (nowMs - state.events.lastTickAt) / 3600000)`；
  - 一次性结算饱食/清洁/心情衰减、打工/学习/出游完成度与随机事件；
  - 将 `lastTickAt` 推进至 `nowMs` 后再应用当前用户动作。

## 4. 安全与防误触边界

1. **私网隔离与鉴权**：`mac-bridge` 默认仅绑定局域网或 Tailscale 私网接口，强制校验共享 `Bearer Token`（首次扫码配对生成，不硬编码）。
2. **幂等与防重放**：每条决策任务生成唯一 `decisionId` 与过期时间 `expiresAt`，消费一次即失效。
3. **高危分级**：`riskLevel === "high"` 在主屏强制长按 1000ms，在背屏与小米手环端强制两段错位二次确认（4 秒自动复位，严禁原地长按）；`riskLevel === "critical"` 仅展示提示并禁止背屏及手环直接批准。
4. **共享契约位置**：全部跨端数据模型统一维护于 [`packages/protocol/types.ts`](../packages/protocol/types.ts)；小米手环腕上精简投影、Vela Interconnect 协议与同源签名部署细节详见 [`docs/XIAOMI_BAND_DESIGN.md`](./XIAOMI_BAND_DESIGN.md)。
