import AppKit
import SwiftUI

/// A native code editor for GraphQL and JSON: syntax colouring, line
/// numbers, auto-indent and, for GraphQL, schema-aware completion.
/// Nothing is written anywhere; edits only reach `onChange`.
struct CodeEditor: NSViewRepresentable {
  enum Language { case graphql, json }

  var text: String
  var language: Language
  var isEditable = true
  var showsLineNumbers = true
  var onChange: (String) -> Void = { _ in }
  var completions: ((String, Int) -> GraphQLCompletionResult?)?
  var onRun: (() -> Void)?
  var onSave: (() -> Void)?

  func makeNSView(context: Context) -> NSScrollView {
    let scrollView = NSScrollView()
    scrollView.hasVerticalScroller = true
    scrollView.hasHorizontalScroller = false
    scrollView.autohidesScrollers = true
    scrollView.drawsBackground = false
    scrollView.borderType = .noBorder

    let textView = CodeTextView(frame: .zero)
    textView.coordinator = context.coordinator
    textView.isRichText = false
    textView.importsGraphics = false
    textView.allowsUndo = true
    textView.isAutomaticQuoteSubstitutionEnabled = false
    textView.isAutomaticDashSubstitutionEnabled = false
    textView.isAutomaticTextReplacementEnabled = false
    textView.isAutomaticSpellingCorrectionEnabled = false
    textView.isContinuousSpellCheckingEnabled = false
    textView.isGrammarCheckingEnabled = false
    textView.smartInsertDeleteEnabled = false
    textView.drawsBackground = false
    textView.font = CodeTheme.font
    textView.typingAttributes = [.font: CodeTheme.font, .foregroundColor: NSColor.labelColor]
    textView.textContainerInset = NSSize(width: 4, height: 10)
    textView.isVerticallyResizable = true
    textView.isHorizontallyResizable = false
    textView.autoresizingMask = [.width]
    textView.textContainer?.widthTracksTextView = true
    textView.textContainer?.containerSize = NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)
    textView.minSize = .zero
    textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
    textView.delegate = context.coordinator
    scrollView.documentView = textView

    if showsLineNumbers {
      let ruler = LineNumberRuler(textView: textView)
      scrollView.verticalRulerView = ruler
      scrollView.hasVerticalRuler = true
      scrollView.rulersVisible = true
    }

