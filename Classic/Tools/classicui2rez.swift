#!/usr/bin/env swift  // classicui2rez - Convert .classicui JSON documents to Rez source (.r)  //  // Usage: swift classicui2rez.swift <input.classicui> [output.r]  //        If output is omitted, writes to stdout.  //  // Supports v1 (menus only) and v2 (menus + windows with view trees).
import Foundation

// MARK: - Model Types (matching BeigeModels)

struct AppInfo: Codable {
  var name: String
  var creator: String
  var preferredMemory: Int
  var minimumMemory: Int
}

struct MenuItem: Codable {
  var id: String
  var title: String
  var shortcut: String?
  var actionId: String?
  var isSeparator: Bool
  var enabled: Bool
  var hasCheckMark: Bool
}

struct MenuDefinition: Codable {
  var id: String
  var title: String
  var menuType: MenuType
  var items: [MenuItem]

  enum MenuType: String, Codable {
    case apple
    case standard
  }
}

enum ClassicButtonStyle: String, Codable {
  case pushButton
}

enum CellType: String, Codable {
  case empty, text, checkbox
}

struct ColumnDefinition: Codable {
  var id: String
  var title: String
  var width: Int
  var alignment: Int
  var cellType: CellType
  var isEditable: Bool
  var sampleText: String
  var prototypeViewId: String?
  var flexGrow: Float?

  init(
    id: String, title: String = "", width: Int = 100, alignment: Int = 0,
    cellType: CellType = .text, isEditable: Bool = false, sampleText: String = "",
    prototypeViewId: String? = nil, flexGrow: Float? = nil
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

  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    id = try c.decode(String.self, forKey: .id)
    title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
    width = try c.decodeIfPresent(Int.self, forKey: .width) ?? 100
    alignment = try c.decodeIfPresent(Int.self, forKey: .alignment) ?? 0
    cellType = try c.decodeIfPresent(CellType.self, forKey: .cellType) ?? .text
    isEditable = try c.decodeIfPresent(Bool.self, forKey: .isEditable) ?? false
    sampleText = try c.decodeIfPresent(String.self, forKey: .sampleText) ?? ""
    prototypeViewId = try c.decodeIfPresent(String.self, forKey: .prototypeViewId)
    flexGrow = try c.decodeIfPresent(Float.self, forKey: .flexGrow)
  }

  private enum CodingKeys: String, CodingKey {
    case id, title, width, alignment, cellType, isEditable, sampleText, prototypeViewId, flexGrow
  }
}

struct ViewProperties: Codable {
  var title: String?
  var bold: Bool?
  var fontSize: Int?
  var isDefault: Bool?
  var buttonStyle: ClassicButtonStyle?
  var isChecked: Bool?
  var placeholder: String?
  var progress: Float?
  var options: [String]?
  var groupTitle: String?
  var spacing: Int?
  var readOnly: Bool?
  var showsBorder: Bool?
  var rowHeight: Int?
  var indentWidth: Int?
  var columns: [ColumnDefinition]?
  var selectionMode: Int?
  var isHierarchical: Bool?
  var showsHeaders: Bool?
  var isFocused: Bool?
  var isIndeterminate: Bool?
}

enum ViewType: String, Codable {
  case vStack, hStack, text, button, checkbox, radioButton, textField
  case textEditor
  case scrollView, separator, spacer, list, groupBox
  case progressBar, popupMenu, icon
  case rectangle, image
  case outlineView
  case chasingArrows
  case columnListView

  var binaryTag: UInt16 {
    switch self {
    case .vStack: return 0x0001
    case .hStack: return 0x0002
    case .scrollView: return 0x0003
    case .list: return 0x0004
    case .groupBox: return 0x0005
    case .text: return 0x0010
    case .button: return 0x0011
    case .checkbox: return 0x0012
    case .radioButton: return 0x0013
    case .textField: return 0x0014
    case .textEditor: return 0x0015
    case .separator: return 0x0020
    case .spacer: return 0x0021
    case .progressBar: return 0x0022
    case .popupMenu: return 0x0023
    case .icon: return 0x0024
    case .rectangle: return 0x0025
    case .image: return 0x0026
    case .outlineView: return 0x0030
    case .chasingArrows: return 0x0031
    case .columnListView: return 0x0032
    }
  }
}

enum LayoutValue: Codable, Equatable {
  case points(Float)
  case percent(Float)
  case auto

  init(from decoder: Decoder) throws {
    let container = try decoder.singleValueContainer()
    if let str = try? container.decode(String.self), str == "auto" {
      self = .auto
      return
    }
    let obj = try decoder.container(keyedBy: LayoutValueKeys.self)
    if let v = try obj.decodeIfPresent(Float.self, forKey: .points) {
      self = .points(v)
    } else if let v = try obj.decodeIfPresent(Float.self, forKey: .percent) {
      self = .percent(v)
    } else {
      self = .auto
    }
  }

  func encode(to encoder: Encoder) throws {
    switch self {
    case .points(let v):
      var c = encoder.container(keyedBy: LayoutValueKeys.self)
      try c.encode(v, forKey: .points)
    case .percent(let v):
      var c = encoder.container(keyedBy: LayoutValueKeys.self)
      try c.encode(v, forKey: .percent)
    case .auto:
      var c = encoder.singleValueContainer()
      try c.encode("auto")
    }
  }

  enum LayoutValueKeys: String, CodingKey {
    case points, percent
  }
}

struct YogaLayout: Codable {
  var flexDirection: FlexDirection?
  var justifyContent: JustifyContent?
  var alignItems: AlignItems?
  var alignSelf: AlignSelf?
  var flexGrow: Float?
  var flexShrink: Float?

