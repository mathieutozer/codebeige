import BeigeEnvironment
import ComposableArchitecture
import Foundation

/// Everything the Device Manager remembers, shared by every window in
/// `~/Library/Application Support/Code Beige/Devices.json`. The emulator that
/// Workspace Setup created isn't stored here; it comes from the manifest.
public struct DeviceRegistry: Codable, Equatable, Sendable {
  /// Emulators added by hand (any BasiliskII or SheepShaver prefs file).
  public var emulators: [EmulatorMachine] = []
  public var realDevices: [RealDevice] = [RealDevice.legacyDefault]
  /// Library files added by hand, beyond those the emulators already use.
  public var extraROMs: [String] = []
  public var extraDiskImages: [String] = []
  /// What the user calls the Workspace Setup emulator, once renamed.
  public var managedName: String?

  public init() {}
}

extension SharedKey where Self == FileStorageKey<DeviceRegistry>.Default {
  static var devices: Self {
    Self[
      .fileStorage(
        AppFolders.support.appending(path: "Devices.json")
      ),
      default: DeviceRegistry()
    ]
  }
}

public enum EmulatorKind: String, Codable, CaseIterable, Sendable {
  case basiliskII = "Basilisk II"
  case sheepShaver = "SheepShaver"

  /// 68k for Basilisk II, PowerPC for SheepShaver.
  public var architecture: String { self == .basiliskII ? "68K" : "PPC" }
}

/// One emulator configuration: an executable and the prefs file it boots with.
public struct EmulatorMachine: Codable, Equatable, Identifiable, Sendable {
  public var id: String
  public var name: String
  public var kind: EmulatorKind
  public var executable: String
  public var preferencesFile: String
  /// Created by Workspace Setup; Run launches apps on this one.
  public var isManaged: Bool = false
  /// Made by New Emulator: its prefs file is `prefs` in a folder of its own,
  /// which also holds its PRAM, so it doesn't share startup disk and other
  /// settings with every other Basilisk II.
  public var ownsFolder: Bool?

  public static let managedID = "managed"

  /// The emulator Workspace Setup configured, if any.
  static var managed: EmulatorMachine? {
    guard let emulator = SetupLocations.manifest?.emulator else { return nil }
    // For trying a locally built emulator before Workspace Setup ships it:
    // defaults write com.tozer.codebeige BeigeEmulatorExecutable <path>
    let override = UserDefaults.standard.string(forKey: "BeigeEmulatorExecutable")
    @Shared(.devices) var registry
    return EmulatorMachine(
      id: managedID,
      name: registry.managedName ?? "\(AppBrand.name) Emulator",
      kind: .basiliskII,
      executable: override ?? emulator.executable,
      preferencesFile: emulator.preferencesFile,
      isManaged: true
    )
  }
}

/// A real Classic-capable Mac that Run copies builds to.
public struct RealDevice: Codable, Equatable, Identifiable, Sendable {
  /// How builds reach the Mac.
  public enum Transport: String, Codable, Sendable {
    /// Mac OS X with Classic: copied over SSH and opened.
    case ssh
    /// Mac OS 9 and earlier: copied into an AppleShare (Netatalk) volume the Mac mounts.
    case appleShare
    /// Any Mac with TCP/IP running Beige Link: Code Beige sends the app, quits
    /// and launches it, and reads back its log and screen.
    case link
  }

  public var id = UUID().uuidString
  public var name: String
  public var model: String = ""
  public var systemVersion: String = ""
  /// Nil until a connection method is chosen.
  public var transport: Transport?
  /// `user@host` for SSH. For AppleShare, the Mac that holds the shared folder
  /// (empty when it's this Mac). For Beige Link, `host` or `host:port`.
  public var host: String
  /// Where builds go: on the old Mac for SSH, in the server's shared folder for AppleShare.
  public var deployFolder: String = "~/Apps"
  /// "68k" or "PPC" (a `BuildArch` raw value); nil builds for 68K, which runs on either.
  public var architecture: String?
  /// A private key just for this Mac; nil uses the default SSH keys.
  public var identityFile: String?
  /// Turns on the older key exchange and host key types early Mac OS X's SSH needs.
  public var legacySSH = false
  /// The AppleShare volume name the old Mac sees in the Chooser.
  public var volumeName = AppBrand.name
  /// The Beige Link version the Mac last reported, to tell when it's
  /// behind the one this Code Beige builds.
  public var linkVersion: Int?

