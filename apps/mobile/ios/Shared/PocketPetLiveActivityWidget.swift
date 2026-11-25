import Foundation
#if canImport(SwiftUI) && canImport(WidgetKit)
import SwiftUI
import WidgetKit
#if canImport(ActivityKit)
import ActivityKit
#endif

// 方向 A · 温润极简 iOS 扩展色板（与 docs/DESIGN_SYSTEM.md 严格一致）
private enum PocketPetPalette {
  static let porcelain = Color(red: 0.969, green: 0.965, blue: 0.949) // #F7F6F2
  static let graphite = Color(red: 0.110, green: 0.106, blue: 0.102)  // #1C1B1A
  static let mutedStone = Color(red: 0.459, green: 0.443, blue: 0.420) // #75716B
  static let warmAmber = Color(red: 0.851, green: 0.467, blue: 0.212) // #D97736
  static let dangerCrimson = Color(red: 0.839, green: 0.271, blue: 0.271) // #D64545
}

@available(iOS 16.0, *)
public struct PocketPetWidgetEntry: TimelineEntry {
  public let date: Date
  public let summary: PocketPetWidgetSummary

  public init(date: Date, summary: PocketPetWidgetSummary) {
    self.date = date
    self.summary = summary
  }
}

@available(iOS 16.0, *)
public struct PocketPetTimelineProvider: TimelineProvider {
  public init() {}

  public func placeholder(in context: Context) -> PocketPetWidgetEntry {
    PocketPetWidgetEntry(date: Date(), summary: PocketPetWidgetSummary())
  }

  public func getSnapshot(in context: Context, completion: @escaping (PocketPetWidgetEntry) -> Void) {
    completion(PocketPetWidgetEntry(date: Date(), summary: PocketPetWidgetSummary.loadFromAppGroup()))
  }

  public func getTimeline(in context: Context, completion: @escaping (Timeline<PocketPetWidgetEntry>) -> Void) {
    let now = Date()
    let entry = PocketPetWidgetEntry(date: now, summary: PocketPetWidgetSummary.loadFromAppGroup())
    // 低频 30 分钟自然刷新；主屏状态变更会经 WidgetCenter.shared.reloadAllTimelines() 即时驱动
    let nextRefresh = Calendar.current.date(byAdding: .minute, value: 30, to: now) ?? now.addingTimeInterval(1800)
    completion(Timeline(entries: [entry], policy: .after(nextRefresh)))
  }
}

@available(iOS 16.0, *)
private struct PocketPetBadgeGlyph: View {
  let expression: String
  let isHighRisk: Bool
  let hasPending: Bool

  private var accentColor: Color {
    if isHighRisk && hasPending { return PocketPetPalette.dangerCrimson }
    return PocketPetPalette.warmAmber
  }

  var body: some View {
    ZStack {
      Circle()
        .fill(accentColor.opacity(0.16))
      Circle()
        .stroke(accentColor.opacity(0.65), lineWidth: 1.5)
      Image(systemName: hasPending ? "bell.badge.fill" : (expression == "working" ? "sparkles" : "bird.fill"))
        .font(.system(size: 13, weight: .semibold))
        .foregroundColor(accentColor)
    }
    .frame(width: 28, height: 28)
  }
}

@available(iOS 16.0, *)
public struct PocketPetHomeWidgetView: View {
  public let entry: PocketPetWidgetEntry

  public init(entry: PocketPetWidgetEntry) {
    self.entry = entry
  }

  public var body: some View {
    let summary = entry.summary
    let accent = summary.isHighRisk && summary.hasPendingDecision
      ? PocketPetPalette.dangerCrimson
      : PocketPetPalette.warmAmber

    VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 8) {
        PocketPetBadgeGlyph(
          expression: summary.expression,
          isHighRisk: summary.isHighRisk,
          hasPending: summary.hasPendingDecision
        )
        VStack(alignment: .leading, spacing: 1) {
          Text(summary.petName)
            .font(.system(size: 14, weight: .semibold))
            .foregroundColor(PocketPetPalette.graphite)
            .lineLimit(1)
          Text(summary.hasPendingDecision ? "待拍板 (\(summary.pendingDecisionCount))" : "釉丸陪伴中")
            .font(.system(size: 11, weight: .medium))
            .foregroundColor(summary.hasPendingDecision ? accent : PocketPetPalette.mutedStone)
            .lineLimit(1)
        }
        Spacer(minLength: 0)
      }

      Spacer(minLength: 0)

      Text(summary.statusLine)
        .font(.system(size: 12.5, weight: .medium))
        .foregroundColor(PocketPetPalette.graphite)
        .lineLimit(2)

      Text(summary.hasPendingDecision ? "轻点打开主屏审阅" : "轻点回客厅看看")
        .font(.system(size: 10.5))
        .foregroundColor(PocketPetPalette.mutedStone)
        .lineLimit(1)
    }
    .padding(14)
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    .background(PocketPetPalette.porcelain)
    .widgetURL(summary.deepLinkUrl)
  }
}

