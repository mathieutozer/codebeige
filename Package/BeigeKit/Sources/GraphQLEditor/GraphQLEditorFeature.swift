import ComposableArchitecture
import BeigeModels
import Foundation

@Reducer
public struct GraphQLEditorFeature {

  @ObservableState
  public struct State: Equatable {
    public var config: GraphQLConfig
    public var isSchemaLoaded: Bool
    public var lastCodegenOutput: String?
    /// Counts finished codegen runs, so callers can wait for the next one.
    public var codegenRuns = 0
    public var selectedOperationId: String?

    /// Bearer token stored in UserDefaults (not in the document) to avoid committing secrets.
    @Shared(.appStorage("CodeBeigeGraphQLAuthToken"))
    public var authorizationToken: String = ""

    /// Document directory URL, set by parent.
    public var documentDirURL: URL?

    /// Path to the codegen tool binary.
    public var codegenToolPath: String?

    /// Operations being written; preserved during watcher reloads.
    public var dirtyOperationIds: Set<String>

    /// Operations pending deletion; skipped during watcher reloads until the
    /// file is confirmed gone from disk.
    public var pendingDeleteIds: Set<String>

    /// Unsaved editor text, by operation id. Nothing reaches disk until the
    /// operation is saved.
    public var drafts: [String: String] = [:]
    /// Variables JSON, by operation id. Kept for the session only.
    public var variables: [String: String] = [:]
    /// The last response, by operation id.
    public var responses: [String: QueryResponse] = [:]
    public var runningOperationId: String?

    /// The schema behind the documentation and completions.
    var schema: GraphQLSchema?
    public var schemaStatus: SchemaStatus = .none
    public var inspectorMode: InspectorMode = .documentation
    /// The documentation's breadcrumb; empty shows the root types.
    public var docsPath: [DocsLocation] = []
    public var docsSearch = ""

    /// Combined headers: custom headers from config + authorization token.
    /// The auth token takes precedence over a custom "Authorization" header.
    public var allHeaders: [String: String] {
      var result = config.headers
      if !authorizationToken.isEmpty {
        result["Authorization"] = authorizationToken
      }
      return result
    }

    public init(
      config: GraphQLConfig = GraphQLConfig(),
      isSchemaLoaded: Bool = false,
      lastCodegenOutput: String? = nil,
      selectedOperationId: String? = nil,
      documentDirURL: URL? = nil,
      codegenToolPath: String? = nil,
      dirtyOperationIds: Set<String> = [],
      pendingDeleteIds: Set<String> = []
    ) {
      self.config = config
      self.isSchemaLoaded = isSchemaLoaded
      self.lastCodegenOutput = lastCodegenOutput
      self.selectedOperationId = selectedOperationId
      self.documentDirURL = documentDirURL
      self.codegenToolPath = codegenToolPath
      self.dirtyOperationIds = dirtyOperationIds
      self.pendingDeleteIds = pendingDeleteIds
    }

    // MARK: - Convention Paths

    public var graphqlDirURL: URL? {
      documentDirURL?.appendingPathComponent("graphql")
    }

    public var schemaFileURL: URL? {
      graphqlDirURL?.appendingPathComponent("schema.json")
    }

    public var generatedDirURL: URL? {
      documentDirURL?.appendingPathComponent("Generated")
    }

    public var selectedOperation: GraphQLOperation? {
      guard let id = selectedOperationId else { return nil }
      return config.operations.first { $0.id == id }
    }

    /// URL for a specific operation's source file.
    public func operationFileURL(for operation: GraphQLOperation) -> URL? {
      graphqlDirURL.map { operation.fileURL(in: $0) }
    }

    /// The saved document for the selected operation: its source followed by
    /// the fragments it uses, transitively.
    public var editorQuery: String {
      guard let selected = selectedOperation else { return "" }
      let fragments = GraphQLOperationParser.resolveReferencedFragments(
        for: selected, allOperations: config.operations
      )
      if fragments.isEmpty { return selected.source }
      return selected.source + "\n\n"
        + fragments.map(\.source).joined(separator: "\n\n")
    }

