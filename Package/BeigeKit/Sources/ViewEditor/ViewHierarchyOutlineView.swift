import AppKit
import BeigeModels
import SwiftUI

// MARK: - Tree Data Structure

/// A node in the view tree for the outline view.
final class ViewTreeNode {
  let viewDef: ViewDefinition
  var children: [ViewTreeNode] = []
  weak var parent: ViewTreeNode?

  init(viewDef: ViewDefinition) {
    self.viewDef = viewDef
  }
}

/// Build a tree from view definitions (recursive children).
func buildViewTree(from views: [ViewDefinition]) -> [ViewTreeNode] {
  views.map { buildNode(from: $0) }
}

private func buildNode(from view: ViewDefinition) -> ViewTreeNode {
  let node = ViewTreeNode(viewDef: view)
  for child in view.children {
    let childNode = buildNode(from: child)
    childNode.parent = node
    node.children.append(childNode)
  }
  return node
}

// MARK: - Non-Interactive Hosting View

/// NSHostingView subclass that passes clicks through to the NSOutlineView.
final class NonInteractiveHostingView<Content: View>: NSHostingView<Content> {
  override func hitTest(_ point: NSPoint) -> NSView? {
    nil
  }
}

// MARK: - Custom Outline View

/// NSOutlineView subclass that intercepts Return key for inline rename.
final class ViewHierarchyNSOutlineView: NSOutlineView {
  var onReturnKey: (() -> Void)?
  var onClickDuringEdit: (() -> Void)?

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
}

// MARK: - NSViewControllerRepresentable

/// SwiftUI bridge to NSOutlineView for hierarchical view display.
struct ViewHierarchyOutlineView: NSViewControllerRepresentable {
  let views: [ViewDefinition]
  let selectedViewId: String?
  let onSelectionChanged: (_ viewId: String?) -> Void
  let onRenamed: (_ viewId: String, _ name: String) -> Void
  let onMoved: (_ viewId: String, _ newParentId: String?, _ index: Int) -> Void

  func makeNSViewController(context: Context) -> ViewHierarchyOutlineViewController {
    let vc = ViewHierarchyOutlineViewController()
    vc.coordinator = context.coordinator
    return vc
  }

  func updateNSViewController(_ vc: ViewHierarchyOutlineViewController, context: Context) {
    let coordinator = context.coordinator
    coordinator.selectedViewId = selectedViewId
    coordinator.onSelectionChanged = onSelectionChanged
    coordinator.onRenamed = onRenamed
    coordinator.onMoved = onMoved
    coordinator.rootNodes = buildViewTree(from: views)

    guard coordinator.editingItemId == nil else { return }

    coordinator.isUpdatingFromSwiftUI = true
    defer { coordinator.isUpdatingFromSwiftUI = false }

    vc.outlineView?.reloadData()
    vc.outlineView?.expandItem(nil, expandChildren: true)

    // Restore selection
    if let outlineView = vc.outlineView {
      if let selectedId = selectedViewId {
        for row in 0..<outlineView.numberOfRows {
          if let node = outlineView.item(atRow: row) as? ViewTreeNode,
            node.viewDef.id == selectedId
          {
            outlineView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            break
          }
        }
      } else {
        outlineView.deselectAll(nil)
      }
    }
  }

  func makeCoordinator() -> ViewHierarchyOutlineCoordinator {
    ViewHierarchyOutlineCoordinator()
  }
}

// MARK: - View Controller

final class ViewHierarchyOutlineViewController: NSViewController {
  var outlineView: NSOutlineView?
  var coordinator: ViewHierarchyOutlineCoordinator?

  override func loadView() {
    let scrollView = NSScrollView()
    scrollView.hasVerticalScroller = true
    scrollView.autohidesScrollers = true

    let outline = ViewHierarchyNSOutlineView()
    outline.headerView = nil
    outline.style = .sourceList
    outline.rowHeight = 24
    outline.indentationPerLevel = 16
    outline.allowsMultipleSelection = false

    let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("view"))
    column.title = "Views"
    outline.addTableColumn(column)
    outline.outlineTableColumn = column

