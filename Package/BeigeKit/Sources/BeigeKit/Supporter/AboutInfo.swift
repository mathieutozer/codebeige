import Foundation

/// What the About box says about this build.
enum AboutInfo {
  /// "Version 1.0 (412)" from the bundle's Info.plist; a build without a version is a
  /// development build.
  static func version(info: [String: Any] = Bundle.main.infoDictionary ?? [:]) -> String {
    let short = (info["CFBundleShortVersionString"] as? String) ?? ""
    let build = (info["CFBundleVersion"] as? String) ?? ""
    guard !short.isEmpty else { return "Development build" }
    return build.isEmpty ? "Version \(short)" : "Version \(short) (\(build))"
  }
}
