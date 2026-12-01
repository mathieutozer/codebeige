import BeigeModels
import ComposableArchitecture
import DesignSystem
import GraphQLEditor
import IconEditor
import InspectorKit
import MenuEditor
import SwiftUI

// MARK: - Inspector Panel

struct InspectorPanel: View {
  let store: StoreOf<BeigeFeature>
  @Environment(\.design) var ds

  var body: some View {
    switch store.selection {
    case .api, .apiOperation:
      // Documentation and Connection scroll themselves, with a fixed footer.
      GraphQLInspector(
        store: store.scope(state: \.graphqlEditor, action: \.graphqlEditor)
      )
    default:
      scrollingInspector
    }
  }

  private var scrollingInspector: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 14) {
        switch store.selection {
        case .app:
          ProjectInspector(store: store)

        case .menuBar:
          menuBarInspector

        case .menu(let id):
          if let menu = store.menuEditor.menus[id: id] {
            menuInspector(menu)
          }

        case .menuItem(let menuId, let itemId):
          if let menu = store.menuEditor.menus[id: menuId],
            let item = menu.items.first(where: { $0.id == itemId })
          {
            menuItemInspector(item, in: menu)
          }

        case .api, .apiOperation:
          EmptyView()

        case .prototypeViews:
          InspectorSection("Prototype Views") {
            Text("Views defined here can be used as custom cell templates in Column List Views.")
              .font(ds.typography.caption)
              .foregroundStyle(ds.colors.textSecondary)
              .fixedSize(horizontal: false, vertical: true)
          }

        case .prototypeView(let id):
          if let view = store.prototypeViews[id: id] {
            ViewPropertyInspector(
              selectedView: view,
              heading: "Prototype View",
              bindings: nil,
              actions: nil,
              prototypeViews: Array(store.prototypeViews),
              onRename: { store.send(.renamePrototypeView(id: id, name: $0)) },
              onPropertiesChanged: {
                store.send(.updatePrototypeViewProperties(viewId: id, properties: $0))
              },
              onBindingChanged: nil,
              onActionChanged: nil
            )
            Divider()
            LayoutInspectorView(
              layout: view.layout,
              isContainer: view.type.isContainer,
              inheritedGap: view.properties.spacing ?? 4,
              onChange: { store.send(.updatePrototypeViewLayout(viewId: id, layout: $0)) }
            )
          }

        case .window(let id):
          if let window = store.windows[id: id] {
            windowInspector(window)
          }

        case .sources:
          InspectorSection("Sources") {
            Text("C, C++, header and Rez files in the project folder. Build folders and generated code are left out.")
              .font(ds.typography.caption)
              .foregroundStyle(ds.colors.textSecondary)
              .fixedSize(horizontal: false, vertical: true)
          }

        case .sourceFile(let path):
          SourceFileInspector(store: store, path: path)

        case .icons, .icon:
          IconInspectorView(store: store.scope(state: \.iconEditor, action: \.iconEditor))

        case .store, .storeGroup:
          StoreInspector(store: store)

        case .storeStateField(let id):
          if let binding = store.bindings.first(where: { $0.id == id }) {
            StoreStateFieldInspector(store: store, binding: binding)
          }

        case .storeAction(let id):
          if let action = store.actions.first(where: { $0.id == id }) {
            StoreActionInspector(store: store, action: action)
          }

        case .storeBuiltin(let builtin):
          StoreBuiltinInspector(store: store, builtin: builtin)

        case .view(let windowId, let viewId):
          if let window = store.windows[id: windowId] {
            windowInspector(window)
          }
          if let view = store.selectedView {
            Divider()
            ViewPropertyInspector(
              selectedView: view,
              heading: "View",
              bindings: store.bindings,
              actions: store.actions,
              prototypeViews: Array(store.prototypeViews),
              onRename: { store.send(.renameView(windowId: windowId, viewId: viewId, name: $0)) },
              onPropertiesChanged: {
                store.send(.updateProperties(windowId: windowId, viewId: viewId, properties: $0))
              },
              onBindingChanged: {
                store.send(.updateBindingId(windowId: windowId, viewId: viewId, bindingId: $0))
              },
              onActionChanged: {
                store.send(.updateActionId(windowId: windowId, viewId: viewId, actionId: $0))
              }
            )
            Divider()
            LayoutInspectorView(
              layout: view.layout,
              isContainer: view.type.isContainer,
              inheritedGap: view.properties.spacing ?? 4,
              onChange: { layout in
                store.send(.updateLayout(windowId: windowId, viewId: viewId, layout: layout))
              }
            )
          }

        case .none:
          EmptyView()
        }

        Spacer(minLength: 0)
      }
      .padding(.horizontal, 14)
      .padding(.top, 6)
      .padding(.bottom, 14)
    }
  }

  // MARK: - Menu

  private func send(_ action: MenuEditorFeature.Action) {
    store.send(.menuEditor(action))
  }

  private var menuBarInspector: some View {
    InspectorSection("Menu Bar") {
      InspectorGroup {
        InspectorRow(label: "Resource", value: "MBAR 128")
        InspectorRow(label: "Menus", value: "\(store.menuEditor.menus.count)")
        InspectorButton("Add Menu", icon: "plus") { send(.addMenuButtonTapped) }
      }
    }
  }

  @ViewBuilder
  private func menuInspector(_ menu: MenuDefinition) -> some View {
    let isApple = menu.menuType == .apple
    let index = store.menuEditor.menus.index(id: menu.id) ?? 0

    InspectorSection("Menu: \(isApple ? "Apple" : menu.title)") {
      InspectorGroup {
        if isApple {
          InspectorRow(label: "Title", value: "Apple menu")
        } else {
          TextFieldRow(
            label: "Title",
            value: Binding(
              get: { menu.title },
              set: { send(.menuTitleChanged(menuId: menu.id, title: $0)) }
            )
          )
        }
        InspectorRow(label: "Resource ID", value: "MENU \(128 + index)")
        InspectorRow(label: "Type", value: isApple ? "Apple" : "Standard")
        InspectorRow(label: "Items", value: "\(menu.items.count)")
      }
    }

    Divider()

    InspectorGroup {
      SubsectionHeader("ADD TO MENU")
      InspectorRow {
        InspectorButton("Item", icon: "plus") { send(.addItemButtonTapped) }
        InspectorButton("Separator", icon: "minus") { send(.addSeparatorButtonTapped) }
      }
    }

    if !isApple {
      Divider()
      InspectorButton("Delete Menu", icon: "trash", role: .destructive) {
        send(.deleteMenuButtonTapped)
      }
    }
  }

  @ViewBuilder
  private func menuItemInspector(_ item: MenuItem, in menu: MenuDefinition) -> some View {
    let index = menu.items.firstIndex(where: { $0.id == item.id }) ?? 0
    let menuTitle = menu.menuType == .apple ? "Apple" : menu.title

    InspectorSection(item.isSeparator ? "Separator" : "Item: \(item.title)") {
      InspectorGroup {
        Text("\(menuTitle) menu · item \(index + 1) of \(menu.items.count)")
          .font(ds.typography.caption)
          .foregroundStyle(ds.colors.textTertiary)

        InspectorSegmentControl(
          selection: Binding(
            get: { item.isSeparator },
            set: { send(.menuItemSeparatorChanged(menuId: menu.id, itemId: item.id, isSeparator: $0)) }
          ),
          options: [false, true]
        ) { isSeparator in
          Text(isSeparator ? "Separator" : "Item")
            .font(.system(size: 11, weight: .medium))  // swiftlint:disable:this hardcoded_font
        }
        .frame(height: 24)

        if !item.isSeparator {
          TextFieldRow(
            label: "Title",
            value: Binding(
              get: { item.title },
              set: { send(.menuItemTitleChanged(menuId: menu.id, itemId: item.id, title: $0)) }
            )
          )
          InspectorRow {
            InspectorLabel("Shortcut")
            Spacer()
            InspectorTextField(
              label: "",
              placeholder: "Key",
              icon: "command",
              value: Binding(
                get: { item.shortcut ?? "" },
                set: { newValue in
                  let key = newValue.trimmingCharacters(in: .whitespaces).prefix(1).uppercased()
                  send(.menuItemShortcutChanged(menuId: menu.id, itemId: item.id, shortcut: key.isEmpty ? nil : key))
                }
              )
            )
            .frame(width: 80)
          }
          InspectorPickerRow(
            "Action",
            selection: item.actionId ?? "",
            options: [""] + menuActionIds(including: item.actionId),
            title: { $0.isEmpty ? "None" : $0 },
            onChange: { send(.menuItemActionIdChanged(menuId: menu.id, itemId: item.id, actionId: $0.isEmpty ? nil : $0)) }
          )
          InspectorToggleRow(
            "Enabled",
            isOn: Binding(
              get: { item.enabled },
              set: { send(.menuItemEnabledChanged(menuId: menu.id, itemId: item.id, enabled: $0)) }
            )
          )
          InspectorToggleRow(
            "Check Mark",
            isOn: Binding(
              get: { item.hasCheckMark },
              set: { send(.menuItemCheckMarkChanged(menuId: menu.id, itemId: item.id, hasCheckMark: $0)) }
            )
          )
        }
      }
    }

    Divider()

    InspectorGroup {
      InspectorRow {
        InspectorButton("Move Up", icon: "arrow.up") { send(.moveSelectedItem(by: -1)) }
          .disabled(index == 0)
        InspectorButton("Move Down", icon: "arrow.down") { send(.moveSelectedItem(by: 1)) }
          .disabled(index == menu.items.count - 1)
      }
      InspectorButton(item.isSeparator ? "Delete Separator" : "Delete Item", icon: "trash", role: .destructive) {
        send(.deleteItemButtonTapped)
      }
    }
  }

  /// Action IDs used anywhere in the menus or declared by the app's reducers.
  private func menuActionIds(including current: String?) -> [String] {
    var ids = Set(store.actions.map(\.id))
    for menu in store.menuEditor.menus {
      for item in menu.items {
        if let id = item.actionId, !id.isEmpty { ids.insert(id) }
      }
    }
    if let current, !current.isEmpty { ids.insert(current) }
    return ids.sorted()
  }

  // MARK: - Window

  private func windowInspector(_ window: WindowDefinition) -> some View {
    InspectorSection("Window") {
      InspectorGroup {
        TextFieldRow(
          label: "Title",
          value: Binding(
            get: { window.title },
            set: { store.send(.renameWindow(id: window.id, title: $0)) }
          )
        )
        DimensionFields(
          widthBinding: Binding(
            get: { String(window.width) },
            set: { newValue in
              if let w = Int(newValue) {
                store.send(.resizeWindow(id: window.id, width: w, height: window.height))
              }
            }
          ),
          heightBinding: Binding(
            get: { String(window.height) },
            set: { newValue in
              if let h = Int(newValue) {
                store.send(.resizeWindow(id: window.id, width: window.width, height: h))
              }
            }
          )
        )
        InspectorPickerRow(
          "Style",
          selection: window.resolvedStyle,
          options: WindowStyle.allCases,
          title: { $0 == .document ? "Document" : "Dialog" },
          onChange: { store.send(.windowStyleChanged(id: window.id, style: $0)) }
        )
        InspectorRow(label: "Views", value: "\(window.views.flatMap(\.allDescendants).count)")
      }
    }
  }
}

