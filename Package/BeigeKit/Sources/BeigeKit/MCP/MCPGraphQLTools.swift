import BeigeModels
import ComposableArchitecture
import Foundation
import GraphQLEditor

extension MCPServer {
  var graphQLTools: [MCPTool] {
    [
      MCPTool(
        name: "graphql_configure",
        description: "Points the app at a GraphQL server. Saved in the project; headers are sent with every request, including from the built app.",
        properties: [
          "server_url": Schema.string("GraphQL endpoint, e.g. https://api.example.com/graphql."),
          "namespace": Schema.string("C++ namespace for generated types (default \"Generated\")."),
          "headers": Schema.object("Extra HTTP headers as {name: value}."),
          "authorization_token": Schema.string("Bearer token, sent as the Authorization header."),
        ]
      ) { arguments in
        let store = try self.store(for: arguments)
        if let url = arguments.string("server_url") { store.send(.graphqlEditor(.serverURLChanged(url))) }
        if let namespace = arguments.string("namespace") { store.send(.graphqlEditor(.namespaceChanged(namespace))) }
        if let token = arguments.string("authorization_token") { store.send(.graphqlEditor(.authorizationTokenChanged(token))) }
        for (key, value) in arguments.object("headers") ?? [:] {
          store.send(.graphqlEditor(.addCustomHeader(key: key, value: "\(value)")))
        }
        try self.save(store)
        let config = store.graphqlEditor.config
        return .json(["serverURL": config.serverURL, "namespace": config.namespace, "headers": Array(store.graphqlEditor.allHeaders.keys)])
      },

      MCPTool(
        name: "graphql_fetch_schema",
        description: "Introspects the configured GraphQL server, saves the schema to graphql/schema.json for codegen, and summarizes its queries, mutations and types."
      ) { arguments in
        let store = try self.store(for: arguments)
        let (url, headers) = (store.graphqlEditor.config.serverURL, store.graphqlEditor.allHeaders)
        let data = try await postGraphQL(
          to: url, headers: headers, body: try JSONSerialization.data(withJSONObject: ["query": GraphQLIntrospection.query])
        )
        guard let response = try JSONSerialization.jsonObject(with: data) as? [String: Any],
          let schema = (response["data"] as? [String: Any])?["__schema"] as? [String: Any]
        else {
          throw MCPError("\(url) didn't return an introspection result:\n\(String(decoding: data.prefix(2000), as: UTF8.self))")
        }
        store.send(.graphqlEditor(.schemaFetched(String(decoding: data, as: UTF8.self))))
        return .json(schemaSummary(schema))
      },

      MCPTool(
        name: "graphql_execute",
        description: "Runs a query or mutation against the configured server and returns the JSON response. Use it to check what data comes back before writing operations.",
        properties: [
          "query": Schema.string("GraphQL document."),
          "variables": Schema.object("Variables, if the document declares any."),
        ],
        required: ["query"]
      ) { arguments in
        let store = try self.store(for: arguments)
        var body: [String: Any] = ["query": try arguments.requireString("query")]
        if let variables = arguments.object("variables") { body["variables"] = variables }
        let data = try await postGraphQL(
          to: store.graphqlEditor.config.serverURL,
          headers: store.graphqlEditor.allHeaders,
          body: try JSONSerialization.data(withJSONObject: body)
        )
        let object = try? JSONSerialization.jsonObject(with: data)
        let text = object.flatMap { try? JSONSerialization.data(withJSONObject: $0, options: [.prettyPrinted, .sortedKeys]) }
          .map { String(decoding: $0, as: UTF8.self) } ?? String(decoding: data, as: UTF8.self)
        return .text(text.count > 30_000 ? String(text.prefix(30_000)) + "\n… (truncated)" : text)
      },

      MCPTool(
        name: "graphql_save_operation",
        description: "Creates or replaces a named GraphQL operation (query, mutation, subscription or fragment) as graphql/<Name>.<type>.graphql. Codegen turns each one into C++ fragment types and query strings.",
        properties: [
          "name": Schema.string("Operation name in PascalCase, e.g. \"CurrentWeather\". Must match the name inside the document."),
          "source": Schema.string("The GraphQL document, e.g. \"query CurrentWeather($city: String!) { weather(city: $city) { temperature } }\"."),
        ],
        required: ["name", "source"]
      ) { arguments in
        let store = try self.store(for: arguments)
        let name = try arguments.requireString("name")
        let source = try arguments.requireString("source")
        guard name.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" }) else {
          throw MCPError("Operation names may only contain letters, digits and underscores.")
        }
        guard let directory = store.graphqlEditor.graphqlDirURL else { throw MCPError("Save the project first.") }
        let operation = GraphQLOperation(id: "", name: name, operationType: operationType(of: source), source: source)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = operation.fileURL(in: directory)
        try source.write(to: file, atomically: true, encoding: .utf8)
        // The editor's directory watcher picks the file up; nudge it in case.
        if !(await self.waitUntil(timeout: .seconds(2)) { store.graphqlEditor.config.operations.contains { $0.source == source } }) {
          store.send(.graphqlEditor(.loadOperationsFromDirectory))
        }
        return .json(["file": file.path, "type": operation.operationType.rawValue, "next": "Run graphql_codegen to regenerate the C++ client."])
      },

      MCPTool(
        name: "graphql_delete_operation",
        description: "Deletes a GraphQL operation and its file.",
        properties: ["name": Schema.string("Operation name.")],
        required: ["name"]
      ) { arguments in
        let store = try self.store(for: arguments)
        let name = try arguments.requireString("name")
        guard let operation = store.graphqlEditor.config.operations.first(where: { $0.name == name }) else {
          throw MCPError("No operation named \(name).")
        }
        store.send(.graphqlEditor(.deleteOperation(id: operation.id)))
        return .text("Deleted \(name).")
      },

      MCPTool(
        name: "graphql_codegen",
        description: "Generates the C++ GraphQL client (fragment types and query strings) from graphql/schema.json and the saved operations into Generated/. Run after fetching the schema or changing operations."
      ) { arguments in
        let store = try self.store(for: arguments)
        let runs = store.graphqlEditor.codegenRuns
        store.send(.graphqlEditor(.runCodegen))
        guard await self.waitUntil(timeout: .seconds(120), { store.graphqlEditor.codegenRuns > runs }) else {
          throw MCPError("Codegen is still running after 2 minutes.")
        }
        let output = store.graphqlEditor.lastCodegenOutput ?? ""
        let failed = output.hasPrefix("Error") || output.hasPrefix("Codegen failed")
        let files = store.generatedDirURL.flatMap { try? FileManager.default.contentsOfDirectory(atPath: $0.path) }?.sorted() ?? []
        let report = "\(output)\n\nGenerated/ now contains: \(files.joined(separator: ", "))"
        return failed ? .error(report) : .text(report)
      },
    ]
  }
}

