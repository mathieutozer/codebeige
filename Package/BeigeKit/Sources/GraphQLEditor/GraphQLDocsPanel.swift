import ComposableArchitecture
import DesignSystem
import SwiftUI

/// Schema documentation in the inspector: root types, then any type's
/// fields with their types and descriptions. Field types are links.
struct GraphQLDocsPanel: View {
  let store: StoreOf<GraphQLEditorFeature>
  @Environment(\.design) var ds

  private typealias Location = GraphQLEditorFeature.DocsLocation

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack {
        Text("Documentation")
          .font(.system(size: 13, weight: .semibold))  // swiftlint:disable:this hardcoded_font
        Spacer()
      }
      .padding(.bottom, 10)

      switch store.schemaStatus {
      case .loading where store.schema == nil:
        loading
      case .failed(let message) where store.schema == nil:
        failed(message)
      default:
        if let schema = store.schema {
          searchField
          ScrollView {
            VStack(alignment: .leading, spacing: 0) {
              if !store.docsSearch.isEmpty {
                searchResults(schema)
              } else if let location = store.docsPath.last, let type = schema.type(named: location.typeName) {
                breadcrumb
                typeDetail(type)
              } else {
                root(schema)
              }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
          }
          footer
        } else {
          noSchema
        }
      }
    }
    .padding(.horizontal, 14)
    .padding(.top, 10)
    .padding(.bottom, 10)
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
  }

  // MARK: - Pieces

  private var searchField: some View {
    HStack(spacing: 6) {
      Image(systemName: "magnifyingglass")
        .foregroundStyle(ds.colors.textTertiary)
      TextField("Search schema", text: Binding(get: { store.docsSearch }, set: { store.send(.docsSearchChanged($0)) }))
        .textFieldStyle(.plain)
      if !store.docsSearch.isEmpty {
        Button {
          store.send(.docsSearchChanged(""))
        } label: {
          Image(systemName: "xmark.circle.fill")
        }
        .buttonStyle(.plain)
        .foregroundStyle(ds.colors.textTertiary)
      }
    }
    .font(ds.typography.callout)
    .padding(.horizontal, 8)
    .padding(.vertical, 6)
    .background(RoundedRectangle(cornerRadius: 7).fill(ds.colors.surfaceSecondary))
    .padding(.bottom, 10)
  }

  private var breadcrumb: some View {
    HStack(spacing: 4) {
      Button("Schema") { store.send(.docsPathChanged([])) }
      ForEach(Array(store.docsPath.dropLast().enumerated()), id: \.offset) { index, location in
        Image(systemName: "chevron.forward")
          .font(.system(size: 8, weight: .semibold))  // swiftlint:disable:this hardcoded_font
          .foregroundStyle(ds.colors.textTertiary)
        Button(location.label) { store.send(.docsPathChanged(Array(store.docsPath.prefix(index + 1)))) }
      }
    }
    .buttonStyle(.plain)
    .font(ds.typography.caption)
    .foregroundStyle(ds.colors.accent)
    .lineLimit(1)
    .padding(.bottom, 8)
  }

  private func typeDetail(_ type: GraphQLType) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(alignment: .firstTextBaseline, spacing: 8) {
        Text(type.name)
          .font(.system(size: 20, weight: .semibold))  // swiftlint:disable:this hardcoded_font
        Text(kindLabel(type.kind))
          .font(.system(size: 9, weight: .semibold))  // swiftlint:disable:this hardcoded_font
          .foregroundStyle(ds.colors.textTertiary)
      }
      if let description = type.description, !description.isEmpty {
        Text(description)
          .font(ds.typography.callout)
          .foregroundStyle(ds.colors.textSecondary)
          .fixedSize(horizontal: false, vertical: true)
      }
      if let values = type.enumValues, !values.isEmpty {
        sectionLabel("VALUES")
        ForEach(values, id: \.self) { value in
          Text(value)
            .font(.system(size: 12, design: .monospaced))  // swiftlint:disable:this hardcoded_font
            .padding(.vertical, 2)
        }
      }
      if !type.fields.isEmpty {
        sectionLabel(type.kind == .inputObject ? "INPUT FIELDS" : "FIELDS")
        ForEach(type.fields, id: \.name) { field in
          fieldRow(field, in: type)
        }
      }
    }
  }

  private func fieldRow(_ field: GraphQLField, in type: GraphQLType) -> some View {
    VStack(alignment: .leading, spacing: 4) {
      HStack(alignment: .firstTextBaseline) {
        Text(field.name)
          .font(.system(size: 12, weight: .medium, design: .monospaced))  // swiftlint:disable:this hardcoded_font
          .fixedSize()
        Spacer(minLength: 8)
        typeLink(field.type, label: field.name)
      }
      if !field.arguments.isEmpty {
        VStack(alignment: .leading, spacing: 2) {
          ForEach(field.arguments, id: \.name) { argument in
            HStack(spacing: 4) {
              Text(argument.name + ":")
                .foregroundStyle(ds.colors.textSecondary)
              typeLink(argument.type, label: argument.name)
            }
            .font(.system(size: 11, design: .monospaced))  // swiftlint:disable:this hardcoded_font
          }
        }
        .padding(.leading, 8)
      }
      if let description = field.description, !description.isEmpty {
        Text(description)
          .font(ds.typography.caption)
          .foregroundStyle(ds.colors.textSecondary)
          .fixedSize(horizontal: false, vertical: true)
      }
    }
    .padding(.vertical, 8)
    .overlay(alignment: .bottom) { Divider() }
  }

  private func typeLink(_ type: GraphQLTypeRef, label: String) -> some View {
    Button(type.displayName) {
      store.send(.docsPathChanged(store.docsPath + [Location(label: label, typeName: type.namedType)]))
    }
    .buttonStyle(.plain)
    .font(.system(size: 11, design: .monospaced))  // swiftlint:disable:this hardcoded_font
    .foregroundStyle(ds.colors.accent)
    .lineLimit(1)
  }

  private func root(_ schema: GraphQLSchema) -> some View {
    VStack(alignment: .leading, spacing: 6) {
      sectionLabel("ROOT TYPES")
      ForEach(
        [("query", schema.queryType), ("mutation", schema.mutationType), ("subscription", schema.subscriptionType)],
        id: \.0
      ) { label, name in
        if let name {
          HStack(spacing: 4) {
            Text(label + ":")
              .foregroundStyle(ds.colors.textSecondary)
            Button(name) { store.send(.docsPathChanged([Location(label: name, typeName: name)])) }
              .buttonStyle(.plain)
              .foregroundStyle(ds.colors.accent)
          }
          .font(.system(size: 12, design: .monospaced))  // swiftlint:disable:this hardcoded_font
        }
      }
      sectionLabel("ALL TYPES")
      ForEach(userTypes(schema), id: \.name) { type in
        Button {
          store.send(.docsPathChanged([Location(label: type.name, typeName: type.name)]))
        } label: {
          HStack {
            Text(type.name)
              .foregroundStyle(ds.colors.accent)
            Spacer()
            Text(kindLabel(type.kind))
              .font(.system(size: 9, weight: .semibold))  // swiftlint:disable:this hardcoded_font
              .foregroundStyle(ds.colors.textTertiary)
          }
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .font(.system(size: 12, design: .monospaced))  // swiftlint:disable:this hardcoded_font
      }
    }
  }

  private func searchResults(_ schema: GraphQLSchema) -> some View {
    let query = store.docsSearch.lowercased()
    let types = userTypes(schema).filter { $0.name.lowercased().contains(query) }
    let fields = userTypes(schema).flatMap { type in
      type.fields.filter { $0.name.lowercased().contains(query) }.map { (type, $0) }
    }
    return VStack(alignment: .leading, spacing: 6) {
      if !types.isEmpty {
        sectionLabel("TYPES")
        ForEach(types, id: \.name) { type in
          Button(type.name) { store.send(.docsPathChanged([Location(label: type.name, typeName: type.name)])) }
            .buttonStyle(.plain)
            .foregroundStyle(ds.colors.accent)
        }
      }
      if !fields.isEmpty {
        sectionLabel("FIELDS")
        ForEach(Array(fields.enumerated()), id: \.offset) { _, match in
          let (type, field) = match
          Button {
            store.send(.docsPathChanged([Location(label: type.name, typeName: type.name)]))
          } label: {
            HStack(spacing: 0) {
              Text(type.name + ".").foregroundStyle(ds.colors.textSecondary)
              Text(field.name).foregroundStyle(ds.colors.accent)
              Spacer()
              Text(field.type.displayName).foregroundStyle(ds.colors.textTertiary)
            }
            .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
        }
      }
      if types.isEmpty, fields.isEmpty {
        Text("Nothing in the schema matches “\(store.docsSearch)”.")
          .foregroundStyle(ds.colors.textTertiary)
      }
    }
    .font(.system(size: 12, design: .monospaced))  // swiftlint:disable:this hardcoded_font
  }

  private var footer: some View {
    HStack {
      if case .loading = store.schemaStatus {
        ProgressView().controlSize(.mini)
        Text("Refreshing…")
      } else if case .failed(let message) = store.schemaStatus {
        Image(systemName: "exclamationmark.triangle").foregroundStyle(ds.colors.warning)
        Text(message).lineLimit(1).help(message)
      } else {
        Image(systemName: "checkmark.circle").foregroundStyle(ds.colors.success)
        Text("Schema loaded")
      }
      Spacer()
      Button("Refresh") { store.send(.refreshSchemaTapped) }
        .controlSize(.small)
        .disabled(store.schemaStatus == .loading)
    }
    .font(ds.typography.caption)
    .foregroundStyle(ds.colors.textSecondary)
    .padding(.top, 8)
  }

  // MARK: - States

  private var loading: some View {
    VStack(alignment: .leading, spacing: 10) {
      ProgressView().controlSize(.small)
      Text("Loading schema…")
        .font(.system(size: 15, weight: .semibold))  // swiftlint:disable:this hardcoded_font
      Text("Discovering types and fields from the API. You can keep editing while this loads.")
        .font(ds.typography.callout)
        .foregroundStyle(ds.colors.textSecondary)
        .fixedSize(horizontal: false, vertical: true)
    }
  }

  private func failed(_ message: String) -> some View {
    VStack(alignment: .leading, spacing: 10) {
      Image(systemName: "icloud.slash")
        .font(.system(size: 22))  // swiftlint:disable:this hardcoded_font
        .foregroundStyle(ds.colors.textTertiary)
      Text("Couldn’t load the schema")
        .font(.system(size: 15, weight: .semibold))  // swiftlint:disable:this hardcoded_font
      Text("The endpoint didn’t answer the documentation request. Your query is still here.")
        .font(ds.typography.callout)
        .foregroundStyle(ds.colors.textSecondary)
        .fixedSize(horizontal: false, vertical: true)
      HStack {
        Button("Try Again") { store.send(.refreshSchemaTapped) }
          .buttonStyle(.borderedProminent)
        Button("Connection…") { store.send(.inspectorModeChanged(.connection)) }
      }
      Text(message)
        .font(ds.typography.caption)
        .foregroundStyle(ds.colors.textTertiary)
        .textSelection(.enabled)
        .fixedSize(horizontal: false, vertical: true)
    }
  }

  private var noSchema: some View {
    VStack(alignment: .leading, spacing: 10) {
      Text("No schema yet")
        .font(.system(size: 15, weight: .semibold))  // swiftlint:disable:this hardcoded_font
      Text("Load the API's schema for documentation and completions.")
        .font(ds.typography.callout)
        .foregroundStyle(ds.colors.textSecondary)
      Button("Load Schema") { store.send(.refreshSchemaTapped) }
        .buttonStyle(.borderedProminent)
    }
  }

  private func sectionLabel(_ text: String) -> some View {
    Text(text)
      .font(.system(size: 10, weight: .semibold))  // swiftlint:disable:this hardcoded_font
      .foregroundStyle(ds.colors.textTertiary)
      .padding(.top, 10)
  }

  private func kindLabel(_ kind: GraphQLType.TypeKind) -> String {
    switch kind {
    case .inputObject: "INPUT"
    default: kind.rawValue
    }
  }

  private func userTypes(_ schema: GraphQLSchema) -> [GraphQLType] {
    schema.types.values.filter { !$0.name.hasPrefix("__") }.sorted { $0.name < $1.name }
  }
}