/// 桌面小组件（systemSmall / systemMedium）
@available(iOS 16.0, *)
public struct PocketPetHomeWidget: Widget {
  public let kind: String = "PocketPetHomeWidget"

  public init() {}

  public var body: some WidgetConfiguration {
    StaticConfiguration(kind: kind, provider: PocketPetTimelineProvider()) { entry in
      PocketPetHomeWidgetView(entry: entry)
    }
    .configurationDisplayName("Pocket Pet · 釉丸")
    .description("查看釉丸陪伴状态与待拍板 AI 决策摘要")
    .supportedFamilies([.systemSmall, .systemMedium])
  }
}

#if canImport(ActivityKit)
/// iOS 16.2+ 灵动岛与锁屏实时活动（严禁在锁屏直接批准高危操作，轻点直达主屏审阅 Diff）
@available(iOS 16.2, *)
public struct PocketPetLiveActivityWidget: Widget {
  public init() {}

  public var body: some WidgetConfiguration {
    ActivityConfiguration(for: PocketPetActivityAttributes.self) { context in
      let accent = context.state.isHighRisk && context.state.pendingDecisionCount > 0
        ? PocketPetPalette.dangerCrimson
        : PocketPetPalette.warmAmber
      let deepLink = buildActivityDeepLink(state: context.state)

      HStack(spacing: 12) {
        PocketPetBadgeGlyph(
          expression: context.state.expression,
          isHighRisk: context.state.isHighRisk,
          hasPending: context.state.pendingDecisionCount > 0
        )
        VStack(alignment: .leading, spacing: 3) {
          HStack(spacing: 6) {
            Text(context.attributes.petName)
              .font(.system(size: 14, weight: .semibold))
              .foregroundColor(.white)
            if context.state.pendingDecisionCount > 0 {
              Text(context.state.isHighRisk ? "高危待审" : "待拍板 \(context.state.pendingDecisionCount)")
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(accent)
            }
          }
          Text(context.state.topDecisionTitle ?? context.state.statusLine)
            .font(.system(size: 12.5))
            .foregroundColor(.white.opacity(0.84))
            .lineLimit(1)
        }
        Spacer(minLength: 0)
      }
      .padding(.horizontal, 16)
      .padding(.vertical, 12)
      .activityBackgroundTint(Color.black)
      .activitySystemActionForegroundColor(Color.white)
      .widgetURL(deepLink)
    } dynamicIsland: { context in
      let accent = context.state.isHighRisk && context.state.pendingDecisionCount > 0
        ? PocketPetPalette.dangerCrimson
        : PocketPetPalette.warmAmber
      let deepLink = buildActivityDeepLink(state: context.state)

      return DynamicIsland {
        DynamicIslandExpandedRegion(.leading) {
          Text(context.attributes.petName)
            .font(.system(size: 14, weight: .semibold))
            .foregroundColor(.white)
        }
        DynamicIslandExpandedRegion(.trailing) {
          Text(context.state.pendingDecisionCount > 0 ? "待拍板 \(context.state.pendingDecisionCount)" : "伴工中")
            .font(.system(size: 12, weight: .semibold))
            .foregroundColor(accent)
        }
        DynamicIslandExpandedRegion(.bottom) {
          Text(context.state.topDecisionTitle ?? context.state.statusLine)
            .font(.system(size: 12.5))
            .foregroundColor(.white.opacity(0.88))
            .lineLimit(2)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
      } compactLeading: {
        Circle()
          .fill(accent)
          .frame(width: 8, height: 8)
      } compactTrailing: {
        Text(context.state.pendingDecisionCount > 0 ? "\(context.state.pendingDecisionCount)" : "釉")
          .font(.system(size: 12, weight: .semibold))
          .foregroundColor(accent)
      } minimal: {
        Circle()
          .fill(accent)
          .frame(width: 8, height: 8)
      }
      .widgetURL(deepLink)
    }
  }

  private func buildActivityDeepLink(state: PocketPetActivityAttributes.ContentState) -> URL {
    if state.pendingDecisionCount > 0, let id = state.topDecisionId, !id.isEmpty {
      let encoded = id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? id
      if let url = URL(string: "pocketpet://decision/\(encoded)") {
        return url
      }
    }
    return URL(string: "pocketpet://care")!
  }
}
#endif

/// Xcode Widget Extension 入口（在 Widget Extension Target 中将其设为 @main 即可）
@available(iOS 16.0, *)
public struct PocketPetWidgetsBundle: WidgetBundle {
  public init() {}

  public var body: some Widget {
    PocketPetHomeWidget()
    #if canImport(ActivityKit)
    if #available(iOS 16.2, *) {
      PocketPetLiveActivityWidget()
    }
    #endif
  }
}
#endif