  var width: LayoutValue?
  var height: LayoutValue?
  var minWidth: LayoutValue?
  var minHeight: LayoutValue?
  var maxWidth: LayoutValue?
  var maxHeight: LayoutValue?

  var marginTop: LayoutValue?
  var marginBottom: LayoutValue?
  var marginLeft: LayoutValue?
  var marginRight: LayoutValue?

  var paddingTop: LayoutValue?
  var paddingBottom: LayoutValue?
  var paddingLeft: LayoutValue?
  var paddingRight: LayoutValue?

  var gap: Float?

  var positionType: PositionType?
  var positionTop: LayoutValue?
  var positionBottom: LayoutValue?
  var positionLeft: LayoutValue?
  var positionRight: LayoutValue?

  enum FlexDirection: String, Codable {
    case column, row, columnReverse, rowReverse
  }

  enum JustifyContent: String, Codable {
    case flexStart, center, flexEnd, spaceBetween, spaceAround, spaceEvenly
  }

  enum AlignItems: String, Codable {
    case flexStart, center, flexEnd, stretch, baseline
  }

  enum AlignSelf: String, Codable {
    case auto, flexStart, center, flexEnd, stretch, baseline
  }

  enum PositionType: String, Codable {
    case relative, absolute
  }
}

struct ViewDefinition: Codable {
  var id: String
  var type: ViewType
  var name: String
  var layout: YogaLayout
  var properties: ViewProperties
  var bindingId: String?
  var actionId: String?
  var children: [ViewDefinition]

  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    id = try c.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
    type = try c.decode(ViewType.self, forKey: .type)
    name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
    layout = try c.decodeIfPresent(YogaLayout.self, forKey: .layout) ?? YogaLayout()
    properties =
      try c.decodeIfPresent(ViewProperties.self, forKey: .properties)
      ?? ViewProperties()
    bindingId = try c.decodeIfPresent(String.self, forKey: .bindingId)
    actionId = try c.decodeIfPresent(String.self, forKey: .actionId)
    children = try c.decodeIfPresent([ViewDefinition].self, forKey: .children) ?? []
  }

  private enum CodingKeys: String, CodingKey {
    case id, type, name, layout, properties, bindingId, actionId, children
  }
}

struct WindowDefinition: Codable {
  var id: String
  var title: String
  var width: Int
  var height: Int
  var views: [ViewDefinition]

  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    id = try c.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
    title = try c.decodeIfPresent(String.self, forKey: .title) ?? "Window"
    width = try c.decodeIfPresent(Int.self, forKey: .width) ?? 500
    height = try c.decodeIfPresent(Int.self, forKey: .height) ?? 300
    views = try c.decodeIfPresent([ViewDefinition].self, forKey: .views) ?? []
  }

  private enum CodingKeys: String, CodingKey {
    case id, title, width, height, views
  }
}

struct BindingDefinition: Codable {
  var id: String
}

struct ActionDefinition: Codable {
  var id: String
}

struct BeigeProject: Codable {
  var version: Int
  var appInfo: AppInfo
  var menus: [MenuDefinition]
  var windows: [WindowDefinition]
  var prototypeViews: [ViewDefinition]

  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    version = try c.decode(Int.self, forKey: .version)
    appInfo = try c.decode(AppInfo.self, forKey: .appInfo)
    menus = try c.decode([MenuDefinition].self, forKey: .menus)
    prototypeViews =
      try c.decodeIfPresent([ViewDefinition].self, forKey: .prototypeViews) ?? []

    if let w = try c.decodeIfPresent([WindowDefinition].self, forKey: .windows) {
      windows = w
    } else {
      windows = []
    }
  }

  private enum CodingKeys: String, CodingKey {
    case version, appInfo, menus, windows, prototypeViews
  }
}

// MARK: - Binary Encoding Helpers

func appendUInt16(_ value: UInt16, to data: inout Data) {
  var bigEndian = value.bigEndian
  data.append(Data(bytes: &bigEndian, count: 2))
}

func appendFloat32(_ value: Float, to data: inout Data) {
  var bigEndian = value.bitPattern.bigEndian
  data.append(Data(bytes: &bigEndian, count: 4))
}

func appendPascalString(_ string: String, to data: inout Data) {
  let utf8 = Array(string.utf8)
  let length = UInt8(min(utf8.count, 255))
  data.append(length)
  if length > 0 {
    data.append(contentsOf: utf8.prefix(Int(length)))
  }
}

// MARK: - CUIv Encoder (View Tree Binary)

func encodeCUIvViewTree(
  _ view: ViewDefinition,
  rootViews: [ViewDefinition] = []
) -> Data {
  var data = Data()
  encodeCUIvNode(view, into: &data, rootViews: rootViews)
  return data
}

func encodeCUIvNode(
  _ view: ViewDefinition,
  into data: inout Data,
  rootViews: [ViewDefinition] = []
) {
  appendUInt16(view.type.binaryTag, to: &data)

  var propsBuf = Data()
  encodeCUIvProperties(view, into: &propsBuf, rootViews: rootViews)
  appendUInt16(UInt16(min(propsBuf.count, Int(UInt16.max))), to: &data)
  data.append(propsBuf)

  var layoutBuf = Data()
  encodeCUIvLayout(view.layout, into: &layoutBuf)
  appendUInt16(UInt16(min(layoutBuf.count, Int(UInt16.max))), to: &data)
  data.append(layoutBuf)

  appendUInt16(UInt16(view.children.count), to: &data)

  for child in view.children {
    encodeCUIvNode(child, into: &data, rootViews: rootViews)
  }
}

