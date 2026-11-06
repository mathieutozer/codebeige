import Foundation
import BeigeBrand

/// An SDK this installation can build with.
public struct InstalledSDK: Equatable, Sendable {
  public let root: String
  public let version: SDKVersion
  /// The environment's own SDK (managed, or a developer checkout).
  public let isDefault: Bool
}

/// Which SDK builds a project, or why none can.
public enum SDKResolution: Equatable, Sendable {
  case resolved(InstalledSDK, pin: SDKVersion?)
  case failed(String)

  public var root: String? {
    if case let .resolved(sdk, _) = self { return sdk.root }
    return nil
  }
}

/// Picks the installed Classic SDK a project builds with. The candidates are
/// the environment's SDK and every managed SDK setup installed, each in
/// `<root>/sdks/<16 hex>` beside its receipt. A project unpinned, or whose pin
/// the environment's SDK satisfies, builds with that; otherwise with the newest
/// managed SDK that satisfies it. Same rules and messages as setup's
/// sdk_versions.py (project.py builds with that).
public enum SDKResolver {
  /// What an SDK folder's VERSION says; `unversioned` without one.
  public static func version(atRoot root: String) -> SDKVersion {
    let text = (try? String(contentsOfFile: root + "/VERSION", encoding: .utf8)) ?? ""
    return SDKVersion(text.trimmingCharacters(in: .whitespacesAndNewlines)) ?? .unversioned
  }

  /// The document a project pins with: the one its CMakeLists names
  /// (`set(CODE_BEIGE_DOCUMENT [=[Name.beige]=])`), else its only one.
  public static func documentURL(inProject project: URL) -> URL? {
    if let cmake = try? String(contentsOf: project.appendingPathComponent("CMakeLists.txt"), encoding: .utf8),
      let named = cmake.firstMatch(of: /CODE_BEIGE_DOCUMENT \[=\[(.+?)\]=\]/)
    {
      let url = project.appendingPathComponent(String(named.1))
      if FileManager.default.fileExists(atPath: url.path) { return url }
    }
    let documents = ((try? FileManager.default.contentsOfDirectory(atPath: project.path)) ?? [])
      .filter(DocumentFile.isDocument)
    return documents.count == 1 ? project.appendingPathComponent(documents[0]) : nil
  }

  /// Every SDK this installation can build with, the environment's own first,
  /// then the managed ones newest first.
  public static func installed(root: URL = SetupLocations.root, manifest: EnvironmentManifest) -> [InstalledSDK] {
    let defaultRoot = manifest.sdkRoot
    var seen: Set<String> = [canonical(defaultRoot)]
    var managed: [InstalledSDK] = []
    let sdks = root.appendingPathComponent("sdks")
    let names = ((try? FileManager.default.contentsOfDirectory(atPath: sdks.path)) ?? []).sorted()
    for name in names where name.wholeMatch(of: /[0-9a-f]{16}/) != nil {
      let folder = sdks.appendingPathComponent(name).path
      var isDirectory: ObjCBool = false
      guard FileManager.default.fileExists(atPath: folder, isDirectory: &isDirectory), isDirectory.boolValue,
        FileManager.default.fileExists(atPath: sdks.appendingPathComponent(name + ".json").path),
        seen.insert(canonical(folder)).inserted
      else { continue }
      managed.append(InstalledSDK(root: folder, version: version(atRoot: folder), isDefault: false))
    }
    let environment = InstalledSDK(root: defaultRoot, version: version(atRoot: defaultRoot), isDefault: true)
    return [environment] + managed.sorted { $0.version > $1.version }
  }

