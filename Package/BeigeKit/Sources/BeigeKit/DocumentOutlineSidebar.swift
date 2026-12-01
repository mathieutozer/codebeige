import AppKit
import ComposableArchitecture
import BeigeModels
import DesignSystem
import SwiftUI
import ViewEditor

// MARK: - Tree Data Model

/// Items that can appear in the document outline.
enum OutlineItem {
  case app
  case menuBar
  case menu(MenuDefinition)
  case menuItem(MenuItem, menuId: String)
  case api
  case apiOperation(GraphQLOperation)
  case prototypeViews
  case prototypeView(ViewDefinition)
  case window(WindowDefinition)
  case view(ViewDefinition, windowId: String)
  case sources
  case sourceFolder(String)
  case sourceFile(String)
  case icons
  case icon(IconDefinition)
  /// The Store and its rows. `editable` is false when the app's own C++
  /// declares the schema: the rows are shown, but not renamed or deleted.
  case store(stateTypeName: String)
  case storeGroup(StoreGroup)
  case storeStateField(BindingDefinition, editable: Bool)
  case storeAction(ActionDefinition, editable: Bool)
  case storeBuiltin(BuiltinAction)

  var id: String {
    switch self {
    case .app: "##app"
    case .menuBar: "##menuBar"
    case .menu(let m): "menu:\(m.id)"
    case .menuItem(let item, _): "menuItem:\(item.id)"
    case .api: "##api"
    case .apiOperation(let op): "apiOp:\(op.id)"
    case .prototypeViews: "##prototypeViews"
    case .prototypeView(let v): "proto:\(v.id)"
    case .window(let w): "window:\(w.id)"
    case .view(let v, _): "view:\(v.id)"
    case .sources: "##sources"
    case .sourceFolder(let path): "folder:\(path)"
    case .sourceFile(let path): "file:\(path)"
    case .icons: "##icons"
    case .icon(let icon): "icon:\(icon.id)"
    case .store: "##store"
    case .storeGroup(let group): "##store.\(group.rawValue)"
    case .storeStateField(let binding, _): "state:\(binding.id)"
    case .storeAction(let action, _): "action:\(action.id)"
    case .storeBuiltin(let builtin): "builtin:\(builtin.rawValue)"
    }
  }

  var documentSelection: DocumentSelection {
    switch self {
    case .app: .app
    case .menuBar: .menuBar
    case .menu(let m): .menu(id: m.id)
    case .menuItem(let item, let menuId): .menuItem(menuId: menuId, itemId: item.id)
    case .api: .api
    case .apiOperation(let op): .apiOperation(id: op.id)
    case .prototypeViews: .prototypeViews
    case .prototypeView(let v): .prototypeView(id: v.id)
    case .window(let w): .window(id: w.id)
    case .view(let v, let windowId): .view(windowId: windowId, viewId: v.id)
    case .sources, .sourceFolder: .sources
    case .sourceFile(let path): .sourceFile(path: path)
    case .icons: .icons
    case .icon(let icon): .icon(id: icon.id)
    case .store: .store
    case .storeGroup(let group): .storeGroup(group)
    case .storeStateField(let binding, _): .storeStateField(id: binding.id)
    case .storeAction(let action, _): .storeAction(id: action.id)
    case .storeBuiltin(let builtin): .storeBuiltin(builtin)
    }
  }
}

extension OutlineItem {
  var displayInfo: (name: String, iconName: String) {
    switch self {
    case .app:
      ("App", "app.dashed")
    case .menuBar:
      ("Menu Bar", "menubar.rectangle")
    case .menu(let m):
      m.menuType == .apple ? ("Apple", "apple.logo") : (m.title, "filemenu.and.selection")
    case .menuItem(let item, _):
      item.isSeparator ? ("Separator", "minus") : (item.title, "text.alignleft")
    case .api:
      ("API", "globe")
    case .apiOperation(let op):
      (op.name, op.systemImage)
    case .prototypeViews:
      ("Prototype Views", "rectangle.on.rectangle")
    case .prototypeView(let v):
      (v.name, v.type.systemImage)
    case .window(let w):
      (w.title, "macwindow")
    case .view(let v, _):
      (v.name, v.type.systemImage)
    case .sources:
      ("Sources", "curlybraces")
    case .sourceFolder(let path):
      ((path as NSString).lastPathComponent, "folder")
    case .sourceFile(let path):
      ((path as NSString).lastPathComponent, path.hasSuffix(".r") ? "doc.text" : "chevron.left.forwardslash.chevron.right")
    case .icons:
      ("Icons", "photo.on.rectangle")
    case .icon(let icon):
      (icon.name, icon.fileType == "APPL" ? "app.dashed" : "photo")
    case .store:
      ("Store", "cube")
    case .storeGroup(.state):
      ("State", "tray.full")
    case .storeGroup(.actions):
      ("Actions", "bolt")
    case .storeGroup(.builtins):
      ("Built-in", "gearshape")
    case .storeStateField(let binding, _):
      (binding.id, binding.type.systemImage)
    case .storeAction(let action, _):
      (action.id, "bolt.fill")
    case .storeBuiltin(let builtin):
      (builtin.displayName, builtin == .quit ? "power" : "xmark.square")
    }
  }

  /// A short note at the end of the row: the state type beside the Store,
  /// a field's type, an action's payload.
  var trailingNote: String? {
    switch self {
    case .store(let stateTypeName): stateTypeName
    case .storeStateField(let binding, _): binding.type.rawValue
    case .storeAction(let action, _):
      action.cppFields.isEmpty ? nil : action.cppFields.map(\.cppType).joined(separator: ", ")
    default: nil
    }
  }

  /// Windows, views, prototype views, standard menus and non-separator items.
  var isRenamable: Bool {
    switch self {
    case .window, .view, .prototypeView, .icon: true
    case .storeStateField(_, let editable), .storeAction(_, let editable): editable
    case .menu(let m): m.menuType != .apple
    case .menuItem(let item, _): !item.isSeparator
    default: false
    }
  }
}

/// A node in the document outline tree.
final class OutlineTreeNode {
  let item: OutlineItem
  var children: [OutlineTreeNode] = []
  weak var parent: OutlineTreeNode?

  init(item: OutlineItem) {
    self.item = item
  }
}