func encodeCUIvProperties(
  _ view: ViewDefinition,
  into data: inout Data,
  rootViews: [ViewDefinition] = []
) {
  let props = view.properties

  appendPascalString(view.name, to: &data)
  appendPascalString(props.title ?? "", to: &data)

  // Bits 0-4: boolean properties, bits 5-7: button style (3 bits, 0-7),
  // bit 8: isIndeterminate
  var flags: UInt16 = 0
  if props.bold == true { flags |= 0x0001 }
  if props.isDefault == true { flags |= 0x0002 }
  if props.isChecked == true { flags |= 0x0004 }
  if props.readOnly == true { flags |= 0x0008 }
  if props.showsBorder == true { flags |= 0x0010 }
  if let buttonStyle = props.buttonStyle {
    let styleValue: UInt16 =
      switch buttonStyle {
      case .pushButton: 0
      }
    flags |= (styleValue & 0x07) << 5
  }
  if props.isIndeterminate == true { flags |= 0x0100 }
  appendUInt16(flags, to: &data)

  appendUInt16(UInt16(props.fontSize ?? 0), to: &data)
  appendUInt16(UInt16(props.spacing ?? 0), to: &data)

  appendPascalString(props.placeholder ?? "", to: &data)

  appendUInt16(UInt16(clamping: props.progress.map { Int($0 * 100) } ?? 0), to: &data)

  let options = props.options ?? []
  appendUInt16(UInt16(options.count), to: &data)
  for option in options {
    appendPascalString(option, to: &data)
  }

  appendPascalString(props.groupTitle ?? "", to: &data)

  // Binding and action IDs (for resource binding)
  appendPascalString(view.bindingId ?? "", to: &data)
  appendPascalString(view.actionId ?? "", to: &data)

  // Column list properties (backward-compatible: reader checks ptr < propsEnd)
  let columns = props.columns ?? []
  data.append(UInt8(columns.count))
  for col in columns {
    appendPascalString(col.id, to: &data)
    appendPascalString(col.title, to: &data)
    appendUInt16(UInt16(col.width), to: &data)
    data.append(UInt8(col.alignment))

    // Cell type: 0=empty, 1=text, 2=checkbox, 3=custom prototype
    let protoView: ViewDefinition? =
      col.prototypeViewId.flatMap { pid in
        rootViews.first(where: { $0.id == pid })
      }
    if let protoView {
      data.append(UInt8(3))
      var cellFlags: UInt8 = 0
      if col.isEditable { cellFlags |= 0x01 }
      if (col.flexGrow ?? 0) > 0 { cellFlags |= 0x02 }
      data.append(cellFlags)
      if cellFlags & 0x02 != 0 {
        data.append(UInt8(min(255, max(1, Int(col.flexGrow ?? 1)))))
      }
      var protoData = Data()
      encodeCUIvNode(protoView, into: &protoData, rootViews: rootViews)
      appendUInt16(UInt16(min(protoData.count, Int(UInt16.max))), to: &data)
      data.append(protoData)
    } else {
      let cellTypeValue: UInt8
      switch col.cellType {
      case .empty: cellTypeValue = 0
      case .text: cellTypeValue = 1
      case .checkbox: cellTypeValue = 2
      }
      data.append(cellTypeValue)
      var cellFlags: UInt8 = 0
      if col.isEditable { cellFlags |= 0x01 }
      if (col.flexGrow ?? 0) > 0 { cellFlags |= 0x02 }
      data.append(cellFlags)
      if cellFlags & 0x02 != 0 {
        data.append(UInt8(min(255, max(1, Int(col.flexGrow ?? 1)))))
      }
    }
  }

  // Selection mode
  data.append(UInt8(props.selectionMode ?? 1))

  // Flags: bit 0 = showsBorder, bit 1 = isHierarchical, bit 2 = showsHeaders
  var columnListFlags: UInt8 = 0
  if props.showsBorder == true { columnListFlags |= 0x01 }
  if props.isHierarchical == true { columnListFlags |= 0x02 }
  if props.showsHeaders == true { columnListFlags |= 0x04 }
  data.append(columnListFlags)
}

// Layout TLV tags
let kTagFlexDirection: UInt8 = 0x01
let kTagJustifyContent: UInt8 = 0x02
let kTagAlignItems: UInt8 = 0x03
let kTagAlignSelf: UInt8 = 0x04
let kTagFlexGrow: UInt8 = 0x05
let kTagFlexShrink: UInt8 = 0x06
let kTagWidth: UInt8 = 0x10
let kTagHeight: UInt8 = 0x11
let kTagMinWidth: UInt8 = 0x12
let kTagMinHeight: UInt8 = 0x13
let kTagMaxWidth: UInt8 = 0x14
let kTagMaxHeight: UInt8 = 0x15
let kTagMarginTop: UInt8 = 0x20
let kTagMarginBottom: UInt8 = 0x21
let kTagMarginLeft: UInt8 = 0x22
let kTagMarginRight: UInt8 = 0x23
let kTagPaddingTop: UInt8 = 0x30
let kTagPaddingBottom: UInt8 = 0x31
let kTagPaddingLeft: UInt8 = 0x32
let kTagPaddingRight: UInt8 = 0x33
let kTagGap: UInt8 = 0x40
let kTagPositionType: UInt8 = 0x41
let kTagPositionTop: UInt8 = 0x50
let kTagPositionBottom: UInt8 = 0x51
let kTagPositionLeft: UInt8 = 0x52
let kTagPositionRight: UInt8 = 0x53

func appendLayoutValue(_ value: LayoutValue, tag: UInt8, to data: inout Data) {
  data.append(tag)
  switch value {
  case .points(let v):
    data.append(0x00)
    appendFloat32(v, to: &data)
  case .percent(let v):
    data.append(0x01)
    appendFloat32(v, to: &data)
  case .auto:
    data.append(0x02)
    appendFloat32(0, to: &data)
  }
}

