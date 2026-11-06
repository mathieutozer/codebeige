import Foundation
import Testing

import BeigeBrand
@testable import BeigeEnvironment

/// The SDK's shared version cases: ClassicSDK/Tests/Version/cases.json.
private let casesURL = URL(fileURLWithPath: #filePath)
  .deletingLastPathComponent().appendingPathComponent("../../../../ClassicSDK/Tests/Version/cases.json")
  .standardizedFileURL

/// A temporary installation: a default SDK folder and a Code Beige root with sdks/.
private struct Installation {
  let base: URL
  var root: URL { base.appendingPathComponent("codebeige") }

  init() throws {
    base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: base.appendingPathComponent("codebeige/sdks"), withIntermediateDirectories: true)
  }

  func remove() { try? FileManager.default.removeItem(at: base) }

  @discardableResult
  func sdk(_ url: URL, _ version: String?) throws -> URL {
    try FileManager.default.createDirectory(at: url.appendingPathComponent("cmake"), withIntermediateDirectories: true)
    if let version { try Data((version + "\n").utf8).write(to: url.appendingPathComponent("VERSION")) }
    return url
  }

  @discardableResult
  func managed(_ name: String, _ version: String?, receipt: Bool = true) throws -> URL {
    let url = try sdk(root.appendingPathComponent("sdks/\(name)"), version)
    if receipt { try Data("{}".utf8).write(to: root.appendingPathComponent("sdks/\(name).json")) }
    return url
  }

  func manifest(default version: String?) throws -> EnvironmentManifest {
    let sdk = try sdk(base.appendingPathComponent("default-sdk"), version)
    let json: [String: Any] = [
      "schemaVersion": 1, "sdkRoot": sdk.path, "cmakeExecutable": "/usr/bin/cmake",
      "swiftExecutable": "/usr/bin/swift", "hostCompilerExecutable": "/usr/bin/clang++",
      "toolchainFile": "/t/toolchain.cmake", "compilerExecutable": "/t/g++", "rezExecutable": "/t/Rez",
      "multiversalIncludes": "/t/CIncludes", "fontFile": "/t/font.ttf",
    ]
    return try EnvironmentManifest.decode(JSONSerialization.data(withJSONObject: json))
  }

  @discardableResult
  func project(_ name: String = "p", pin: String? = nil, document: String = "App.beige") throws -> URL {
    let folder = base.appendingPathComponent(name)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    var json: [String: Any] = ["version": 2, "appInfo": ["name": "App"]]
    if let pin { json["sdk"] = pin }
    try JSONSerialization.data(withJSONObject: json).write(to: folder.appendingPathComponent(document))
    return folder
  }
}

