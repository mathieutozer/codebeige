import AppKit
import BeigeEnvironment
import ClassicIcons
import BeigeModels
import Foundation
import SwiftUI
import Testing

@testable import BeigeKit

/// The document's "sdk": the Classic SDK version a project is pinned to.
struct BeigeProjectSDKTests {
  @Test func decodesAndEncodesThePin() throws {
    // A whole document as Code Beige writes it, plus the pin.
    var json = try #require(
      JSONSerialization.jsonObject(with: JSONEncoder().encode(BeigeProject(appInfo: AppInfo(name: "X")))) as? [String: Any])
    json["sdk"] = "0.2.0"
    let project = try JSONDecoder().decode(BeigeProject.self, from: JSONSerialization.data(withJSONObject: json))
    #expect(project.sdk == "0.2.0")
    let encoded = try JSONSerialization.jsonObject(with: JSONEncoder().encode(project)) as? [String: Any]
    #expect(encoded?["sdk"] as? String == "0.2.0")
  }

  @Test func unpinnedDocumentsWriteNoSDKKey() throws {
    let project = BeigeProject(appInfo: AppInfo(name: "X"))
    let encoded = try JSONSerialization.jsonObject(with: JSONEncoder().encode(project)) as? [String: Any]
    #expect(encoded != nil)
    #expect(encoded?.keys.contains("sdk") == false)
  }
}

/// A build project.py stops because no installed SDK fits the pin.
struct SDKIssueTests {
  @Test func unfittablePinIsAnIssue() {
    var state = BeigeFeature.State()
    let message =
      "This project needs Classic SDK 0.2 (its document says \"sdk\": \"0.2.0\"), and none installed fits: "
      + "0.3.0 (default). In Code Beige, Project › General › Classic SDK › Use 0.3.0 moves it to the installed SDK."
    state.buildLogLines = ["Code Beige editor command: build", message]
    #expect(state.buildIssues.map(\.message) == [message])
    #expect(state.buildIssues.first?.severity == .error)
  }

  @Test func invalidPinIsAnIssue() {
    var state = BeigeFeature.State()
    let message = "The document's \"sdk\" is \"latest\"; it should be a version like \"0.2.0\"."
    state.buildLogLines = [message]
    #expect(state.buildIssues.map(\.message) == [message])
  }
}

/// A sample card renders (ImageRenderer can't draw the window's split view,
/// toolbar or scroll views, so the window itself is checked in the running app).
@MainActor
struct ProjectsViewTests {
  @Test func sampleCardRendersItsScreen() throws {
    let samples = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../../Samples").standardizedFileURL
    let catalog = try SampleCatalog.load(from: samples.appendingPathComponent("catalog.json"))
    let sample = try #require(catalog.samples.first { $0.id == "star-wars" })
    let entry = SampleEntry(sample: sample, state: .catalog, openedFolder: nil, imageURL: samples.appendingPathComponent(sample.image ?? ""))
    let renderer = ImageRenderer(content: SampleCard(entry: entry, isSelected: true).frame(width: 260))
    renderer.scale = 1
    let image = try #require(renderer.cgImage)
    #expect(image.width == 260 && image.height > 200)
    // Not SwiftUI's yellow "can't render this" placeholder: the thumbnail's middle is the Star Wars screen.
    let bitmap = NSBitmapImageRep(cgImage: image)
    let middle = try #require(bitmap.colorAt(x: 130, y: 80)?.usingColorSpace(.sRGB))
    #expect(!(middle.redComponent > 0.95 && middle.greenComponent > 0.7 && middle.blueComponent < 0.1), "placeholder rendered")
    let png = try #require(bitmap.representation(using: .png, properties: [:]))
    try png.write(to: FileManager.default.temporaryDirectory.appendingPathComponent("sample-card.png"))
  }
}

