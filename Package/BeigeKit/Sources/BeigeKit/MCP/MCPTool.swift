import BeigeModels
import ComposableArchitecture
import Foundation

/// One tool the MCP server exposes.
struct MCPTool {
  let name: String
  let description: String
  var properties: [String: Any] = [:]
  var required: [String] = []
  /// Adds the optional `project` argument that picks among open projects.
  var projectScoped = true
  let handler: @MainActor (MCPArguments) async throws -> MCPToolResult

  var listing: [String: Any] {
    var properties = properties
    if projectScoped {
      properties["project"] = Schema.string(
        "Path to the .beige file or its folder, or the app name. Defaults to the most recently used open project."
      )
    }
    return [
      "name": name,
      "description": description,
      "inputSchema": ["type": "object", "properties": properties, "required": required],
    ]
  }
}

/// JSON Schema fragments for tool inputs.
enum Schema {
  static func string(_ description: String, enum values: [String]? = nil) -> [String: Any] {
    var schema: [String: Any] = ["type": "string", "description": description]
    if let values { schema["enum"] = values }
    return schema
  }
  static func integer(_ description: String) -> [String: Any] { ["type": "integer", "description": description] }
  static func boolean(_ description: String) -> [String: Any] { ["type": "boolean", "description": description] }
  static func object(_ description: String) -> [String: Any] { ["type": "object", "description": description] }
  static func array(_ description: String, of items: [String: Any]) -> [String: Any] {
    ["type": "array", "description": description, "items": items]
  }
}

struct MCPArguments {
  let values: [String: Any]

  init(_ values: [String: Any]) { self.values = values }

  func string(_ key: String) -> String? { values[key] as? String }
  func int(_ key: String) -> Int? { (values[key] as? NSNumber)?.intValue }
  func bool(_ key: String) -> Bool? { (values[key] as? NSNumber)?.boolValue }
  func object(_ key: String) -> [String: Any]? { values[key] as? [String: Any] }

  func requireString(_ key: String) throws -> String {
    guard let value = string(key), !value.isEmpty else { throw MCPError("Missing required argument '\(key)'.") }
    return value
  }
  func requireInt(_ key: String) throws -> Int {
    guard let value = int(key) else { throw MCPError("Missing required number '\(key)'.") }
    return value
  }
  func requireObject(_ key: String) throws -> [String: Any] {
    guard let value = object(key) else { throw MCPError("Missing required object '\(key)'.") }
    return value
  }
}

struct MCPToolResult {
  var content: [[String: Any]]
  var isError = false

  static func text(_ text: String) -> MCPToolResult {
    MCPToolResult(content: [["type": "text", "text": text]])
  }

  static func error(_ text: String) -> MCPToolResult {
    MCPToolResult(content: [["type": "text", "text": text]], isError: true)
  }

  /// Pretty-printed JSON, for structured answers.
  static func json(_ object: Any) -> MCPToolResult {
    let data = (try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys])) ?? Data()
    return .text(String(decoding: data, as: UTF8.self))
  }

  static func image(png: Data, caption: String) -> MCPToolResult {
    MCPToolResult(content: [
      ["type": "image", "data": png.base64EncodedString(), "mimeType": "image/png"],
      ["type": "text", "text": caption],
    ])
  }

  var payload: [String: Any] { ["content": content, "isError": isError] }
}

struct MCPError: LocalizedError {
  let message: String
  init(_ message: String) { self.message = message }
  var errorDescription: String? { message }
}

// MARK: - Project helpers

extension MCPServer {
  /// The project a tool call targets: the `project` argument, else the most
  /// recently used open project.
  func store(for arguments: MCPArguments) throws -> StoreOf<BeigeFeature> {
    let open = openStores
    guard let query = arguments.string("project"), !query.isEmpty else {
      guard let store = open.first else {
        throw MCPError("No project is open in \(AppBrand.name). Use create_project or open_project first.")
      }
      return store
    }
    let path = URL(fileURLWithPath: (query as NSString).expandingTildeInPath).standardizedFileURL.path
    let match = open.first { store in
      guard let url = store.documentURL?.standardizedFileURL else { return false }
      return url.path == path || url.deletingLastPathComponent().path == path
        || url.deletingPathExtension().lastPathComponent == query || store.appInfo.name == query
    }
    guard let match else {
      let names = open.compactMap { $0.documentURL?.path }.joined(separator: "\n  ")
      throw MCPError("No open project matches '\(query)'. Open projects:\n  \(names.isEmpty ? "(none)" : names)")
    }
    markActive(match)
    return match
  }

  /// Applies a new project to the editor and writes it to disk, so the file
  /// (and git) always match what the agent changed.
  func apply(_ project: BeigeProject, to store: StoreOf<BeigeFeature>) throws {
    var project = project
    project.repairDuplicateIDs()
    store.send(.projectFileReloaded(project))
    try save(store)
  }

  func save(_ store: StoreOf<BeigeFeature>) throws {
    guard let url = store.documentURL else { return }
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    try encoder.encode(store.withState(\.project)).write(to: url, options: .atomic)
    acknowledgeExternalChange(to: url)
  }

  /// Polls `condition` until it holds or `timeout` passes. Returns whether it held.
  func waitUntil(timeout: Duration, _ condition: () -> Bool) async -> Bool {
    let deadline = ContinuousClock.now + timeout
    while !condition() {
      if ContinuousClock.now > deadline { return false }
      try? await Task.sleep(for: .milliseconds(150))
    }
    return true
  }
}

// MARK: - JSON patching

/// Decodes `T` from `base` with `patch` merged over it, so callers can supply
/// just the fields they care about. Errors name the JSON path at fault.
func decode<T: Codable>(_ type: T.Type, base: T, patch: [String: Any]) throws -> T {
  let baseObject = try JSONSerialization.jsonObject(with: JSONEncoder().encode(base)) as? [String: Any] ?? [:]
  let merged = deepMerge(baseObject, patch)
  let data = try JSONSerialization.data(withJSONObject: merged)
  do {
    return try JSONDecoder().decode(T.self, from: data)
  } catch let error as DecodingError {
    throw ProjectLoadError(error)
  }
}

private func deepMerge(_ base: [String: Any], _ patch: [String: Any]) -> [String: Any] {
  var result = base
  for (key, value) in patch {
    if value is NSNull {
      result[key] = nil
    } else if let patchObject = value as? [String: Any],
      let baseObject = result[key] as? [String: Any],
      !isLayoutValue(patchObject)
    {
      result[key] = deepMerge(baseObject, patchObject)
    } else {
      result[key] = value
    }
  }
  return result
}

/// `{"points": 8}` replaces `{"percent": 50}` rather than merging into it.
private func isLayoutValue(_ object: [String: Any]) -> Bool {
  !Set(object.keys).isDisjoint(with: ["points", "percent", "auto"])
}