/// Build the outline tree from windows, prototype views, and optional GraphQL config.
func buildOutlineTree(
  from windows: [WindowDefinition],
  menus: [MenuDefinition] = [],
  prototypeViews: [ViewDefinition] = [],
  graphql: GraphQLConfig? = nil,
  generatesResources: Bool = true,
  sourceFiles: [String] = [],
  icons: [IconDefinition] = [],
  bindings: [BindingDefinition] = [],
  actions: [ActionDefinition] = [],
  stateTypeName: String = "AppState",
  storeEditable: Bool = true
) -> [OutlineTreeNode] {
  var nodes: [OutlineTreeNode] = []

  // Fixed nodes
  nodes.append(OutlineTreeNode(item: .app))
  // An app with its own Rez files has only its sources for Code Beige to edit.
  guard generatesResources else { return nodes + sourceNodes(sourceFiles) }

  // Menu bar with its menus and their items
  let menuBarNode = OutlineTreeNode(item: .menuBar)
  for menu in menus {
    let menuNode = OutlineTreeNode(item: .menu(menu))
    menuNode.parent = menuBarNode
    for item in menu.items {
      let itemNode = OutlineTreeNode(item: .menuItem(item, menuId: menu.id))
      itemNode.parent = menuNode
      menuNode.children.append(itemNode)
    }
    menuBarNode.children.append(menuNode)
  }
  nodes.append(menuBarNode)

  // API node with operation children (always shown)
  let apiNode = OutlineTreeNode(item: .api)
  if let graphql {
    for operation in graphql.operations {
      let opNode = OutlineTreeNode(item: .apiOperation(operation))
      opNode.parent = apiNode
      apiNode.children.append(opNode)
    }
  }
  nodes.append(apiNode)

  // The Store: the app's state and actions, where connections end
  nodes.append(
    buildStoreNode(bindings: bindings, actions: actions, stateTypeName: stateTypeName, editable: storeEditable))

  // Icons the build writes into the app's resources
  let iconsNode = OutlineTreeNode(item: .icons)
  for icon in icons {
    let iconNode = OutlineTreeNode(item: .icon(icon))
    iconNode.parent = iconsNode
    iconsNode.children.append(iconNode)
  }
  nodes.append(iconsNode)

  // Prototype views section
  if !prototypeViews.isEmpty {
    let protoNode = OutlineTreeNode(item: .prototypeViews)
    for view in prototypeViews {
      let viewNode = OutlineTreeNode(item: .prototypeView(view))
      viewNode.parent = protoNode
      protoNode.children.append(viewNode)
    }
    nodes.append(protoNode)
  }

  // Windows with their view hierarchies
  for window in windows {
    let windowNode = OutlineTreeNode(item: .window(window))
    for view in window.views {
      let viewNode = buildViewNode(from: view, windowId: window.id)
      viewNode.parent = windowNode
      windowNode.children.append(viewNode)
    }
    nodes.append(windowNode)
  }

  return nodes + sourceNodes(sourceFiles)
}

/// The project's source files as a folder tree under Sources.
func sourceNodes(_ paths: [String]) -> [OutlineTreeNode] {
  guard !paths.isEmpty else { return [] }
  let root = OutlineTreeNode(item: .sources)
  var folders: [String: OutlineTreeNode] = ["": root]
  func folder(_ path: String) -> OutlineTreeNode {
    if let node = folders[path] { return node }
    let parent = folder((path as NSString).deletingLastPathComponent)
    let node = OutlineTreeNode(item: .sourceFolder(path))
    node.parent = parent
    parent.children.append(node)
    folders[path] = node
    return node
  }
  for path in paths {
    let parent = folder((path as NSString).deletingLastPathComponent)
    let node = OutlineTreeNode(item: .sourceFile(path))
    node.parent = parent
    parent.children.append(node)
  }
  // Folders first, then files, each in Finder order.
  func order(_ node: OutlineTreeNode) {
    node.children.sort { first, second in
      let firstIsFolder = { if case .sourceFolder = first.item { true } else { false } }()
      let secondIsFolder = { if case .sourceFolder = second.item { true } else { false } }()
      if firstIsFolder != secondIsFolder { return firstIsFolder }
      return first.item.displayInfo.name.localizedStandardCompare(second.item.displayInfo.name) == .orderedAscending
    }
    node.children.forEach(order)
  }
  order(root)
  return [root]
}

/// Which top-level sections the outline shows.
enum OutlineScope: String, CaseIterable, Identifiable {
  case all = "All"
  case windows = "Windows & Views"
  case menus = "Menus"
  case api = "API"
  case icons = "Icons"

  var id: String { rawValue }

  var systemImage: String {
    switch self {
    case .all: "square.stack.3d.up"
    case .windows: "macwindow"
    case .menus: "menubar.rectangle"
    case .api: "globe"
    case .icons: "photo.on.rectangle"
    }
  }

  func includes(_ item: OutlineItem) -> Bool {
    switch (self, item) {
    case (.all, _): true
    case (.windows, .window), (.windows, .prototypeViews), (.windows, .store): true
    case (.menus, .menuBar): true
    case (.api, .api): true
    case (.icons, .icons): true
    default: false
    }
  }
}

/// Keeps top-level sections in `scope`, then rows whose name contains
/// `text` along with their ancestors.
func filterOutlineTree(_ nodes: [OutlineTreeNode], scope: OutlineScope, text: String) -> [OutlineTreeNode] {
  let query = text.trimmingCharacters(in: .whitespaces)
  let scoped = nodes.filter { scope.includes($0.item) }
  guard !query.isEmpty else { return scoped }

  func prune(_ node: OutlineTreeNode) -> Bool {
    node.children = node.children.filter(prune)
    return !node.children.isEmpty
      || node.item.displayInfo.name.localizedCaseInsensitiveContains(query)
  }
  return scoped.filter(prune)
}

/// The nodes from a root down to the node with `id`, inclusive; empty
/// when no node has it.
func outlinePath(to id: String, in nodes: [OutlineTreeNode]) -> [OutlineTreeNode] {
  for node in nodes {
    if node.item.id == id { return [node] }
    let below = outlinePath(to: id, in: node.children)
    if !below.isEmpty { return [node] + below }
  }
  return []
}

private func buildStoreNode(
  bindings: [BindingDefinition], actions: [ActionDefinition], stateTypeName: String, editable: Bool
) -> OutlineTreeNode {
  let store = OutlineTreeNode(item: .store(stateTypeName: stateTypeName))
  func group(_ group: StoreGroup, _ rows: [OutlineItem]) {
    let node = OutlineTreeNode(item: .storeGroup(group))
    node.parent = store
    for row in rows {
      let child = OutlineTreeNode(item: row)
      child.parent = node
      node.children.append(child)
    }
    store.children.append(node)
  }
  group(.state, bindings.map { .storeStateField($0, editable: editable) })
  group(.actions, actions.map { .storeAction($0, editable: editable) })
  group(.builtins, BuiltinAction.allCases.map { .storeBuiltin($0) })
  return store
}

