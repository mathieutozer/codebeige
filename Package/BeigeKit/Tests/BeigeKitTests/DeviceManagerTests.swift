import ComposableArchitecture
import Foundation
import Network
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

// Exercise the real LinkSession over TCP, including a receiver that stops
// acknowledging file chunks. No Classic Mac is needed for these regressions.
private final class UploadTestPeer: @unchecked Sendable {
  enum Mode: Equatable { case acknowledge, holdAfterData }
  private let listener: NWListener
  private let queue = DispatchQueue(label: "beige.upload-tests")
  private let lock = NSLock()
  private var sizes: [Int] = []
  private var overrun = false
  private var readCounts: [Int] = []
  private var checksumCount = 0
  private var connections: [NWConnection] = []
  let mode: Mode
  let version: Int

  init(_ mode: Mode, version: Int = 19) throws {
    self.mode = mode
    self.version = version
    listener = try NWListener(using: .tcp, on: .any)
    listener.newConnectionHandler = { [weak self] connection in self?.accept(connection) }
    listener.start(queue: queue)
  }

  func port() async throws -> UInt16 {
    for _ in 0..<100 {
      if let port = listener.port, port.rawValue != 0 { return port.rawValue }
      try await Task.sleep(for: .milliseconds(20))
    }
    throw NSError(domain: "UploadTestPeer", code: 1)
  }

  func waitForData() async throws {
    for _ in 0..<100 {
      if lock.withLock({ !sizes.isEmpty }) { return }
      try await Task.sleep(for: .milliseconds(20))
    }
    throw NSError(domain: "UploadTestPeer", code: 2)
  }

  var chunks: [Int] { lock.withLock { sizes } }
  var reads: [Int] { lock.withLock { readCounts } }
  var checksums: Int { lock.withLock { checksumCount } }
  var sentAheadOfAcknowledgement: Bool { lock.withLock { overrun } }

  func stop() {
    listener.cancel()
    queue.sync { for connection in connections { connection.cancel() } }
  }

  private func accept(_ connection: NWConnection) {
    connections.append(connection)
    connection.start(queue: queue)
    let state = ConnectionState()
    receive(connection, state)
  }

  private final class ConnectionState: @unchecked Sendable {
    var buffer = Data()
    var awaitingAcknowledgement = false
  }

  private func receive(_ connection: NWConnection, _ state: ConnectionState) {
    connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, complete, error in
      guard let self else { return }
      if let data { state.buffer.append(data) }
      while state.buffer.count >= 8 {
        let start = state.buffer.startIndex
        let bytes = state.buffer
        var count = 0
        for offset in 4..<8 { count = count * 256 + Int(bytes[start+offset]) }
        guard count <= 2*1024*1024, state.buffer.count >= 8+count else { break }
        let type = String(decoding: state.buffer.prefix(4), as: UTF8.self)
        let payload = Data(state.buffer.dropFirst(8).prefix(count))
        state.buffer.removeFirst(8+count)
        switch type {
        case "HELO":
          if state.awaitingAcknowledgement && self.mode == .holdAfterData { break }
          state.awaitingAcknowledgement = false
          self.reply(connection, "INFO", "agent=Beige Link\nversion=\(self.version)\narch=68k\n")
        case "FILE", "DONE": self.reply(connection, "OKAY")
        case "DATA", "RSRC":
          self.lock.withLock {
            if state.awaitingAcknowledgement { self.overrun = true }
            self.sizes.append(count)
          }
          state.awaitingAcknowledgement = true
        case "READ":
          let p = [UInt8](payload)
          guard p.count >= 9 else { self.reply(connection,"FAIL"); continue }
          let offset = p[1..<5].reduce(0) { $0*256+Int($1) }
          let wanted = p[5..<9].reduce(0) { $0*256+Int($1) }
          self.lock.withLock { self.readCounts.append(wanted) }
          let n = max(0,min(wanted,20000-offset))
          var body = Data([0,0,0x4e,0x20])
          body.append(Data(repeating: 97,count:n))
          self.replyData(connection,"BYTE",body)
        case "CSUM":
          self.lock.withLock { self.checksumCount += 1 }
          self.replyData(connection,"CSUM",Data([0,0,0x4e,0x20,0xca,0xbd,0x87,0x31]))
        default: self.reply(connection, "FAIL", "Unexpected request")
        }
      }
      if complete || error != nil { connection.cancel() }
      else { self.receive(connection, state) }
    }
  }

  private func reply(_ connection: NWConnection, _ type: String, _ text: String = "") {
    replyData(connection,type,Data(text.utf8))
  }

  private func replyData(_ connection: NWConnection, _ type: String, _ payload: Data) {
    var bytes = Data(type.utf8)
    let n = UInt32(payload.count)
    bytes.append(contentsOf: [UInt8(n>>24), UInt8((n>>16)&255), UInt8((n>>8)&255), UInt8(n&255)])
    bytes.append(payload)
    connection.send(content: bytes, completion: .contentProcessed { _ in })
  }
}

