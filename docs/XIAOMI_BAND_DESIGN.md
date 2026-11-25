# 小米手环适配完整设计方案（Pocket Pet Band）

> 本文档为 Pocket Pet 新增**腕上硬件延伸入口（小米手环）**的完整产品、交互、协议与工程设计基线，作为后续 M7 阶段拆解实施的唯一设计依据。
>
> 关联规范：[`PRD.md`](./PRD.md) · [`ARCHITECTURE.md`](./ARCHITECTURE.md) · [`DESIGN_SYSTEM.md`](./DESIGN_SYSTEM.md) · [`TECH_STACK.md`](./TECH_STACK.md) · [`ROADMAP.md`](./ROADMAP.md)

---

## 1. 产品定位与分层适配策略

小米手环不是独立养宠客户端，而是与小米 17 Pro 妙享背屏、iOS 灵动岛并列的**轻交互硬件延伸入口**：
- **唯一数据真相源**仍是主屏 Flutter App（`apps/mobile`）本地 `pocket_pet.db`；
- 手环端不保存主存档、不执行完整重渲染、不承载商城/背包/完整 Diff 审阅；
- 因不同手环代际与手机系统开放能力差异显著，采用**双层渐进适配**，避免一刀切或把普通用户挡在侧载门槛外。

### 1.1 分层适配矩阵

| 维度 | 路线 A：L0 腕上强提醒（零门槛全覆盖） | 路线 B：L1 Vela 快应用 `.rpk` 双向交互（完整腕上端） |
| :--- | :--- | :--- |
| **目标设备** | 全代际小米手环（含老款手环及手表） | 搭载 Xiaomi Vela OS 的**小米手环 9 / 9 Pro / 10**（兼容 Vela 手表） |
| **配对手机** | Android + iOS 全支持 | **仅 Android**（小米未向 iOS 第三方开放 Interconnect SDK） |
| **核心体验** | 腕上震动 + 首屏可读的 AI 待拍板摘要 / 日程完成 / 温和照料提醒 | 腕上看宠、轻触抚摸/喂食、L1 审批（含高危二次确认）、L2 短选项多选、一键遥控 Mac 麦收音 |
| **技术机制** | 复用现有 `NotificationPlanner` + `LocalNotificationScheduler`，经小米运动健康系统通知镜像推送 | 新增 `apps/band`（VelaJS `.rpk`）+ Android 原生 `XiaomiBandBridge`（`xms-wearable-lib` Interconnect） |
| **部署门槛** | 零侧载（在小米运动健康开启 Pocket Pet 通知转发即可） | 需同源签名构建 `.rpk`，经 **AstroBox** 或小米运动健康 Debug 通道侧载 |
| **交互限制** | 官方手环固件不支持点击 Android 通知 Action 按钮，仅单向提醒；点击手机通知回主屏审阅 | 受蓝牙带宽与 MCU 内存限制，不运行 Rive WASM，不直接录制音频 |

---

## 2. 系统架构与零引擎唤醒数据流

### 2.1 三层架构扩展视图

```mermaid
flowchart TB
  subgraph HW["硬件延伸入口层（纯展示与轻触控，不保存核心存档）"]
    RS["小米 17 Pro 妙享背屏<br/>MAML + WebView + Rive/SVG"]
    IOS["iOS WidgetKit / 灵动岛<br/>App Group + Deep Link"]
    BAND_A["路线 A：全系小米手环<br/>系统通知镜像（单向提醒）"]
    BAND_B["路线 B：小米手环 9 / 9 Pro / 10<br/>apps/band (VelaJS .rpk + @system.interconnect)"]
  end

  subgraph MOBILE["主屏 App（apps/mobile · Flutter + 极薄原生层 · 唯一真相源）"]
    FLUTTER["Flutter 养宠引擎 & UI<br/>settleState / NotificationPlanner / projectBandSnapshot"]
    DB[("pocket_pet.db (WAL)<br/>rearscreen_snapshot<br/>band_snapshot_lite<br/>pending_rearscreen_actions")]
    DISP["Android HardwareActionDispatcher<br/>统一入队 + 包内广播 + 息屏轻 HTTP 直回 Mac"]
    CP["PocketPetContentProvider<br/>content://com.pocketpet.provider/*"]
    BB["XiaomiBandBridge (Kotlin)<br/>xms-wearable-lib · 零 Flutter 引擎唤醒"]
    NOTIF["LocalNotificationScheduler<br/>pocket_pet_decisions / activity / care"]
  end

  subgraph MAC["Mac 协同桥接（apps/mac-bridge · Node 22 / Fastify / WS）"]
    BRIDGE["Webhook / Claude Hooks / MCP / Mac 麦收音 / LLM 分流"]
  end

  RS <--> CP
  CP <--> DB
  CP --> DISP

  BAND_B <-->|"Interconnect (BLE/SPP · 同包名同签名)"| BB
  BB <--> DB
  BB --> DISP

  NOTIF -->|"小米运动健康通知转发"| BAND_A

  FLUTTER <--> DB
  FLUTTER --> NOTIF
  FLUTTER <-->|"LAN / Tailscale WS + Bearer Token"| BRIDGE
  DISP -->|"息屏直回 resolve / capture-mac"| BRIDGE
```

