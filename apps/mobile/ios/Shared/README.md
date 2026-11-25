# iOS WidgetKit 与灵动岛（Live Activities）挂载指南

本目录包含主屏 App 与 iOS Widget Extension 共享的全部 Swift 契约与方向 A SwiftUI 视图源码：

- `PocketPetActivityAttributes.swift`：Live Activity 状态契约；
- `PocketPetWidgetSummary.swift`：App Group `group.com.pocketpet.shared` 精简摘要模型与 Deep Link 路由；
- `PocketPetLiveActivityWidget.swift`：桌面小组件（`systemSmall` / `systemMedium`）与 iOS 16.2+ 灵动岛视图（`PocketPetWidgetsBundle`）。

## Xcode 真机挂载步骤（3 步）

1. 用 Xcode 打开 `apps/mobile/ios/Runner.xcworkspace`，新增一个 **Widget Extension** Target（勾选 *Include Live Activity*）。
2. 为 **Runner** 与新建的 **Widget Extension** 两个 Target 均启用 **App Groups**，添加 `group.com.pocketpet.shared`，并在 `Runner/Info.plist` 确认 `NSSupportsLiveActivities = YES`。
3. 将 `apps/mobile/ios/Shared/` 下的 3 个 `.swift` 文件加入 Widget Extension Target 的 *Compile Sources*，在扩展入口文件直接调用 `@main struct ExtensionMain: WidgetBundle { var body: some Widget { PocketPetWidgetsBundle().body } }`（或将 `@main` 标注到 `PocketPetWidgetsBundle`）。

## 安全红线
- 灵动岛与小组件仅展示精简标题与状态，不读取 `Keychain` 中的 `Bearer Token`，不暴露命令与 Diff 明文；
- 点击均通过 `pocketpet://decision/<id>` 或 `pocketpet://care` 回主屏 App 审阅并按高危规则确认。
