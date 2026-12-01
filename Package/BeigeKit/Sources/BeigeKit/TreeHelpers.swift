import BeigeModels
import Foundation

// MARK: - View Tree Search

/// Find a view by ID in a recursive tree.
func findView(id: String, in views: [ViewDefinition]) -> ViewDefinition? {
  for view in views {
    if view.id == id { return view }
    if let found = findView(id: id, in: view.children) { return found }
  }
  return nil
}

// MARK: - View Tree Mutation

/// Mutate a view by ID in-place within a recursive tree (plain array).
func mutateView(
  id: String,
  in views: inout [ViewDefinition],
  transform: (inout ViewDefinition) -> Void
) {
  for index in views.indices {
    if views[index].id == id {
      transform(&views[index])
      return
    }
    mutateView(id: id, in: &views[index].children, transform: transform)
  }
}

// MARK: - View Tree Removal

/// Remove a view by ID from a recursive tree (plain array).
func removeView(id: String, from views: inout [ViewDefinition]) {
  if let index = views.firstIndex(where: { $0.id == id }) {
    views.remove(at: index)
    return
  }
  for index in views.indices {
    removeView(id: id, from: &views[index].children)
  }
}

// MARK: - View Tree Extraction

/// Remove and return a view by ID from a recursive tree.
func extractView(id: String, from views: inout [ViewDefinition]) -> ViewDefinition? {
  if let index = views.firstIndex(where: { $0.id == id }) {
    return views.remove(at: index)
  }
  for index in views.indices {
    if let found = extractView(id: id, from: &views[index].children) {
      return found
    }
  }
  return nil
}

// MARK: - View Tree Duplication

/// Deep-copy a view definition, assigning fresh UUIDs to the copy and all descendants.
func deepCopyView(_ view: ViewDefinition) -> ViewDefinition {
  ViewDefinition(
    id: UUID().uuidString,
    type: view.type,
    name: view.name,
    layout: view.layout,
    properties: view.properties,
    bindingId: view.bindingId,
    actionId: view.actionId,
    children: view.children.map { deepCopyView($0) }
  )
}

/// Insert a view as a sibling immediately after the view with the given ID.
/// Returns true if the insertion was performed.
@discardableResult
func insertAfterView(
  id: String,
  clone: ViewDefinition,
  in views: inout [ViewDefinition]
) -> Bool {
  if let index = views.firstIndex(where: { $0.id == id }) {
    views.insert(clone, at: index + 1)
    return true
  }
  for index in views.indices {
    if insertAfterView(id: id, clone: clone, in: &views[index].children) {
      return true
    }
  }
  return false
}

/// Find the window ID that contains a given view ID.
func findWindowId(
  for viewId: String,
  in windows: some Collection<WindowDefinition>
) -> String? {
  for window in windows {
    if findView(id: viewId, in: window.views) != nil {
      return window.id
    }
  }
  return nil
}

// MARK: - View Tree Remapping

/// Clear any `prototypeViewId` references pointing to the given view ID.
/// Resets affected columns to text cell type.
func clearPrototypeReferences(
  to deletedViewId: String,
  in views: inout [ViewDefinition]
) {
  for index in views.indices {
    if var columns = views[index].properties.columns {
      var changed = false
      for colIndex in columns.indices {
        if columns[colIndex].prototypeViewId == deletedViewId {
          columns[colIndex].prototypeViewId = nil
          columns[colIndex].cellType = .text
          changed = true
        }
      }
      if changed {
        views[index].properties.columns = columns
      }
    }
    clearPrototypeReferences(to: deletedViewId, in: &views[index].children)
  }
}

/// Remap actionIds across all views in a tree using a dictionary of old→new IDs.
func remapActionIds(
  _ mapping: [String: String],
  in views: inout [ViewDefinition]
) {
  for index in views.indices {
    if let actionId = views[index].actionId, let newId = mapping[actionId] {
      views[index].actionId = newId
    }
    remapActionIds(mapping, in: &views[index].children)
  }
}

/// Remap bindingIds across all views in a tree using a dictionary of old→new IDs.
func remapBindingIds(
  _ mapping: [String: String],
  in views: inout [ViewDefinition]
) {
  for index in views.indices {
    if let bindingId = views[index].bindingId, let newId = mapping[bindingId] {
      views[index].bindingId = newId
    }
    remapBindingIds(mapping, in: &views[index].children)
  }
}

// MARK: - Unique View Names

/// Every view name in the document: its windows' views and the prototype
/// views, at every depth.
func allViewNames(windows: [WindowDefinition], prototypes: [ViewDefinition]) -> Set<String> {
  var names = Set<String>()
  func visit(_ view: ViewDefinition) {
    names.insert(view.name)
    view.children.forEach(visit)
  }
  windows.forEach { $0.views.forEach(visit) }
  prototypes.forEach(visit)
  return names
}

/// A view name no other view in the document has: `base` when it's free,
/// otherwise `base 2`, `base 3`… (counting on from a number `base` already
/// ends in, so a copy of "Save 2" is "Save 3"). The generated wiring finds a
/// connected view by its name, so names must not repeat.
func uniqueViewName(_ base: String, in windows: [WindowDefinition], prototypes: [ViewDefinition]) -> String {
  uniqueViewName(base, taken: allViewNames(windows: windows, prototypes: prototypes))
}

func uniqueViewName(_ base: String, taken: Set<String>) -> String {
  guard taken.contains(base) else { return base }
  var stem = base
  var number = 2
  if let space = base.lastIndex(of: " "), let n = Int(base[base.index(after: space)...]), n >= 2 {
    stem = String(base[..<space])
    number = n + 1
  }
  while taken.contains("\(stem) \(number)") { number += 1 }
  return "\(stem) \(number)"
}

/// Rename a copied view tree so every view in it has a name not in `taken`,
/// adding each new name to `taken`.
func renameUniquely(_ view: inout ViewDefinition, taken: inout Set<String>) {
  view.name = uniqueViewName(view.name, taken: taken)
  taken.insert(view.name)
  for index in view.children.indices {
    renameUniquely(&view.children[index], taken: &taken)
  }
}

extension BeigeFeature.State {
  /// Every view name in the document (windows and prototype views).
  var allViewNames: [String] {
    Array(BeigeKit.allViewNames(windows: Array(windows), prototypes: Array(prototypeViews)))
  }

  /// A name for a new view that no other view in the document has.
  func newViewName(for type: ViewType) -> String {
    uniqueViewName(type.displayName, in: Array(windows), prototypes: Array(prototypeViews))
  }
}