func encodeCUIvLayout(_ layout: YogaLayout, into data: inout Data) {
  if let dir = layout.flexDirection {
    data.append(kTagFlexDirection)
    let v: UInt8
    switch dir {
    case .column: v = 0
    case .row: v = 1
    case .columnReverse: v = 2
    case .rowReverse: v = 3
    }
    data.append(v)
  }

  if let jc = layout.justifyContent {
    data.append(kTagJustifyContent)
    let v: UInt8
    switch jc {
    case .flexStart: v = 0
    case .center: v = 1
    case .flexEnd: v = 2
    case .spaceBetween: v = 3
    case .spaceAround: v = 4
    case .spaceEvenly: v = 5
    }
    data.append(v)
  }

  if let ai = layout.alignItems {
    data.append(kTagAlignItems)
    let v: UInt8
    switch ai {
    case .flexStart: v = 0
    case .center: v = 1
    case .flexEnd: v = 2
    case .stretch: v = 3
    case .baseline: v = 4
    }
    data.append(v)
  }

  if let aself = layout.alignSelf {
    data.append(kTagAlignSelf)
    let v: UInt8
    switch aself {
    case .auto: v = 0
    case .flexStart: v = 1
    case .center: v = 2
    case .flexEnd: v = 3
    case .stretch: v = 4
    case .baseline: v = 5
    }
    data.append(v)
  }

  if let fg = layout.flexGrow {
    data.append(kTagFlexGrow)
    appendFloat32(fg, to: &data)
  }

  if let fs = layout.flexShrink {
    data.append(kTagFlexShrink)
    appendFloat32(fs, to: &data)
  }

  if let v = layout.width { appendLayoutValue(v, tag: kTagWidth, to: &data) }
  if let v = layout.height { appendLayoutValue(v, tag: kTagHeight, to: &data) }
  if let v = layout.minWidth { appendLayoutValue(v, tag: kTagMinWidth, to: &data) }
  if let v = layout.minHeight { appendLayoutValue(v, tag: kTagMinHeight, to: &data) }
  if let v = layout.maxWidth { appendLayoutValue(v, tag: kTagMaxWidth, to: &data) }
  if let v = layout.maxHeight { appendLayoutValue(v, tag: kTagMaxHeight, to: &data) }

  if let v = layout.marginTop { appendLayoutValue(v, tag: kTagMarginTop, to: &data) }
  if let v = layout.marginBottom { appendLayoutValue(v, tag: kTagMarginBottom, to: &data) }
  if let v = layout.marginLeft { appendLayoutValue(v, tag: kTagMarginLeft, to: &data) }
  if let v = layout.marginRight { appendLayoutValue(v, tag: kTagMarginRight, to: &data) }

  if let v = layout.paddingTop { appendLayoutValue(v, tag: kTagPaddingTop, to: &data) }
  if let v = layout.paddingBottom { appendLayoutValue(v, tag: kTagPaddingBottom, to: &data) }
  if let v = layout.paddingLeft { appendLayoutValue(v, tag: kTagPaddingLeft, to: &data) }
  if let v = layout.paddingRight { appendLayoutValue(v, tag: kTagPaddingRight, to: &data) }

  if let g = layout.gap {
    data.append(kTagGap)
    appendFloat32(g, to: &data)
  }

  if let posType = layout.positionType {
    data.append(kTagPositionType)
    let v: UInt8 = posType == .relative ? 0 : 1
    data.append(v)
  }

  if let v = layout.positionTop { appendLayoutValue(v, tag: kTagPositionTop, to: &data) }
  if let v = layout.positionBottom { appendLayoutValue(v, tag: kTagPositionBottom, to: &data) }
  if let v = layout.positionLeft { appendLayoutValue(v, tag: kTagPositionLeft, to: &data) }
  if let v = layout.positionRight { appendLayoutValue(v, tag: kTagPositionRight, to: &data) }
}

// MARK: - CUIw Encoder (Window Binary)

func encodeCUIwWindow(_ window: WindowDefinition, contentViewResID: Int) -> Data {
  var data = Data()

  appendUInt16(1, to: &data)
  appendPascalString(window.title, to: &data)
  appendUInt16(UInt16(clamping: window.width), to: &data)
  appendUInt16(UInt16(clamping: window.height), to: &data)
  appendUInt16(0, to: &data)  // procID = documentProc
  appendUInt16(0x0001, to: &data)  // flags: hasGoAway
  appendUInt16(UInt16(clamping: contentViewResID), to: &data)

  return data
}

// MARK: - Hex Formatter

func formatAsRezHex(_ data: Data) -> [String] {
  let bytesPerLine = 16
  var lines: [String] = []

  for offset in stride(from: 0, to: data.count, by: bytesPerLine) {
    let end = min(offset + bytesPerLine, data.count)
    let chunk = data[offset..<end]

    var hexPairs: [String] = []
    let bytes = Array(chunk)
    for i in stride(from: 0, to: bytes.count, by: 2) {
      if i + 1 < bytes.count {
        hexPairs.append(String(format: "%02X%02X", bytes[i], bytes[i + 1]))
      } else {
        hexPairs.append(String(format: "%02X", bytes[i]))
      }
    }

    lines.append("$\"\(hexPairs.joined(separator: " "))\"")
  }

  return lines
}

// MARK: - Rez Generator

func escapeRezString(_ string: String) -> String {
  string
    .replacingOccurrences(of: "\\", with: "\\\\")
    .replacingOccurrences(of: "\"", with: "\\\"")
}

func formatMemory(_ bytes: Int) -> String {
  let mb = bytes / (1024 * 1024)
  if bytes % (1024 * 1024) == 0 && mb > 0 { return "\(mb) * 1024 * 1024" }
  let kb = bytes / 1024
  if bytes % 1024 == 0 && kb > 0 { return "\(kb) * 1024" }
  return "\(bytes)"
}