    /// What the editor shows: the unsaved draft, or the saved document.
    public var editorText: String {
      selectedOperationId.flatMap { drafts[$0] } ?? editorQuery
    }

    public var isEdited: Bool {
      guard let id = selectedOperationId, let draft = drafts[id] else { return false }
      return draft != editorQuery
    }

    public var editorVariables: String {
      selectedOperationId.flatMap { variables[$0] } ?? "{}"
    }

    public var response: QueryResponse? {
      selectedOperationId.flatMap { responses[$0] }
    }

    /// The variables the editor's operation declares, as `$name: Type`.
    public var declaredVariables: [String] {
      guard let operation = GraphQLDefinitions.split(editorText).first(where: { $0.operationType != .fragment }) else { return [] }
      let tokens = GraphQLLexer.tokenize(operation.source)
      var result: [String] = []
      var depth = 0
      for (index, token) in tokens.enumerated() {
        if token.text == "{" { break }
        if token.text == "(" { depth += 1 }
        if token.text == ")" { depth -= 1 }
        if depth == 1, token.text == "$", index + 1 < tokens.count { result.append(tokens[index + 1].text) }
      }
      return result
    }

    var completion: GraphQLCompletion? {
      guard let schema else { return nil }
      var completion = GraphQLCompletion(schema: schema)
      var fragments = config.operations.filter { $0.operationType == .fragment }.compactMap { operation in
        GraphQLDefinitions.split(operation.source).first.flatMap { definition in
          definition.typeCondition.map { (name: definition.name, typeCondition: $0) }
        }
      }
      // Fragments defined in the editor but not saved yet.
      for definition in GraphQLDefinitions.split(editorText)
      where definition.operationType == .fragment && !fragments.contains(where: { $0.name == definition.name }) {
        if let condition = definition.typeCondition { fragments.append((definition.name, condition)) }
      }
      completion.fragments = fragments
      return completion
    }
  }

  public struct QueryResponse: Equatable, Sendable {
    public var text: String
    public var statusCode: Int?
    public var duration: TimeInterval
    public var byteCount: Int
    public var isError: Bool
    /// Describes the result, e.g. `6 films`.
    public var summary: String?
  }

  public enum SchemaStatus: Equatable, Sendable {
    case none
    case loading
    case loaded(Date?)
    case failed(String)
  }

  public enum InspectorMode: Equatable, Sendable {
    case documentation, connection
  }

  /// A step in the documentation's breadcrumb: a type, or a field leading
  /// to its type.
  public struct DocsLocation: Equatable, Hashable, Sendable {
    public var label: String
    public var typeName: String
  }

  public enum Action {
    // Operation CRUD
    case addOperation(GraphQLOperation.OperationType)
    case deleteOperation(id: String)
    case renameOperation(id: String, name: String)
    case selectOperation(id: String?)

    // Configuration
    case namespaceChanged(String)
    case serverURLChanged(String)

    // Headers
    case authorizationTokenChanged(String)
    case addCustomHeader(key: String, value: String)
    case removeCustomHeader(key: String)

    // Editor
    case editorTextChanged(String)
    case variablesChanged(String)
    case prettifyTapped
    case saveOperationTapped
    case revertOperationTapped
    case runQueryTapped
    case queryResponded(id: String, QueryResponse)

    // Schema and documentation
    case editorAppeared
    case refreshSchemaTapped
    case schemaFetched(String)
    case schemaFetchFailed(String)
    case schemaLoadedFromDisk(Data)
    case inspectorModeChanged(InspectorMode)
    case docsPathChanged([DocsLocation])
    case docsSearchChanged(String)

    // Codegen
    case codegenCompleted(output: String)
    case runCodegen

    // File I/O — per-operation files
    case loadOperationsFromDirectory
    case operationsLoadedFromDirectory([GraphQLOperation])
    case writeOperationFile(id: String)
    case writeOperationFileCompleted(id: String)
    case deleteOperationFile(name: String, type: GraphQLOperation.OperationType)
    case migrateOperationsToFiles
    case operationsSaved(ids: [String])

