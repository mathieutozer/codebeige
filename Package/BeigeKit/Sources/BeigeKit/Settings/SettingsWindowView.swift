import SwiftUI

/// Code Beige › Settings… (⌘,): a sidebar of panes and the selected pane, in the System
/// Settings style. The title bar names the pane.
public struct SettingsWindowView: View {
  @AppStorage(SettingsPane.storageKey) private var storedPane = SettingsPane.supporter.rawValue
  private let supporter: Supporter
  private let updates: AppUpdates

  public init(supporter: Supporter = .shared, updates: AppUpdates = .shared) {
    self.supporter = supporter
    self.updates = updates
  }

  private var selection: SettingsPane { SettingsPane.resolve(storedPane) }

  public var body: some View {
    NavigationSplitView(columnVisibility: .constant(.doubleColumn)) {
      List(selection: Binding(get: { selection }, set: { if let pane = $0 { storedPane = pane.rawValue } })) {
        ForEach(SettingsPane.allCases) { pane in
          SettingsSidebarLabel(title: pane.title, symbol: pane.symbol, tint: pane.tint)
            .tag(pane)
        }
      }
      .listStyle(.sidebar)
      .toolbar(removing: .sidebarToggle)
      .navigationSplitViewColumnWidth(min: 180, ideal: 200, max: 240)
    } detail: {
      NavigationStack {
        detail
          .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
          .navigationTitle(selection.title)
          .keepsWindowToolbar()
      }
    }
    .navigationSplitViewStyle(.balanced)
    .unifiedWindowToolbar()
    .frame(minWidth: 720, minHeight: 480)
  }

  @ViewBuilder private var detail: some View {
    switch selection {
    case .supporter: SupporterSettingsPane(supporter: supporter)
    case .updates: UpdatesSettingsPane(updates: updates)
    }
  }
}

#Preview {
  SettingsWindowView(supporter: Supporter(unlocksEverything: false))
}