func generateSIZE(from appInfo: AppInfo) -> [String] {
  [
    "resource 'SIZE' (-1) {",
    "    reserved,",
    "    ignoreSuspendResumeEvents,",
    "    reserved,",
    "    cannotBackground,",
    "    needsActivateOnFGSwitch,",
    "    backgroundAndForeground,",
    "    dontGetFrontClicks,",
    "    ignoreChildDiedEvents,",
    "    is32BitCompatible,",
    "    notHighLevelEventAware,",
    "    onlyLocalHLEvents,",
    "    notStationeryAware,",
    "    dontUseTextEditServices,",
    "    reserved,",
    "    reserved,",
    "    reserved,",
    "    \(formatMemory(appInfo.preferredMemory)),  /* preferred memory (\(appInfo.preferredMemory / (1024 * 1024)) MB) */",
    "    \(formatMemory(appInfo.minimumMemory))   /* minimum memory (\(appInfo.minimumMemory / (1024 * 1024)) MB) */",
    "};",
  ]
}

func generateMenuBar(from menus: [MenuDefinition]) -> [String] {
  let ids = menus.enumerated().map { "\(128 + $0.offset)" }
  return [
    "resource 'MBAR' (128) {",
    "    { \(ids.joined(separator: ", ")) }",
    "};",
  ]
}

func generateMenu(_ menu: MenuDefinition, resourceId: Int) -> [String] {
  var lines: [String] = []

  let title = menu.menuType == .apple ? "Apple" : menu.title
  let rezName = escapeRezString(title)

  var enableFlags: UInt32 = 0x7FFF_FFFF
  for (index, item) in menu.items.enumerated() {
    if !item.enabled && !item.isSeparator {
      enableFlags &= ~(1 << UInt32(index + 1))
    }
  }
  let enableString = String(format: "0x%08X", enableFlags)
  let titleField = menu.menuType == .apple ? "apple" : "\"\(rezName)\""

  lines.append("resource 'MENU' (\(resourceId), \"\(rezName)\") {")
  lines.append("    \(resourceId), textMenuProc, \(enableString), enabled, \(titleField),")
  lines.append("    {")

  for item in menu.items {
    if item.isSeparator {
      lines.append("        \"-\", noIcon, noKey, noMark, plain,")
    } else {
      let itemTitle = escapeRezString(item.title)
      let key = item.shortcut.map { "\"\(escapeRezString($0))\"" } ?? "noKey"
      let mark = item.hasCheckMark ? "check" : "noMark"
      lines.append("        \"\(itemTitle)\", noIcon, \(key), \(mark), plain,")
    }
  }

  lines.append("    }")
  lines.append("};")
  return lines
}

func generateWindows(from windows: [WindowDefinition]) -> [String] {
  var lines: [String] = []

  for (index, window) in windows.enumerated() {
    let resID = 128 + index
    let rezName = escapeRezString(window.title)

    // Encode CUIw (window definition)
    let windowData = encodeCUIwWindow(window, contentViewResID: resID)
    let windowHex = formatAsRezHex(windowData)

    lines.append("data 'CUIw' (\(resID), \"\(rezName)\") {")
    for hexLine in windowHex {
      lines.append("    \(hexLine)")
    }
    lines.append("};")
    lines.append("")

    // Build root view
    guard !window.views.isEmpty else { continue }
    let rootView = window.views[0]

    // Encode CUIv (view tree)
    let viewData = encodeCUIvViewTree(rootView, rootViews: window.views + project.prototypeViews)
    let viewHex = formatAsRezHex(viewData)

    lines.append("data 'CUIv' (\(resID), \"\(rezName)\") {")
    for hexLine in viewHex {
      lines.append("    \(hexLine)")
    }
    lines.append("};")
    lines.append("")
  }

  return lines
}

// MARK: - CUMa Encoder (Menu Actions Binary)

func encodeCUMa(from menus: [MenuDefinition]) -> Data {
  var data = Data()

  // Version
  appendUInt16(1, to: &data)

  // Collect entries
  struct CUMaEntry {
    var menuID: UInt16
    var itemNum: UInt16
    var isAppleMenu: Bool
    var actionId: String
  }

  var entries: [CUMaEntry] = []
  for (menuIndex, menu) in menus.enumerated() {
    let menuID = UInt16(128 + menuIndex)
    for (itemIndex, item) in menu.items.enumerated() {
      let itemNum = UInt16(itemIndex + 1)
      guard !item.isSeparator,
        let actionId = item.actionId,
        !actionId.isEmpty
      else { continue }
      entries.append(
        CUMaEntry(
          menuID: menuID, itemNum: itemNum,
          isAppleMenu: menu.menuType == .apple, actionId: actionId))
    }
  }

  // Entry count
  appendUInt16(UInt16(entries.count), to: &data)

  for entry in entries {
    appendUInt16(entry.menuID, to: &data)
    appendUInt16(entry.itemNum, to: &data)
    var flags: UInt8 = 0
    if entry.isAppleMenu { flags |= 0x01 }
    data.append(flags)
    appendPascalString(entry.actionId, to: &data)
  }

  return data
}

func generateMenuActions(from menus: [MenuDefinition]) -> [String] {
  let data = encodeCUMa(from: menus)
  let hexLines = formatAsRezHex(data)

  var lines: [String] = []
  lines.append("data 'CUMa' (128, \"Menu Actions\") {")
  for hexLine in hexLines {
    lines.append("    \(hexLine)")
  }
  lines.append("};")
  return lines
}

