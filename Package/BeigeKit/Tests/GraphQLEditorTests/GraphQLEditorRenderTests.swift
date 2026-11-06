import AppKit
import BeigeModels
import ComposableArchitecture
import SwiftUI
import Testing

@testable import GraphQLEditor

/// Renders the editor's states to PNGs for a visual check. Runs only when
/// TEST_RUNNER_GRAPHQL_RENDER_DIR names an output folder.
@MainActor
@Suite struct GraphQLEditorRenderTests {
  @Test func renderStates() async throws {
    guard let output = ProcessInfo.processInfo.environment["GRAPHQL_RENDER_DIR"] else { return }
    let samples = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
      .appendingPathComponent("../../../../Samples/StarWars/graphql").standardizedFileURL
    let schema = try GraphQLSchema.fromIntrospection(Data(contentsOf: samples.appendingPathComponent("schema.json")))
    var state = GraphQLEditorFeature.State(
      config: GraphQLConfig(
        serverURL: "http://127.0.0.1:7341/starwars/graphql", namespace: "StarWars",
        operations: [
          GraphQLOperation(id: "AllFilms.query", name: "AllFilms", operationType: .query,
            source: try String(contentsOf: samples.appendingPathComponent("AllFilms.query.graphql"), encoding: .utf8)),
          GraphQLOperation(id: "Film.fragment", name: "Film", operationType: .fragment,
            source: try String(contentsOf: samples.appendingPathComponent("Film.fragment.graphql"), encoding: .utf8)),
        ]),
      selectedOperationId: "AllFilms.query")
    state.schema = schema
    state.schemaStatus = .loaded(Date())
    state.drafts["AllFilms.query"] = GraphQLFormatter.format(state.editorQuery)
    let body = #"{"data":{"allFilms":{"films":[{"id":"1","title":"A New Hope","episodeID":4,"director":"George Lucas","releaseDate":"1977-05-25"},{"id":"2","title":"The Empire Strikes Back","episodeID":5,"director":"Irvin Kershner","releaseDate":"1980-05-17"}]}}}"#
    state.responses["AllFilms.query"] = .init(
      text: JSONText.prettyPrinted(Data(body.utf8)), statusCode: 200, duration: 0.124, byteCount: body.utf8.count,
      isError: false, summary: "2 films")
    state.docsPath = [.init(label: "Query", typeName: "Query"), .init(label: "allFilms", typeName: "FilmsConnection"), .init(label: "films", typeName: "Film")]

    let store = Store(initialState: state) { EmptyReducer<GraphQLEditorFeature.State, GraphQLEditorFeature.Action>() }
    try render(GraphQLEditorView(store: store), size: CGSize(width: 1000, height: 720), to: "\(output)/editor.png")
    try render(GraphQLInspector(store: store), size: CGSize(width: 280, height: 720), to: "\(output)/docs.png")
    var connection = state
    connection.inspectorMode = .connection
    try render(GraphQLInspector(store: Store(initialState: connection) { EmptyReducer<GraphQLEditorFeature.State, GraphQLEditorFeature.Action>() }), size: CGSize(width: 280, height: 900), to: "\(output)/connection.png")
    var failed = state
    failed.schema = nil
    failed.schemaStatus = .failed("Could not connect to the server.")
    try render(GraphQLInspector(store: Store(initialState: failed) { EmptyReducer<GraphQLEditorFeature.State, GraphQLEditorFeature.Action>() }), size: CGSize(width: 280, height: 500), to: "\(output)/failed.png")

    let completion = GraphQLCompletion(schema: schema).complete("query Q { allFilms { films { ti", at: 31)!
    let model = CompletionPopup.Model()
    model.items = completion.items
    try render(CompletionList(model: model), size: CGSize(width: 340, height: 120), to: "\(output)/completion.png")
    let all = GraphQLCompletion(schema: schema).complete("query Q { allFilms { films { ", at: 29)!
    model.items = all.items
    model.selection = 2
    try render(CompletionList(model: model), size: CGSize(width: 340, height: 230), to: "\(output)/completion-all.png")
  }

  private func render<V: View>(_ view: V, size: CGSize, to path: String) throws {
    let window = NSWindow(contentRect: NSRect(origin: CGPoint(x: -4000, y: 0), size: size), styleMask: [.borderless], backing: .buffered, defer: false)
    window.appearance = NSAppearance(named: .aqua)
    let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height))
    host.frame = NSRect(origin: .zero, size: size)
    window.contentView = host
    window.orderFrontRegardless()
    for _ in 0..<5 {
      host.layoutSubtreeIfNeeded()
      RunLoop.main.run(until: Date().addingTimeInterval(0.1))
    }
    let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
    host.cacheDisplay(in: host.bounds, to: rep)
    try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
    window.orderOut(nil)
  }
}