private extension ViewDefinition {
  var allDescendants: [ViewDefinition] {
    [self] + children.flatMap(\.allDescendants)
  }
}

// MARK: - View Property Inspector

/// Selection state for a column's cell type, combining built-in types
/// with custom prototype view references.
private enum CellTypeSelection: Hashable {
  case builtin(CellType)
  case custom(viewId: String)
}

/// Properties for any view — window views and prototype views alike. Pass
/// `nil` for the binding/action callbacks to hide the connections block.
struct ViewPropertyInspector: View {
  let selectedView: ViewDefinition
  let heading: String
  let bindings: [BindingDefinition]?
  let actions: [ActionDefinition]?
  let prototypeViews: [ViewDefinition]
  let onRename: (String) -> Void
  let onPropertiesChanged: (ViewProperties) -> Void
  let onBindingChanged: ((String?) -> Void)?
  let onActionChanged: ((String?) -> Void)?

  @Environment(\.design) var ds
  @State private var expandedColumns: Set<Int> = []

  private var type: ViewType { selectedView.type }

  var body: some View {
    InspectorSection("\(heading): \(selectedView.name)") {
      InspectorGroup {
        InspectorRow(label: "Type", value: type.displayName)

        TextFieldRow(
          label: "Name",
          value: Binding(get: { selectedView.name }, set: onRename)
        )

        if type.hasTitle {
          TextFieldRow(label: "Title", value: stringBinding(\.title))
        }
        if type == .groupBox {
          TextFieldRow(label: "Group Title", value: stringBinding(\.groupTitle))
        }
        if type.hasPlaceholder {
          TextFieldRow(label: "Placeholder", value: stringBinding(\.placeholder))
        }
        if type.hasBold {
          InspectorToggleRow("Bold", isOn: boolBinding(\.bold))
        }
        if type.hasFontSize {
          InspectorNumberRow(label: "Font Size", value: intBinding(\.fontSize, default: 11), range: 1...128)
        }
        if type.hasButtonStyle {
          InspectorPickerRow(
            "Style",
            selection: selectedView.properties.buttonStyle ?? .pushButton,
            options: ClassicButtonStyle.allCases,
            title: \.displayName,
            onChange: { style in update { $0.buttonStyle = style } }
          )
        }
        if type == .button {
          InspectorToggleRow("Default Button", isOn: boolBinding(\.isDefault))
        }
        if type == .checkbox || type == .radioButton {
          InspectorToggleRow("Checked", isOn: boolBinding(\.isChecked))
        }
        if type == .textEditor {
          InspectorToggleRow("Read Only", isOn: boolBinding(\.readOnly))
          InspectorToggleRow("Shows Border", isOn: boolBinding(\.showsBorder))
        }
        if type == .progressBar {
          SliderRow(
            label: "Progress",
            value: Binding(
              get: { Double(selectedView.properties.progress ?? 0.5) * 100 },
              set: { newValue in update { $0.progress = Float(newValue / 100) } }
            ),
            range: 0...100,
            format: "%.0f%%"
          )
          InspectorToggleRow("Indeterminate", isOn: boolBinding(\.isIndeterminate))
        }
        if type.isContainer {
          InspectorNumberRow(label: "Spacing", value: intBinding(\.spacing, default: 4), range: 0...100)
        }
        if type == .outlineView {
          InspectorNumberRow(label: "Row Height", value: intBinding(\.rowHeight, default: 18), range: 12...48)
          InspectorNumberRow(label: "Indent Width", value: intBinding(\.indentWidth, default: 20), range: 0...100)
          InspectorToggleRow("Show Border", isOn: boolBinding(\.showsBorder))
          selectionModeRow
        }
        if type == .columnListView {
          InspectorToggleRow("Show Headers", isOn: boolBinding(\.showsHeaders))
          InspectorToggleRow("Show Border", isOn: boolBinding(\.showsBorder))
          InspectorToggleRow("Hierarchical", isOn: boolBinding(\.isHierarchical))
          InspectorNumberRow(label: "Row Height", value: intBinding(\.rowHeight, default: 18), range: 12...48)
          selectionModeRow
          columnsEditor
        }
        if type == .tabView {
          InspectorNumberRow(
            label: "Selected Tab",
            value: intBinding(\.selectedIndex, default: 0),
            range: 0...12
          )
        }
        if type == .datePicker {
          InspectorNumberRow(label: "Year", value: intBinding(\.year, default: 2026), range: 1904...2100)
          InspectorNumberRow(label: "Month", value: intBinding(\.month, default: 1), range: 1...12)
          InspectorNumberRow(label: "Day", value: intBinding(\.day, default: 1), range: 1...31)
        }

        if let onBindingChanged, let onActionChanged {
          Divider()
          connections(onBindingChanged: onBindingChanged, onActionChanged: onActionChanged)
        }
      }
    }
  }

