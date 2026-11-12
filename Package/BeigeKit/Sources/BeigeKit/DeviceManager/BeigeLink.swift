import BeigeEnvironment
import BeigeModels
import ClassicIcons
import ComposableArchitecture
import CoreGraphics
import Foundation
import Network

// Beige Link is a small app that runs on the old Mac (ClassicSDK/Link). It
// listens on port 6800 and takes four-character messages, each with a 32-bit
// length: Code Beige sends it apps, launches and quits them, and gets back the
// app's debug log and the screen. See ClassicSDK/Link/PROTOCOL.md.
//
// Beige Link takes one connection at a time, so Run, the Devices window and
// the MCP tools share one `LinkSession` per Mac.

public enum LinkError: LocalizedError, Equatable {
  case unreachable(String)
  case closed
  case timedOut(String)
  case refused(String)
  case badReply(String)

  public var errorDescription: String? {
    switch self {
    case .unreachable(let message): message
    case .closed: "\(AppBrand.linkName) closed the connection."
    case .timedOut(let what): "\(AppBrand.linkName) didn't answer \(what) in time."
    case .refused(let message): message
    case .badReply(let what): "\(AppBrand.linkName) sent something unexpected for \(what)."
    }
  }
}

/// What a Mac running Beige Link says about itself.
public struct LinkInfo: Equatable, Sendable {
  public var fields: [String: String]

  var system: String? { fields["system"].map { "Mac OS \($0)" } }
  var machine: String? { fields["machine"] }
  var isClassicEnvironment: Bool { fields["classic"] == "1" }
  var architecture: String? { fields["arch"] }
  var screen: String? { fields["screen"] }
  var name: String? { fields["name"].flatMap { $0.isEmpty ? nil : $0 } }
  var version: Int? { fields["version"].flatMap { Int($0) } }
  /// When it was compiled, as `__DATE__ __TIME__`.
  var build: String? { fields["build"] }

  init(text: String) {
    var fields: [String: String] = [:]
    for line in text.split(whereSeparator: \.isNewline) {
      let parts = line.split(separator: "=", maxSplits: 1)
      if parts.count == 2 { fields[String(parts[0])] = String(parts[1]) }
    }
    self.fields = fields
  }
}

/// A process on the old Mac.
public struct LinkProcess: Equatable, Sendable {
  public var name: String
  public var creator: String
  public var type: String
  public var size: Int
  public var isFront: Bool
}

struct LinkUploadProgress: Sendable {
  var name: String
  var processedBytes: Int
  var totalBytes: Int
  var phase: String
  var acknowledged: Bool
  var error: String?
}

