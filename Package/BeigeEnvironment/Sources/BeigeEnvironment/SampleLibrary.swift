import Foundation

/// A Mac a sample could run on: what matters to a sample's requirements.
public struct MachineSpec: Equatable, Sendable {
  public var name: String
  public var screenWidth: Int
  public var screenHeight: Int
  public var colorBits: Int
  public var ramMB: Int

  public init(name: String, screenWidth: Int, screenHeight: Int, colorBits: Int, ramMB: Int) {
    self.name = name
    self.screenWidth = screenWidth
    self.screenHeight = screenHeight
    self.colorBits = colorBits
    self.ramMB = ramMB
  }
}

public enum SampleCompatibility {
  /// The colors a BasiliskII screen really has for its prefs' displaycolordepth:
  /// it honours 8, 15/16 and 24/32, and gives anything else (0, 1, ...) the
  /// host's millions of colors.
  public static func basiliskColorBits(_ displayColorDepth: Int) -> Int {
    switch displayColorDepth {
    case 8: 8
    case 15, 16: 16
    default: 32
    }
  }

  /// Nil when the sample runs on the machine; otherwise why not ("1-bit screen").
  public static func check(_ requires: SampleRequirements, on machine: MachineSpec) -> String? {
    var reasons: [String] = []
    if requires.color == true, machine.colorBits < 8 { reasons.append("\(machine.colorBits)-bit screen") }
    if let memory = requires.minimumMemoryKB, machine.ramMB * 1024 < memory { reasons.append("\(machine.ramMB) MB of RAM") }
    if machine.screenWidth < (requires.screenWidth ?? 0) || machine.screenHeight < (requires.screenHeight ?? 0) {
      reasons.append("\(machine.screenWidth) × \(machine.screenHeight) screen")
    }
    return reasons.isEmpty ? nil : reasons.joined(separator: ", ")
  }
}

/// A catalog sample as this Code Beige sees it.
public struct SampleEntry: Equatable, Identifiable, Sendable {
  public enum State: Equatable, Sendable {
    /// In this Code Beige's bundle: opens offline.
    case bundled
    /// Fetched from its repository when opened.
    case catalog
    /// Pinned to a Classic SDK newer than any installed; the message says so.
    case needsNewerBeige(String)
  }

  public var sample: CatalogSample
  public var state: State
  /// Where it was last opened, if it was.
  public var openedFolder: String?
  /// The thumbnail on disk, if the catalog has one.
  public var imageURL: URL?
  /// The sample's document where it already is on this Mac (bundled, in the
  /// SDK, fetched, or the copy the user opened), for its icon.
  public var documentURL: URL?

  public var id: String { sample.id }

  public init(
    sample: CatalogSample, state: State, openedFolder: String? = nil, imageURL: URL? = nil, documentURL: URL? = nil
  ) {
    self.sample = sample
    self.state = state
    self.openedFolder = openedFolder
    self.imageURL = imageURL
    self.documentURL = documentURL
  }
}

/// The catalog, the samples this Code Beige bundles, the installed SDKs and what
/// the user already opened, together: what the Projects window and the
/// MCP tools show and open.
public struct SampleLibrary: Sendable {
  public var catalog: SampleCatalog
  /// The folder catalog paths (images) are relative to.
  public var catalogFolder: URL
  public var installer: SampleInstaller
  public var manifest: EnvironmentManifest?
  /// Code Beige's root, where managed SDKs are installed.
  public var root: URL

  public init(
    catalog: SampleCatalog, catalogFolder: URL, installer: SampleInstaller, manifest: EnvironmentManifest?,
    root: URL = SetupLocations.root
  ) {
    self.catalog = catalog
    self.catalogFolder = catalogFolder
    self.installer = installer
    self.manifest = manifest
    self.root = root
  }

  public func entries() -> [SampleEntry] {
    let opened = installer.openedFolders()
    return catalog.samples.map { sample in
      let openedFolder = opened[sample.id].flatMap { FileManager.default.fileExists(atPath: $0) ? $0 : nil }
      let source = installer.localFolder(for: sample, sdkRoot: sdkRoot(for: sample))
      return SampleEntry(
        sample: sample, state: state(of: sample), openedFolder: openedFolder,
        imageURL: sample.image.map { catalogFolder.appendingPathComponent($0) },
        documentURL: source.flatMap(SDKResolver.documentURL(inProject:))
          ?? openedFolder.flatMap { SDKResolver.documentURL(inProject: URL(fileURLWithPath: $0)) })
    }
  }

  /// The entry with this id, or this name ignoring case.
  public func entry(matching query: String) -> SampleEntry? {
    let wanted = query.trimmingCharacters(in: .whitespaces)
    return entries().first { $0.sample.id == wanted || $0.sample.name.caseInsensitiveCompare(wanted) == .orderedSame }
  }

  /// Copies the sample into `parent` and returns its document.
  public func install(_ entry: SampleEntry, into parent: URL) throws -> URL {
    if case let .needsNewerBeige(message) = entry.state { throw SampleInstallError(message) }
    return try installer.install(entry.sample, into: parent, sdkRoot: sdkRoot(for: entry.sample))
  }

  /// The installed SDK the sample's pin resolves to, for samples that are part of it.
  private func sdkRoot(for sample: CatalogSample) -> String? {
    manifest.flatMap { SDKResolver.resolve(pin: sample.sdk, root: root, manifest: $0).root }
  }

  private func state(of sample: CatalogSample) -> SampleEntry.State {
    if let manifest, case let .failed(message) = SDKResolver.resolve(pin: sample.sdk, root: root, manifest: manifest),
      let pin = SDKVersion(sample.sdk), SDKResolver.version(atRoot: manifest.sdkRoot) < pin
    {
      return .needsNewerBeige(message)
    }
    return installer.isBundled(sample, sdkRoot: sdkRoot(for: sample)) ? .bundled : .catalog
  }

  /// The refreshed catalog when it loads and is at least as new as the
  /// bundled one (a newer Code Beige may bundle a newer catalog), else the bundled one.
  public static func loadCatalog(bundled: URL?, refreshed: URL) -> (catalog: SampleCatalog, folder: URL)? {
    let fresh = try? SampleCatalog.load(from: refreshed.appendingPathComponent("catalog.json"))
    let shipped = bundled.flatMap { try? SampleCatalog.load(from: $0.appendingPathComponent("catalog.json")) }
    if let fresh, fresh.revision >= (shipped?.revision ?? Int.min) { return (fresh, refreshed) }
    if let shipped, let bundled { return (shipped, bundled) }
    return nil
  }
}