  private var selectionModeRow: some View {
    InspectorPickerRow(
      "Selection",
      selection: selectedView.properties.selectionMode ?? 1,
      options: [0, 1, 2],
      title: { ["None", "Single", "Multiple"][$0] },
      onChange: { mode in update { $0.selectionMode = mode } }
    )
  }

  // MARK: - Binding / Action

  @ViewBuilder
  private func connections(
    onBindingChanged: @escaping (String?) -> Void,
    onActionChanged: @escaping (String?) -> Void
  ) -> some View {
    let bindingTitles = Dictionary(
      (bindings ?? []).map { ($0.id, "\($0.id) (\($0.type.rawValue))") },
      uniquingKeysWith: { first, _ in first }
    )
    InspectorPickerRow(
      "Binding",
      selection: selectedView.bindingId ?? "",
      options: [""] + (bindings ?? []).map(\.id),
      title: { $0.isEmpty ? "None" : bindingTitles[$0] ?? $0 },
      onChange: { onBindingChanged($0.isEmpty ? nil : $0) }
    )

    let sortedActions = (actions ?? []).sorted {
      // Namespaced actions first (alphabetical), root-level app actions last.
      switch ($0.reducerNamespace, $1.reducerNamespace) {
      case (nil, nil): $0.id < $1.id
      case (nil, _): false
      case (_, nil): true
      case let (a?, b?): a == b ? $0.id < $1.id : a < b
      }
    }
    let actionTitles = Dictionary(
      sortedActions.map { action in
        (action.id, action.reducerNamespace.map { "\($0) › \(action.id)" } ?? action.id)
      },
      uniquingKeysWith: { first, _ in first }
    )
    InspectorPickerRow(
      "Action",
      selection: selectedView.actionId ?? "",
      options: [""] + sortedActions.map(\.id),
      title: { $0.isEmpty ? "None" : actionTitles[$0] ?? $0 },
      onChange: { onActionChanged($0.isEmpty ? nil : $0) }
    )
  }

