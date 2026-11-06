import Foundation
import BeigeBrand

/// A read-only inventory. Passing file checks does not establish tool compatibility.
public struct EnvironmentReport: Codable, Equatable, Sendable {
  public var schemaVersion = 1
  public var checks: [Check]
  public var capabilities: [Capability]

  public struct Check: Codable, Equatable, Sendable {
    public var id: String
    public var path: String?
    public var available: Bool
    public var detail: String
  }

  public struct Capability: Codable, Equatable, Sendable {
    public var id: String
    public var status: Status
    public var blockers: [String]
    public var verification: String

    public enum Status: String, Codable, Sendable {
      case blocked
      case unverified
    }
  }
}

/// Inspects explicit locations without modifying files, running binaries, or launching an emulator.
public enum EnvironmentDoctor {
  public static func inspect(_ manifest: EnvironmentManifest) -> EnvironmentReport {
    var checks: [EnvironmentReport.Check] = []
    let fm = FileManager.default
    func add(_ id: String, _ path: String, executable: Bool = false, directory: Bool = false) {
      var isDirectory: ObjCBool = false
      let exists = fm.fileExists(atPath: path, isDirectory: &isDirectory)
      let correctType = exists && isDirectory.boolValue == directory
      let accessible =
        directory
        ? fm.isReadableFile(atPath: path) && fm.isExecutableFile(atPath: path)
        : fm.isReadableFile(atPath: path) && (!executable || fm.isExecutableFile(atPath: path))
      let available = correctType && accessible
      checks.append(
        .init(
          id: id, path: path, available: available,
          detail: available
            ? "Found; compatibility has not been verified."
            : "Missing, inaccessible, or not the required file type."
        ))
    }
    func sdk(_ relative: String) -> String {
      URL(fileURLWithPath: manifest.sdkRoot).appendingPathComponent(relative).path
    }
    add("cmake", manifest.cmakeExecutable, executable: true)
    add("swift", manifest.swiftExecutable, executable: true)
    add("hostCompiler", manifest.hostCompilerExecutable, executable: true)
    add("toolchain", manifest.toolchainFile)
    add("compiler", manifest.compilerExecutable, executable: true)
    add("rez", manifest.rezExecutable, executable: true)
    add("sdk.runtime", sdk("Apps/ClassicUI/ClassicUI.h"))
    add("sdk.layout", sdk("Apps/yoga/yoga/Yoga.h"))
    add("sdk.state", sdk("Apps/ComposableArchitecture/ComposableArchitecture.h"))
    add("sdk.resources", sdk("Tools/classicui2rez.swift"))
    add("sdk.preview", sdk("Preview/CMakeLists.txt"))
    add("sdk.toolbox", sdk("Tests/ToolboxShim/ToolboxCompat.h"))
    add(
      "preview.headers",
      URL(fileURLWithPath: manifest.multiversalIncludes)
        .appendingPathComponent("Multiverse.h").path)
    add("preview.font", manifest.fontFile)
    if let emulator = manifest.emulator {
      add("emulator.executable", emulator.executable, executable: true)
      add("emulator.launcher", emulator.launchScript)
      add(
        "emulator.client",
        URL(fileURLWithPath: emulator.launchScript)
          .deletingLastPathComponent().appendingPathComponent("basilisk_client.py").path)
      add("emulator.python", emulator.pythonExecutable, executable: true)
      add("emulator.preferences", emulator.preferencesFile)
      add("emulator.rom", emulator.romFile)
      add("emulator.system", emulator.systemDisk)
      add("emulator.shared", emulator.sharedDirectory, directory: true)
      checks.append(
        .init(
          id: "emulator.sharedWritable", path: emulator.sharedDirectory,
          available: fm.isWritableFile(atPath: emulator.sharedDirectory),
          detail: "The emulator shared directory must be writable."
        ))
    } else {
      checks.append(
        .init(
          id: "emulator.configuration", path: nil, available: false,
          detail: "Choose the \(AppBrand.name) macemu installation, ROM, and system disk."
        ))
    }

    let runtime = ["sdk.runtime", "sdk.layout", "sdk.state", "sdk.resources"]
    let build = ["cmake", "swift", "toolchain", "compiler", "rez"] + runtime
    let preview =
      ["cmake", "hostCompiler", "sdk.preview", "sdk.toolbox", "preview.headers", "preview.font"]
      + runtime
    let emulatorIDs = checks.filter { $0.id.hasPrefix("emulator.") }.map(\.id)
    func capability(_ id: String, requirements: [String], verification: String)
      -> EnvironmentReport.Capability
    {
      let blockers = checks.filter { requirements.contains($0.id) && !$0.available }.map(\.id)
      return .init(
        id: id, status: blockers.isEmpty ? .unverified : .blocked,
        blockers: blockers, verification: verification)
    }
    return .init(
      checks: checks,
      capabilities: [
        capability(
          "build", requirements: build,
          verification: "Not run: generate and compile a fresh project outside the SDK checkout."),
        capability(
          "preview", requirements: preview,
          verification: "Not run: compile, load, and render the fresh project's native preview."),
        capability(
          "run", requirements: build + emulatorIDs,
          verification:
            "Not run: verify the macemu fork, connect to automation, boot, and launch the fresh app."
        ),
      ])
  }
}
