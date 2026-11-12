import AppKit
import BeigeModels
import ClassicIcons
import ComposableArchitecture
import Foundation
import IconCatalog
import Network

/// A Model Context Protocol server inside the app, so an agent can build a
/// Classic Mac app end to end: edit the open project, write and build source,
/// set up GraphQL, run it, and look at and click around the emulator.
///
/// Speaks MCP's Streamable HTTP transport with plain JSON responses (no SSE)
/// on the loopback interface only. Connect Claude Code with:
///
///     claude mcp add --transport http codebeige http://127.0.0.1:7341/mcp
@MainActor
public final class MCPServer {
  public static let shared = MCPServer()

  /// Override with `defaults write com.tozer.codebeige MCPServerPort <port>`.
  public static var port: UInt16 {
    let custom = UserDefaults.standard.integer(forKey: "MCPServerPort")
    return (1...65535).contains(custom) ? UInt16(custom) : 7341
  }

  public static var endpoint: String { "http://127.0.0.1:\(port)/mcp" }

  private var listener: NWListener?
  private var projects: [ObjectIdentifier: OpenProject] = [:]
  lazy var tools: [MCPTool] = projectTools + iconTools + iconDrawingTools + sourceTools + buildTools + graphQLTools + sampleServiceTools + emulatorTools + deviceTools + deviceFileTools + windowTools + setupTools

  private struct OpenProject {
    weak var store: StoreOf<BeigeFeature>?
    var lastActive: Date
  }

  // MARK: - Open projects

  /// Called by each document window so tools can find its store.
  public func register(_ store: StoreOf<BeigeFeature>) {
    start()
    projects[ObjectIdentifier(store)] = OpenProject(store: store, lastActive: .now)
  }

  public func unregister(_ store: StoreOf<BeigeFeature>) {
    projects[ObjectIdentifier(store)] = nil
  }

  /// Open projects, most recently used first.
  var openStores: [StoreOf<BeigeFeature>] {
    projects = projects.filter { $0.value.store != nil }
    return projects.values
      .sorted { $0.lastActive > $1.lastActive }
      .compactMap(\.store)
  }

  func markActive(_ store: StoreOf<BeigeFeature>) {
    projects[ObjectIdentifier(store)]?.lastActive = .now
  }

  // MARK: - Listener

  public func start() {
    // The icon library's Edit a Copy adds to the project used last.
    IconLibraryBridge.editCopy = { [weak self] name, large, small in
      guard let store = self?.openStores.first else { return false }
      let icons = store.withState { Array($0.iconEditor.icons) }
      let icon = IconDefinition(
        name: name, resourceID: icons.isEmpty ? 128 : icons.nextResourceID,
        large: IconLayerStack(size: 32, bitmap: large), small: small.map { IconLayerStack(size: 16, bitmap: $0) })
      store.send(.selectionChanged(.icons))
      store.send(.iconEditor(.addIcon(icon)))
      NSApp.activate()
      return true
    }
    guard listener == nil, let port = NWEndpoint.Port(rawValue: Self.port) else { return }
    let parameters = NWParameters.tcp
    parameters.requiredInterfaceType = .loopback
    parameters.allowLocalEndpointReuse = true
    guard let listener = try? NWListener(using: parameters, on: port) else { return }
    listener.newConnectionHandler = { connection in
      MainActor.assumeIsolated { self.accept(connection) }
    }
    listener.stateUpdateHandler = { state in
      if case .failed(let error) = state {
        print("\(AppBrand.name) MCP server failed on port \(port): \(error)")
      }
    }
    listener.start(queue: .main)
    self.listener = listener
  }

  private func accept(_ connection: NWConnection) {
    connection.start(queue: .main)
    receive(on: connection, buffer: Data())
  }

  private func receive(on connection: NWConnection, buffer: Data) {
    connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { data, _, isComplete, error in
      MainActor.assumeIsolated {
        var buffer = buffer
        if let data { buffer.append(data) }
        guard buffer.count <= 1 << 20 else {
          connection.send(content: HTTPResponse(status: 413).serialized, completion: .contentProcessed { _ in connection.cancel() })
          return
        }
        if let request = HTTPRequest(parsing: buffer) {
          Task {
            let response = await self.respond(to: request)
            connection.send(content: response.serialized, completion: .contentProcessed { _ in connection.cancel() })
          }
        } else if isComplete || error != nil {
          connection.cancel()
        } else {
          self.receive(on: connection, buffer: buffer)
        }
      }
    }
  }

  // MARK: - HTTP → JSON-RPC

