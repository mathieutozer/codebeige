import Foundation

/// Words the supporter windows share.
enum SupporterText {
  /// "Supporting since November 2026", from the key's purchase day.
  static func since(_ key: SupporterKey) -> String {
    guard let date = dayFormatter.date(from: key.issued) else { return "Supporting \(AppBrand.name)" }
    return "Supporting since \(monthFormatter.string(from: date))"
  }

  private static let dayFormatter = formatter("yyyy-MM-dd")
  private static let monthFormatter = formatter("MMMM yyyy")

  private static func formatter(_ format: String) -> DateFormatter {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = TimeZone(identifier: "UTC")
    formatter.dateFormat = format
    return formatter
  }
}