### 2.2 关键架构决策（复用优先，禁止重复造轮子）

1. **抽取共享 `HardwareActionDispatcher`（消灭原生层重复逻辑）**
   - 现状：[`PocketPetContentProvider.kt`](../apps/mobile/android/app/src/main/kotlin/com/pocketpet/pocket_pet_mobile/PocketPetContentProvider.kt) 中的 `handleRearAction()` 与 `forwardBridgePostAsync()` 已完整实现：
     - `trigger_voice` → 异步 POST `/v1/voice/capture-mac`；
     - 普通动作 → 写入 `pending_rearscreen_actions` + 触发 `notifyChange` + 包内广播 `ACTION_REAR_ACTION_ENQUEUED`；
     - `resolve_decision` → 同步入队并异步 POST `/v1/decisions/resolve`。
   - 改造方案：将其抽为无 UI 依赖的独立单例 `HardwareActionDispatcher.kt`，由 `PocketPetContentProvider`（背屏）和 `XiaomiBandBridge`（手环）共同调用。
2. **预序列化精简快照，延续「零 Flutter Engine 唤醒」红线**
   - 现状：Flutter 每次状态落盘都会更新 `rearscreen_snapshot`（[`PocketPetDatabaseHelper.kt`](../apps/mobile/android/app/src/main/kotlin/com/pocketpet/pocket_pet_mobile/PocketPetDatabaseHelper.kt)），iOS 端已为 WidgetKit 预写精简 `widget_summary_json`。
   - 扩展方案：在 `pocket_pet.db` 中新增幂等表（或沿用 `app_preferences` 键 `band_snapshot_lite_json` + `band_snapshot_rev`，保持 `DB_VERSION = 1` 零迁移风险）。每次 Flutter 结算保存快照时，同步由纯函数 `projectBandSnapshot(snapshot, nowMs)` 生成 ≤ 1.2 KB 的精简 JSON 落盘并通知 `XiaomiBandBridge` 推送；当手环主动发 `sync_req` 时，Kotlin 层直接查库回传，**全程不冷启 Flutter Engine**。
3. **可选依赖隔离：不破坏无 AAR 环境下的 `pnpm verify` 与 CI 构建**
   - 小米官方 `xms-wearable-lib_*.aar` 需从小米 IoT 开发者文档 Demo 获取，不宜直接提交第三方闭源二进制进开源仓库（或应默认支持无 AAR 编译）。
   - Android Gradle 通过条件检测 `apps/mobile/android/app/libs/xms-wearable-lib*.aar` 是否存在，切换编译实现：
     - 存在 AAR：编译 `XmsInterconnectTransport` 真实实现；
     - 缺失 AAR：自动回退为 `StubBandTransport`（返回 `sdkUnavailable` 状态），主屏 App、背屏通道与 `flutter analyze` / `flutter test` 零影响。

---

## 3. 路线 A 设计细节（L0 全系手环通知优化）

现有 [`notification_planner.dart`](../apps/mobile/lib/services/notification_planner.dart) 与 [`LocalNotificationScheduler.kt`](../apps/mobile/android/app/src/main/kotlin/com/pocketpet/pocket_pet_mobile/LocalNotificationScheduler.kt) 已具备免打扰顺延、单槽位防轰炸、严禁泄露命令/Diff/Token 和严禁通知栏一键批准等完整防线。路线 A 仅需做 3 项极小增强：

