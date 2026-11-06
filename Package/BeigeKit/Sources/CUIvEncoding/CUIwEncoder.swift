import BeigeModels
import Foundation

/// Encodes a ``WindowDefinition`` into the CUIw binary resource format.
///
/// Binary format (all values big-endian):
/// ```
/// [2B version]
/// [pascal-string title]
/// [2B width][2B height]
/// [2B procID]
/// [2B flags]
/// [2B contentViewResID]
/// ```
public enum CUIwEncoder {

  /// Encodes a window definition into CUIw binary data.
  ///
  /// - Parameters:
  ///   - window: The window to encode.
  ///   - contentViewResID: The resource ID of the matching CUIv resource.
  public static func encode(
    _ window: WindowDefinition,
    contentViewResID: Int
  ) -> Data {
    var data = Data()

    // Format version
    appendUInt16(1, to: &data)

    // Title
    appendPascalString(window.title, to: &data)

    // Dimensions
    appendUInt16(UInt16(clamping: window.width), to: &data)
    appendUInt16(UInt16(clamping: window.height), to: &data)

    // Window proc ID: documentProc (0), or movableDBoxProc (5) for a dialog
    let dialog = window.resolvedStyle == .dialog
    appendUInt16(dialog ? 5 : 0, to: &data)

    // Flags: bit 0 = hasGoAway (documents only), bit 1 = hasZoomBox (false for now)
    appendUInt16(dialog ? 0 : 0x0001, to: &data)

    // Content view resource ID
    appendUInt16(UInt16(clamping: contentViewResID), to: &data)

    return data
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