private func operationType(of source: String) -> GraphQLOperation.OperationType {
  let firstWord = source
    .split(separator: "\n")
    .map { $0.trimmingCharacters(in: .whitespaces) }
    .first { !$0.isEmpty && !$0.hasPrefix("#") }?
    .split(whereSeparator: { !$0.isLetter })
    .first
    .map(String.init) ?? ""
  return GraphQLOperation.OperationType(rawValue: firstWord) ?? .query
}

private func postGraphQL(to endpoint: String, headers: [String: String], body: Data) async throws -> Data {
  guard let url = URL(string: endpoint), url.scheme?.hasPrefix("http") == true else {
    throw MCPError("No GraphQL server is configured (got '\(endpoint)'). Use graphql_configure.")
  }
  var request = URLRequest(url: url, timeoutInterval: 30)
  request.httpMethod = "POST"
  request.setValue("application/json", forHTTPHeaderField: "Content-Type")
  request.setValue("application/json", forHTTPHeaderField: "Accept")
  for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
  request.httpBody = body
  let (data, response) = try await URLSession.shared.data(for: request)
  if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode), data.isEmpty {
    throw MCPError("\(endpoint) answered HTTP \(http.statusCode).")
  }
  return data
}

private func schemaSummary(_ schema: [String: Any]) -> [String: Any] {
  let types = schema["types"] as? [[String: Any]] ?? []
  func fields(ofType name: String?) -> [String] {
    guard let name, let type = types.first(where: { $0["name"] as? String == name }) else { return [] }
    return (type["fields"] as? [[String: Any]] ?? []).map { field in
      let arguments = (field["args"] as? [[String: Any]] ?? []).compactMap { $0["name"] as? String }
      let name = field["name"] as? String ?? "?"
      return arguments.isEmpty ? name : "\(name)(\(arguments.joined(separator: ", ")))"
    }
  }
  let rootName = { (key: String) in (schema[key] as? [String: Any])?["name"] as? String }
  let userTypes = types.compactMap { type -> String? in
    guard let name = type["name"] as? String, !name.hasPrefix("__") else { return nil }
    return "\(name) (\((type["kind"] as? String ?? "").lowercased()))"
  }
  return [
    "queries": fields(ofType: rootName("queryType")),
    "mutations": fields(ofType: rootName("mutationType")),
    "subscriptions": fields(ofType: rootName("subscriptionType")),
    "types": userTypes,
    "saved": "graphql/schema.json. Use graphql_execute to try queries, then graphql_save_operation and graphql_codegen.",
  ]
}
