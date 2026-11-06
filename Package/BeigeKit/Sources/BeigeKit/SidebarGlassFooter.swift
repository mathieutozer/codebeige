import DesignSystem
import SwiftUI

/// Glass footer under the document outline: a round **+** menu and a capsule
/// filter field with a scope menu and (placeholder) recent/changed toggles.
struct SidebarGlassFooter: View {
  @Binding var filterText: String
  @Binding var scope: OutlineScope
  let onNewWindow: () -> Void
  let onNewMenu: () -> Void
  let onNewQuery: () -> Void
  var onNewIcon: () -> Void = {}
  let onInsertComponent: () -> Void

  @Environment(\.design) var ds
  @FocusState private var filterFocused: Bool
  @State private var showsRecent = false
  @State private var showsChanged = false

  var body: some View {
    GlassEffectContainer(spacing: 8) {
      HStack(spacing: 8) {
        addMenu
        filterField
      }
    }
    .padding(.horizontal, 10)
    .padding(.top, 6)
    .padding(.bottom, 10)
  }

  private var addMenu: some View {
    Menu {
      Button("New Window", systemImage: "macwindow", action: onNewWindow)
      Button("New Menu", systemImage: "menubar.rectangle", action: onNewMenu)
      Button("New Query", systemImage: "globe", action: onNewQuery)
      Button("New Icon…", systemImage: "photo.on.rectangle", action: onNewIcon)
      Divider()
      Button("Insert Component…", systemImage: "plus.square", action: onInsertComponent)
    } label: {
      Image(systemName: "plus")
        .font(.system(size: 14, weight: .medium))  // swiftlint:disable:this hardcoded_font
        .foregroundStyle(ds.colors.textPrimary)
        .frame(width: 32, height: 32)
        .contentShape(Circle())
    }
    .menuStyle(.button)
    .buttonStyle(.plain)
    .menuIndicator(.hidden)
    .fixedSize()
    .glassEffect(.regular.interactive(), in: .circle)
    .help("Add")
  }

  private var filterField: some View {
    HStack(spacing: 6) {
      Menu {
        Picker("Show", selection: $scope) {
          ForEach(OutlineScope.allCases) { scope in
            Label(scope.rawValue, systemImage: scope.systemImage).tag(scope)
          }
        }
        .pickerStyle(.inline)
      } label: {
        HStack(spacing: 1) {
          Image(systemName: scope == .all
            ? "line.3.horizontal.decrease.circle"
            : "line.3.horizontal.decrease.circle.fill")
            .font(.system(size: 13))  // swiftlint:disable:this hardcoded_font
            .foregroundStyle(scope == .all ? ds.colors.textSecondary : ds.colors.accent)
          Image(systemName: "chevron.down")
            .font(.system(size: 7, weight: .bold))  // swiftlint:disable:this hardcoded_font
            .foregroundStyle(ds.colors.textSecondary)
        }
        .contentShape(Rectangle())
      }
      .menuStyle(.button)
      .buttonStyle(.plain)
      .menuIndicator(.hidden)
      .fixedSize()
      .help("Filter by section")

      TextField("Filter", text: $filterText)
        .textFieldStyle(.plain)
        .font(.system(size: 13))  // swiftlint:disable:this hardcoded_font
        .focused($filterFocused)
        .onExitCommand { filterText = "" }

      if !filterText.isEmpty {
        Button {
          filterText = ""
        } label: {
          Image(systemName: "xmark.circle.fill")
            .foregroundStyle(ds.colors.textTertiary)
        }
        .buttonStyle(.plain)
        .help("Clear Filter")
      }

      // Placeholders until Code Beige tracks recently edited and changed items.
      toggle("clock", isOn: $showsRecent, help: "Show Only Recent Items")
      toggle("plusminus.circle", isOn: $showsChanged, help: "Show Only Changed Items")
    }
    .padding(.horizontal, 10)
    .frame(height: 32)
    .glassEffect(.regular.interactive(), in: .capsule)
    .overlay {
      Capsule()
        .strokeBorder(filterFocused ? ds.colors.accent : .clear, lineWidth: 1.5)
    }
  }

  private func toggle(_ symbol: String, isOn: Binding<Bool>, help: String) -> some View {
    Button {
      isOn.wrappedValue.toggle()
    } label: {
      Image(systemName: symbol)
        .font(.system(size: 13))  // swiftlint:disable:this hardcoded_font
        .foregroundStyle(isOn.wrappedValue ? ds.colors.accent : ds.colors.textSecondary)
    }
    .buttonStyle(.plain)
    .help(help)
  }
}
