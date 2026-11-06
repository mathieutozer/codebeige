import AppKit
import CodeEditLanguages
import CodeEditSourceEditor
import SwiftUI

/// Edits one source file in place: C, C++, headers and Rez, highlighted by
/// tree-sitter and completed by clangd when a session is given. Edits are
/// written back to the file shortly after typing stops.
public struct SourceEditorView: View {
  let file: URL
  let clangd: ClangdSession?
  @State private var text = ""
  @State private var savedText = ""
  @State private var loaded = false
  @State private var state = SourceEditorState()
  @State private var completion: ClangdCompletion?
  @Environment(\.colorScheme) private var colorScheme

  public init(file: URL, clangd: ClangdSession?) {
    self.file = file
    self.clangd = clangd
  }

  public var body: some View {
    Group {
      if loaded {
        SourceEditor(
          $text,
          language: Self.language(for: file),
          configuration: SourceEditorConfiguration(
            appearance: .init(
              theme: colorScheme == .dark ? .beigeDark : .beigeLight,
              font: .monospacedSystemFont(ofSize: 12, weight: .regular),
              wrapLines: false
            ),
            peripherals: .init(showMinimap: false, codeSuggestionTriggerCharacters: [".", ">", ":"])
          ),
          state: $state,
          completionDelegate: completion
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
      } else {
        ProgressView().controlSize(.small)
      }
    }
    .task(id: file) { load() }
    .onChange(of: clangd.map(ObjectIdentifier.init)) { _, _ in
      completion = clangd.map { ClangdCompletion(file: file, clangd: $0) }
    }
    .task(id: text) {
      // Save once typing stops.
      guard loaded, text != savedText else { return }
      try? await Task.sleep(for: .milliseconds(800))
      guard !Task.isCancelled else { return }
      save()
    }
    .onDisappear { save() }
  }

  private func load() {
    let contents =
      (try? String(contentsOf: file, encoding: .utf8))
      ?? (try? String(contentsOf: file, encoding: .macOSRoman)) ?? ""
    text = contents
    savedText = contents
    completion = clangd.map { ClangdCompletion(file: file, clangd: $0) }
    loaded = true
  }

  private func save() {
    guard loaded, text != savedText else { return }
    do {
      try text.write(to: file, atomically: true, encoding: .utf8)
      savedText = text
    } catch {
      NSSound.beep()
    }
  }

  /// Tree-sitter highlighting for C and C++; Rez reads well enough as C.
  static func language(for file: URL) -> CodeLanguage {
    switch file.pathExtension.lowercased() {
    case "c", "r": .c
    default: .cpp
    }
  }
}

// MARK: - Completion

/// Fills the editor's completion window from clangd. Suggestions come back
/// for the word being typed; further typing filters them locally until the
/// next request.
@MainActor
final class ClangdCompletion: CodeSuggestionDelegate {
  private let file: URL
  private let clangd: ClangdSession
  private var suggestions: [Suggestion] = []
  private var wordStart = 0

  init(file: URL, clangd: ClangdSession) {
    self.file = file
    self.clangd = clangd
  }

  func completionTriggerCharacters() -> Set<String> { [".", ">", ":"] }

  func completionSuggestionsRequested(
    textView: TextViewController, cursorPosition: CursorPosition
  ) async -> (windowPosition: CursorPosition, items: [CodeSuggestionEntry])? {
    let text = textView.text
    let offset = cursorPosition.range.location
    guard offset != NSNotFound, offset <= (text as NSString).length else { return nil }
    guard let results = try? await clangd.completions(for: file, text: text, offset: offset), !results.isEmpty else {
      return nil
    }
    wordStart = Self.wordStart(in: text, before: offset)
    suggestions = results.map(Suggestion.init)
    return (CursorPosition(range: NSRange(location: wordStart, length: 0)), suggestions)
  }

  func completionOnCursorMove(textView: TextViewController, cursorPosition: CursorPosition) -> [CodeSuggestionEntry]? {
    let offset = cursorPosition.range.location
    guard offset != NSNotFound, offset >= wordStart else { return nil }
    let prefix = (textView.text as NSString).substring(with: NSRange(location: wordStart, length: offset - wordStart))
    guard prefix.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" }) else { return nil }
    let matches = suggestions.filter {
      prefix.isEmpty || $0.completion.insertText.lowercased().hasPrefix(prefix.lowercased())
    }
    return matches.isEmpty ? nil : matches
  }

