import Foundation
#if canImport(ActivityKit)
import ActivityKit

/// iOS 16.2+ Live Activities / 灵动岛共享状态契约（与主屏 App 和 Widget Extension 共用）
/// 在 Xcode 中新增 Widget Extension Target 并勾选 App Group `group.com.pocketpet.shared` 即可直接启用。
@available(iOS 16.1, *)
public struct PocketPetActivityAttributes: ActivityAttributes {
  public struct ContentState: Codable, Hashable {
    public var expression: String
    public var statusLine: String
    public var pendingDecisionCount: Int
    public var topDecisionId: String?
    public var topDecisionTitle: String?
    public var isHighRisk: Bool

    public init(
      expression: String,
      statusLine: String,
      pendingDecisionCount: Int,
      topDecisionId: String? = nil,
      topDecisionTitle: String? = nil,
      isHighRisk: Bool = false
    ) {
      self.expression = expression
      self.statusLine = statusLine
      self.pendingDecisionCount = pendingDecisionCount
      self.topDecisionId = topDecisionId
      self.topDecisionTitle = topDecisionTitle
      self.isHighRisk = isHighRisk
    }
  }

  public var petName: String

  public init(petName: String) {
    self.petName = petName
  }
}
#endif
