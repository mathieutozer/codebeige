import ClassicRendering
import BeigeModels
import SwiftUI

/// SwiftUI wrapper that renders the Classic Mac view hierarchy preview.
///
/// Uses ``ClassicViewRenderer`` to draw an NSImage from the view tree,
/// updating whenever the views array changes. Supports click-to-select,
/// selection highlighting, drag-to-move (title bar), and drag-to-resize
/// (bottom-right corner).
public struct ClassicCanvasView: NSViewRepresentable {
  public let views: [ViewDefinition]
  public let prototypeViews: [ViewDefinition]
  public let windowTitle: String
  public let windowWidth: Int
  public let windowHeight: Int
  public let showWindowChrome: Bool
  public var selectedViewId: String?
  /// A view to outline in blue: one end of the connection the pointer is
  /// over in the Connections inspector.
  public var highlightedViewId: String?
  public var onViewSelected: ((String?) -> Void)?
  public var onWindowResized: ((Int, Int) -> Void)?

  public init(
    views: [ViewDefinition],
    prototypeViews: [ViewDefinition] = [],
    windowTitle: String = "Window",
    windowWidth: Int = 500,
    windowHeight: Int = 300,
    showWindowChrome: Bool = true,
    selectedViewId: String? = nil,
    highlightedViewId: String? = nil,
    onViewSelected: ((String?) -> Void)? = nil,
    onWindowResized: ((Int, Int) -> Void)? = nil
  ) {
    self.views = views
    self.prototypeViews = prototypeViews
    self.windowTitle = windowTitle
    self.windowWidth = windowWidth
    self.windowHeight = windowHeight
    self.showWindowChrome = showWindowChrome
    self.selectedViewId = selectedViewId
    self.highlightedViewId = highlightedViewId
    self.onViewSelected = onViewSelected
    self.onWindowResized = onWindowResized
  }

  public func makeNSView(context: Context) -> ClassicCanvasNSView {
    ClassicCanvasNSView()
  }

  public func updateNSView(_ nsView: ClassicCanvasNSView, context: Context) {
    nsView.views = views
    nsView.prototypeViews = prototypeViews
    nsView.windowTitle = windowTitle
    nsView.windowWidth = windowWidth
    nsView.windowHeight = windowHeight
    nsView.showWindowChrome = showWindowChrome
    nsView.selectedViewId = selectedViewId
    nsView.highlightedViewId = highlightedViewId
    nsView.onViewSelected = onViewSelected
    nsView.onWindowResized = onWindowResized
    nsView.needsDisplay = true
  }
}

/// NSView that draws the Classic Mac view hierarchy using Core Graphics.
///
/// Supports click-to-select, drag-to-move (title bar), and drag-to-resize
/// (bottom-right corner). Draws a selection highlight around the selected view.
public class ClassicCanvasNSView: NSView {
  var views: [ViewDefinition] = []
  var prototypeViews: [ViewDefinition] = []
  var showWindowChrome: Bool = true
  var selectedViewId: String?
  var highlightedViewId: String?
  var onViewSelected: ((String?) -> Void)?
  var onWindowResized: ((Int, Int) -> Void)?

  /// Stores the rendered frame of each view from the last draw pass.
  private var renderContext = RenderContext()

  override public var isFlipped: Bool { true }

  /// The window title displayed in the title bar chrome.
  var windowTitle: String = "Window"

  /// Window dimensions from the model (in classic Mac pixels).
  var windowWidth: Int = 500
  var windowHeight: Int = 300

  /// Transient position of the window on the canvas (not persisted).
  private var windowOrigin = NSPoint(x: 16, y: 16)

  // MARK: - Drag State

  private enum DragMode {
    case none
    case move(startMousePoint: NSPoint, startOrigin: NSPoint)
    case resize(startMousePoint: NSPoint, startWidth: Int, startHeight: Int)
  }

  private var dragMode: DragMode = .none

  /// Hit zone size for the resize handle in the bottom-right corner.
  private static let resizeHandleSize: CGFloat = 10

  /// Minimum window dimensions during resize.
  private static let minWindowWidth: CGFloat = 100
  private static let minWindowHeight: CGFloat = 60

  // MARK: - Drawing

  /// The rect occupied by the classic window (excluding shadow).
  private var windowRect: NSRect {
    NSRect(
      x: windowOrigin.x,
      y: windowOrigin.y,
      width: CGFloat(windowWidth),
      height: CGFloat(windowHeight)
    )
  }

  /// Padding around the content when rendering without window chrome.
  private static let chromelessPadding: CGFloat = 16

