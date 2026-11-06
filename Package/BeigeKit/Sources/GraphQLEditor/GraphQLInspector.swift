import ComposableArchitecture
import BeigeModels
import DesignSystem
import InspectorKit
import SwiftUI
import BeigeBrand

/// Inspector panel shown when the API or an API operation is selected.
public struct GraphQLInspector: View {
  @Bindable var store: StoreOf<GraphQLEditorFeature>
  @Environment(\.design) var ds
  @State private var newHeaderKey = ""
  @State private var newHeaderValue = ""
  @State private var anthropicKeyDraft = ""
  @State private var anthropicKeyHint = AnthropicAPIKey.hint

  public init(store: StoreOf<GraphQLEditorFeature>) {
    self.store = store
  }

  public var body: some View {
    switch store.inspectorMode {
    case .documentation:
      GraphQLDocsPanel(store: store)
    case .connection:
      connection
    }
  }

  private var connection: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 14) {
        HStack {
          Text("Connection")
            .font(.system(size: 13, weight: .semibold))  // swiftlint:disable:this hardcoded_font
          Spacer()
          Button("Done") { store.send(.inspectorModeChanged(.documentation)) }
            .controlSize(.small)
        }
        apiServerSection
        if usesClaudeService {
          separator
          anthropicKeySection
        }
        separator
        authorizationSection
        separator
        headersSection
        separator
        schemaSection
        separator
        codegenSection
        Spacer(minLength: 0)
      }
      .padding(.horizontal, 14)
      .padding(.top, 10)
      .padding(.bottom, 14)
    }
  }

  private var separator: some View {
    Rectangle()
      .fill(ds.colors.border)
      .frame(height: 1)
      .padding(.vertical, 2)
  }

  // MARK: - API Server

  private var apiServerSection: some View {
    InspectorSection("API Server") {
      Text("Endpoint URL")
        .font(ds.typography.caption)
        .foregroundStyle(ds.colors.textSecondary)
      TextField(
        "https://api.example.com/graphql",
        text: Binding(
          get: { store.config.serverURL },
          set: { store.send(.serverURLChanged($0)) }
        ),
        axis: .vertical
      )
      .textFieldStyle(.plain)
      .font(ds.typography.caption)
      .lineLimit(1...3)
      .padding(.horizontal, ds.spacing.inspectorFieldHorizontalPadding)
      .padding(.vertical, ds.spacing.inspectorFieldVerticalPadding)
      .background(
        RoundedRectangle(cornerRadius: ds.radius.inspectorFieldCornerRadius)
          .fill(ds.colors.inspectorFieldBackground)
      )
      if isBeigeService {
        Text("\(AppBrand.name) serves this endpoint while it's open.")
          .font(ds.typography.caption)
          .foregroundStyle(ds.colors.textTertiary)
          .fixedSize(horizontal: false, vertical: true)
      }
    }
  }

  // MARK: - Claude service

  /// One of the sample services on Code Beige's loopback listener.
  private var isBeigeService: Bool {
    guard let url = URL(string: store.config.serverURL) else { return false }
    return ["127.0.0.1", "localhost"].contains(url.host ?? "") && url.port == 7341
  }

  /// Code Beige's own Claude chat service, which needs an Anthropic API key.
  private var usesClaudeService: Bool {
    URL(string: store.config.serverURL)?.path == "/claude/graphql"
  }

  private var anthropicKeySection: some View {
    InspectorSection("Anthropic API Key") {
      HStack(spacing: ds.spacing.xs) {
        Image(systemName: "key")
          .font(.system(size: 9))  // swiftlint:disable:this hardcoded_font
          .foregroundStyle(ds.colors.textTertiary)
        SecureField(anthropicKeyHint.map { "Saved (\($0))" } ?? "sk-ant-…", text: $anthropicKeyDraft)
          .textFieldStyle(.plain)
          .font(ds.typography.caption)
          .onSubmit(saveAnthropicKey)
        if !anthropicKeyDraft.isEmpty {
          Button("Save", action: saveAnthropicKey)
            .buttonStyle(.borderless)
            .font(ds.typography.caption)
        } else if anthropicKeyHint != nil {
          Button("Remove") {
            AnthropicAPIKey.save("")
            anthropicKeyHint = nil
          }
          .buttonStyle(.borderless)
          .font(ds.typography.caption)
        }
      }
      .padding(.horizontal, ds.spacing.inspectorFieldHorizontalPadding)
      .padding(.vertical, ds.spacing.inspectorFieldVerticalPadding)
      .background(
        RoundedRectangle(cornerRadius: ds.radius.inspectorFieldCornerRadius)
          .fill(ds.colors.inspectorFieldBackground)
      )

      Text("Kept in your Keychain. \(AppBrand.name) calls Claude over HTTPS for your app; the app only talks to \(AppBrand.name).")
        .font(ds.typography.caption)
        .foregroundStyle(ds.colors.textTertiary)
        .fixedSize(horizontal: false, vertical: true)
    }
  }

  private func saveAnthropicKey() {
    guard !anthropicKeyDraft.isEmpty, AnthropicAPIKey.save(anthropicKeyDraft) else { return }
    anthropicKeyDraft = ""
    anthropicKeyHint = AnthropicAPIKey.hint
  }

  // MARK: - Authorization

  private var authorizationSection: some View {
    InspectorSection("Authorization") {
      HStack(spacing: ds.spacing.xs) {
        Image(systemName: "key")
          .font(.system(size: 9))  // swiftlint:disable:this hardcoded_font
          .foregroundStyle(ds.colors.textTertiary)
        SecureField(
          "Bearer token",
          text: Binding(
            get: { store.authorizationToken },
            set: { store.send(.authorizationTokenChanged($0)) }
          )
        )
        .textFieldStyle(.plain)
        .font(ds.typography.caption)
      }
      .padding(.horizontal, ds.spacing.inspectorFieldHorizontalPadding)
      .padding(.vertical, ds.spacing.inspectorFieldVerticalPadding)
      .background(
        RoundedRectangle(cornerRadius: ds.radius.inspectorFieldCornerRadius)
          .fill(ds.colors.inspectorFieldBackground)
      )

      Text("Stored locally, not saved to the document.")
        .font(ds.typography.caption)
        .foregroundStyle(ds.colors.textTertiary)
    }
  }

  // MARK: - Custom Headers

  private var headersSection: some View {
    InspectorSection("Headers") {
      ForEach(
        store.config.headers.sorted(by: { $0.key < $1.key }),
        id: \.key
      ) { key, value in
        HStack(spacing: ds.spacing.xs) {
          Text(key)
            .font(ds.typography.caption)
            .foregroundStyle(ds.colors.textSecondary)
            .lineLimit(1)
          Spacer()
          Text(value)
            .font(ds.typography.caption)
            .foregroundStyle(ds.colors.textPrimary)
            .lineLimit(1)
          InspectorDeleteButton {
            store.send(.removeCustomHeader(key: key))
          }
        }
      }

      HStack(spacing: ds.spacing.xs) {
        InspectorTextField(label: "", placeholder: "Key", value: $newHeaderKey)
          .frame(maxWidth: 84)
        InspectorTextField(label: "", placeholder: "Value", value: $newHeaderValue)
        InspectorPlusButton {
          let key = newHeaderKey.trimmingCharacters(in: .whitespaces)
          let value = newHeaderValue.trimmingCharacters(in: .whitespaces)
          guard !key.isEmpty else { return }
          store.send(.addCustomHeader(key: key, value: value))
          newHeaderKey = ""
          newHeaderValue = ""
        }
        .disabled(newHeaderKey.trimmingCharacters(in: .whitespaces).isEmpty)
      }

      if store.config.headers.isEmpty {
        Text("No custom headers.")
          .font(ds.typography.caption)
          .foregroundStyle(ds.colors.textTertiary)
      }
    }
  }

  // MARK: - Schema

  private var schemaSection: some View {
    InspectorSection("Schema") {
      switch store.schemaStatus {
      case .loaded(let date):
        Text("Schema is up to date")
          .font(ds.typography.callout)
        Text(date.map { "Fetched \($0.formatted(.relative(presentation: .named))) · Introspection" } ?? "From graphql/schema.json")
          .font(ds.typography.caption)
          .foregroundStyle(ds.colors.textTertiary)
      case .loading:
        Text("Loading schema…")
          .font(ds.typography.callout)
      case .failed(let message):
        Text("Couldn't load the schema")
          .font(ds.typography.callout)
        Text(message)
          .font(ds.typography.caption)
          .foregroundStyle(ds.colors.textTertiary)
          .fixedSize(horizontal: false, vertical: true)
      case .none:
        Text(store.isSchemaLoaded ? "Saved in graphql/schema.json" : "No schema yet")
          .font(ds.typography.callout)
      }
      InspectorButton("Refresh Schema", icon: "arrow.clockwise") {
        store.send(.refreshSchemaTapped)
      }
      .disabled(store.schemaStatus == .loading)
    }
  }

  // MARK: - Code Generation

  private var codegenSection: some View {
    InspectorSection("C++ Generation") {
      TextFieldRow(
        label: "Namespace",
        value: Binding(
          get: { store.config.namespace },
          set: { store.send(.namespaceChanged($0)) }
        )
      )
      Text("Saving an operation regenerates the models and query strings in Generated/.")
        .font(ds.typography.caption)
        .foregroundStyle(ds.colors.textTertiary)
        .fixedSize(horizontal: false, vertical: true)
      InspectorButton("Generate C++", icon: "hammer", isProminent: true) {
        store.send(.runCodegen)
      }
      .disabled(!store.isSchemaLoaded)

      if let output = store.lastCodegenOutput {
        Text(output)
          .font(.system(.caption, design: .monospaced))  // swiftlint:disable:this hardcoded_font
          .foregroundStyle(ds.colors.textSecondary)
          .textSelection(.enabled)
      }
    }
  }
}

