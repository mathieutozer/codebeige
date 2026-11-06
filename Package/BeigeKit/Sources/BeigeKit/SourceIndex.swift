import BeigeEnvironment
import Foundation
import Observation
import SourceEditor

/// Code completion for a project's sources: clangd, fed with the project's
/// own compile commands. The project is configured once into
/// build-beige-index (the same flags as a build, plus a compilation
/// database), and the 68K commands are rewritten for this Mac's clang so it
/// can read the Toolbox headers the way the live preview does.
@MainActor @Observable
final class SourceIndex {
  enum Status: Equatable {
    case idle, preparing, ready, failed(String)
  }

  static let shared = SourceIndex()

  private(set) var status: [URL: Status] = [:]
  private var sessions: [URL: ClangdSession] = [:]

  func session(for project: URL) -> ClangdSession? { sessions[project.standardizedFileURL] }

  /// Starts clangd for a project if it isn't running. Plain and SDK projects
  /// built with Workspace Setup's toolchain only.
  func prepare(project: URL, usesSDK: Bool) {
    let key = project.standardizedFileURL
    guard sessions[key] == nil, status[key] != .preparing, let manifest = SetupLocations.manifest else { return }
    status[key] = .preparing
    Task {
      do {
        let database = try await Self.writeCompilationDatabase(project: key, usesSDK: usesSDK, manifest: manifest)
        guard let session = ClangdSession(root: key, compileCommandsDirectory: database) else {
          status[key] = .failed("clangd isn’t installed. It comes with Xcode.")
          return
        }
        sessions[key] = session
        status[key] = .ready
      } catch {
        status[key] = .failed(error.localizedDescription)
      }
    }
  }

  /// Rebuilds the compilation database, after files are added or CMake changes.
  func refresh(project: URL, usesSDK: Bool) {
    let key = project.standardizedFileURL
    if let session = sessions.removeValue(forKey: key) {
      Task { await session.stop() }
    }
    status[key] = nil
    prepare(project: key, usesSDK: usesSDK)
  }

  // MARK: - Compilation database

  struct Failure: LocalizedError {
    let message: String
    var errorDescription: String? { message }
  }

  nonisolated static func writeCompilationDatabase(
    project: URL, usesSDK: Bool, manifest: EnvironmentManifest
  ) async throws -> URL {
    let build = project.appendingPathComponent("build-beige-index")
    // The SDK the project's document pins, as its builds use.
    guard let sdkRoot = SDKResolver.resolve(project: project, manifest: manifest).root else {
      throw Failure(message: "No installed Classic SDK fits this project's \"sdk\" pin.")
    }
    var flags = [
      "-DCLASSIC_SDK_ROOT=\(sdkRoot)", "-DCMAKE_BUILD_TYPE=Debug",
      "-DCLASSIC_SWIFT_EXECUTABLE=\(manifest.swiftExecutable)", "-DCLASSIC_SDK_NATIVE=OFF",
      "-DCLASSIC_SDK_MULTIVERSAL=ON", "-DCMAKE_TOOLCHAIN_FILE=\(manifest.toolchainFile)",
      "-DCMAKE_EXPORT_COMPILE_COMMANDS=ON",
    ]
    let toolbox = URL(fileURLWithPath: sdkRoot).appendingPathComponent("cmake/ClassicToolbox.cmake")
    if !usesSDK, FileManager.default.fileExists(atPath: toolbox.path) {
      flags.append("-DCMAKE_PROJECT_INCLUDE=\(toolbox.path)")
    }
    let configure = await runProcess(manifest.cmakeExecutable, ["-S", project.path, "-B", build.path] + flags)
    let commands = build.appendingPathComponent("compile_commands.json")
    guard let data = try? Data(contentsOf: commands) else {
      throw Failure(message: configure.succeeded ? "CMake wrote no compile commands." : "CMake couldn’t configure the project: \(configure.message.suffix(300))")
    }
    let translated = try translate(data)
    let directory = build.appendingPathComponent("clangd")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    try translated.write(to: directory.appendingPathComponent("compile_commands.json"))
    return directory
  }

  /// Retro68's commands, for this Mac's clang: the host compiler, no 68K
  /// code-generation flags, Pascal strings, and C++20 for the SDK's headers.
  nonisolated static func translate(_ data: Data) throws -> Data {
    guard let entries = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
      throw Failure(message: "The compile commands weren’t a list.")
    }
    let translated = entries.map { entry -> [String: Any] in
      var entry = entry
      var arguments = (entry["arguments"] as? [String]) ?? splitCommand(entry["command"] as? String ?? "")
      guard let compiler = arguments.first else { return entry }
      let isCxx = compiler.hasSuffix("++")
      arguments = arguments.dropFirst().filter { !$0.hasPrefix("-m68") && !$0.hasPrefix("-mcpu") }
      var extra = ["-fpascal-strings", "-Wno-everything"]
      if isCxx && !arguments.contains(where: { $0.hasPrefix("-std=") }) { extra.append("-std=gnu++20") }
      entry["arguments"] = [isCxx ? "/usr/bin/clang++" : "/usr/bin/clang"] + extra + arguments
      entry["command"] = nil
      return entry
    }
    return try JSONSerialization.data(withJSONObject: translated, options: [.prettyPrinted])
  }

  /// Splits a shell command line, honoring quotes and backslashes.
  nonisolated static func splitCommand(_ command: String) -> [String] {
    var words: [String] = []
    var current = ""
    var inWord = false
    var quote: Character?
    var escaped = false
    for character in command {
      if escaped {
        current.append(character)
        escaped = false
      } else if character == "\\" && quote != "'" {
        escaped = true
        inWord = true
      } else if let open = quote {
        if character == open { quote = nil } else { current.append(character) }
      } else if character == "\"" || character == "'" {
        quote = character
        inWord = true
      } else if character == " " {
        if inWord { words.append(current) }
        current = ""
        inWord = false
      } else {
        current.append(character)
        inWord = true
      }
    }
    if inWord { words.append(current) }
    return words
  }
}