private func buildViewNode(from view: ViewDefinition, windowId: String) -> OutlineTreeNode {
  let node = OutlineTreeNode(item: .view(view, windowId: windowId))
  for child in view.children {
    let childNode = buildViewNode(from: child, windowId: windowId)
    childNode.parent = node
    node.children.append(childNode)
  }
  return node
}

// MARK: - NSHostingView Passthrough

/// NSHostingView subclass that passes all clicks through to the outline view.
final class OutlineHostingView<Content: View>: NSHostingView<Content> {
  override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

// MARK: - Custom NSOutlineView

/// NSOutlineView subclass that intercepts Return for inline rename and provides context menus.
final class DocumentNSOutlineView: NSOutlineView {
  /// A connection noodle left the outline: it's over nothing to connect.
  override func draggingExited(_ sender: (any NSDraggingInfo)?) {
    super.draggingExited(sender)
    NoodleOverlay.shared.setOverTarget(false)
  }

  var onReturnKey: (() -> Void)?
  var onClickDuringEdit: (() -> Void)?
  var contextMenuProvider: ((_ item: Any) -> NSMenu?)?

  override func keyDown(with event: NSEvent) {
    if event.keyCode == 36 {
      onReturnKey?()
    } else {
      super.keyDown(with: event)
    }
  }

  override func mouseDown(with event: NSEvent) {
    onClickDuringEdit?()
    super.mouseDown(with: event)
  }

  override func menu(for event: NSEvent) -> NSMenu? {
    let point = convert(event.locationInWindow, from: nil)
    let row = self.row(at: point)
    guard row >= 0, let item = self.item(atRow: row) else {
      return super.menu(for: event)
    }
    // Select the right-clicked row
    selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
    return contextMenuProvider?(item) ?? super.menu(for: event)
  }
}

// MARK: - SwiftUI Bridge

/// NSViewControllerRepresentable wrapping an NSOutlineView for the document outline.
///
/// Supports multi-selection, drag-and-drop reordering (views within and between windows,
/// window reordering), and inline rename via double-click.
struct DocumentOutlineSidebar: NSViewControllerRepresentable {
  let windows: [WindowDefinition]
  let menus: [MenuDefinition]
  let prototypeViews: [ViewDefinition]
  let graphqlConfig: GraphQLConfig?
  var generatesResources = true
  var sourceFiles: [String] = []
  var icons: [IconDefinition] = []
  var bindings: [BindingDefinition] = []
  var actions: [ActionDefinition] = []
  var stateTypeName = "AppState"
  /// False when the app's own C++ declares the schema.
  var storeEditable = true
  /// Start renaming the selected row (a Store item just made).
  var renamingStoreItem = false
  var onStoreRenameStarted: (() -> Void)?
  var onDeclare: ((_ group: StoreGroup) -> Void)?
  /// A row to tint: the Store end of the connection the pointer is over.
  var highlightedNodeId: String?
  /// What a connection dropped on a row offers (see `connectionChoices`).
  var connectionChoices: ((ConnectionDragPayload, DocumentSelection) -> [ConnectionChoice])?
  var onConnectionChoice: ((ConnectionChoice) -> Void)?
  let selection: DocumentSelection?
  var scope: OutlineScope = .all
  var filterText = ""
  /// The document's path, for the folders collapsed when it was last open. Nil until it's saved.
  var document: String?
  let onSelectionChanged: (_ selection: DocumentSelection?) -> Void
  let onRenamed: (_ selection: DocumentSelection, _ name: String) -> Void
  let onMoved:
    (
      _ viewId: String, _ sourceWindowId: String,
      _ targetWindowId: String, _ newParentId: String?, _ index: Int
    ) -> Void
  let onWindowReordered: (_ windowId: String, _ index: Int) -> Void
  let onDeleteRequested: (_ selection: DocumentSelection) -> Void
  var onAddOperation: ((_ type: GraphQLOperation.OperationType) -> Void)?

  func makeNSViewController(context: Context) -> OutlineViewController {
    let vc = OutlineViewController()
    vc.coordinator = context.coordinator
    return vc
  }

  func updateNSViewController(_ vc: OutlineViewController, context: Context) {
    let coordinator = context.coordinator
    coordinator.selection = selection
    coordinator.onSelectionChanged = onSelectionChanged
    coordinator.onRenamed = onRenamed
    coordinator.onMoved = onMoved
    coordinator.onWindowReordered = onWindowReordered
    coordinator.onDeleteRequested = onDeleteRequested
    coordinator.onAddOperation = onAddOperation
    coordinator.onDeclare = onDeclare
    coordinator.connectionChoices = connectionChoices
    coordinator.onConnectionChoice = onConnectionChoice
    coordinator.storeEditable = storeEditable
    let nodes = filterOutlineTree(
      buildOutlineTree(
        from: windows, menus: menus, prototypeViews: prototypeViews, graphql: graphqlConfig,
        generatesResources: generatesResources,
        sourceFiles: sourceFiles,
        icons: icons,
        bindings: bindings,
        actions: actions,
        stateTypeName: stateTypeName,
        storeEditable: storeEditable
      ),
      scope: scope,
      text: filterText
    )
    let signature = outlineSignature(nodes)
    if let document, coordinator.open(document: document) {
      coordinator.signature = []  // Reload, with the document's remembered folders collapsed.
    }

    guard coordinator.editingItemId == nil, let outlineView = vc.outlineView else {
      coordinator.rootNodes = nodes
      return
    }

    coordinator.isUpdatingFromSwiftUI = true
    defer { coordinator.isUpdatingFromSwiftUI = false }

    // Reload only when what the rows show has changed, keeping the scroll
    // position and the folders the user collapsed.
    if signature != coordinator.signature {
      coordinator.rootNodes = nodes
      coordinator.signature = signature
      let clipView = (vc.view as? NSScrollView)?.contentView
      let origin = clipView?.bounds.origin
      outlineView.reloadData()
      coordinator.expand(nodes)
      if let clipView, let origin {
        clipView.scroll(to: origin)
        (vc.view as? NSScrollView)?.reflectScrolledClipView(clipView)
      }
    }

    // Restore selection
    if let sel = selection {
      let targetId = selectionToNodeId(sel)
      // A selection inside a collapsed group (a Store item just made, say):
      // open its ancestors so its row exists to select.
      // (The outline shows coordinator.rootNodes: this tree's nodes after a
      // reload, the earlier ones when nothing changed.)
      let path = outlinePath(to: targetId, in: coordinator.rootNodes)
      if let target = path.last, outlineView.row(forItem: target) < 0 {
        for ancestor in path.dropLast() {
          outlineView.expandItem(ancestor)
        }
      }
      for row in 0..<outlineView.numberOfRows {
        if let node = outlineView.item(atRow: row) as? OutlineTreeNode,
          node.item.id == targetId
        {
          if outlineView.selectedRow != row {
            outlineView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            outlineView.scrollRowToVisible(row)
          }
          break
        }
      }
    } else {
      outlineView.deselectAll(nil)
    }

    // The Store end of a connection the pointer is over in the inspector.
    for row in 0..<outlineView.numberOfRows {
      guard let node = outlineView.item(atRow: row) as? OutlineTreeNode,
        let rowView = outlineView.rowView(atRow: row, makeIfNecessary: false)
      else { continue }
      let tint: NSColor =
        node.item.id == highlightedNodeId ? NSColor.systemBlue.withAlphaComponent(0.18) : .clear
      if rowView.backgroundColor != tint { rowView.backgroundColor = tint }
    }

    // A Store item just made from a connection or a menu: rename it now.
    if renamingStoreItem, let onStoreRenameStarted {
      let targetId = selection.map(selectionToNodeId)
      DispatchQueue.main.async {
        // Only the new item's own row: never whatever else was selected.
        if let targetId { coordinator.startEditingSelectedRow(ifId: targetId) }
        onStoreRenameStarted()
      }
    }
  }