1. **手环窄屏首屏文案压缩**
   - 小米手环 9/10 通知弹窗首屏约显示 **标题 10~12 字 + 正文 24~32 字**。
   - 优化 `NotificationPlanner` 紧凑文案格式（优先把风险标记与核心动词放最前面）：
     - 高危决策：`[高危] ${source}` / `${title}（请回主屏审阅）`
     - 普通决策：`待拍板 · ${source}` / `${title}`
     - 日程完成：`釉丸回来了` / `${activityLabel}已完成，去收收益`
     - 照料关怀：`釉丸有点饿了` / `回客厅喂一口吧`（严格维持温和语气，不制造焦虑）
2. **确保穿戴转发不被系统拦截**
   - 在 `LocalNotificationScheduler.kt` 构建通知时显式保持 `setLocalOnly(false)`，确保 `pocket_pet_decisions`（`IMPORTANCE_HIGH`）与 `pocket_pet_activity`（`IMPORTANCE_DEFAULT`）可正常镜像到手环；`pocket_pet_care`（`IMPORTANCE_LOW`）保持低打扰静默，由用户按需开启。
3. **主屏一键引导检测**
   - 在 Android `AndroidManifest.xml` `<queries>` 中补充声明 `<package android:name="com.mi.health" />`（小米运动健康包名），在主屏「设备联动（`device_sync_sheet.dart`）」增加「小米手环」折叠卡片，展示是否检测到小米运动健康 + 2 步开启通知转发引导（同时作为路线 B `.rpk` 状态入口）。

---

## 4. 跨端协议与精简投影契约

### 4.1 权威主契约最小变更清单（`resolvedFrom` 扩展）

主契约 [`packages/protocol/types.ts`](../packages/protocol/types.ts) **不新增复杂嵌套结构**，仅扩展 `DecisionResolution.resolvedFrom` 枚举以区分腕上来源：

```ts
resolvedFrom: 'rearscreen' | 'band' | 'mobile_app' | 'mac';
```

开工修改该枚举前，已盘点全部生产者与消费者，实施时必须同步更新：

| 文件 | 变更内容 |
| :--- | :--- |
| [`packages/protocol/types.ts`](../packages/protocol/types.ts) | `DecisionResolution.resolvedFrom` 新增 `'band'` |
| [`packages/protocol/golden-cases.json`](../packages/protocol/golden-cases.json) | 补充 1 组 `resolvedFrom: 'band'` 决策结算与 `projectBandSnapshot` Golden Case |
| [`apps/mobile/lib/protocol/models.dart`](../apps/mobile/lib/protocol/models.dart) | 校验并透传 `resolvedFrom == 'band'` |
| [`apps/mobile/lib/storage/pet_repository.dart`](../apps/mobile/lib/storage/pet_repository.dart) | 客户端安全双保险：对 `critical` 风险同样拒绝 `res.resolvedFrom == 'band'` 的 `approved` 回执 |
| [`apps/mobile/lib/screens/decision_inbox_sheet.dart`](../apps/mobile/lib/screens/decision_inbox_sheet.dart) | `sourceDeviceLabel` switch 新增 `'band' => '小米手环'` |
| [`apps/mac-bridge/src/store.ts`](../apps/mac-bridge/src/store.ts) | `validSources` 新增 `'band'`；**服务端 `critical` 拦截红线与 `deferred` 分支同步覆盖 `'band'`** |
| `apps/mac-bridge/tests/` & `apps/mobile/test/` | 新增 `'band'` 批准普通任务、拦截 `critical` 批准、`deferred` 保留主屏待办的回归测试 |

### 4.2 腕上精简快照 `BandSnapshotLite`（≤ 1.2 KB）

手环端无需完整 `PocketPetSnapshot`（含最多 24 张明信片、`diffPreview`、`commandPreview` 与背屏校准参数）。由纯函数 `projectBandSnapshot(snapshot, nowMs)` 生成紧凑 JSON（单次序列化严格控制在 **1,200 字节以内**）：