    // Schema file I/O
    case schemaFileWritten
    case writeSchemaFile(String)

    // Directory watcher
    case startDirectoryWatcher
    case stopDirectoryWatcher
    case directoryWatcherDetectedChange

    // Delegate actions sent to parent
    case delegate(Delegate)

    public enum Delegate: Equatable {
      /// Fired when serverURL or namespace changes (triggers document save).
      case configChanged(GraphQLConfig)
    }
  }

  public init() {}

  public var body: some ReducerOf<Self> {
    Reduce { state, action in
      switch action {
      // MARK: - Configuration

      case let .serverURLChanged(url):
        state.config.serverURL = url
        return .send(.delegate(.configChanged(state.config)))

      case let .namespaceChanged(namespace):
        state.config.namespace = namespace
        return .send(.delegate(.configChanged(state.config)))

      // MARK: - Headers

      case let .authorizationTokenChanged(token):
        state.$authorizationToken.withLock { $0 = token }
        return .none

      case let .addCustomHeader(key, value):
        state.config.headers[key] = value
        return .send(.delegate(.configChanged(state.config)))

      case let .removeCustomHeader(key):
        state.config.headers.removeValue(forKey: key)
        return .send(.delegate(.configChanged(state.config)))

      // MARK: - Operation CRUD

      case let .addOperation(type):
        let baseName = "New\(type.rawValue.capitalized)"
        let existingNames = Set(state.config.operations.map(\.name))
        var name = baseName
        var counter = 2
        while existingNames.contains(name) {
          name = "\(baseName)\(counter)"
          counter += 1
        }
        let op = GraphQLOperation(
          id: "\(name).\(type.rawValue)",
          name: name,
          operationType: type,
          source: type == .fragment
            ? "fragment \(name) on \(state.schema?.queryType ?? "Query") {\n  \n}"
            : "\(type.rawValue) \(name) {\n  \n}"
        )
        state.config.operations.append(op)
        state.selectedOperationId = op.id
        state.dirtyOperationIds.insert(op.id)
        return .send(.writeOperationFile(id: op.id))

      case let .deleteOperation(id):
        let op = state.config.operations.first { $0.id == id }
        state.config.operations.removeAll { $0.id == id }
        state.dirtyOperationIds.remove(id)
        state.pendingDeleteIds.insert(id)
        state.drafts[id] = nil
        if state.selectedOperationId == id {
          state.selectedOperationId = nil
        }
        guard let op else { return .none }
        return .send(.deleteOperationFile(name: op.name, type: op.operationType))

      case let .renameOperation(id, name):
        guard let index = state.config.operations.firstIndex(where: { $0.id == id })
        else { return .none }
        let oldOp = state.config.operations[index]
        state.config.operations[index].name = name
        let newId = state.config.operations[index].fileBaseName
        state.config.operations[index].id = newId
        state.dirtyOperationIds.remove(id)
        state.dirtyOperationIds.insert(newId)
        if state.selectedOperationId == id {
          state.selectedOperationId = newId
        }
        if let draft = state.drafts.removeValue(forKey: id) { state.drafts[newId] = draft }
        return .merge(
          .send(.deleteOperationFile(name: oldOp.name, type: oldOp.operationType)),
          .send(.writeOperationFile(id: newId))
        )

      case let .selectOperation(id):
        state.selectedOperationId = id
        return .none

      // MARK: - Editor

      case let .editorTextChanged(text):
        guard let id = state.selectedOperationId else { return .none }
        state.drafts[id] = text == state.editorQuery ? nil : text
        return .none

      case let .variablesChanged(text):
        guard let id = state.selectedOperationId else { return .none }
        state.variables[id] = text
        return .none

      case .prettifyTapped:
        guard let id = state.selectedOperationId else { return .none }
        let formatted = GraphQLFormatter.format(state.editorText)
        state.drafts[id] = formatted == state.editorQuery ? nil : formatted
        return .none

      case .revertOperationTapped:
        guard let id = state.selectedOperationId else { return .none }
        state.drafts[id] = nil
        return .none

      case .saveOperationTapped:
        return saveSelectedOperation(&state)

      case let .operationsSaved(ids):
        state.dirtyOperationIds.subtract(ids)
        let hasSchema = state.schema != nil || state.isSchemaLoaded
        return hasSchema ? .send(.runCodegen) : .none

      case .runQueryTapped:
        guard let id = state.selectedOperationId, state.runningOperationId == nil else { return .none }
        let document = state.editorText
        let operationName = GraphQLDefinitions.split(document).first { $0.operationType != .fragment }?.name
        let variablesText = state.editorVariables
        let endpoint = state.config.serverURL
        let headers = state.allHeaders
        state.runningOperationId = id
        return .run { send in
          await send(.queryResponded(id: id, await execute(
            document: document, operationName: operationName, variablesText: variablesText,
            endpoint: endpoint, headers: headers)))
        }

      case let .queryResponded(id, response):
        state.responses[id] = response
        if state.runningOperationId == id { state.runningOperationId = nil }
        return .none

      // MARK: - Schema and Documentation

      case .editorAppeared:
        guard state.schema == nil, state.schemaStatus != .loading else { return .none }
        if let url = state.schemaFileURL, let data = try? Data(contentsOf: url) {
          return .send(.schemaLoadedFromDisk(data))
        }
        return .send(.refreshSchemaTapped)

      case let .schemaLoadedFromDisk(data):
        guard let schema = try? GraphQLSchema.fromIntrospection(data) else {
          state.schemaStatus = .failed("graphql/schema.json isn't an introspection result.")
          return .none
        }
        state.schema = schema
        state.isSchemaLoaded = true
        let modified = state.schemaFileURL.flatMap {
          try? FileManager.default.attributesOfItem(atPath: $0.path)[.modificationDate] as? Date
        }
        state.schemaStatus = .loaded(modified)
        return .none

      case .refreshSchemaTapped:
        state.schemaStatus = .loading
        let endpoint = state.config.serverURL
        let headers = state.allHeaders
        return .run { send in
          do {
            let body = try JSONSerialization.data(withJSONObject: ["query": GraphQLIntrospection.query])
            let (data, _) = try await post(body, to: endpoint, headers: headers, timeout: 30)
            let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            guard (object?["data"] as? [String: Any])?["__schema"] is [String: Any] else {
              let message = ((object?["errors"] as? [[String: Any]])?.first?["message"] as? String)
                ?? "The endpoint didn't return a schema."
              await send(.schemaFetchFailed(message))
              return
            }
            await send(.schemaFetched(String(decoding: data, as: UTF8.self)))
          } catch {
            await send(.schemaFetchFailed(error.localizedDescription))
          }
        }
        .cancellable(id: CancelID.schemaFetch, cancelInFlight: true)

      case let .schemaFetchFailed(message):
        state.schemaStatus = .failed(message)
        return .none

      case let .schemaFetched(schemaJSON):
        state.isSchemaLoaded = true
        if let schema = try? GraphQLSchema.fromIntrospection(Data(schemaJSON.utf8)) {
          state.schema = schema
        }
        state.schemaStatus = .loaded(Date())
        return .send(.writeSchemaFile(schemaJSON))

      case let .inspectorModeChanged(mode):
        state.inspectorMode = mode
        return .none

      case let .docsPathChanged(path):
        state.docsPath = path
        state.docsSearch = ""
        state.inspectorMode = .documentation
        return .none

      case let .docsSearchChanged(search):
        state.docsSearch = search
        return .none

      // MARK: - File I/O — Per-Operation Files

      case let .writeOperationFile(id):
        guard let op = state.config.operations.first(where: { $0.id == id }),
          let graphqlDir = state.graphqlDirURL
        else { return .none }
        let dir = graphqlDir
        let url = op.fileURL(in: dir)
        let content = op.source
        return .run { send in
          let fm = FileManager.default
          try fm.createDirectory(at: dir, withIntermediateDirectories: true)
          try content.write(to: url, atomically: true, encoding: .utf8)
          await send(.writeOperationFileCompleted(id: id))
        } catch: { _, _ in
        }

      case let .writeOperationFileCompleted(id):
        state.dirtyOperationIds.remove(id)
        return .none

      case let .deleteOperationFile(name, type):
        guard let graphqlDir = state.graphqlDirURL else { return .none }
        let tempOp = GraphQLOperation(name: name, operationType: type)
        let url = tempOp.fileURL(in: graphqlDir)
        return .run { _ in
          try? FileManager.default.removeItem(at: url)
        }

      case .migrateOperationsToFiles:
        guard let graphqlDir = state.graphqlDirURL,
          !state.config.operations.isEmpty
        else { return .none }
        let dir = graphqlDir
        let operations = state.config.operations
        return .run { _ in
          let fm = FileManager.default
          try fm.createDirectory(at: dir, withIntermediateDirectories: true)
          for op in operations {
            let url = op.fileURL(in: dir)
            // Only files that don't exist yet: never overwrite what's on disk.
            if !fm.fileExists(atPath: url.path) {
              try op.source.write(to: url, atomically: true, encoding: .utf8)
            }
          }
        } catch: { _, _ in
        }

      case .loadOperationsFromDirectory:
        guard let graphqlDir = state.graphqlDirURL else { return .none }
        let dir = graphqlDir
        return .run { send in
          let fm = FileManager.default
          guard fm.fileExists(atPath: dir.path) else {
            await send(.operationsLoadedFromDirectory([]))
            return
          }
          let contents = try fm.contentsOfDirectory(
            at: dir, includingPropertiesForKeys: nil
          )
          let graphqlFiles =
            contents
            .filter { $0.pathExtension == "graphql" }
            .filter { $0.lastPathComponent != "operations.graphql" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }

          var operations: [GraphQLOperation] = []
          for fileURL in graphqlFiles {
            guard let source = try? String(contentsOf: fileURL, encoding: .utf8)
            else { continue }
            if let first = GraphQLDefinitions.split(source).first {
              let baseName = fileURL.deletingPathExtension().lastPathComponent
              operations.append(
                GraphQLOperation(
                  id: baseName,
                  name: first.name,
                  operationType: first.operationType,
                  source: source.trimmingCharacters(in: .whitespacesAndNewlines)
                )
              )
            }
          }
          await send(.operationsLoadedFromDirectory(operations))
        }

      case let .operationsLoadedFromDirectory(diskOperations):
        // Merge disk state with in-memory state:
        // - Pending-delete operations are skipped (file may not be gone yet).
        // - Operations being written are preserved from memory.
        // - Clean operations accept the disk version (handles external edits).
        // - Operations only on disk are added (new external files).
        // - Operations only in memory and not dirty are removed (external delete).
        // Unsaved drafts live separately and survive every reload.
        let diskById = Dictionary(
          diskOperations.map { ($0.id, $0) },
          uniquingKeysWith: { first, _ in first }
        )
        let memoryById = Dictionary(
          state.config.operations.map { ($0.id, $0) },
          uniquingKeysWith: { first, _ in first }
        )

        var merged: [GraphQLOperation] = []
        for diskOp in diskOperations {
          if state.pendingDeleteIds.contains(diskOp.id) { continue }
          if let memOp = memoryById[diskOp.id], state.dirtyOperationIds.contains(diskOp.id) {
            merged.append(memOp)
          } else {
            merged.append(diskOp)
          }
        }
        for memOp in state.config.operations {
          if diskById[memOp.id] == nil, state.dirtyOperationIds.contains(memOp.id) {
            merged.append(memOp)
          }
        }

        state.config.operations = merged

        let diskIds = Set(diskOperations.map(\.id))
        state.pendingDeleteIds = state.pendingDeleteIds.intersection(diskIds)

        if let selectedId = state.selectedOperationId,
          !merged.contains(where: { $0.id == selectedId })
        {
          state.selectedOperationId = nil
        }
        // A draft that now matches the file has nothing left to save.
        for (id, draft) in state.drafts where merged.contains(where: { $0.id == id }) {
          var copy = state
          copy.selectedOperationId = id
          if draft == copy.editorQuery { state.drafts[id] = nil }
        }
        if let schemaURL = state.schemaFileURL,
          FileManager.default.fileExists(atPath: schemaURL.path)
        {
          state.isSchemaLoaded = true
        }
        return .none

      // MARK: - Schema File I/O

      case let .writeSchemaFile(content):
        guard let graphqlDir = state.graphqlDirURL,
          let schemaURL = state.schemaFileURL
        else { return .none }
        let dir = graphqlDir
        let url = schemaURL
        return .run { send in
          // Servers may order keys differently each time; only write a
          // schema that actually changed.
          if let existing = try? Data(contentsOf: url), sameJSON(existing, Data(content.utf8)) { return }
          let fm = FileManager.default
          try fm.createDirectory(at: dir, withIntermediateDirectories: true)
          try content.write(to: url, atomically: true, encoding: .utf8)
          await send(.schemaFileWritten)
        } catch: { _, _ in
        }

      case .schemaFileWritten:
        return .none

      // MARK: - Directory Watcher

      case .startDirectoryWatcher:
        guard let graphqlDir = state.graphqlDirURL else { return .none }
        let dirPath = graphqlDir.path
        return .run { send in
          let fm = FileManager.default
          try fm.createDirectory(
            atPath: dirPath, withIntermediateDirectories: true, attributes: nil)
          let fd = open(dirPath, O_EVTONLY)
          guard fd >= 0 else { return }
          let stream = AsyncStream<Void> { continuation in
            let source = DispatchSource.makeFileSystemObjectSource(
              fileDescriptor: fd,
              eventMask: [.write, .rename, .delete],
              queue: DispatchQueue.global()
            )
            source.setEventHandler { continuation.yield() }
            source.setCancelHandler {
              close(fd)
              continuation.finish()
            }
            continuation.onTermination = { @Sendable _ in source.cancel() }
            source.resume()
          }
          for await _ in stream {
            try await Task.sleep(for: .milliseconds(300))
            await send(.directoryWatcherDetectedChange)
          }
        }
        .cancellable(id: CancelID.directoryWatcher, cancelInFlight: true)

      case .stopDirectoryWatcher:
        return .cancel(id: CancelID.directoryWatcher)

      case .directoryWatcherDetectedChange:
        return .send(.loadOperationsFromDirectory)

      // MARK: - Codegen

      case .runCodegen:
        guard let schemaURL = state.schemaFileURL,
          let inputDir = state.graphqlDirURL,
          let outputDir = state.generatedDirURL
        else {
          state.lastCodegenOutput = "Error: document must be saved first"
          state.codegenRuns += 1
          return .none
        }
        let toolPath = state.codegenToolPath
        let namespace = state.config.namespace
        let schema = schemaURL
        let input = inputDir
        let output = outputDir

        return .run { send in
          let result = try await runCodegenProcess(
            toolPath: toolPath,
            schema: schema,
            input: input,
            output: output,
            namespace: namespace
          )
          await send(.codegenCompleted(output: result))
        } catch: { error, send in
          await send(.codegenCompleted(output: "Error: \(error.localizedDescription)"))
        }

      case let .codegenCompleted(output):
        state.lastCodegenOutput = output
        state.codegenRuns += 1
        return .none

      // MARK: - Delegate

      case .delegate:
        return .none
      }
    }
  }

