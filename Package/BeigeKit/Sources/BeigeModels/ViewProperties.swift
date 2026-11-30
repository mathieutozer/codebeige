/// Cell type for prototype cells in a ColumnListView column.
public enum CellType: String, Codable, CaseIterable, Equatable, Sendable {
  /// Empty cell (no content).
  case empty
  /// Text cell.
  case text
  /// Checkbox cell.
  case checkbox

  /// Human-readable name for the inspector UI.
  public var displayName: String {
    switch self {
    case .empty: "Empty"
    case .text: "Text"
    case .checkbox: "Checkbox"
    }
  }

  /// SF Symbol name for the inspector UI.
  public var systemImage: String {
    switch self {
    case .empty: "square.dashed"
    case .text: "textformat"
    case .checkbox: "checkmark.square"
    }
  }
}

/// Column definition for ColumnListView.
///
/// Encoded in CUIv properties as: pascal string id, pascal string title,
/// UInt16 width, UInt8 alignment, UInt8 cellType, UInt8 cellFlags.
public struct ColumnDefinition: Codable, Equatable, Sendable {
  /// Column identifier.
  public var id: String

  /// Column header title.
  public var title: String

  /// Column width in points.
  public var width: Int

  /// Column alignment: 0=left, 1=center, 2=right.
  public var alignment: Int

  /// Prototype cell type for this column.
  public var cellType: CellType

  /// Whether the cell content is editable.
  public var isEditable: Bool

  /// Sample text to display in the canvas preview.
  public var sampleText: String

  /// ID of a root view to use as a custom prototype cell.
  /// When set, overrides ``cellType`` for rendering.
  public var prototypeViewId: String?

  /// Flex grow factor for distributing remaining column width.
  /// Columns with flexGrow > 0 expand to fill available space.
  public var flexGrow: Float?

  public init(
    id: String,
    title: String = "",
    width: Int = 100,
    alignment: Int = 0,
    cellType: CellType = .text,
    isEditable: Bool = false,
    sampleText: String = "",
    prototypeViewId: String? = nil,
    flexGrow: Float? = nil
  ) {
    self.id = id
    self.title = title
    self.width = width
    self.alignment = alignment
    self.cellType = cellType
    self.isEditable = isEditable
    self.sampleText = sampleText
    self.prototypeViewId = prototypeViewId
    self.flexGrow = flexGrow
  }

  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    id = try container.decode(String.self, forKey: .id)
    title = try container.decodeIfPresent(String.self, forKey: .title) ?? ""
    width = try container.decodeIfPresent(Int.self, forKey: .width) ?? 100
    alignment = try container.decodeIfPresent(Int.self, forKey: .alignment) ?? 0
    cellType = try container.decodeIfPresent(CellType.self, forKey: .cellType) ?? .text
    isEditable = try container.decodeIfPresent(Bool.self, forKey: .isEditable) ?? false
    sampleText = try container.decodeIfPresent(String.self, forKey: .sampleText) ?? ""
    prototypeViewId = try container.decodeIfPresent(String.self, forKey: .prototypeViewId)
    flexGrow = try container.decodeIfPresent(Float.self, forKey: .flexGrow)
  }

  private enum CodingKeys: String, CodingKey {
    case id, title, width, alignment, cellType, isEditable, sampleText, prototypeViewId, flexGrow
  }
}

/// Visual style of a button control.
///
/// Encoded as a 3-bit field (bits 5-7) in the CUIv binary flags word.
public enum ClassicButtonStyle: String, Codable, CaseIterable, Equatable, Sendable {
  /// Standard Mac OS push button (procID 0 / pushButProc).
  case pushButton

  /// Human-readable name for the inspector UI.
  public var displayName: String {
    switch self {
    case .pushButton: "Push Button"
    }
  }
}

/// Type-specific properties for a view component.
///
/// Only the properties relevant to a given ``ViewType`` are populated;
/// the rest remain nil. This allows a single struct to serve all view types.
public struct ViewProperties: Codable, Equatable, Sendable {
  /// Text content for labels, buttons, group box titles.
  public var title: String?

  /// Whether text is bold.
  public var bold: Bool?

  /// Font size in points.
  public var fontSize: Int?

  /// Whether this is the default button (drawn with bold outline).
  public var isDefault: Bool?

  /// Button visual style.
  public var buttonStyle: ClassicButtonStyle?

  /// Checkbox/radio checked state.
  public var isChecked: Bool?

  /// Placeholder text for text fields.
  public var placeholder: String?

  /// Progress bar value (0.0 to 1.0).
  public var progress: Float?

  /// Popup menu option strings.
  public var options: [String]?

  /// Group box title.
  public var groupTitle: String?

  /// Stack spacing in points.
  public var spacing: Int?

  /// Whether the text editor is read-only.
  public var readOnly: Bool?

  /// Whether the view shows a border.
  public var showsBorder: Bool?

  /// OutlineView row height in points.
  public var rowHeight: Int?

  /// OutlineView indent width in points.
  public var indentWidth: Int?

  /// ColumnListView column definitions.
  public var columns: [ColumnDefinition]?

  /// Selection mode: 0=none, 1=single, 2=multiple.
  public var selectionMode: Int?

  /// Whether the list is hierarchical.
  public var isHierarchical: Bool?

  /// Whether the column list shows column headers.
  public var showsHeaders: Bool?

  /// Whether the control is focused (has keyboard focus ring).
  public var isFocused: Bool?

  /// Whether the progress bar shows an indeterminate (barber-pole) pattern.
  public var isIndeterminate: Bool?

  /// DatePicker's initial year. Nil or a zero year means today.
  public var year: Int?

  /// DatePicker's initial month, 1-12. Nil or zero means today.
  public var month: Int?

  /// DatePicker's initial day, 1-31. Nil or zero means today.
  public var day: Int?

  /// TabBar's initially selected tab index (the first, by default).
  public var selectedIndex: Int?

  public init(
    title: String? = nil,
    bold: Bool? = nil,
    fontSize: Int? = nil,
    isDefault: Bool? = nil,
    buttonStyle: ClassicButtonStyle? = nil,
    isChecked: Bool? = nil,
    placeholder: String? = nil,
    progress: Float? = nil,
    options: [String]? = nil,
    groupTitle: String? = nil,
    spacing: Int? = nil,
    readOnly: Bool? = nil,
    showsBorder: Bool? = nil,
    rowHeight: Int? = nil,
    indentWidth: Int? = nil,
    columns: [ColumnDefinition]? = nil,
    selectionMode: Int? = nil,
    isHierarchical: Bool? = nil,
    showsHeaders: Bool? = nil,
    isFocused: Bool? = nil,
    isIndeterminate: Bool? = nil,
    year: Int? = nil,
    month: Int? = nil,
    day: Int? = nil,
    selectedIndex: Int? = nil
  ) {
    self.title = title
    self.bold = bold
    self.fontSize = fontSize
    self.isDefault = isDefault
    self.buttonStyle = buttonStyle
    self.isChecked = isChecked
    self.placeholder = placeholder
    self.progress = progress
    self.options = options
    self.groupTitle = groupTitle
    self.spacing = spacing
    self.readOnly = readOnly
    self.showsBorder = showsBorder
    self.rowHeight = rowHeight
    self.indentWidth = indentWidth
    self.columns = columns
    self.selectionMode = selectionMode
    self.isHierarchical = isHierarchical
    self.showsHeaders = showsHeaders
    self.isFocused = isFocused
    self.isIndeterminate = isIndeterminate
    self.year = year
    self.month = month
    self.day = day
    self.selectedIndex = selectedIndex
  }
}