/// One connection to Beige Link, shared by everything talking to that Mac.
public actor LinkSession {
  public let host: String
  public let port: UInt16

  private var connection: NWConnection?
  private var connecting: Task<Void, Error>?
  private var buffer = Data()
  /// Requests go one at a time; each waits for the reply to the one before.
  private var requestInFlight = false
  private var requestQueue: [CheckedContinuation<Void, Never>] = []
  private var replyWaiter: CheckedContinuation<(String, Data), Error>?
  private var sendWaiters: [UUID: CheckedContinuation<Void, Error>] = [:]
  private let transferTimeout: Duration

  /// Recent log lines, for agents that ask after the fact.
  private(set) var recentLog: [String] = []
  private var partialLogLine = ""
  private var logListeners: [UUID: AsyncStream<String>.Continuation] = [:]
  private var screenListeners: [UUID: AsyncStream<CGImage>.Continuation] = [:]
  private var exitListeners: [UUID: AsyncStream<Void>.Continuation] = [:]
  private var screen = LinkScreen()
  public private(set) var info: LinkInfo?
  private(set) var uploadProgress: LinkUploadProgress?
  /// A frame or screenshot partly arrived: bytes so far and in all. Slow
  /// links take a minute over a whole screen, so the Devices window shows this.
  private(set) var incomingFrame: (received: Int, total: Int)?
  /// The last MOUS with the button down, repeated until it comes up.
  private var heldMouse: Data?
  private var mouseRepeat: Task<Void, Never>?

  init(host: String, port: UInt16, transferTimeout: Duration = .seconds(120)) {
    self.host = host
    self.port = port
    self.transferTimeout = transferTimeout
  }

  var isConnected: Bool { connection != nil }

  // MARK: Connecting

  func connect() async throws {
    if connection != nil { return }
    // Selecting a Mac checks its setup and starts its screen at once. Both
    // share one connection attempt: a second would be turned away, since
    // Beige Link takes one connection at a time.
    if let connecting { return try await connecting.value }
    let attempt = Task {
      do {
        try await open()
      } catch LinkError.unreachable(let message) where message.contains("isn’t running") {
        // Beige Link listens again a moment after each disconnect.
        try await Task.sleep(for: .seconds(1.5))
        try await open()
      }
    }
    connecting = attempt
    defer { connecting = nil }
    try await attempt.value
  }

  private func open() async throws {
    guard let nwPort = NWEndpoint.Port(rawValue: port) else { throw LinkError.unreachable("Port \(port) isn't valid.") }
    let connection = NWConnection(host: NWEndpoint.Host(host), port: nwPort, using: .tcp)
    let host = self.host
    let port = self.port
    try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
      let resumed = LockedFlag()
      connection.stateUpdateHandler = { state in
        switch state {
        case .ready:
          if resumed.set() { continuation.resume() }
        case .waiting(let error), .failed(let error):
          if resumed.set() {
            connection.cancel()
            let refused: Bool = if case .posix(let code) = error { code == .ECONNREFUSED } else { false }
            let message =
              // Local Network privacy shows up as "network is down".
              if connection.currentPath?.unsatisfiedReason == .localNetworkDenied || error == .posix(.ENETDOWN) {
                "macOS is keeping \(AppBrand.name) off your local network. Turn on \(AppBrand.name) in System Settings › Privacy & Security › Local Network; if it’s on already, turn it off and on again (macOS can forget it after \(AppBrand.name) is rebuilt)."
              } else if refused {
                "\(host) answered, but \(AppBrand.linkName) isn’t running on it. Open \(AppBrand.linkName) on the Mac."
              } else {
                "Couldn’t reach \(host) on port \(port): \(error.localizedDescription)"
              }
            continuation.resume(throwing: LinkError.unreachable(message))
          }
        default:
          break
        }
      }
      connection.start(queue: .global(qos: .userInitiated))
      DispatchQueue.global().asyncAfter(deadline: .now() + 8) {
        if resumed.set() {
          connection.cancel()
          continuation.resume(throwing: LinkError.unreachable("\(host) didn’t answer on port \(port). Is it on, and on this network?"))
        }
      }
    }
    connection.stateUpdateHandler = { [weak self] state in
      if case .failed = state { Task { await self?.disconnected() } }
      if case .cancelled = state { Task { await self?.disconnected() } }
    }
    self.connection = connection
    buffer = Data()
    receiveMore(connection)
    // The first reply on a new connection can be slow over a lossy link.
    let reply = try await request("HELO", Data([0, 1]), timeout: .seconds(120))
    guard reply.type == "INFO" else { throw LinkError.badReply("HELO") }
    info = LinkInfo(text: String(decoding: reply.payload, as: UTF8.self))
  }

  public func disconnect() {
    connection?.cancel()
    disconnected()
  }

  private func disconnected() {
    guard connection != nil else { return }
    connection = nil
    replyWaiter?.resume(throwing: LinkError.closed)
    replyWaiter = nil
    let pendingSends = sendWaiters
    sendWaiters = [:]
    for waiter in pendingSends.values { waiter.resume(throwing: LinkError.closed) }
    buffer = Data()
    for listener in screenListeners.values { listener.finish() }
    for listener in logListeners.values { listener.finish() }
    for listener in exitListeners.values { listener.finish() }
    screenListeners = [:]
    logListeners = [:]
    exitListeners = [:]
    screen = LinkScreen()
    incomingFrame = nil
    heldMouse = nil
    mouseRepeat?.cancel()
    mouseRepeat = nil
  }

  private nonisolated func receiveMore(_ connection: NWConnection) {
    connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
      guard let self else { return }
      Task { await self.receiveResult(data, complete: isComplete, error: error, from: connection) }
    }
  }

  private func receiveResult(_ data: Data?, complete: Bool, error: NWError?, from source: NWConnection) {
    // A cancelled connection may still finish a receive after its replacement opened.
    guard connection === source else { return }
    if let data, !data.isEmpty { received(data) }
    if complete || error != nil {
      source.cancel()
      disconnected()
    } else {
      receiveMore(source)
    }
  }

  private func received(_ data: Data) {
    buffer.append(data)
    while buffer.count >= 8 {
      let start = buffer.startIndex
      let length = Int(buffer.bigEndianUInt32(at: start + 4))
      let type = String(decoding: buffer[start..<start + 4], as: UTF8.self)
      let isFrame = type == "FRAM" || type == "SCRN"
      guard buffer.count >= 8 + length else {
        if isFrame { incomingFrame = (buffer.count - 8, length) }
        return
      }
      if isFrame { incomingFrame = nil }
      let payload = Data(buffer[(start + 8)..<(start + 8 + length)])
      buffer.removeSubrange(start..<(start + 8 + length))
      dispatch(type, payload)
    }
  }

  private func dispatch(_ type: String, _ payload: Data) {
    switch type {
    case "LOGL":
      appendLog(payload)
    case "FRAM":
      if (try? screen.apply(payload)) != nil, let image = screen.image() {
        for listener in screenListeners.values { listener.yield(image) }
      }
    case "EXIT":
      for listener in exitListeners.values { listener.yield() }
    default:
      if let waiter = replyWaiter {
        replyWaiter = nil
        waiter.resume(returning: (type, payload))
      }
    }
  }

  private func appendLog(_ payload: Data) {
    // Classic apps end lines with CR, Retro68's stdio with LF.
    let text = partialLogLine + String(decoding: payload.map { $0 == 13 ? 10 : $0 }, as: UTF8.self).macRomanFixed(payload)
    var lines = text.components(separatedBy: "\n")
    partialLogLine = lines.removeLast()
    for line in lines where !line.isEmpty {
      recentLog.append(line)
      for listener in logListeners.values { listener.yield(line) }
    }
    if recentLog.count > 2000 { recentLog.removeFirst(recentLog.count - 2000) }
  }

  // MARK: Requests

  private func send(_ type: String, _ payload: Data) throws {
    guard let connection else { throw LinkError.closed }
    var message = Data(type.utf8.prefix(4))
    message.appendBigEndian(UInt32(payload.count))
    message.append(payload)
    connection.send(content: message, completion: .contentProcessed { _ in })
  }

  /// A bounded network send. Cancellation closes the connection and wakes it,
  /// rather than leaving a put() suspended behind a full TCP send buffer.
  private func sendAndWait(_ type: String, _ payload: Data) async throws {
    guard let connection else { throw LinkError.closed }
    var message = Data(type.utf8.prefix(4))
    message.appendBigEndian(UInt32(payload.count))
    message.append(payload)
    let id = UUID()
    let timer = Task { [weak self, transferTimeout] in
      try await Task.sleep(for: transferTimeout)
      await self?.sendTimedOut(id, type: type)
    }
    defer { timer.cancel() }
    try await withCheckedThrowingContinuation { continuation in
      sendWaiters[id] = continuation
      connection.send(content: message, completion: .contentProcessed { [weak self] error in
        Task { await self?.sendFinished(id, error: error) }
      })
    }
  }

  private func sendFinished(_ id: UUID, error: NWError?) {
    guard let waiter = sendWaiters.removeValue(forKey: id) else { return }
    if let error { waiter.resume(throwing: LinkError.unreachable(error.localizedDescription)) }
    else { waiter.resume() }
  }

  private func sendTimedOut(_ id: UUID, type: String) {
    guard let waiter = sendWaiters.removeValue(forKey: id) else { return }
    waiter.resume(throwing: LinkError.timedOut("sending \(type)"))
    disconnect()
  }

  /// Sends a message and waits for its reply. Requests take turns. The
  /// timeouts are long: over a lossy link (an LC III on BlueSCSI Wi-Fi drops
  /// one packet in twenty) MacTCP waits seconds before sending again.
  func request(_ type: String, _ payload: Data = Data(), timeout: Duration = .seconds(90)) async throws -> (type: String, payload: Data) {
    await takeTurn()
    defer { giveTurn() }
    try send(type, payload)
    return try await awaitReply(type, timeout: timeout)
  }

  /// A request whose reply must be OKAY; FAIL's text becomes the error.
  @discardableResult
  func command(_ type: String, _ payload: Data = Data(), timeout: Duration = .seconds(90)) async throws -> String {
    let reply = try await request(type, payload, timeout: timeout)
    let text = String(data: reply.payload, encoding: .macOSRoman) ?? ""
    switch reply.type {
    case "OKAY": return text
    case "FAIL": throw LinkError.refused(text)
    default: throw LinkError.badReply(type)
    }
  }

  private func awaitReply(_ what: String, timeout: Duration) async throws -> (String, Data) {
    let timer = Task { [weak self] in
      try await Task.sleep(for: timeout)
      await self?.replyTimedOut(what)
    }
    defer { timer.cancel() }
    return try await withCheckedThrowingContinuation { continuation in
      replyWaiter = continuation
    }
  }

  private func replyTimedOut(_ what: String) {
    replyWaiter?.resume(throwing: LinkError.timedOut(what))
    replyWaiter = nil
    // The next reply would be out of step; start over.
    disconnect()
  }

  private func takeTurn() async {
    if !requestInFlight {
      requestInFlight = true
      return
    }
    await withCheckedContinuation { requestQueue.append($0) }
  }

  private func giveTurn() {
    if requestQueue.isEmpty {
      requestInFlight = false
    } else {
      requestQueue.removeFirst().resume()
    }
  }

  // MARK: What Code Beige asks for

  /// Copies an app over, both forks and its Finder type and creator.
  /// `progress` gets bytes sent so far and in all.
  /// With `path` (Beige Link 12), it goes in that folder on the Mac
  /// instead, and an item already there of the same name is left alone.
  func put(
    name: String, forks: ClassicFileForks, into folder: LinkFolder = .builds, path: String? = nil,
    progress: @Sendable (Int, Int) async -> Void
  ) async throws {
    var header = Data(forks.type.prefix(4).utf8)
    header.append(contentsOf: forks.creator.prefix(4).utf8)
    header.appendBigEndian(forks.finderFlags)
    header.appendBigEndian(UInt32(forks.data.count))
    header.appendBigEndian(UInt32(forks.resource.count))
    let macName = name.data(using: .macOSRoman, allowLossyConversion: true) ?? Data(name.utf8)
    header.append(UInt8(min(macName.count, 31)))
    header.append(macName.prefix(31))
    // Beige Link 9 and later read where it goes; older ones ignore it.
    if let path {
      header.append(3)
      header.append(path.data(using: .macOSRoman, allowLossyConversion: true) ?? Data(path.utf8))
    } else if folder != .builds {
      header.append(folder.rawValue)
    }

    await takeTurn()
    defer { giveTurn() }
    try Task.checkCancellation()
    try await withTaskCancellationHandler {
      do {
        let paced = info?.architecture != "PPC"
        uploadProgress = LinkUploadProgress(name: name, processedBytes: 0,
          totalBytes: forks.data.count + forks.resource.count, phase: "uploading", acknowledged: paced)
        try send("FILE", header)
        try expectOkay(try await awaitReply("FILE", timeout: transferTimeout), "FILE")
        // DATA/RSRC have no acknowledgements. On a 68k Mac, use the existing
        // HELO/INFO exchange as an ordered barrier after each small chunk.
        // This bounds outstanding work and progress reflects the receiver,
        // rather than hundreds of KB queued by the modern TCP stack.
        let chunk = paced ? 4096 : 16 * 1024
        let total = forks.data.count + forks.resource.count
        var sent = 0
        var lastReport = 0
        for (type, fork) in [("DATA", forks.data), ("RSRC", forks.resource)] {
          var offset = 0
          while offset < fork.count {
            try Task.checkCancellation()
            let end = min(offset + chunk, fork.count)
            try await sendAndWait(type, Data(fork[fork.startIndex + offset..<fork.startIndex + end]))
            if paced {
              try send("HELO", Data([0, 1]))
              let reply = try await awaitReply("HELO during upload", timeout: transferTimeout)
              guard reply.0 == "INFO" else { throw LinkError.badReply("upload acknowledgement") }
            }
            try Task.checkCancellation()
            sent += end - offset
            uploadProgress?.processedBytes = sent
            offset = end
            if sent - lastReport >= 16 * 1024 || sent == total {
              lastReport = sent
              await progress(sent, total)
            }
          }
        }
        try send("DONE", Data())
        try expectOkay(try await awaitReply("DONE", timeout: transferTimeout), "DONE")
        uploadProgress?.phase = "completed"
      } catch {
        uploadProgress?.phase = Task.isCancelled ? "cancelled" : "failed"
        uploadProgress?.error = error.localizedDescription
        disconnect() // Don't reuse a partially written protocol stream.
        if Task.isCancelled { throw CancellationError() }
        throw error
      }
    } onCancel: {
      Task { await self.disconnect() }
    }
  }

  private func expectOkay(_ reply: (String, Data), _ what: String) throws {
    switch reply.0 {
    case "OKAY": return
    case "FAIL": throw LinkError.refused(String(data: reply.1, encoding: .macOSRoman) ?? "")
    default: throw LinkError.badReply(what)
    }
  }

  func launch(name: String) async throws {
    let macName = name.data(using: .macOSRoman, allowLossyConversion: true) ?? Data(name.utf8)
    try await command("LNCH", Data([UInt8(min(macName.count, 31))]) + macName.prefix(31), timeout: .seconds(120))
  }

  /// Asks the app with this creator to quit. Returns false if it wasn't running.
  @discardableResult
  func quit(creator: String) async throws -> Bool {
    // Beige Link gives the app 20 seconds; the rest is for a slow link.
    try await command("QUIT", Data(creator.prefix(4).utf8), timeout: .seconds(120)) != "not running"
  }

  func processes() async throws -> [LinkProcess] {
    let reply = try await request("PROC")
    guard reply.type == "PROC" else { throw LinkError.badReply("PROC") }
    let text = String(data: reply.payload, encoding: .macOSRoman) ?? ""
    return text.split(separator: "\n").compactMap { line in
      let parts = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
      guard parts.count >= 5 else { return nil }
      return LinkProcess(name: parts[0], creator: parts[1], type: parts[2], size: Int(parts[3]) ?? 0, isFront: parts[4] == "front")
    }
  }

  func setLogging(_ on: Bool) async throws {
    try await command("LOGS", Data([on ? 1 : 0]))
  }

  /// A whole screen, decoded. Black and white sends an eighth of the data.
  func screenshot(blackAndWhite: Bool = false) async throws -> CGImage {
    // A whole screen over a slow, lossy link can take a minute or more.
    let reply = try await request("SHOT", blackAndWhite ? Data([1]) : Data(), timeout: .seconds(300))
    guard reply.type == "SCRN" else { throw LinkError.badReply("SHOT") }
    var shot = LinkScreen()
    try shot.apply(reply.payload)
    guard let image = shot.image() else { throw LinkError.badReply("SHOT") }
    return image
  }

  func click(x: Int, y: Int, count: Int = 1, modifiers: UInt16 = 0) async throws {
    var payload = Data()
    payload.appendBigEndian(UInt16(clamping: x))
    payload.appendBigEndian(UInt16(clamping: y))
    payload.append(UInt8(clamping: count))
    payload.appendBigEndian(modifiers)
    try await command("CLIK", payload)
  }

  /// Whether this Beige Link puts files in the System Folder and restarts
  /// the Mac: version 9 and later.
  var installsInSystemFolder: Bool { (info?.version ?? 0) >= 9 }

  /// Asks the Mac's Finder to restart, which asks each app to quit first.
  func restart() async throws {
    try await command("RSTR")
  }

  /// Whether this Beige Link takes the mouse as it moves (MOUS): version 8 and later.
  var takesLiveMouse: Bool { (info?.version ?? 0) >= 8 }
  /// Whether it shares the clipboard (PSTE and COPY); older ones can only
  /// have the text typed.
  var sharesClipboard: Bool { (info?.version ?? 0) >= 11 }

  /// The pointer where it is now, with the button down or up, as it
  /// happens: Beige Link applies it at interrupt time, so menus and drags
  /// follow even while the Mac's front app tracks the press. No reply. While
  /// the button is down it's repeated every second, since Beige Link lets
  /// go after five without word.
  func mouse(x: Int, y: Int, down: Bool, modifiers: UInt16 = 0) throws {
    var payload = Data()
    payload.appendBigEndian(UInt16(bitPattern: Int16(clamping: x)))
    payload.appendBigEndian(UInt16(bitPattern: Int16(clamping: y)))
    payload.append(down ? 1 : 0)
    payload.appendBigEndian(modifiers)
    try send("MOUS", payload)
    if down {
      heldMouse = payload
      if mouseRepeat == nil {
        mouseRepeat = Task { [weak self] in
          while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(1))
            await self?.repeatHeldMouse()
          }
        }
      }
    } else {
      heldMouse = nil
      mouseRepeat?.cancel()
      mouseRepeat = nil
    }
  }

  private func repeatHeldMouse() {
    if let heldMouse { try? send("MOUS", heldMouse) }
  }

  func type(_ text: String, modifiers: UInt16 = 0) async throws {
    var payload = Data()
    payload.appendBigEndian(modifiers)
    payload.append(text.replacingOccurrences(of: "\n", with: "\r").data(using: .macOSRoman, allowLossyConversion: true) ?? Data())
    // The reply comes once every key is in, at about 20 a second.
    try await command("KEYS", payload, timeout: .seconds(60 + text.count / 10))
  }

  // MARK: Clipboard

  /// Makes text the Mac's clipboard.
  func putClipboard(_ text: String) async throws {
    let mac = text.replacingOccurrences(of: "\r\n", with: "\r").replacingOccurrences(of: "\n", with: "\r")
    try await command("PSTE", mac.data(using: .macOSRoman, allowLossyConversion: true) ?? Data())
  }

  /// The text on the Mac's clipboard.
  func clipboard() async throws -> String {
    let reply = try await request("COPY", Data(), timeout: .seconds(30))
    guard reply.type == "CLIP" else { throw LinkError.badReply("COPY") }
    return (String(data: reply.payload, encoding: .macOSRoman) ?? "").replacingOccurrences(of: "\r", with: "\n")
  }

  /// Pastes text into the app in front: on the clipboard and ⌘V, or typed
  /// by an older Beige Link.
  func paste(_ text: String) async throws {
    if sharesClipboard {
      try await putClipboard(text)
      try await type("v", modifiers: 0x0100)
    } else {
      try await type(text)
    }
  }

  // MARK: Streams

  /// Log lines as the app writes them. Turns logging on.
  func logLines() async throws -> AsyncStream<String> {
    try await setLogging(true)
    let id = UUID()
    let (stream, continuation) = AsyncStream<String>.makeStream()
    logListeners[id] = continuation
    continuation.onTermination = { [weak self] _ in Task { await self?.removeLogListener(id) } }
    return stream
  }

  private func removeLogListener(_ id: UUID) { logListeners[id] = nil }

  /// Fires when the app Beige Link launched quits or crashes.
  func exits() -> AsyncStream<Void> {
    let id = UUID()
    let (stream, continuation) = AsyncStream<Void>.makeStream()
    exitListeners[id] = continuation
    continuation.onTermination = { [weak self] _ in Task { await self?.removeExitListener(id) } }
    return stream
  }

  private func removeExitListener(_ id: UUID) { exitListeners[id] = nil }

  /// The screen as it changes, every `interval` ticks (60ths of a second) at most.
  func screenUpdates(interval: Int = 30, blackAndWhite: Bool = false) async throws -> AsyncStream<CGImage> {
    var payload = Data([1])
    payload.appendBigEndian(UInt16(clamping: interval))
    // Beige Link 4 and earlier ignore this byte and send colour.
    payload.append(blackAndWhite ? 1 : 0)
    screen = LinkScreen()
    try await command("WTCH", payload)
    let id = UUID()
    let (stream, continuation) = AsyncStream<CGImage>.makeStream()
    screenListeners[id] = continuation
    continuation.onTermination = { [weak self] _ in Task { await self?.removeScreenListener(id) } }
    return stream
  }

  private func removeScreenListener(_ id: UUID) async {
    screenListeners[id] = nil
    if screenListeners.isEmpty, connection != nil {
      var payload = Data([0])
      payload.appendBigEndian(UInt16(0))
      _ = try? await command("WTCH", payload)
    }
  }

  func clearLog() {
    recentLog = []
  }

  /// Sends a new Beige Link and has the running one swap itself out.
  /// The connection closes; connect again to reach the new copy.
  func replaceLink(with forks: ClassicFileForks, progress: @Sendable (Int, Int) async -> Void = { _, _ in }) async throws {
    let name = "\(AppBrand.linkName) (new)"
    try await put(name: name, forks: forks, progress: progress)
    let macName = name.data(using: .macOSRoman) ?? Data(name.utf8)
    try await command("UPDT", Data([UInt8(macName.count)]) + macName)
    disconnect()
  }
}

