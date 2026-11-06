import Foundation

public struct AppInfo: Codable, Equatable, Sendable {
  public var name: String
  public var creator: String
  public var preferredMemory: Int
  public var minimumMemory: Int
  /// Keeps getting time while another app is in front (the SIZE resource's
  /// canBackground), for apps like Beige Link that serve others.
  public var runsInBackground: Bool

  public init(
    name: String = "Untitled",
    creator: String = "????",
    preferredMemory: Int = 8_388_608,
    minimumMemory: Int = 4_194_304,
    runsInBackground: Bool = false
  ) {
    self.name = name
    self.creator = creator
    self.preferredMemory = preferredMemory
    self.minimumMemory = minimumMemory
    self.runsInBackground = runsInBackground
  }

  private enum CodingKeys: String, CodingKey {
    case name, creator, preferredMemory, minimumMemory, runsInBackground
  }

  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    name = try container.decode(String.self, forKey: .name)
    creator = try container.decode(String.self, forKey: .creator)
    preferredMemory = try container.decode(Int.self, forKey: .preferredMemory)
    minimumMemory = try container.decode(Int.self, forKey: .minimumMemory)
    runsInBackground = try container.decodeIfPresent(Bool.self, forKey: .runsInBackground) ?? false
  }

  public func encode(to encoder: Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    try container.encode(name, forKey: .name)
    try container.encode(creator, forKey: .creator)
    try container.encode(preferredMemory, forKey: .preferredMemory)
    try container.encode(minimumMemory, forKey: .minimumMemory)
    // Only apps that need it carry the key, so other documents don't change.
    if runsInBackground { try container.encode(true, forKey: .runsInBackground) }
  }
}
