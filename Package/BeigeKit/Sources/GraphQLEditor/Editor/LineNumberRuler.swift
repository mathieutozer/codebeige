import AppKit

/// Line numbers in the gutter of a `CodeEditor`.
final class LineNumberRuler: NSRulerView {
  private weak var textView: NSTextView?
  /// UTF-16 offsets where each line starts.
  private var lineStarts: [Int] = [0]

  init(textView: NSTextView) {
    self.textView = textView
    super.init(scrollView: textView.enclosingScrollView, orientation: .verticalRuler)
    clientView = textView
    ruleThickness = 36
    NotificationCenter.default.addObserver(
      self, selector: #selector(boundsChanged), name: NSView.boundsDidChangeNotification,
      object: textView.enclosingScrollView?.contentView)
    textDidChange()
  }

  required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  @objc private func boundsChanged() { needsDisplay = true }

  func textDidChange() {
    guard let text = textView?.string else { return }
    var starts = [0]
    let units = Array(text.utf16)
    for (index, unit) in units.enumerated()
    where unit == 0x0A || (unit == 0x0D && (index + 1 == units.count || units[index + 1] != 0x0A)) {
      starts.append(index + 1)
    }
    lineStarts = starts
    let digits = max(2, String(starts.count).count)
    ruleThickness = CGFloat(digits) * 7.5 + 16
    needsDisplay = true
  }

  /// Just the numbers: no ruler background or edge line.
  override func draw(_ dirtyRect: NSRect) {
    drawHashMarksAndLabels(in: dirtyRect)
  }

  override func drawHashMarksAndLabels(in rect: NSRect) {
    guard let textView, let layoutManager = textView.layoutManager, let container = textView.textContainer else { return }
    let attributes: [NSAttributedString.Key: Any] = [
      .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular),
      .foregroundColor: NSColor.tertiaryLabelColor,
    ]
    let visible = textView.visibleRect
    let glyphs = layoutManager.glyphRange(forBoundingRect: visible, in: container)
    let characters = layoutManager.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
    let offset = convert(NSPoint.zero, from: textView).y + textView.textContainerInset.height

    var line = lineIndex(for: characters.location)
    while line < lineStarts.count, lineStarts[line] <= characters.location + characters.length {
      let start = lineStarts[line]
      let fragment: NSRect
      if start >= (textView.string as NSString).length, layoutManager.extraLineFragmentTextContainer != nil {
        fragment = layoutManager.extraLineFragmentRect
      } else {
        let glyph = layoutManager.glyphIndexForCharacter(at: start)
        fragment = layoutManager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
      }
      let label = "\(line + 1)" as NSString
      let size = label.size(withAttributes: attributes)
      let y = offset + fragment.minY + (fragment.height - size.height) / 2
      label.draw(at: NSPoint(x: ruleThickness - size.width - 8, y: y), withAttributes: attributes)
      line += 1
    }
  }

  private func lineIndex(for location: Int) -> Int {
    var low = 0
    var high = lineStarts.count - 1
    while low < high {
      let mid = (low + high + 1) / 2
      if lineStarts[mid] <= location { low = mid } else { high = mid - 1 }
    }
    return low
  }
}
