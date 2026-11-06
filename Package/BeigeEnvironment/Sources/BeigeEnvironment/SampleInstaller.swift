import Foundation

public struct SampleInstallError: LocalizedError, Equatable {
  public let message: String
  public init(_ message: String) { self.message = message }
  public var errorDescription: String? { message }
}

/// Copies a sample into a folder of the user's: from this Code Beige's bundled
/// samples when it has the sample's folder, else from the sample's git
/// repository at its commit, fetched with the user's own git and cached.
public struct SampleInstaller: Sendable {
  public let bundledSamples: URL?
  /// Checkouts, one per sample and commit (~/.codebeige/samples).
  public let cache: URL
  /// Which folder each sample was last opened into (~/.codebeige/opened-samples.json).
  public let registry: URL
  public let git: String

  public init(bundledSamples: URL?, cache: URL, registry: URL, git: String = "/usr/bin/git") {
    self.bundledSamples = bundledSamples
    self.cache = cache
    self.registry = registry
    self.git = git
  }

  /// Whether this Code Beige (its bundle, or the SDK the sample builds with) has
  /// the sample, so it opens offline.
  public func isBundled(_ sample: CatalogSample, sdkRoot: String? = nil) -> Bool {
    bundledFolder(for: sample) != nil || sdkFolder(for: sample, in: sdkRoot) != nil
  }

  /// Copies the sample into `parent/<name>` ("<name> 2" and on when taken),
  /// pins its document to the sample's SDK version if it has no pin, and
  /// returns the document.
  public func install(_ sample: CatalogSample, into parent: URL, sdkRoot: String? = nil) throws -> URL {
    try sample.validate()
    let source = try bundledFolder(for: sample) ?? sdkFolder(for: sample, in: sdkRoot)
      ?? checkout(sample).appendingPathComponent(sample.source.path)
    guard FileManager.default.fileExists(atPath: source.path) else {
      throw SampleInstallError("\(sample.source.path) isn't in \(sample.source.repository) at \(sample.source.commit.prefix(7)).")
    }
    try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
    let destination = Self.unusedFolder(named: sample.name, in: parent)
    try Self.copyWithoutBuilds(from: source, to: destination)
    guard let document = SDKResolver.documentURL(inProject: destination) else {
      throw SampleInstallError("\(sample.name) has no project document in \(sample.source.path).")
    }
    try Self.pin(document, to: sample.sdk)
    try record(sample.id, folder: destination)
    return document
  }

  public func openedFolders() -> [String: String] {
    guard let data = try? Data(contentsOf: registry),
      let folders = try? JSONDecoder().decode([String: String].self, from: data)
    else { return [:] }
    return folders
  }

  /// The file a finished checkout carries.
  static let marker = ".codebeige-sample"

  // MARK: - Sources

  /// The sample's folder where it already is, without fetching: bundled, in
  /// the SDK, or a checkout fetched earlier.
  public func localFolder(for sample: CatalogSample, sdkRoot: String? = nil) -> URL? {
    if let folder = bundledFolder(for: sample) ?? sdkFolder(for: sample, in: sdkRoot) { return folder }
    let checkout = cache.appendingPathComponent("\(sample.id)-\(sample.source.commit.prefix(12))")
    guard FileManager.default.fileExists(atPath: checkout.appendingPathComponent(Self.marker).path) else { return nil }
    let folder = checkout.appendingPathComponent(sample.source.path)
    return FileManager.default.fileExists(atPath: folder.path) ? folder : nil
  }

  private func bundledFolder(for sample: CatalogSample) -> URL? {
    guard let name = sample.source.bundled, let root = bundledSamples else { return nil }
    let folder = root.appendingPathComponent(name)
    return FileManager.default.fileExists(atPath: folder.path) ? folder : nil
  }

  private func sdkFolder(for sample: CatalogSample, in sdkRoot: String?) -> URL? {
    guard let name = sample.source.sdkFolder, let sdkRoot else { return nil }
    let folder = URL(fileURLWithPath: sdkRoot).appendingPathComponent(name)
    return FileManager.default.fileExists(atPath: folder.path) ? folder : nil
  }

