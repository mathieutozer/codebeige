import BeigeModels
import Foundation

/// Encodes a ``ViewDefinition`` tree into the CUIv binary resource format.
///
/// Binary format per node (all values big-endian):
/// ```
/// [2B type tag]
/// [2B props length][N bytes props]
/// [2B layout length][M bytes layout TLV]
/// [2B child count]
/// [children recursively...]
/// ```
///
/// Properties are encoded as pascal strings (1B length + UTF-8 bytes) and UInt16 values.
/// Layout uses tagged-value encoding where each entry is [1B tag][value bytes].
public enum CUIvEncoder {

  /// Encodes a view definition tree into CUIv binary data.
  public static func encode(
    _ view: ViewDefinition,
    rootViews: [ViewDefinition] = []
  ) -> Data {
    var data = Data()
    encodeNode(view, into: &data, rootViews: rootViews)
    return data
  }

  // MARK: - Node Encoding

  private static func encodeNode(
    _ view: ViewDefinition,
    into data: inout Data,
    rootViews: [ViewDefinition]
  ) {
    // Type tag
    appendUInt16(view.type.binaryTag, to: &data)

    // Properties buffer
    var propsBuf = Data()
    encodeProperties(view, into: &propsBuf, rootViews: rootViews)
    appendUInt16(UInt16(min(propsBuf.count, Int(UInt16.max))), to: &data)
    data.append(propsBuf)

    // Layout buffer
    var layoutBuf = Data()
    encodeLayout(view.layout, into: &layoutBuf)
    appendUInt16(UInt16(min(layoutBuf.count, Int(UInt16.max))), to: &data)
    data.append(layoutBuf)

    // Child count
    appendUInt16(UInt16(view.children.count), to: &data)

    // Recursively encode children
    for child in view.children {
      encodeNode(child, into: &data, rootViews: rootViews)
    }
  }

  // MARK: - Properties Encoding

  private static func encodeProperties(
    _ view: ViewDefinition,
    into data: inout Data,
    rootViews: [ViewDefinition]
  ) {
    let props = view.properties

    // Name
    appendPascalString(view.name, to: &data)

    // Title
    appendPascalString(props.title ?? "", to: &data)

    // Boolean flags packed into a UInt16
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

    // Font size (0 = default)
    appendUInt16(UInt16(props.fontSize ?? 0), to: &data)

    // Spacing (0 = default)
    // A list's row height travels in the spacing slot (ResourceView reads it
    // back as the row height for outline and column lists).
    appendUInt16(UInt16(props.spacing ?? props.rowHeight ?? 0), to: &data)

    // Placeholder
    appendPascalString(props.placeholder ?? "", to: &data)

    // Progress (0.0-1.0 encoded as 0-100 for C++ side)
    appendUInt16(UInt16(clamping: props.progress.map { Int($0 * 100) } ?? 0), to: &data)

    // Options (popup menu items)
    let options = props.options ?? []
    appendUInt16(UInt16(options.count), to: &data)
    for option in options {
      appendPascalString(option, to: &data)
    }

    // Group title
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
        // Custom prototype cell
        data.append(UInt8(3))
        // Cell flags: bit 0 = isEditable, bit 1 = hasFlexGrow
        var cellFlags: UInt8 = 0
        if col.isEditable { cellFlags |= 0x01 }
        if (col.flexGrow ?? 0) > 0 { cellFlags |= 0x02 }
        data.append(cellFlags)
        if cellFlags & 0x02 != 0 {
          data.append(UInt8(min(255, max(1, Int(col.flexGrow ?? 1)))))
        }
        // Inline the prototype view tree as [UInt16 length][bytes]
        var protoData = Data()
        encodeNode(protoView, into: &protoData, rootViews: rootViews)
        appendUInt16(UInt16(min(protoData.count, Int(UInt16.max))), to: &data)
        data.append(protoData)
      } else {
        let cellTypeValue: UInt8 =
          switch col.cellType {
          case .empty: 0
          case .text: 1
          case .checkbox: 2
          }
        data.append(cellTypeValue)
        // Cell flags: bit 0 = isEditable, bit 1 = hasFlexGrow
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

    // Tab and date picker properties (backward-compatible: older SDKs skip
    // the rest of the properties block; a document that leaves these out
    // keeps the defaults — the first tab shown, the date picker on today).
    appendUInt16(UInt16(clamping: props.year ?? 0), to: &data)
    appendUInt16(UInt16(clamping: props.month ?? 0), to: &data)
    appendUInt16(UInt16(clamping: props.day ?? 0), to: &data)
    data.append(UInt8(clamping: props.selectedIndex ?? 0))
  }

  // MARK: - Layout TLV Encoding

  // Layout tags
  private enum LayoutTag: UInt8 {
    case flexDirection = 0x01
    case justifyContent = 0x02
    case alignItems = 0x03
    case alignSelf = 0x04
    case flexGrow = 0x05
    case flexShrink = 0x06
    case width = 0x10
    case height = 0x11
    case minWidth = 0x12
    case minHeight = 0x13
    case maxWidth = 0x14
    case maxHeight = 0x15
    case marginTop = 0x20
    case marginBottom = 0x21
    case marginLeft = 0x22
    case marginRight = 0x23
    case paddingTop = 0x30
    case paddingBottom = 0x31
    case paddingLeft = 0x32
    case paddingRight = 0x33
    case gap = 0x40
  }

