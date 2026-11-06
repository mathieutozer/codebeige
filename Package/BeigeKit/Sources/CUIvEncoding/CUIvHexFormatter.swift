import Foundation

/// Formats binary data as Rez hex string literals.
///
/// Produces lines like: `$"AABB CCDD EEFF 0011"`
public enum CUIvHexFormatter {

  /// Formats data as an array of Rez hex lines.
  ///
  /// Each line contains up to 16 bytes formatted as space-separated
  /// two-byte hex groups, wrapped in `$"..."`.
  public static func formatAsRezHex(_ data: Data) -> [String] {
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
}
