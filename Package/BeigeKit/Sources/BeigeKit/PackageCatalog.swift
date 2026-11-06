import BeigeEnvironment
import BeigeModels
import Foundation

/// A package the Classic SDK has a recipe for, from its Packages folder.
public struct PackageCatalogEntry: Codable, Equatable, Identifiable, Sendable {
  public var name: String
  public var summary: String
  public var url: String
  /// The commit the recipe was written against.
  public var revision: String
  public var products: [String]
  public var license: String
  public var author: String?
  public var requires: String?
  /// Things to know before using it: prebuilt binaries, Apple files, limits.
  public var notes: [String]

  public var id: String { name }

  /// What goes in the document when this is added.
  public var reference: PackageReference {
    PackageReference(name: name, url: url, revision: revision, recipe: name, products: products)
  }
}

public enum PackageCatalog {
  /// Every recipe in the SDK the project builds with.
  public static func entries(sdkRoot: String? = SetupLocations.manifest?.sdkRoot) -> [PackageCatalogEntry] {
    guard let sdkRoot else { return [] }
    let folder = URL(fileURLWithPath: sdkRoot).appending(path: "Packages")
    let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
    return names.sorted().compactMap { name in
      guard let data = try? Data(contentsOf: folder.appending(path: "\(name)/package.json")) else { return nil }
      return try? JSONDecoder().decode(PackageCatalogEntry.self, from: data)
    }
  }

  /// The catalog entry for a document's package, matched by recipe or URL.
  public static func entry(for package: PackageReference, in entries: [PackageCatalogEntry]) -> PackageCatalogEntry? {
    entries.first { $0.name == package.recipe } ?? entries.first { sameRepository($0.url, package.url) }
  }

  static func sameRepository(_ first: String, _ second: String) -> Bool {
    func normalized(_ url: String) -> String {
      var url = url.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
      if url.hasSuffix("/") { url.removeLast() }
      if url.hasSuffix(".git") { url.removeLast(4) }
      return url
    }
    return normalized(first) == normalized(second)
  }

  /// The repository's newest commit on its default branch.
  public static func latestRevision(of url: String) async throws -> String {
    let result = await runProcess("/usr/bin/git", ["ls-remote", url, "HEAD"])
    guard result.succeeded, let hash = result.output.split(whereSeparator: \.isWhitespace).first,
      hash.count == 40
    else {
      throw PackageError(result.message.isEmpty ? "Couldn’t read \(url)." : result.message)
    }
    return String(hash)
  }

  /// A new package for a repository URL: the catalog's recipe when there is
  /// one, otherwise the package must bring its own codebeige-package.cmake.
  public static func reference(forURL url: String, entries: [PackageCatalogEntry]) async throws -> PackageReference {
    let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
    guard trimmed.hasPrefix("https://") || trimmed.hasPrefix("git@") else {
      throw PackageError("Use the repository’s https:// or git@ address.")
    }
    let revision = try await latestRevision(of: trimmed)
    if var known = entries.first(where: { sameRepository($0.url, trimmed) })?.reference {
      known.revision = revision
      return known
    }
    var name = URL(string: trimmed)?.deletingPathExtension().lastPathComponent ?? "Package"
    if name.isEmpty { name = "Package" }
    return PackageReference(name: name, url: trimmed, revision: revision)
  }
}

public struct PackageError: LocalizedError, Equatable, Sendable {
  let message: String
  init(_ message: String) { self.message = message }
  public var errorDescription: String? { message }
}