  private func respond(to request: HTTPRequest) async -> HTTPResponse {
    // Browsers send Origin; refuse pages trying to drive the app (DNS rebinding).
    if let origin = request.headers["origin"], !Self.isLocalOrigin(origin) {
      return HTTPResponse(status: 403)
    }
    if request.path == "/starwars/graphql" {
      return await SampleServices.proxy(request)
    }
    if request.path == ClaudeChatService.path {
      return await ClaudeChatService.shared.handle(request)
    }
    guard request.path.hasPrefix("/mcp") || request.path == "/" else {
      return HTTPResponse(status: 404)
    }
    switch request.method {
    case "POST": break
    case "DELETE": return HTTPResponse(status: 200)
    default: return HTTPResponse(status: 405, headers: ["Allow": "POST, DELETE"])
    }

    guard let message = try? JSONSerialization.jsonObject(with: request.body) else {
      return .json(Self.error(id: NSNull(), code: -32700, message: "Parse error"), status: 400)
    }
    if let batch = message as? [[String: Any]] {
      var replies: [[String: Any]] = []
      for item in batch {
        if let reply = await handle(item) { replies.append(reply) }
      }
      return replies.isEmpty ? HTTPResponse(status: 202) : .json(replies)
    }
    guard let object = message as? [String: Any] else {
      return .json(Self.error(id: NSNull(), code: -32600, message: "Invalid request"), status: 400)
    }
    guard let reply = await handle(object) else { return HTTPResponse(status: 202) }
    return .json(reply)
  }

  /// Returns nil for notifications and client responses, which get no reply.
  private func handle(_ message: [String: Any]) async -> [String: Any]? {
    guard let method = message["method"] as? String, let id = message["id"] else { return nil }
    let params = message["params"] as? [String: Any] ?? [:]
    let result: [String: Any]
    switch method {
    case "initialize":
      result = [
        "protocolVersion": params["protocolVersion"] as? String ?? "2025-06-18",
        "capabilities": ["tools": ["listChanged": false]],
        "serverInfo": ["name": "codebeige", "version": "0.1.0"],
        "instructions": MCPReference.instructions,
      ]
    case "ping":
      result = [:]
    case "tools/list":
      result = ["tools": tools.map(\.listing)]
    case "tools/call":
      result = await callTool(params).payload
    default:
      return Self.error(id: id, code: -32601, message: "Method not found: \(method)")
    }
    return ["jsonrpc": "2.0", "id": id, "result": result]
  }

  private func callTool(_ params: [String: Any]) async -> MCPToolResult {
    guard let name = params["name"] as? String,
      let tool = tools.first(where: { $0.name == name })
    else {
      return .error("Unknown tool \(params["name"] ?? "")")
    }
    do {
      return try await tool.handler(MCPArguments(params["arguments"] as? [String: Any] ?? [:]))
    } catch {
      return .error(error.localizedDescription)
    }
  }

  private static func error(id: Any, code: Int, message: String) -> [String: Any] {
    ["jsonrpc": "2.0", "id": id, "error": ["code": code, "message": message]]
  }

  private static func isLocalOrigin(_ origin: String) -> Bool {
    guard let host = URL(string: origin)?.host else { return false }
    return host == "localhost" || host == "127.0.0.1" || host == "::1"
  }
}

// MARK: - Minimal HTTP/1.1

struct HTTPRequest {
  let method: String
  let path: String
  let headers: [String: String]
  let body: Data

  /// Returns nil until the headers and the full Content-Length body arrived.
  init?(parsing data: Data) {
    guard let headerEnd = data.range(of: Data("\r\n\r\n".utf8)),
      let head = String(data: data[..<headerEnd.lowerBound], encoding: .utf8)
    else { return nil }
    var lines = head.components(separatedBy: "\r\n")
    let requestLine = lines.removeFirst().split(separator: " ")
    guard requestLine.count >= 2 else { return nil }
    var headers: [String: String] = [:]
    for line in lines {
      guard let colon = line.firstIndex(of: ":") else { continue }
      headers[line[..<colon].lowercased()] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
    }
    let length = Int(headers["content-length"] ?? "0") ?? 0
    guard length >= 0, length <= 1 << 20 else { return nil }
    let body = data[headerEnd.upperBound...]
    guard body.count >= length else { return nil }
    self.method = String(requestLine[0])
    self.path = String(requestLine[1])
    self.headers = headers
    self.body = Data(body.prefix(length))
  }
}

struct HTTPResponse {
  var status: Int
  var headers: [String: String] = [:]
  var body = Data()

  static func json(_ object: Any, status: Int = 200) -> HTTPResponse {
    let body = (try? JSONSerialization.data(withJSONObject: object)) ?? Data()
    return HTTPResponse(status: status, headers: ["Content-Type": "application/json"], body: body)
  }

  var serialized: Data {
    let reason = [200: "OK", 202: "Accepted", 400: "Bad Request", 403: "Forbidden", 404: "Not Found", 405: "Method Not Allowed"][status] ?? "Status"
    var head = "HTTP/1.1 \(status) \(reason)\r\n"
    for (name, value) in headers { head += "\(name): \(value)\r\n" }
    head += "Content-Length: \(body.count)\r\nConnection: close\r\n\r\n"
    return Data(head.utf8) + body
  }
}