/// The sessions open now, one per Mac.
public enum LinkSessions {
  private static let sessions = LockedValue<[String: LinkSession]>([:])

  /// A connected session for the device, connecting if need be.
  static func session(for device: RealDevice) async throws -> LinkSession {
    let (host, port) = address(of: device)
    let key = "\(host):\(port)"
    let session = sessions.withValue { sessions in
      if let existing = sessions[key] { return existing }
      let session = LinkSession(host: host, port: port)
      sessions[key] = session
      return session
    }
    try await session.connect()
    // Remember which Beige Link the Mac runs, for update warnings.
    if let version = await session.info?.version, device.linkVersion != version {
      @Shared(.devices) var devices
      $devices.withLock { registry in
        if let index = registry.realDevices.firstIndex(where: { $0.id == device.id }) {
          registry.realDevices[index].linkVersion = version
        }
      }
      WorkspaceHealth.notifyChanged()
    }
    return session
  }

  /// Disconnects and forgets the device's session, as for one that went quiet.
  static func forget(_ device: RealDevice) async {
    let (host, port) = address(of: device)
    let session = sessions.withValue { $0.removeValue(forKey: "\(host):\(port)") }
    await session?.disconnect()
  }

  /// `host`, `host:port` or `user@host`; the port defaults to 6800.
  static func address(of device: RealDevice) -> (String, UInt16) {
    var host = device.hostName.trimmingCharacters(in: .whitespaces)
    var port: UInt16 = 6800
    if let colon = host.lastIndex(of: ":"), let value = UInt16(host[host.index(after: colon)...]) {
      port = value
      host = String(host[..<colon])
    }
    return (host, port)
  }
}