/// Opening a sample from the window: the buttons and a card's double-click
/// go through the same check.
@MainActor
struct ProjectsModelTests {
  private func entry(_ id: String, _ state: SampleEntry.State) -> SampleEntry {
    SampleEntry(
      sample: CatalogSample(
        id: id, name: id, summary: "", description: "", sdk: "0.2.0",
        source: SampleSource(repository: "https://example.com/x.git", path: "x", commit: String(repeating: "a", count: 40))),
      state: state)
  }

  @Test func blockedSamplesCantBeOpened() {
    let model = ProjectsModel()
    let ready = entry("ready", .catalog)
    #expect(model.canOpen(ready))
    #expect(!model.canOpen(entry("future", .needsNewerBeige("It needs a newer Code Beige."))))
    model.opening = "other"
    #expect(!model.canOpen(ready), "one sample at a time")
  }
}

/// The Projects window's recent projects: macOS's recent documents, read
/// with Code Beige's own record of when each was opened, pinned or hidden.
@MainActor
struct RecentProjectsTests {
  private struct Fixture {
    let base = FileManager.default.temporaryDirectory.appendingPathComponent("recents-" + UUID().uuidString)
    let defaults = UserDefaults(suiteName: "recents-" + UUID().uuidString)!

    func project(_ folder: String, name: String, creator: String = "TEST", sdk: String? = nil) throws -> URL {
      let dir = base.appendingPathComponent(folder)
      try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
      let url = dir.appendingPathComponent("\(folder).beige")
      var project = BeigeProject(sdk: sdk, appInfo: AppInfo(name: name, creator: creator))
      project.windows = [WindowDefinition(title: name, width: 300, height: 200, views: [])]
      try JSONEncoder().encode(project).write(to: url)
      return url
    }

    func manifest(sdk version: String) throws -> EnvironmentManifest {
      let sdk = base.appendingPathComponent("sdk")
      try FileManager.default.createDirectory(at: sdk, withIntermediateDirectories: true)
      try Data((version + "\n").utf8).write(to: sdk.appendingPathComponent("VERSION"))
      let json: [String: Any] = [
        "schemaVersion": 1, "sdkRoot": sdk.path, "cmakeExecutable": "/usr/bin/cmake", "swiftExecutable": "/usr/bin/swift",
        "hostCompilerExecutable": "/usr/bin/clang++", "toolchainFile": "/t/toolchain.cmake", "compilerExecutable": "/t/g++",
        "rezExecutable": "/t/Rez", "multiversalIncludes": "/t/CIncludes", "fontFile": "/t/font.ttf",
      ]
      return try EnvironmentManifest.decode(JSONSerialization.data(withJSONObject: json))
    }

    func recents(_ urls: [URL], manifest: EnvironmentManifest? = nil) -> RecentProjects {
      RecentProjects(urls: urls, defaults: defaults, manifest: manifest, root: base, destinationName: { $0 == "emulator:managed" ? "Emulator" : nil })
    }
  }

  @Test func listsBeigeDocumentsNewestFirst() throws {
    let f = Fixture()
    let a = try f.project("A", name: "Alpha")
    let b = try f.project("B", name: "Beta")
    RecentProjects.recordOpened(b, at: Date(timeIntervalSince1970: 100), defaults: f.defaults)
    RecentProjects.recordOpened(a, at: Date(timeIntervalSince1970: 200), defaults: f.defaults)
    #expect(f.recents([b, a]).projects.map(\.name) == ["Alpha", "Beta"])
  }

  @Test func skipsMissingAndOtherFiles() throws {
    let f = Fixture()
    let a = try f.project("A", name: "Alpha")
    let notes = f.base.appendingPathComponent("notes.txt")
    try Data("x".utf8).write(to: notes)
    let missing = f.base.appendingPathComponent("Gone/Gone.beige")
    #expect(f.recents([notes, missing, a]).projects.map(\.name) == ["Alpha"])
  }

  @Test func readsTheAppNameAndCreator() throws {
    let f = Fixture()
    let project = try #require(f.recents([try f.project("A", name: "Alpha", creator: "ALPH")]).projects.first)
    #expect(project.name == "Alpha")
    #expect(project.creator == "ALPH")
    #expect(project.productTitle == "Application")
    #expect(project.folder == f.base.appendingPathComponent("A").path)
  }

