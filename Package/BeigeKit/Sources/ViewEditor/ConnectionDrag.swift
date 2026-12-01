import AppKit
import BeigeModels
import SwiftUI

/// What a connection drag carries, from a control on the canvas or a plug
/// circle in the Connections inspector to the Store in the outline.
public struct ConnectionDragPayload: Codable, Equatable, Sendable {
  public var windowId: String?
  public var viewId: String?
  public var menuId: String?
  public var itemId: String?
  /// The plug a circle was dragged from. Nil for a canvas drag: the drop
  /// target decides (a state field means Value, an action means Sends).
  public var plug: PlugKind?

  public init(
    windowId: String? = nil, viewId: String? = nil,
    menuId: String? = nil, itemId: String? = nil,
    plug: PlugKind? = nil
  ) {
    self.windowId = windowId
    self.viewId = viewId
    self.menuId = menuId
    self.itemId = itemId
    self.plug = plug
  }

  /// The payload as pasteboard data.
  public var data: Data? { try? JSONEncoder().encode(self) }

  /// The payload a pasteboard carries, if it carries one.
  public static func from(_ pasteboard: NSPasteboard) -> ConnectionDragPayload? {
    guard let data = pasteboard.data(forType: .codeBeigeConnection) else { return nil }
    return try? JSONDecoder().decode(ConnectionDragPayload.self, from: data)
  }

  /// A pasteboard item carrying the payload, for an `NSDraggingItem`.
  public var pasteboardItem: NSPasteboardItem {
    let item = NSPasteboardItem()
    if let data { item.setData(data, forType: .codeBeigeConnection) }
    return item
  }
}

extension NSPasteboard.PasteboardType {
  /// A Code Beige connection being dragged (`ConnectionDragPayload` as JSON).
  public static let codeBeigeConnection = Self("com.codebeige.connection")
}

/// A plug's circle in the Connections inspector, as Interface Builder drew
/// them: filled when connected. Dragging from it draws a noodle to the
/// Store (see `NoodleOverlay`); clicking it asks what to connect.
public struct PlugCircle: NSViewRepresentable {
  let isConnected: Bool
  let isManual: Bool
  let isDisabled: Bool
  let payload: ConnectionDragPayload
  let onClick: (NSView) -> Void

  public init(
    isConnected: Bool, isManual: Bool, isDisabled: Bool, payload: ConnectionDragPayload,
    onClick: @escaping (NSView) -> Void
  ) {
    self.isConnected = isConnected
    self.isManual = isManual
    self.isDisabled = isDisabled
    self.payload = payload
    self.onClick = onClick
  }

  public func makeNSView(context: Context) -> PlugCircleView {
    PlugCircleView()
  }

  public func updateNSView(_ view: PlugCircleView, context: Context) {
    view.isConnected = isConnected
    view.isManual = isManual
    view.isDisabled = isDisabled
    view.payload = payload
    view.onClick = onClick
    view.needsDisplay = true
  }

  public func sizeThatFits(_ proposal: ProposedViewSize, nsView: PlugCircleView, context: Context) -> CGSize? {
    CGSize(width: 14, height: 14)
  }
}

/// The AppKit side of `PlugCircle`: draws the circle and starts the drag.
public final class PlugCircleView: NSView, NSDraggingSource {
  var isConnected = false
  var isManual = false
  var isDisabled = false
  var payload = ConnectionDragPayload()
  var onClick: ((NSView) -> Void)?
  private var mouseDownPoint: NSPoint?
  private var dragging = false

  public override var intrinsicContentSize: NSSize { NSSize(width: 14, height: 14) }

  public override func draw(_ dirtyRect: NSRect) {
    let circle = NSBezierPath(ovalIn: bounds.insetBy(dx: 2, dy: 2))
    circle.lineWidth = 1.5
    let color: NSColor = isDisabled ? .tertiaryLabelColor : (isManual ? .systemOrange : .systemBlue)
    if isConnected {
      color.setFill()
      circle.fill()
    }
    color.setStroke()
    if isManual { circle.setLineDash([2, 1.5], count: 2, phase: 0) }
    circle.stroke()
  }

  public override func mouseDown(with event: NSEvent) {
    guard !isDisabled else { return }
    mouseDownPoint = convert(event.locationInWindow, from: nil)
    dragging = false
  }

  public override func mouseDragged(with event: NSEvent) {
    guard !isDisabled, !dragging, let start = mouseDownPoint else { return }
    let point = convert(event.locationInWindow, from: nil)
    guard hypot(point.x - start.x, point.y - start.y) > 3 else { return }
    dragging = true
    let item = NSDraggingItem(pasteboardWriter: payload.pasteboardItem)
    item.setDraggingFrame(bounds, contents: Self.dragImage)
    beginDraggingSession(with: [item], event: event, source: self)
    if let window {
      let center = window.convertPoint(toScreen: convert(NSPoint(x: bounds.midX, y: bounds.midY), to: nil))
      NoodleOverlay.shared.begin(from: center, over: window)
    }
  }

  public override func mouseUp(with event: NSEvent) {
    defer { mouseDownPoint = nil }
    guard !isDisabled, !dragging, mouseDownPoint != nil else { return }
    onClick?(self)
  }

  public func draggingSession(
    _ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext
  ) -> NSDragOperation {
    context == .withinApplication ? .link : []
  }

  public func draggingSession(_ session: NSDraggingSession, movedTo screenPoint: NSPoint) {
    NoodleOverlay.shared.update(to: screenPoint)
  }

  public func draggingSession(
    _ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation
  ) {
    NoodleOverlay.shared.end()
    dragging = false
  }

  /// A small blue dot: the noodle itself is the drag's picture.
  static let dragImage: NSImage = {
    let image = NSImage(size: NSSize(width: 10, height: 10))
    image.lockFocus()
    NSColor.systemBlue.setFill()
    NSBezierPath(ovalIn: NSRect(x: 0, y: 0, width: 10, height: 10)).fill()
    image.unlockFocus()
    return image
  }()
}