// MARK: - The Code Beige emulator

/// Beige Link inside the Code Beige emulator. BasiliskII forwards this Mac's
/// port 6801 to the guest's 6800 (its `redir` preference), so Run copies and
/// launches apps there as on a real Mac. The launch script it replaces typed
/// at the Finder blind: it quit and closed whatever was in front, and opened
/// whatever name came nearest.
enum EmulatorLink {
  static let redirect = "tcp:6801::6800"
  static let device = RealDevice(
    id: "beige-emulator-link", name: "\(AppBrand.name) Emulator", transport: .link, host: "127.0.0.1:6801",
    deployFolder: AppBrand.buildsFolderName)

  /// Adds the port forward to the emulator's preferences, which it reads
  /// when it starts. Returns whether it was there already; an emulator
  /// without user-mode networking can't forward, so it's left alone.
  @discardableResult
  static func ensureRedirect(preferencesFile: String) -> Bool {
    guard var text = try? String(contentsOfFile: preferencesFile, encoding: .utf8) else { return false }
    if text.contains("redir \(redirect)") { return true }
    guard text.contains("ether slirp") else { return false }
    if !text.hasSuffix("\n") { text += "\n" }
    text += "redir \(redirect)\n"
    try? text.write(toFile: preferencesFile, atomically: true, encoding: .utf8)
    return false
  }

