import ComposableArchitecture
import Foundation
import Testing

@testable import BeigeKit

private func scratch() throws -> URL {
  let url = FileManager.default.temporaryDirectory.appendingPathComponent("devices-" + UUID().uuidString)
  try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
  return url
}

private func emulator(_ id: String, _ name: String, prefs: String = "/nowhere/prefs", managed: Bool = false) -> EmulatorMachine {
  EmulatorMachine(id: id, name: name, kind: .basiliskII, executable: "/bin/BasiliskII", preferencesFile: prefs, isManaged: managed)
}

/// Duplicating an emulator: the same ROM and disks, in a folder of its own.
struct EmulatorDuplicateTests {
  @Test func namesCountUpLikeTheFinder() {
    #expect(MachineFactory.duplicateName(of: "Quadra", existing: ["Quadra"]) == "Quadra copy")
    #expect(MachineFactory.duplicateName(of: "Quadra", existing: ["Quadra", "Quadra copy"]) == "Quadra copy 2")
    #expect(MachineFactory.duplicateName(of: "Quadra copy", existing: ["Quadra", "Quadra copy"]) == "Quadra copy 2")
    #expect(MachineFactory.duplicateName(of: "Quadra copy 2", existing: ["Quadra copy", "Quadra copy 2"]) == "Quadra copy 3")
  }

  @Test func theDuplicateSharesTheROMAndDisksButNotThePrefsFile() throws {
    let base = try scratch()
    defer { try? FileManager.default.removeItem(at: base) }
    let source = base.appendingPathComponent("Quadra/prefs")
    try FileManager.default.createDirectory(at: source.deletingLastPathComponent(), withIntermediateDirectories: true)
    let text = "rom /roms/Quadra.rom\ndisk /disks/System 7.dsk\ndisk */disks/Tools.dsk\nscreen win/640/480\n"
    try text.write(to: source, atomically: true, encoding: .utf8)
    var original = emulator("A", "Quadra", prefs: source.path)
    original.ownsFolder = true

    let (copy, prefs) = try MachineFactory.duplicateEmulator(original, name: "Quadra copy", in: base.appendingPathComponent("Emulators"))
    #expect(copy.id != original.id)
    #expect(copy.name == "Quadra copy")
    #expect(copy.kind == original.kind && copy.executable == original.executable)
    #expect(copy.ownsFolder == true && !copy.isManaged)
    #expect(copy.preferencesFile == base.appendingPathComponent("Emulators/Quadra copy/prefs").path)
    #expect(try String(contentsOfFile: copy.preferencesFile, encoding: .utf8) == text)
    #expect(prefs.rom == "/roms/Quadra.rom")
    #expect(prefs.disks == ["/disks/System 7.dsk", "*/disks/Tools.dsk"])
  }

  @Test func theBeigeEmulatorDuplicatesIntoAnOrdinaryOne() throws {
    let base = try scratch()
    defer { try? FileManager.default.removeItem(at: base) }
    let source = base.appendingPathComponent("prefs")
    try "rom /roms/Quadra.rom\n".write(to: source, atomically: true, encoding: .utf8)
    let (copy, _) = try MachineFactory.duplicateEmulator(
      emulator(EmulatorMachine.managedID, "Code Beige Emulator", prefs: source.path, managed: true), name: "Code Beige Emulator copy",
      in: base.appendingPathComponent("Emulators"))
    #expect(!copy.isManaged && copy.id != EmulatorMachine.managedID && copy.ownsFolder == true)
  }

  @MainActor @Test func theDuplicateLandsUnderItsOriginalReadyToRename() async {
    let store = TestStore(initialState: DeviceManagerFeature.State()) { DeviceManagerFeature() }
    store.exhaustivity = .off
    store.state.$registry.withLock { $0.emulators = [emulator("A", "Quadra"), emulator("B", "Plus")] }
    let copy = emulator("C", "Quadra copy")
    await store.send(.emulatorDuplicated(copy, EmulatorPrefs(text: "rom /r\n"), source: "A"))
    #expect(store.state.registry.emulators.map(\.id) == ["A", "C", "B"])
    #expect(store.state.prefs["C"]?.rom == "/r")
    #expect(store.state.selection == .emulator("C"))
    #expect(store.state.renaming == .emulator("C"))
  }

  @MainActor @Test func aDuplicateOfTheBeigeEmulatorComesFirst() async {
    let store = TestStore(initialState: DeviceManagerFeature.State()) { DeviceManagerFeature() }
    store.exhaustivity = .off
    store.state.$registry.withLock { $0.emulators = [emulator("B", "Plus")] }
    await store.send(.emulatorDuplicated(emulator("C", "Code Beige Emulator copy"), EmulatorPrefs(text: ""), source: EmulatorMachine.managedID))
    #expect(store.state.registry.emulators.map(\.id) == ["C", "B"])
  }
}