  // MARK: - Columns

  @ViewBuilder
  private var columnsEditor: some View {
    let columns = selectedView.properties.columns ?? []

    SubsectionHeader("Columns (\(columns.count))") {
      InspectorPlusButton {
        update {
          var cols = $0.columns ?? []
          cols.append(ColumnDefinition(id: "col\(cols.count + 1)", title: "", width: 100, alignment: 0))
          $0.columns = cols
        }
      }
    }
    .padding(.top, 4)

    ForEach(Array(columns.enumerated()), id: \.offset) { index, column in
      let isExpanded = expandedColumns.contains(index)

      Button {
        withAnimation(.snappy(duration: 0.2)) {
          if isExpanded { expandedColumns.remove(index) } else { expandedColumns.insert(index) }
        }
      } label: {
        HStack(spacing: 6) {
          Image(systemName: "chevron.right")
            .font(.system(size: 8, weight: .semibold))  // swiftlint:disable:this hardcoded_font
            .foregroundStyle(ds.colors.textSecondary)
            .rotationEffect(.degrees(isExpanded ? 90 : 0))
          Text(column.id.isEmpty ? "Column \(index + 1)" : column.id)
            .font(ds.typography.caption)
            .foregroundStyle(ds.colors.textPrimary)
          Spacer()
        }
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)

      if isExpanded {
        columnInspector(index: index, column: column)
          .padding(.leading, 14)
          .padding(.bottom, 4)
      }
    }
  }