  override public func draw(_ dirtyRect: NSRect) {
    guard let cgContext = NSGraphicsContext.current?.cgContext else { return }

    // Disable interpolation globally for crisp pixel art
    cgContext.interpolationQuality = .none

    // Draw desktop pattern background
    NSColor(white: 0.75, alpha: 1.0).setFill()
    cgContext.fill(bounds)
    ClassicWindowRenderer.drawDesktopPattern(in: bounds)

    let contentRect: NSRect
    if showWindowChrome {
      // Draw window chrome at model dimensions
      let rect = windowRect
      ClassicWindowRenderer.drawWindow(title: windowTitle, in: rect)

      // Content area sits below: 1px border + titleBarHeight + 1px separator
      let titleBarHeight = ClassicWindowRenderer.titleBarHeight
      let contentTop = 1 + titleBarHeight + 1
      contentRect = NSRect(
        x: rect.minX + 1,
        y: rect.minY + contentTop,
        width: rect.width - 2,
        height: rect.height - contentTop - 1
      )
    } else {
      // No chrome — render content with padding
      let pad = Self.chromelessPadding
      contentRect = bounds.insetBy(dx: pad, dy: pad)
    }

    // Render the view tree with frame tracking
    renderContext = RenderContext()
    renderContext.contentOffset = contentRect.origin
    renderContext.rootViews = views + prototypeViews
    let image = ClassicViewRenderer.render(
      views,
      size: contentRect.size,
      context: renderContext
    )
    image.draw(in: contentRect)

    // Draw selection highlight (clipped to content area, stroke drawn inside)
    if let selectedId = selectedViewId,
      let frame = renderContext.viewFrames[selectedId]
    {
      NSGraphicsContext.current?.saveGraphicsState()
      NSBezierPath(rect: contentRect).addClip()
      let highlightRect = frame.intersection(contentRect)
      NSColor.systemBlue.withAlphaComponent(0.3).setFill()
      highlightRect.fill()
      NSColor.systemBlue.setStroke()
      // Stroke inset so the 2px border is fully inside the highlight area
      let path = NSBezierPath(rect: highlightRect.insetBy(dx: 1, dy: 1))
      path.lineWidth = 2
      path.stroke()
      NSGraphicsContext.current?.restoreGraphicsState()
    }

    // Connection highlight: an outline only, so it reads over a selection.
    if let highlightedId = highlightedViewId,
      let frame = renderContext.viewFrames[highlightedId]
    {
      NSGraphicsContext.current?.saveGraphicsState()
      NSBezierPath(rect: contentRect).addClip()
      NSColor.systemBlue.setStroke()
      let path = NSBezierPath(rect: frame.intersection(contentRect).insetBy(dx: 1, dy: 1))
      path.lineWidth = 2
      path.setLineDash([4, 2], count: 2, phase: 0)
      path.stroke()
      NSGraphicsContext.current?.restoreGraphicsState()
    }
  }

  // MARK: - Cursor

  override public func resetCursorRects() {
    guard showWindowChrome else { return }
    let rect = windowRect
    // Resize handle in bottom-right corner
    let handleSize = Self.resizeHandleSize
    let resizeRect = NSRect(
      x: rect.maxX - handleSize,
      y: rect.maxY - handleSize,
      width: handleSize,
      height: handleSize
    )
    addCursorRect(resizeRect, cursor: .resizeNWSE)
  }

  // MARK: - Mouse Interaction

  override public func mouseDown(with event: NSEvent) {
    let point = convert(event.locationInWindow, from: nil)

    if showWindowChrome {
      let rect = windowRect
      let titleBarHeight = ClassicWindowRenderer.titleBarHeight

      // Check resize handle (bottom-right corner)
      let handleSize = Self.resizeHandleSize
      let resizeZone = NSRect(
        x: rect.maxX - handleSize,
        y: rect.maxY - handleSize,
        width: handleSize,
        height: handleSize
      )
      if resizeZone.contains(point) {
        dragMode = .resize(
          startMousePoint: point,
          startWidth: windowWidth,
          startHeight: windowHeight
        )
        return
      }

      // Check title bar (move)
      let titleBarRect = NSRect(
        x: rect.minX,
        y: rect.minY,
        width: rect.width,
        height: titleBarHeight + 1  // +1 for border
      )
      if titleBarRect.contains(point) {
        dragMode = .move(
          startMousePoint: point,
          startOrigin: windowOrigin
        )
        return
      }
    }

    // Fall through to view selection
    dragMode = .none
    var bestMatch: (id: String, area: CGFloat)?
    for (viewId, frame) in renderContext.viewFrames {
      guard frame.contains(point) else { continue }
      let area = frame.width * frame.height
      if bestMatch == nil || area < bestMatch!.area {
        bestMatch = (viewId, area)
      }
    }
    onViewSelected?(bestMatch?.id)
  }

  override public func mouseDragged(with event: NSEvent) {
    let point = convert(event.locationInWindow, from: nil)

    switch dragMode {
    case .none:
      break

    case let .move(startMouse, startOrigin):
      let dx = point.x - startMouse.x
      let dy = point.y - startMouse.y
      windowOrigin = NSPoint(
        x: startOrigin.x + dx,
        y: startOrigin.y + dy
      )
      window?.invalidateCursorRects(for: self)
      needsDisplay = true

    case let .resize(startMouse, startW, startH):
      let dx = point.x - startMouse.x
      let dy = point.y - startMouse.y
      windowWidth = max(
        Int(Self.minWindowWidth),
        startW + Int(dx)
      )
      windowHeight = max(
        Int(Self.minWindowHeight),
        startH + Int(dy)
      )
      window?.invalidateCursorRects(for: self)
      needsDisplay = true
    }
  }

  override public func mouseUp(with event: NSEvent) {
    switch dragMode {
    case .resize:
      onWindowResized?(windowWidth, windowHeight)
    case .move, .none:
      break
    }
    dragMode = .none
  }
}

// MARK: - Resize Cursor

extension NSCursor {
  /// A diagonal NW↔SE resize cursor.
  @MainActor fileprivate static let resizeNWSE: NSCursor = {
    NSCursor(image: NSCursor.crosshair.image, hotSpot: NSPoint(x: 8, y: 8))
  }()
}
