import AppKit
import ComposableArchitecture
import BeigeModels
import DesignSystem
import SwiftUI

/// The API editor: a native query editor with schema completion, variables,
/// and the response. Edits stay in memory until Save Operation.
public struct GraphQLEditorView: View {
  @Bindable var store: StoreOf<GraphQLEditorFeature>
  @Environment(\.design) var ds

  public init(store: StoreOf<GraphQLEditorFeature>) {
    self.store = store
  }

  public var body: some View {
    VStack(spacing: 0) {
      connectionBar
      if store.config.operations.isEmpty {
        emptyState
      } else if store.selectedOperation == nil {
        chooseOperation
      } else {
        actionBar
        HStack(spacing: 0) {
          VStack(spacing: 0) {
            queryPane
            variablesPane
          }
          .frame(minWidth: 260, maxWidth: .infinity)
          Divider()
          responsePane
            .frame(minWidth: 220, maxWidth: .infinity)
        }
      }
    }
    .background(ds.colors.background)
    .task(id: store.documentDirURL) { store.send(.editorAppeared) }
  }

  // MARK: - Connection

  /// The API's name, from its endpoint: `starwars/graphql` is Starwars API.
  private var apiName: String {
    guard let url = URL(string: store.config.serverURL) else { return "API" }
    let parts = url.pathComponents.filter { $0 != "/" && $0.lowercased() != "graphql" && $0.lowercased() != "api" }
    if let last = parts.last { return last.prefix(1).uppercased() + last.dropFirst() + " API" }
    return url.host ?? "API"
  }

  private var displayURL: String {
    store.config.serverURL.replacingOccurrences(of: "https://", with: "").replacingOccurrences(of: "http://", with: "")
  }

  private var connectionBar: some View {
    HStack(spacing: 10) {
      Image(systemName: "cylinder.split.1x2")
        .foregroundStyle(ds.colors.accent)
      Text(apiName)
        .font(.system(size: 13, weight: .semibold))  // swiftlint:disable:this hardcoded_font
      Text(displayURL)
        .font(.system(size: 12, design: .monospaced))  // swiftlint:disable:this hardcoded_font
        .foregroundStyle(ds.colors.textSecondary)
        .lineLimit(1)
        .truncationMode(.middle)
      Spacer(minLength: 8)
      schemaStatusLabel
      Button("Connection…") {
        store.send(.inspectorModeChanged(store.inspectorMode == .connection ? .documentation : .connection))
      }
      .controlSize(.small)
    }
    .padding(.horizontal, 16)
    .frame(height: 40)
    .background(ds.colors.backgroundSecondary)
    .overlay(alignment: .bottom) { Divider() }
  }

  @ViewBuilder
  private var schemaStatusLabel: some View {
    switch store.schemaStatus {
    case .none:
      EmptyView()
    case .loading:
      HStack(spacing: 6) {
        ProgressView().controlSize(.mini)
        Text("Loading schema…")
      }
      .font(ds.typography.caption)
      .foregroundStyle(ds.colors.textTertiary)
    case .loaded:
      Text("Schema loaded")
        .font(ds.typography.caption)
        .foregroundStyle(ds.colors.textTertiary)
    case .failed:
      Label("Schema unavailable", systemImage: "exclamationmark.triangle")
        .font(ds.typography.caption)
        .foregroundStyle(ds.colors.warning)
    }
  }

  // MARK: - Actions

  private var actionBar: some View {
    HStack(spacing: 10) {
      Button {
        store.send(.runQueryTapped)
      } label: {
        Label(runTitle, systemImage: "play.fill")
      }
      .buttonStyle(.borderedProminent)
      .keyboardShortcut(.return, modifiers: .command)
      .disabled(store.runningOperationId != nil)
      .help("Run (⌘↩)")

      // ⌘S saves the operation while there's something to save; otherwise it
      // falls through to File › Save.
      Button("Save Operation") { store.send(.saveOperationTapped) }
        .keyboardShortcut("s", modifiers: .command)
        .disabled(!store.isEdited)
        .help("Save to graphql/\(store.selectedOperation?.fileBaseName ?? "").graphql (⌘S)")

      if store.isEdited {
        Button("Revert") { store.send(.revertOperationTapped) }
          .buttonStyle(.borderless)
          .foregroundStyle(ds.colors.textSecondary)
      }

      Spacer(minLength: 8)
      responseStatus
      Button("Documentation") { store.send(.inspectorModeChanged(.documentation)) }
    }
    .controlSize(.regular)
    .padding(.horizontal, 16)
    .padding(.vertical, 10)
    .overlay(alignment: .bottom) { Divider() }
  }

  private var runTitle: String {
    switch store.selectedOperation?.operationType {
    case .mutation: "Run Mutation"
    case .fragment: "Run"
    default: "Run Query"
    }
  }

  @ViewBuilder
  private var responseStatus: some View {
    if store.runningOperationId == store.selectedOperationId, store.runningOperationId != nil {
      HStack(spacing: 6) {
        ProgressView().controlSize(.small)
        Text("Running…")
      }
      .font(ds.typography.caption)
      .foregroundStyle(ds.colors.textSecondary)
    } else if let response = store.response {
      HStack(spacing: 6) {
        Circle()
          .fill(response.isError ? ds.colors.error : ds.colors.success)
          .frame(width: 7, height: 7)
        Text(statusText(response))
      }
      .font(ds.typography.caption)
      .foregroundStyle(ds.colors.textSecondary)
    }
  }

