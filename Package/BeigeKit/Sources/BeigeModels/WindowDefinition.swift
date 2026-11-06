import Foundation

/// A window resource in a Classic Mac application.
///
/// Each window contains its own view hierarchy tree rendered on the canvas.
public struct WindowDefinition: Codable, Equatable, Identifiable, Sendable {
  public var id: String
  public var title: String
  public var width: Int
  public var height: Int
  public var views: [ViewDefinition]
  /// A document window when nil: title bar, close box, grow box.
  public var style: WindowStyle?

  public var resolvedStyle: WindowStyle { style ?? .document }

  public init(
    id: String = UUID().uuidString,
    title: String = "Window",
    width: Int = 500,
    height: Int = 300,
    views: [ViewDefinition] = [],
    style: WindowStyle? = nil
  ) {
    self.style = style
    self.id = id
    self.title = title
    self.width = width
    self.height = height
    self.views = views
  }

  /// Creates a default window with optional title and views.
  public static func defaultWindow(
    title: String = "Window",
    views: [ViewDefinition] = []
  ) -> WindowDefinition {
    WindowDefinition(title: title, views: views)
  }
}

/// How a window looks and behaves on the Mac.
public enum WindowStyle: String, Codable, CaseIterable, Equatable, Sendable {
  /// A document window: close box, zoom box and grow box.
  case document
  /// A movable modal dialog: a grey window with a title bar to drag it by
  /// and no close box; the app's other windows ignore clicks until it goes.
  case dialog

  public var title: String {
    switch self {
    case .document: "Document Window"
    case .dialog: "Movable Modal Dialog"
    }
  }
}