  /// Everything a row draws, in order, so unchanged trees skip a reload.
  private func outlineSignature(_ nodes: [OutlineTreeNode], depth: Int = 0) -> [String] {
    nodes.flatMap { node -> [String] in
      let (name, icon) = node.item.displayInfo
      var shortcut = ""
      if case .menuItem(let item, _) = node.item { shortcut = item.shortcut ?? "" }
      // An icon's row shows its pixels.
      if case .icon(let icon) = node.item { shortcut = String(icon.family.small.pixels.hashValue) }
      shortcut += node.item.trailingNote ?? ""
      return ["\(depth)|\(node.item.id)|\(name)|\(icon)|\(shortcut)"]
        + outlineSignature(node.children, depth: depth + 1)
    }
  }

  func makeCoordinator() -> OutlineCoordinator {
    OutlineCoordinator()
  }

  private func selectionToNodeId(_ sel: DocumentSelection) -> String {
    switch sel {
    case .app: "##app"
    case .menuBar: "##menuBar"
    case .menu(let id): "menu:\(id)"
    case .menuItem(_, let itemId): "menuItem:\(itemId)"
    case .api: "##api"
    case .apiOperation(let id): "apiOp:\(id)"
    case .prototypeViews: "##prototypeViews"
    case .prototypeView(let id): "proto:\(id)"
    case .window(let id): "window:\(id)"
    case .view(_, let viewId): "view:\(viewId)"
    case .sources: "##sources"
    case .sourceFile(let path): "file:\(path)"
    case .icons: "##icons"
    case .icon(let id): "icon:\(id)"
    case .store: "##store"
    case .storeGroup(let group): "##store.\(group.rawValue)"
    case .storeStateField(let id): "state:\(id)"
    case .storeAction(let id): "action:\(id)"
    case .storeBuiltin(let builtin): "builtin:\(builtin.rawValue)"
    }
  }
}

// MARK: - View Controller

final class OutlineViewController: NSViewController {
  var outlineView: NSOutlineView?
  var coordinator: OutlineCoordinator?

  override func loadView() {
    let scrollView = NSScrollView()
    scrollView.hasVerticalScroller = true
    scrollView.autohidesScrollers = true

    let outline = DocumentNSOutlineView()
    outline.headerView = nil
    outline.style = .sourceList
    outline.rowHeight = 24
    outline.indentationPerLevel = 16
    outline.allowsMultipleSelection = false

    let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("outline"))
    column.title = "Document"
    outline.addTableColumn(column)
    outline.outlineTableColumn = column

    outline.delegate = coordinator
    outline.dataSource = coordinator

    // Drag and drop
    outline.registerForDraggedTypes([.string, .codeBeigeConnection])
    outline.setDraggingSourceOperationMask(.move, forLocal: true)

    scrollView.documentView = outline
    self.outlineView = outline
    self.view = scrollView
  }

  override func viewDidLoad() {
    super.viewDidLoad()
    outlineView?.delegate = coordinator
    outlineView?.dataSource = coordinator
    coordinator?.outlineView = outlineView

    outlineView?.target = coordinator
    outlineView?.doubleAction = #selector(OutlineCoordinator.handleDoubleClick(_:))

    (outlineView as? DocumentNSOutlineView)?.onReturnKey = { [weak self] in
      self?.coordinator?.startEditingSelectedRow()
    }

    (outlineView as? DocumentNSOutlineView)?.onClickDuringEdit = { [weak self] in
      self?.coordinator?.commitCurrentEditIfNeeded()
    }

    (outlineView as? DocumentNSOutlineView)?.contextMenuProvider = { [weak self] item in
      self?.coordinator?.contextMenu(for: item)
    }
  }
}

// MARK: - Collapsed folders between openings

/// The folders collapsed in each document's outline, by the document's path. They're kept in
/// the app's defaults rather than the document, so collapsing a folder never changes the file.
/// Only the most recently changed documents are kept.
struct OutlineCollapseMemory {
  static let limit = 100
  private static let key = "documentOutlineCollapsed"
  var defaults: UserDefaults = .standard

  func collapsed(in document: String) -> Set<String>? {
    entries.first { $0["document"] as? String == document }.flatMap { ($0["collapsed"] as? [String]).map(Set.init) }
  }

  func remember(_ collapsed: Set<String>, in document: String) {
    var entries = entries.filter { $0["document"] as? String != document }
    if !collapsed.isEmpty { entries.insert(["document": document, "collapsed": collapsed.sorted()], at: 0) }
    defaults.set(Array(entries.prefix(Self.limit)), forKey: Self.key)
  }

  private var entries: [[String: Any]] { defaults.array(forKey: Self.key) as? [[String: Any]] ?? [] }
}

// MARK: - Coordinator