  private func columnInspector(index: Int, column: ColumnDefinition) -> some View {
    InspectorGroup {
      TextFieldRow(label: "ID", value: columnBinding(index, \.id, default: ""))
      TextFieldRow(label: "Title", value: columnBinding(index, \.title, default: ""))
      TextFieldRow(label: "Sample Text", value: columnBinding(index, \.sampleText, default: ""))
      InspectorNumberRow(label: "Width", value: columnBinding(index, \.width, default: 100), range: 16...500)
      InspectorNumberRow(
        label: "Flex Grow",
        value: Binding(
          get: { Int(column.flexGrow ?? 0) },
          set: { newValue in updateColumn(index) { $0.flexGrow = newValue > 0 ? Float(newValue) : nil } }
        ),
        range: 0...10
      )
      InspectorPickerRow(
        "Alignment",
        selection: column.alignment,
        options: [0, 1, 2],
        title: { ["Left", "Center", "Right"][$0] },
        onChange: { value in updateColumn(index) { $0.alignment = value } }
      )
      InspectorPickerRow(
        "Cell Type",
        selection: column.prototypeViewId.map { CellTypeSelection.custom(viewId: $0) } ?? .builtin(column.cellType),
        options: CellType.allCases.map { CellTypeSelection.builtin($0) }
          + prototypeViews.map { .custom(viewId: $0.id) },
        title: { selection in
          switch selection {
          case .builtin(let cellType): cellType.displayName
          case .custom(let viewId): prototypeViews.first { $0.id == viewId }?.name ?? viewId
          }
        },
        onChange: { selection in
          updateColumn(index) {
            switch selection {
            case .builtin(let cellType):
              $0.cellType = cellType
              $0.prototypeViewId = nil
            case .custom(let viewId):
              $0.prototypeViewId = viewId
              $0.cellType = .empty
            }
          }
        }
      )
      if column.cellType == .text && column.prototypeViewId == nil {
        InspectorToggleRow("Editable", isOn: columnBinding(index, \.isEditable, default: false))
      }
      InspectorButton("Remove column", icon: "trash", role: .destructive) {
        expandedColumns.remove(index)
        update {
          var cols = $0.columns ?? []
          guard index < cols.count else { return }
          cols.remove(at: index)
          $0.columns = cols
        }
      }
    }
  }

