import BeigeModels
import Foundation

/// Encodes menu action mappings into the CUMa binary resource format.
///
/// CUMa (ClassicUI Menu Actions) maps `(menuID, itemNum)` pairs to action
/// ID strings. At runtime, the menu bar loads this alongside the MBAR to
/// build a dispatch table, so generated C++ code only needs to provide
/// `actionId → callback` bindings.
///
/// Binary format (all values big-endian):
/// ```
/// [2B] version          (UInt16, currently 1)
/// [2B] entryCount       (UInt16)
/// Per entry:
///   [2B] menuID          (UInt16, e.g., 128, 129, 130)
///   [2B] itemNum         (UInt16, 1-based — separators count)
///   [1B] flags           (bit 0 = isAppleMenu)
///   [pstring] actionId   (1B length + UTF-8 bytes)
/// ```
public enum CUMaEncoder {

  /// A single menu action entry for encoding.
  public struct Entry {
    public var menuID: UInt16
    public var itemNum: UInt16
    public var isAppleMenu: Bool
    public var actionId: String

    public init(
      menuID: UInt16,
      itemNum: UInt16,
      isAppleMenu: Bool,
      actionId: String
    ) {
      self.menuID = menuID
      self.itemNum = itemNum
      self.isAppleMenu = isAppleMenu
      self.actionId = actionId
    }
  }

  /// Builds CUMa entries from a project's menu definitions.
  ///
  /// Walks all menus and their items. Items with a non-empty `actionId`
  /// and `!isSeparator` produce entries. Separators still occupy item
  /// number slots so `itemNum` stays in sync with `MenuSelect`.
  public static func entries(from menus: [MenuDefinition]) -> [Entry] {
    var result: [Entry] = []
    for (menuIndex, menu) in menus.enumerated() {
      let menuID = UInt16(128 + menuIndex)
      for (itemIndex, item) in menu.items.enumerated() {
        let itemNum = UInt16(itemIndex + 1)  // 1-based
        guard !item.isSeparator,
          let actionId = item.actionId,
          !actionId.isEmpty
        else { continue }
        result.append(
          Entry(
            menuID: menuID,
            itemNum: itemNum,
            isAppleMenu: menu.menuType == .apple,
            actionId: actionId
          ))
      }
    }
    return result
  }

  /// Encodes an array of entries into CUMa binary data.
  public static func encode(_ entries: [Entry]) -> Data {
    var data = Data()

    // Format version
    appendUInt16(1, to: &data)

    // Entry count
    appendUInt16(UInt16(clamping: entries.count), to: &data)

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

  /// Convenience: build entries from menus and encode in one step.
  public static func encode(from menus: [MenuDefinition]) -> Data {
    encode(entries(from: menus))
  }

  // MARK: - Primitives

  private static func appendUInt16(_ value: UInt16, to data: inout Data) {
    var bigEndian = value.bigEndian
    data.append(Data(bytes: &bigEndian, count: 2))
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
