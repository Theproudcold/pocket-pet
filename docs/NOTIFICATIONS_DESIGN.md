# Pocket Pet 通知与提醒系统设计方案

> 本文档为 `apps/mobile`（Android + iOS）本地通知与提醒能力的完整设计与实现规范，严格遵循 [`AGENTS.md`](../AGENTS.md)、[`docs/PRD.md`](./PRD.md)、[`docs/ARCHITECTURE.md`](./ARCHITECTURE.md) 与 [`docs/DESIGN_SYSTEM.md`](./DESIGN_SYSTEM.md)。

## 1. 目标与设计原则

1. **温润克制，不打扰不制造负罪感**（对齐方向 A 与 PRD）：
   - 状态良好时静默陪伴，仅在「待拍板决策到达」「挂机日程完成」「照料状态低于温和阈值」三类真实时刻提醒。
   - 支持夜间免打扰时段（默认 `23:00 – 08:00`），关怀与日程类定时提醒落入免打扰区间时自动顺延至次日结束时刻。
2. **严守离线时间戳红线，零后台轮询**：
   - 不使用 `Timer.periodic` / `setInterval` 轮询状态；基于现有纯函数状态机 `pet_engine.dart` 的精确衰减率，由纯函数规划器 `NotificationPlanner` 一次性推算未来触发时间戳并交给系统原生调度器。
3. **极薄原生层，零新增重型第三方插件**：
   - 复用现有 `MethodChannel('com.pocketpet/native_bridge')`，Android 原生使用 `NotificationManager` + `AlarmManager.setAndAllowWhileIdle`（不申请 `SCHEDULE_EXACT_ALARM` 敏感权限）+ `BroadcastReceiver`；iOS 原生使用 `UNUserNotificationCenter`。
   - 不新增 `pubspec.yaml` / Gradle / CocoaPods 第三方推送依赖，Web 预览与 `flutter test` 自动安全降级。
4. **安全与高危防误触不可绕过**：
   - `riskLevel == high` 或 `critical` 的决策通知**严禁**在系统通知栏提供「一键批准」快捷 Action；点击通知统一经 Deep Link 路由跳转至主屏 App「决策信箱」审阅完整命令/Diff 并执行长按 1s 或二次确认。
   - 通知文案绝不泄露 Bearer Token、完整 Diff 或敏感命令体，仅展示来源、风险提示与精简标题。
5. **不污染跨端快照契约**：
   - 通知偏好属于手机端本机设置，不改动 `packages/protocol/types.ts`、`apps/mobile/lib/protocol/models.dart` 与 `packages/protocol/golden-cases.json`。

---

## 2. 提醒分类与触发规则

| 分类 | Channel ID（Android） | 优先级 | 触发方式 | 文案风格示例 | 点击 Deep Link 路由 |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **待拍板决策** | `pocket_pet_decisions` | `HIGH`（横幅） | 新 `PendingDecision` 到达时即时推送（按 `decisionId` 去重；已解决/过期立即取消） | 普通：`Codex 等待你拍板` / 高危：`Codex · 高危操作需主屏确认` | `pocketpet://inbox?decisionId=<id>` |
| **挂机日程完成** | `pocket_pet_activity` | `DEFAULT` | `activity.type != idle` 且 `endsAt > nowMs` 时，预约在 `endsAt` 触发（取消/完成后撤回） | `糯米打工回来啦` / `糯米学习完成啦` / `糯米出游归来` | `pocketpet://care` |
| **温和照料关怀** | `pocket_pet_care` | `LOW`（静默温和） | 纯函数按衰减率反推最早跌破阈值的未来时刻，合并为至多 1 条预约 | `糯米有点饿了，记得来看看它` / `客厅需要轻轻打理一下了` / `糯米有点没精神，轻声照料一下吧` | `pocketpet://care` |

### 2.1 照料衰减时间反推公式（与 `pet_engine.dart` 严格对齐）

复用 `apps/mobile/lib/engine/pet_engine.dart` 既有常数（建议将其提取为包内共享常量或以公开常量形式暴露，禁止复制魔法数）：

- 饱食衰减率：`hungerDecayPerHour = 5.0`，提醒阈值：`hungryThreshold = 35`
- 清洁衰减率：`hygieneDecayPerHour = 3.0 + poopCount * 1.0`，提醒阈值：`hygieneThreshold = 35`
- 虚弱保护阈值：`neglectThreshold = 25`