  // MARK: - Bindings

  private func update(_ change: (inout ViewProperties) -> Void) {
    var props = selectedView.properties
    change(&props)
    onPropertiesChanged(props)
  }

  private func updateColumn(_ index: Int, _ change: (inout ColumnDefinition) -> Void) {
    update {
      var cols = $0.columns ?? []
      guard index < cols.count else { return }
      change(&cols[index])
      $0.columns = cols
    }
  }

  private func stringBinding(_ keyPath: WritableKeyPath<ViewProperties, String?>) -> Binding<String> {
    Binding(
      get: { selectedView.properties[keyPath: keyPath] ?? "" },
      set: { newValue in update { $0[keyPath: keyPath] = newValue.isEmpty ? nil : newValue } }
    )
  }

  private func boolBinding(_ keyPath: WritableKeyPath<ViewProperties, Bool?>) -> Binding<Bool> {
    Binding(
      get: { selectedView.properties[keyPath: keyPath] ?? false },
      set: { newValue in update { $0[keyPath: keyPath] = newValue } }
    )
  }

  private func intBinding(_ keyPath: WritableKeyPath<ViewProperties, Int?>, default defaultValue: Int) -> Binding<Int> {
    Binding(
      get: { selectedView.properties[keyPath: keyPath] ?? defaultValue },
      set: { newValue in update { $0[keyPath: keyPath] = newValue } }
    )
  }

  private func columnBinding<T>(
    _ index: Int,
    _ keyPath: WritableKeyPath<ColumnDefinition, T>,
    default defaultValue: T
  ) -> Binding<T> {
    Binding(
      get: {
        guard let cols = selectedView.properties.columns, index < cols.count else { return defaultValue }
        return cols[index][keyPath: keyPath]
      },
      set: { newValue in updateColumn(index) { $0[keyPath: keyPath] = newValue } }
    )
  }
}

// MARK: - Previews

// Panel previews use a small sample document and the real reducer.

#Preview("Panel · App") { panelPreview(.app) }
#Preview("Panel · Menu Bar") { panelPreview(.menuBar) }
#Preview("Panel · Apple Menu") { panelPreview(.menu(id: "appleMenu")) }
#Preview("Panel · File Menu") { panelPreview(.menu(id: "file")) }
#Preview("Panel · Menu Item") { panelPreview(.menuItem(menuId: "file", itemId: "save")) }
#Preview("Panel · Separator") { panelPreview(.menuItem(menuId: "file", itemId: "fileSeparator")) }
#Preview("Panel · Window") { panelPreview(.window(id: "main")) }
#Preview("Panel · Button") { panelPreview(.view(windowId: "main", viewId: "addButton")) }
#Preview("Panel · Column List") { panelPreview(.view(windowId: "main", viewId: "notesList")) }
#Preview("Panel · Prototype Views") { panelPreview(.prototypeViews) }
#Preview("Panel · Prototype View") { panelPreview(.prototypeView(id: "noteCell")) }
#Preview("Panel · API") { panelPreview(.api) }

@MainActor
private func panelPreview(_ selection: DocumentSelection) -> some View {
  InspectorPanel(
    store: Store(initialState: PreviewDocument.state(selection: selection)) { BeigeFeature() }
  )
  .frame(width: 260, height: 720)
}

#Preview("Properties · Text") {
  viewPropertiesPreview(PreviewDocument.titleText)
}