  /// Writes each definition in the editor to its own file: the selected
  /// operation (renamed if its name changed), the fragments it shows, and
  /// any new definitions typed into it. Unchanged files aren't touched.
  private func saveSelectedOperation(_ state: inout State) -> Effect<Action> {
    guard let selected = state.selectedOperation, let directory = state.graphqlDirURL else { return .none }
    let definitions = GraphQLDefinitions.split(state.editorText)
    var writes: [(url: URL, source: String)] = []
    var deletions: [URL] = []
    var savedIds: [String] = []
    var newSelectedId = selected.id
    var claimedSelected = false

    for definition in definitions {
      let source = definition.source.trimmingCharacters(in: .whitespacesAndNewlines)
      if let index = state.config.operations.firstIndex(where: {
        $0.name == definition.name && $0.operationType == definition.operationType
      }) {
        if state.config.operations[index].id == selected.id { claimedSelected = true }
        guard state.config.operations[index].source != source else { continue }
        state.config.operations[index].source = source
        writes.append((state.config.operations[index].fileURL(in: directory), source))
        savedIds.append(state.config.operations[index].id)
      } else if !claimedSelected, definition.operationType == selected.operationType, !definition.name.isEmpty,
        let index = state.config.operations.firstIndex(where: { $0.id == selected.id })
      {
        // The selected operation, renamed.
        claimedSelected = true
        deletions.append(selected.fileURL(in: directory))
        state.config.operations[index].name = definition.name
        state.config.operations[index].source = source
        state.config.operations[index].id = state.config.operations[index].fileBaseName
        newSelectedId = state.config.operations[index].id
        writes.append((state.config.operations[index].fileURL(in: directory), source))
        savedIds.append(newSelectedId)
      } else if !definition.name.isEmpty {
        let operation = GraphQLOperation(
          id: "\(definition.name).\(definition.operationType.rawValue)", name: definition.name,
          operationType: definition.operationType, source: source)
        state.config.operations.append(operation)
        writes.append((operation.fileURL(in: directory), source))
        savedIds.append(operation.id)
      }
    }

    state.drafts[selected.id] = nil
    state.selectedOperationId = newSelectedId
    if let variables = state.variables.removeValue(forKey: selected.id) { state.variables[newSelectedId] = variables }
    if let response = state.responses.removeValue(forKey: selected.id) { state.responses[newSelectedId] = response }
    guard !writes.isEmpty else { return .none }
    state.dirtyOperationIds.formUnion(savedIds)
    return .run { [writes, deletions, savedIds] send in
      let fm = FileManager.default
      try fm.createDirectory(at: directory, withIntermediateDirectories: true)
      for url in deletions { try? fm.removeItem(at: url) }
      for (url, source) in writes { try source.write(to: url, atomically: true, encoding: .utf8) }
      await send(.operationsSaved(ids: savedIds))
    } catch: { _, _ in
    }
  }
}

