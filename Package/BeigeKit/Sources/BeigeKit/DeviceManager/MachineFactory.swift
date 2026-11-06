import Foundation

/// Blank hard disks and new emulators, made in Code Beige's own folders.
///
/// A blank disk is all zeros (a sparse file, so it takes no room until the
/// Mac writes to it). The first time the Mac sees it, it asks to initialize
/// it, and Mac OS lays down an HFS volume of whatever size the file is.
enum MachineFactory {
  /// `~/Library/Application Support/Code Beige/Emulators`: one folder per
  /// emulator, holding its prefs, its PRAM and the disks made with it.
  static var emulatorsFolder: URL {
    AppFolders.support.appending(path: "Emulators")
  }

  /// Where disks made on their own go.
  static var disksFolder: URL {
    AppFolders.support.appending(path: "Disks")
  }

  /// Makes a zero-filled disk image; fails rather than replace a file.
  static func createBlankDisk(at url: URL, megabytes: Int) throws {
    guard megabytes > 0 else { throw DeviceError("A disk needs at least 1 MB.") }
    let manager = FileManager.default
    guard !manager.fileExists(atPath: url.path) else {
      throw DeviceError("There's already a file called \(url.lastPathComponent) there.")
    }
    try manager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    guard manager.createFile(atPath: url.path, contents: nil) else {
      throw DeviceError("Couldn't create \(url.path).")
    }
    let handle = try FileHandle(forWritingTo: url)
    defer { try? handle.close() }
    try handle.truncate(atOffset: UInt64(megabytes) * 1024 * 1024)
  }

  /// A file name that isn't taken yet in `folder`: "Macintosh HD.dsk",
  /// then "Macintosh HD 2.dsk", and so on.
  static func unusedURL(in folder: URL, name: String, pathExtension: String = "dsk") -> URL {
    let base = name.trimmingCharacters(in: .whitespaces).isEmpty ? "Untitled" : name
    var candidate = folder.appending(path: pathExtension.isEmpty ? base : "\(base).\(pathExtension)")
    var number = 2
    while FileManager.default.fileExists(atPath: candidate.path) {
      let numbered = "\(base) \(number)"
      candidate = folder.appending(path: pathExtension.isEmpty ? numbered : "\(numbered).\(pathExtension)")
      number += 1
    }
    return candidate
  }

  /// Writes a new emulator's folder: its prefs, and a blank hard disk if
  /// asked for. Returns the machine to add to the registry.
  static func createEmulator(_ request: NewEmulatorRequest, executable: String) throws -> (EmulatorMachine, EmulatorPrefs) {
    let folder = unusedURL(in: emulatorsFolder, name: request.name, pathExtension: "")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

    var disks: [String] = []
    if let install = request.installDisk { disks.append(install) }
    switch request.hardDisk {
    case .none:
      break
    case .existing(let path):
      disks.append(path)
    case .new(let name, let megabytes):
      let url = unusedURL(in: folder, name: name)
      try createBlankDisk(at: url, megabytes: megabytes)
      disks.append(url.path)
    }

    var prefs = EmulatorPrefs(text: "")
    prefs.rom = request.rom
    prefs.disks = disks
    let compact = request.rom.flatMap(ROMInfo.init(path:))?.isCompactMac ?? false
    if compact {
      // A compact Mac: a 68000, 24-bit, a 512 × 342 black-and-white screen
      // and at most 4 MB, whatever the prefs say.
      prefs.memoryMB = min(request.memoryMB, 4)
    } else {
      prefs.modelID = request.modelID
      prefs.cpu = request.cpu
      prefs.fpu = true
      prefs.memoryMB = request.memoryMB
      prefs.screenSize = (request.screen.width, request.screen.height)
      prefs.colorDepth = request.colorDepth
    }
    prefs.soundEnabled = false
    prefs.cdromEnabled = false
    prefs.networkingEnabled = request.networking
    prefs.set("frameskip", "0")

    let prefsFile = folder.appending(path: "prefs")
    try prefs.text.write(to: prefsFile, atomically: true, encoding: .utf8)

    let machine = EmulatorMachine(
      id: UUID().uuidString,
      name: folder.lastPathComponent,
      kind: .basiliskII,
      executable: executable,
      preferencesFile: prefsFile.path,
      ownsFolder: true
    )
    return (machine, prefs)
  }
}