  @Test func undecodableDocumentStillLists() throws {
    let f = Fixture()
    let dir = f.base.appendingPathComponent("Broken")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let url = dir.appendingPathComponent("Broken.beige")
    try Data("not json".utf8).write(to: url)
    let project = try #require(f.recents([url]).projects.first)
    #expect(project.name == "Broken")
    #expect(project.creator == nil)
  }

  @Test func pinStatusFollowsTheResolver() throws {
    let f = Fixture()
    let pinned = try f.project("A", name: "Alpha", sdk: "0.2.0")
    let unpinned = try f.project("B", name: "Beta")
    let manifest = try f.manifest(sdk: "0.2.0")
    let projects = f.recents([pinned, unpinned], manifest: manifest).projects
    let alpha = try #require(projects.first { $0.name == "Alpha" })
    let beta = try #require(projects.first { $0.name == "Beta" })
    #expect(alpha.pin == "0.2.0" && alpha.sdk?.action == nil && alpha.sdk?.buildsWith != nil)
    #expect(beta.pin == nil && beta.sdk?.action == .pin(SDKVersion(major: 0, minor: 2, patch: 0)))
  }

  @Test func hiddenProjectsAreLeftOut() throws {
    let f = Fixture()
    let a = try f.project("A", name: "Alpha")
    let b = try f.project("B", name: "Beta")
    RecentProjects.hide(a, defaults: f.defaults)
    #expect(f.recents([a, b]).projects.map(\.name) == ["Beta"])
  }

  @Test func thumbnailIsTheFirstWindow() throws {
    let f = Fixture()
    let project = try #require(f.recents([try f.project("A", name: "Alpha")]).projects.first)
    let image = try #require(project.thumbnail())
    // The window's own size, plus the shadow's pixel on the right and bottom.
    #expect(image.size == NSSize(width: 301, height: 201))
  }

  @Test func pinningAClosedProjectWritesItsDocument() throws {
    let f = Fixture()
    let url = try f.project("A", name: "Alpha", creator: "ALPH")
    let project = try #require(f.recents([url]).projects.first)
    try RecentProjects.pin(project, to: "0.2.0")
    let saved = try JSONDecoder().decode(BeigeProject.self, from: Data(contentsOf: url))
    #expect(saved.sdk == "0.2.0")
    #expect(saved.appInfo.name == "Alpha" && saved.appInfo.creator == "ALPH")
  }

  @Test func pinnedAndRecentlyOpenedProjectsStayOffTheRecentsList() throws {
    let f = Fixture()
    let pinned = try f.project("A", name: "Alpha")
    let opened = try f.project("B", name: "Beta")
    let listed = try f.project("C", name: "Gamma")
    RecentProjects.setPinned(pinned, true, defaults: f.defaults)
    RecentProjects.recordOpened(opened, at: Date(timeIntervalSince1970: 300), defaults: f.defaults)
    // macOS's list has only Gamma (its ten slots went to other documents).
    #expect(Set(f.recents([listed]).projects.map(\.name)) == ["Alpha", "Beta", "Gamma"])
  }

  @Test func runDestinationIsNamed() throws {
    let f = Fixture()
    let a = try f.project("A", name: "Alpha")
    f.defaults.set("emulator:managed", forKey: "runDestination.A")
    #expect(f.recents([a]).projects.first?.destination == "Emulator")
  }
}

/// The first-launch tiles depend on whether Workspace Setup has finished.
struct StartTilesTests {
  @Test func startTilesFollowSetup() {
    #expect(StartTile.tiles(isSetUp: true).map(\.kind) == [.newProject, .open, .connectAgent])
    #expect(StartTile.tiles(isSetUp: true).map(\.prominent) == [true, false, false])
    #expect(StartTile.tiles(isSetUp: false).map(\.kind) == [.setUp, .newProject, .open])
    #expect(StartTile.tiles(isSetUp: false).map(\.prominent) == [true, false, false])
    #expect(StartTile.tiles(isSetUp: false).map(\.dimmed) == [false, true, false])
  }
}

