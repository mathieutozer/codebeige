import AppKit

/// The noodle: the blue line Interface Builder drew from a control to what
/// it connects to while you Control-dragged. A transparent window over the
/// document window draws it, so it can cross from the canvas to the outline
/// (two different views) while an `NSDraggingSession` does the dropping.
@MainActor
public final class NoodleOverlay {
  public static let shared = NoodleOverlay()

  private var window: NSWindow?
  private weak var parent: NSWindow?
  private let view = NoodleView()

  private init() {}

  /// Start drawing from a point (screen coordinates) over a window.
  public func begin(from screenPoint: NSPoint, over parent: NSWindow) {
    end()
    let overlay = NSWindow(contentRect: parent.frame, styleMask: .borderless, backing: .buffered, defer: false)
    overlay.isOpaque = false
    overlay.backgroundColor = .clear
    overlay.hasShadow = false
    overlay.ignoresMouseEvents = true
    overlay.isReleasedWhenClosed = false
    overlay.contentView = view
    view.frame = NSRect(origin: .zero, size: parent.frame.size)
    view.start = overlay.convertPoint(fromScreen: screenPoint)
    view.end = view.start
    view.isOverTarget = false
    parent.addChildWindow(overlay, ordered: .above)
    window = overlay
    self.parent = parent
    view.needsDisplay = true
  }

  /// Follow the pointer (screen coordinates).
  public func update(to screenPoint: NSPoint) {
    guard let window else { return }
    view.end = window.convertPoint(fromScreen: screenPoint)
    view.needsDisplay = true
  }

  /// Whether the pointer is over a target that accepts the connection: the
  /// noodle is solid there and faded elsewhere.
  public func setOverTarget(_ isOverTarget: Bool) {
    guard window != nil, view.isOverTarget != isOverTarget else { return }
    view.isOverTarget = isOverTarget
    view.needsDisplay = true
  }

  public func end() {
    guard let window else { return }
    parent?.removeChildWindow(window)
    window.orderOut(nil)
    self.window = nil
    parent = nil
  }
}

/// Draws one noodle: a curve that sags a little, a dot where it starts.
private final class NoodleView: NSView {
  var start = NSPoint.zero
  var end = NSPoint.zero
  var isOverTarget = false

  override func draw(_ dirtyRect: NSRect) {
    let color = NSColor.systemBlue.withAlphaComponent(isOverTarget ? 1 : 0.5)
    let distance = hypot(end.x - start.x, end.y - start.y)
    let sag = min(40, distance / 4)
    let path = NSBezierPath()
    path.move(to: start)
    path.curve(
      to: end,
      controlPoint1: NSPoint(x: start.x + (end.x - start.x) / 3, y: start.y - sag),
      controlPoint2: NSPoint(x: start.x + 2 * (end.x - start.x) / 3, y: end.y - sag))
    path.lineCapStyle = .round
    // A white edge keeps the line readable over any control.
    NSColor.white.withAlphaComponent(isOverTarget ? 0.9 : 0.5).setStroke()
    path.lineWidth = 5
    path.stroke()
    color.setStroke()
    path.lineWidth = 3
    path.stroke()

    color.setFill()
    NSBezierPath(ovalIn: NSRect(x: start.x - 5, y: start.y - 5, width: 10, height: 10)).fill()
  }
}