func generate(from project: BeigeProject) -> String {
  var lines: [String] = []

  lines.append("/* Auto-generated by classicui2rez - DO NOT EDIT */")
  lines.append("")
  lines.append("#include \"Processes.r\"")
  if !project.menus.isEmpty {
    lines.append("#include \"Menus.r\"")
  }
  lines.append("")

  lines.append(contentsOf: generateSIZE(from: project.appInfo))
  lines.append("")

  if !project.menus.isEmpty {
    lines.append(contentsOf: generateMenuBar(from: project.menus))
    lines.append("")
    for (index, menu) in project.menus.enumerated() {
      lines.append(contentsOf: generateMenu(menu, resourceId: 128 + index))
      lines.append("")
    }
    lines.append(contentsOf: generateMenuActions(from: project.menus))
    lines.append("")
  }

  if !project.windows.isEmpty {
    lines.append(contentsOf: generateWindows(from: project.windows))
  }

  return lines.joined(separator: "\n")
}

// MARK: - Resource ID Header Generator

func resourceConstantName(for windowId: String) -> String {
  guard !windowId.isEmpty else { return "kUnnamedCUIv" }
  let pascalCase = windowId.prefix(1).uppercased() + windowId.dropFirst()
  return "k\(pascalCase)CUIv"
}

func generateResourceIDHeader(from project: BeigeProject) -> String {
  var lines: [String] = []

  lines.append("/* Auto-generated by classicui2rez - DO NOT EDIT */")
  lines.append("#pragma once")
  lines.append("")
  lines.append("enum {")

  var entries: [String] = []
  if !project.menus.isEmpty {
    entries.append("  kMBarID = 128")
  }
  for (index, window) in project.windows.enumerated() {
    let name = resourceConstantName(for: window.id)
    entries.append("  \(name) = \(128 + index)")
  }

  lines.append(entries.joined(separator: ",\n"))
  lines.append("};")
  lines.append("")

  return lines.joined(separator: "\n")
}

// MARK: - IconForge Support

struct IconForgeCanvas: Codable {
  var width: Int
  var height: Int
  var pixels: [Int]
}

struct IconForgeLayer: Codable {
  var canvas: IconForgeCanvas
  var isVisible: Bool?
}

struct IconForgeLayers: Codable {
  var layers: [IconForgeLayer]
}

struct IconForgeDocument: Codable {
  var creatorCode: String?
  var name: String?
  var resourceID: Int?
  var largeLayers: IconForgeLayers?
  var smallLayers: IconForgeLayers?
}

// Mac OS 16-color system palette (clut #4)
let mac16Palette: [(Int, Int, Int)] = [
  (255, 255, 255), (255, 255, 0), (255, 102, 0), (221, 0, 0),
  (255, 0, 153), (51, 0, 153), (0, 0, 204), (0, 153, 255),
  (0, 170, 0), (0, 102, 0), (102, 51, 0), (153, 102, 51),
  (187, 187, 187), (136, 136, 136), (68, 68, 68), (0, 0, 0),
]

func generateMac256Palette() -> [(Int, Int, Int)] {
  var palette: [(Int, Int, Int)] = []
  for i in 0..<215 {
    let r = (5 - (i / 36)) * 51
    let g = (5 - ((i / 6) % 6)) * 51
    let b = (5 - (i % 6)) * 51
    palette.append((r, g, b))
  }
  let rampValues = [255, 238, 221, 187, 170, 153, 136, 119, 102, 85]
  for v in rampValues { palette.append((v, 0, 0)) }
  for v in rampValues { palette.append((0, v, 0)) }
  for v in rampValues { palette.append((0, 0, v)) }
  for v in rampValues { palette.append((v, v, v)) }
  palette.append((0, 0, 0))
  return palette
}

let mac256Palette = generateMac256Palette()

func findNearestColor(_ r: Int, _ g: Int, _ b: Int, in palette: [(Int, Int, Int)]) -> Int {
  var minDist = Int.max
  var bestIdx = 0
  for (idx, color) in palette.enumerated() {
    let dist =
      (r - color.0) * (r - color.0) + (g - color.1) * (g - color.1) + (b - color.2) * (b - color.2)
    if dist < minDist {
      minDist = dist
      bestIdx = idx
    }
  }
  return bestIdx
}

typealias RGBA = (r: Int, g: Int, b: Int, a: Int)

func flattenIconForgeLayers(_ layersData: IconForgeLayers) -> ([RGBA], Int, Int)? {
  guard let firstLayer = layersData.layers.first else { return nil }
  let width = firstLayer.canvas.width
  let height = firstLayer.canvas.height
  let numPixels = width * height
  var result = [RGBA](repeating: (0, 0, 0, 0), count: numPixels)

  for layer in layersData.layers {
    let visible = layer.isVisible ?? true
    if !visible { continue }
    let px = layer.canvas.pixels
    for i in 0..<numPixels {
      let sr = px[i * 4]
      let sg = px[i * 4 + 1]
      let sb = px[i * 4 + 2]
      let sa = px[i * 4 + 3]
      if sa == 0 { continue }
      let (dr, dg, db, da) = result[i]
      if sa == 255 {
        result[i] = (sr, sg, sb, 255)
      } else {
        let saF = Double(sa) / 255.0
        let daF = Double(da) / 255.0
        let outA = saF + daF * (1 - saF)
        if outA > 0 {
          result[i] = (
            Int(Double(sr) * saF / outA + Double(dr) * daF * (1 - saF) / outA),
            Int(Double(sg) * saF / outA + Double(dg) * daF * (1 - saF) / outA),
            Int(Double(sb) * saF / outA + Double(db) * daF * (1 - saF) / outA),
            Int(outA * 255)
          )
        }
      }
    }
  }
  return (result, width, height)
}

