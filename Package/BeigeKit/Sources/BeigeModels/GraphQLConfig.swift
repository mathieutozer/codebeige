import Foundation

/// A single named GraphQL operation (query, mutation, subscription, or fragment).
public struct GraphQLOperation: Codable, Equatable, Identifiable, Sendable {
  public var id: String
  public var name: String
  public var operationType: OperationType
  public var source: String

  public enum OperationType: String, Codable, Sendable, CaseIterable {
    case fragment
    case query
    case mutation
    case subscription
  }

  public init(
    id: String = UUID().uuidString,
    name: String = "Untitled",
    operationType: OperationType = .query,
    source: String = ""
  ) {
    self.id = id
    self.name = name
    self.operationType = operationType
    self.source = source
  }

  /// SF Symbol name for this operation type.
  public var systemImage: String {
    switch operationType {
    case .query: "magnifyingglass"
    case .mutation: "arrow.triangle.2.circlepath"
    case .subscription: "bell"
    case .fragment: "puzzlepiece"
    }
  }

  /// Convention-based filename: `<Name>.<type>.graphql`.
  public var fileBaseName: String { "\(name).\(operationType.rawValue)" }

  /// URL for this operation's source file within a graphql directory.
  public func fileURL(in directory: URL) -> URL {
    directory.appendingPathComponent("\(fileBaseName).graphql")
  }
}

/// Project-level GraphQL API configuration.
///
/// Only `serverURL` and `namespace` are serialized to the document JSON.
/// Operations are stored as individual `.graphql` source files on disk.
public struct GraphQLConfig: Equatable, Sendable {
  public var serverURL: String
  public var namespace: String

  /// Custom HTTP headers sent with every request (non-secret, persisted to the document).
  public var headers: [String: String]

  /// Operations loaded from disk (not serialized to the document).
  public var operations: [GraphQLOperation]

  public init(
    serverURL: String = "http://localhost:4000/graphql",
    namespace: String = "Generated",
    headers: [String: String] = [:],
    operations: [GraphQLOperation] = []
  ) {
    self.serverURL = serverURL
    self.namespace = namespace
    self.headers = headers
    self.operations = operations
  }
}

// MARK: - Codable

extension GraphQLConfig: Codable {
  private enum CodingKeys: String, CodingKey {
    case serverURL, namespace, headers, operations
  }

  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    serverURL = try container.decode(String.self, forKey: .serverURL)
    namespace = try container.decode(String.self, forKey: .namespace)
    headers = try container.decodeIfPresent([String: String].self, forKey: .headers) ?? [:]
    // Decode operations for migration from legacy documents.
    operations =
      try container.decodeIfPresent([GraphQLOperation].self, forKey: .operations) ?? []
  }

  /// Encodes serverURL, namespace, and headers. Operations live on disk.
  public func encode(to encoder: Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    try container.encode(serverURL, forKey: .serverURL)
    try container.encode(namespace, forKey: .namespace)
    if !headers.isEmpty {
      try container.encode(headers, forKey: .headers)
    }
  }
}
