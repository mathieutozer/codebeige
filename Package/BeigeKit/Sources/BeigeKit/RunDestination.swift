import BeigeEnvironment
import Foundation

/// Where Run sends the app. Choosing one also picks the architecture.
public enum RunDestination: Hashable, Sendable {
  /// An emulator from the Devices window (by `EmulatorMachine.id`).
  case emulator(id: String)
  /// A real Mac, over SSH or an AppleShare volume (by `RealDevice.id`).
  case device(id: String)
  /// The native live preview window.
  case livePreview
  /// Build only, for any Mac with this CPU.
  case anyMac(BuildArch)

  public static let `default` = RunDestination.emulator(id: EmulatorMachine.managedID)

  /// A stable string, for remembering the destination per project.
  public var rawValue: String {
    switch self {
    case .emulator(let id): "emulator:\(id)"
    case .device(let id): "device:\(id)"
    case .livePreview: "preview"
    case .anyMac(let arch): "any:\(arch.rawValue)"
    }
  }

  public init?(rawValue: String) {
    let parts = rawValue.split(separator: ":", maxSplits: 1).map(String.init)
    switch (parts.first, parts.count > 1 ? parts[1] : nil) {
    case ("emulator", let id?): self = .emulator(id: id)
    case ("device", let id?): self = .device(id: id)
    case ("preview", nil): self = .livePreview
    case ("any", let arch?): guard let arch = BuildArch(rawValue: arch) else { return nil }; self = .anyMac(arch)
    default: return nil
    }
  }

  // MARK: - Recents

  private static let recentsKey = "CodeBeige.recentRunDestinations"

  /// Most recently chosen first, shared by all projects.
  static var recents: [RunDestination] {
    (UserDefaults.standard.stringArray(forKey: recentsKey) ?? []).compactMap(RunDestination.init(rawValue:))
  }

  static func remember(_ destination: RunDestination) {
    let list = [destination.rawValue] + recents.map(\.rawValue).filter { $0 != destination.rawValue }
    UserDefaults.standard.set(Array(list.prefix(3)), forKey: recentsKey)
  }
}

/// Everything the destination menu shows about one destination.
struct RunDestinationOption: Identifiable, Equatable {
  enum Kind { case preview, device, emulator, build }

  let destination: RunDestination
  let kind: Kind
  let name: String
  let subtitle: String
  let symbol: String
  let architecture: BuildArch?
  let version: String
  /// Why it can't be used right now; nil when it can.
  let problem: String?

  var id: String { destination.rawValue }
}

extension RunDestinationOption {
  /// Every destination, with problems spelled out for the ones that can't run.
  static func all(
    devices: DeviceRegistry,
    managed: EmulatorMachine?,
    isPreviewable: Bool
  ) -> [RunDestinationOption] {
    let ppc = powerPCToolchainInstalled
    var options: [RunDestinationOption] = []

    options.append(
      RunDestinationOption(
        destination: .livePreview, kind: .preview, name: "Live Preview", subtitle: "Native · reloads as you edit",
        symbol: "bolt.fill", architecture: nil, version: "",
        problem: isPreviewable ? nil : "This project has no preview entry point (createPreviewApp, in main.cpp or preview_main.cpp)"
      )
    )

    for device in devices.realDevices {
      let arch = device.buildArch
      var problem: String?
      if device.transport == nil {
        problem = "Finish setting it up in Devices"
      } else if (device.transport == .ssh || device.transport == .link) && device.hostName.isEmpty {
        problem = "Set its address in Devices"
      } else if arch == .ppc && !ppc {
        problem = "No PowerPC toolchain installed"
      }
      let subtitle =
        switch device.transport {
        case .appleShare: "AppleShare · \(device.volumeName)"
        case .link: "\(AppBrand.linkName) · \(device.hostName)"
        default: device.hostName
        }
      options.append(
        RunDestinationOption(
          destination: .device(id: device.id), kind: .device, name: device.name, subtitle: subtitle,
          symbol: device.transport == .appleShare ? "server.rack" : "display", architecture: arch,
          version: device.systemVersion.replacingOccurrences(of: "Mac OS X ", with: "").replacingOccurrences(of: "Mac OS ", with: ""), problem: problem
        )
      )
    }

    for machine in (managed.map { [$0] } ?? []) + devices.emulators {
      let arch: BuildArch = machine.kind == .basiliskII ? .m68k : .ppc
      var problem: String?
      if !FileManager.default.isExecutableFile(atPath: machine.executable) {
        problem = "\(machine.kind.rawValue) isn't installed"
      } else if !machine.isManaged {
        problem = "Run uses the \(AppBrand.name) Emulator for now"
      } else if arch == .ppc && !ppc {
        problem = "No PowerPC toolchain installed"
      }
      options.append(
        RunDestinationOption(
          destination: .emulator(id: machine.id), kind: .emulator, name: machine.name,
          subtitle: machine.kind.rawValue, symbol: "desktopcomputer", architecture: arch, version: "",
          problem: problem
        )
      )
    }

    options.append(
      RunDestinationOption(
        destination: .anyMac(.m68k), kind: .build, name: "Any 68K Mac", subtitle: "Build only",
        symbol: "hammer", architecture: .m68k, version: "", problem: nil
      )
    )
    options.append(
      RunDestinationOption(
        destination: .anyMac(.ppc), kind: .build, name: "Any PowerPC Mac", subtitle: "Build only",
        symbol: "hammer", architecture: .ppc, version: "",
        problem: ppc ? nil : "No PowerPC toolchain installed"
      )
    )
    return options
  }

  /// Workspace Setup builds Retro68 for 68K only unless asked otherwise.
  static var powerPCToolchainInstalled: Bool {
    guard let compiler = SetupLocations.manifest?.compilerExecutable else { return false }
    let bin = URL(fileURLWithPath: compiler).deletingLastPathComponent()
    return FileManager.default.isExecutableFile(atPath: bin.appending(path: "powerpc-apple-macos-g++").path)
  }
}

extension RealDevice {
  /// What to build for this Mac. 68K apps also run on PowerPC Macs.
  var buildArch: BuildArch { architecture.flatMap(BuildArch.init(rawValue:)) ?? .m68k }
}