#Preview("Properties · Progress Bar") {
  viewPropertiesPreview(
    ViewDefinition(
      id: "progress", type: .progressBar, name: "Sync Progress",
      properties: ViewProperties(progress: 0.35)
    )
  )
}

#Preview("Properties · Text Editor") {
  viewPropertiesPreview(
    ViewDefinition(
      id: "body", type: .textEditor, name: "Note Body",
      properties: ViewProperties(readOnly: false, showsBorder: true)
    )
  )
}

#Preview("Properties · Outline") {
  viewPropertiesPreview(
    ViewDefinition(
      id: "outline", type: .outlineView, name: "Folders",
      properties: ViewProperties(showsBorder: true, rowHeight: 18, indentWidth: 16, selectionMode: 1)
    )
  )
}

#Preview("Properties · Column List") {
  viewPropertiesPreview(PreviewDocument.notesList)
}

#Preview("Properties · Prototype (no connections)") {
  @Previewable @State var view = PreviewDocument.noteCell
  ViewPropertyInspector(
    selectedView: view,
    heading: "Prototype View",
    bindings: nil,
    actions: nil,
    prototypeViews: [view],
    onRename: { view.name = $0 },
    onPropertiesChanged: { view.properties = $0 },
    onBindingChanged: nil,
    onActionChanged: nil
  )
  .inspectorPreview()
}

@MainActor
private func viewPropertiesPreview(_ view: ViewDefinition) -> some View {
  ViewPropertyInspectorPreview(view: view)
}

/// Holds the edited view so every control in the preview responds.
private struct ViewPropertyInspectorPreview: View {
  @State var view: ViewDefinition

  var body: some View {
    ViewPropertyInspector(
      selectedView: view,
      heading: "View",
      bindings: PreviewDocument.bindings,
      actions: PreviewDocument.actions,
      prototypeViews: [PreviewDocument.noteCell],
      onRename: { view.name = $0 },
      onPropertiesChanged: { view.properties = $0 },
      onBindingChanged: { view.bindingId = $0 },
      onActionChanged: { view.actionId = $0 }
    )
    .inspectorPreview()
  }
}

/// A small notes app: menus, one window, a prototype cell, bindings and actions.
private enum PreviewDocument {
  static let bindings = [
    BindingDefinition(id: "title", type: .text, description: "Window title", cppStateField: "title"),
    BindingDefinition(id: "notes", type: .arrayController, description: "All notes", cppStateField: "notes"),
    BindingDefinition(id: "isSyncing", type: .boolean, cppStateField: "isSyncing"),
  ]

  static let actions = [
    ActionDefinition(id: "addNote", description: "Adds an empty note", cppTypeName: "AddNote"),
    ActionDefinition(id: "deleteNote", cppTypeName: "DeleteNote", reducerNamespace: "Notes"),
    ActionDefinition(id: "selectNote", cppTypeName: "SelectNote", reducerNamespace: "Notes"),
    ActionDefinition(id: "showAbout", cppTypeName: "ShowAbout"),
  ]

  static let titleText = ViewDefinition(
    id: "title", type: .text, name: "Title",
    properties: ViewProperties(title: "My Notes", bold: true, fontSize: 14),
    bindingId: "title"
  )

  static let addButton = ViewDefinition(
    id: "addButton", type: .button, name: "Add Button",
    layout: YogaLayout(width: .points(80)),
    properties: ViewProperties(title: "Add Note", isDefault: true, buttonStyle: .pushButton),
    actionId: "addNote"
  )

  static let notesList = ViewDefinition(
    id: "notesList", type: .columnListView, name: "Notes List",
    layout: YogaLayout(flexGrow: 1),
    properties: ViewProperties(
      showsBorder: true,
      rowHeight: 20,
      columns: [
        ColumnDefinition(id: "done", title: "", width: 20, alignment: 1, cellType: .checkbox),
        ColumnDefinition(id: "title", title: "Title", width: 160, cellType: .text, isEditable: true, sampleText: "Groceries", flexGrow: 1),
        ColumnDefinition(id: "preview", title: "Preview", width: 120, prototypeViewId: "noteCell"),
      ],
      selectionMode: 2,
      isHierarchical: false,
      showsHeaders: true
    ),
    bindingId: "notes",
    actionId: "selectNote"
  )