@MainActor
final class OutlineCoordinator: NSObject,
  NSOutlineViewDelegate, NSOutlineViewDataSource, NSTextFieldDelegate
{
  weak var outlineView: NSOutlineView?

  var rootNodes: [OutlineTreeNode] = []
  var signature: [String] = []
  /// Folders the user collapsed; everything else starts expanded.
  var collapsedIds: Set<String> = []
  /// Where the collapsed folders are kept between openings of the document.
  var memory = OutlineCollapseMemory()
  private(set) var document: String?

  /// The document's path, once it has one: the folders collapsed when it was last open start
  /// collapsed. A document saved for the first time, or as another, keeps what's collapsed now.
  /// Returns whether the document changed.
  @discardableResult
  func open(document path: String) -> Bool {
    guard path != document else { return false }
    document = path
    if let remembered = memory.collapsed(in: path) {
      collapsedIds = remembered
    } else {
      memory.remember(collapsedIds, in: path)
    }
    return true
  }
  var selection: DocumentSelection?
  var isUpdatingFromSwiftUI = false
  var onSelectionChanged: ((_ selection: DocumentSelection?) -> Void)?
  var onRenamed: ((_ selection: DocumentSelection, _ name: String) -> Void)?
  var onMoved:
    (
      (
        _ viewId: String, _ sourceWindowId: String,
        _ targetWindowId: String, _ newParentId: String?, _ index: Int
      ) -> Void
    )?
  var onWindowReordered: ((_ windowId: String, _ index: Int) -> Void)?
  var onDeleteRequested: ((_ selection: DocumentSelection) -> Void)?
  var connectionChoices: ((ConnectionDragPayload, DocumentSelection) -> [ConnectionChoice])?
  var onConnectionChoice: ((ConnectionChoice) -> Void)?
  /// The row's name when its inline rename began.
  var editingOriginalName: String?
  var onDeclare: ((_ group: StoreGroup) -> Void)?
  var storeEditable = true
  var onAddOperation: ((_ type: GraphQLOperation.OperationType) -> Void)?

  // Editing state
  var editingItemId: String?
  var isRefocusingTextField = false
  weak var activeTextField: NSTextField?

  // MARK: - Inline Editing

  @objc func handleDoubleClick(_ sender: Any?) {
    guard let outlineView else { return }
    let clickedRow = outlineView.clickedRow
    guard clickedRow >= 0,
      let node = outlineView.item(atRow: clickedRow) as? OutlineTreeNode
    else { return }
    // Only allow renaming windows, views, and prototype views
    if node.item.isRenamable {
      beginEditing(node: node, row: clickedRow)
    }
  }

  func startEditingSelectedRow(ifId requiredId: String? = nil) {
    guard let outlineView else { return }
    let selectedRow = outlineView.selectedRow
    guard selectedRow >= 0,
      let node = outlineView.item(atRow: selectedRow) as? OutlineTreeNode
    else { return }
    if let requiredId, node.item.id != requiredId { return }
    guard editingItemId == nil else { return }
    if node.item.isRenamable {
      beginEditing(node: node, row: selectedRow)
    }
  }

  private func beginEditing(node: OutlineTreeNode, row: Int) {
    guard let outlineView else { return }
    editingItemId = node.item.id
    outlineView.reloadData(
      forRowIndexes: IndexSet(integer: row),
      columnIndexes: IndexSet(integer: 0)
    )
  }

  func commitCurrentEditIfNeeded() {
    guard let itemId = editingItemId, let tf = activeTextField else { return }
    let newName = tf.stringValue.trimmingCharacters(in: .whitespaces)
    // An edit that changed nothing renames nothing.
    if !newName.isEmpty, newName != editingOriginalName {
      // Find the node's selection to pass to callback
      if let sel = findSelectionForItemId(itemId) {
        onRenamed?(sel, newName)
      }
    }
    endEditingAndReload(itemId: itemId)
  }

  private func findSelectionForItemId(_ itemId: String) -> DocumentSelection? {
    func search(nodes: [OutlineTreeNode]) -> DocumentSelection? {
      for node in nodes {
        if node.item.id == itemId { return node.item.documentSelection }
        if let found = search(nodes: node.children) { return found }
      }
      return nil
    }
    return search(nodes: rootNodes)
  }

  // MARK: - Data Source

  func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
    if item == nil { return rootNodes.count }
    return (item as? OutlineTreeNode)?.children.count ?? 0
  }

  func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
    if item == nil { return rootNodes[index] }
    return (item as! OutlineTreeNode).children[index]  // swiftlint:disable:this force_cast
  }

  func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
    (item as? OutlineTreeNode)?.children.isEmpty == false
  }

  func expand(_ nodes: [OutlineTreeNode]) {
    for node in nodes where !node.children.isEmpty && !collapsedIds.contains(node.item.id) {
      outlineView?.expandItem(node)
      expand(node.children)
    }
  }

  func outlineViewItemDidExpand(_ notification: Notification) {
    guard !isUpdatingFromSwiftUI, let node = notification.userInfo?["NSObject"] as? OutlineTreeNode else { return }
    collapsedIds.remove(node.item.id)
    if let document { memory.remember(collapsedIds, in: document) }
  }

  func outlineViewItemDidCollapse(_ notification: Notification) {
    guard !isUpdatingFromSwiftUI, let node = notification.userInfo?["NSObject"] as? OutlineTreeNode else { return }
    // Collapsing a folder collapses the folders open inside it too, after it; AppKit opens them
    // again with it, so they aren't ones the user collapsed.
    if let parent = node.parent, outlineView?.isItemExpanded(parent) == false { return }
    collapsedIds.insert(node.item.id)
    if let document { memory.remember(collapsedIds, in: document) }
  }

  // MARK: - Delegate: Cell Views

  func outlineView(
    _ outlineView: NSOutlineView,
    viewFor tableColumn: NSTableColumn?,
    item: Any
  ) -> NSView? {
    guard let node = item as? OutlineTreeNode else { return nil }
    let isEditing = editingItemId == node.item.id

    if isEditing {
      return makeEditableCellView(node: node, outlineView: outlineView)
    } else {
      return makeCellView(for: node)
    }
  }

  private func makeCellView(for node: OutlineTreeNode) -> NSView {
    let cellView = NSTableCellView()
    cellView.identifier = NSUserInterfaceItemIdentifier("outlineCell")

    let (name, iconName) = nodeDisplayInfo(node.item)
    var trailing = node.item.trailingNote
    var isSeparator = false
    if case .menuItem(let item, _) = node.item {
      isSeparator = item.isSeparator
      if let shortcut = item.shortcut, !shortcut.isEmpty { trailing = "\u{2318}\(shortcut)" }
    }
    let hostView = OutlineHostingView(
      rootView: OutlineCellContent(
        name: name, iconName: iconName, trailing: trailing, isSeparator: isSeparator, image: pixelImage(for: node.item))
    )
    hostView.translatesAutoresizingMaskIntoConstraints = false
    cellView.addSubview(hostView)
    NSLayoutConstraint.activate([
      hostView.leadingAnchor.constraint(equalTo: cellView.leadingAnchor),
      hostView.trailingAnchor.constraint(equalTo: cellView.trailingAnchor),
      hostView.topAnchor.constraint(equalTo: cellView.topAnchor),
      hostView.bottomAnchor.constraint(equalTo: cellView.bottomAnchor),
    ])

    return cellView
  }

  private func makeEditableCellView(
    node: OutlineTreeNode,
    outlineView: NSOutlineView
  ) -> NSView {
    let cellView = NSTableCellView()
    cellView.identifier = NSUserInterfaceItemIdentifier("editableCell")

    let (name, _) = nodeDisplayInfo(node.item)
    editingOriginalName = name
    let textField = NSTextField()
    textField.stringValue = name
    textField.bezelStyle = .squareBezel
    textField.isBezeled = true
    textField.drawsBackground = true
    textField.isEditable = true
    textField.isSelectable = true
    textField.delegate = self
    textField.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
    activeTextField = textField

    textField.translatesAutoresizingMaskIntoConstraints = false
    cellView.addSubview(textField)
    NSLayoutConstraint.activate([
      textField.leadingAnchor.constraint(equalTo: cellView.leadingAnchor, constant: 4),
      textField.trailingAnchor.constraint(equalTo: cellView.trailingAnchor, constant: -4),
      textField.centerYAnchor.constraint(equalTo: cellView.centerYAnchor),
    ])

    DispatchQueue.main.async { [weak textField, weak outlineView] in
      guard let tf = textField, let window = outlineView?.window else { return }
      window.makeFirstResponder(tf)
      tf.selectText(nil)
    }

    return cellView
  }

  private func nodeDisplayInfo(_ item: OutlineItem) -> (name: String, iconName: String) {
    item.displayInfo
  }


  // MARK: - Delegate: Selection

  func outlineView(_ outlineView: NSOutlineView, shouldSelectItem item: Any) -> Bool {
    true
  }

  func outlineViewSelectionDidChange(_ notification: Notification) {
    guard !isUpdatingFromSwiftUI else { return }
    guard let outlineView = notification.object as? NSOutlineView else { return }

    let selectedRow = outlineView.selectedRow
    if selectedRow >= 0,
      let node = outlineView.item(atRow: selectedRow) as? OutlineTreeNode
    {
      onSelectionChanged?(node.item.documentSelection)
    } else {
      onSelectionChanged?(nil)
    }
  }

  // MARK: - Context Menu

  func contextMenu(for item: Any) -> NSMenu? {
    guard let node = item as? OutlineTreeNode else { return nil }
    switch node.item {
    case .api:
      return makeAPIContextMenu()
    case .apiOperation(let op):
      return makeOperationContextMenu(op)
    case .prototypeView(let v):
      return makePrototypeViewContextMenu(v)
    case .store:
      return makeStoreContextMenu([.state, .actions])
    case .storeGroup(let group) where group != .builtins:
      return makeStoreContextMenu([group])
    case .storeStateField(let binding, true):
      return makeStoreDeleteMenu(.storeStateField(id: binding.id))
    case .storeAction(let action, true):
      return makeStoreDeleteMenu(.storeAction(id: action.id))
    default:
      return nil
    }
  }

  private func makeStoreContextMenu(_ groups: [StoreGroup]) -> NSMenu? {
    guard storeEditable else { return nil }
    let menu = NSMenu()
    for group in groups {
      let item = NSMenuItem(
        title: group == .state ? "New State Field" : "New Action",
        action: #selector(handleDeclare(_:)), keyEquivalent: "")
      item.target = self
      item.representedObject = group.rawValue
      menu.addItem(item)
    }
    return menu
  }

  @objc func handleDeclare(_ sender: NSMenuItem) {
    guard let raw = sender.representedObject as? String, let group = StoreGroup(rawValue: raw) else { return }
    onDeclare?(group)
  }

  private func makeStoreDeleteMenu(_ selection: DocumentSelection) -> NSMenu {
    let menu = NSMenu()
    let item = NSMenuItem(title: "Delete", action: #selector(handleStoreDelete(_:)), keyEquivalent: "")
    item.target = self
    item.representedObject = selection
    menu.addItem(item)
    return menu
  }

  @objc func handleStoreDelete(_ sender: NSMenuItem) {
    guard let selection = sender.representedObject as? DocumentSelection else { return }
    onDeleteRequested?(selection)
  }

  private func makeAPIContextMenu() -> NSMenu {
    let menu = NSMenu()
    menu.addItem(makeMenuItem("New Query", type: .query))
    menu.addItem(makeMenuItem("New Mutation", type: .mutation))
    menu.addItem(makeMenuItem("New Subscription", type: .subscription))
    menu.addItem(NSMenuItem.separator())
    menu.addItem(makeMenuItem("New Fragment", type: .fragment))
    return menu
  }

  private func makeMenuItem(
    _ title: String,
    type: GraphQLOperation.OperationType
  ) -> NSMenuItem {
    let item = NSMenuItem(
      title: title,
      action: #selector(handleAddOperation(_:)),
      keyEquivalent: ""
    )
    item.target = self
    item.representedObject = type.rawValue
    return item
  }

  @objc func handleAddOperation(_ sender: NSMenuItem) {
    guard let rawValue = sender.representedObject as? String,
      let type = GraphQLOperation.OperationType(rawValue: rawValue)
    else { return }
    onAddOperation?(type)
  }

  private func makeOperationContextMenu(_ op: GraphQLOperation) -> NSMenu {
    let menu = NSMenu()
    let deleteItem = NSMenuItem(
      title: "Delete",
      action: #selector(handleDeleteOperation(_:)),
      keyEquivalent: ""
    )
    deleteItem.target = self
    deleteItem.representedObject = op.id
    menu.addItem(deleteItem)
    return menu
  }

  @objc func handleDeleteOperation(_ sender: NSMenuItem) {
    guard let opId = sender.representedObject as? String else { return }
    onDeleteRequested?(.apiOperation(id: opId))
  }

  private func makePrototypeViewContextMenu(_ view: ViewDefinition) -> NSMenu {
    let menu = NSMenu()
    let deleteItem = NSMenuItem(
      title: "Delete",
      action: #selector(handleDeletePrototypeView(_:)),
      keyEquivalent: ""
    )
    deleteItem.target = self
    deleteItem.representedObject = view.id
    menu.addItem(deleteItem)
    return menu
  }

  @objc func handleDeletePrototypeView(_ sender: NSMenuItem) {
    guard let viewId = sender.representedObject as? String else { return }
    onDeleteRequested?(.prototypeView(id: viewId))
  }

  // MARK: - Drag and Drop

  func outlineView(
    _ outlineView: NSOutlineView,
    pasteboardWriterForItem item: Any
  ) -> (any NSPasteboardWriting)? {
    guard let node = item as? OutlineTreeNode else { return nil }
    // Only windows and views can be dragged
    switch node.item {
    case .app, .menuBar, .menu, .menuItem, .api, .apiOperation, .prototypeViews, .prototypeView,
      .sources, .sourceFolder, .sourceFile, .icons, .icon,
      .store, .storeGroup, .storeStateField, .storeAction, .storeBuiltin:
      return nil
    case .window(let w):
      let pbItem = NSPasteboardItem()
      pbItem.setString("window:\(w.id)", forType: .string)
      return pbItem
    case .view(let v, let windowId):
      let pbItem = NSPasteboardItem()
      pbItem.setString("view:\(windowId):\(v.id)", forType: .string)
      return pbItem
    }
  }

  func outlineView(
    _ outlineView: NSOutlineView,
    validateDrop info: any NSDraggingInfo,
    proposedItem item: Any?,
    proposedChildIndex index: Int
  ) -> NSDragOperation {
    // A connection noodle: it can land on a Store row that accepts it.
    if let payload = ConnectionDragPayload.from(info.draggingPasteboard) {
      guard let node = item as? OutlineTreeNode,
        let choices = connectionChoices?(payload, node.item.documentSelection), !choices.isEmpty
      else {
        NoodleOverlay.shared.setOverTarget(false)
        return []
      }
      outlineView.setDropItem(node, dropChildIndex: NSOutlineViewDropOnItemIndex)
      NoodleOverlay.shared.setOverTarget(true)
      return .link
    }

    guard let pasteboardItem = info.draggingPasteboard.pasteboardItems?.first,
      let draggedStr = pasteboardItem.string(forType: .string)
    else { return [] }

    if draggedStr.hasPrefix("window:") {
      // Windows can only reorder at root level (item == nil)
      return item == nil ? .move : []
    }

    if draggedStr.hasPrefix("view:") {
      // Views cannot drop onto App or Menu Bar
      if let targetNode = item as? OutlineTreeNode {
        switch targetNode.item {
        case .app, .menuBar, .menu, .menuItem, .api, .apiOperation, .prototypeViews, .prototypeView,
          .sources, .sourceFolder, .sourceFile, .icons, .icon,
          .store, .storeGroup, .storeStateField, .storeAction, .storeBuiltin:
          return []
        case .window:
          // Drop onto or inside a window — allowed
          return .move
        case .view(let v, _):
          // Only drop on containers
          return v.type.isContainer ? .move : []
        }
      }
      // Root level drop not allowed for views
      return []
    }

    return []
  }

  func outlineView(
    _ outlineView: NSOutlineView,
    acceptDrop info: any NSDraggingInfo,
    item: Any?,
    childIndex index: Int
  ) -> Bool {
    if let payload = ConnectionDragPayload.from(info.draggingPasteboard) {
      guard let node = item as? OutlineTreeNode,
        let choices = connectionChoices?(payload, node.item.documentSelection), !choices.isEmpty,
        let onConnectionChoice
      else { return false }
      // One choice connects; several ask, in a menu where it was dropped,
      // once the drag has ended: a menu or rename started inside the drop
      // runs in the drag's event loop and loses the keys that follow.
      let point = outlineView.convert(info.draggingLocation, from: nil)
      NoodleOverlay.shared.afterDrag {
        ConnectionMenu.popUp(choices, at: point, in: outlineView, apply: onConnectionChoice)
      }
      return true
    }

    guard let pasteboardItem = info.draggingPasteboard.pasteboardItems?.first,
      let draggedStr = pasteboardItem.string(forType: .string)
    else { return false }

    if draggedStr.hasPrefix("window:") {
      let windowId = String(draggedStr.dropFirst("window:".count))
      // Calculate target index among windows (skip App + Menu Bar fixed nodes)
      let targetIndex = max(0, index)
      onWindowReordered?(windowId, targetIndex)
      return true
    }

    if draggedStr.hasPrefix("view:") {
      let parts = draggedStr.dropFirst("view:".count).split(separator: ":", maxSplits: 1)
      guard parts.count == 2 else { return false }
      let sourceWindowId = String(parts[0])
      let viewId = String(parts[1])
      let insertIndex = max(0, index)

      if let targetNode = item as? OutlineTreeNode {
        switch targetNode.item {
        case .window(let w):
          if sourceWindowId == w.id {
            onMoved?(viewId, sourceWindowId, w.id, nil, insertIndex)
          } else {
            onMoved?(viewId, sourceWindowId, w.id, nil, insertIndex)
          }
          return true
        case .view(let v, let targetWindowId):
          onMoved?(viewId, sourceWindowId, targetWindowId, v.id, insertIndex)
          return true
        default:
          return false
        }
      }
      return false
    }

    return false
  }

  // MARK: - Text Field Delegate

  func control(_ control: NSControl, textShouldEndEditing fieldEditor: NSText) -> Bool {
    true
  }

  func controlTextDidEndEditing(_ obj: Notification) {
    guard let textField = obj.object as? NSTextField,
      editingItemId != nil
    else { return }

    guard !isRefocusingTextField else { return }

    isRefocusingTextField = true
    DispatchQueue.main.async { [weak self, weak textField] in
      defer { self?.isRefocusingTextField = false }
      guard let self, let tf = textField, self.editingItemId != nil,
        let window = self.outlineView?.window
      else { return }
      window.makeFirstResponder(tf)
    }
  }

  func control(
    _ control: NSControl,
    textView: NSTextView,
    doCommandBy commandSelector: Selector
  ) -> Bool {
    guard let textField = control as? NSTextField,
      let itemId = editingItemId
    else { return false }

    // Escape — cancel
    if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
      endEditingAndReload(itemId: itemId)
      return true
    }

    // Return — commit
    if commandSelector == #selector(NSResponder.insertNewline(_:)) {
      let newName = textField.stringValue.trimmingCharacters(in: .whitespaces)
      if !newName.isEmpty {
        if let sel = findSelectionForItemId(itemId) {
          onRenamed?(sel, newName)
        }
      }
      endEditingAndReload(itemId: itemId)
      return true
    }

    return false
  }

  private func endEditingAndReload(itemId: String) {
    editingItemId = nil
    activeTextField = nil
    guard let outlineView else { return }
    for row in 0..<outlineView.numberOfRows {
      if let node = outlineView.item(atRow: row) as? OutlineTreeNode,
        node.item.id == itemId
      {
        outlineView.reloadData(
          forRowIndexes: IndexSet(integer: row),
          columnIndexes: IndexSet(integer: 0)
        )
        outlineView.window?.makeFirstResponder(outlineView)
        break
      }
    }
  }
}

