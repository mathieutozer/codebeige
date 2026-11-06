import BeigeEnvironment
import ComposableArchitecture
import Foundation
import Observation

/// Beige Link updates on real Macs: which Macs are behind this Code Beige's
/// Beige Link, and where an update in progress has got to. The Devices
/// window's status bar and inspector, and Workspace Setup, all read this.
@MainActor @Observable
public final class LinkUpdates {
  public static let shared = LinkUpdates()

  /// The Beige Link version this Code Beige builds, from the SDK.
  public private(set) var latest: Int? = ToolUpdates.linkVersion()
  private(set) var phases: [String: LinkUpdatePhase] = [:]

  public func phase(for deviceID: String) -> LinkUpdatePhase? { phases[deviceID] }

  public func refreshLatest() { latest = ToolUpdates.linkVersion() }

  /// Whether the Mac's Beige Link, as it last reported, is older than this Code Beige's.
  public func isBehind(_ device: RealDevice) -> Bool {
    guard device.transport == .link, let version = device.linkVersion, let latest else { return false }
    return version < latest
  }

  public func isUpdating(_ deviceID: String) -> Bool {
    switch phases[deviceID] {
    case .building, .sending, .swapping: true
    default: false
    }
  }

  public var isUpdating: Bool {
    phases.values.contains { phase in
      switch phase {
      case .building, .sending, .swapping: true
      default: false
      }
    }
  }

  /// Updates the Mac's Beige Link, reporting each phase. A finished update
  /// shows for a few seconds; a failed one until the next attempt.
  @discardableResult
  public func update(_ device: RealDevice) async -> Bool {
    if case .some(.building) = phases[device.id] { return false }
    phases[device.id] = .building
    let id = device.id
    do {
      let version = try await LinkUpdater.update(device) { phase in
        await MainActor.run { LinkUpdates.shared.phases[id] = phase }
      }
      phases[id] = .updated(version: version)
      WorkspaceHealth.notifyChanged()
      Task {
        try? await Task.sleep(for: .seconds(5))
        if case .some(.updated) = phases[id] { phases[id] = nil }
      }
      return true
    } catch {
      phases[id] = .failed(error.localizedDescription)
      return false
    }
  }

  /// Beige Link Macs that last reported an older version than this Code Beige's.
  public func outdated() -> [RealDevice] {
    @Shared(.devices) var devices
    return devices.realDevices.filter(isBehind)
  }
}