```ts
export interface BandDecisionLite {
  id: string;                      // decisionId
  src: string;                     // 来源截断 <= 12 字（如 "Claude Code"）
  kind: 'approval' | 'choice';
  risk: 'low' | 'medium' | 'high' | 'critical';
  title: string;                   // 截断 <= 18 字
  summary: string;                 // 截断 <= 36 字
  options?: Array<{                // 最多 3 项，choice 模式携带
    id: string;
    label: string;                 // 截断 <= 10 字
    rec?: boolean;                 // recommended
  }>;
  expAt: number;                   // expiresAt (ms)
}

export interface BandSnapshotLite {
  v: 1;                            // 协议版本
  rev: number;                     // 单调递增修订号（毫秒时间戳或自增版本）
  ts: number;                      // 结算基准时间戳 (lastTickAt)
  pet: {
    name: string;                  // <= 8 字
    stage: 0 | 1 | 2 | 3;          // RIVE_STAGE_INDEX
    mood: 0 | 1 | 2 | 3 | 4 | 5 | 6 | 7 | 8; // RIVE_MOOD_INDEX
    path: 0 | 1 | 2 | 3;           // evolutionPath
    tier: number;                  // ascensionTier 0~3
    lv: number;                    // level
    coins: number;
    sick: boolean;
  };
  /** 仅按需提示：四维压缩为整型，手环常态不展示数值条，仅低于阈值时亮温和角标 */
  stats: {
    h: number;                     // hunger 0~100
    c: number;                     // hygiene 0~100
    m: number;                     // mood 0~100
    hp: number;                    // health 0~100
  };
  inv: {
    food: number;
    med: number;
  };
  act: {
    type: 'idle' | 'working' | 'studying' | 'traveling';
    endsAt: number;
  };
  agent: {
    on: boolean;                   // bridge connected
    cnt: number;                   // activeCount
    task?: string;                 // 截断 <= 20 字
  };
  /** 仅投影当前最紧急的 1 条未过期决策 + 待办总数，避免手环列表爆内存 */
  pendingCount: number;
  topDecision?: BandDecisionLite;
  voice: {
    st: 'idle' | 'listening' | 'thinking' | 'speaking';
    sub?: string;                  // 字幕截断 <= 48 字
    at: number;
  };
}
```

> **选优规则**：`topDecision` 按风险优先级 `critical > high > medium > low`、同风险按 `createdAt` 最早优先选取，且严格剔除 `expiresAt <= nowMs` 的过期决策。

### 4.3 Interconnect 双向报文协议

`@system.interconnect` 与 `com.xiaomi.xms.wearable.MessageApi` 底层均基于 BLE/SPP 分帧通道，统一采用短 JSON 信封，禁止单包超过 **2 KB**：

| 方向 | `type` | 负载结构 | 说明 |
| :--- | :--- | :--- | :--- |
| 手环 → 手机 | `sync_req` | `{ t: "sync_req", id: "<msgId>", rev: <lastRev> }` | 手环 `onShow` 或点击刷新时拉取最新快照；若 `rev` 未变手机可仅回 `ack` 省电 |
| 手机 → 手环 | `snapshot` | `{ t: "snapshot", id: "<msgId>", data: BandSnapshotLite }` | 手机主动推送（收到新决策/语音字幕变化/养宠状态变更）或响应 `sync_req` |
| 手环 → 手机 | `action` | `{ t: "action", id: "<msgId>", action: BandOutboundAction }` | 上报轻交互、决策拍板或遥控 Mac 收音 |
| 手机 → 手环 | `ack` | `{ t: "ack", refId: "<msgId>", ok: boolean, code?: string, msg?: string }` | 回执确认（如 `CRITICAL_REQUIRES_MAIN_SCREEN`、`DECISION_EXPIRED`） |

其中 `BandOutboundAction` 严格限制为以下白名单动作（拒绝商店购买、配饰切换、存档导入等重操作）：
- 养宠轻动作：`pet_tap`、`feed`、`clean`、`medicine`
- 决策动作：`resolve_decision`（固定携带 `resolvedFrom: "band"`，由手机端再次强制覆写防伪造）
- 语音遥控：`trigger_voice`（触发手机原生层调 `mac-bridge` 的 `/v1/voice/capture-mac`）

**幂等与断连策略**：
- 每条手环动作携带唯一 `msgId`（`${nowMs}_${seq}`），手机 `XiaomiBandBridge` 维护最近 64 条 `msgId` 内存去重集合；
- 决策回执同时依赖 `decisionId` 在 `mac-bridge` 与主屏 App 侧天然幂等；
- 若 Interconnect 未连通（`getReadyState().status !== 1`）：
  - **养宠抚摸**仅做本地轻回弹反馈，不写入离线脏账（避免多端冲突）；
  - **决策拍板**禁用提交按钮并提示「手机未连 · 回主屏处理」，绝不给用户“以为已批准”的错觉。

