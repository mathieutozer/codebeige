import BeigeModels
import ComposableArchitecture
import Foundation
import Testing

@testable import GraphQLEditor

@MainActor
@Suite struct GraphQLEditorFeatureTests {
  private func makeProject() throws -> URL {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let graphql = directory.appendingPathComponent("graphql")
    try FileManager.default.createDirectory(at: graphql, withIntermediateDirectories: true)
    try "query Chat { thread(id: 1) { ...ThreadSummary } }".write(
      to: graphql.appendingPathComponent("Chat.query.graphql"), atomically: true, encoding: .utf8)
    try "fragment ThreadSummary on Thread { id title }".write(
      to: graphql.appendingPathComponent("ThreadSummary.fragment.graphql"), atomically: true, encoding: .utf8)
    return directory
  }

  private func operations() -> [GraphQLOperation] {
    [
      GraphQLOperation(
        id: "Chat.query", name: "Chat", operationType: .query,
        source: "query Chat { thread(id: 1) { ...ThreadSummary } }"),
      GraphQLOperation(
        id: "ThreadSummary.fragment", name: "ThreadSummary", operationType: .fragment,
        source: "fragment ThreadSummary on Thread { id title }"),
    ]
  }

  private func contents(_ directory: URL, _ name: String) -> String? {
    try? String(contentsOf: directory.appendingPathComponent("graphql/\(name)"), encoding: .utf8)
  }

  @Test func editingAndPrettifyingNeverWrite() async throws {
    let directory = try makeProject()
    let store = TestStore(
      initialState: GraphQLEditorFeature.State(
        config: GraphQLConfig(operations: operations()), selectedOperationId: "Chat.query", documentDirURL: directory)
    ) { GraphQLEditorFeature() }

    #expect(store.state.editorText.contains("fragment ThreadSummary on Thread"))
    await store.send(.prettifyTapped) {
      $0.drafts["Chat.query"] = """
        query Chat {
          thread(id: 1) {
            ...ThreadSummary
          }
        }

        fragment ThreadSummary on Thread {
          id
          title
        }
        """
    }
    #expect(store.state.isEdited)
    await store.send(.editorTextChanged(store.state.editorQuery)) {
      $0.drafts = [:]
    }
    try await Task.sleep(for: .milliseconds(100))
    #expect(contents(directory, "Chat.query.graphql") == "query Chat { thread(id: 1) { ...ThreadSummary } }")
    #expect(!FileManager.default.fileExists(atPath: directory.appendingPathComponent("graphql/operations.graphql").path))
  }

  @Test func savingWritesOnlyChangedDefinitions() async throws {
    let directory = try makeProject()
    let fragmentFile = directory.appendingPathComponent("graphql/ThreadSummary.fragment.graphql")
    let before = try FileManager.default.attributesOfItem(atPath: fragmentFile.path)[.modificationDate] as? Date
    let store = TestStore(
      initialState: GraphQLEditorFeature.State(
        config: GraphQLConfig(operations: operations()), selectedOperationId: "Chat.query", documentDirURL: directory)
    ) { GraphQLEditorFeature() }
    store.exhaustivity = .off

    let edited = "query Chat { thread(id: 2) { ...ThreadSummary } }\n\nfragment ThreadSummary on Thread { id title }"
    await store.send(.editorTextChanged(edited))
    await store.send(.saveOperationTapped)
    await store.receive(\.operationsSaved)

    #expect(contents(directory, "Chat.query.graphql") == "query Chat { thread(id: 2) { ...ThreadSummary } }")
    let after = try FileManager.default.attributesOfItem(atPath: fragmentFile.path)[.modificationDate] as? Date
    #expect(before == after)
    #expect(store.state.drafts.isEmpty)
    #expect(!store.state.isEdited)
  }

  @Test func savingARenamedOperationMovesItsFile() async throws {
    let directory = try makeProject()
    let store = TestStore(
      initialState: GraphQLEditorFeature.State(
        config: GraphQLConfig(operations: operations()), selectedOperationId: "Chat.query", documentDirURL: directory)
    ) { GraphQLEditorFeature() }
    store.exhaustivity = .off

    await store.send(.editorTextChanged("query Conversation { thread(id: 1) { ...ThreadSummary } }"))
    await store.send(.saveOperationTapped) {
      $0.selectedOperationId = "Conversation.query"
    }
    await store.receive(\.operationsSaved)
    #expect(contents(directory, "Chat.query.graphql") == nil)
    #expect(contents(directory, "Conversation.query.graphql") == "query Conversation { thread(id: 1) { ...ThreadSummary } }")
  }

  @Test func refetchingTheSameSchemaLeavesTheFileAlone() async throws {
    let directory = try makeProject()
    let schemaFile = directory.appendingPathComponent("graphql/schema.json")
    try #"{"data":{"__schema":{"queryType":{"name":"Query"},"types":[]}}}"#.write(
      to: schemaFile, atomically: true, encoding: .utf8)
    let store = TestStore(initialState: GraphQLEditorFeature.State(documentDirURL: directory)) {
      GraphQLEditorFeature()
    }
    store.exhaustivity = .off

    // Same values, different key order.
    await store.send(.schemaFetched(#"{"data":{"__schema":{"types":[],"queryType":{"name":"Query"}}}}"#))
    try await Task.sleep(for: .milliseconds(100))
    #expect(try String(contentsOf: schemaFile, encoding: .utf8) == #"{"data":{"__schema":{"queryType":{"name":"Query"},"types":[]}}}"#)
  }
}