  private func statusText(_ response: GraphQLEditorFeature.QueryResponse) -> String {
    let milliseconds = "\(Int((response.duration * 1000).rounded())) ms"
    guard let code = response.statusCode else { return "Failed · \(milliseconds)" }
    let reason = HTTPURLResponse.localizedString(forStatusCode: code).capitalized
    return "\(code) \(code == 200 ? "OK" : reason) · \(milliseconds)"
  }

  // MARK: - Panes

  private func paneHeader<Trailing: View>(_ title: String, @ViewBuilder trailing: () -> Trailing) -> some View {
    HStack {
      Text(title)
        .font(.system(size: 12, weight: .semibold))  // swiftlint:disable:this hardcoded_font
      Spacer()
      trailing()
        .buttonStyle(.borderless)
        .font(ds.typography.caption)
        .foregroundStyle(ds.colors.textSecondary)
    }
    .padding(.horizontal, 16)
    .frame(height: 34)
    .overlay(alignment: .bottom) { Divider() }
  }

  private var queryPane: some View {
    VStack(spacing: 0) {
      paneHeader(store.selectedOperation?.operationType == .fragment ? "Fragment" : "Query") {
        Button("Prettify") { store.send(.prettifyTapped) }
      }
      CodeEditor(
        text: store.editorText,
        language: .graphql,
        onChange: { store.send(.editorTextChanged($0)) },
        completions: completionProvider,
        onRun: { store.send(.runQueryTapped) },
        onSave: { store.send(.saveOperationTapped) }
      )
      .id(store.selectedOperationId)
    }
    .frame(maxHeight: .infinity)
  }

  /// Reads the schema when called, so completions follow schema refreshes.
  private var completionProvider: (String, Int) -> GraphQLCompletionResult? {
    let completion = store.completion
    return { text, cursor in completion?.complete(text, at: cursor) }
  }

  private var variablesPane: some View {
    VStack(spacing: 0) {
      Divider()
      paneHeader("Variables") {
        Text("JSON")
      }
      CodeEditor(
        text: store.editorVariables,
        language: .json,
        showsLineNumbers: false,
        onChange: { store.send(.variablesChanged($0)) },
        onRun: { store.send(.runQueryTapped) }
      )
      .id(store.selectedOperationId)
      .frame(height: 64)
      Text(variablesHint)
        .font(ds.typography.caption)
        .foregroundStyle(ds.colors.textTertiary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
        .padding(.bottom, 10)
    }
    .frame(height: 140)
  }

  private var variablesHint: String {
    let declared = store.declaredVariables
    if declared.isEmpty { return "This operation has no variables." }
    return "Uses " + declared.map { "$" + $0 }.joined(separator: ", ") + "."
  }

  private var responsePane: some View {
    VStack(spacing: 0) {
      paneHeader("Response") {
        Button("Copy JSON") {
          NSPasteboard.general.clearContents()
          NSPasteboard.general.setString(store.response?.text ?? "", forType: .string)
        }
        .disabled(store.response == nil)
      }
      if let response = store.response {
        CodeEditor(text: response.text, language: .json, isEditable: false, showsLineNumbers: false)
        Divider()
        Text(footer(response))
          .font(ds.typography.caption)
          .foregroundStyle(ds.colors.textTertiary)
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(.horizontal, 16)
          .frame(height: 28)
      } else {
        VStack(spacing: 6) {
          Text("Run the query to see what comes back.")
          Text("⌘↩")
            .font(.system(size: 11, design: .monospaced))  // swiftlint:disable:this hardcoded_font
        }
        .font(ds.typography.caption)
        .foregroundStyle(ds.colors.textTertiary)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
      }
    }
    .background(ds.colors.backgroundSecondary.opacity(0.5))
  }

  private func footer(_ response: GraphQLEditorFeature.QueryResponse) -> String {
    let size = ByteCountFormatter.string(fromByteCount: Int64(response.byteCount), countStyle: .file)
    return [response.summary, response.byteCount > 0 ? size : nil].compactMap { $0 }.joined(separator: " · ")
  }

  // MARK: - Empty States

  private var chooseOperation: some View {
    VStack(spacing: ds.spacing.md) {
      Spacer()
      Image(systemName: "doc.text.magnifyingglass")
        .font(.system(size: 40))  // swiftlint:disable:this hardcoded_font
        .foregroundStyle(ds.colors.textTertiary)
      Text("Choose an operation in the sidebar to edit and run it.")
        .font(ds.typography.body)
        .foregroundStyle(ds.colors.textSecondary)
      Spacer()
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
  }

  private var emptyState: some View {
    VStack(spacing: ds.spacing.md) {
      Spacer()
      Image(systemName: "globe")
        .font(.system(size: 48))  // swiftlint:disable:this hardcoded_font
        .foregroundStyle(ds.colors.textTertiary)
      Text("No GraphQL Operations")
        .font(ds.typography.headline)
        .foregroundStyle(ds.colors.textSecondary)
      Text("Add a query or mutation to get started, or import existing operations.")
        .font(ds.typography.body)
        .foregroundStyle(ds.colors.textTertiary)
        .multilineTextAlignment(.center)
        .frame(maxWidth: 300)
      HStack(spacing: ds.spacing.sm) {
        Button("Add Query") {
          store.send(.addOperation(.query))
        }
        Button("Import from Disk") {
          store.send(.loadOperationsFromDirectory)
        }
      }
      Spacer()
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background(ds.colors.backgroundSecondary)
  }
}
