import Foundation

/// One completion suggestion: what to show, and what to put in its place.
public struct SourceCompletion: Sendable, Identifiable, Equatable {
  public enum Kind: Sendable {
    case function, variable, type, keyword, macro, constant, other
  }

  public let id = UUID()
  public var label: String
  public var detail: String
  public var kind: Kind
  public var insertText: String
  /// The UTF-16 offsets of the text the suggestion replaces, when the server says.
  public var replaceStart: Int?
  public var replaceEnd: Int?
}

/// clangd for one project, fed by its compile_commands.json. Documents are
/// opened on first use and kept in sync with their full text.
public actor ClangdSession {
  private let server: LanguageServer
  private let root: URL
  private var started = false
  private var versions: [URL: Int] = [:]

  /// The clangd that ships with Xcode, if there is one.
  public static let executable: URL? = {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
    process.arguments = ["--find", "clangd"]
    let output = Pipe()
    process.standardOutput = output
    process.standardError = FileHandle.nullDevice
    guard (try? process.run()) != nil else { return nil }
    process.waitUntilExit()
    let path = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
      .trimmingCharacters(in: .whitespacesAndNewlines)
    return process.terminationStatus == 0 && !path.isEmpty ? URL(fileURLWithPath: path) : nil
  }()

  public init?(root: URL, compileCommandsDirectory: URL) {
    guard let executable = Self.executable else { return nil }
    self.root = root
    server = LanguageServer(
      executable: executable,
      arguments: [
        "--compile-commands-dir=\(compileCommandsDirectory.path)",
        "--header-insertion=never", "--completion-style=detailed", "--limit-results=100",
        // Wait for the real parse rather than guessing from words in the file.
        "--completion-parse=always",
      ],
      directory: root)
  }

  public func stop() async {
    await server.stop()
  }

  public func completions(for file: URL, text: String, offset: Int) async throws -> [SourceCompletion] {
    try await startIfNeeded()
    try await sync(file, text: text)
    let position = Self.position(of: offset, in: text)
    let params = try JSONSerialization.data(withJSONObject: [
      "textDocument": ["uri": file.absoluteString],
      "position": ["line": position.line, "character": position.character],
      "context": ["triggerKind": 1],
    ])
    let result = try await server.request("textDocument/completion", params: params)
    let object = try JSONSerialization.jsonObject(with: result, options: .fragmentsAllowed)
    let items = (object as? [[String: Any]]) ?? ((object as? [String: Any])?["items"] as? [[String: Any]]) ?? []
    return items.compactMap { Self.completion(from: $0, in: text) }
  }

  private func startIfNeeded() async throws {
    guard !started else { return }
    try await server.start()
    let params = try JSONSerialization.data(withJSONObject: [
      "processId": ProcessInfo.processInfo.processIdentifier,
      "rootUri": root.absoluteString,
      "capabilities": ["textDocument": ["completion": ["completionItem": ["snippetSupport": false]]]],
    ])
    _ = try await server.request("initialize", params: params)
    try await server.notify("initialized", params: Data("{}".utf8))
    started = true
  }

  private func sync(_ file: URL, text: String) async throws {
    if let version = versions[file] {
      versions[file] = version + 1
      let params = try JSONSerialization.data(withJSONObject: [
        "textDocument": ["uri": file.absoluteString, "version": version + 1],
        "contentChanges": [["text": text]],
      ])
      try await server.notify("textDocument/didChange", params: params)
    } else {
      versions[file] = 1
      let language = file.pathExtension.lowercased() == "c" ? "c" : "cpp"
      let params = try JSONSerialization.data(withJSONObject: [
        "textDocument": ["uri": file.absoluteString, "languageId": language, "version": 1, "text": text]
      ])
      try await server.notify("textDocument/didOpen", params: params)
    }
  }

  // MARK: - Conversions

  /// LSP positions count lines and UTF-16 units, like NSString offsets.
  static func position(of offset: Int, in text: String) -> (line: Int, character: Int) {
    let units = Array(text.utf16.prefix(offset))
    let line = units.reduce(0) { $1 == 10 ? $0 + 1 : $0 }
    let lineStart = (units.lastIndex(of: 10).map { $0 + 1 }) ?? 0
    return (line, units.count - lineStart)
  }

  static func offset(line: Int, character: Int, in text: String) -> Int {
    var currentLine = 0
    var index = 0
    for unit in text.utf16 {
      if currentLine == line { break }
      if unit == 10 { currentLine += 1 }
      index += 1
    }
    return index + character
  }

  private static func completion(from item: [String: Any], in text: String) -> SourceCompletion? {
    // clangd prefixes labels with a space or a bullet to line them up.
    guard var label = item["label"] as? String else { return nil }
    label = label.trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: "•")))
    var insert = (item["insertText"] as? String) ?? (item["filterText"] as? String) ?? label
    var start: Int?
    var end: Int?
    if let edit = item["textEdit"] as? [String: Any], let newText = edit["newText"] as? String,
      let range = edit["range"] as? [String: Any],
      let from = range["start"] as? [String: Int], let to = range["end"] as? [String: Int]
    {
      insert = newText
      start = offset(line: from["line"] ?? 0, character: from["character"] ?? 0, in: text)
      end = offset(line: to["line"] ?? 0, character: to["character"] ?? 0, in: text)
    }
    let kind: SourceCompletion.Kind =
      switch item["kind"] as? Int {
      case 2, 3, 4: .function
      case 5, 6, 10: .variable
      case 7, 8, 13, 22, 25: .type
      case 14: .keyword
      case 15: .macro
      case 20, 21: .constant
      default: .other
      }
    return SourceCompletion(
      label: label, detail: (item["detail"] as? String) ?? "", kind: kind, insertText: insert,
      replaceStart: start, replaceEnd: end)
  }
}