struct SDKResolverTests {
  @Test func casesMatchSharedTable() throws {
    let cases = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: casesURL)) as? [String: Any])
    let parse = try #require(cases["parse"] as? [[String: Any]])
    for row in parse {
      let text = try #require(row["text"] as? String)
      let expected = (row["version"] as? [Int]).map { SDKVersion(major: $0[0], minor: $0[1], patch: $0[2]) }
      #expect(SDKVersion(text) == expected, "parse \(text)")
    }
    let compatible = try #require(cases["compatible"] as? [[String: Any]])
    for row in compatible {
      let pin = try #require(SDKVersion(row["pin"] as? String ?? ""))
      let sdk = try #require(SDKVersion(row["sdk"] as? String ?? ""))
      #expect(pin.isSatisfied(by: sdk) == (row["compatible"] as? Bool), "pin \(pin) with SDK \(sdk)")
    }
    #expect(parse.count + compatible.count == 18)
  }

  @Test func documentFromCMakeLists() throws {
    let installation = try Installation()
    defer { installation.remove() }
    let project = try installation.project(document: "A.beige")
    try installation.project(document: "B.beige")
    try Data("set(CODE_BEIGE_DOCUMENT [=[B.beige]=])\n".utf8).write(to: project.appendingPathComponent("CMakeLists.txt"))
    #expect(SDKResolver.documentURL(inProject: project)?.lastPathComponent == "B.beige")
  }

  @Test func documentSingleBeigeFile() throws {
    let installation = try Installation()
    defer { installation.remove() }
    let project = try installation.project(document: "A.beige")
    #expect(SDKResolver.documentURL(inProject: project)?.lastPathComponent == "A.beige")
  }

  @Test func documentFileNamesUseTheBeigeExtension() {
    #expect(DocumentFile.pathExtension == "beige")
    #expect(DocumentFile.name("Star Wars") == "Star Wars.beige")
    #expect(DocumentFile.isDocument("Star Wars.beige"))
    #expect(DocumentFile.isDocument(URL(fileURLWithPath: "/x/Old.BEIGE")))
    #expect(!DocumentFile.isDocument("notes.json"))
    #expect(!DocumentFile.isDocument(".codebeige-sample"))
  }

  @Test func twoDocumentsWithoutCMakeNameIsUnpinned() throws {
    let installation = try Installation()
    defer { installation.remove() }
    let project = try installation.project(pin: "0.9.0", document: "A.beige")
    try installation.project(pin: "0.9.0", document: "B.beige")
    #expect(SDKResolver.documentURL(inProject: project) == nil)
    let manifest = try installation.manifest(default: "0.2.0")
    let resolution = SDKResolver.resolve(project: project, root: installation.root, manifest: manifest)
    guard case let .resolved(sdk, pin) = resolution else { Issue.record("\(resolution)"); return }
    #expect(sdk.root == manifest.sdkRoot)
    #expect(pin == nil)
  }

  @Test func resolveUnpinnedUsesDefault() throws {
    let installation = try Installation()
    defer { installation.remove() }
    let project = try installation.project()
    let manifest = try installation.manifest(default: "0.2.0")
    try installation.managed("0123456789abcdef", "0.5.0")
    let resolution = SDKResolver.resolve(project: project, root: installation.root, manifest: manifest)
    guard case let .resolved(sdk, pin) = resolution else { Issue.record("\(resolution)"); return }
    #expect(sdk.root == manifest.sdkRoot)
    #expect(sdk.version == SDKVersion("0.2.0"))
    #expect(pin == nil)
  }

  @Test func resolvePrefersCompatibleDefault() throws {
    let installation = try Installation()
    defer { installation.remove() }
    let project = try installation.project(pin: "0.2.0")
    let manifest = try installation.manifest(default: "0.2.4")
    try installation.managed("0123456789abcdef", "0.2.9")
    let resolution = SDKResolver.resolve(project: project, root: installation.root, manifest: manifest)
    guard case let .resolved(sdk, pin) = resolution else { Issue.record("\(resolution)"); return }
    #expect(sdk.root == manifest.sdkRoot)
    #expect(sdk.version == SDKVersion("0.2.4"))
    #expect(pin == SDKVersion("0.2.0"))
  }

  @Test func resolveFallsBackToHighestCompatibleManaged() throws {
    let installation = try Installation()
    defer { installation.remove() }
    let project = try installation.project(pin: "0.2.0")
    let manifest = try installation.manifest(default: "0.3.0")
    try installation.managed("1111111111111111", "0.2.1")
    let newest = try installation.managed("2222222222222222", "0.2.7")
    let resolution = SDKResolver.resolve(project: project, root: installation.root, manifest: manifest)
    guard case let .resolved(sdk, _) = resolution else { Issue.record("\(resolution)"); return }
    #expect(sdk.root == newest.path)
    #expect(sdk.version == SDKVersion("0.2.7"))
  }

  @Test func managedWithoutReceiptIgnored() throws {
    let installation = try Installation()
    defer { installation.remove() }
    let manifest = try installation.manifest(default: "0.2.0")
    let unfinished = try installation.managed("0123456789abcdef", "0.2.5", receipt: false)
    let roots = SDKResolver.installed(root: installation.root, manifest: manifest).map(\.root)
    #expect(!roots.contains(unfinished.path))
    #expect(roots == [manifest.sdkRoot])
  }

  @Test func missingVersionFileIs010() throws {
    let installation = try Installation()
    defer { installation.remove() }
    let old = try installation.sdk(installation.base.appendingPathComponent("old"), nil)
    #expect(SDKResolver.version(atRoot: old.path) == SDKVersion("0.1.0"))
    let manifest = try installation.manifest(default: "0.2.0")
    let managed = try installation.managed("0123456789abcdef", nil)
    let entries = SDKResolver.installed(root: installation.root, manifest: manifest)
    let entry = try #require(entries.first { $0.root == managed.path })
    #expect(entry.version == .unversioned)
    #expect(!entry.isDefault)
    #expect(entries.first { $0.root == manifest.sdkRoot }?.isDefault == true)
  }

  @Test func noCompatibleSDKMessage() throws {
    let installation = try Installation()
    defer { installation.remove() }
    let project = try installation.project(pin: "0.2.0")
    let manifest = try installation.manifest(default: "0.3.0")
    try installation.managed("0123456789abcdef", nil)
    try installation.managed("1111111111111111", nil)  // listed once
    let resolution = SDKResolver.resolve(project: project, root: installation.root, manifest: manifest)
    #expect(
      resolution == .failed(
        "This project needs Classic SDK 0.2 (its document says \"sdk\": \"0.2.0\"), and none installed fits: "
          + "0.3.0 (default), 0.1.0. In Code Beige, Project › General › Classic SDK › Use 0.3.0 moves it to the "
          + "installed SDK."))
  }

  @Test func newerPinThanInstalledMessage() throws {
    let installation = try Installation()
    defer { installation.remove() }
    let project = try installation.project(pin: "0.3.0")
    let resolution = SDKResolver.resolve(
      project: project, root: installation.root, manifest: try installation.manifest(default: "0.2.0"))
    #expect(
      resolution == .failed(
        "This project needs Classic SDK 0.3 (its document says \"sdk\": \"0.3.0\"), and none installed fits: "
          + "0.2.0 (default). It needs a newer Code Beige, one with Classic SDK 0.3."))
  }

  @Test func invalidPinMessage() throws {
    let installation = try Installation()
    defer { installation.remove() }
    let project = try installation.project(pin: "latest")
    let resolution = SDKResolver.resolve(
      project: project, root: installation.root, manifest: try installation.manifest(default: "0.2.0"))
    #expect(resolution == .failed("The document's \"sdk\" is \"latest\"; it should be a version like \"0.2.0\"."))
  }
}