// MARK: - Cell Content View

/// SwiftUI cell showing icon + name for outline nodes.
/// An icon's row shows its small icon instead of a symbol.
private func pixelImage(for item: OutlineItem) -> CGImage? {
  guard case .icon(let icon) = item else { return nil }
  return icon.family.preview(of: .ics8).cgImage
}

private struct OutlineCellContent: View {
  let name: String
  let iconName: String
  var trailing: String?
  var isSeparator = false
  var image: CGImage?

  var body: some View {
    HStack(spacing: 4) {
      if isSeparator {
        Spacer().frame(width: 20)
        Rectangle()
          .fill(.tertiary)
          .frame(width: 60, height: 1)
      } else if let image {
        Image(decorative: image, scale: 1)
          .interpolation(.none)
          .frame(width: 16, height: 16)
        Text(name)
          .lineLimit(1)
          .truncationMode(.tail)
      } else {
        Image(systemName: iconName)
          .font(.caption2)  // swiftlint:disable:this hardcoded_font
          .frame(width: 16, height: 16)
          .foregroundStyle(.secondary)
        Text(name)
          .lineLimit(1)
          .truncationMode(.tail)
      }
      Spacer()
      if let trailing {
        Text(trailing)
          .foregroundStyle(.tertiary)
      }
    }
    .font(.caption)  // swiftlint:disable:this hardcoded_font
    .padding(.horizontal, 4)
    .frame(height: 22)
  }
}