    context.coordinator.textView = textView
    context.coordinator.apply(self, force: true)
    return scrollView
  }

  func updateNSView(_ scrollView: NSScrollView, context: Context) {
    context.coordinator.apply(self, force: false)
  }

  static func dismantleNSView(_ scrollView: NSScrollView, coordinator: Coordinator) {
    coordinator.popup.close()
  }

  func makeCoordinator() -> Coordinator { Coordinator() }

  // MARK: - Coordinator

  @MainActor final class Coordinator: NSObject, NSTextViewDelegate {
    weak var textView: CodeTextView?
    var editor: CodeEditor?
    let popup = CompletionPopup()
    private var completionRange = NSRange(location: 0, length: 0)

    func apply(_ editor: CodeEditor, force: Bool) {
      self.editor = editor
      guard let textView else { return }
      textView.isEditable = editor.isEditable
      textView.isSelectable = true
      if force || textView.string != editor.text {
        let selection = textView.selectedRange()
        textView.string = editor.text
        let length = (editor.text as NSString).length
        textView.setSelectedRange(NSRange(location: min(selection.location, length), length: 0))
        highlight()
      }
    }

    func textDidChange(_ notification: Notification) {
      guard let textView else { return }
      highlight()
      editor?.onChange(textView.string)
    }

    func textViewDidChangeSelection(_ notification: Notification) {
      guard popup.isVisible, let textView else { return }
      let cursor = textView.selectedRange()
      if cursor.length > 0 || cursor.location < completionRange.location
        || cursor.location > completionRange.location + completionRange.length + 1
      {
        popup.close()
      }
    }

    func highlight() {
      guard let textView, let storage = textView.textStorage, let editor else { return }
      let text = textView.string
      let full = NSRange(location: 0, length: (text as NSString).length)
      storage.beginEditing()
      storage.setAttributes([.font: CodeTheme.font, .foregroundColor: NSColor.labelColor], range: full)
      switch editor.language {
      case .graphql:
        for (color, range) in CodeTheme.graphQLColors(text) {
          storage.addAttribute(.foregroundColor, value: color, range: range)
        }
      case .json:
        for (kind, range) in JSONText.tokens(text) {
          storage.addAttribute(.foregroundColor, value: CodeTheme.color(for: kind), range: range)
        }
      }
      storage.endEditing()
      (textView.enclosingScrollView?.verticalRulerView as? LineNumberRuler)?.textDidChange()
    }

    // MARK: Commands

    func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
      if popup.isVisible {
        switch selector {
        case #selector(NSResponder.moveUp(_:)):
          popup.moveSelection(-1)
          return true
        case #selector(NSResponder.moveDown(_:)):
          popup.moveSelection(1)
          return true
        case #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertTab(_:)):
          acceptCompletion()
          return true
        case #selector(NSResponder.cancelOperation(_:)):
          popup.close()
          return true
        default:
          break
        }
      }
      switch selector {
      case #selector(NSResponder.insertNewline(_:)):
        return insertIndentedNewline(textView)
      case #selector(NSResponder.insertTab(_:)):
        textView.insertText("  ", replacementRange: textView.selectedRange())
        return true
      case #selector(NSResponder.cancelOperation(_:)), #selector(NSTextView.complete(_:)):
        return showCompletions(explicit: true)
      case #selector(NSResponder.deleteBackward(_:)):
        if popup.isVisible {
          DispatchQueue.main.async { [weak self] in self?.showCompletions(explicit: false, keepOpen: true) }
        }
        return false
      default:
        return false
      }
    }

    /// Keeps the line's indent, adds a level after `{` or `(`, and puts a
    /// closing brace right after the cursor on its own line.
    private func insertIndentedNewline(_ textView: NSTextView) -> Bool {
      let text = textView.string as NSString
      let cursor = textView.selectedRange().location
      let lineStart = text.lineRange(for: NSRange(location: min(cursor, text.length), length: 0)).location
      var indent = ""
      var index = lineStart
      while index < cursor, text.character(at: index) == 0x20 {
        indent += " "
        index += 1
      }
      let before = cursor > 0 ? text.character(at: cursor - 1) : 0
      let after = cursor < text.length ? text.character(at: cursor) : 0
      if before == 0x7B || before == 0x28 {  // { (
        let closes = (before == 0x7B && after == 0x7D) || (before == 0x28 && after == 0x29)
        let insertion = "\n" + indent + "  " + (closes ? "\n" + indent : "")
        textView.insertText(insertion, replacementRange: textView.selectedRange())
        if closes {
          textView.setSelectedRange(NSRange(location: cursor + 1 + (indent as NSString).length + 2, length: 0))
        }
      } else {
        textView.insertText("\n" + indent, replacementRange: textView.selectedRange())
      }
      return true
    }

    // MARK: Completion

    func didInsert(_ string: String) {
      guard editor?.completions != nil, let last = string.utf16.last else { return }
      let triggers: Set<UInt16> = [0x24, 0x40, 0x28, 0x2E, 0x3A]  // $ @ ( . :
      if GraphQLLexer.isNameStart(last) || triggers.contains(last) || (popup.isVisible && GraphQLLexer.isNameContinue(last)) {
        showCompletions(explicit: false, keepOpen: popup.isVisible)
      } else {
        popup.close()
      }
    }

    @discardableResult
    func showCompletions(explicit: Bool, keepOpen: Bool = false) -> Bool {
      guard let textView, let completions = editor?.completions else { return false }
      let cursor = textView.selectedRange().location
      // `.` only counts once it completes `...`.
      if !explicit, !keepOpen, cursor > 0 {
        let text = textView.string as NSString
        if text.character(at: cursor - 1) == 0x2E, cursor < 3 || text.substring(with: NSRange(location: cursor - 3, length: 3)) != "..." {
          popup.close()
          return false
        }
      }
      guard let result = completions(textView.string, cursor), !result.items.isEmpty else {
        popup.close()
        return explicit
      }
      completionRange = result.replaceRange
      let anchor = NSRange(location: result.replaceRange.location, length: 0)
      var rect = textView.firstRect(forCharacterRange: anchor, actualRange: nil)
      if rect == .zero, let window = textView.window {
        rect = window.convertToScreen(textView.convert(textView.bounds, to: nil))
      }
      popup.show(items: result.items, below: rect, parent: textView.window) { [weak self] item in
        self?.insert(item)
      }
      return true
    }

    private func acceptCompletion() {
      guard let item = popup.selectedItem else { return popup.close() }
      insert(item)
    }

    private func insert(_ item: GraphQLCompletionItem) {
      guard let textView else { return }
      popup.close()
      let cursor = textView.selectedRange().location
      let end = max(cursor, completionRange.location + completionRange.length)
      let range = NSRange(location: completionRange.location, length: end - completionRange.location)
      textView.insertText(item.label, replacementRange: range)
    }
  }
}