  /// A copy of the folder without its build-beige-* output (an SDK checkout builds Beige Link
  /// and the extensions in place).
  static func copyWithoutBuilds(from source: URL, to destination: URL) throws {
    try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: false)
    for name in try FileManager.default.contentsOfDirectory(atPath: source.path) where !name.hasPrefix("build-beige") {
      try FileManager.default.copyItem(at: source.appendingPathComponent(name), to: destination.appendingPathComponent(name))
    }
  }

  /// The repository at the sample's commit, fetched once into the cache.
  private func checkout(_ sample: CatalogSample) throws -> URL {
    let folder = cache.appendingPathComponent("\(sample.id)-\(sample.source.commit.prefix(12))")
    if FileManager.default.fileExists(atPath: folder.appendingPathComponent(Self.marker).path) {
      return folder
    }
    let partial = folder.appendingPathExtension("partial")
    try? FileManager.default.removeItem(at: partial)
    try FileManager.default.createDirectory(at: partial, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: partial) }
    let repository = sample.source.repository
    let commit = sample.source.commit
    try run(["init", "-q"], in: partial)
    // Just the commit; a server that won't hand over a commit that isn't a
    // branch tip gets asked for its branches instead.
    if (try? run(["fetch", "-q", "--depth", "1", "--", repository, commit], in: partial)) == nil {
      try run(["fetch", "-q", "--", repository, "+refs/heads/*:refs/remotes/sample/*"], in: partial)
    }
    try run(["-c", "advice.detachedHead=false", "checkout", "-q", "--detach", commit, "--"], in: partial)
    try Data("\(repository)\n\(commit)\n".utf8).write(to: partial.appendingPathComponent(Self.marker))
    try? FileManager.default.removeItem(at: folder)
    try FileManager.default.moveItem(at: partial, to: folder)
    return folder
  }

  @discardableResult
  private func run(_ arguments: [String], in folder: URL) throws -> String {
    try Self.git(git, ["-C", folder.path] + arguments)
  }

  @discardableResult
  static func git(_ executable: String, _ arguments: [String]) throws -> String {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: executable)
    process.arguments = arguments
    // Never stop to ask for a password: the user's credential helper or SSH key works, or it fails.
    process.environment = ProcessInfo.processInfo.environment.merging(["GIT_TERMINAL_PROMPT": "0"]) { _, new in new }
    let output = Pipe()
    let errors = Pipe()
    process.standardOutput = output
    process.standardError = errors
    try process.run()
    let out = output.fileHandleForReading.readDataToEndOfFile()
    let err = errors.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    guard process.terminationStatus == 0 else {
      let message = String(decoding: err, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
      throw SampleInstallError("git \(arguments.filter { !$0.hasPrefix("/") }.prefix(3).joined(separator: " ")) failed: \(message.suffix(300))")
    }
    return String(decoding: out, as: UTF8.self)
  }

  // MARK: - The copy

  static func unusedFolder(named name: String, in parent: URL) -> URL {
    var candidate = parent.appendingPathComponent(name, isDirectory: true)
    var number = 2
    while FileManager.default.fileExists(atPath: candidate.path) {
      candidate = parent.appendingPathComponent("\(name) \(number)", isDirectory: true)
      number += 1
    }
    return candidate
  }

  /// Pins a document that doesn't pin a Classic SDK version yet.
  static func pin(_ document: URL, to version: String) throws {
    let data = try Data(contentsOf: document)
    guard var json = try JSONSerialization.jsonObject(with: data) as? [String: Any], json["sdk"] == nil else { return }
    json["sdk"] = version
    try JSONSerialization.data(withJSONObject: json, options: [.prettyPrinted, .sortedKeys]).write(to: document)
  }

  private func record(_ id: String, folder: URL) throws {
    var folders = openedFolders()
    folders[id] = folder.path
    try FileManager.default.createDirectory(at: registry.deletingLastPathComponent(), withIntermediateDirectories: true)
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    try encoder.encode(folders).write(to: registry)
  }
}

/// Brings the catalog up to date from git: just Samples/catalog.json and its
/// images, from a sparse, shallow clone of the catalog's repository.
public enum SampleCatalogUpdater {
  /// Writes catalog.json and catalog-images/ into `folder`, and returns the
  /// catalog. When anything fails, `folder` is left as it was.
  public static func refresh(
    repository: String, branch: String = "main", into folder: URL, git: String = "/usr/bin/git"
  ) throws -> SampleCatalog {
    let parent = folder.deletingLastPathComponent()
    try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
    let clone = parent.appendingPathComponent(".catalog-refresh-" + UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: clone) }
    try SampleInstaller.git(git, [
      "clone", "-q", "--depth", "1", "--filter=blob:none", "--sparse", "--branch", branch, "--", repository, clone.path,
    ])
    try SampleInstaller.git(git, ["-C", clone.path, "sparse-checkout", "set", "--no-cone", "/Samples/catalog.json", "/Samples/catalog-images/"])
    let samples = clone.appendingPathComponent("Samples")
    let catalog = try SampleCatalog.load(from: samples.appendingPathComponent("catalog.json"))
    let staged = parent.appendingPathComponent(".catalog-new-" + UUID().uuidString)
    try FileManager.default.moveItem(at: samples, to: staged)
    try? FileManager.default.removeItem(at: folder)
    try FileManager.default.moveItem(at: staged, to: folder)
    return catalog
  }
}