计算规则（纯函数，给定 `snapshot` 与 `nowMs`）：
1. 先对 `snapshot` 执行 `settleState(snapshot, nowMs)` 保证基于最新状态推算。
2. 若当前已生病（`stats.isSick`），不再额外安排低优先级饥饿提醒，若距离上次已达冷却期可预约温和照料提醒（`nowMs + 30min`，受免打扰约束）；更优且克制的策略：
   - 仅当某个维度当前 `> 35` 时，计算其跌到 `35` 所需小时数：
     - `hoursToHungry = (stats.hunger - 35) / 5.0`
     - `hoursToDirty = (stats.hygiene - 35) / (3.0 + events.poopCount * 1.0)`
   - 若某个维度当前已经 `<= 35`（或 `isSick == true`），因为用户此刻可能正打开 App，不立即轰炸，而是预约 `nowMs + 2 小时`（如果用户 2 小时内照料了，重算会自动替换/取消该提醒）。
   - 饱食与清洁两条候选时间取**较早者**，**合并为单一固定 ID 槽位**（`care_reminder`），确保最多只有 1 条待触发照料提醒，绝不连环弹窗。
   - 为避免短时间频繁触发，所有定时预约的触发时间下限不早于 `nowMs + 60_000`（至少 1 分钟后；日程完成除外，只要 `endsAt > nowMs + 5_000` 即可按 `endsAt` 预约）。

### 2.2 免打扰（Quiet Hours）顺延规则

- 偏好字段：`quietHoursEnabled`（默认 `true`）、`quietStartMinutes`（默认 `23 * 60 = 1380`，即 `23:00`）、`quietEndMinutes`（默认 `8 * 60 = 480`，即 `08:00`）。
- 判断某个本地时间 `DateTime target` 是否落入免打扰区间：
  - 跨午夜区间（`start > end`，如 `23:00 – 08:00`）：`minuteOfDay >= start || minuteOfDay < end`
  - 当日区间（`start < end`，如 `13:00 – 14:30`）：`minuteOfDay >= start && minuteOfDay < end`
  - `start == end`：视为不生效
- 顺延算法 `adjustForQuietHours(DateTime target, NotificationPreferences prefs)`：
  - 若不在免打扰区间或 `quietHoursEnabled == false`，原样返回。
  - 若在免打扰区间内：
    - 若 `start > end` 且 `minuteOfDay >= start`：顺延到**次日** `quietEndMinutes`（`00` 秒）。
    - 否则（当日凌晨 `minuteOfDay < end`，或非跨午夜区间）：顺延到**当日** `quietEndMinutes`（`00` 秒）。
- 决策通知：
  - `decisionAlertsEnabled == false` 时不推送；
  - 若当前处于免打扰区间：默认遵循免打扰（不打扰睡眠）；仅当 `allowHighRiskInQuietHours == true`（默认 `false`）且 `riskLevel` 为 `high / critical` 时允许穿透即时提醒。

---

## 3. 数据模型与持久化

### 3.1 Dart 模型：`apps/mobile/lib/services/notification_models.dart`

```dart
enum NotificationChannelKind {
  decisions('pocket_pet_decisions', '待拍板决策'),
  activity('pocket_pet_activity', '挂机日程完成'),
  care('pocket_pet_care', '温和照料关怀');
  ...
}

enum NotificationPermissionStatus {
  granted,
  denied,
  notDetermined,
  unsupported,
}

class NotificationPreferences {
  const NotificationPreferences({
    this.enabled = true,
    this.decisionAlertsEnabled = true,
    this.activityAlertsEnabled = true,
    this.careAlertsEnabled = true,
    this.quietHoursEnabled = true,
    this.quietStartMinutes = 23 * 60, // 23:00
    this.quietEndMinutes = 8 * 60,    // 08:00
    this.allowHighRiskInQuietHours = false,
  });
  // copyWith / toJson / fromJson / == / hashCode
}

class ScheduledNotificationItem {
  const ScheduledNotificationItem({
    required this.id,          // 稳定字符串 ID，如 'activity_complete' / 'care_reminder'
    required this.numericId,   // Android 稳定正整数 ID，如 2001 / 3001
    required this.channel,
    required this.title,
    required this.body,
    required this.triggerAtMs,
    required this.route,       // 如 'pocketpet://care'
  });
  // toJson()
}

class ImmediateNotificationItem {
  const ImmediateNotificationItem({
    required this.id,          // 如 'decision_<decisionId>'
    required this.numericId,   // 基于 decisionId 的确定性正整数哈希（区间 10000..999999）
    required this.channel,
    required this.title,
    required this.body,
    required this.route,       // 如 'pocketpet://inbox?decisionId=<decisionId>'
    required this.isHighRisk,
  });
  // toJson()
}
```

