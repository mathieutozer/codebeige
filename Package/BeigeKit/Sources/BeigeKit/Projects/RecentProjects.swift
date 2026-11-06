import AppKit
import BeigeEnvironment
import BeigeModels
import ClassicIcons
import ClassicRendering
import ComposableArchitecture
import Foundation

/// A project in the Projects window's Recent section.
public struct RecentProject: Identifiable, Equatable {
  public var url: URL
  public var name: String
  public var folder: String
  public var lastOpened: Date?
  public var isPinned: Bool
  public var productTitle: String?
  public var creator: String?
  /// Where it runs (the destination Code Beige remembers for it), named.
  public var destination: String?
  /// The document's "sdk", as written.
  public var pin: String?
  public var sdk: SDKPinSummary?
  /// The first window's design, for the thumbnail.
  public var window: WindowDefinition?
  /// The 32×32 the Finder shows for the app, if the document has one.
  public var icon: IconBitmap? = nil

  public var id: String { url.path }
}

/// macOS's recent documents (just project documents that still exist), with
/// Code Beige's own record of when each was opened, which are pinned and which
/// the user removed from Recent.
public struct RecentProjects {
  public var projects: [RecentProject]

  static let openedKey = "CodeBeige.recentOpened"
  static let pinnedKey = "CodeBeige.pinnedProjects"
  static let hiddenKey = "CodeBeige.hiddenRecents"
  /// How many projects Code Beige's own record of opened ones keeps listing.
  static let openedLimit = 20

  public init(
    urls: [URL], defaults: UserDefaults = .standard, manifest: EnvironmentManifest?, root: URL = SetupLocations.root,
    destinationName: (String) -> String? = RecentProjects.appDestinationName
  ) {
    let opened = (defaults.dictionary(forKey: Self.openedKey) as? [String: Date]) ?? [:]
    let pinned = Set(defaults.stringArray(forKey: Self.pinnedKey) ?? [])
    let hidden = Set(defaults.stringArray(forKey: Self.hiddenKey) ?? [])
    var seen = Set<String>()
    var found: [(offset: Int, project: RecentProject)] = []
    // macOS keeps only a few recent documents: pinned projects, and the ones
    // Code Beige saw opened lately, stay whether or not they're still on its list.
    let lately = opened.sorted { $0.value > $1.value }.prefix(Self.openedLimit).map(\.key)
    let candidates = urls + pinned.sorted().map { URL(fileURLWithPath: $0) } + lately.map { URL(fileURLWithPath: $0) }
    for (offset, url) in candidates.enumerated() {
      let path = url.standardizedFileURL.path
      guard DocumentFile.isDocument(url), !hidden.contains(path), seen.insert(path).inserted,
        FileManager.default.fileExists(atPath: path)
      else { continue }
      let document = (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(BeigeProject.self, from: $0) }
      let stored = defaults.string(forKey: "runDestination.\(url.deletingPathExtension().lastPathComponent)")
      let name = document.map(\.appInfo.name).flatMap { $0.isEmpty ? nil : $0 } ?? url.deletingPathExtension().lastPathComponent
      let project = RecentProject(
        url: url.standardizedFileURL, name: name, folder: url.deletingLastPathComponent().standardizedFileURL.path,
        lastOpened: opened[path], isPinned: pinned.contains(path), productTitle: document?.product.title,
        creator: document.map(\.appInfo.creator).flatMap { $0.isEmpty ? nil : $0 },
        destination: stored.flatMap(destinationName), pin: document?.sdk,
        sdk: document.map { SDKPinSummary.make(pin: $0.sdk, manifest: manifest, root: root) },
        window: document?.windows.first, icon: document?.finderIcon?.family.large)
      found.append((offset, project))
    }
    // Newest first by when Code Beige last opened them; the rest in macOS's order.
    projects = found.sorted { lhs, rhs in
      switch (lhs.project.lastOpened, rhs.project.lastOpened) {
      case let (l?, r?): l > r
      case (_?, nil): true
      case (nil, _?): false
      case (nil, nil): lhs.offset < rhs.offset
      }
    }.map(\.project)
  }