// MARK: - Integration with BeigeView

/// Convenience wrapper that bridges the NSOutlineView sidebar with a TCA store.
struct DocumentOutlineSidebarContainer: View {
  @Bindable var store: StoreOf<BeigeFeature>
  @Environment(\.design) var ds
  @Environment(\.openWindow) private var openWindow
  @State private var filterText = ""
  @State private var scope: OutlineScope = .all

  var body: some View {
    VStack(spacing: 0) {
      NavigatorTabs(selection: $store.navigatorTab, issueCounts: store.state.issueCounts)
      switch store.navigatorTab {
      case .project: outline
      case .issues:
        IssuesNavigator(
          issues: store.state.issues,
          filterText: filterText,
          isBuilding: store.buildStatus.isActive
        ) { issue in
          switch issue.target {
          case .document(let selection): store.send(.selectionChanged(selection))
          case .source(let path, let line, _): openSource(path: path, line: line)
          case .workspaceSetup: NotificationCenter.default.post(name: WorkspaceHealth.openUpdates, object: nil)
          case .device(let id):
            openWindow(id: "devices")
            DeviceManagerStore.shared.send(.binding(.set(\.selection, .device(id))))
          case .none: store.send(.binding(.set(\.showingBuildLog, true)))
          }
        }
        .frame(maxHeight: .infinity)
      }
      footer
    }
  }

