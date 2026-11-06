import SwiftUI

/// Settings › Updates: this version, a manual check, automatic checks, and betas.
public struct UpdatesSettingsPane: View {
  @Bindable var updates: AppUpdates

  public init(updates: AppUpdates) {
    self.updates = updates
  }

  public var body: some View {
    SettingsForm {
      SettingsSection(nil, footnote: updates.isAvailable ? nil : "This build doesn't update itself: it's a development build.") {
        SettingRow(AboutInfo.version(), detail: lastChecked) {
          Button("Check Now") { updates.checkNow() }
            .disabled(!updates.canCheck)
        }
        SettingRow("Check for updates automatically", detail: "\(AppBrand.name) looks once a day and asks before installing.") {
          Toggle("Check for updates automatically", isOn: $updates.automaticallyChecks)
            .labelsHidden()
            .toggleStyle(.switch)
            .disabled(!updates.isAvailable)
        }
      }
      SettingsSection("Betas", footnote: "A beta can have rough edges. Turning this off doesn't go back to an older version; you'll get the next release instead.") {
        SettingRow("Get beta versions", detail: "Try what's coming before it's released to everyone.") {
          Toggle("Get beta versions", isOn: $updates.wantsBetas)
            .labelsHidden()
            .toggleStyle(.switch)
            .disabled(!updates.isAvailable)
        }
      }
    }
  }

  private var lastChecked: String? {
    guard updates.isAvailable else { return nil }
    guard let date = updates.lastCheck else { return "Not checked yet" }
    return "Last checked \(date.formatted(.relative(presentation: .named)))"
  }
}

@MainActor
private final class PreviewUpdateEngine: UpdateEngine {
  var isEnabled = true
  var canCheckForUpdates = true
  var automaticallyChecksForUpdates = true
  var lastUpdateCheckDate: Date? = Date().addingTimeInterval(-3 * 3600)
  func checkForUpdates() {}
}

#Preview("Updates") {
  let updates = AppUpdates(defaults: UserDefaults(suiteName: "preview-updates")!)
  updates.engine = PreviewUpdateEngine()
  return UpdatesSettingsPane(updates: updates).frame(width: 520, height: 360)
}

#Preview("Updates · development build") {
  UpdatesSettingsPane(updates: AppUpdates(defaults: UserDefaults(suiteName: "preview-updates-dev")!))
    .frame(width: 520, height: 360)
}
