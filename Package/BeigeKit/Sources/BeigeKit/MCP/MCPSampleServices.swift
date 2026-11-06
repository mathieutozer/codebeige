import Foundation

/// HTTP for the Classic guest, HTTPS for the public service. Hosted by Code Beige,
/// on the same loopback listener as MCP; no tunnel or separate server is needed.
enum SampleServices {
  static let starWarsUpstream = URL(string: "https://swapi-graphql.netlify.app/graphql")!

  @MainActor static var endpoints: [String: Any] {
    [
      "service": "starwars",
      "editor_url": "http://127.0.0.1:\(MCPServer.port)/starwars/graphql",
      "emulator_url": "http://10.0.2.2:\(MCPServer.port)/starwars/graphql",
      "upstream_url": starWarsUpstream.absoluteString,
      "requires": "Keep \(AppBrand.name) open. BasiliskII must use ether slirp; 10.0.2.2 reaches its host.",
      "log": logURL.path,
    ]
  }

  static var logURL: URL {
    AppFolders.logs.appendingPathComponent("sample-services.log")
  }

  static func proxy(_ request: HTTPRequest) async -> HTTPResponse {
    guard request.method == "POST" else { return HTTPResponse(status: 405, headers: ["Allow": "POST"]) }
    guard let object = try? JSONSerialization.jsonObject(with: request.body) as? [String: Any],
      object["query"] is String
    else { return .json(["errors": [["message": "Expected a GraphQL query in a JSON body."]]], status: 400) }
    let started = Date()
    var upstream = URLRequest(url: starWarsUpstream, timeoutInterval: 25)
    upstream.httpMethod = "POST"
    upstream.setValue("application/json", forHTTPHeaderField: "Content-Type")
    upstream.setValue("application/json", forHTTPHeaderField: "Accept")
    upstream.httpBody = request.body
    do {
      let (data, response) = try await URLSession.shared.data(for: upstream)
      let status = (response as? HTTPURLResponse)?.statusCode ?? 502
      log(service: "starwars", status: status, bytes: data.count, started: started)
      // URLSession has decompressed/decoded the upstream response. Supply an
      // explicit length and close the connection for the Classic HTTP client.
      return HTTPResponse(status: status, headers: ["Content-Type": "application/json"], body: data)
    } catch {
      log(service: "starwars", status: 502, bytes: 0, started: started, error: error.localizedDescription)
      return .json(["errors": [["message": "\(AppBrand.name) could not reach the Star Wars API: \(error.localizedDescription)"]]], status: 502)
    }
  }

  static func log(service: String, status: Int, bytes: Int, started: Date, error: String = "") {
    let url = logURL
    let entry = "\(Date().ISO8601Format()) \(service) status=\(status) bytes=\(bytes) seconds=\(String(format: "%.2f", Date().timeIntervalSince(started))) \(error)\n"
    // Request bodies and headers are deliberately excluded from diagnostics.
    try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    if !FileManager.default.fileExists(atPath: url.path) { FileManager.default.createFile(atPath: url.path, contents: nil) }
    if let file = try? FileHandle(forWritingTo: url) {
      defer { try? file.close() }
      try? file.seekToEnd()
      try? file.write(contentsOf: Data(entry.utf8))
    }
  }
}

extension MCPServer {
  var sampleServiceTools: [MCPTool] {
    [MCPTool(
      name: "sample_services",
      description: "\(AppBrand.name)'s built-in services for Classic apps: a Star Wars HTTP-to-HTTPS GraphQL proxy, and a GraphQL chat with Claude that keeps the Anthropic API key in \(AppBrand.name). Returns editor and BasiliskII addresses plus the log path. Use editor_url with graphql_configure and emulator_url in the Classic client's source. No ngrok or separate server is needed.",
      projectScoped: false
    ) { _ in .json(["starwars": SampleServices.endpoints, "claude": ClaudeChatService.endpoints]) }]
  }
}