### 3.2 持久化存储（向后兼容 `pocket_pet.db`）

在 `apps/mobile/lib/storage/pet_repository.dart` 与 `PocketPetDatabaseHelper.kt` 中以 `CREATE TABLE IF NOT EXISTS` 新增轻量键值表（保持 `DB_VERSION = 1`，无需破坏性迁移）：

```sql
CREATE TABLE IF NOT EXISTS app_preferences (
  pref_key TEXT PRIMARY KEY,
  pref_value TEXT NOT NULL,
  updated_at INTEGER NOT NULL
);
```

- 在 `PetRepository` 新增：
  - `Future<NotificationPreferences> loadNotificationPreferences()`
  - `Future<void> saveNotificationPreferences(NotificationPreferences prefs)`
- 同时兼容内存模式（`useMemoryOnly: true` 与 widget test 无头环境），保持与 `rearscreen_snapshot` 一致的降级机制。

---

## 4. 模块划分与文件清单

### 4.1 Flutter 层（`apps/mobile/lib/`）

1. **新增 `lib/services/notification_models.dart`**
   - 定义 `NotificationChannelKind`、`NotificationPermissionStatus`、`NotificationPreferences`、`ScheduledNotificationItem`、`ImmediateNotificationItem`、路由解析结果 `NotificationRouteTarget`（解析 `pocketpet://inbox?decisionId=...`、`pocketpet://care`、`pocketpet://living_room`）。
2. **新增 `lib/services/notification_planner.dart`**
   - 纯函数模块（无 I/O、无 `DateTime.now()` 隐式依赖，全部显式传入 `nowMs` 和可选 `timeZoneLocal` / 本地 `DateTime` 构造器便于测试）：
     - `DateTime adjustForQuietHours(DateTime target, NotificationPreferences prefs)`
     - `bool isInQuietHours(DateTime target, NotificationPreferences prefs)`
     - `List<ScheduledNotificationItem> buildScheduledNotifications({required PocketPetSnapshot snapshot, required NotificationPreferences prefs, required int nowMs})`
     - `ImmediateNotificationItem? buildDecisionNotification({required PendingDecision decision, required String petName, required NotificationPreferences prefs, required int nowMs})`
     - `int stableDecisionNotificationId(String decisionId)`（确定性无符号哈希映射至 `10000..999999`，禁止使用 Dart `String.hashCode` 因为进程重启可能不稳定，使用 FNV-1a 32-bit！）
     - `NotificationRouteTarget? parseNotificationRoute(String? rawRoute)`
3. **新增 `lib/services/notification_coordinator.dart`**
   - 协调器，连接 `NotificationPlanner`、`NativeBridge` 与 UI 状态：
     - 维护已推送过的 `Set<String> _notifiedDecisionIds`（防重推）与最近一次排程列表 `List<ScheduledNotificationItem> lastScheduled`（供设置页展示排程摘要）。
     - `Future<NotificationPermissionStatus> refreshPermissionStatus()`
     - `Future<NotificationPermissionStatus> requestPermission()`
     - `Future<void> syncWithSnapshot(PocketPetSnapshot snapshot, NotificationPreferences prefs, {int? nowMs, bool emitNewDecisionAlerts = true})`：
       - 计算新出现的 `PendingDecision`（不在 `_notifiedDecisionIds` 中）并按策略触发即时通知；
       - 计算已消失（已解决或已过期）的 `decisionId` 并调用 `NativeBridge.cancelLocalNotification` 清除通知栏残留；
       - 调用 `NotificationPlanner.buildScheduledNotifications` 生成最新定时计划并调用 `NativeBridge.syncScheduledNotifications` 全量替换同步；
       - 当 `prefs.enabled == false` 时，取消全部排程与待办决策通知。
     - `Future<bool> sendTestNotification(String petName)`：发送一条温和的测试提醒（用于用户在设置页验证系统通知是否已放行）。
     - 支持注入可替换的抽象接口 `NotificationBridgeGateway`（默认委托给 `NativeBridge.instance`），让单元测试可以完全 Mock 验证每次原生调用！