  /// A session with Beige Link in the emulator, trying until `seconds`
  /// have passed: it opens a little after the Finder, at startup.
  static func session(waitingUpTo seconds: Double) async -> LinkSession? {
    let deadline = Date().addingTimeInterval(seconds)
    repeat {
      if let session = await attempt() { return session }
      if Date() >= deadline { break }
      try? await Task.sleep(for: .seconds(2))
    } while Date() < deadline
    return nil
  }

  // One try. The forwarded port takes a connection even with nothing
  // listening in the guest, then says nothing, so it gets a few seconds.
  private static func attempt() async -> LinkSession? {
    let session = await withTaskGroup(of: LinkSession?.self) { group in
      group.addTask { try? await LinkSessions.session(for: device) }
      group.addTask {
        try? await Task.sleep(for: .seconds(4))
        return nil
      }
      let first = await group.next() ?? nil
      group.cancelAll()
      return first
    }
    if session == nil { await LinkSessions.forget(device) }
    return session
  }

  enum SetupError: LocalizedError {
    case message(String)
    var errorDescription: String? { if case .message(let text) = self { text } else { nil } }
  }

  /// Puts Beige Link in the emulator's shared folder, opens it there once
  /// (the one time the launch script types at the Finder) and asks it to
  /// open at every startup. Returns what happened, for a person to read.
  static func setUp(log: @Sendable (String) async -> Void) async throws -> String {
    guard let emulator = SetupLocations.manifest?.emulator else {
      throw SetupError.message("Set up the \(AppBrand.name) emulator first, in Workspace Setup.")
    }
    let forwarding = ensureRedirect(preferencesFile: emulator.preferencesFile)
    if let session = await session(waitingUpTo: 1) {
      try await session.command("STRT", Data([1]))
      return "\(AppBrand.linkName) was already running in the emulator; it now opens at every startup."
    }
    await log("Building \(AppBrand.linkName)…")
    let built = try await LinkInstaller.build { _ in }
    let copy = URL(fileURLWithPath: emulator.sharedDirectory).appending(path: AppBrand.linkName)
    let copied = await runProcess("/usr/bin/ditto", [built.application.path, copy.path])
    guard copied.succeeded else { throw SetupError.message("Couldn't copy \(AppBrand.linkName) to the shared folder: \(copied.message)") }
    guard forwarding else {
      return "\(AppBrand.linkName) is in the emulator's shared folder. Restart the emulator so it forwards port 6801, then set up again."
    }
    let machine = URL(fileURLWithPath: emulator.preferencesFile).deletingLastPathComponent()
    guard let receipt = try? JSONSerialization.jsonObject(with: Data(contentsOf: machine.appending(path: "process.json"))) as? [String: Any],
      let socket = receipt["socket"] as? String
    else {
      return "\(AppBrand.linkName) is in the emulator's shared folder (the Unix volume). Start the emulator and open it there once, then set up again."
    }
    await log("Opening \(AppBrand.linkName) in the emulator…")
    let launched = await runProcess(emulator.pythonExecutable, [emulator.launchScript, AppBrand.linkName, "--socket", socket])
    guard launched.succeeded, let session = await session(waitingUpTo: 30) else {
      return "\(AppBrand.linkName) is in the emulator's shared folder but didn't answer. Open it from the Unix volume, then set up again."
    }
    guard await (session.info?.version ?? 0) >= 10 else {
      return "An older \(AppBrand.linkName) answered in the emulator. Update it, then set up again."
    }
    try await session.command("STRT", Data([1]))
    return "\(AppBrand.linkName) is running in the emulator and opens at every startup; Run launches apps through it now."
  }
}

