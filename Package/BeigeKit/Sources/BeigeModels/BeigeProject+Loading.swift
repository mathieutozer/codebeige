import Foundation

extension BeigeProject {
  /// Decodes a `.beige` file and repairs duplicate IDs.
  ///
  /// Project files get edited outside the app (by hand, by agents, by git
  /// merges), so a copy-pasted view with a reused ID must not crash the
  /// editor, and a decode failure should say *where* the file is wrong.
  public static func load(from data: Data) throws -> BeigeProject {
    do {
      var project = try JSONDecoder().decode(BeigeProject.self, from: data)
      project.repairDuplicateIDs()
      return project
    } catch let error as DecodingError {
      throw ProjectLoadError(error)
    }
  }

  /// Gives fresh IDs to windows, views, menus and menu items whose ID was
  /// already used earlier in the file. The first occurrence keeps its ID.
  public mutating func repairDuplicateIDs() {
    var windowIDs = Set<String>()
    var viewIDs = Set<String>()
    var menuIDs = Set<String>()
    var itemIDs = Set<String>()

    func claim(_ id: inout String, in seen: inout Set<String>) {
      if !seen.insert(id).inserted {
        id = UUID().uuidString
        seen.insert(id)
      }
    }
    func repair(_ views: inout [ViewDefinition]) {
      for index in views.indices {
        claim(&views[index].id, in: &viewIDs)
        repair(&views[index].children)
      }
    }

    for index in windows.indices {
      claim(&windows[index].id, in: &windowIDs)
      repair(&windows[index].views)
    }
    repair(&prototypeViews)
    for index in menus.indices {
      claim(&menus[index].id, in: &menuIDs)
      for itemIndex in menus[index].items.indices {
        claim(&menus[index].items[itemIndex].id, in: &itemIDs)
      }
    }
  }
}

/// A project file that couldn't be decoded, described by JSON path:
/// `windows[0].views[2].type: Cannot initialize ViewType from invalid String value "slider"`.
public struct ProjectLoadError: LocalizedError, Equatable, Sendable {
  public let message: String

  public init(message: String) {
    self.message = message
  }

  public init(_ error: DecodingError) {
    switch error {
    case let .typeMismatch(type, context):
      message = "\(Self.path(context.codingPath)): expected \(type)"
    case let .valueNotFound(type, context):
      message = "\(Self.path(context.codingPath)): missing \(type) value"
    case let .keyNotFound(key, context):
      message = "\(Self.path(context.codingPath + [key])): missing required key"
    case let .dataCorrupted(context):
      // Invalid JSON keeps the line and column in the underlying error.
      let detail = (context.underlyingError as NSError?)?.userInfo[NSDebugDescriptionErrorKey] as? String
      let location = context.codingPath.isEmpty ? "" : "\(Self.path(context.codingPath)): "
      message = location + (detail ?? context.debugDescription)
    @unknown default:
      message = error.localizedDescription
    }
  }

  public var errorDescription: String? { message }

  private static func path(_ codingPath: [CodingKey]) -> String {
    guard !codingPath.isEmpty else { return "(root)" }
    return codingPath.reduce(into: "") { path, key in
      if let index = key.intValue {
        path += "[\(index)]"
      } else {
        path += path.isEmpty ? key.stringValue : ".\(key.stringValue)"
      }
    }
  }
}
