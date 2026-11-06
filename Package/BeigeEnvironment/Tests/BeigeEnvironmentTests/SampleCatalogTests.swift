import Foundation
import Testing

@testable import BeigeEnvironment

/// The repository's Samples folder: the catalog, its images and the bundled samples.
private let samplesFolder = URL(fileURLWithPath: #filePath)
  .deletingLastPathComponent().appendingPathComponent("../../../../Samples").standardizedFileURL

struct SampleCatalogTests {
  @Test func repositoryCatalogIsValid() throws {
    let catalog = try SampleCatalog.load(from: samplesFolder.appendingPathComponent("catalog.json"))
    #expect(!catalog.samples.isEmpty)
    #expect(Set(catalog.samples.map(\.id)).count == catalog.samples.count, "ids are unique")
    for sample in catalog.samples {
      if let bundled = sample.source.bundled {
        #expect(FileManager.default.fileExists(atPath: samplesFolder.appendingPathComponent(bundled).path), "\(sample.id): bundled folder")
      }
      if let image = sample.image {
        #expect(FileManager.default.fileExists(atPath: samplesFolder.appendingPathComponent(image).path), "\(sample.id): image")
      }
      #expect(SDKVersion(sample.sdk) != nil, "\(sample.id): sdk pin")
      #expect(sample.source.commit.wholeMatch(of: /[0-9a-f]{40}/) != nil, "\(sample.id): commit")
    }
  }

  @Test func unknownSchemaIsRejected() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
    defer { try? FileManager.default.removeItem(at: url) }
    try Data(#"{"schemaVersion": 2, "samples": []}"#.utf8).write(to: url)
    #expect(throws: SampleCatalogError.self) { try SampleCatalog.load(from: url) }
  }

  @Test func missingFileIsUnreadable() {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
    #expect(throws: SampleCatalogError.self) { try SampleCatalog.load(from: url) }
  }
}

/// A catalog can be refreshed from a remote, so its fields can't reach git's
/// options or step outside the folders they name.
struct SampleCatalogValidationTests {
  private func catalogFile(_ edit: (inout [String: Any]) -> Void) throws -> URL {
    var sample: [String: Any] = [
      "id": "demo", "name": "Demo", "summary": "", "description": "", "topics": [], "sdk": "0.2.0", "requires": [:],
      "source": ["repository": "https://example.com/demo.git", "path": "apps/Demo", "commit": String(repeating: "a", count: 40), "bundled": "Demo"],
    ]
    edit(&sample)
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
    try JSONSerialization.data(withJSONObject: ["schemaVersion": 1, "samples": [sample]]).write(to: url)
    return url
  }

  private func source(_ key: String, _ value: String) -> (inout [String: Any]) -> Void {
    { sample in var s = sample["source"] as! [String: Any]; s[key] = value; sample["source"] = s }
  }

  @Test func aValidEntryLoads() throws {
    #expect(try SampleCatalog.load(from: catalogFile { _ in }).samples.count == 1)
  }

  @Test(arguments: [
    ("repository", "--upload-pack=touch /tmp/pwned; git-upload-pack"),
    ("commit", "--upload-pack=touch /tmp/pwned"),
    ("commit", ":/../../victim"),
    ("path", "../../secret"),
    ("path", "/etc"),
    ("bundled", "../secret"),
    ("bundled", "a/b"),
    ("sdkFolder", "../../etc"),
    ("sdkFolder", "/etc"),
  ])
  func hostileSourceFieldsAreRejected(field: String, value: String) throws {
    let url = try catalogFile(source(field, value))
    #expect(throws: SampleCatalogError.self) { try SampleCatalog.load(from: url) }
  }

  @Test(arguments: [("id", "../x"), ("id", "X Y"), ("name", "../escaped"), ("name", ".hidden"), ("name", "a/b")])
  func hostileNamesAreRejected(field: String, value: String) throws {
    let url = try catalogFile { $0[field] = value }
    #expect(throws: SampleCatalogError.self) { try SampleCatalog.load(from: url) }
  }

  @Test func installerRejectsAnUnvalidatedHostileSample() throws {
    let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: base) }
    let installer = SampleInstaller(bundledSamples: base, cache: base.appendingPathComponent("cache"), registry: base.appendingPathComponent("r.json"))
    let hostile = CatalogSample(
      id: "x", name: "X", summary: "", description: "", sdk: "0.2.0",
      source: SampleSource(repository: "https://example.com/x.git", path: "../../etc", commit: String(repeating: "b", count: 40)))
    #expect(throws: SampleCatalogError.self) { try installer.install(hostile, into: base.appendingPathComponent("projects")) }
  }
}
