import Foundation

public enum GuideSpeed: String, Codable, CaseIterable, Sendable {
  case slow, normal, fast
}

public struct AppPreferences: Codable, Equatable, Sendable {
  public var narration = true
  public var effects = false
  public var haptics = true
  public var speed: GuideSpeed = .normal
  public var showColorLabels = true
  public var frontOnlyRegrips = false
  public var showMoveNotation = true
  public var autoPlaySteps = true

  public init() {}

  private enum CodingKeys: String, CodingKey {
    case narration, effects, haptics, speed, showColorLabels
    case frontOnlyRegrips, showMoveNotation, autoPlaySteps
  }

  public init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    narration = try container.decode(Bool.self, forKey: .narration)
    effects = try container.decode(Bool.self, forKey: .effects)
    haptics = try container.decode(Bool.self, forKey: .haptics)
    speed = try container.decode(GuideSpeed.self, forKey: .speed)
    showColorLabels = try container.decode(Bool.self, forKey: .showColorLabels)
    frontOnlyRegrips = try container.decodeIfPresent(Bool.self, forKey: .frontOnlyRegrips) ?? false
    showMoveNotation = try container.decodeIfPresent(Bool.self, forKey: .showMoveNotation) ?? true
    autoPlaySteps = try container.decodeIfPresent(Bool.self, forKey: .autoPlaySteps) ?? true
  }

  public var guideStyle: GuideStyle { frontOnlyRegrips ? .frontOnly : .direct }

  public func colorLabelsEnabled(differentiateWithoutColor: Bool) -> Bool {
    showColorLabels || differentiateWithoutColor
  }
}