/// What Project › General's Classic SDK section and codebeige_status show.
struct SDKPinSummaryTests {
  @Test func unpinnedOffersPinToDefault() throws {
    let installation = try Installation()
    defer { installation.remove() }
    let manifest = try installation.manifest(default: "0.2.0")
    let summary = SDKPinSummary.make(pin: nil, manifest: manifest, root: installation.root)
    #expect(summary.pinned == nil)
    #expect(summary.buildsWith?.root == manifest.sdkRoot)
    #expect(summary.problem == nil)
    #expect(summary.action == .pin(SDKVersion(major: 0, minor: 2, patch: 0)))
  }

  @Test func satisfiedPinOffersNothing() throws {
    let installation = try Installation()
    defer { installation.remove() }
    let manifest = try installation.manifest(default: "0.2.4")
    let summary = SDKPinSummary.make(pin: "0.2.0", manifest: manifest, root: installation.root)
    #expect(summary.pinned == "0.2.0")
    #expect(summary.buildsWith?.version == SDKVersion("0.2.4"))
    #expect(summary.action == nil)
  }

  @Test func newerDefaultOffersUse() throws {
    let installation = try Installation()
    defer { installation.remove() }
    let manifest = try installation.manifest(default: "0.3.0")
    let older = try installation.managed("2222222222222222", "0.2.7")
    let summary = SDKPinSummary.make(pin: "0.2.0", manifest: manifest, root: installation.root)
    #expect(summary.buildsWith?.root == older.path)
    #expect(summary.problem == nil)
    #expect(summary.action == .use(SDKVersion(major: 0, minor: 3, patch: 0)))
  }

  @Test func unfittablePinShowsProblemAndUse() throws {
    let installation = try Installation()
    defer { installation.remove() }
    let manifest = try installation.manifest(default: "0.3.0")
    let summary = SDKPinSummary.make(pin: "0.2.0", manifest: manifest, root: installation.root)
    #expect(summary.buildsWith == nil)
    #expect(summary.problem?.hasPrefix("This project needs Classic SDK 0.2") == true)
    #expect(summary.action == .use(SDKVersion(major: 0, minor: 3, patch: 0)))
  }

  @Test func pinNewerThanInstalledOffersNoDowngrade() throws {
    let installation = try Installation()
    defer { installation.remove() }
    let manifest = try installation.manifest(default: "0.2.0")
    let summary = SDKPinSummary.make(pin: "0.3.0", manifest: manifest, root: installation.root)
    #expect(summary.problem?.hasSuffix("It needs a newer Code Beige, one with Classic SDK 0.3.") == true)
    #expect(summary.action == nil)
  }

  @Test func noManifestShowsThePinOnly() {
    let summary = SDKPinSummary.make(pin: "0.2.0", manifest: nil)
    #expect(summary.pinned == "0.2.0")
    #expect(!summary.isSetUp)
    #expect(summary.buildsWith == nil && summary.problem == nil && summary.action == nil)
  }
}
