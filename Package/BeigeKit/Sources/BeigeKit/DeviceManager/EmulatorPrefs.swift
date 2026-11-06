import Foundation

/// A BasiliskII / SheepShaver prefs file: one `key value` per line.
///
/// Edits keep every line Code Beige doesn't understand, in order, so the file
/// stays usable by the emulator and by Workspace Setup.
public struct EmulatorPrefs: Equatable, Sendable {
  struct Entry: Equatable, Sendable {
    var key: String
    var value: String
  }

  var entries: [Entry]

  init(text: String) {
    entries = text.split(whereSeparator: \.isNewline).map { line in
      let parts = line.split(separator: " ", maxSplits: 1)
      return Entry(key: String(parts.first ?? ""), value: parts.count > 1 ? String(parts[1]) : "")
    }
  }

  var text: String {
    entries.map { $0.value.isEmpty ? $0.key : "\($0.key) \($0.value)" }.joined(separator: "\n") + "\n"
  }

  func value(_ key: String) -> String? { entries.first { $0.key == key }?.value }
  func values(_ key: String) -> [String] { entries.filter { $0.key == key }.map(\.value) }

  /// Sets a single-valued key in place (or appends it); nil removes it.
  mutating func set(_ key: String, _ value: String?) {
    guard let value else {
      entries.removeAll { $0.key == key }
      return
    }
    if let index = entries.firstIndex(where: { $0.key == key }) {
      entries[index].value = value
      var seen = false
      entries.removeAll { entry in
        guard entry.key == key else { return false }
        defer { seen = true }
        return seen
      }
    } else {
      entries.append(Entry(key: key, value: value))
    }
  }

  /// Replaces every line for a multi-valued key, where the first one was.
  mutating func setAll(_ key: String, _ values: [String]) {
    let index = entries.firstIndex { $0.key == key } ?? entries.count
    entries.removeAll { $0.key == key }
    entries.insert(contentsOf: values.map { Entry(key: key, value: $0) }, at: min(index, entries.count))
  }

  // MARK: - Typed settings

  var rom: String? {
    get { value("rom") }
    set { set("rom", newValue) }
  }

  var disks: [String] {
    get { values("disk") }
    set { setAll("disk", newValue) }
  }

  var sharedFolder: String? {
    get { value("extfs") }
    set { set("extfs", newValue) }
  }

  var memoryMB: Int {
    get { (Int(value("ramsize") ?? "") ?? 0) / (1024 * 1024) }
    set { set("ramsize", String(newValue * 1024 * 1024)) }
  }

  /// `screen win/800/600`; other modes (dga, …) are kept but shown as is.
  var screenSize: (width: Int, height: Int)? {
    get {
      let parts = (value("screen") ?? "").split(separator: "/")
      guard parts.count == 3, let width = Int(parts[1]), let height = Int(parts[2]) else { return nil }
      return (width, height)
    }
    set {
      let mode = (value("screen") ?? "win").split(separator: "/").first.map(String.init) ?? "win"
      set("screen", newValue.map { "\(mode)/\($0.width)/\($0.height)" })
    }
  }

  var colorDepth: Int {
    get { Int(value("displaycolordepth") ?? "") ?? 8 }
    set { set("displaycolordepth", String(newValue)) }
  }

  var modelID: Int? {
    get { Int(value("modelid") ?? "") }
    set { set("modelid", newValue.map(String.init)) }
  }

  var cpu: Int? {
    get { Int(value("cpu") ?? "") }
    set { set("cpu", newValue.map(String.init)) }
  }

  var fpu: Bool {
    get { value("fpu") == "true" }
    set { set("fpu", newValue ? "true" : "false") }
  }

  var soundEnabled: Bool {
    get { value("nosound") != "true" }
    set { set("nosound", newValue ? "false" : "true") }
  }

  /// User-mode networking: the Mac reaches this Mac as 10.0.2.2, which apps
  /// that talk to Code Beige's built-in services rely on.
  var networkingEnabled: Bool {
    get { value("ether") == "slirp" }
    set { set("ether", newValue ? "slirp" : nil) }
  }

  var cdromEnabled: Bool {
    get { value("nocdrom") != "true" }
    set { set("nocdrom", newValue ? "false" : "true") }
  }
}

// MARK: - Choices

/// Basilisk II `modelid` values (Gestalt machine ID minus 6).
let emulatedModels: [(id: Int, name: String)] = [
  (0, "Macintosh II"), (1, "Macintosh IIx"), (2, "Macintosh IIcx"), (3, "Macintosh SE/30"),
  (5, "Macintosh IIci"), (7, "Macintosh IIfx"), (12, "Macintosh IIsi"), (13, "Macintosh LC"),
  (14, "Quadra 900"), (16, "Quadra 700"), (20, "Quadra 950"), (24, "Centris 650"),
  (29, "Quadra 800"), (30, "Quadra 650"),
]

let emulatedCPUs: [(id: Int, name: String)] = [(2, "68020"), (3, "68030"), (4, "68040")]

let memoryChoices = [4, 8, 16, 32, 64, 128, 256, 512]

/// Display sizes of real Apple screens, oldest first.
let displayChoices: [(width: Int, height: Int, name: String)] = [
  (512, 342, "Compact Mac"),
  (512, 384, "12″ RGB"),
  (640, 400, "PowerBook"),
  (640, 480, "13″ RGB"),
  (640, 870, "Portrait"),
  (800, 600, "15″ Multiscan"),
  (832, 624, "16″ Color"),
  (1024, 768, "Studio 15″"),
  (1152, 870, "Two-Page"),
]

let colorDepthChoices: [(bits: Int, name: String)] = [
  (1, "Black & White"), (2, "4 Colors"), (4, "16 Colors"), (8, "256 Colors"), (16, "Thousands"), (32, "Millions"),
]