  func completionWindowApplyCompletion(
    item: CodeSuggestionEntry, textView: TextViewController, cursorPosition: CursorPosition?
  ) {
    guard let suggestion = item as? Suggestion, let cursorPosition else { return }
    let cursor = cursorPosition.range.location
    let start = min(suggestion.completion.replaceStart ?? wordStart, cursor)
    textView.textView.undoManager?.beginUndoGrouping()
    textView.textView.selectionManager.setSelectedRange(NSRange(location: start, length: cursor - start))
    textView.textView.insertText(suggestion.completion.insertText)
    textView.textView.undoManager?.endUndoGrouping()
  }

  private static func wordStart(in text: String, before offset: Int) -> Int {
    let string = text as NSString
    var start = offset
    while start > 0 {
      guard let scalar = Unicode.Scalar(string.character(at: start - 1)),
        CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "_")).contains(scalar)
      else { break }
      start -= 1
    }
    return start
  }

  final class Suggestion: CodeSuggestionEntry {
    let completion: SourceCompletion
    init(_ completion: SourceCompletion) { self.completion = completion }

    var label: String { completion.label }
    var detail: String? { completion.detail.isEmpty ? nil : completion.detail }
    var documentation: String? { nil }
    var pathComponents: [String]? { nil }
    var targetPosition: CursorPosition? { nil }
    var sourcePreview: String? { nil }
    var deprecated: Bool { false }

    var image: Image {
      switch completion.kind {
      case .function: Image(systemName: "f.square.fill")
      case .variable: Image(systemName: "v.square.fill")
      case .type: Image(systemName: "t.square.fill")
      case .keyword: Image(systemName: "k.square.fill")
      case .macro: Image(systemName: "number.square.fill")
      case .constant: Image(systemName: "c.square.fill")
      case .other: Image(systemName: "square.fill")
      }
    }

    var imageColor: Color {
      switch completion.kind {
      case .function: .blue
      case .variable: .teal
      case .type: .pink
      case .keyword: .purple
      case .macro: .orange
      case .constant: .indigo
      case .other: .gray
      }
    }
  }
}

// MARK: - Theme

extension EditorTheme {
  /// Xcode's Default (Light) colors.
  static var beigeLight: EditorTheme {
    EditorTheme(
      text: .init(color: .hex(0x000000)), insertionPoint: .hex(0x000000), invisibles: .init(color: .hex(0xD6D6D6)),
      background: .hex(0xFFFFFF), lineHighlight: .hex(0xECF5FF), selection: .hex(0xB2D7FF),
      keywords: .init(color: .hex(0x9B2393), bold: true), commands: .init(color: .hex(0x326D74)),
      types: .init(color: .hex(0x0B4F79)), attributes: .init(color: .hex(0x815F03)),
      variables: .init(color: .hex(0x0F68A0)), values: .init(color: .hex(0x6C36A9)),
      numbers: .init(color: .hex(0x1C00CF)), strings: .init(color: .hex(0xC41A16)),
      characters: .init(color: .hex(0x1C00CF)), comments: .init(color: .hex(0x267507))
    )
  }

  /// Xcode's Default (Dark) colors.
  static var beigeDark: EditorTheme {
    EditorTheme(
      text: .init(color: .hex(0xFFFFFF)), insertionPoint: .hex(0x007AFF), invisibles: .init(color: .hex(0x53606E)),
      background: .hex(0x292A30), lineHighlight: .hex(0x2F3239), selection: .hex(0x646F83),
      keywords: .init(color: .hex(0xFF7AB2), bold: true), commands: .init(color: .hex(0x78C2B3)),
      types: .init(color: .hex(0x6BDFFF)), attributes: .init(color: .hex(0xCC9768)),
      variables: .init(color: .hex(0x4EB0CC)), values: .init(color: .hex(0xB281EB)),
      numbers: .init(color: .hex(0xD9C97C)), strings: .init(color: .hex(0xFF8170)),
      characters: .init(color: .hex(0xD9C97C)), comments: .init(color: .hex(0x7F8C98))
    )
  }
}

extension NSColor {
  fileprivate static func hex(_ value: Int) -> NSColor {
    NSColor(
      srgbRed: CGFloat((value >> 16) & 0xFF) / 255, green: CGFloat((value >> 8) & 0xFF) / 255,
      blue: CGFloat(value & 0xFF) / 255, alpha: 1)
  }
}