4. **扩展 `lib/services/native_bridge.dart`**
   - 在现有 `com.pocketpet/native_bridge` MethodChannel 上新增以下方法（全部处理 `MissingPluginException` / `PlatformException`，Web 与单测自动安全降级）：
     - `Future<NotificationPermissionStatus> getNotificationPermissionStatus()`
     - `Future<NotificationPermissionStatus> requestNotificationPermission()`
     - `Future<bool> showLocalNotification(Map<String, dynamic> payload)`
     - `Future<void> syncScheduledNotifications(List<Map<String, dynamic>> items)`
     - `Future<void> cancelLocalNotification({required String id, required int numericId})`
     - `Future<void> cancelAllLocalNotifications()`
     - `Future<String?> consumeInitialNotificationRoute()`
     - `void setNotificationTapHandler(void Function(String route)? handler)`（监听原生侧 `channel.invokeMethod('onNotificationTapped', {'route': ...})`）
5. **调整 `lib/engine/pet_engine.dart`**
   - 仅将已有的衰减与阈值常量（如 `petHungerDecayPerHour`、`petHygieneDecayPerHour`、`petHygienePenaltyPerPoop`、`petHungryExpressionThreshold`）改为包内可见常量，**不改动任何数值计算逻辑**，保证 `golden-cases.json` 100% 零偏差。
6. **扩展 `lib/storage/pet_repository.dart`**
   - 新增 `app_preferences` 建表与 `loadNotificationPreferences()` / `saveNotificationPreferences()`。
7. **接入 `lib/main.dart`**
   - 持有 `NotificationPreferences _notificationPrefs`、`NotificationPermissionStatus _notificationPermission`、`List<ScheduledNotificationItem> _scheduledNotifications` 与 `NotificationCoordinator`。
   - `initState`：注册 `NativeBridge.instance.setNotificationTapHandler(_handleNotificationRoute)`，在 `_hydrateFromStorage()` 中加载通知偏好、查询权限状态、读取冷启动路由（`consumeInitialNotificationRoute()`）并执行首次同步（**注意**：开箱初始化已有演示待办时 `emitNewDecisionAlerts: false`，避免一打开 App 就弹窗打扰；后续新增决策/注入模拟决策/状态变更均触发同步）。
   - 任何状态落盘 `_persistSnapshot()` 与偏好变更 `_handleUpdateNotificationPreferences(...)` 时，自动调用 `_notificationCoordinator.syncWithSnapshot(...)` 并更新 UI 排程摘要。
   - `_handleInjectDemoDecision(...)` 注入新待办时，调用同步并允许触发即时决策通知（`emitNewDecisionAlerts: true`）。
   - `_handleNotificationRoute(String route)`：解析路由并自动切换 `_currentTab`（`inbox` / `care` / `livingRoom`）且弹出轻声反馈胶囊。
8. **扩展 `lib/screens/device_sync_sheet.dart`**
   - 新增 **「通知与提醒」** 分组（放在「Mac 协同与语音 AI」之后、「体验与宠物档案」之前），严格遵循方向 A `FrostedSurface` 与克制配色：
     - 头部状态行：展示权限状态（`已开启权限` / `未授权` / `Web 预览`），未授权时显示深石墨胶囊按钮「去开启」调用 `onRequestNotificationPermission`。
     - 主开关：`开启通知提醒`（`ValueKey('switch_notifications_enabled')`）。
     - 当总开关开启时展示分项开关与状态：
       - `待拍板决策提醒`（说明：新待办即时提醒，高危仍需主屏长按确认）
       - `挂机日程完成提醒`（说明：打工、学习、出游结束时通知）
       - `温和照料关怀提醒`（说明：饱食或清洁偏低时轻声提醒，不频繁打扰）
       - `夜间免打扰（23:00 – 08:00）`（说明：免打扰期间顺延关怀与日程提醒）
       - 排程摘要行：显示已预约数量与最近一条提醒类型及时间（如 `已预约 1 条 · 下次：温和照料 16:40`；无预约则显示 `当前状态饱满，暂无待发提醒`）。
       - 「发送测试通知」轻描边胶囊按钮（`ValueKey('button_test_notification')`）。