---

## 5. 方向 A 视觉规范、轻量化渲染与多屏人机设计

### 5.1 机型屏幕矩阵与布局断点

严格按照小米 Vela 穿戴屏参数分两套响应式断点（`apps/band` 通过媒体查询或设备配置适配）：

| 机型 | 屏幕形态 | 物理分辨率 | 逻辑基准宽度 | 布局策略 |
| :--- | :--- | :--- | :--- | :--- |
| **小米手环 9** | 胶囊跑道屏 | `192 × 490` | `96 dp`（样式基准 `192px`） | **单列窄屏布局**，上下留 `36px` 弧形安全区 |
| **小米手环 10** | 胶囊跑道屏 | `212 × 520` | `106 dp`（样式基准 `212px`） | **单列窄屏布局**，上下留 `38px` 弧形安全区 |
| **小米手环 9 Pro** | 矩形方屏 | `336 × 480` | `168 dp`（样式基准 `336px`） | **方屏舒展布局**，底部支持双胶囊并排，四周留 `24px` 圆角内缩 |

### 5.2 方向 A 腕上视觉 Tokens（与背屏完全统一）

严格继承 [`DESIGN_SYSTEM.md`](./DESIGN_SYSTEM.md) 纯黑 OLED 规范：
- **画布底色**：纯黑 `#000000`（彻底隐去手环边框并极致省电）
- **浮层容器**：极暗暖炭 `#161514`（描边 `rgba(255, 255, 255, 0.08)`，圆角 `24px`）
- **主文字**：瓷白 `#F7F6F2`；次级文字：暖灰 `#9A948C`
- **唯一主强调色**：暖琥珀 `#D97736`（待办微点、推荐选项、抚摸微光）
- **高危警示色**：克制朱红 `#D64545`（仅 `high / critical` 风险审批二次确认按钮与角标）
- **触控热区红线**：
  - 跑道屏（`192 / 212px` 宽）：单列通栏按钮宽度 ≥ `156px`，高度 ≥ `64px`，按钮间距 ≥ `12px`；
  - 方屏（`336px` 宽）：双列按钮单颗不小于 `136 × 68px`，严禁放小图标按钮防误触。

### 5.3 宠物渲染管线：零 Rive WASM 的轻量化降级方案

手环 MCU 芯片算力与 Vela JS 沙箱内存有限，**严禁在手环端加载 Rive WASM 或高频重绘 `<canvas>`**：
1. **资产来源（单一视觉源）**：新增构建脚本 `scripts/export-band-sprites.mjs`（或由 Rive Editor 导出），从同一份终稿 `pet.riv` 导出 10 张透明背景轻量 PNG/WebP 关键表情静帧（尺寸 `144 × 144 px`，单张 ≤ `12 KB`）：
   - `idle` / `happy` / `hungry` / `sleepy` / `sick` / `working` / `waiting` / `listening` / `speaking` / `egg`
   - 外加 4 种成年窑变路径的极简微光徽记或配色滤镜叠加（不按 `4 × 9 = 36` 张全量打包，严控 `.rpk` 总体积 **≤ 500 KB**）。
2. **动态生命感**：使用 Vela 原生硬件加速 CSS 动画驱动微呼吸（`scale(1.0 -> 1.03)`，`3.2s ease-in-out`）、抚摸点击弹性形变（`240ms`）与暖琥珀状态呼吸点，**禁止使用 `setInterval` 逐帧重绘**。
3. **内存与 LMK 防护**：单页常驻图片不超过 2 张；切出页面或 `onHide` 时立即停止动画并释放临时引用。

### 5.4 腕上四页信息架构与线框草图

手环端严格克制为 **4 个页面/视图**（左滑/右滑或点击角标切换，不设深层嵌套菜单）：

