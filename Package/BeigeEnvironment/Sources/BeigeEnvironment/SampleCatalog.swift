import Foundation
import BeigeBrand

/// Code Beige's catalog of sample apps (Samples/catalog.json). It ships in the app's
/// setup bundle and can be refreshed from git (SampleCatalogUpdater).
public struct SampleCatalog: Codable, Equatable, Sendable {
  public var schemaVersion: Int
  /// Goes up with every change to the catalog. A refreshed catalog is used
  /// only when it's at least as new as the one this Code Beige bundles.
  public var revision: Int
  public var samples: [CatalogSample]

  public init(schemaVersion: Int = 1, revision: Int = 0, samples: [CatalogSample]) {
    self.schemaVersion = schemaVersion
    self.revision = revision
    self.samples = samples
  }

  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    schemaVersion = try container.decode(Int.self, forKey: .schemaVersion)
    revision = try container.decodeIfPresent(Int.self, forKey: .revision) ?? 0
    samples = try container.decode([CatalogSample].self, forKey: .samples)
  }

  /// A catalog this Code Beige can read, or SampleCatalogError.unreadable.
  public static func load(from url: URL) throws -> SampleCatalog {
    let catalog: SampleCatalog
    do {
      catalog = try JSONDecoder().decode(SampleCatalog.self, from: Data(contentsOf: url))
    } catch {
      throw SampleCatalogError.unreadable("\(url.lastPathComponent) couldn't be read: \(error.localizedDescription)")
    }
    guard catalog.schemaVersion == 1 else {
      throw SampleCatalogError.unreadable("\(url.lastPathComponent) is catalog version \(catalog.schemaVersion); this \(AppBrand.name) reads version 1.")
    }
    var ids = Set<String>()
    for sample in catalog.samples {
      try sample.validate()
      guard ids.insert(sample.id).inserted else { throw SampleCatalogError.unreadable("The catalog lists \"\(sample.id)\" twice.") }
    }
    return catalog
  }
}

extension CatalogSample {
  /// A catalog can come from a remote: its fields must never reach git's
  /// options or step outside the folders they name.
  public func validate() throws {
    func reject(_ reason: String) -> SampleCatalogError { .unreadable("The catalog's sample \"\(id)\" \(reason).") }
    func isPlainName(_ text: String) -> Bool {
      !text.isEmpty && !text.hasPrefix(".") && !text.contains("/") && !text.contains(":") && !text.contains("\0")
    }
    guard id.wholeMatch(of: /[a-z0-9][a-z0-9-]*/) != nil else { throw reject("has an id that isn't lowercase letters, digits and dashes") }
    guard isPlainName(name) else { throw reject("has a name that isn't a plain folder name") }
    guard source.commit.wholeMatch(of: /[0-9a-f]{40}/) != nil else { throw reject("has a commit that isn't 40 hex digits") }
    guard !source.repository.isEmpty, !source.repository.hasPrefix("-") else { throw reject("has a repository git would read as an option") }
    func staysInside(_ path: String) -> Bool {
      let parts = path.split(separator: "/", omittingEmptySubsequences: false)
      return !path.isEmpty && !path.hasPrefix("/") && !parts.contains(where: { $0 == ".." || $0.isEmpty })
    }
    guard staysInside(source.path) else { throw reject("has a path that leaves its repository") }
    if let folder = source.sdkFolder, !staysInside(folder) { throw reject("names an SDK folder outside the SDK") }
    if let bundled = source.bundled, !isPlainName(bundled) { throw reject("names a bundled folder outside the bundle") }
    guard SDKVersion(sdk) != nil else { throw reject("pins \"\(sdk)\", which isn't a Classic SDK version") }
  }
}

public enum SampleCatalogError: LocalizedError, Equatable {
  case unreadable(String)

  public var errorDescription: String? {
    switch self {
    case let .unreadable(message): message
    }
  }
}

/// One sample: what the catalog shows, what it needs, and where its code is.
public struct CatalogSample: Codable, Equatable, Identifiable, Sendable {
  public var id: String
  public var name: String
  /// One line, for the card.
  public var summary: String
  /// A paragraph, for the detail panel.
  public var description: String
  public var topics: [String]
  /// A thumbnail, relative to the catalog's folder.
  public var image: String?
  /// The Classic SDK version the sample is pinned to.
  public var sdk: String
  public var requires: SampleRequirements
  public var source: SampleSource

  public init(
    id: String, name: String, summary: String, description: String, topics: [String] = [], image: String? = nil,
    sdk: String, requires: SampleRequirements = SampleRequirements(), source: SampleSource
  ) {
    self.id = id
    self.name = name
    self.summary = summary
    self.description = description
    self.topics = topics
    self.image = image
    self.sdk = sdk
    self.requires = requires
    self.source = source
  }
}

/// What a Mac needs to run a sample; anything nil doesn't matter.
public struct SampleRequirements: Codable, Equatable, Sendable {
  public var color: Bool?
  public var memoryKB: Int?
  public var minimumMemoryKB: Int?
  public var screenWidth: Int?
  public var screenHeight: Int?

  public init(color: Bool? = nil, memoryKB: Int? = nil, minimumMemoryKB: Int? = nil, screenWidth: Int? = nil, screenHeight: Int? = nil) {
    self.color = color
    self.memoryKB = memoryKB
    self.minimumMemoryKB = minimumMemoryKB
    self.screenWidth = screenWidth
    self.screenHeight = screenHeight
  }
}

/// Where a sample's code is: a folder of a git repository at a commit, and the
/// folder of this Code Beige's bundled samples that holds the same code, if any.
public struct SampleSource: Codable, Equatable, Sendable {
  public var repository: String
  public var path: String
  public var commit: String
  public var bundled: String?
  /// A folder of the Classic SDK the sample is pinned to (Beige Link, the
  /// Emoji extension): copied from the installed SDK, so it matches it.
  public var sdkFolder: String?

  public init(repository: String, path: String, commit: String, bundled: String? = nil, sdkFolder: String? = nil) {
    self.repository = repository
    self.path = path
    self.commit = commit
    self.bundled = bundled
    self.sdkFolder = sdkFolder
  }
}