/// Renaming any emulator or device in the sidebar.
struct DeviceRenameTests {
  @MainActor @Test func renamesEmulatorsTheBeigeEmulatorAndDevices() async {
    var state = DeviceManagerFeature.State()
    state.managed = emulator(EmulatorMachine.managedID, "Code Beige Emulator", managed: true)
    let store = TestStore(initialState: state) { DeviceManagerFeature() }
    store.exhaustivity = .off
    let kit = RealDevice(id: "K", name: "Chonky Eink", host: "192.168.0.2")
    store.state.$registry.withLock {
      $0.emulators = [emulator("A", "Quadra")]
      $0.realDevices = [kit]
    }

    await store.send(.renameStarted(.emulator("A")))
    #expect(store.state.renaming == .emulator("A"))
    await store.send(.renamed(.emulator("A"), "  Quadra 800  "))
    #expect(store.state.registry.emulators.first?.name == "Quadra 800")
    #expect(store.state.renaming == nil)

    await store.send(.renamed(.emulator(EmulatorMachine.managedID), "Run Target"))
    #expect(store.state.registry.managedName == "Run Target")
    #expect(store.state.managed?.name == "Run Target")

    await store.send(.renamed(.device("K"), "The Kit"))
    #expect(store.state.registry.realDevices.first?.name == "The Kit")
  }

  @MainActor @Test func anEmptyNameKeepsTheOldOne() async {
    let store = TestStore(initialState: DeviceManagerFeature.State()) { DeviceManagerFeature() }
    store.exhaustivity = .off
    store.state.$registry.withLock { $0.emulators = [emulator("A", "Quadra")] }
    await store.send(.renameStarted(.emulator("A")))
    await store.send(.renamed(.emulator("A"), "   "))
    #expect(store.state.registry.emulators.first?.name == "Quadra")
    #expect(store.state.renaming == nil)
  }

  @MainActor @Test func cancellingLeavesTheName() async {
    let store = TestStore(initialState: DeviceManagerFeature.State()) { DeviceManagerFeature() }
    store.exhaustivity = .off
    store.state.$registry.withLock { $0.emulators = [emulator("A", "Quadra")] }
    await store.send(.renameStarted(.emulator("A")))
    await store.send(.renameCancelled)
    #expect(store.state.renaming == nil)
    #expect(store.state.registry.emulators.first?.name == "Quadra")
  }

  @Test func theBeigeEmulatorsNameIsRemembered() throws {
    var registry = DeviceRegistry()
    registry.managedName = "Run Target"
    let decoded = try JSONDecoder().decode(DeviceRegistry.self, from: JSONEncoder().encode(registry))
    #expect(decoded.managedName == "Run Target")
    // Devices.json from before has no such key.
    #expect(try JSONDecoder().decode(DeviceRegistry.self, from: Data(#"{"emulators":[],"realDevices":[],"extraROMs":[],"extraDiskImages":[]}"#.utf8)).managedName == nil)
  }
}

/// Two emulators must never run from the same writable disk at once.
struct SharedDiskTests {
  let quadra = emulator("A", "Quadra")
  let copy = emulator("B", "Quadra copy")
  let plus = emulator("C", "Plus")

  @Test func refusesWhileAnotherRunsFromTheSameDisk() {
    let prefs = [
      "A": EmulatorPrefs(text: "disk /disks/System 7.dsk\n"), "B": EmulatorPrefs(text: "disk /disks/System 7.dsk\n"),
      "C": EmulatorPrefs(text: "disk /disks/Plus.dsk\n"),
    ]
    #expect(
      EmulatorProcess.diskConflict(starting: copy, among: [quadra, plus], prefs: prefs, running: ["A": 42])
        == "Quadra is running from the same disk, System 7.dsk. Quit it first: two Macs writing to one disk would damage it.")
    #expect(EmulatorProcess.diskConflict(starting: copy, among: [quadra, plus], prefs: prefs, running: ["C": 42]) == nil)
    #expect(EmulatorProcess.diskConflict(starting: copy, among: [quadra, plus], prefs: prefs, running: [:]) == nil)
  }

  @Test func readOnlyDisksCanBeShared() {
    let prefs = ["A": EmulatorPrefs(text: "disk */disks/Tools.dsk\n"), "B": EmulatorPrefs(text: "disk */disks/Tools.dsk\n")]
    #expect(EmulatorProcess.diskConflict(starting: copy, among: [quadra], prefs: prefs, running: ["A": 42]) == nil)
    let oneWrites = ["A": EmulatorPrefs(text: "disk /disks/Tools.dsk\n"), "B": EmulatorPrefs(text: "disk */disks/Tools.dsk\n")]
    #expect(EmulatorProcess.diskConflict(starting: copy, among: [quadra], prefs: oneWrites, running: ["A": 42]) != nil)
  }
}