// MARK: - Text view

final class CodeTextView: NSTextView {
  weak var coordinator: CodeEditor.Coordinator?

  override func insertText(_ string: Any, replacementRange: NSRange) {
    super.insertText(string, replacementRange: replacementRange)
    if let string = string as? String ?? (string as? NSAttributedString)?.string {
      coordinator?.didInsert(string)
    }
  }

  override func performKeyEquivalent(with event: NSEvent) -> Bool {
    guard window?.firstResponder === self else { return super.performKeyEquivalent(with: event) }
    let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
    if flags == .command, event.keyCode == 36 || event.keyCode == 76, let run = coordinator?.editor?.onRun {
      run()
      return true
    }
    if flags == .command, event.charactersIgnoringModifiers == "s", let save = coordinator?.editor?.onSave {
      save()
      return true
    }
    if flags == .control, event.keyCode == 49 {  // ⌃Space
      coordinator?.showCompletions(explicit: true)
      return true
    }
    return super.performKeyEquivalent(with: event)
  }

  override func resignFirstResponder() -> Bool {
    coordinator?.popup.close()
    return super.resignFirstResponder()
  }
}

// MARK: - Theme

@MainActor enum CodeTheme {
  static let font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)

  static func color(for kind: JSONText.Kind) -> NSColor {
    switch kind {
    case .key: return .labelColor
    case .string: return .systemGreen
    case .number: return .systemBlue
    case .literal: return .systemPurple
    }
  }

  /// Colours for GraphQL tokens: keywords and definition names, fragment
  /// spreads, variables, types in variable definitions, values and comments.
  static func graphQLColors(_ text: String) -> [(NSColor, NSRange)] {
    let tokens = GraphQLLexer.tokenize(text)
    var result: [(NSColor, NSRange)] = []
    var braceDepth = 0
    var parenDepth = 0
    for (index, token) in tokens.enumerated() {
      let previous = index > 0 ? tokens[index - 1] : nil
      switch token.kind {
      case .comment:
        result.append((.secondaryLabelColor, token.range))
      case .string:
        result.append((.systemGreen, token.range))
      case .number:
        result.append((.systemBlue, token.range))
      case .punctuator:
        switch token.text {
        case "{": braceDepth += 1
        case "}": braceDepth -= 1
        case "(": parenDepth += 1
        case ")": parenDepth -= 1
        case "$": result.append((.systemOrange, token.range))
        case "@": result.append((.systemPurple, token.range))
        case "...": result.append((.systemTeal, token.range))
        default: break
        }
        if braceDepth == 0, token.text == "{" || token.text == "}" {
          result.append((.systemPink, token.range))
        }
      case .name:
        let previousText = previous?.text
        if previousText == "$" {
          result.append((.systemOrange, token.range))
        } else if previousText == "@" {
          result.append((.systemPurple, token.range))
        } else if previousText == "..." {
          result.append((token.text == "on" ? .systemPink : .systemTeal, token.range))
        } else if braceDepth == 0, parenDepth == 0 {
          // query Name, fragment Name on Type
          result.append((.systemPink, token.range))
        } else if parenDepth > 0, braceDepth == 0, previousText == ":" || previousText == "[" {
          result.append((.systemBlue, token.range))  // variable types
        } else if previousText == "on", index > 1, tokens[index - 2].text == "..." {
          result.append((.systemPink, token.range))  // ... on Type
        } else if parenDepth > 0, previousText == ":" {
          result.append((.systemPurple, token.range))  // enum values, true, false, null
        } else if parenDepth > 0 {
          result.append((.secondaryLabelColor, token.range))  // argument names
        }
      }
    }
    return result
  }
}