  static let noteCell = ViewDefinition(
    id: "noteCell", type: .vStack, name: "Note Cell",
    layout: YogaLayout(paddingTop: .points(2), paddingBottom: .points(2), paddingLeft: .points(4), paddingRight: .points(4)),
    properties: ViewProperties(spacing: 2),
    children: [
      ViewDefinition(type: .text, name: "Note Title", properties: ViewProperties(title: "Groceries", bold: true)),
      ViewDefinition(type: .text, name: "Note Date", properties: ViewProperties(title: "Today", fontSize: 9)),
    ]
  )

  static let mainWindow = WindowDefinition(
    id: "main", title: "Notes", width: 480, height: 320,
    views: [
      ViewDefinition(
        id: "root", type: .vStack, name: "Root",
        layout: YogaLayout(paddingTop: .points(12), paddingBottom: .points(12), paddingLeft: .points(12), paddingRight: .points(12)),
        properties: ViewProperties(spacing: 8),
        children: [
          ViewDefinition(
            id: "header", type: .hStack, name: "Header",
            layout: YogaLayout(justifyContent: .spaceBetween, alignItems: .center),
            children: [titleText, addButton]
          ),
          notesList,
        ]
      )
    ]
  )

  static let menus: IdentifiedArrayOf<MenuDefinition> = [
    .appleMenu(aboutTitle: "About Notes…"),
    MenuDefinition(
      id: "file", title: "File",
      items: [
        MenuItem(id: "new", title: "New Note", shortcut: "N", actionId: "addNote"),
        MenuItem(id: "save", title: "Save", shortcut: "S", actionId: "saveNote", enabled: false),
        MenuItem(id: "fileSeparator", title: "-", isSeparator: true),
        MenuItem(id: "quit", title: "Quit", shortcut: "Q", actionId: "quit"),
      ]
    ),
    MenuDefinition(
      id: "view", title: "View",
      items: [MenuItem(id: "showDone", title: "Show Completed", hasCheckMark: true)]
    ),
  ]

  static func state(selection: DocumentSelection) -> BeigeFeature.State {
    BeigeFeature.State(
      appInfo: AppInfo(name: "Notes", creator: "NOTE", preferredMemory: 4 << 20, minimumMemory: 2 << 20),
      menuEditor: MenuEditorFeature.State(menus: menus),
      windows: [mainWindow],
      prototypeViews: [noteCell],
      actions: actions,
      bindings: bindings,
      selection: selection
    )
  }
}

// MARK: - Source File

/// Where a source file is and whether completion is ready for it.
struct SourceFileInspector: View {
  let store: StoreOf<BeigeFeature>
  let path: String
  @Environment(\.design) var ds

  var body: some View {
    let folder = store.documentDirURL
    let file = folder?.appendingPathComponent(path)
    VStack(alignment: .leading, spacing: 14) {
      InspectorSection("File") {
        InspectorGroup {
          InspectorRow(label: "Name", value: (path as NSString).lastPathComponent)
          InspectorRow(label: "Folder", value: (path as NSString).deletingLastPathComponent.isEmpty ? "Project" : (path as NSString).deletingLastPathComponent)
          if let file, let size = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize {
            InspectorRow(label: "Size", value: ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file))
          }
        }
        if let file {
          InspectorButton("Show in Finder", icon: "folder") {
            NSWorkspace.shared.activateFileViewerSelecting([file])
          }
        }
      }
      if let folder {
        Divider()
        InspectorSection("Completion") {
          Text(completionStatus(folder))
            .font(ds.typography.caption)
            .foregroundStyle(ds.colors.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
          InspectorButton("Rebuild Index", icon: "arrow.clockwise") {
            SourceIndex.shared.refresh(project: folder, usesSDK: store.usesInstalledSDK)
          }
        }
      }
    }
  }

  private func completionStatus(_ folder: URL) -> String {
    switch SourceIndex.shared.status[folder.standardizedFileURL] {
    case .ready: "clangd is reading this project with its own compile settings. Suggestions appear as you type, or press Escape."
    case .preparing: "Configuring the project for clangd…"
    case .failed(let message): message
    case .idle, nil: "Starts when a file is opened."
    }
  }
}
