import Foundation
import Testing

@testable import BeigeEnvironment

private func manifestData(root: String, version: Int = 1, emulator: Bool = false) throws -> Data {
  var json: [String: Any] = [
    "schemaVersion": version,
    "sdkRoot": root,
    "cmakeExecutable": "\(root)/bin/cmake",
    "swiftExecutable": "\(root)/bin/swift",
    "hostCompilerExecutable": "\(root)/bin/clang++",
    "toolchainFile": "\(root)/toolchain.cmake",
    "compilerExecutable": "\(root)/bin/compiler",
    "rezExecutable": "\(root)/bin/Rez",
    "multiversalIncludes": "\(root)/headers",
    "fontFile": "\(root)/font.ttf",
  ]
  if emulator {
    json["emulator"] = [
      "executable": "\(root)/bin/BasiliskII",
      "launchScript": "\(root)/launch_app.py",
      "pythonExecutable": "\(root)/bin/python3",
      "preferencesFile": "\(root)/prefs",
      "romFile": "\(root)/rom",
      "systemDisk": "\(root)/system.dsk",
      "sharedDirectory": "\(root)/shared",
    ]
  }
  return try JSONSerialization.data(withJSONObject: json)
}

@Test func rejectsUnknownSchemaAndRelativePaths() throws {
  #expect(throws: ManifestError.self) {
    try EnvironmentManifest.decode(manifestData(root: "/tmp/sdk", version: 2))
  }
  #expect(throws: ManifestError.self) {
    try EnvironmentManifest.decode(manifestData(root: "relative/sdk"))
  }
  #expect(throws: ManifestError.self) {
    try EnvironmentManifest.decode(manifestData(root: "~/sdk"))
  }
}

@Test func malformedManifestDoesNotBecomeDefaultConfiguration() {
  #expect(throws: DecodingError.self) {
    try EnvironmentManifest.decode(Data("{\"schemaVersion\":1}".utf8))
  }
}

@Test func existingSDKPathsAreNeverAssumedToBeInstallerOwned() throws {
  let legacy = try EnvironmentManifest.decode(manifestData(root: "/tmp/developer-sdk"))
  #expect(!legacy.isManagedSDK)
  var json = try #require(
    JSONSerialization.jsonObject(with: manifestData(root: "/tmp/sdk")) as? [String: Any])
  json["sdkMode"] = "localCheckout"
  let local = try EnvironmentManifest.decode(JSONSerialization.data(withJSONObject: json))
  #expect(!local.isManagedSDK)
  json["sdkMode"] = "managed"
  let managed = try EnvironmentManifest.decode(JSONSerialization.data(withJSONObject: json))
  #expect(managed.isManagedSDK)
}

@Test func missingFilesBlockCapabilities() throws {
  let manifest = try EnvironmentManifest.decode(manifestData(root: "/nonexistent/\(UUID())"))
  let report = EnvironmentDoctor.inspect(manifest)
  #expect(report.capabilities.allSatisfy { $0.status == .blocked })
  #expect(report.capabilities.first { $0.id == "build" }!.blockers.contains("compiler"))
  #expect(report.capabilities.first { $0.id == "run" }!.blockers.contains("emulator.configuration"))
}

@Test func discoveredFilesNeverEstablishReadinessAndEmulatorIsIndependent() throws {
  let fm = FileManager.default
  let root = fm.temporaryDirectory.appendingPathComponent("Classic SDK \(UUID())")
  defer { try? fm.removeItem(at: root) }
  let manifest = try EnvironmentManifest.decode(manifestData(root: root.path, emulator: true))
  // Materialize exactly the inventory, using inert executables. The doctor must not execute them.
  for check in EnvironmentDoctor.inspect(manifest).checks {
    guard let path = check.path else { continue }
    let url = URL(fileURLWithPath: path)
    if check.id == "emulator.shared" || check.id == "emulator.sharedWritable" {
      try fm.createDirectory(at: url, withIntermediateDirectories: true)
    } else {
      try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
      try Data("not an executable or a valid resource".utf8).write(to: url)
      try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path)
    }
  }
  let report = EnvironmentDoctor.inspect(manifest)
  #expect(report.checks.allSatisfy { $0.available })
  #expect(report.capabilities.allSatisfy { $0.status == .unverified })

  var withoutEmulator = manifest
  withoutEmulator.emulator = nil
  let partial = EnvironmentDoctor.inspect(withoutEmulator)
  #expect(partial.capabilities.first { $0.id == "build" }!.status == .unverified)
  #expect(partial.capabilities.first { $0.id == "preview" }!.status == .unverified)
  #expect(partial.capabilities.first { $0.id == "run" }!.status == .blocked)

  // A directory at an executable path cannot count as an installed tool.
  try fm.removeItem(atPath: manifest.compilerExecutable)
  try fm.createDirectory(atPath: manifest.compilerExecutable, withIntermediateDirectories: true)
  let broken = EnvironmentDoctor.inspect(manifest)
  #expect(broken.checks.first { $0.id == "compiler" }!.available == false)
  #expect(broken.capabilities.first { $0.id == "build" }!.status == .blocked)
  #expect(broken.capabilities.first { $0.id == "preview" }!.status == .unverified)
}
