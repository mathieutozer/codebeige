import Foundation
import Testing

@testable import BeigeEnvironment

/// A scratch folder with a git repository holding a sample, a bundled-samples
/// folder, and Code Beige's caches.
private struct Fixture {
  let base = FileManager.default.temporaryDirectory.appendingPathComponent("sample-installer-" + UUID().uuidString)
  var repository: URL { base.appendingPathComponent("repo") }
  var bundled: URL { base.appendingPathComponent("bundled") }
  var cache: URL { base.appendingPathComponent("cache") }
  var registry: URL { base.appendingPathComponent("opened-samples.json") }
  var projects: URL { base.appendingPathComponent("projects") }
  /// The commit the sample is pinned to: not the branch tip, so a server that
  /// refuses unadvertised commits can't hand it over by itself.
  var commit = ""

  init(documentPin: String? = nil) throws {
    try FileManager.default.createDirectory(at: repository.appendingPathComponent("apps/Demo"), withIntermediateDirectories: true)
    try git(["init", "-q", "-b", "main"])
    var document: [String: Any] = ["version": 2, "appInfo": ["name": "Demo"], "menus": []]
    if let documentPin { document["sdk"] = documentPin }
    try JSONSerialization.data(withJSONObject: document).write(to: repository.appendingPathComponent("apps/Demo/Demo.beige"))
    try Data("int main() { return 0; }\n".utf8).write(to: repository.appendingPathComponent("apps/Demo/main.cpp"))
    try FileManager.default.createDirectory(at: repository.appendingPathComponent("Samples/catalog-images"), withIntermediateDirectories: true)
    // The catalog in the repository names a commit of its own; only its ids matter here.
    var listed = sample(bundled: nil)
    listed.source.commit = String(repeating: "c", count: 40)
    try JSONEncoder().encode(SampleCatalog(samples: [listed])).write(to: repository.appendingPathComponent("Samples/catalog.json"))
    try Data([0x89, 0x50]).write(to: repository.appendingPathComponent("Samples/catalog-images/demo.png"))
    try git(["add", "-A"])
    try git(["-c", "user.email=t@t", "-c", "user.name=t", "commit", "-q", "-m", "one"])
    commit = try git(["rev-parse", "HEAD"])
    try Data("// later\n".utf8).write(to: repository.appendingPathComponent("apps/Demo/later.cpp"))
    try git(["add", "-A"])
    try git(["-c", "user.email=t@t", "-c", "user.name=t", "commit", "-q", "-m", "two"])
  }

  func remove() { try? FileManager.default.removeItem(at: base) }

  @discardableResult
  func git(_ arguments: [String]) throws -> String {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
    process.arguments = ["-C", repository.path] + arguments
    let out = Pipe()
    process.standardOutput = out
    process.standardError = Pipe()
    try process.run()
    process.waitUntilExit()
    return String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
      .trimmingCharacters(in: .whitespacesAndNewlines)
  }

  func sample(bundled: String?) -> CatalogSample {
    CatalogSample(
      id: "demo", name: "Demo", summary: "A demo.", description: "A demo app.", image: "catalog-images/demo.png",
      sdk: "0.2.0", source: SampleSource(repository: "file://" + repository.path, path: "apps/Demo", commit: commit, bundled: bundled))
  }

  func installer(git: String = "/usr/bin/git") -> SampleInstaller {
    SampleInstaller(bundledSamples: bundled, cache: cache, registry: registry, git: git)
  }

  /// A git that speaks protocol v0, whose servers refuse a commit that isn't a branch tip.
  func refusingGit() throws -> String {
    let script = base.appendingPathComponent("git-v0")
    try Data("#!/bin/sh\nexec /usr/bin/git -c protocol.version=0 \"$@\"\n".utf8).write(to: script)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
    return script.path
  }

  func pin(of document: URL) throws -> String? {
    (try JSONSerialization.jsonObject(with: Data(contentsOf: document)) as? [String: Any])?["sdk"] as? String
  }
}

struct SampleInstallerTests {
  @Test func installsBundledCopy() throws {
    let fixture = try Fixture()
    defer { fixture.remove() }
    try FileManager.default.createDirectory(at: fixture.bundled.appendingPathComponent("Demo"), withIntermediateDirectories: true)
    try Data("{\"version\": 2}".utf8).write(to: fixture.bundled.appendingPathComponent("Demo/Demo.beige"))
    try Data("bundled\n".utf8).write(to: fixture.bundled.appendingPathComponent("Demo/bundled.txt"))
    let document = try fixture.installer().install(fixture.sample(bundled: "Demo"), into: fixture.projects)
    #expect(document.path == fixture.projects.appendingPathComponent("Demo/Demo.beige").path)
    #expect(FileManager.default.fileExists(atPath: fixture.projects.appendingPathComponent("Demo/bundled.txt").path))
  }

  @Test func installsFromGitAtCommit() throws {
    let fixture = try Fixture()
    defer { fixture.remove() }
    let document = try fixture.installer().install(fixture.sample(bundled: nil), into: fixture.projects)
    let folder = document.deletingLastPathComponent()
    #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent("main.cpp").path))
    // At the pinned commit, not the branch tip.
    #expect(!FileManager.default.fileExists(atPath: folder.appendingPathComponent("later.cpp").path))
  }