// MARK: - Previews

#Preview("Documentation") {
  graphQLInspectorPreview { _ in }
}

#Preview("Documentation · Type") {
  graphQLInspectorPreview {
    $0.docsPath = [
      .init(label: "Query", typeName: "Query"),
      .init(label: "allFilms", typeName: "FilmsConnection"),
      .init(label: "films", typeName: "Film"),
    ]
  }
}

#Preview("Documentation · Schema Failed") {
  graphQLInspectorPreview {
    $0.schema = nil
    $0.schemaStatus = .failed("Could not connect to the server.")
  }
}

#Preview("Connection") {
  graphQLInspectorPreview {
    $0.inspectorMode = .connection
    $0.config.headers = ["X-Client": AppBrand.name]
    $0.lastCodegenOutput = "Generated StarWars.h, StarWars.cpp"
  }
}

#Preview("Connection · Claude") {
  graphQLInspectorPreview {
    $0.inspectorMode = .connection
    $0.config.serverURL = "http://127.0.0.1:7341/claude/graphql"
    $0.config.namespace = "Claude"
  }
}

@MainActor
private func graphQLInspectorPreview(
  _ configure: (inout GraphQLEditorFeature.State) -> Void
) -> some View {
  // The Star Wars sample's schema, read from the repo when it's there.
  let samples = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .appendingPathComponent("../../../../Samples/StarWars/graphql").standardizedFileURL
  var state = GraphQLEditorFeature.State(
    config: GraphQLConfig(
      serverURL: "http://127.0.0.1:7341/starwars/graphql",
      namespace: "StarWars",
      operations: [
        GraphQLOperation(id: "AllFilms.query", name: "AllFilms", operationType: .query),
        GraphQLOperation(id: "Film.fragment", name: "Film", operationType: .fragment),
      ]
    ),
    isSchemaLoaded: true,
    selectedOperationId: "AllFilms.query"
  )
  if let data = try? Data(contentsOf: samples.appendingPathComponent("schema.json")) {
    state.schema = try? GraphQLSchema.fromIntrospection(data)
    state.schemaStatus = .loaded(Date())
  }
  configure(&state)
  return GraphQLInspector(store: Store(initialState: state) { GraphQLEditorFeature() })
    .frame(width: 260, height: 720)
}
