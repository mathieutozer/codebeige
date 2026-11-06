import BeigeEnvironment
import ComposableArchitecture
import Foundation

/// Out-of-date tools and Beige Link Macs, as workspace warnings in the
/// Issue Navigator. Never errors: builds still run.
public enum WorkspaceHealth {
  /// Posted when something they depend on changes: setup ran, a Code Beige
  /// Link Mac connected or updated.
  public static let changed = Notification.Name("CodeBeige.workspaceChanged")
  /// Asks the app to show Workspace Setup's Updates page.
  public static let openUpdates = Notification.Name("CodeBeige.openWorkspaceUpdates")

  static let group = "Workspace"
  static let symbol = "wrench.and.screwdriver"

  static func issues() -> [ProjectIssue] {
    var issues = ToolUpdates.check().map { update in
      ProjectIssue(severity: .warning, message: update.message, group: group, groupSymbol: symbol, detail: nil, target: .workspaceSetup)
    }
    if let latest = ToolUpdates.linkVersion() {
      @Shared(.devices) var devices
      for device in devices.realDevices where device.transport == .link {
        guard let version = device.linkVersion, version < latest else { continue }
        issues.append(
          ProjectIssue(
            severity: .warning, message: "\(AppBrand.linkName) \(version) on \(device.name); this \(AppBrand.name) has \(latest)",
            group: group, groupSymbol: symbol, detail: nil, target: .device(id: device.id)))
      }
    }
    return issues
  }

  public static func notifyChanged() {
    NotificationCenter.default.post(name: changed, object: nil)
  }
}