// MARK: - Screen frames

/// The screen as Beige Link sends it: whole on the first frame, then only
/// the bands of rows that changed. Rows are PackBits; indexed depths bring
/// their colour table, 32-bit rows come as red, green and blue planes.
struct LinkScreen {
  private(set) var width = 0
  private(set) var height = 0
  private var depth = 0
  private var colors: [(UInt8, UInt8, UInt8)] = []
  private var pixels: [UInt8] = []

  mutating func apply(_ payload: Data) throws {
    var reader = ByteReader(payload)
    let width = Int(try reader.u16()), height = Int(try reader.u16())
    let depth = Int(try reader.u16()), flags = try reader.u16()
    if width != self.width || height != self.height || depth != self.depth || flags & 1 != 0 {
      self.width = width
      self.height = height
      self.depth = depth
      pixels = [UInt8](repeating: 255, count: width * height * 4)
    }
    if flags & 2 != 0 {
      let count = Int(try reader.u16())
      colors = try (0..<count).map { _ in (try reader.u8(), try reader.u8(), try reader.u8()) }
    }
    let lineBytes = depth == 32 ? width * 3 : (width * depth + 7) / 8
    var line = [UInt8](repeating: 0, count: lineBytes)
    for _ in 0..<(try reader.u16()) {
      let top = Int(try reader.u16()), rows = Int(try reader.u16())
      for row in 0..<rows {
        let length = Int(try reader.u16())
        let packed = try reader.bytes(length)
        unpackBits(packed, into: &line)
        let y = top + row
        guard y < height else { continue }
        decodeRow(line, y: y)
      }
    }
  }

  private func unpackBits(_ packed: Data, into line: inout [UInt8]) {
    var out = 0
    var i = packed.startIndex
    while out < line.count, i < packed.endIndex {
      let count = Int(Int8(bitPattern: packed[i]))
      i += 1
      if count >= 0 {
        for _ in 0...count where out < line.count && i < packed.endIndex {
          line[out] = packed[i]
          out += 1
          i += 1
        }
      } else if count > -128, i < packed.endIndex {
        let value = packed[i]
        i += 1
        for _ in 0..<(1 - count) where out < line.count {
          line[out] = value
          out += 1
        }
      }
    }
  }

  private mutating func decodeRow(_ line: [UInt8], y: Int) {
    var at = y * width * 4
    func put(_ r: UInt8, _ g: UInt8, _ b: UInt8) {
      pixels[at] = r
      pixels[at + 1] = g
      pixels[at + 2] = b
      pixels[at + 3] = 255
      at += 4
    }
    switch depth {
    case 32:
      for x in 0..<width { put(line[x], line[width + x], line[2 * width + x]) }
    case 16:
      for x in 0..<width {
        let v = Int(line[2 * x]) << 8 | Int(line[2 * x + 1])
        put(UInt8((v >> 10 & 31) * 255 / 31), UInt8((v >> 5 & 31) * 255 / 31), UInt8((v & 31) * 255 / 31))
      }
    default:
      let perByte = 8 / max(depth, 1)
      let mask = (1 << depth) - 1
      for x in 0..<width {
        let byte = Int(line[x / perByte])
        let index = byte >> ((perByte - 1 - x % perByte) * depth) & mask
        if index < colors.count {
          let c = colors[index]
          put(c.0, c.1, c.2)
        } else if depth == 1 {
          let v: UInt8 = index == 0 ? 255 : 0
          put(v, v, v)
        } else {
          put(UInt8(index), UInt8(index), UInt8(index))
        }
      }
    }
  }

  func image() -> CGImage? {
    guard width > 0, height > 0,
      let provider = CGDataProvider(data: Data(pixels) as CFData)
    else { return nil }
    return CGImage(
      width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
      provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
  }
}

private struct ByteReader {
  let data: Data
  var offset: Int

  init(_ data: Data) {
    self.data = data
    offset = data.startIndex
  }

  mutating func u8() throws -> UInt8 {
    guard offset < data.endIndex else { throw LinkError.badReply("a frame") }
    defer { offset += 1 }
    return data[offset]
  }

  mutating func u16() throws -> UInt16 {
    UInt16(try u8()) << 8 | UInt16(try u8())
  }