private actor UploadProgress {
  var values: [(Int, Int)] = []
  func record(_ sent: Int, _ total: Int) { values.append((sent,total)) }
}

struct LinkUploadTests {
  @Test func legacyFileDownloadsUseSmallRepliesAndChecksumFallback() async throws {
    let peer = try UploadTestPeer(.acknowledge)
    defer { peer.stop() }
    let session = LinkSession(host: "127.0.0.1",port: try await peer.port())
    try await session.connect()
    let data = try await session.readAll("Disk:File")
    #expect(data == Data(repeating:97,count:20000))
    let value = try await session.checksum("Disk:File")
    #expect(value.length == 20000)
    #expect(value.crc32 == 0xcabd8731)
    #expect(peer.reads.allSatisfy { $0 <= 4096 })
    #expect(peer.checksums == 0)
    await session.disconnect()
  }

  @Test func modernFileVerificationDoesNotDownloadThePayload() async throws {
    let peer = try UploadTestPeer(.acknowledge,version:20)
    defer { peer.stop() }
    let session = LinkSession(host:"127.0.0.1",port:try await peer.port())
    try await session.connect()
    let value = try await session.checksum("Disk:File")
    #expect(value.length == 20000 && value.crc32 == 0xcabd8731)
    #expect(peer.reads.isEmpty)
    #expect(peer.checksums == 1)
    await session.disconnect()
  }

  private func forks() throws -> ClassicFileForks {
    let file = FileManager.default.temporaryDirectory.appending(path: "upload-"+UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: file) }
    try Data(repeating: 42, count: 80001).write(to: file)
    var result = try ClassicFileForks(contentsOf: file)
    result.resource = Data(repeating: 13, count: 9003)
    return result
  }

  @Test func smallChunksWaitForTheReceiverAndPreserveBothForks() async throws {
    let peer = try UploadTestPeer(.acknowledge)
    defer { peer.stop() }
    let session = LinkSession(host: "127.0.0.1", port: try await peer.port())
    try await session.connect()
    let progress = UploadProgress()
    let file = try forks()
    try await session.put(name: "Test", forks: file) { await progress.record($0,$1) }
    #expect(peer.chunks.allSatisfy { $0 > 0 && $0 <= 4096 })
    #expect(peer.chunks.reduce(0,+) == file.data.count+file.resource.count)
    #expect(!peer.sentAheadOfAcknowledgement)
    let values = await progress.values
    #expect(values.last?.0 == file.data.count+file.resource.count)
    #expect(values.last?.1 == file.data.count+file.resource.count)
    await session.disconnect()
  }

  @Test func cancellationClosesAStalledUploadAndAllowsReconnect() async throws {
    let peer = try UploadTestPeer(.holdAfterData)
    defer { peer.stop() }
    let session = LinkSession(host: "127.0.0.1", port: try await peer.port())
    try await session.connect()
    let progress = UploadProgress()
    let file = try forks()
    let task = Task { try await session.put(name: "Test", forks: file) { await progress.record($0,$1) } }
    try await peer.waitForData()
    task.cancel()
    do { try await task.value; Issue.record("Cancelled upload completed") }
    catch { #expect(error is CancellationError) }
    #expect(await progress.values.isEmpty)
    #expect(!(await session.isConnected))
    #expect(await session.uploadProgress?.phase == "cancelled")
    try await session.connect()
    #expect(await session.isConnected)
    await session.disconnect()
  }

  @Test func aLostAcknowledgementTimesOutWithoutReportingQueuedBytesAsProgress() async throws {
    let peer = try UploadTestPeer(.holdAfterData)
    defer { peer.stop() }
    let session = LinkSession(host: "127.0.0.1", port: try await peer.port(), transferTimeout: .milliseconds(250))
    try await session.connect()
    let progress = UploadProgress()
    do {
      try await session.put(name: "Test", forks: try forks()) { await progress.record($0,$1) }
      Issue.record("Unacknowledged upload completed")
    } catch let error as LinkError {
      #expect(error == .timedOut("HELO during upload"))
    }
    #expect(await progress.values.isEmpty)
    #expect(peer.chunks.count == 1)
    #expect(!(await session.isConnected))
  }
}