```text
  [1. 主舞台（默认首页）]              [2. 照料与遥控（上滑/点底部胶囊）]
  ┌───────────────────┐               ┌───────────────────┐
  │   ╭── 14:28 ──╮   │               │    照料 · 釉丸     │
  │                   │               │                   │
  │   ● 待拍板 (1)    │ ← 暖琥珀微点  │  ┌─────────────┐  │
  │   （无待办时隐藏）│   点击直达页3 │  │   喂食 (3)  │  │
  │                   │               │  └─────────────┘  │
  │      ( ◕ ◡ ◕ )    │ ← 轻点抚摸    │  ┌─────────────┐  │
  │     陶瓷釉丸帧    │   回弹+震动   │  │    清理     │  │
  │                   │               │  └─────────────┘  │
  │    专注伴工中     │ ← 极简1行态   │  ┌─────────────┐  │
  │   （或语音字幕）  │               │  │  Mac 收音   │  │
  │                   │               │  └─────────────┘  │
  │   [ 照料 / 语音 ] │               │  饱食82 · 心情90  │
  └───────────────────┘               └───────────────────┘

  [3A. L1 普通/高危审批页]             [3B. L2 方案多选页]
  ┌───────────────────┐               ┌───────────────────┐
  │ Claude · 高危     │               │  选择方案 (1/1)   │
  │ 重置本地测试库    │               │  缓存失效策略？   │
  │ 将清空 mock 数据  │               │                   │
  │                   │               │  ┌─────────────┐  │
  │ ┌───────────────┐ │               │  │★ 方案A 推荐 │  │
  │ │   准备批准    │ │ → 点后切第2步 │  └─────────────┘  │
  │ └───────────────┘ │   按钮上下错位│  ┌─────────────┐  │
  │ ┌───────────────┐ │   4秒自动复位 │  │  方案B 保守 │  │
  │ │     拒绝      │ │               │  └─────────────┘  │
  │ └───────────────┘ │               │  ┌─────────────┐  │
  │   回主屏看 Diff   │               │  │  回主屏查看 │  │
  └───────────────────┘               └───────────────────┘
```

- **第 4 页：连接与诊断页（从照料页底部进入）**：显示 Interconnect 连接状态（已连 / 未连）、上次同步时间、`rev` 修订号、手动「立即同步」按钮与机型/版本信息，方便真机排障。

### 5.5 离线时间戳结算与省电约束

- 手环亮屏进入 `onShow()` 时：
  1. 立即用本地缓存的 `BandSnapshotLite` 结合当前手环时钟 `Date.now()` 做轻量时间展示（如判断 `topDecision.expAt <= now` 则立即隐藏过期决策，判断 `act.endsAt <= now` 则展示「日程已结束」）；
  2. 同时发一条 `sync_req(lastRev)`，拿到手机最新权威投影后平滑更新界面；
- 严禁在手环端跑后台常驻保活或 `setInterval` 累减饱食/心情值。

---

## 6. 安全边界、高危防误触与语音/健康红线

### 6.1 高危决策分级与三重防绕过

| `riskLevel` | 手环端交互规则 | 手机/服务端硬拦截 |
| :--- | :--- | :--- |
| `low` / `medium` | 单击「批准」/「拒绝」或单击选项（≤ 3 项）即提交 | 校验 `decisionId` 幂等与 `expiresAt` 未过期 |
| `high` | **严禁单击直接批准，也严禁原地长按**；采用「**两段错位二次确认**」：点击顶部「准备批准」后，按钮布局翻转，需在 **4 秒内**点击下方朱红 `#D64545`「确认批准」，超时或息屏（`onHide`）自动复位；同时提供「稍后回主屏审阅（`deferred`）」 | 客户端与 `mac-bridge` 记录 `resolvedFrom: "band"` |
| `critical` | **禁止手环批准**：不渲染批准按钮，仅朱红警示 + 短震动 + 仅提供「回主屏处理（`deferred`）」与「拒绝」 | 1) 手环端无入口；2) `pet_repository.dart` 丢弃 `band + critical + approved`；3) `mac-bridge/src/store.ts` 返回 `403 CRITICAL_REQUIRES_MAIN_SCREEN` |

### 6.2 语音与健康数据边界

