import BeigeEnvironment
import BeigeModels
import Foundation

/// A Retro68 project Code Beige didn't create: its own CMakeLists.txt and Rez
/// files, written for the Toolbox directly. Code Beige keeps a small .beige
/// file beside it for the app's name and settings, generates nothing, and
/// builds, runs and deploys it like any other project.
public enum PlainProject {
  public struct Failure: LocalizedError {
    let message: String
    public var errorDescription: String? { message }
  }

  /// The project file for a folder: its existing .beige document, or a new one for a folder
  /// with a CMakeLists.txt.
  public static func document(forFolder folder: URL) throws -> URL {
    let contents = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
    let documents = contents.filter(DocumentFile.isDocument)
    if let existing = documents.first {
      return existing
    }
    let cmake = folder.appendingPathComponent("CMakeLists.txt")
    guard let text = try? String(contentsOf: cmake, encoding: .utf8) else {
      throw Failure(message: "\(folder.lastPathComponent) has no CMakeLists.txt or project document.")
    }
    let name = projectName(inCMake: text) ?? folder.lastPathComponent
    // Pinned to the installed SDK, whose compatibility headers it builds with.
    let project = BeigeProject(
      sdk: SDKResolver.defaultVersion()?.description, appInfo: AppInfo(name: name), generatesResources: false)
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    let url = folder.appendingPathComponent(DocumentFile.name(name))
    try encoder.encode(project).write(to: url, options: .withoutOverwriting)
    return url
  }

  /// The name in `project(Name ...)`.
  static func projectName(inCMake text: String) -> String? {
    guard let range = text.range(of: #"(?im)^\s*project\s*\(\s*([A-Za-z0-9_.+-]+)"#, options: .regularExpression)
    else { return nil }
    let match = String(text[range])
    guard let open = match.firstIndex(of: "(") else { return nil }
    let name = match[match.index(after: open)...].trimmingCharacters(in: .whitespaces)
    return name.isEmpty ? nil : name
  }
}