  private var outline: some View {
      DocumentOutlineSidebar(
        windows: Array(store.windows),
        menus: Array(store.menuEditor.menus),
        prototypeViews: Array(store.prototypeViews),
        graphqlConfig: store.graphqlEditor.config,
        generatesResources: store.generatesResources,
        sourceFiles: store.sourceFiles,
        icons: Array(store.iconEditor.icons),
        bindings: store.bindings,
        actions: store.actions,
        stateTypeName: store.storeStateTypeName,
        storeEditable: store.schemaOwner == .document,
        renamingStoreItem: store.renamingStoreItem,
        onStoreRenameStarted: { store.send(.storeRenameStarted) },
        onDeclare: { group in store.send(group == .state ? .declareStateField : .declareAction) },
        highlightedNodeId: store.connectionHighlight?.outlineNodeId,
        connectionChoices: { payload, selection in
          store.state.connectionChoices(for: payload, droppedOn: selection)
        },
        onConnectionChoice: { store.send($0.action) },
        selection: store.selection,
        scope: scope,
        filterText: filterText,
        document: store.documentURL?.standardizedFileURL.path,
        onSelectionChanged: { selection in
          store.send(.selectionChanged(selection))
        },
        onRenamed: { selection, name in
          switch selection {
          case .window(let id):
            store.send(.renameWindow(id: id, title: name))
          case .view(let windowId, let viewId):
            store.send(.renameView(windowId: windowId, viewId: viewId, name: name))
          case .prototypeView(let id):
            store.send(.renamePrototypeView(id: id, name: name))
          case .menu(let id):
            store.send(.menuEditor(.menuTitleChanged(menuId: id, title: name)))
          case .menuItem(let menuId, let itemId):
            store.send(.menuEditor(.menuItemTitleChanged(menuId: menuId, itemId: itemId, title: name)))
          case .icon(let id):
            store.send(.iconEditor(.iconRenamed(id, name)))
          case .storeStateField(let id):
            store.send(.renameStateField(id: id, name: name))
          case .storeAction(let id):
            store.send(.renameAction(id: id, name: name))
          default:
            break
          }
        },
        onMoved: { viewId, sourceWindowId, targetWindowId, newParentId, index in
          if sourceWindowId == targetWindowId {
            store.send(
              .moveView(
                windowId: sourceWindowId, viewId: viewId,
                newParentId: newParentId, index: index
              ))
          } else {
            store.send(
              .moveViewToWindow(
                viewId: viewId, sourceWindowId: sourceWindowId,
                targetWindowId: targetWindowId, newParentId: newParentId, index: index
              ))
          }
        },
        onWindowReordered: { windowId, index in
          store.send(.reorderWindow(id: windowId, index: index))
        },
        onDeleteRequested: { selection in
          switch selection {
          case .window(let id):
            store.send(.deleteWindow(id: id))
          case .view(let windowId, let viewId):
            store.send(.deleteView(windowId: windowId, viewId: viewId))
          case .prototypeView(let id):
            store.send(.deletePrototypeView(id: id))
          case .apiOperation(let id):
            store.send(.graphqlEditor(.deleteOperation(id: id)))
          case .icon(let id):
            store.send(.selectionChanged(.icons))
            store.send(.iconEditor(.deleteIcon(id)))
          case .storeStateField(let id):
            store.send(.deleteStateField(id: id))
          case .storeAction(let id):
            store.send(.deleteAction(id: id))
          default:
            break
          }
        },
        onAddOperation: { type in
          store.send(.graphqlEditor(.addOperation(type)))
        }
      )
  }

  private var footer: some View {
      SidebarGlassFooter(
        filterText: $filterText,
        scope: $scope,
        onNewWindow: { store.send(.addWindow) },
        onNewMenu: {
          store.send(.selectionChanged(.menuBar))
          store.send(.menuEditor(.addMenuButtonTapped))
        },
        onNewQuery: { store.send(.graphqlEditor(.addOperation(.query))) },
        onNewIcon: {
          store.send(.selectionChanged(.icons))
          store.send(.iconEditor(.newIconButtonTapped))
        },
        onInsertComponent: { store.send(.showOmnibox) }
      )
  }
}