  /// The SDK that builds a project pinned to `pin` (nil: unpinned).
  public static func resolve(
    pin: String?, root: URL = SetupLocations.root, manifest: EnvironmentManifest
  ) -> SDKResolution {
    let candidates = installed(root: root, manifest: manifest)
    let environment = candidates[0]
    guard let pin else { return .resolved(environment, pin: nil) }
    guard let version = SDKVersion(pin) else {
      return .failed("The document's \"sdk\" is \"\(pin)\"; it should be a version like \"0.2.0\".")
    }
    if version.isSatisfied(by: environment.version) { return .resolved(environment, pin: version) }
    if let newest = candidates.dropFirst().filter({ version.isSatisfied(by: $0.version) }).max(by: { $0.version < $1.version }) {
      return .resolved(newest, pin: version)
    }
    // Each version once: setup may have kept several folders of one.
    var listed: [String] = []
    var seen: Set<SDKVersion> = []
    for candidate in candidates where seen.insert(candidate.version).inserted {
      listed.append(candidate.version.description + (candidate.isDefault ? " (default)" : ""))
    }
    let needs =
      "This project needs Classic SDK \(version.line) (its document says \"sdk\": \"\(pin)\"), and none installed "
      + "fits: \(listed.joined(separator: ", ")). "
    // Newer than this Code Beige's SDK: never suggest moving the project back.
    if environment.version < version {
      return .failed(needs + "It needs a newer \(AppBrand.name), one with Classic SDK \(version.line).")
    }
    return .failed(
      needs + "In \(AppBrand.name), Project › General › Classic SDK › Use \(environment.version) moves it to the installed SDK.")
  }

  /// The SDK that builds the project in `project`, by its document's pin.
  public static func resolve(
    project: URL, root: URL = SetupLocations.root, manifest: EnvironmentManifest
  ) -> SDKResolution {
    resolve(pin: pin(inProject: project), root: root, manifest: manifest)
  }

  /// The environment SDK's version: what a new project is pinned to.
  public static func defaultVersion(manifest: EnvironmentManifest? = SetupLocations.manifest) -> SDKVersion? {
    manifest.map { version(atRoot: $0.sdkRoot) }
  }

  /// The document's "sdk", as text; nil when unpinned or when the document won't load.
  static func pin(inProject project: URL) -> String? {
    guard let document = documentURL(inProject: project),
      let data = try? Data(contentsOf: document),
      let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    else { return nil }
    switch json["sdk"] {
    case let text as String: return text
    case let number as NSNumber: return number.stringValue
    default: return nil
    }
  }

  private static func canonical(_ path: String) -> String {
    URL(fileURLWithPath: path).resolvingSymlinksInPath().standardizedFileURL.path
  }
}

/// What to show about a project's SDK pin (Project › General › Classic SDK, and
/// codebeige_status): the pin, the SDK it builds with or why none fits, and the
/// one change worth offering.
public struct SDKPinSummary: Equatable, Sendable {
  public enum Action: Equatable, Sendable {
    /// Pin an unpinned project to the installed SDK's version.
    case pin(SDKVersion)
    /// Move a pinned project to the installed SDK's newer version.
    case use(SDKVersion)
  }

  /// The document's "sdk", as written; nil when unpinned.
  public var pinned: String?
  /// False before Workspace Setup: nothing to build with yet.
  public var isSetUp: Bool
  public var buildsWith: InstalledSDK?
  public var problem: String?
  public var action: Action?

  public static func make(
    pin: String?, manifest: EnvironmentManifest?, root: URL = SetupLocations.root
  ) -> SDKPinSummary {
    guard let manifest else { return SDKPinSummary(pinned: pin, isSetUp: false) }
    let environment = SDKResolver.installed(root: root, manifest: manifest)[0]
    switch SDKResolver.resolve(pin: pin, root: root, manifest: manifest) {
    case let .failed(message):
      // Moving to the installed SDK only when that's newer than the pin, never back.
      let newer = pin.flatMap(SDKVersion.init).map { environment.version > $0 } ?? false
      return SDKPinSummary(pinned: pin, isSetUp: true, problem: message, action: newer ? .use(environment.version) : nil)
    case let .resolved(sdk, version):
      guard let version else {
        return SDKPinSummary(pinned: pin, isSetUp: true, buildsWith: sdk, action: .pin(environment.version))
      }
      // Built with an older managed SDK while a newer one is installed.
      let newer = !version.isSatisfied(by: environment.version) && environment.version > sdk.version
      return SDKPinSummary(pinned: pin, isSetUp: true, buildsWith: sdk, action: newer ? .use(environment.version) : nil)
    }
  }
}