// MARK: - Cancel IDs

private enum CancelID {
  case directoryWatcher, schemaFetch
}

// MARK: - Networking

private func post(_ body: Data, to endpoint: String, headers: [String: String], timeout: TimeInterval) async throws
  -> (Data, HTTPURLResponse?)
{
  guard let url = URL(string: endpoint), ["http", "https"].contains(url.scheme) else {
    throw NSError(domain: "GraphQL", code: 0, userInfo: [NSLocalizedDescriptionKey: "Set the API's endpoint URL in Connection."])
  }
  var request = URLRequest(url: url, timeoutInterval: timeout)
  request.httpMethod = "POST"
  request.httpBody = body
  request.setValue("application/json", forHTTPHeaderField: "Content-Type")
  request.setValue("application/json", forHTTPHeaderField: "Accept")
  for (key, value) in headers { request.setValue(value, forHTTPHeaderField: key) }
  let (data, response) = try await URLSession.shared.data(for: request)
  return (data, response as? HTTPURLResponse)
}

private func execute(
  document: String, operationName: String?, variablesText: String, endpoint: String, headers: [String: String]
) async -> GraphQLEditorFeature.QueryResponse {
  let started = Date()
  func failure(_ message: String) -> GraphQLEditorFeature.QueryResponse {
    .init(text: message, statusCode: nil, duration: Date().timeIntervalSince(started), byteCount: 0, isError: true)
  }
  var body: [String: Any] = ["query": document]
  if let operationName, !operationName.isEmpty { body["operationName"] = operationName }
  let trimmed = variablesText.trimmingCharacters(in: .whitespacesAndNewlines)
  if !trimmed.isEmpty {
    guard let variables = try? JSONSerialization.jsonObject(with: Data(trimmed.utf8)) as? [String: Any] else {
      return failure("Variables must be a JSON object, like {\"id\": \"1\"}.")
    }
    if !variables.isEmpty { body["variables"] = variables }
  }
  do {
    let (data, response) = try await post(
      try JSONSerialization.data(withJSONObject: body), to: endpoint, headers: headers, timeout: 60)
    let object = try? JSONSerialization.jsonObject(with: data)
    let errors = (object as? [String: Any])?["errors"] as? [Any]
    let status = response?.statusCode
    return .init(
      text: object == nil ? String(decoding: data, as: UTF8.self) : JSONText.prettyPrinted(data),
      statusCode: status,
      duration: Date().timeIntervalSince(started),
      byteCount: data.count,
      isError: (status.map { !(200..<300).contains($0) } ?? true) || errors?.isEmpty == false,
      summary: ((object as? [String: Any])?["data"]).flatMap(summarize)
    )
  } catch {
    return failure(error.localizedDescription)
  }
}

