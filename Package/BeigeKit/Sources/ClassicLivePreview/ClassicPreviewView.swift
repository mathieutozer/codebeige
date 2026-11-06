import AppKit
import SwiftUI

/// NSView that renders a Classic Mac app preview and forwards mouse/keyboard events.
///
/// - `isFlipped = true` matches FrameBuffer's top-down coordinate system
/// - Draws with `interpolationQuality = .none` for crisp pixel rendering
/// - Uses a display link timer for smooth re-rendering at 30fps
public class ClassicPreviewNSView: NSView {
  private var session: ClassicPreviewSession
  nonisolated(unsafe) private var displayTimer: Timer?
  private var currentImage: CGImage?

  public init(session: ClassicPreviewSession) {
    self.session = session
    super.init(frame: .zero)
    setupTimer()
  }

  /// Replace the session with a newly loaded one (e.g. after a preview rebuild).
  func replaceSession(_ newSession: ClassicPreviewSession) {
    guard newSession !== session else { return }
    session = newSession
    currentImage = nil
    // Schedule a redraw on the next run-loop iteration. Setting needsDisplay
    // during updateNSView (inside SwiftUI's layout pass) gets overwritten by
    // SwiftUI's compositor. The async dispatch escapes that cycle.
    DispatchQueue.main.async { [weak self] in
      guard let self else { return }
      self.currentImage = self.session.render()
      self.needsDisplay = true
    }
  }

  @available(*, unavailable)
  required init?(coder _: NSCoder) {
    fatalError("init(coder:) is not supported")
  }

  deinit {
    displayTimer?.invalidate()
  }

  public override var isFlipped: Bool { true }
  public override var acceptsFirstResponder: Bool { true }

  // MARK: - Rendering

  private func setupTimer() {
    // Use .common RunLoop mode so the timer fires in SwiftUI-hosted views.
    // Timer.scheduledTimer uses .default mode which doesn't fire inside
    // NSViewRepresentable-hosted views.
    let timer = Timer(timeInterval: 1.0 / 30.0, repeats: true) {
      [weak self] _ in
      MainActor.assumeIsolated {
        guard let self else { return }
        if self.session.needsDisplay || self.currentImage == nil {
          self.currentImage = self.session.render()
          self.needsDisplay = true
        }
      }
    }
    RunLoop.main.add(timer, forMode: .common)
    displayTimer = timer
  }

  public override func draw(_ dirtyRect: NSRect) {
    guard let ctx = NSGraphicsContext.current?.cgContext else { return }

    // Render initial frame if needed
    if currentImage == nil {
      currentImage = session.render()
    }

    guard let image = currentImage else { return }

    // CGImage is bottom-up but FrameBuffer pixels are top-down.
    // In a flipped NSView, we need to flip the CGContext to draw correctly.
    ctx.saveGState()
    ctx.translateBy(x: 0, y: bounds.height)
    ctx.scaleBy(x: 1, y: -1)
    ctx.interpolationQuality = .none
    ctx.draw(image, in: bounds)
    ctx.restoreGState()
  }

  // MARK: - Mouse Events

  public override func mouseDown(with event: NSEvent) {
    let pt = convert(event.locationInWindow, from: nil)
    session.mouseDown(x: Int(pt.x), y: Int(pt.y))
    currentImage = session.render()
    needsDisplay = true
  }

  public override func mouseDragged(with event: NSEvent) {
    let pt = convert(event.locationInWindow, from: nil)
    session.mouseDragged(x: Int(pt.x), y: Int(pt.y))
    currentImage = session.render()
    needsDisplay = true
  }

  public override func mouseUp(with event: NSEvent) {
    let pt = convert(event.locationInWindow, from: nil)
    session.mouseUp(x: Int(pt.x), y: Int(pt.y))
    currentImage = session.render()
    needsDisplay = true
  }

  // MARK: - Keyboard Events

  public override func keyDown(with event: NSEvent) {
    // With Command the Mac gets the plain key (Command-C is "c").
    let typed = event.modifierFlags.contains(.command) ? event.charactersIgnoringModifiers : event.characters
    guard let scalar = typed?.unicodeScalars.first, let charCode = Self.macCharCode(scalar) else { return }

    var modifiers: Int = 0
    if event.modifierFlags.contains(.command) { modifiers |= 256 }  // cmdKey
    if event.modifierFlags.contains(.shift) { modifiers |= 512 }  // shiftKey
    if event.modifierFlags.contains(.option) { modifiers |= 2048 }  // optionKey
    if event.modifierFlags.contains(.control) { modifiers |= 4096 }  // controlKey

    session.keyDown(charCode: charCode, modifiers: modifiers)
    currentImage = session.render()
    needsDisplay = true
  }

  /// The character code a Mac's keyboard gives for a key macOS reports: its
  /// Delete key is backspace (8) there, fn-Delete is 0x7F, the arrows and
  /// Home, End, Page Up and Page Down have control codes, and the rest is
  /// Mac OS Roman.
  static func macCharCode(_ scalar: Unicode.Scalar) -> Int? {
    switch scalar.value {
    case 0x7F: return 0x08                   // Delete
    case 0xF728: return 0x7F                 // forward delete
    case 0xF700: return 0x1E                 // up
    case 0xF701: return 0x1F                 // down
    case 0xF702: return 0x1C                 // left
    case 0xF703: return 0x1D                 // right
    case 0xF729: return 0x01                 // Home
    case 0xF72B: return 0x04                 // End
    case 0xF72C: return 0x0B                 // Page Up
    case 0xF72D: return 0x0C                 // Page Down
    case 0x19: return 0x09                   // Shift-Tab is still Tab
    case 0xF700...0xF8FF: return nil         // other function keys
    case 0..<0x80: return Int(scalar.value)
    default:
      return String(scalar).data(using: .macOSRoman).flatMap { $0.first }.map(Int.init)
    }
  }
}

/// SwiftUI wrapper for `ClassicPreviewNSView`.
///
/// Displays a live, interactive Classic Mac app preview.
/// The view is completely app-agnostic — it renders pixels and forwards events.
public struct ClassicPreviewView: NSViewRepresentable {
  private let session: ClassicPreviewSession

  public init(session: ClassicPreviewSession) {
    self.session = session
  }

  public func makeNSView(context _: Context) -> ClassicPreviewNSView {
    ClassicPreviewNSView(session: session)
  }

  public func updateNSView(_ nsView: ClassicPreviewNSView, context _: Context) {
    nsView.replaceSession(session)
  }
}