  mutating func bytes(_ count: Int) throws -> Data {
    guard offset + count <= data.endIndex else { throw LinkError.badReply("a frame") }
    defer { offset += count }
    return data[offset..<offset + count]
  }
}

// MARK: - Files

/// An app's two forks and Finder info, read from macOS.
struct ClassicFileForks: Sendable {
  var data: Data
  var resource: Data
  var type: String
  var creator: String
  var finderFlags: UInt16

  init(contentsOf url: URL) throws {
    data = (try? Data(contentsOf: url)) ?? Data()
    resource = (try? Data(contentsOf: url.appending(path: "..namedfork/rsrc"))) ?? Data()
    let info = Self.finderInfo(url) ?? Data(repeating: 0, count: 32)
    type = String(decoding: info.prefix(4), as: UTF8.self)
    creator = String(decoding: info.dropFirst(4).prefix(4), as: UTF8.self)
    finderFlags = UInt16(info[info.startIndex + 8]) << 8 | UInt16(info[info.startIndex + 9])
    if info.allSatisfy({ $0 == 0 }) {
      type = "APPL"
      creator = "????"
    }
  }

  private static func finderInfo(_ url: URL) -> Data? {
    url.withUnsafeFileSystemRepresentation { path -> Data? in
      guard let path else { return nil }
      var bytes = [UInt8](repeating: 0, count: 32)
      let count = getxattr(path, "com.apple.FinderInfo", &bytes, 32, 0, 0)
      return count == 32 ? Data(bytes) : nil
    }
  }
}

/// Where Beige Link puts a file it receives.
enum LinkFolder: UInt8, Sendable {
  case builds = 0
  case extensions = 1
  case controlPanels = 2

  init?(_ product: ProductKind) {
    switch product {
    case .application: return nil
    case .systemExtension: self = .extensions
    case .controlPanel: self = .controlPanels
    }
  }
}

// MARK: - Run

enum LinkDeploy {
  /// Puts an extension or control panel in its System Folder folder. It
  /// takes effect when the Mac restarts, but one that's only resources,
  /// like Classic Emoji, is ready for apps at once.
  static func install(_ file: URL, product: ProductKind, to device: RealDevice, log: @Sendable ([String]) async -> Void) async
    -> Bool
  {
    let name = String(file.lastPathComponent.prefix(31))
    guard let folder = LinkFolder(product), let folderName = product.systemFolder else { return false }
    do {
      let forks = try ClassicFileForks(contentsOf: file)
      await log(["--- Connecting to \(AppBrand.linkName) on \(device.name) ---"])
      let session = try await LinkSessions.session(for: device)
      guard await session.installsInSystemFolder else {
        await log(["\(AppBrand.linkName) on \(device.name) is too old to install into the System Folder. Update it in Devices & Emulators (⇧⌘2)."])
        return false
      }
      await log(["--- Installing \(name) in \(folderName) (\((forks.data.count + forks.resource.count) / 1024) KB) ---"])
      try await session.put(name: name, forks: forks, into: folder) { sent, total in
        await log(["--- Sent \(sent / 1024) of \(total / 1024) KB ---"])
      }
      let hasCode = (try? ResourceFork(data: forks.resource))?.resources.contains { ["INIT", "cdev"].contains($0.type) } ?? false
      await log([
        hasCode
          ? "=== Installed \(name) in \(folderName) on \(device.name). Restart the Mac to load it. ==="
          : "=== Installed \(name) in \(folderName) on \(device.name). Apps can use it now. ==="
      ])
      return true
    } catch {
      await log(["\(AppBrand.linkName): \(error.localizedDescription)"])
      return false
    }
  }

  /// Quits the running copy, sends the new build, launches it, and turns on its log.
  static func deploy(_ application: URL, to device: RealDevice, log: @Sendable ([String]) async -> Void) async -> LinkSession? {
    let name = String(application.deletingPathExtension().lastPathComponent.prefix(31))
    do {
      let forks = try ClassicFileForks(contentsOf: application)
      await log(["--- Connecting to \(AppBrand.linkName) on \(device.name) ---"])
      let session = try await LinkSessions.session(for: device)
      if try await session.quit(creator: forks.creator) {
        await log(["--- Quit the running \(name) ---"])
      }
      await log(["--- Sending \(name) (\((forks.data.count + forks.resource.count) / 1024) KB) ---"])
      try await session.put(name: name, forks: forks) { sent, total in
        await log(["--- Sent \(sent / 1024) of \(total / 1024) KB ---"])
      }
      await session.clearLog()
      try await session.setLogging(true)
      try await session.launch(name: name)
      await log(["=== Launched \(name) on \(device.name) ==="])
      return session
    } catch {
      await log(["\(AppBrand.linkName): \(error.localizedDescription)"])
      return nil
    }
  }
}

// MARK: - Helpers

private final class LockedFlag: @unchecked Sendable {
  private let lock = NSLock()
  private var value = false

  /// True the first time only.
  func set() -> Bool {
    lock.lock()
    defer { lock.unlock() }
    if value { return false }
    value = true
    return true
  }
}

final class LockedValue<Value>: @unchecked Sendable {
  private let lock = NSLock()
  private var value: Value

  init(_ value: Value) { self.value = value }

  func withValue<Result>(_ body: (inout Value) -> Result) -> Result {
    lock.lock()
    defer { lock.unlock() }
    return body(&value)
  }
}

extension Data {
  fileprivate func bigEndianUInt32(at index: Index) -> UInt32 {
    self[index..<index + 4].reduce(0) { $0 << 8 | UInt32($1) }
  }

  fileprivate mutating func appendBigEndian(_ value: UInt32) {
    append(contentsOf: [UInt8(value >> 24 & 0xFF), UInt8(value >> 16 & 0xFF), UInt8(value >> 8 & 0xFF), UInt8(value & 0xFF)])
  }