- **语音边界**：手环不调用任何录音权限，仅提供「Mac 收音」触发钮（`action: trigger_voice` → 经手机 `HardwareActionDispatcher` 直调 `POST /v1/voice/capture-mac`），转写与回复字幕通过 `BandSnapshotLite.voice.sub`（≤ 48 字）回显，默认遵守「办公静音仅字幕」。
- **健康数据可选扩展（非 M7 阻塞项）**：若后续希望将步数转化为宠物活力或出游里程，Android 端通过官方合规的 **Google Health Connect** 读取小米运动健康同步的日常步数，**绝不接入非公开逆向蓝牙协议或强依赖小米私有健康 SDK 企业白名单**。

---

## 7. Android 原生集成、同源签名与分发部署方案

### 7.1 Android 端 `XiaomiBandBridge` 设计

位置：`apps/mobile/android/app/src/main/kotlin/com/pocketpet/pocket_pet_mobile/band/`
- `BandTransport.kt`：抽象接口（`getConnectionState()`、`pushSnapshot(json)`、`setInboundListener(...)`、`requestAuth()`）
- `XmsInterconnectTransport.kt`（当存在 `xms-wearable-lib*.aar` 时启用）：
  - 调用 `Wearable.getNodeApi(ctx)` 获取已连接手环节点 ID；
  - 调用 `Wearable.getAuthApi(ctx)` 检查并申请 `Permission.DEVICE_MANAGER`（或对应互联权限）；
  - 调用 `Wearable.getMessageApi(ctx)` 注册 `addListener` 监听手环发来的 `sync_req` / `action`，以及 `sendMessage` 下发 `snapshot` / `ack`。
- `StubBandTransport.kt`（默认无 AAR 时启用）：保持编译与单测全绿，向 Flutter 报告 `sdkUnavailable` 并在 UI 显示集成提示。
- `XiaomiBandBridge.kt`：统一协调层，收到 `sync_req` 直接从 `PocketPetDatabaseHelper` 读取 `band_snapshot_lite_json` 回传；收到 `action` 强制校验白名单并将 `resolve_decision.resolvedFrom` 覆写为 `"band"`，交给 `HardwareActionDispatcher` 执行。

### 7.2 同包名与同源签名机制（Interconnect 必须满足）

