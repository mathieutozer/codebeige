/// The type of a Classic Mac view component.
///
/// Each case maps to a CUIv binary resource tag for runtime rendering,
/// and provides metadata for the view editor UI (icon, display name, container status).
public enum ViewType: String, Codable, CaseIterable, Equatable, Hashable, Sendable {
  case vStack
  case hStack
  case text
  case button
  case checkbox
  case radioButton
  case textField
  case scrollView
  case separator
  case spacer
  case list
  case groupBox
  case progressBar
  case popupMenu
  case icon
  case textEditor
  case rectangle
  case image
  case outlineView
  case chasingArrows
  case columnListView
  case tabView
  case tabItem
  case datePicker

  /// CUIv binary resource type tag (big-endian UInt16).
  public var binaryTag: UInt16 {
    switch self {
    case .vStack: 0x0001
    case .hStack: 0x0002
    case .text: 0x0010
    case .button: 0x0011
    case .checkbox: 0x0012
    case .radioButton: 0x0013
    case .textField: 0x0014
    case .textEditor: 0x0015
    case .scrollView: 0x0003
    case .separator: 0x0020
    case .spacer: 0x0021
    case .list: 0x0004
    case .groupBox: 0x0005
    case .progressBar: 0x0022
    case .popupMenu: 0x0023
    case .icon: 0x0024
    case .rectangle: 0x0025
    case .image: 0x0026
    case .outlineView: 0x0030
    case .chasingArrows: 0x0031
    case .columnListView: 0x0032
    case .tabView: 0x0033
    case .tabItem: 0x0034
    case .datePicker: 0x0035
    }
  }

  /// Whether this view type can contain child views.
  public var isContainer: Bool {
    switch self {
    case .vStack, .hStack, .scrollView, .list, .groupBox, .tabView, .tabItem:
      true
    default:
      false
    }
  }

  /// Human-readable display name for the editor UI.
  public var displayName: String {
    switch self {
    case .vStack: "VStack"
    case .hStack: "HStack"
    case .text: "Text"
    case .button: "Button"
    case .checkbox: "Checkbox"
    case .radioButton: "Radio Button"
    case .textField: "Text Field"
    case .textEditor: "Text Editor"
    case .scrollView: "Scroll View"
    case .separator: "Separator"
    case .spacer: "Spacer"
    case .list: "List"
    case .groupBox: "Group Box"
    case .progressBar: "Progress Bar"
    case .popupMenu: "Popup Menu"
    case .icon: "Icon"
    case .rectangle: "Rectangle"
    case .image: "Image"
    case .outlineView: "Outline View"
    case .chasingArrows: "Chasing Arrows"
    case .columnListView: "Column List View"
    case .tabView: "Tab Bar"
    case .tabItem: "Tab Item"
    case .datePicker: "Date Picker"
    }
  }

  /// SF Symbol name for the editor sidebar and OmniBox.
  public var systemImage: String {
    switch self {
    case .vStack: "rectangle.split.1x2"
    case .hStack: "rectangle.split.2x1"
    case .text: "textformat"
    case .button: "button.horizontal"
    case .checkbox: "checkmark.square"
    case .radioButton: "circle.inset.filled"
    case .textField: "character.cursor.ibeam"
    case .textEditor: "text.alignleft"
    case .scrollView: "scroll"
    case .separator: "minus"
    case .spacer: "arrow.left.and.right"
    case .list: "list.bullet"
    case .groupBox: "rectangle.dashed"
    case .progressBar: "chart.bar.fill"
    case .popupMenu: "chevron.up.chevron.down"
    case .icon: "photo"
    case .rectangle: "rectangle"
    case .image: "photo"
    case .outlineView: "list.bullet.indent"
    case .chasingArrows: "arrow.triangle.2.circlepath"
    case .columnListView: "tablecells"
    case .tabView: "folder"
    case .tabItem: "label"
    case .datePicker: "calendar"
    }
  }

  /// Whether this view type supports a title/text property.
  public var hasTitle: Bool {
    switch self {
    case .text, .button, .checkbox, .radioButton, .popupMenu, .textEditor, .tabItem:
      true
    default:
      false
    }
  }

  /// Whether this view type supports a bold property.
  public var hasBold: Bool {
    switch self {
    case .text, .button:
      true
    default:
      false
    }
  }

  /// Whether this view type supports a font size property.
  public var hasFontSize: Bool {
    switch self {
    case .text, .button, .textEditor:
      true
    default:
      false
    }
  }

  /// Whether this view type supports a placeholder property.
  public var hasPlaceholder: Bool {
    switch self {
    case .textField, .textEditor:
      true
    default:
      false
    }
  }

  /// Whether this view type supports a button style property.
  public var hasButtonStyle: Bool {
    switch self {
    case .button:
      true
    default:
      false
    }
  }

  /// Short description for the OmniBox subtitle.
  public var description: String {
    switch self {
    case .vStack: "Vertical stack container"
    case .hStack: "Horizontal stack container"
    case .text: "Static text label"
    case .button: "Push button"
    case .checkbox: "Checkbox toggle"
    case .radioButton: "Radio button option"
    case .textField: "Editable text input"
    case .textEditor: "Multi-line text editor"
    case .scrollView: "Scrollable container"
    case .separator: "Horizontal divider line"
    case .spacer: "Flexible space"
    case .list: "Scrollable list container"
    case .groupBox: "Bordered group container"
    case .progressBar: "Progress indicator"
    case .popupMenu: "Popup menu selector"
    case .icon: "Icon image"
    case .rectangle: "Decorative rectangle"
    case .image: "Image placeholder"
    case .outlineView: "Hierarchical outline view"
    case .chasingArrows: "Animated loading spinner"
    case .columnListView: "Multi-column list view"
    case .tabView: "Folder tabs over one panel"
    case .tabItem: "One tab's title and content"
    case .datePicker: "Calendar date picker"
    }
  }
}
