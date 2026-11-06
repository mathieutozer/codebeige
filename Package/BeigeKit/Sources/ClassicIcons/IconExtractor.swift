import Darwin
import Foundation

/// The icons found in a set of dropped files and folders.
public struct ExtractionResult: Sendable {
  public struct File: Sendable {
    public let name: String
    public let type: String?
    public let creator: String?
    public let icons: [DecodedIcon]

    public init(name: String, type: String?, creator: String?, icons: [DecodedIcon]) {
      self.name = name
      self.type = type
      self.creator = creator
      self.icons = icons
    }
  }

  /// A file that couldn't be looked inside, and why.
  public struct Skipped: Sendable {
    public let name: String
    public let reason: String

    public init(name: String, reason: String) {
      self.name = name
      self.reason = reason
    }
  }

  public var files: [File]
  public var skipped: [Skipped]

  public init(files: [File] = [], skipped: [Skipped] = []) {
    self.files = files
    self.skipped = skipped
  }
}

/// Finds classic icons in files and folders.
public enum IconExtractor {
  /// The most files looked at in one go.
  public static let fileLimit = 5_000

  /// Walks folders recursively and decodes every file's icons. Files with
  /// icons go in `files`; archives, disk images and damaged files in
  /// `skipped`; anything else is ignored.
  public static func extract(from urls: [URL]) -> ExtractionResult {
    var result = ExtractionResult()
    var candidates: [URL] = []
    var limitReached = false
    for url in urls {
      collect(url, into: &candidates, limitReached: &limitReached)
    }
    for url in candidates {
      process(url, into: &result)
    }
    if limitReached {
      result.skipped.append(
        .init(name: "More files", reason: "Only the first \(fileLimit) files were looked at."))
    }
    return result
  }

  static func process(_ url: URL, into result: inout ExtractionResult) {
    let name = url.lastPathComponent
    if let reason = ClassicFileReader.unsupportedReason(for: url) {
      result.skipped.append(.init(name: name, reason: reason))
      return
    }
    do {
      guard let file = try ClassicFileReader.read(url) else { return }
      let icons = IconResourceDecoder.icons(in: file.resourceFork)
      if icons.isEmpty {
        // A MacBinary'd or BinHexed archive only shows itself once decoded.
        if let reason = ClassicFileReader.reason(forType: file.type, creator: file.creator) {
          result.skipped.append(.init(name: name, reason: reason))
        }
        return
      }
      result.files.append(.init(name: file.name, type: file.type, creator: file.creator, icons: icons))
    } catch {
      result.skipped.append(.init(name: name, reason: error.localizedDescription))
    }
  }

  /// Files under `url`, with AppleDouble companions folded into the file
  /// they describe.
  static func collect(_ url: URL, into files: inout [URL], limitReached: inout Bool) {
    let manager = FileManager.default
    var isDirectory: ObjCBool = false
    guard manager.fileExists(atPath: url.path, isDirectory: &isDirectory) else { return }
    guard isDirectory.boolValue else {
      if files.count < fileLimit { files.append(url) } else { limitReached = true }
      return
    }
    // Breadth-first, so a huge subfolder doesn't crowd out its siblings' files.
    var folders = [url]
    while !folders.isEmpty {
      let folder = folders.removeFirst()
      guard let names = directoryEntries(folder) else { continue }
      let nameSet = Set(names)
      for name in names.sorted(by: { $0.localizedStandardCompare($1) == .orderedAscending }) {
        let child = folder.appendingPathComponent(name)
        var childIsDirectory: ObjCBool = false
        guard manager.fileExists(atPath: child.path, isDirectory: &childIsDirectory) else { continue }
        if childIsDirectory.boolValue {
          if !name.hasPrefix(".") { folders.append(child) }
          continue
        }
        if name.hasPrefix(".") && !name.hasPrefix("._") { continue }
        // AppleDouble headers are read with their file, unless it's gone.
        if ClassicFileReader.companionTargetNames(name).contains(where: nameSet.contains) { continue }
        guard files.count < fileLimit else {
          limitReached = true
          return
        }
        files.append(child)
      }
    }
  }

  /// Every name in a folder. FileManager hides `._` AppleDouble files,
  /// which are exactly the ones wanted here, so this reads the folder itself.
  static func directoryEntries(_ folder: URL) -> [String]? {
    guard let directory = folder.withUnsafeFileSystemRepresentation({ $0.flatMap { opendir($0) } }) else {
      return nil
    }
    defer { closedir(directory) }
    var names: [String] = []
    while let entry = readdir(directory) {
      let name = withUnsafeBytes(of: entry.pointee.d_name) { buffer in
        String(decoding: buffer.prefix(Int(entry.pointee.d_namlen)), as: UTF8.self)
      }
      if name != ".", name != ".." { names.append(name) }
    }
    return names
  }
}