### 4.2 Android 原生层（`apps/mobile/android/`）

1. **`AndroidManifest.xml`**
   - 添加 `<uses-permission android:name="android.permission.POST_NOTIFICATIONS" />`。
   - 在 `<application>` 内注册：
     ```xml
     <receiver
         android:name=".PocketPetNotificationReceiver"
         android:exported="false" />
     ```
2. **新增 `kotlin/com/pocketpet/pocket_pet_mobile/LocalNotificationScheduler.kt`**
   - `ensureChannels(context)`：在 Android 8.0+ 创建 3 个 `NotificationChannel`（`pocket_pet_decisions`、`pocket_pet_activity`、`pocket_pet_care`）。
   - `getPermissionStatus(context)`：API 33+ 检查 `Manifest.permission.POST_NOTIFICATIONS` 与 `NotificationManager.areNotificationsEnabled()`；API < 33 检查 `areNotificationsEnabled()`；返回 `"granted"` / `"denied"`。
   - `showNotification(context, id, numericId, channelId, title, body, route, isHighRisk)`：
     - 使用 `android.app.Notification.Builder`（API 26+ 带 channelId）或 `NotificationCompat`（注意检查 Gradle 依赖，项目默认纯 Flutter Android 模板未显式加 `androidx.core:core-ktx` 时，直接用标准 `android.app.Notification` / `NotificationManager` + `Build.VERSION.SDK_INT >= Build.VERSION_CODES.O` 分支即可零额外 Gradle 依赖通过编译！需先核实 `build.gradle.kts` 实际可用类）。
     - 点击 `PendingIntent` 启动 `MainActivity`（`FLAG_ACTIVITY_SINGLE_TOP | FLAG_ACTIVITY_CLEAR_TOP`），携带 extra `pocket_pet_notification_route`。
     - 小图标使用 `R.mipmap.ic_launcher`。
     - 不添加任何「一键批准」快捷按钮。
   - `syncScheduledNotifications(context, items)`：
     - 用 `SharedPreferences("pocket_pet_notifications_prefs")` 保存上次预约的 `numericId` 列表；
     - 先取消所有旧 `AlarmManager` `PendingIntent`；
     - 遍历新列表（仅预约 `triggerAtMs > System.currentTimeMillis()`），使用 `AlarmManager.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, triggerAtMs, pendingIntent)` 预约并写入最新 `numericId` 列表。
   - `cancelNotification(context, numericId)` / `cancelAll(context)`：取消通知栏通知与对应的 `AlarmManager` 闹钟。
3. **新增 `kotlin/com/pocketpet/pocket_pet_mobile/PocketPetNotificationReceiver.kt`**
   - 继承 `BroadcastReceiver`，收到 Intent 后从 extras 读取 `id`、`numericId`、`channel`、`title`、`body`、`route` 并调用 `LocalNotificationScheduler.showNotification(...)`。
4. **更新 `MainActivity.kt` 与 `PocketPetDatabaseHelper.kt`**
   - `MainActivity.kt`：
     - 处理 `getNotificationPermissionStatus`、`requestNotificationPermission`（API 33+ 调用 `requestPermissions` 并在 `onRequestPermissionsResult` 返回结果）、`showLocalNotification`、`syncScheduledNotifications`、`cancelLocalNotification`、`cancelAllLocalNotifications`、`consumeInitialNotificationRoute`；
     - 在 `onCreate` 与 `onNewIntent` 读取 `pocket_pet_notification_route` extra 或 `intent.dataString`（`pocketpet://...`）：若 Flutter 通道已就绪则立即 `invokeMethod("onNotificationTapped", mapOf("route" to route))`，否则暂存 `pendingNotificationRoute` 等 `consumeInitialNotificationRoute` 消费。
   - `PocketPetDatabaseHelper.kt`：在 `ensureTables` 同步补齐 `CREATE TABLE IF NOT EXISTS app_preferences (...)`。

### 4.3 iOS 原生层（`apps/mobile/ios/Runner/AppDelegate.swift`）