  private static func encodeLayout(_ layout: YogaLayout, into data: inout Data) {
    // Flex direction
    if let dir = layout.flexDirection {
      data.append(LayoutTag.flexDirection.rawValue)
      let value: UInt8 =
        switch dir {
        case .column: 0
        case .row: 1
        case .columnReverse: 2
        case .rowReverse: 3
        }
      data.append(value)
    }

    // Justify content
    if let jc = layout.justifyContent {
      data.append(LayoutTag.justifyContent.rawValue)
      let value: UInt8 =
        switch jc {
        case .flexStart: 0
        case .center: 1
        case .flexEnd: 2
        case .spaceBetween: 3
        case .spaceAround: 4
        case .spaceEvenly: 5
        }
      data.append(value)
    }

    // Align items
    if let ai = layout.alignItems {
      data.append(LayoutTag.alignItems.rawValue)
      let value: UInt8 =
        switch ai {
        case .flexStart: 0
        case .center: 1
        case .flexEnd: 2
        case .stretch: 3
        case .baseline: 4
        }
      data.append(value)
    }

    // Align self
    if let aself = layout.alignSelf {
      data.append(LayoutTag.alignSelf.rawValue)
      let value: UInt8 =
        switch aself {
        case .auto: 0
        case .flexStart: 1
        case .center: 2
        case .flexEnd: 3
        case .stretch: 4
        case .baseline: 5
        }
      data.append(value)
    }

    // Flex grow
    if let fg = layout.flexGrow {
      data.append(LayoutTag.flexGrow.rawValue)
      appendFloat32(fg, to: &data)
    }

    // Flex shrink
    if let fs = layout.flexShrink {
      data.append(LayoutTag.flexShrink.rawValue)
      appendFloat32(fs, to: &data)
    }

    // Sizing
    if let v = layout.width { appendLayoutValue(v, tag: .width, to: &data) }
    if let v = layout.height { appendLayoutValue(v, tag: .height, to: &data) }
    if let v = layout.minWidth { appendLayoutValue(v, tag: .minWidth, to: &data) }
    if let v = layout.minHeight { appendLayoutValue(v, tag: .minHeight, to: &data) }
    if let v = layout.maxWidth { appendLayoutValue(v, tag: .maxWidth, to: &data) }
    if let v = layout.maxHeight { appendLayoutValue(v, tag: .maxHeight, to: &data) }

    // Margins
    if let v = layout.marginTop { appendLayoutValue(v, tag: .marginTop, to: &data) }
    if let v = layout.marginBottom { appendLayoutValue(v, tag: .marginBottom, to: &data) }
    if let v = layout.marginLeft { appendLayoutValue(v, tag: .marginLeft, to: &data) }
    if let v = layout.marginRight { appendLayoutValue(v, tag: .marginRight, to: &data) }

    // Padding
    if let v = layout.paddingTop { appendLayoutValue(v, tag: .paddingTop, to: &data) }
    if let v = layout.paddingBottom { appendLayoutValue(v, tag: .paddingBottom, to: &data) }
    if let v = layout.paddingLeft { appendLayoutValue(v, tag: .paddingLeft, to: &data) }
    if let v = layout.paddingRight { appendLayoutValue(v, tag: .paddingRight, to: &data) }

    // Gap
    if let g = layout.gap {
      data.append(LayoutTag.gap.rawValue)
      appendFloat32(g, to: &data)
    }
  }

  private static func appendLayoutValue(
    _ value: YogaLayout.LayoutValue,
    tag: LayoutTag,
    to data: inout Data
  ) {
    data.append(tag.rawValue)
    switch value {
    case .points(let v):
      data.append(0x00)  // points
      appendFloat32(v, to: &data)
    case .percent(let v):
      data.append(0x01)  // percent
      appendFloat32(v, to: &data)
    case .auto:
      data.append(0x02)  // auto
      appendFloat32(0, to: &data)  // padding for consistent size
    }
  }

  // MARK: - Primitives

  private static func appendUInt16(_ value: UInt16, to data: inout Data) {
    var bigEndian = value.bigEndian
    data.append(Data(bytes: &bigEndian, count: 2))
  }

  private static func appendFloat32(_ value: Float, to data: inout Data) {
    var bigEndian = value.bitPattern.bigEndian
    data.append(Data(bytes: &bigEndian, count: 4))
  }

  private static func appendPascalString(_ string: String, to data: inout Data) {
    // Mac OS Roman, as the Mac reads it (the native preview too).
    let bytes = Array(string.data(using: .macOSRoman, allowLossyConversion: true) ?? Data(string.utf8))
    let length = UInt8(min(bytes.count, 255))
    data.append(length)
    if length > 0 {
      data.append(contentsOf: bytes.prefix(Int(length)))
    }
  }
}