  fileprivate mutating func appendBigEndian(_ value: UInt16) {
    append(contentsOf: [UInt8(value >> 8), UInt8(value & 0xFF)])
  }
}

extension String {
  /// Log text is Mac OS Roman; decode it as such rather than as UTF-8.
  fileprivate func macRomanFixed(_ original: Data) -> String {
    guard original.contains(where: { $0 >= 0x80 }) else { return self }
    return String(data: Data(original.map { $0 == 13 ? 10 : $0 }), encoding: .macOSRoman) ?? self
  }
}

// MARK: - Updating Beige Link

/// Where an update of Beige Link on a Mac has got to.
public enum LinkUpdatePhase: Equatable, Sendable {
  case building
  case sending(sent: Int, total: Int)
  /// The old copy has handed over; waiting for the new one to answer.
  case swapping
  case updated(version: Int)
  case failed(String)
}

enum LinkUpdater {
  /// Builds Beige Link from the SDK, swaps it in on the Mac, and waits for
  /// the new copy to answer. Returns the version that answered.
  static func update(_ device: RealDevice, progress: @Sendable (LinkUpdatePhase) async -> Void) async throws -> Int {
    await progress(.building)
    let built = try await LinkInstaller.build { _ in }
    let forks = try ClassicFileForks(contentsOf: built.application)
    let expected = ToolUpdates.linkVersion()
    let session = try await LinkSessions.session(for: device)
    await progress(.sending(sent: 0, total: forks.data.count + forks.resource.count))
    try await session.replaceLink(with: forks) { sent, total in await progress(.sending(sent: sent, total: total)) }
    await progress(.swapping)
    // The old copy allows three seconds before quitting; don't mistake its
    // reply during that handoff for a failed update. The new one listens once
    // the port is free. Beige Link 7 and later put themselves back if the
    // new copy doesn't start, so the old version may answer instead.
    var olderVersion: Int?
    try await Task.sleep(for: .seconds(4))
    for _ in 0..<30 {
      try await Task.sleep(for: .seconds(2))
      guard (try? await session.connect()) != nil, let version = await session.info?.version else { continue }
      if let expected, version < expected {
        olderVersion = version
        await session.disconnect()
        continue
      }
      return version
    }
    if let olderVersion {
      throw LinkError.refused("\(AppBrand.linkName) still reports version \(olderVersion) after waiting for the update to start.")
    }
    throw LinkError.unreachable("The new \(AppBrand.linkName) didn’t answer within a minute. If the Mac shows no \(AppBrand.linkName), open it there.")
  }
}

// MARK: - Getting Beige Link onto a Mac

/// Builds Beige Link from the Classic SDK, for copying to an old Mac by
/// hand the first time. After that, Run keeps everything else up to date.
enum LinkInstaller {
  static var folder: URL { AppFolders.support.appending(path: AppBrand.linkName) }

  struct Result: Sendable {
    /// The app with its resource fork, for AppleShare or a disk the Mac can read.
    let application: URL
    /// MacBinary, for a Mac that can download or unpack it (StuffIt Expander).
    let macBinary: URL
    /// An 800K floppy image.
    let diskImage: URL
  }

  /// Builds a 68K Release copy, which runs on every Mac from System 7 on,
  /// PowerPC and Classic included.
  static func build(log: @Sendable (String) async -> Void) async throws -> Result {
    guard let manifest = SetupLocations.manifest else {
      throw LinkError.refused("Set up the build tools first, in \(AppBrand.name) › Workspace Setup.")
    }
    let source = URL(fileURLWithPath: manifest.sdkRoot).appending(path: "Link")
    guard SDKResolver.documentURL(inProject: source) != nil else {
      throw LinkError.refused("This Classic SDK doesn’t include \(AppBrand.linkName). Update it in Workspace Setup.")
    }
    // Build output stays out of the SDK checkout.
    let build = folder.appending(path: "build")
    try FileManager.default.createDirectory(at: build, withIntermediateDirectories: true)
    await log("Configuring…")
    let configure = await runProcess(manifest.cmakeExecutable, [
      "-S", source.path, "-B", build.path,
      "-DCMAKE_TOOLCHAIN_FILE=\(manifest.toolchainFile)", "-DCMAKE_BUILD_TYPE=Release",
      "-DCLASSIC_SDK_ROOT=\(manifest.sdkRoot)", "-DCLASSIC_SWIFT_EXECUTABLE=\(manifest.swiftExecutable)",
    ])
    guard configure.succeeded else { throw LinkError.refused("CMake couldn’t configure \(AppBrand.linkName): \(configure.message.suffix(400))") }
    await log("Building…")
    let made = await runProcess(manifest.cmakeExecutable, ["--build", build.path, "-j", "8"])
    guard made.succeeded else { throw LinkError.refused("\(AppBrand.linkName) didn’t build: \(made.message.suffix(400))") }

    let fileManager = FileManager.default
    let result = Result(
      application: folder.appending(path: AppBrand.linkName),
      macBinary: folder.appending(path: AppBrand.linkName + ".bin"),
      diskImage: folder.appending(path: AppBrand.linkName + ".dsk"))
    for (from, to) in [("BeigeLink.APPL", result.application), ("BeigeLink.bin", result.macBinary), ("BeigeLink.dsk", result.diskImage)] {
      try? fileManager.removeItem(at: to)
      // ditto keeps the resource fork and Finder info.
      let copied = await runProcess("/usr/bin/ditto", [build.appending(path: from).path, to.path])
      guard copied.succeeded else { throw LinkError.refused("Couldn’t copy \(from): \(copied.message)") }
    }
    await log("Built.")
    return result
  }

  /// Puts a built Beige Link on an AppleShare device's volume, resource fork
  /// and all, for the old Mac to copy from. Returns what to do on the Mac.
  static func copy(_ result: Result, to share: RealDevice, log: @Sendable (String) async -> Void) async throws -> String {
    await log("Copying to “\(share.volumeName)”…")
    let lines = LockedValue<[String]>([])
    let copied = await RealMacDeploy.deploy(result.application, to: share) { new in lines.withValue { $0 += new } }
    guard copied else {
      throw LinkError.refused(lines.withValue { $0 }.last ?? "Couldn’t copy it to \(share.volumeName).")
    }
    return "\(AppBrand.linkName) is on the “\(share.volumeName)” volume. On the old Mac, mount it in the Chooser, copy \(AppBrand.linkName) to the hard disk, and open it there."
  }
}
