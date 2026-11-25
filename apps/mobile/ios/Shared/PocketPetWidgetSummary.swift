import Foundation

/// App Group 共享的精简状态摘要（与 AppDelegate.swift persistLiveActivitySummary 100% 字段对齐）。
/// 严禁包含命令明文、Diff 内容或 Bearer Token。
public struct PocketPetWidgetSummary: Codable, Hashable {
  public static let appGroupId = "group.com.pocketpet.shared"
  public static let storageKey = "widget_summary_json"

  public var petName: String
  public var expression: String
  public var pendingDecisionCount: Int
  public var topDecisionId: String
  public var topDecisionTitle: String
  public var isHighRisk: Bool
  public var agentSummary: String
  public var updatedAt: Int64

  public init(
    petName: String = "釉丸",
    expression: String = "idle",
    pendingDecisionCount: Int = 0,
    topDecisionId: String = "",
    topDecisionTitle: String = "",
    isHighRisk: Bool = false,
    agentSummary: String = "",
    updatedAt: Int64 = 0
  ) {
    self.petName = petName
    self.expression = expression
    self.pendingDecisionCount = pendingDecisionCount
    self.topDecisionId = topDecisionId
    self.topDecisionTitle = topDecisionTitle
    self.isHighRisk = isHighRisk
    self.agentSummary = agentSummary
    self.updatedAt = updatedAt
  }

  public var hasPendingDecision: Bool {
    pendingDecisionCount > 0 && !topDecisionTitle.isEmpty
  }

  public var statusLine: String {
    if hasPendingDecision {
      return topDecisionTitle
    }
    if !agentSummary.isEmpty {
      return agentSummary
    }
    switch expression {
    case "happy": return "心情很不错"
    case "hungry": return "有点饿了"
    case "sleepy": return "犯困小憩中"
    case "sick": return "需要照料"
    case "working": return "专注伴工中"
    case "waiting_decision": return "等你轻拍板"
    case "listening": return "正在倾听"
    case "speaking": return "轻声回复中"
    default: return "安静陪伴中"
    }
  }

  /// 点击小组件或灵动岛直达主屏对应页面的 Deep Link（严禁在锁屏直接批准决策）
  public var deepLinkUrl: URL {
    if hasPendingDecision && !topDecisionId.isEmpty {
      let encoded = topDecisionId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? topDecisionId
      if let url = URL(string: "pocketpet://decision/\(encoded)") {
        return url
      }
    }
    return URL(string: "pocketpet://care")!
  }

  public static func loadFromAppGroup() -> PocketPetWidgetSummary {
    let defaults = UserDefaults(suiteName: appGroupId) ?? UserDefaults.standard
    guard let raw = defaults.string(forKey: storageKey),
          let data = raw.data(using: .utf8),
          let decoded = try? JSONDecoder().decode(PocketPetWidgetSummary.self, from: data) else {
      return PocketPetWidgetSummary()
    }
    return decoded
  }
}
