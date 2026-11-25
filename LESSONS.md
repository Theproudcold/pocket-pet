# 经验文件

本文件记录本项目的真实教训与值得照做的做法。Agent 每次开工改代码前先读取。

这里只记已经发生的事，不预编假设性坑点。与 [AGENTS.md](AGENTS.md) 或 `docs/` 下正式规范不一致时，以这些规范为准。

已经写入 [AGENTS.md](AGENTS.md) 或 `docs/` 规范的要求，不在这里重复。每轮测试、真机联调、评审或验收结束后复盘一次，只把新出现的问题记在下面；没有值得记的就不记。

## 怎么记

- 只记三类问题：修完又返工的、不该合入的、验证不足的。做得对且值得照做的，标为 Done right。
- 每条只写一句规则，并附上出事的提交/记录、修复提交、做对的例子，以及 `Seen N×（日期列表）`。
- 同类再次出现时，更新原条目的次数和日期，不另起新条。`Seen` 只计不同日期；同一天多次出现仍算一次。
- 同一条在 3 个不同日期出现后，提议写进项目规范（[AGENTS.md](AGENTS.md) 或对应 `docs/` 文档）。须用户批准后才写入；写入后从开放列表移除，并在「已转入规范」注明去向。

一条开放条目写成：

**一句规则。**

- 出事：提交、issue 或真机联调记录
- 修复：提交；尚未修复则写明
- Done right：做对的例子；还没有则省略
- Seen 1×（YYYY-MM-DD）

## 修完又返工

暂无。

## 不该合入

暂无。

## 验证不足

**面向小米手环的穿戴通知测试必须走 `IMPORTANCE_HIGH` 有震动渠道（`pocket_pet_decisions`）并先撤旧重发，不能复用 `IMPORTANCE_LOW` 静默照料渠道（`pocket_pet_care`）。**

- 出事：2026-11-25 小米 17 Pro + 小米手环 9 真机实测，`sendTestNotification` 发往 `pocket_pet_care`（`importance=2, isNoisy=false`）在单测与手机状态栏均正常，但被小米运动健康穿戴转发过滤，手环无震动
- 修复：在 `NotificationCoordinator` 新增 `sendBandTestNotification`（走 `pocket_pet_decisions` + 先撤旧重发），在 `LocalNotificationScheduler.kt` 显式设置 `setLocalOnly(false)`、`setOnlyAlertOnce(false)` 与 `CATEGORY_MESSAGE`，重装后手环 9 实机震动提醒通过
- Done right：`notification_coordinator_test.dart` 与 `band_settings_test.dart` 补齐高优渠道与撤旧重发断言
- Seen 1×（2026-11-25）

## Done right

**跨语言共享的状态机规则，用同一份 JSON Golden Fixture 同时驱动 TypeScript 与 Dart 单元测试，避免双端数值悄悄漂移。**

- 例子：[packages/protocol/golden-cases.json](packages/protocol/golden-cases.json) 同时驱动 [packages/engine/tests/engine.test.ts](packages/engine/tests/engine.test.ts)（`vitest`）与 [apps/mobile/test/engine_golden_test.dart](apps/mobile/test/engine_golden_test.dart)（`flutter test`），覆盖零耗时幂等、4 小时衰减与微事件、48 小时虚弱保护、打工到期晋级、喂食清理用药恢复与决策结算，两端一次校验零偏差
- Seen 1×（2026-11-24）

**依赖硬件宿主能力的模块先抽统一桥接接口，让桌面 1:1 模拟器与真机运行时共用同一套上层 UI 与状态流。**

- 例子：[apps/rearscreen/src/bridge.ts](apps/rearscreen/src/bridge.ts) 抽象 `RearScreenBridge`，按 `window.maml?.doAction` 自动切换真机 `MamlBridge` 与桌面 `SimulatorBridge`，使时间快进、机型预设、决策注入和长按防误触可在无真机时直接演练，同时保留真机 `content://com.pocketpet.provider/action` 通道不变
- Seen 1×（2026-11-24）

## 已转入规范

暂无。