小米 Interconnect 底层强制要求手机 App 与手环 `.rpk` **包名完全一致且签名证书同源**：
- **统一包名**：`com.pocketpet.pocket_pet_mobile`（与当前 [`apps/mobile/android/app/build.gradle.kts`](../apps/mobile/android/app/build.gradle.kts#L24) 一致；后续发布正式包名时须通过同一配置源同步两处）。
- **证书导出脚本**（规划 `scripts/sync-band-signing.sh`，本地运行，产物全部写入 `.gitignore`）：
  1. 使用 `keytool -importkeystore` 将 Android 签名用的 `.jks` / `debug.keystore` 转为临时 `.p12`；
  2. 使用 `openssl pkcs12` 导出 `private.pem` 与 `certificate.pem` 至 `apps/band/sign/debug/` 或 `apps/band/sign/release/`；
  3. **安全红线**：`.jks`、`.p12`、`*.pem` 严禁提交进 Git 仓库，脚本校验 `.gitignore` 规则生效后才写入。

### 7.3 真机部署与侧载通道

在主屏 App「设备联动（`device_sync_sheet.dart`）」提供透明的分发引导：
1. **默认推荐通道（AstroBox）**：导出已签名的 `pocket-pet-band.rpk` 至 `Download/PocketPet/band/`，附 3 步图文指引通过 AstroBox 安装到小米手环 9 / 9 Pro / 10；
2. **开发者调试通道**：支持在小米运动健康 App 的 `我的 -> 关于 -> Debug -> 第三方应用` 中输入包名 `com.pocketpet.pocket_pet_mobile` 推送安装，并通过 `adb logcat` 排查 Interconnect 链路日志。

---

## 8. `apps/band` 工程结构、桌面 1:1 模拟器与验收矩阵

### 8.1 目录规划

遵循 [`LESSONS.md`](../LESSONS.md) 的「桥接抽象 + 跨语言 Golden Tests」最佳实践：

```text
apps/band/
├── src/
│   ├── manifest.json            # Vela 快应用清单（package 与 Android 一致，声明 system.interconnect）
│   ├── app.ux                   # 生命周期与全局 BandBridge 初始化
│   ├── bridge/
│   │   ├── bandBridge.ts        # 统一抽象接口（对标 apps/rearscreen/src/bridge.ts）
│   │   ├── velaInterconnect.ts  # 真机 @system.interconnect 实现
│   │   └── simulatorBridge.ts   # 桌面浏览器模拟器实现（支持直连本机 mac-bridge 演练）
│   ├── pages/
│   │   ├── index/               # 宠物主舞台（支持 9 / 10 / 9 Pro 断点）
│   │   ├── care/                # 照料与 Mac 收音遥控页
│   │   ├── decision/            # L1 普通/高危两段确认 & L2 多选页
│   │   └── status/              # 连接状态与诊断页
│   └── common/
│       ├── sprites/             # 轻量化 144x144 表情静帧（总计 <= 150 KB）
│       └── protocol.ts          # BandSnapshotLite 解析与边界裁剪
├── simulator/                   # 桌面 1:1 手环壳模预览页（支持切换手环 9 / 10 / 9 Pro、注入高低危决策、模拟断连）
└── tests/                       # vitest 单测（投影裁剪、两段高危复位、过期清理、报文幂等）
```

### 8.2 验收边界（严格区分桌面已验与真机必验）

| 验证维度 | 桌面模拟器 + 单测可验（`pnpm verify`） | 小米手环真机必验（不可用模拟器替代） |
| :--- | :--- | :--- |
| 协议与结算 | `projectBandSnapshot` TS/Dart 双端 Golden Test 100% 一致；序列化体积 ≤ 1.2 KB | 真实 BLE/SPP 断连重连、跨夜息屏恢复后 `sync_req` 增量同步 |
| 安全防误触 | `high` 两段错位 4s 超时复位；`critical` UI + 客户端 + 服务端三重拦截 | 抬腕误触、湿手/袖口滑动与手环边缘返回手势是否冲突 |
| 渲染与性能 | 9 / 10 / 9 Pro 三种视口无文本溢出、按钮热区达标 | `.rpk` 体积、冷启耗时、连续切页是否触发 Vela LMK 杀进程 |
| 通信与通知 | L0 通知文案截断、免打扰顺延与渠道配置单测 | 小米运动健康通知转发延迟、同源签名 Interconnect 握手与息屏直回 Mac 延迟 |

---

## 9. 分阶段实施路线（M7 拆解）

为保持小步可验证、不阻塞 M6 终稿 `.riv` 与小米 17 Pro / iPhone 真机收口，将小米手环适配排入 **M7**：

- **M7-1（零门槛立即可用）：L0 全系手环通知优化与引导**
  - 优化 `NotificationPlanner` 窄屏首屏文案，核对 `setLocalOnly(false)`；
  - `device_sync_sheet.dart` 增加小米运动健康检测与通知转发 2 步引导；
  - 零新增依赖，Android + iOS + 全代际小米手环直接生效。
- **M7-2：跨端协议扩展与共享原生分发器重构**
  - `packages/protocol` / Dart / `mac-bridge` 同步扩展 `resolvedFrom: 'band'` 与 `critical` 服务端/客户端双拦截；
  - 实现纯函数 `projectBandSnapshot` 及跨语言 JSON Golden Tests，Dart 侧落盘预序列化 `band_snapshot_lite_json`；
  - 从 `PocketPetContentProvider.kt` 抽取共享 `HardwareActionDispatcher.kt`（纯重构不改变背屏行为）。
- **M7-3：`apps/band` Vela 快应用与桌面 1:1 三机型模拟器**
  - 搭建 `apps/band`（`BandBridge` 抽象 + 4 页方向 A 极简 UI + 9 / 10 / 9 Pro 壳模模拟器 + 轻量化表情帧导出脚本）；
  - 跑通高危两段确认 4s 复位、多选与直连本机 `mac-bridge` 演练。
- **M7-4：Android `XiaomiBandBridge`（Interconnect）与同源签名工具链**
  - 实现 `BandTransport` + `XmsInterconnectTransport`（可选 AAR 隔离）+ `StubBandTransport`；
  - 提供 `scripts/sync-band-signing.sh`（严格 `.gitignore` 隔离）与 `.rpk` 导出/AstroBox 侧载引导。
- **M7-5：小米手环 9 / 9 Pro / 10 真机实测收口**
  - 真机实测 `.rpk` 侧载、同源签名 Interconnect 握手、息屏拍板直回 Mac、Vela 内存/帧率与抬腕误触，并按 [`LESSONS.md`](../LESSONS.md) 复盘。
