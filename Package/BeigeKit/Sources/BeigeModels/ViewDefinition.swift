import Foundation

/// A node in the view hierarchy tree.
///
/// View definitions form a recursive tree structure where container types
/// (VStack, HStack, ScrollView, List, GroupBox) can have children.
/// Each definition can optionally reference a binding and/or action by ID.
public struct ViewDefinition: Codable, Equatable, Identifiable, Sendable {
  public var id: String
  public var type: ViewType
  public var name: String
  public var layout: YogaLayout
  public var properties: ViewProperties
  public var bindingId: String?
  public var actionId: String?
  public var children: [ViewDefinition]

  public init(
    id: String = UUID().uuidString,
    type: ViewType,
    name: String = "",
    layout: YogaLayout = YogaLayout(),
    properties: ViewProperties = ViewProperties(),
    bindingId: String? = nil,
    actionId: String? = nil,
    children: [ViewDefinition] = []
  ) {
    self.id = id
    self.type = type
    self.name = name.isEmpty ? type.displayName : name
    self.layout = layout
    self.properties = properties
    self.bindingId = bindingId
    self.actionId = actionId
    self.children = children
  }
}
