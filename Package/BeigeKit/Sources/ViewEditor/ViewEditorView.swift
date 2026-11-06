import ClassicRendering
import ComposableArchitecture
import BeigeModels
import DesignSystem
import Omnibox
import SwiftUI

/// Main view for the view hierarchy editor.
///
/// Layout: HSplitView with outline sidebar (left) + canvas preview (right).
public struct ViewEditorView: View {
  @Bindable var store: StoreOf<ViewEditorFeature>
  @Environment(\.design) var ds

  public init(store: StoreOf<ViewEditorFeature>) {
    self.store = store
  }

  public var body: some View {
    HSplitView {
      sidebar
        .frame(minWidth: 180, maxWidth: 250)

      canvas
        .frame(minWidth: 300)
    }
    .omnibox(store: store.scope(state: \.omnibox, action: \.omnibox))
  }

  // MARK: - Sidebar

  private var sidebar: some View {
    VStack(spacing: 0) {
      ViewHierarchyOutlineView(
        views: Array(store.views),
        selectedViewId: store.selectedViewId,
        onSelectionChanged: { id in
          store.send(.selectView(id))
        },
        onRenamed: { id, name in
          store.send(.renameView(id: id, name: name))
        },
        onMoved: { id, parentId, index in
          store.send(.moveView(id: id, newParentId: parentId, index: index))
        }
      )

      Divider()

      HStack {
        Button {
          store.send(.showOmnibox)
        } label: {
          Image(systemName: "plus")
        }
        .buttonStyle(.borderless)
        .keyboardShortcut("k", modifiers: .command)

        Button {
          if let id = store.selectedViewId {
            store.send(.deleteView(id))
          }
        } label: {
          Image(systemName: "minus")
        }
        .buttonStyle(.borderless)
        .disabled(store.selectedViewId == nil)

        Spacer()
      }
      .padding(ds.spacing.sm)
    }
  }

  // MARK: - Canvas

  @ViewBuilder
  private var canvas: some View {
    if store.views.isEmpty {
      emptyCanvas
    } else {
      ClassicCanvasView(views: Array(store.views))
    }
  }

  private var emptyCanvas: some View {
    VStack(spacing: ds.spacing.md) {
      Spacer()

      Image(systemName: "rectangle.dashed")
        .font(.system(size: 48))
        .foregroundStyle(ds.colors.textTertiary)

      Text("Press \u{2318}K to insert components")
        .font(ds.typography.headline)
        .foregroundStyle(ds.colors.textSecondary)

      Text("Use the OmniBox to add view components to the hierarchy")
        .font(ds.typography.caption)
        .foregroundStyle(ds.colors.textTertiary)

      Spacer()
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background(ds.colors.backgroundSecondary)
  }
}