  @Test func installsFromGitWhenShallowFetchByCommitIsRefused() throws {
    let fixture = try Fixture()
    defer { fixture.remove() }
    let document = try fixture.installer(git: try fixture.refusingGit()).install(fixture.sample(bundled: nil), into: fixture.projects)
    #expect(FileManager.default.fileExists(atPath: document.deletingLastPathComponent().appendingPathComponent("main.cpp").path))
    #expect(!FileManager.default.fileExists(atPath: document.deletingLastPathComponent().appendingPathComponent("later.cpp").path))
  }

  @Test func missingBundledFolderFallsBackToGit() throws {
    let fixture = try Fixture()
    defer { fixture.remove() }
    let document = try fixture.installer().install(fixture.sample(bundled: "NotInThisBuild"), into: fixture.projects)
    #expect(FileManager.default.fileExists(atPath: document.deletingLastPathComponent().appendingPathComponent("main.cpp").path))
  }

  @Test func secondInstallGetsTheNextName() throws {
    let fixture = try Fixture()
    defer { fixture.remove() }
    let installer = fixture.installer()
    let first = try installer.install(fixture.sample(bundled: nil), into: fixture.projects)
    let second = try installer.install(fixture.sample(bundled: nil), into: fixture.projects)
    #expect(first.deletingLastPathComponent().lastPathComponent == "Demo")
    #expect(second.deletingLastPathComponent().lastPathComponent == "Demo 2")
  }

  @Test func stampsTheSDKPinWhenTheDocumentHasNone() throws {
    let fixture = try Fixture()
    defer { fixture.remove() }
    let document = try fixture.installer().install(fixture.sample(bundled: nil), into: fixture.projects)
    #expect(try fixture.pin(of: document) == "0.2.0")
  }

  @Test func keepsAnExistingPin() throws {
    let fixture = try Fixture(documentPin: "0.2.3")
    defer { fixture.remove() }
    let document = try fixture.installer().install(fixture.sample(bundled: nil), into: fixture.projects)
    #expect(try fixture.pin(of: document) == "0.2.3")
  }

  @Test func recordsOpenedFolders() throws {
    let fixture = try Fixture()
    defer { fixture.remove() }
    let installer = fixture.installer()
    let document = try installer.install(fixture.sample(bundled: nil), into: fixture.projects)
    #expect(installer.openedFolders() == ["demo": document.deletingLastPathComponent().path])
  }

  @Test func installsFromTheSDKFolderWithoutBuildOutput() throws {
    let fixture = try Fixture()
    defer { fixture.remove() }
    let sdk = fixture.base.appendingPathComponent("sdk")
    let link = sdk.appendingPathComponent("Link")
    try FileManager.default.createDirectory(at: link.appendingPathComponent("build-beige-debug"), withIntermediateDirectories: true)
    try Data("{\"version\": 2}".utf8).write(to: link.appendingPathComponent("BeigeLink.beige"))
    try Data("int main() {}\n".utf8).write(to: link.appendingPathComponent("main.cpp"))
    try Data("built".utf8).write(to: link.appendingPathComponent("build-beige-debug/BeigeLink.APPL"))
    var sample = fixture.sample(bundled: nil)
    sample.source.sdkFolder = "Link"
    let document = try fixture.installer().install(sample, into: fixture.projects, sdkRoot: sdk.path)
    let folder = document.deletingLastPathComponent()
    #expect(document.lastPathComponent == "BeigeLink.beige")
    #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent("main.cpp").path))
    #expect(!FileManager.default.fileExists(atPath: folder.appendingPathComponent("build-beige-debug").path))
  }

  @Test func refreshReadsTheCatalogFromTheRepository() throws {
    let fixture = try Fixture()
    defer { fixture.remove() }
    let folder = fixture.base.appendingPathComponent("catalog")
    let catalog = try SampleCatalogUpdater.refresh(repository: "file://" + fixture.repository.path, branch: "main", into: folder)
    #expect(catalog.samples.map(\.id) == ["demo"])
    #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent("catalog.json").path))
    #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent("catalog-images/demo.png").path))
  }

  @Test func brokenRefreshKeepsTheBundledCatalog() throws {
    let fixture = try Fixture()
    defer { fixture.remove() }
    let folder = fixture.base.appendingPathComponent("catalog")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try Data("previous".utf8).write(to: folder.appendingPathComponent("catalog.json"))
    try Data("not a catalog".utf8).write(to: fixture.repository.appendingPathComponent("Samples/catalog.json"))
    try fixture.git(["-c", "user.email=t@t", "-c", "user.name=t", "commit", "-q", "-am", "broken"])
    #expect(throws: (any Error).self) {
      try SampleCatalogUpdater.refresh(repository: "file://" + fixture.repository.path, branch: "main", into: folder)
    }
    #expect(try String(contentsOf: folder.appendingPathComponent("catalog.json"), encoding: .utf8) == "previous")
  }
}
