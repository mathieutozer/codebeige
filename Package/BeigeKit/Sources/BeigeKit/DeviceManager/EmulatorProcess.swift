import AppKit
import BeigeEnvironment
import ComposableArchitecture
import Foundation

/// Starts, stops and finds emulator processes.
///
/// The managed emulator follows the setup runner's conventions (`process.json`
/// next to the prefs, an automation socket name, `--vmdir`), so a Run after
/// Start reuses the same emulator instead of complaining about it.
enum EmulatorProcess {
  /// Running emulators keyed by machine id, matched by the prefs file on their command line.
  static func running(_ machines: [EmulatorMachine]) -> [String: Int32] {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/bin/ps")
    process.arguments = ["-axo", "pid=,command="]
    let pipe = Pipe()
    process.standardOutput = pipe
    guard (try? process.run()) != nil else { return [:] }
    // Reading to the end is enough: waitUntilExit() can miss the exit and hang.
    let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)

    var running: [String: Int32] = [:]
    for line in output.split(separator: "\n") {
      let trimmed = line.trimmingCharacters(in: .whitespaces)
      guard let space = trimmed.firstIndex(of: " "), let pid = Int32(trimmed[..<space]) else { continue }
      let command = trimmed[space...]
      // Match the executable by name: launches may resolve symlinks in its path.
      for machine in machines
      where command.contains(machine.preferencesFile)
        && command.contains(URL(fileURLWithPath: machine.executable).lastPathComponent)
      {
        running[machine.id] = pid
      }
    }
    return running
  }

  /// The prefs' disks by path, each true when it's opened read-only (a "*"
  /// before the path).
  static func disks(_ prefs: EmulatorPrefs?) -> [String: Bool] {
    var result: [String: Bool] = [:]
    for disk in prefs?.disks ?? [] {
      let readOnly = disk.hasPrefix("*")
      let path = URL(fileURLWithPath: readOnly ? String(disk.dropFirst()) : disk).standardizedFileURL.path
      result[path] = (result[path] ?? true) && readOnly
    }
    return result
  }

  /// Why the machine mustn't start now: another emulator is running from one
  /// of its disks, and both writing to it would damage it. Disks both open
  /// read-only are fine to share.
  static func diskConflict(
    starting machine: EmulatorMachine, among others: [EmulatorMachine], prefs: [String: EmulatorPrefs],
    running: [String: Int32]
  ) -> String? {
    let mine = disks(prefs[machine.id])
    for other in others where other.id != machine.id && running[other.id] != nil {
      for (path, readOnly) in disks(prefs[other.id]).sorted(by: { $0.key < $1.key }) {
        if let mineReadOnly = mine[path], !(mineReadOnly && readOnly) {
          let name = URL(fileURLWithPath: path).lastPathComponent
          return "\(other.name) is running from the same disk, \(name). Quit it first: two Macs writing to one disk would damage it."
        }
      }
    }
    return nil
  }

  /// Every emulator Code Beige knows: Workspace Setup's and the registry's.
  static var allMachines: [EmulatorMachine] {
    @Shared(.devices) var registry
    return (EmulatorMachine.managed.map { [$0] } ?? []) + registry.emulators
  }

  /// Why the machine can't start now: another emulator Code Beige knows is
  /// running from one of its writable disks.
  static func startConflict(_ machine: EmulatorMachine) -> String? {
    let others = allMachines.filter { $0.id != machine.id }
    var prefs: [String: EmulatorPrefs] = [:]
    for candidate in others + [machine] {
      prefs[candidate.id] = EmulatorPrefs(text: (try? String(contentsOfFile: candidate.preferencesFile, encoding: .utf8)) ?? "")
    }
    let mine = Set(disks(prefs[machine.id]).keys)
    let sharing = others.filter { !mine.isDisjoint(with: disks(prefs[$0.id]).keys) }
    guard !sharing.isEmpty else { return nil }
    return diskConflict(starting: machine, among: sharing, prefs: prefs, running: running(sharing))
  }

  static func start(_ machine: EmulatorMachine) throws {
    // Checked here rather than from cached state: two copies booting from the
    // same disk image leave one stuck at the flashing question-mark disk.
    guard running([machine])[machine.id] == nil else {
      throw DeviceError("\(machine.name) is already running.")
    }
    // The same goes for two emulators sharing a disk, such as a duplicate.
    if let conflict = startConflict(machine) { throw DeviceError(conflict) }
    let prefs = URL(fileURLWithPath: machine.preferencesFile)
    let directory = prefs.deletingLastPathComponent()
    guard FileManager.default.isExecutableFile(atPath: machine.executable) else {
      throw DeviceError("\(machine.kind.rawValue) isn't at \(machine.executable).")
    }
    // So Run can reach Beige Link in the guest.
    if machine.isManaged { EmulatorLink.ensureRedirect(preferencesFile: machine.preferencesFile) }
    let process = Process()
    process.executableURL = URL(fileURLWithPath: machine.executable)
    process.currentDirectoryURL = directory
    var arguments = ["--config", prefs.path]
    var socket: String?
    if machine.isManaged {
      socket = "codebeige-\(getuid())-\(UUID().uuidString.prefix(12).lowercased()).sock"
      arguments = ["--vmdir", directory.path] + arguments + ["--automation", socket!]
      let log = SetupLocations.root.appending(path: "logs/editor-emulator.log")
      if !FileManager.default.fileExists(atPath: log.path) {
        FileManager.default.createFile(atPath: log.path, contents: nil)
      }
      if let handle = try? FileHandle(forWritingTo: log) {
        handle.seekToEndOfFile()
        process.standardOutput = handle
        process.standardError = handle
      }
    } else {
      process.standardOutput = FileHandle.nullDevice
      process.standardError = FileHandle.nullDevice
    }
    let capabilities = EmulatorCapabilities.of(machine.executable)
    if machine.ownsFolder == true, !machine.isManaged, capabilities.machineFolder {
      // Its PRAM (startup disk, sound, …) stays in its own folder.
      arguments = ["--vmdir", directory.path] + arguments
    }
    if capabilities.sharedScreen {
      arguments += ["--sharedfb", machine.framebufferPath]
    }
    if capabilities.hiddenWindow {
      arguments += ["--hidewindow", "true"]
    }
    process.arguments = arguments
    try process.run()

    if let socket {
      // Record the executable as the command line shows it: the setup runner
      // looks for this string there before reusing the emulator.
      let launched = processField("comm", pid: process.processIdentifier) ?? machine.executable
      let receipt: [String: Any] = [
        "pid": process.processIdentifier, "executable": launched,
        "preferences": machine.preferencesFile, "socket": socket,
      ]
      try JSONSerialization.data(withJSONObject: receipt).write(to: directory.appending(path: "process.json"))
    }
  }

  /// Quits the emulator and waits for it to exit. Returns whether it's gone.
  ///
  /// An emulator that shares its screen is shut down the way a person would:
  /// the power key, then Return for the "Shut Down" default button, so Mac OS
  /// closes cleanly. Otherwise (or if that doesn't finish in time) it's
  /// force-quit, and Mac OS will mention the improper shutdown on next boot.
  @discardableResult
  static func stopAndWait(_ machine: EmulatorMachine, pid: Int32) async -> Bool {
    if let screen = SharedFramebuffer(path: machine.framebufferPath), screen.ownerPID == pid, screen.acceptsInput {
      // A modal alert (say, "not shut down properly" at startup) swallows the
      // power key; the first Return clears it, so try a few rounds.
      // A hung Mac never answers, so don't wait long before force-quitting.
      for _ in 0..<2 {
        screen.send([.keyDown(code: powerKey), .keyUp(code: powerKey)])
        // Give the confirmation dialog time to appear before answering it.
        try? await Task.sleep(for: .milliseconds(1500))
        screen.send([.keyDown(code: returnKey), .keyUp(code: returnKey)])
        if await waitForExit(pid, timeout: .seconds(6)) { return true }
      }
    }
    kill(pid, SIGTERM)
    if await waitForExit(pid, timeout: .seconds(4)) { return true }
    kill(pid, SIGKILL)
    return await waitForExit(pid, timeout: .seconds(2))
  }

  private static let powerKey = 0x7F
  private static let returnKey = 0x24

  private static func waitForExit(_ pid: Int32, timeout: Duration) async -> Bool {
    let deadline = ContinuousClock.now + timeout
    while isAlive(pid) {
      if ContinuousClock.now > deadline { return false }
      try? await Task.sleep(for: .milliseconds(200))
    }
    return true
  }

  private static func isAlive(_ pid: Int32) -> Bool {
    kill(pid, 0) == 0
  }

  /// Waits until the emulator has been up long enough for the Finder to have
  /// started, so an app launched into it right away isn't lost mid-boot.
  static func waitUntilBooted(pid: Int32, bootTime: TimeInterval = 25) async {
    guard let uptime = uptime(pid: pid), uptime < bootTime else { return }
    try? await Task.sleep(for: .seconds(bootTime - uptime))
  }

  /// Seconds since the process started (`ps`'s `[[dd-]hh:]mm:ss`).
  static func uptime(pid: Int32) -> TimeInterval? {
    guard let elapsed = processField("etime", pid: pid) else { return nil }
    let dayParts = elapsed.split(separator: "-")
    let days = dayParts.count == 2 ? Double(dayParts[0]) ?? 0 : 0
    let clock = (dayParts.last ?? "").split(separator: ":").compactMap { Double($0) }
    return days * 86400 + clock.reduce(0) { $0 * 60 + $1 }
  }

  private static func processField(_ field: String, pid: Int32) -> String? {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/bin/ps")
    process.arguments = ["-o", "\(field)=", "-p", String(pid)]
    let pipe = Pipe()
    process.standardOutput = pipe
    guard (try? process.run()) != nil else { return nil }
    // Reading to the end is enough: waitUntilExit() can miss the exit and hang.
    let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    let value = output.trimmingCharacters(in: .whitespacesAndNewlines)
    return value.isEmpty ? nil : value
  }

  @MainActor
  static func bringToFront(pid: Int32) {
    NSRunningApplication(processIdentifier: pid)?.activate()
  }
}

struct DeviceError: LocalizedError {
  let message: String
  init(_ message: String) { self.message = message }
  var errorDescription: String? { message }
}