/// Names the first list in a result, e.g. `6 films`.
private func summarize(_ value: Any) -> String? {
  var queue: [(String, Any)] = [("", value)]
  while !queue.isEmpty {
    let (key, value) = queue.removeFirst()
    if let array = value as? [Any], !key.isEmpty {
      return "\(array.count) \(key)"
    }
    if let object = value as? [String: Any] {
      queue += object.sorted { $0.key < $1.key }.map { ($0.key, $0.value) }
    }
  }
  return nil
}

/// Whether two JSON documents hold the same values, whatever their key order.
private func sameJSON(_ a: Data, _ b: Data) -> Bool {
  guard let left = try? JSONSerialization.jsonObject(with: a) as? NSObject,
    let right = try? JSONSerialization.jsonObject(with: b) as? NSObject
  else { return false }
  return left.isEqual(right)
}

// MARK: - Codegen Process

private func runCodegenProcess(
  toolPath: String?,
  schema: URL,
  input: URL,
  output: URL,
  namespace: String
) async throws -> String {
  // The generator ships in the app; no executable or developer checkout is needed.
  let data = try Data(contentsOf: schema)
  let parsedSchema = try GraphQLSchema.fromIntrospection(data)
  let document = try GraphQLDocument.load(from: input)
  let files = try CppGenerator(
    schema: parsedSchema, document: document, namespace: namespace, useJSONCodable: false
  ).generate()
  try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
  var skipped: [String] = []
  for (name, content) in files.headers + files.implementations {
    // Rewriting an unchanged file would make every build recompile it.
    let url = output.appendingPathComponent(name)
    let existing = try? String(contentsOf: url, encoding: .utf8)
    if existing == content { continue }
    if let existing, !isGenerated(existing) {
      skipped.append(name)
      continue
    }
    try content.write(to: url, atomically: true, encoding: .utf8)
  }
  // Remove what deleted operations generated before; the build would keep
  // compiling it. Files written by hand keep their place.
  let written = Set((files.headers + files.implementations).map(\.filename))
  for url in (try? FileManager.default.contentsOfDirectory(at: output, includingPropertiesForKeys: nil)) ?? []
  where url.lastPathComponent.contains(".generated.") && !written.contains(url.lastPathComponent)
    && (try? String(contentsOf: url, encoding: .utf8)).map(isGenerated) == true {
    try? FileManager.default.removeItem(at: url)
  }
  let note = skipped.isEmpty ? "" : "\nLeft alone (not generated, no DO NOT EDIT banner): " + skipped.joined(separator: ", ")
  return "Codegen completed successfully.\n" + (files.headers + files.implementations).map(\.filename).joined(separator: "\n") + note
}

/// Generated files say so in their opening comment.
private func isGenerated(_ source: String) -> Bool {
  source.prefix(300).contains("DO NOT EDIT")
}