  init(
    id: String = UUID().uuidString, name: String, model: String = "", systemVersion: String = "",
    transport: Transport? = nil, host: String, deployFolder: String = "~/Apps"
  ) {
    self.id = id
    self.name = name
    self.model = model
    self.systemVersion = systemVersion
    self.transport = transport
    self.host = host
    self.deployFolder = deployFolder
  }

  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    id = try container.decode(String.self, forKey: .id)
    name = try container.decode(String.self, forKey: .name)
    model = try container.decodeIfPresent(String.self, forKey: .model) ?? ""
    systemVersion = try container.decodeIfPresent(String.self, forKey: .systemVersion) ?? ""
    host = try container.decode(String.self, forKey: .host)
    // Devices saved before there was a choice were all SSH, except the
    // placeholder "Add Real Mac" used to make, which was never set up.
    transport = try container.decodeIfPresent(Transport.self, forKey: .transport) ?? (host.hasSuffix("@hostname.local") ? nil : .ssh)
    if transport == nil, host.hasSuffix("@hostname.local") { host = "" }
    deployFolder = try container.decodeIfPresent(String.self, forKey: .deployFolder) ?? "~/Apps"
    architecture = try container.decodeIfPresent(String.self, forKey: .architecture)
    identityFile = try container.decodeIfPresent(String.self, forKey: .identityFile)
    legacySSH = try container.decodeIfPresent(Bool.self, forKey: .legacySSH) ?? false
    volumeName = try container.decodeIfPresent(String.self, forKey: .volumeName) ?? AppBrand.name
    linkVersion = try container.decodeIfPresent(Int.self, forKey: .linkVersion)
  }

  /// Whether the share lives on this Mac rather than one reached over SSH.
  var sharesLocally: Bool { transport == .appleShare && host.trimmingCharacters(in: .whitespaces).isEmpty }

  /// The host name without the user, for display and for the Chooser address.
  var hostName: String {
    String(host.split(separator: "@", maxSplits: 1).last ?? "")
  }

  /// The Mac the Run button used to deploy to before devices were configurable.
  static let legacyDefault = RealDevice(
    id: "imac-g4",
    name: "iMac G4",
    model: "iMac G4 (Flat Panel)",
    systemVersion: "Mac OS 9.2.2",
    transport: .ssh,
    host: "user@imac.local"
  )
}

extension RealDevice.Transport {
  var title: String {
    switch self {
    case .ssh: "SSH"
    case .appleShare: "AppleShare"
    case .link: AppBrand.linkName
    }
  }
}

// MARK: - ROMs

/// What a Mac ROM file is, identified by the checksum in its first 4 bytes.
struct ROMInfo: Equatable {
  let path: String
  let checksum: String
  let size: Int64
  /// The ROM version at offset 8: 0x0276 for the SE and Classic, 0x067C
  /// for 32-bit clean Mac II and Quadra ROMs.
  let version: UInt16

  /// An SE or Classic ROM, which Basilisk II runs as a 68000 with 24-bit
  /// addressing and a black-and-white screen: the only kind that starts
  /// System 6.
  var isCompactMac: Bool { version == 0x0276 }

  /// Only checksums we're sure of; anything else shows as unknown.
  private static let known: [String: String] = [
    "B2E362A8": "Macintosh SE",
    "B306E171": "Macintosh SE FDHD",
    "A49F9914": "Macintosh Classic",
    "368CADFE": "Macintosh IIci",
    "E33B2724": "PowerBook 160 / 165 / 180",
    "F1ACAD13": "Quadra 610 / 650 / 800",
    "420DBFF3": "Quadra 700 / 900",
    "06684214": "Quadra / Performa 630",
  ]

  var machine: String? { Self.known[checksum] }

  init?(path: String) {
    guard let handle = FileHandle(forReadingAtPath: path),
      let head = try? handle.read(upToCount: 10), head.count == 10
    else { return nil }
    try? handle.close()
    self.path = path
    self.checksum = head.prefix(4).map { String(format: "%02X", $0) }.joined()
    self.version = UInt16(head[8]) << 8 | UInt16(head[9])
    self.size = fileSize(path)
  }
}

func fileSize(_ path: String) -> Int64 {
  ((try? FileManager.default.attributesOfItem(atPath: path))?[.size] as? NSNumber)?.int64Value ?? 0
}

func formattedSize(_ bytes: Int64) -> String {
  ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
}
