import Foundation

/// Someone else's Classic code the app builds with: a git repository pinned to
/// a commit. The Classic SDK fetches it into a shared cache and builds it with
/// a recipe (from the SDK's Packages folder, or the package's own
/// codebeige-package.cmake), then links the listed products into the app.
public struct PackageReference: Codable, Equatable, Identifiable, Sendable {
  public var name: String
  public var url: String
  /// A full commit hash, so every build gets exactly the same code.
  public var revision: String
  /// A recipe in the SDK's Packages folder; nil when the package brings its own.
  public var recipe: String?
  /// CMake targets linked into the app, like "MacHTTPS::Client".
  public var products: [String]

  public var id: String { name }

  public init(name: String, url: String, revision: String, recipe: String? = nil, products: [String] = []) {
    self.name = name
    self.url = url
    self.revision = revision
    self.recipe = recipe
    self.products = products
  }

  public var shortRevision: String { String(revision.prefix(7)) }
}