    outline.delegate = coordinator
    outline.dataSource = coordinator

    // Drag and drop
    outline.registerForDraggedTypes([.string])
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
    outlineView?.doubleAction = #selector(ViewHierarchyOutlineCoordinator.handleDoubleClick(_:))

    (outlineView as? ViewHierarchyNSOutlineView)?.onReturnKey = { [weak self] in
      self?.coordinator?.startEditingSelectedRow()
    }

    (outlineView as? ViewHierarchyNSOutlineView)?.onClickDuringEdit = { [weak self] in
      self?.coordinator?.commitCurrentEditIfNeeded()
    }
  }
}

// MARK: - Coordinator

@MainActor
final class ViewHierarchyOutlineCoordinator: NSObject,
  NSOutlineViewDelegate, NSOutlineViewDataSource, NSTextFieldDelegate
{
  weak var outlineView: NSOutlineView?

  var rootNodes: [ViewTreeNode] = []
  var selectedViewId: String?
  var isUpdatingFromSwiftUI = false
  var onSelectionChanged: ((_ viewId: String?) -> Void)?
  var onRenamed: ((_ viewId: String, _ name: String) -> Void)?
  var onMoved: ((_ viewId: String, _ newParentId: String?, _ index: Int) -> Void)?

  // Editing state
  var editingItemId: String?
  var isRefocusingTextField = false
  weak var activeTextField: NSTextField?

  // MARK: - Inline Editing

  @objc func handleDoubleClick(_ sender: Any?) {
    guard let outlineView else { return }
    let clickedRow = outlineView.clickedRow
    guard clickedRow >= 0,
      let node = outlineView.item(atRow: clickedRow) as? ViewTreeNode
    else { return }
    beginEditing(node: node, row: clickedRow)
  }

  func startEditingSelectedRow() {
    guard let outlineView else { return }
    let selectedRow = outlineView.selectedRow
    guard selectedRow >= 0,
      let node = outlineView.item(atRow: selectedRow) as? ViewTreeNode
    else { return }
    guard editingItemId == nil else { return }
    beginEditing(node: node, row: selectedRow)
  }

  private func beginEditing(node: ViewTreeNode, row: Int) {
    guard let outlineView else { return }
    editingItemId = node.viewDef.id
    outlineView.reloadData(
      forRowIndexes: IndexSet(integer: row),
      columnIndexes: IndexSet(integer: 0)
    )
  }

  func commitCurrentEditIfNeeded() {
    guard let itemId = editingItemId, let tf = activeTextField else { return }
    let newName = tf.stringValue.trimmingCharacters(in: .whitespaces)
    if !newName.isEmpty {
      onRenamed?(itemId, newName)
    }
    endEditingAndReload(itemId: itemId)
  }

  // MARK: - Data Source

  func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
    if item == nil { return rootNodes.count }
    return (item as? ViewTreeNode)?.children.count ?? 0
  }

  func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
    if item == nil { return rootNodes[index] }
    return (item as! ViewTreeNode).children[index]  // swiftlint:disable:this force_cast
  }

  func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
    (item as? ViewTreeNode)?.children.isEmpty == false
  }

  // MARK: - Delegate

  func outlineView(
    _ outlineView: NSOutlineView,
    viewFor tableColumn: NSTableColumn?,
    item: Any
  ) -> NSView? {
    guard let node = item as? ViewTreeNode else { return nil }
    let isEditing = editingItemId == node.viewDef.id

    if isEditing {
      return makeEditableCellView(node: node, outlineView: outlineView)
    } else {
      return makeViewCellView(viewDef: node.viewDef)
    }
  }

  private func makeViewCellView(viewDef: ViewDefinition) -> NSView {
    let cellView = NSTableCellView()
    cellView.identifier = NSUserInterfaceItemIdentifier("viewCell")

    let hostView = NonInteractiveHostingView(
      rootView: ViewCellView(viewDef: viewDef)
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
    node: ViewTreeNode, outlineView: NSOutlineView
  ) -> NSView {
    let cellView = NSTableCellView()
    cellView.identifier = NSUserInterfaceItemIdentifier("editableViewCell")

    let textField = NSTextField()
    textField.stringValue = node.viewDef.name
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

  func outlineView(_ outlineView: NSOutlineView, shouldSelectItem item: Any) -> Bool {
    true
  }

  func outlineViewSelectionDidChange(_ notification: Notification) {
    guard !isUpdatingFromSwiftUI else { return }
    guard let outlineView = notification.object as? NSOutlineView else { return }

    let selectedRow = outlineView.selectedRow
    if selectedRow >= 0,
      let node = outlineView.item(atRow: selectedRow) as? ViewTreeNode
    {
      onSelectionChanged?(node.viewDef.id)
    } else {
      onSelectionChanged?(nil)
    }
  }

  // MARK: - Drag and Drop

  func outlineView(
    _ outlineView: NSOutlineView,
    pasteboardWriterForItem item: Any
  ) -> (any NSPasteboardWriting)? {
    guard let node = item as? ViewTreeNode else { return nil }
    let pbItem = NSPasteboardItem()
    pbItem.setString("view:\(node.viewDef.id)", forType: .string)
    return pbItem
  }

  func outlineView(
    _ outlineView: NSOutlineView,
    validateDrop info: any NSDraggingInfo,
    proposedItem item: Any?,
    proposedChildIndex index: Int
  ) -> NSDragOperation {
    guard let pasteboardItem = info.draggingPasteboard.pasteboardItems?.first,
      let draggedStr = pasteboardItem.string(forType: .string),
      draggedStr.hasPrefix("view:")
    else { return [] }

    // Allow drop on containers or at root level
    if let targetNode = item as? ViewTreeNode {
      return targetNode.viewDef.type.isContainer ? .move : []
    }
    // Root level drop
    return .move
  }

  func outlineView(
    _ outlineView: NSOutlineView,
    acceptDrop info: any NSDraggingInfo,
    item: Any?,
    childIndex index: Int
  ) -> Bool {
    guard let pasteboardItem = info.draggingPasteboard.pasteboardItems?.first,
      let draggedStr = pasteboardItem.string(forType: .string),
      draggedStr.hasPrefix("view:")
    else { return false }

    let draggedId = String(draggedStr.dropFirst("view:".count))
    let newParentId = (item as? ViewTreeNode)?.viewDef.id
    let insertIndex = max(0, index)

    onMoved?(draggedId, newParentId, insertIndex)
    return true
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

  private func endEditingAndReload(itemId: String) {
    editingItemId = nil
    activeTextField = nil
    guard let outlineView else { return }
    for row in 0..<outlineView.numberOfRows {
      if let node = outlineView.item(atRow: row) as? ViewTreeNode,
        node.viewDef.id == itemId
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
        onRenamed?(itemId, newName)
      }
      endEditingAndReload(itemId: itemId)
      return true
    }

    return false
  }
}

// MARK: - View Cell

/// SwiftUI cell showing ViewType icon + name.
struct ViewCellView: View {
  let viewDef: ViewDefinition

  var body: some View {
    HStack(spacing: 4) {
      Image(systemName: viewDef.type.systemImage)
        .font(.caption2)  // swiftlint:disable:this hardcoded_font
        .frame(width: 16, height: 16)
        .foregroundStyle(.secondary)

      Text(viewDef.name)
        .lineLimit(1)
        .truncationMode(.tail)

      Spacer()

      if !viewDef.children.isEmpty {
        Text("\(viewDef.children.count)")
          .font(.caption2)  // swiftlint:disable:this hardcoded_font
          .foregroundStyle(.tertiary)
      }
    }
    .font(.caption)  // swiftlint:disable:this hardcoded_font
    .padding(.horizontal, 4)
    .frame(height: 22)
  }
}
