import BeigeEnvironment
import BeigeModels
import ClassicIcons
import ComposableArchitecture
import Foundation

/// The sample library as this Code Beige has it: its bundled samples and catalog,
/// a refreshed catalog in ~/.codebeige/catalog, and the emulators it knows.
extension SampleLibrary {
  /// The samples bundled with this Code Beige (and the catalog beside them).
  public static var bundledSamplesFolder: URL? {
    Bundle.main.url(forResource: "AgentSetup", withExtension: nil)?.appendingPathComponent("samples")
  }

  public static var refreshedCatalogFolder: URL { SetupLocations.root.appendingPathComponent("catalog") }

  /// Where a sample goes unless the user or agent says otherwise.
  public static var defaultSamplesFolder: URL {
    AppFolders.samples
  }

  /// The repository the catalog is refreshed from (user default CodeBeige.catalogRepository).
  public static var catalogRepository: String {
    UserDefaults.standard.string(forKey: "CodeBeige.catalogRepository") ?? "https://github.com/mathieutozer/codebeige.git"
  }

  /// The library now: the refreshed catalog when it loads, else the bundled one.
  public static func app() -> SampleLibrary? {
    guard let loaded = loadCatalog(bundled: bundledSamplesFolder, refreshed: refreshedCatalogFolder) else { return nil }
    let installer = SampleInstaller(
      bundledSamples: bundledSamplesFolder, cache: SetupLocations.root.appendingPathComponent("samples"),
      registry: SetupLocations.root.appendingPathComponent("opened-samples.json"))
    return SampleLibrary(catalog: loaded.catalog, catalogFolder: loaded.folder, installer: installer, manifest: SetupLocations.manifest)
  }

  public var isRefreshed: Bool { catalogFolder.standardizedFileURL == Self.refreshedCatalogFolder.standardizedFileURL }

  /// Fetches the latest catalog from git; the bundled one stays when it fails.
  @discardableResult
  public static func refreshCatalog() throws -> SampleCatalog {
    try SampleCatalogUpdater.refresh(repository: catalogRepository, into: refreshedCatalogFolder)
  }

  /// The emulators Code Beige knows, as machines a sample could run on.
  @MainActor
  static func emulatorSpecs() -> [MachineSpec] {
    @Shared(.devices) var devices
    let machines = [EmulatorMachine.managed].compactMap { $0 } + devices.emulators
    return machines.compactMap { machine in
      guard let text = try? String(contentsOfFile: machine.preferencesFile, encoding: .utf8) else { return nil }
      let prefs = EmulatorPrefs(text: text)
      let size = prefs.screenSize ?? (width: 640, height: 480)
      return MachineSpec(
        name: machine.name, screenWidth: size.width, screenHeight: size.height,
        colorBits: machine.kind == .basiliskII ? SampleCompatibility.basiliskColorBits(prefs.colorDepth) : prefs.colorDepth,
        ramMB: prefs.memoryMB)
    }
  }
}

extension SampleEntry {
  /// For list_samples.
  var json: [String: Any] {
    var info: [String: Any] = [
      "id": sample.id, "name": sample.name, "summary": sample.summary, "topics": sample.topics, "sdk": sample.sdk,
      "source": sample.source.repository + " › " + sample.source.path,
    ]
    switch state {
    case .bundled: info["state"] = "bundled"
    case .catalog: info["state"] = "catalog"
    case let .needsNewerBeige(message):
      info["state"] = "needsNewerBeige"
      info["problem"] = message
    }
    if let openedFolder { info["openedFolder"] = openedFolder }
    var requires: [String: Any] = [:]
    if let color = sample.requires.color { requires["color"] = color }
    if let memory = sample.requires.memoryKB { requires["memoryKB"] = memory }
    if let minimum = sample.requires.minimumMemoryKB { requires["minimumMemoryKB"] = minimum }
    if let width = sample.requires.screenWidth, let height = sample.requires.screenHeight { requires["screen"] = "\(width)x\(height)" }
    if !requires.isEmpty { info["requires"] = requires }
    return info
  }
}

extension SampleEntry {
  /// The sample's Finder icon, read from its document where it already is,
  /// and kept until the document changes.
  @MainActor
  public func finderIcon() -> IconBitmap? {
    guard let url = documentURL else { return nil }
    let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
    let key = "\(url.path)|\(modified?.timeIntervalSince1970 ?? 0)"
    if let cached = FinderIconCache.icons[key] { return cached }
    let document = (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(BeigeProject.self, from: $0) }
    let icon = document?.finderIcon?.family.large
    FinderIconCache.icons[key] = .some(icon)
    return icon
  }
}

@MainActor
private enum FinderIconCache {
  static var icons: [String: IconBitmap?] = [:]
}
