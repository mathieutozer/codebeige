import Foundation

/// How far a build has got, read from its output: CMake's "[ 45%]"
/// percentages and the step it's on, then how much of the app has gone to a
/// real Mac, for the toolbar's progress ring.
public struct BuildProgress: Equatable, Sendable {
  /// 0...1 once CMake starts counting; nil while configuring or launching.
  public var fraction: Double?
  public var stage: String

  public init(fraction: Double? = nil, stage: String = "Preparing") {
    self.fraction = fraction
    self.stage = stage
  }

  public mutating func consume(_ line: String) {
    let text = line.trimmingCharacters(in: .whitespaces)
    if let match = text.firstMatch(of: #/^\[\s*(\d+)%\]\s+(.*)$/#) {
      fraction = Double(match.1).map { min(1, $0 / 100) }
      stage = Self.describe(String(match.2))
    } else if text.hasPrefix("-- Configuring") || text.hasPrefix("-- The C") || text.hasPrefix("-- Detecting") {
      stage = "Configuring"
    } else if text.hasPrefix("=== "), text.hasSuffix(" ===") {
      // Code Beige's own steps: copying to a Mac, waiting for the emulator.
      let step = text.dropFirst(4).dropLast(4)
      stage = step.hasSuffix("starting up") ? "Waiting for the emulator" : String(step)
      fraction = nil
    } else if text.hasPrefix("68k binary:") {
      stage = "Checking the app"
    } else if let match = text.firstMatch(of: #/^--- Sent (\d+) of (\d+) KB ---$/#),
      let sent = Double(match.1), let total = Double(match.2), total > 0
    {
      // Beige Link sending the app to a real Mac.
      fraction = min(1, sent / total)
    } else if text.hasPrefix("--- "), text.hasSuffix(" ---") {
      // Code Beige's steps on the way to a real Mac: connecting, quitting the old copy, sending.
      stage = String(text.dropFirst(4).dropLast(4)).replacing(#/ \(\d+ KB\)$/#, with: "")
      fraction = text.hasPrefix("--- Sending") ? 0 : nil
    }
  }

  /// "Building CXX object CMakeFiles/App.dir/main.cpp.obj" → "Compiling main.cpp".
  static func describe(_ step: String) -> String {
    let lastPath = { (s: Substring) in String(s.split(separator: "/").last ?? s) }
    if step.hasPrefix("Building C"), let object = step.split(separator: " ").last {
      let file = lastPath(object).replacingOccurrences(of: ".obj", with: "").replacingOccurrences(of: ".o", with: "")
      return "Compiling \(file)"
    }
    if step.hasPrefix("Linking"), let output = step.split(separator: " ").last {
      return "Linking \(lastPath(output).replacingOccurrences(of: ".code.bin", with: ""))"
    }
    if step.hasPrefix("Generating") {
      if step.contains(".APPL") { return "Making the application" }
      if step.contains(".r") || step.contains("ResourceIDs") { return "Generating resources" }
      return "Generating files"
    }
    if step.hasPrefix("Built target"), let target = step.split(separator: " ").last {
      return "Built \(target.replacingOccurrences(of: "_APPL", with: ""))"
    }
    return step
  }
}