func scalePixels(_ pixels: [RGBA], _ srcW: Int, _ srcH: Int, _ dstW: Int, _ dstH: Int) -> [RGBA] {
  var result = [RGBA]()
  result.reserveCapacity(dstW * dstH)
  for y in 0..<dstH {
    let sy = y * srcH / dstH
    for x in 0..<dstW {
      let sx = x * srcW / dstW
      result.append(pixels[sy * srcW + sx])
    }
  }
  return result
}

func compositeOnWhite(_ pixel: RGBA) -> (Int, Int, Int) {
  if pixel.a >= 255 { return (pixel.r, pixel.g, pixel.b) }
  let af = Double(pixel.a) / 255.0
  return (
    Int(Double(pixel.r) * af + 255.0 * (1 - af)),
    Int(Double(pixel.g) * af + 255.0 * (1 - af)),
    Int(Double(pixel.b) * af + 255.0 * (1 - af))
  )
}

func iconBytesToHex(_ bytes: [UInt8], indent: String = "\t") -> [String] {
  var lines: [String] = []
  for i in stride(from: 0, to: bytes.count, by: 16) {
    let end = min(i + 16, bytes.count)
    var hexParts: [String] = []
    for j in stride(from: i, to: end, by: 2) {
      if j + 1 < end {
        hexParts.append(String(format: "%02X%02X", bytes[j], bytes[j + 1]))
      } else {
        hexParts.append(String(format: "%02X", bytes[j]))
      }
    }
    lines.append("\(indent)$\"\(hexParts.joined(separator: " "))\"")
  }
  return lines
}

func generateIconResources(from doc: IconForgeDocument, creatorCode: String) -> [String] {
  guard let largeLayers = doc.largeLayers,
    let (largePixels, lw, lh) = flattenIconForgeLayers(largeLayers)
  else {
    return []
  }

  let resID = doc.resourceID ?? 128
  let large32 = (lw == 32 && lh == 32) ? largePixels : scalePixels(largePixels, lw, lh, 32, 32)

  let small16: [RGBA]
  if let smallLayers = doc.smallLayers, let (sp, sw, sh) = flattenIconForgeLayers(smallLayers) {
    small16 = (sw == 16 && sh == 16) ? sp : scalePixels(sp, sw, sh, 16, 16)
  } else {
    small16 = scalePixels(large32, 32, 32, 16, 16)
  }

  var lines: [String] = []
  lines.append("")
  lines.append("/* ==================== Icon Resources ==================== */")
  lines.append("")
  lines.append("#include \"Icons.r\"")
  lines.append("#include \"MacTypes.r\"")
  lines.append("#include \"Finder.r\"")
  lines.append("")

  // ICN# (32x32 1-bit + mask)
  lines.append(contentsOf: generateICNHash(large32, 32, resID))
  lines.append("")
  lines.append(contentsOf: generateIcl4(large32, 32, resID))
  lines.append("")
  lines.append(contentsOf: generateIcl8(large32, 32, resID))
  lines.append("")
  lines.append(contentsOf: generateIcsHash(small16, 16, resID))
  lines.append("")
  lines.append(contentsOf: generateIcs4(small16, 16, resID))
  lines.append("")
  lines.append(contentsOf: generateIcs8(small16, 16, resID))
  lines.append("")

  // BNDL/FREF
  lines.append(contentsOf: generateBndlFref(creatorCode, resID))
  lines.append("")

  return lines
}

func pixels1Bit(_ pixels: [RGBA], _ size: Int) -> ([UInt8], [UInt8]) {
  var iconBytes = [UInt8]()
  var maskBytes = [UInt8]()
  for y in 0..<size {
    var iconRow: UInt8 = 0
    var maskRow: UInt8 = 0
    for x in 0..<size {
      let p = pixels[y * size + x]
      let lum = (p.r * 299 + p.g * 587 + p.b * 114) / 1000
      let iconBit: UInt8 = lum < 128 ? 1 : 0
      let maskBit: UInt8 = p.a >= 128 ? 1 : 0
      let bitPos = UInt8(7 - (x % 8))
      iconRow |= iconBit << bitPos
      maskRow |= maskBit << bitPos
      if x % 8 == 7 {
        iconBytes.append(iconRow)
        maskBytes.append(maskRow)
        iconRow = 0
        maskRow = 0
      }
    }
  }
  return (iconBytes, maskBytes)
}

func pixels4Bit(_ pixels: [RGBA], _ size: Int) -> [UInt8] {
  var result = [UInt8]()
  for y in 0..<size {
    for x in stride(from: 0, to: size, by: 2) {
      let c1 = compositeOnWhite(pixels[y * size + x])
      let idx1 = findNearestColor(c1.0, c1.1, c1.2, in: mac16Palette)
      let idx2: Int
      if x + 1 < size {
        let c2 = compositeOnWhite(pixels[y * size + x + 1])
        idx2 = findNearestColor(c2.0, c2.1, c2.2, in: mac16Palette)
      } else {
        idx2 = 0
      }
      result.append(UInt8((idx1 << 4) | idx2))
    }
  }
  return result
}

func pixels8Bit(_ pixels: [RGBA], _ size: Int) -> [UInt8] {
  var result = [UInt8]()
  for p in pixels {
    let c = compositeOnWhite(p)
    result.append(UInt8(findNearestColor(c.0, c.1, c.2, in: mac256Palette)))
  }
  return result
}

func generateICNHash(_ pixels: [RGBA], _ size: Int, _ resID: Int) -> [String] {
  let (icon, mask) = pixels1Bit(pixels, size)
  var lines = ["resource 'ICN#' (\(resID), purgeable) {", "\t{", "\t\t/* [1] - Icon */"]
  lines.append(contentsOf: iconBytesToHex(icon, indent: "\t\t"))
  lines[lines.count - 1] += ","
  lines.append("\t\t/* [2] - Mask */")
  lines.append(contentsOf: iconBytesToHex(mask, indent: "\t\t"))
  lines.append("\t}")
  lines.append("};")
  return lines
}

