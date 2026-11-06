/// Yoga flexbox layout properties for a view definition.
///
/// All properties are optional; when nil, the layout engine uses Yoga defaults.
public struct YogaLayout: Codable, Equatable, Sendable {
  public var flexDirection: FlexDirection?
  public var justifyContent: JustifyContent?
  public var alignItems: AlignItems?
  public var alignSelf: AlignSelf?
  public var flexGrow: Float?
  public var flexShrink: Float?

  public var width: LayoutValue?
  public var height: LayoutValue?
  public var minWidth: LayoutValue?
  public var minHeight: LayoutValue?
  public var maxWidth: LayoutValue?
  public var maxHeight: LayoutValue?

  public var marginTop: LayoutValue?
  public var marginBottom: LayoutValue?
  public var marginLeft: LayoutValue?
  public var marginRight: LayoutValue?

  public var paddingTop: LayoutValue?
  public var paddingBottom: LayoutValue?
  public var paddingLeft: LayoutValue?
  public var paddingRight: LayoutValue?

  public var gap: Float?

  public var positionType: PositionType?
  public var positionTop: LayoutValue?
  public var positionBottom: LayoutValue?
  public var positionLeft: LayoutValue?
  public var positionRight: LayoutValue?

  public init(
    flexDirection: FlexDirection? = nil,
    justifyContent: JustifyContent? = nil,
    alignItems: AlignItems? = nil,
    alignSelf: AlignSelf? = nil,
    flexGrow: Float? = nil,
    flexShrink: Float? = nil,
    width: LayoutValue? = nil,
    height: LayoutValue? = nil,
    minWidth: LayoutValue? = nil,
    minHeight: LayoutValue? = nil,
    maxWidth: LayoutValue? = nil,
    maxHeight: LayoutValue? = nil,
    marginTop: LayoutValue? = nil,
    marginBottom: LayoutValue? = nil,
    marginLeft: LayoutValue? = nil,
    marginRight: LayoutValue? = nil,
    paddingTop: LayoutValue? = nil,
    paddingBottom: LayoutValue? = nil,
    paddingLeft: LayoutValue? = nil,
    paddingRight: LayoutValue? = nil,
    gap: Float? = nil,
    positionType: PositionType? = nil,
    positionTop: LayoutValue? = nil,
    positionBottom: LayoutValue? = nil,
    positionLeft: LayoutValue? = nil,
    positionRight: LayoutValue? = nil
  ) {
    self.flexDirection = flexDirection
    self.justifyContent = justifyContent
    self.alignItems = alignItems
    self.alignSelf = alignSelf
    self.flexGrow = flexGrow
    self.flexShrink = flexShrink
    self.width = width
    self.height = height
    self.minWidth = minWidth
    self.minHeight = minHeight
    self.maxWidth = maxWidth
    self.maxHeight = maxHeight
    self.marginTop = marginTop
    self.marginBottom = marginBottom
    self.marginLeft = marginLeft
    self.marginRight = marginRight
    self.paddingTop = paddingTop
    self.paddingBottom = paddingBottom
    self.paddingLeft = paddingLeft
    self.paddingRight = paddingRight
    self.gap = gap
    self.positionType = positionType
    self.positionTop = positionTop
    self.positionBottom = positionBottom
    self.positionLeft = positionLeft
    self.positionRight = positionRight
  }

  // MARK: - Sub-types

  public enum FlexDirection: String, Codable, CaseIterable, Sendable {
    case column
    case row
    case columnReverse
    case rowReverse
  }

  public enum JustifyContent: String, Codable, CaseIterable, Sendable {
    case flexStart
    case center
    case flexEnd
    case spaceBetween
    case spaceAround
    case spaceEvenly
  }

  public enum AlignItems: String, Codable, CaseIterable, Sendable {
    case flexStart
    case center
    case flexEnd
    case stretch
    case baseline
  }

  public enum AlignSelf: String, Codable, CaseIterable, Sendable {
    case auto
    case flexStart
    case center
    case flexEnd
    case stretch
    case baseline
  }

  public enum PositionType: String, Codable, CaseIterable, Sendable {
    case relative
    case absolute
  }

  public enum LayoutValue: Equatable, Sendable {
    case points(Float)
    case percent(Float)
    case auto
  }
}

// MARK: - LayoutValue Codable

extension YogaLayout.LayoutValue: Codable {
  private enum CodingKeys: String, CodingKey {
    case points, percent, auto
  }

  public init(from decoder: Decoder) throws {
    // Handle string "auto"
    if let container = try? decoder.singleValueContainer(),
      let str = try? container.decode(String.self), str == "auto"
    {
      self = .auto
      return
    }

    let container = try decoder.container(keyedBy: CodingKeys.self)
    if let value = try container.decodeIfPresent(Float.self, forKey: .points) {
      self = .points(value)
    } else if let value = try container.decodeIfPresent(Float.self, forKey: .percent) {
      self = .percent(value)
    } else if container.contains(.auto) {
      self = .auto
    } else {
      throw DecodingError.dataCorrupted(
        .init(
          codingPath: decoder.codingPath,
          debugDescription: "Expected points, percent, or auto"
        )
      )
    }
  }

  public func encode(to encoder: Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    switch self {
    case .points(let value):
      try container.encode(value, forKey: .points)
    case .percent(let value):
      try container.encode(value, forKey: .percent)
    case .auto:
      try container.encode(true, forKey: .auto)
    }
  }
}
