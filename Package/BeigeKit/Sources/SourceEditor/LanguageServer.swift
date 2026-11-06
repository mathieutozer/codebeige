import Foundation

/// A Language Server Protocol client over a server's stdin and stdout, with
/// just what the editor uses: requests, notifications and their replies.
/// Messages cross in and out as JSON `Data` so they stay Sendable.
public actor LanguageServer {
  public struct Failure: LocalizedError {
    let message: String
    public var errorDescription: String? { message }
  }

  private let process = Process()
  private let toServer = Pipe()
  private let fromServer = Pipe()
  private var nextID = 1
  private var pending: [Int: CheckedContinuation<Data, Error>] = [:]
  private var buffer = Data()

  public init(executable: URL, arguments: [String], directory: URL) {
    process.executableURL = executable
    process.arguments = arguments
    process.currentDirectoryURL = directory
    process.standardInput = toServer
    process.standardOutput = fromServer
    process.standardError = FileHandle.nullDevice
  }

  public func start() throws {
    // Read in order: each chunk goes through one stream to the actor.
    let (chunks, continuation) = AsyncStream<Data>.makeStream()
    fromServer.fileHandleForReading.readabilityHandler = { handle in
      let data = handle.availableData
      if data.isEmpty {
        handle.readabilityHandler = nil
        continuation.finish()
      } else {
        continuation.yield(data)
      }
    }
    process.terminationHandler = { _ in continuation.finish() }
    try process.run()
    Task { [weak self] in
      for await chunk in chunks { await self?.receive(chunk) }
      await self?.failPending()
    }
  }

  public func stop() {
    if process.isRunning { process.terminate() }
  }

  /// Sends a request and waits for its `result`, as JSON.
  public func request(_ method: String, params: Data) async throws -> Data {
    let id = nextID
    nextID += 1
    return try await withCheckedThrowingContinuation { continuation in
      pending[id] = continuation
      do {
        try send(id: id, method: method, params: params)
      } catch {
        pending[id] = nil
        continuation.resume(throwing: error)
      }
    }
  }

  public func notify(_ method: String, params: Data) throws {
    try send(id: nil, method: method, params: params)
  }

  private func send(id: Int?, method: String, params: Data) throws {
    guard process.isRunning else { throw Failure(message: "The language server isn't running.") }
    var message: [String: Any] = ["jsonrpc": "2.0", "method": method]
    if let id { message["id"] = id }
    message["params"] = try JSONSerialization.jsonObject(with: params, options: .fragmentsAllowed)
    let body = try JSONSerialization.data(withJSONObject: message)
    var frame = Data("Content-Length: \(body.count)\r\n\r\n".utf8)
    frame.append(body)
    try toServer.fileHandleForWriting.write(contentsOf: frame)
  }

  private func receive(_ chunk: Data) {
    buffer.append(chunk)
    while let headerEnd = buffer.range(of: Data("\r\n\r\n".utf8)) {
      let header = String(decoding: buffer[buffer.startIndex..<headerEnd.lowerBound], as: UTF8.self)
      guard let length = header.split(separator: "\r\n").compactMap({ line -> Int? in
        let parts = line.split(separator: ":", maxSplits: 1)
        guard parts.count == 2, parts[0].lowercased() == "content-length" else { return nil }
        return Int(parts[1].trimmingCharacters(in: .whitespaces))
      }).first else {
        buffer.removeAll()
        return
      }
      let bodyStart = headerEnd.upperBound
      guard buffer.distance(from: bodyStart, to: buffer.endIndex) >= length else { return }
      let bodyEnd = buffer.index(bodyStart, offsetBy: length)
      let body = buffer[bodyStart..<bodyEnd]
      buffer = Data(buffer[bodyEnd...])
      handle(Data(body))
    }
  }

  private func handle(_ body: Data) {
    guard let message = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any],
      let id = message["id"] as? Int, message["method"] == nil,
      let continuation = pending.removeValue(forKey: id)
    else { return }  // Notifications and server requests aren't used yet.
    if let error = message["error"] as? [String: Any] {
      continuation.resume(throwing: Failure(message: error["message"] as? String ?? "The language server failed."))
    } else {
      let result = message["result"] ?? NSNull()
      continuation.resume(returning: (try? JSONSerialization.data(withJSONObject: result, options: .fragmentsAllowed)) ?? Data("null".utf8))
    }
  }

  private func failPending() {
    for continuation in pending.values {
      continuation.resume(throwing: Failure(message: "The language server stopped."))
    }
    pending.removeAll()
  }
}
