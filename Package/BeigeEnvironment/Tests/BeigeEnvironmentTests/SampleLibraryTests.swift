import Foundation
import Testing

@testable import BeigeEnvironment

private func scratch() throws -> URL {
  let url = FileManager.default.temporaryDirectory.appendingPathComponent("sample-library-" + UUID().uuidString)
  try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
  return url
}

/// An environment whose SDK is `version`.
private func manifest(in base: URL, sdk version: String) throws -> EnvironmentManifest {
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

private func sample(_ id: String, name: String, sdk: String = "0.2.0", bundled: String? = nil) -> CatalogSample {
  CatalogSample(
    id: id, name: name, summary: "", description: "", sdk: sdk,
    source: SampleSource(repository: "file:///nowhere", path: "x", commit: String(repeating: "a", count: 40), bundled: bundled))
}

private func library(_ samples: [CatalogSample], base: URL, sdk: String = "0.2.0") throws -> SampleLibrary {
  let installer = SampleInstaller(
    bundledSamples: base.appendingPathComponent("bundled"), cache: base.appendingPathComponent("cache"),
    registry: base.appendingPathComponent("opened.json"))
  return SampleLibrary(
    catalog: SampleCatalog(samples: samples), catalogFolder: base, installer: installer,
    manifest: try manifest(in: base, sdk: sdk), root: base.appendingPathComponent("codebeige"))
}

struct SampleLibraryTests {
  let emulator = MachineSpec(name: "Emulator", screenWidth: 1024, screenHeight: 768, colorBits: 32, ramMB: 64)
  let kit = MachineSpec(name: "Chonky Eink", screenWidth: 480, screenHeight: 270, colorBits: 1, ramMB: 6)

  @Test func colorRequirementRejectsOneBit() {
    let color = SampleRequirements(color: true)
    #expect(SampleCompatibility.check(color, on: emulator) == nil)
    #expect(SampleCompatibility.check(color, on: kit) == "1-bit screen")
  }

  @Test func memoryAndScreenReasons() {
    let workbench = SampleRequirements(color: true, memoryKB: 8192, minimumMemoryKB: 4096, screenWidth: 512, screenHeight: 384)
    #expect(SampleCompatibility.check(workbench, on: kit) == "1-bit screen, 480 × 270 screen")
    let small = MachineSpec(name: "Plus", screenWidth: 512, screenHeight: 342, colorBits: 8, ramMB: 4)
    #expect(SampleCompatibility.check(SampleRequirements(minimumMemoryKB: 8192, screenHeight: 384), on: small) == "4 MB of RAM, 512 × 342 screen")
  }

  @Test func basiliskDepthsFollowItsOwnRules() {
    // BasiliskII honours 8, 15/16 and 24/32; anything else (0, 1, ...) is the host's millions of colors.
    #expect([0, 1, 2, 4, 8, 15, 16, 24, 32].map(SampleCompatibility.basiliskColorBits) == [32, 32, 32, 32, 8, 16, 16, 32, 32])
  }

  @Test func newerPinIsUpdateBeige() throws {
    let base = try scratch()
    defer { try? FileManager.default.removeItem(at: base) }
    let lib = try library([sample("future", name: "Future", sdk: "0.3.0")], base: base)
    let entry = try #require(lib.entries().first)
    guard case let .needsNewerBeige(message) = entry.state else { Issue.record("\(entry.state)"); return }
    #expect(message.contains("It needs a newer Code Beige"))
    #expect(throws: SampleInstallError.self) { try lib.install(entry, into: base.appendingPathComponent("projects")) }
  }

  @Test func bundledEntryIsBundledOnlyWhenTheFolderExists() throws {
    let base = try scratch()
    defer { try? FileManager.default.removeItem(at: base) }
    try FileManager.default.createDirectory(at: base.appendingPathComponent("bundled/Here"), withIntermediateDirectories: true)
    let lib = try library([sample("here", name: "Here", bundled: "Here"), sample("gone", name: "Gone", bundled: "Gone")], base: base)
    #expect(lib.entries().map(\.state) == [.bundled, .catalog])
  }

  @Test func sdkFolderSampleIsBundledWhenTheSDKHasIt() throws {
    let base = try scratch()
    defer { try? FileManager.default.removeItem(at: base) }
    let lib = try library([sample("link", name: "Beige Link"), sample("gone", name: "Gone")], base: base)
    // The fixture's SDK (base/sdk) has a Link folder, not a Gone one.
    try FileManager.default.createDirectory(at: base.appendingPathComponent("sdk/Link"), withIntermediateDirectories: true)
    var withFolders = lib
    withFolders.catalog.samples[0].source.sdkFolder = "Link"
    withFolders.catalog.samples[1].source.sdkFolder = "Gone"
    #expect(withFolders.entries().map(\.state) == [.bundled, .catalog])
  }

  /// Where each sample's document already is, without fetching anything: the
  /// bundle, the SDK, the cached checkout, or else the copy the user opened.
  @Test func entriesFindTheirDocumentsWithoutFetching() throws {
    let base = try scratch()
    defer { try? FileManager.default.removeItem(at: base) }
    let files = FileManager.default
    func document(_ folder: String, _ name: String) throws -> URL {
      let dir = base.appendingPathComponent(folder)
      try files.createDirectory(at: dir, withIntermediateDirectories: true)
      let url = dir.appendingPathComponent(name)
      try Data("{}".utf8).write(to: url)
      return url
    }
    let bundled = try document("bundled/Here", "Here.beige")
    let sdk = try document("sdk/Link", "BeigeLink.beige")
    let commit = String(repeating: "a", count: 40)
    let cached = try document("cache/fetched-\(commit.prefix(12))/x", "Fetched.beige")
    try Data().write(to: base.appendingPathComponent("cache/fetched-\(commit.prefix(12))/.codebeige-sample"))
    let opened = try document("projects/Workbench", "Workbench.beige")
    try JSONEncoder().encode(["opened": opened.deletingLastPathComponent().path]).write(to: base.appendingPathComponent("opened.json"))

    var link = sample("link", name: "Beige Link")
    link.source.sdkFolder = "Link"
    let lib = try library(
      [sample("here", name: "Here", bundled: "Here"), link, sample("fetched", name: "Fetched"), sample("opened", name: "Opened"),
       sample("nowhere", name: "Nowhere")],
      base: base)
    let expected: [URL?] = [bundled, sdk, cached, opened, nil]
    #expect(lib.entries().map { $0.documentURL?.standardizedFileURL } == expected.map { $0?.standardizedFileURL })
  }

  @Test func entryMatchesIdOrName() throws {
    let base = try scratch()
    defer { try? FileManager.default.removeItem(at: base) }
    let lib = try library([sample("star-wars", name: "Star Wars")], base: base)
    #expect(lib.entry(matching: "star-wars")?.sample.id == "star-wars")
    #expect(lib.entry(matching: "STAR WARS")?.sample.id == "star-wars")
    #expect(lib.entry(matching: "workbench") == nil)
  }

  @Test func staleRefreshDoesNotHideANewerBundledCatalog() throws {
    let base = try scratch()
    defer { try? FileManager.default.removeItem(at: base) }
    let bundled = base.appendingPathComponent("bundled")
    let refreshed = base.appendingPathComponent("refreshed")
    for folder in [bundled, refreshed] { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
    try JSONEncoder().encode(SampleCatalog(revision: 3, samples: [sample("new", name: "New")])).write(to: bundled.appendingPathComponent("catalog.json"))
    try JSONEncoder().encode(SampleCatalog(revision: 2, samples: [sample("old", name: "Old")])).write(to: refreshed.appendingPathComponent("catalog.json"))
    let loaded = try #require(SampleLibrary.loadCatalog(bundled: bundled, refreshed: refreshed))
    #expect(loaded.catalog.samples.map(\.id) == ["new"])
  }

  @Test func loadPrefersAValidRefreshedCatalog() throws {
    let base = try scratch()
    defer { try? FileManager.default.removeItem(at: base) }
    let bundled = base.appendingPathComponent("bundled")
    let refreshed = base.appendingPathComponent("refreshed")
    for folder in [bundled, refreshed] { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
    try JSONEncoder().encode(SampleCatalog(samples: [sample("a", name: "A")])).write(to: bundled.appendingPathComponent("catalog.json"))
    try JSONEncoder().encode(SampleCatalog(samples: [sample("b", name: "B")])).write(to: refreshed.appendingPathComponent("catalog.json"))
    let fresh = try #require(SampleLibrary.loadCatalog(bundled: bundled, refreshed: refreshed))
    #expect(fresh.catalog.samples.map(\.id) == ["b"])
    #expect(fresh.folder == refreshed)
    try Data("broken".utf8).write(to: refreshed.appendingPathComponent("catalog.json"))
    let fallback = try #require(SampleLibrary.loadCatalog(bundled: bundled, refreshed: refreshed))
    #expect(fallback.catalog.samples.map(\.id) == ["a"])
    #expect(fallback.folder == bundled)
  }
}