/// What the New Emulator sheet asks for.
public struct NewEmulatorRequest: Equatable, Sendable {
  public enum HardDisk: Equatable, Sendable {
    case none
    case existing(String)
    case new(name: String, megabytes: Int)
  }

  var name = "New Mac"
  var rom: String?
  /// The installer, mounted first so the Mac starts up from it.
  var installDisk: String?
  var hardDisk = HardDisk.new(name: "Macintosh HD", megabytes: 80)
  var modelID = 5
  var cpu = 3
  var memoryMB = 8
  var screen = (width: 640, height: 400)
  var colorDepth = 4
  var networking = false

  public static func == (lhs: Self, rhs: Self) -> Bool {
    lhs.name == rhs.name && lhs.rom == rhs.rom && lhs.installDisk == rhs.installDisk && lhs.hardDisk == rhs.hardDisk
      && lhs.modelID == rhs.modelID && lhs.cpu == rhs.cpu && lhs.memoryMB == rhs.memoryMB
      && lhs.screen == rhs.screen && lhs.colorDepth == rhs.colorDepth && lhs.networking == rhs.networking
  }
}

/// Hard disk sizes, with the Macs and systems they suit.
let diskSizeChoices: [(megabytes: Int, note: String)] = [
  (20, "Mac Plus / SE era"),
  (40, "PowerBook 100, 140, 170"),
  (80, "PowerBook 160, 180"),
  (120, "PowerBook 180, 180c"),
  (160, "PowerBook 520, 540"),
  (250, ""),
  (500, "PowerBook 5300"),
  (1000, ""),
  (2000, "Largest volume before System 7.5"),
]

func diskSizeTitle(_ megabytes: Int) -> String {
  let size = megabytes >= 1000 ? "\(megabytes / 1000) GB" : "\(megabytes) MB"
  guard let note = diskSizeChoices.first(where: { $0.megabytes == megabytes })?.note, !note.isEmpty else { return size }
  return "\(size) — \(note)"
}

// MARK: - Duplicates

extension MachineFactory {
  /// The Finder's names for copies: "Quadra copy", then "Quadra copy 2", and
  /// a copy of a copy counts on from it rather than adding another "copy".
  static func duplicateName(of name: String, existing: [String]) -> String {
    var base = name
    if let match = name.firstMatch(of: /^(.*) copy(?: \d+)?$/) { base = String(match.1) }
    let taken = Set(existing)
    if !taken.contains("\(base) copy") { return "\(base) copy" }
    var number = 2
    while taken.contains("\(base) copy \(number)") { number += 1 }
    return "\(base) copy \(number)"
  }

  /// A new emulator with the same prefs (the same ROM, disks, shared folder
  /// and screen), in a folder of its own so its PRAM and screen are its own.
  /// The disks are shared, not copied.
  static func duplicateEmulator(_ machine: EmulatorMachine, name: String, in emulators: URL = emulatorsFolder) throws
    -> (EmulatorMachine, EmulatorPrefs)
  {
    let text = try String(contentsOfFile: machine.preferencesFile, encoding: .utf8)
    let folder = unusedURL(in: emulators, name: name, pathExtension: "")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let prefsFile = folder.appending(path: "prefs")
    try text.write(to: prefsFile, atomically: true, encoding: .utf8)
    let copy = EmulatorMachine(
      id: UUID().uuidString, name: name, kind: machine.kind, executable: machine.executable,
      preferencesFile: prefsFile.path, ownsFolder: true)
    return (copy, EmulatorPrefs(text: text))
  }

  /// The copy keeps the original's CRT look and zoom.
  static func copyDisplaySettings(from id: String, to copy: String, defaults: UserDefaults = .standard) {
    let keys: [(String) -> String] = [
      EmulatorDisplayPreferences.crtKey(machineID:), EmulatorDisplayPreferences.lookKey(machineID:),
      EmulatorDisplayPreferences.curveKey(machineID:), ScreenZoom.key,
    ]
    for key in keys {
      if let value = defaults.object(forKey: key(id)) { defaults.set(value, forKey: key(copy)) }
    }
  }
}