  /// The recent projects now.
  @MainActor
  public static func app() -> RecentProjects {
    RecentProjects(urls: NSDocumentController.shared.recentDocumentURLs, manifest: SetupLocations.manifest)
  }

  public static func recordOpened(_ url: URL, at date: Date = .now, defaults: UserDefaults = .standard) {
    var opened = (defaults.dictionary(forKey: openedKey) as? [String: Date]) ?? [:]
    opened[url.standardizedFileURL.path] = date
    defaults.set(opened, forKey: openedKey)
    var hidden = defaults.stringArray(forKey: hiddenKey) ?? []
    hidden.removeAll { $0 == url.standardizedFileURL.path }
    defaults.set(hidden, forKey: hiddenKey)
  }

  public static func setPinned(_ url: URL, _ pinned: Bool, defaults: UserDefaults = .standard) {
    var paths = defaults.stringArray(forKey: pinnedKey) ?? []
    paths.removeAll { $0 == url.standardizedFileURL.path }
    if pinned { paths.append(url.standardizedFileURL.path) }
    defaults.set(paths, forKey: pinnedKey)
  }

  /// Leaves the project out of Recent until it's opened again.
  public static func hide(_ url: URL, defaults: UserDefaults = .standard) {
    var paths = defaults.stringArray(forKey: hiddenKey) ?? []
    paths.append(url.standardizedFileURL.path)
    defaults.set(paths, forKey: hiddenKey)
  }

  /// A run destination's name, from the emulators and Macs Code Beige knows.
  public static func appDestinationName(_ rawValue: String) -> String? {
    guard let destination = RunDestination(rawValue: rawValue) else { return nil }
    @Shared(.devices) var devices
    switch destination {
    case let .emulator(id):
      return id == EmulatorMachine.managedID ? "Emulator" : devices.emulators.first { $0.id == id }?.name ?? "Emulator"
    case let .device(id): return devices.realDevices.first { $0.id == id }?.name
    case .livePreview: return "Live Preview"
    case let .anyMac(arch): return "Any \(arch.rawValue) Mac"
    }
  }
}

extension RecentProject {
  /// The project's first window as Code Beige draws it, cached until the document changes.
  @MainActor
  public func thumbnail() -> NSImage? {
    guard let window else { return nil }
    let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
    let key = "\(url.path)|\(modified?.timeIntervalSince1970 ?? 0)"
    if let cached = ThumbnailCache.images[key] { return cached }
    let image = ClassicWindowRenderer.renderWindow(
      title: window.title, views: window.views, windowSize: NSSize(width: window.width, height: window.height))
    ThumbnailCache.images[key] = image
    return image
  }
}

@MainActor
private enum ThumbnailCache {
  static var images: [String: NSImage] = [:]
}

extension RecentProjects {
  /// Pins the project to a Classic SDK version: through its window when it's
  /// open (never under an open document), else in its file.
  @MainActor
  public static func pin(_ project: RecentProject, to version: String) throws {
    // Compared as the same file, whatever path each was opened by (/tmp is /private/tmp).
    let target = project.url.resolvingSymlinksInPath().standardizedFileURL.path
    if let store = MCPServer.shared.openStores.first(where: {
      $0.documentURL?.resolvingSymlinksInPath().standardizedFileURL.path == target
    }) {
      store.send(.sdkPinChanged(version))
      return
    }
    // Open, but its window hasn't registered yet: never write under it.
    if NSDocumentController.shared.documents.contains(where: { $0.fileURL?.resolvingSymlinksInPath().standardizedFileURL.path == target }) {
      throw SampleInstallError("\(project.name) is open; change its pin in Project › General.")
    }
    var document = try JSONDecoder().decode(BeigeProject.self, from: Data(contentsOf: project.url))
    document.sdk = version
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    try encoder.encode(document).write(to: project.url, options: .atomic)
  }
}