/// Search from Projects reaches the sample apps too.
@MainActor
struct ProjectsSearchTests {
  @Test func searchFromRecentFindsSamples() throws {
    let samples = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../../Samples").standardizedFileURL
    let catalog = try SampleCatalog.load(from: samples.appendingPathComponent("catalog.json"))
    let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let installer = SampleInstaller(bundledSamples: samples, cache: base.appendingPathComponent("cache"), registry: base.appendingPathComponent("opened.json"))
    let model = ProjectsModel(library: SampleLibrary(catalog: catalog, catalogFolder: samples, installer: installer, manifest: nil, root: base))
    #expect(model.isFirstLaunch)
    model.search = "chat"
    #expect(!model.isFirstLaunch)
    #expect(model.matchingSamples.map(\.sample.id) == ["chat"])
  }
}

/// The icon the Finder shows for a project, which the Projects window shows too.
struct FinderIconTests {
  static let blue = IconPixel(RGBColor(hex: "0000FF")!)

  static func icon(_ name: String, fileType: String?, pixel: IconPixel = blue) -> IconDefinition {
    var bitmap = IconBitmap(size: 32)
    bitmap[3, 4] = pixel
    return IconDefinition(name: name, resourceID: 128, large: IconLayerStack(size: 32, bitmap: bitmap), fileType: fileType)
  }

  static func document(icons: [IconDefinition]) throws -> URL {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("finder-icon-" + UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    var project = BeigeProject(appInfo: AppInfo(name: "Iconic", creator: "ICON"))
    project.icons = icons
    let url = dir.appendingPathComponent("Iconic.beige")
    try JSONEncoder().encode(project).write(to: url)
    return url
  }

  @Test func theAppIconComesFirstThenAnyTypedIcon() {
    let red = IconPixel(RGBColor(hex: "FF0000")!)
    var project = BeigeProject(appInfo: AppInfo(name: "X"))
    project.icons = [Self.icon("Loose", fileType: nil, pixel: red), Self.icon("Doc", fileType: "TEXT", pixel: red), Self.icon("App", fileType: "APPL")]
    #expect(project.finderIcon?.name == "App")
    project.icons.removeLast()
    // An extension's icon is typed INIT, a control panel's cdev: the first typed icon stands in.
    #expect(project.finderIcon?.name == "Doc")
    project.icons = [Self.icon("Loose", fileType: nil)]
    #expect(project.finderIcon == nil)
  }

  @Test func recentProjectsCarryTheirFinderIcon() throws {
    let url = try Self.document(icons: [Self.icon("App", fileType: "APPL")])
    defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    let defaults = try #require(UserDefaults(suiteName: "finder-icon-" + UUID().uuidString))
    let project = try #require(RecentProjects(urls: [url], defaults: defaults, manifest: nil).projects.first)
    #expect(project.icon?[3, 4] == Self.blue)
  }

  @MainActor @Test func samplesLoadTheirIconFromTheirDocument() throws {
    let url = try Self.document(icons: [Self.icon("App", fileType: "APPL")])
    defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    let sample = CatalogSample(
      id: "iconic", name: "Iconic", summary: "", description: "", sdk: "0.2.0",
      source: SampleSource(repository: "file:///nowhere", path: "x", commit: String(repeating: "a", count: 40)))
    #expect(SampleEntry(sample: sample, state: .bundled, documentURL: url).finderIcon()?[3, 4] == Self.blue)
    #expect(SampleEntry(sample: sample, state: .catalog).finderIcon() == nil)
  }

  @Test func aProjectWithoutAnIconShowsTheGenericApplication() {
    let own = Self.icon("App", fileType: "APPL").large.flattened()
    #expect(FinderIconView.shown(own) == own)
    #expect(FinderIconView.shown(nil) == IconTemplate.application.render(size: 32, options: .init()))
  }
}