- 引入 `UserNotifications`，让 `AppDelegate` 实现 `UNUserNotificationCenterDelegate`：
  - `didFinishLaunchingWithOptions` 中设置 `UNUserNotificationCenter.current().delegate = self`。
  - `userNotificationCenter(_:willPresent:withCompletionHandler:)`：返回 `[.banner, .sound, .list]`（iOS 14+），确保 App 前台测试通知或新决策也能正常展示。
  - `userNotificationCenter(_:didReceive:withCompletionHandler:)`：提取 `userInfo["route"]`，若 Flutter `MethodChannel` 已就绪则调用 `onNotificationTapped`，否则暂存 `pendingNotificationRoute`。
  - 处理 7 个 MethodChannel 方法：
    - `getNotificationPermissionStatus` -> 异步查询 `getNotificationSettings`，映射 `.authorized`/`.provisional`/`.ephemeral` -> `"granted"`，`.denied` -> `"denied"`，`.notDetermined` -> `"notDetermined"`；
    - `requestNotificationPermission` -> 调用 `requestAuthorization(options: [.alert, .badge, .sound])` 返回 `"granted"` / `"denied"`；
    - `showLocalNotification` -> 构造 `UNMutableNotificationContent`（含 `userInfo["route"]`）+ `UNTimeIntervalNotificationTrigger(timeInterval: 1, repeats: false)` 立即提交；
    - `syncScheduledNotifications` -> 查询 `getPendingNotificationRequests`，移除所有以 `pocketpet.sched.` 开头的旧预约，再添加新列表（identifier 为 `pocketpet.sched.<id>`，`timeInterval = max(1.0, (triggerAtMs - nowMs) / 1000.0)`）；
    - `cancelLocalNotification` -> 同时移除 delivered 与 pending 中的 `<id>` 与 `pocketpet.sched.<id>`；
    - `cancelAllLocalNotifications` -> 移除所有 delivered 与 pending；
    - `consumeInitialNotificationRoute` -> 返回并清空 `pendingNotificationRoute`。

---

## 5. 验证与验收标准

### 5.1 自动化测试（必须全部跑通）

1. **`apps/mobile/test/notification_planner_test.dart`**（纯函数单测）：
   - 总开关关闭时返回空排程；
   - 饱食度/清洁度衰减至阈值 35 的触发时间反推与 `pet_engine.dart` `settleState` 结果一致；
   - 多个照料维度需提醒时仅合并输出 1 条最早的 `care_reminder`；
   - 日程进行中生成 `activity_complete` 预约，日程为 `idle` 或已到期时不生成；
   - 免打扰时段（跨午夜 `23:00 – 08:00` 与非跨午夜区间）顺延逻辑精确；
   - 高危/极高危决策文案包含风险提示、不包含 `commandPreview`/`diffPreview`，且免打扰穿透开关行为正确；
   - `stableDecisionNotificationId` 具备确定性且落于合法正整数范围；
   - `parseNotificationRoute` 正确解析 `inbox`（带 `decisionId`）、`care`、`living_room` 及非法字符串。
2. **`apps/mobile/test/notification_coordinator_test.dart`**（集成协调与仓储测试）：
   - `PetRepository` 读写 `NotificationPreferences` round-trip 验证；
   - 同一 `decisionId` 连续同步只推送一次，不重复弹窗；
   - 决策解决或过期后，自动触发 `cancelLocalNotification`；
   - 关闭总开关时，触发取消所有待办与排程通知。
3. **`apps/mobile/test/widget_test.dart`**（UI 交互测试）：
   - 在「设置」Tab 可看到「通知与提醒」分组与开关；
   - 切换总开关可折叠/展开分项开关；
   - 点击「发送测试通知」可正常触发反馈，不崩溃。

### 5.2 工程门禁

- 运行完整 `pnpm verify`（TS 测试 + 类型检查 + 背屏构建 + `flutter analyze --no-pub` + `flutter test`），全部 0 错误 0 警告。
- 运行 `cd apps/mobile && flutter build apk --debug` 验证 Android Kotlin 原生代码、Manifest 与资源完整编译通过。
- 在最终汇报中明确区分：**「自动化单测 + Android Debug APK 编译已验」** vs **「Android 13+ / 小米 17 Pro / iPhone 真机通知弹窗、免打扰顺延与锁屏点击 Deep Link 跳转待真机实测」**。