func generateIcl4(_ pixels: [RGBA], _ size: Int, _ resID: Int) -> [String] {
  let data = pixels4Bit(pixels, size)
  var lines = ["resource 'icl4' (\(resID), purgeable) {"]
  lines.append(contentsOf: iconBytesToHex(data))
  lines.append("};")
  return lines
}

func generateIcl8(_ pixels: [RGBA], _ size: Int, _ resID: Int) -> [String] {
  let data = pixels8Bit(pixels, size)
  var lines = ["resource 'icl8' (\(resID), purgeable) {"]
  lines.append(contentsOf: iconBytesToHex(data))
  lines.append("};")
  return lines
}

func generateIcsHash(_ pixels: [RGBA], _ size: Int, _ resID: Int) -> [String] {
  let (icon, mask) = pixels1Bit(pixels, size)
  var lines = ["resource 'ics#' (\(resID), purgeable) {", "\t{", "\t\t/* [1] - Icon */"]
  lines.append(contentsOf: iconBytesToHex(icon, indent: "\t\t"))
  lines[lines.count - 1] += ","
  lines.append("\t\t/* [2] - Mask */")
  lines.append(contentsOf: iconBytesToHex(mask, indent: "\t\t"))
  lines.append("\t}")
  lines.append("};")
  return lines
}

func generateIcs4(_ pixels: [RGBA], _ size: Int, _ resID: Int) -> [String] {
  let data = pixels4Bit(pixels, size)
  var lines = ["resource 'ics4' (\(resID), purgeable) {"]
  lines.append(contentsOf: iconBytesToHex(data))
  lines.append("};")
  return lines
}

func generateIcs8(_ pixels: [RGBA], _ size: Int, _ resID: Int) -> [String] {
  let data = pixels8Bit(pixels, size)
  var lines = ["resource 'ics8' (\(resID), purgeable) {"]
  lines.append(contentsOf: iconBytesToHex(data))
  lines.append("};")
  return lines
}

func generateBndlFref(_ creator: String, _ resID: Int) -> [String] {
  [
    "type '\(creator)' as 'STR ';",
    "resource '\(creator)' (0, purgeable) {",
    "\t\"Application\"",
    "};",
    "",
    "resource 'FREF' (\(resID), purgeable) {",
    "\t'APPL',",
    "\t0,",
    "\t\"\"",
    "};",
    "",
    "resource 'BNDL' (\(resID), purgeable) {",
    "\t'\(creator)',",
    "\t0,",
    "\t{",
    "\t\t'ICN#', {",
    "\t\t\t0, \(resID)",
    "\t\t},",
    "\t\t'FREF', {",
    "\t\t\t0, \(resID)",
    "\t\t}",
    "\t}",
    "};",
  ]
}

// MARK: - Main

guard CommandLine.arguments.count >= 2 else {
  fputs("Usage: classicui2rez <input.classicui> [output.r] [--header output.h]\n", stderr)
  exit(1)
}

let inputPath = CommandLine.arguments[1]
let inputURL = URL(fileURLWithPath: inputPath)

guard let data = try? Data(contentsOf: inputURL) else {
  fputs("Error: Cannot read file: \(inputPath)\n", stderr)
  exit(1)
}

let project: BeigeProject
do {
  project = try JSONDecoder().decode(BeigeProject.self, from: data)
} catch {
  fputs("Error: Invalid .classicui JSON: \(error)\n", stderr)
  exit(1)
}

var output = generate(from: project)

// Auto-detect Icon.iconforge next to the .classicui file
let inputDir = inputURL.deletingLastPathComponent()
let iconForgePath = inputDir.appendingPathComponent("Icon.iconforge")
if FileManager.default.fileExists(atPath: iconForgePath.path) {
  if let iconData = try? Data(contentsOf: iconForgePath),
    let iconDoc = try? JSONDecoder().decode(IconForgeDocument.self, from: iconData)
  {
    let creator = project.appInfo.creator
    let iconLines = generateIconResources(from: iconDoc, creatorCode: creator)
    if !iconLines.isEmpty {
      output += "\n" + iconLines.joined(separator: "\n")
      fputs("classicui2rez: included icon resources from Icon.iconforge\n", stderr)
    }
  } else {
    fputs("Warning: Found Icon.iconforge but could not parse it\n", stderr)
  }
}

// Parse remaining arguments for output path and --header
var outputPath: String?
var headerPath: String?
var args = Array(CommandLine.arguments.dropFirst(2))
while !args.isEmpty {
  let arg = args.removeFirst()
  if arg == "--header" {
    guard !args.isEmpty else {
      fputs("Error: --header requires a path argument\n", stderr)
      exit(1)
    }
    headerPath = args.removeFirst()
  } else if outputPath == nil {
    outputPath = arg
  }
}

if let outputPath {
  let outputURL = URL(fileURLWithPath: outputPath)
  do {
    try output.write(to: outputURL, atomically: true, encoding: .utf8)
  } catch {
    fputs("Error: Cannot write to \(outputPath): \(error)\n", stderr)
    exit(1)
  }
} else {
  print(output)
}

// Generate resource ID header if requested
if let headerPath {
  let header = generateResourceIDHeader(from: project)
  let headerURL = URL(fileURLWithPath: headerPath)
  do {
    try header.write(to: headerURL, atomically: true, encoding: .utf8)
  } catch {
    fputs("Error: Cannot write header to \(headerPath): \(error)\n", stderr)
    exit(1)
  }
}
