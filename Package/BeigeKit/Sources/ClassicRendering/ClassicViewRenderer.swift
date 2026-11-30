import AppKit
import BeigeModels

/// Accumulates view ID → rendered frame mappings during a render pass.
/// Used for canvas hit-testing and selection highlighting.
public final class RenderContext: @unchecked Sendable {
  public var viewFrames: [String: NSRect] = [:]

  /// Pre-computed layout frames from ``FlexLayoutEngine``.
  /// Populated before drawing so container draw methods can look up
  /// child positions instead of computing them inline.
  public var layoutFrames: [String: CGRect] = [:]

  /// The offset from the image origin to the content area in the canvas.
  /// Set by ClassicCanvasNSView before rendering so frames can be
  /// converted to canvas coordinates for hit-testing.
  public var contentOffset: NSPoint = .zero

  /// All root-level views in the current window, used for resolving
  /// prototype cell references in ColumnListView columns.
  public var rootViews: [ViewDefinition] = []

  public init() {}

  func record(id: String, frame: NSRect) {
    viewFrames[id] = NSRect(
      x: frame.origin.x + contentOffset.x,
      y: frame.origin.y + contentOffset.y,
      width: frame.size.width,
      height: frame.size.height
    )
  }
}

/// Renders a Classic Mac view hierarchy to an NSImage using Core Graphics.
///
/// Draws authentic System 7-era UI elements: beveled buttons, 3D-effect group boxes,
/// pixel-exact checkboxes, and text drawn in the Chicago-style system font.
public enum ClassicViewRenderer {

  // MARK: - GA Color Ramp (14-level grayscale matching PowerPlant UGAColorRamp)

  private static func gaColor(_ index: Int) -> NSColor {
    let values: [CGFloat] = [
      1.000,  // 0  White
      0.933,  // 1  Gray1
      0.867,  // 2  Gray2
      0.800,  // 3  Gray3
      0.733,  // 4  Gray4
      0.667,  // 5  Gray5
      0.600,  // 6  Gray6
      0.533,  // 7  Gray7
      0.467,  // 8  Gray8
      0.400,  // 9  Gray9
      0.333,  // 10 Gray10
      0.267,  // 11 Gray11
      0.133,  // 12 Gray12
      0.000,  // 13 Black
      0.200,  // 14 GrayA1 (indeterminate progress bar)
    ]
    // Indices 15-19 are non-grayscale (purple ramp), handled separately
    if index >= 15 {
      return gaColorExtended(index)
    }
    let clamped = max(0, min(14, index))
    return NSColor(white: values[clamped], alpha: 1.0)
  }

  private static func gaColorExtended(_ index: Int) -> NSColor {
    switch index {
    case 15:  // GrayA2 (~7%, nearly black)
      return NSColor(white: 0.067, alpha: 1.0)
    case 16:  // Purple1
      return NSColor(red: 204 / 255.0, green: 204 / 255.0, blue: 255 / 255.0, alpha: 1.0)
    case 17:  // Purple2
      return NSColor(red: 153 / 255.0, green: 153 / 255.0, blue: 255 / 255.0, alpha: 1.0)
    case 18:  // Purple3
      return NSColor(red: 102 / 255.0, green: 102 / 255.0, blue: 204 / 255.0, alpha: 1.0)
    case 19:  // Purple4
      return NSColor(red: 51 / 255.0, green: 51 / 255.0, blue: 153 / 255.0, alpha: 1.0)
    default:
      return NSColor.black
    }
  }

  // Convenience aliases matching GA ramp positions
  private static let white = NSColor.white
  private static let black = NSColor.black
  private static let lightGray = NSColor(white: 0.867, alpha: 1.0)  // GA Gray2
  private static let midGray = NSColor(white: 0.667, alpha: 1.0)  // GA Gray5
  private static let darkGray = NSColor(white: 0.467, alpha: 1.0)  // GA Gray8
  private static let windowBackground = NSColor(white: 0.867, alpha: 1.0)  // GA Gray2

  // MARK: - Layout Constants

  static let defaultSpacing: CGFloat = 4
  private static let buttonPadding: CGFloat = 15
  private static let buttonHeight: CGFloat = 20
  private static let checkboxSize: CGFloat = 12
  private static let radioSize: CGFloat = 12
  private static let textFieldHeight: CGFloat = 18
  private static let separatorHeight: CGFloat = 2
  private static let progressBarHeight: CGFloat = 14
  private static let popupHeight: CGFloat = 20
  /// Width of the arrow box at the right of a pop-up button (PopupMenuView::kArrowBoxWidth).
  private static let popupArrowBoxWidth: CGFloat = 20
  private static let groupBoxPadding: CGFloat = 10
  private static let groupBoxTitleHeight: CGFloat = 14
  private static let iconSize: CGFloat = 32
  private static let spacerMinSize: CGFloat = 8
  private static let textEditorHeight: CGFloat = 60
  private static let rectangleHeight: CGFloat = 40
  private static let imageSize: CGFloat = 64

  // TabBarView's chrome, as the SDK class draws it (TabBar.h).
  static let tabStripHeight: CGFloat = 20
  static let tabPanelPadding: CGFloat = 8
  private static let tabHPad: CGFloat = 14
  private static let tabSpacing: CGFloat = 6
  private static let tabInset: CGFloat = 2
  private static let tabChamfer: CGFloat = 3

  // DatePickerView's grid, as the SDK class draws it (DatePickerView.h).
  private static let dateCellWidth: CGFloat = 26
  private static let dateCellHeight: CGFloat = 20
  private static let dateHeaderHeight: CGFloat = 24
  private static let dateWeekdayHeight: CGFloat = 16
  private static let datePaddingX: CGFloat = 8
  private static let datePaddingY: CGFloat = 6

  private static var systemFont: NSFont {
    ClassicFontProvider.systemFont(ofSize: 11)
  }

  private static var smallFont: NSFont {
    ClassicFontProvider.systemFont(ofSize: 10)
  }

  // MARK: - Public API

  /// Renders the given view definition tree at the specified size.
  public static func render(_ views: [ViewDefinition], size: NSSize) -> NSImage {
    render(views, size: size, context: nil)
  }

  /// Renders the given view definition tree, recording view frames into the context.
  public static func render(
    _ views: [ViewDefinition],
    size: NSSize,
    context: RenderContext?
  ) -> NSImage {
    // Compute layout for the entire tree before drawing.
    // Always create an internal context so container draw methods can
    // look up pre-computed child frames even when no external context is given.
    let internalContext = context ?? RenderContext()
    let containerRect = CGRect(origin: .zero, size: size)
    let layoutFrames = FlexLayoutEngine.layout(views, in: containerRect)
    internalContext.layoutFrames = layoutFrames
    if internalContext.rootViews.isEmpty {
      internalContext.rootViews = views
    }

    return NSImage(size: size, flipped: true) { rect in
      windowBackground.setFill()
      rect.fill()

      for view in views {
        if let frame = layoutFrames[view.id] {
          draw(view, in: frame, context: internalContext)
        }
      }

      return true
    }
  }

  // MARK: - Measurement

  /// Computes the size a view needs at the given max width.
  static func measure(_ view: ViewDefinition, maxWidth: CGFloat) -> NSSize {
    switch view.type {
    case .vStack:
      return measureVStack(view, maxWidth: maxWidth)
    case .hStack:
      return measureHStack(view, maxWidth: maxWidth)
    case .text:
      let text = view.properties.title ?? view.name
      let attrs = textAttributes(for: view)
      let textSize = (text as NSString).size(withAttributes: attrs)
      return NSSize(width: min(textSize.width + 2, maxWidth), height: textSize.height + 2)
    case .button:
      let title = view.properties.title ?? view.name
      let attrs = textAttributes(for: view)
      let textSize = (title as NSString).size(withAttributes: attrs)
      let isDefault = view.properties.isDefault ?? false
      let defaultInset: CGFloat = isDefault ? 6 : 0
      // As the Classic SDK sizes it: the title with 15 points each side, at least 58.
      return NSSize(
        width: min(max(ceil(textSize.width) + buttonPadding * 2, 58) + defaultInset, maxWidth),
        height: buttonHeight + defaultInset
      )
    case .checkbox, .radioButton:
      let title = view.properties.title ?? view.name
      let textSize = (title as NSString).size(withAttributes: [.font: systemFont])
      return NSSize(
        width: min(checkboxSize + 6 + textSize.width, maxWidth),
        height: max(checkboxSize, textSize.height) + 2
      )
    case .textField:
      return NSSize(width: maxWidth, height: textFieldHeight)
    case .scrollView:
      return measureVStack(view, maxWidth: maxWidth)
    case .separator:
      return NSSize(width: maxWidth, height: separatorHeight)
    case .spacer:
      return NSSize(width: spacerMinSize, height: spacerMinSize)
    case .list:
      return measureVStack(view, maxWidth: maxWidth)
    case .groupBox:
      return measureGroupBox(view, maxWidth: maxWidth)
    case .progressBar:
      return NSSize(width: maxWidth, height: progressBarHeight)
    case .popupMenu:
      // PopupMenuView::kDefaultWidth
      return NSSize(width: min(150, maxWidth), height: popupHeight)
    case .icon:
      return NSSize(width: iconSize, height: iconSize)
    case .textEditor:
      return NSSize(width: maxWidth, height: textEditorHeight)
    case .rectangle:
      return NSSize(width: maxWidth, height: rectangleHeight)
    case .image:
      return NSSize(width: imageSize, height: imageSize)
    case .outlineView:
      return NSSize(width: maxWidth, height: 120)
    case .chasingArrows:
      return NSSize(width: 16, height: 16)
    case .columnListView:
      return NSSize(width: maxWidth, height: 120)
    case .tabView:
      return measureTabView(view, maxWidth: maxWidth)
    case .tabItem:
      return measureVStack(view, maxWidth: maxWidth)
    case .datePicker:
      // DatePickerView's own size: 7 columns of 26 with 8 of padding each
      // side, a 24-point header and a 16-point weekday row over 6 rows of 20.
      return NSSize(width: 198, height: 172)
    }
  }

  private static func measureVStack(_ view: ViewDefinition, maxWidth: CGFloat) -> NSSize {
    let spacing = CGFloat(view.properties.spacing ?? Int(defaultSpacing))
    var totalHeight: CGFloat = 0
    var maxChildWidth: CGFloat = 0
    for (index, child) in view.children.enumerated() {
      let childSize = measure(child, maxWidth: maxWidth)
      totalHeight += childSize.height
      maxChildWidth = max(maxChildWidth, childSize.width)
      if index > 0 { totalHeight += spacing }
    }
    if view.children.isEmpty { totalHeight = 24 }
    return NSSize(width: max(maxChildWidth, 40), height: totalHeight)
  }

  private static func measureHStack(_ view: ViewDefinition, maxWidth: CGFloat) -> NSSize {
    let spacing = CGFloat(view.properties.spacing ?? Int(defaultSpacing))
    var totalWidth: CGFloat = 0
    var maxChildHeight: CGFloat = 0
    let childMaxWidth =
      view.children.isEmpty
      ? maxWidth
      : (maxWidth - spacing * CGFloat(view.children.count - 1)) / CGFloat(view.children.count)

    for (index, child) in view.children.enumerated() {
      let childSize = measure(child, maxWidth: max(childMaxWidth, 20))
      totalWidth += childSize.width
      maxChildHeight = max(maxChildHeight, childSize.height)
      if index > 0 { totalWidth += spacing }
    }
    if view.children.isEmpty { maxChildHeight = 24 }
    return NSSize(width: min(totalWidth, maxWidth), height: maxChildHeight)
  }

  private static func measureGroupBox(_ view: ViewDefinition, maxWidth: CGFloat) -> NSSize {
    let innerWidth = maxWidth - groupBoxPadding * 2
    var innerHeight: CGFloat = groupBoxTitleHeight
    let spacing = CGFloat(view.properties.spacing ?? Int(defaultSpacing))

    for (index, child) in view.children.enumerated() {
      let childSize = measure(child, maxWidth: innerWidth)
      innerHeight += childSize.height
      if index > 0 { innerHeight += spacing }
    }

    if view.children.isEmpty { innerHeight += 16 }
    return NSSize(
      width: maxWidth,
      height: innerHeight + groupBoxPadding * 2
    )
  }

  private static func measureTabView(_ view: ViewDefinition, maxWidth: CGFloat) -> NSSize {
    // The tab the bar starts on, filling the panel; the others are hidden.
    let index = view.children.isEmpty
      ? nil
      : min(max(view.properties.selectedIndex ?? 0, 0), view.children.count - 1)
    let pane = index.map { view.children[$0] }
    let content = pane.flatMap { measure($0, maxWidth: maxWidth - tabPanelPadding * 2) }
    let tabsHeight = tabStripHeight + tabPanelPadding
    return NSSize(
      width: maxWidth,
      height: tabsHeight + (content?.height ?? 40) + tabPanelPadding
    )
  }

  // MARK: - Drawing

  static func draw(
    _ view: ViewDefinition,
    in rect: NSRect,
    context: RenderContext? = nil
  ) {
    // Record this view's frame for hit-testing
    context?.record(id: view.id, frame: rect)

    switch view.type {
    case .vStack:
      drawVStack(view, in: rect, context: context)
    case .hStack:
      drawHStack(view, in: rect, context: context)
    case .text:
      drawText(view, in: rect)
    case .button:
      drawButton(view, in: rect)
    case .checkbox:
      drawCheckbox(view, in: rect)
    case .radioButton:
      drawRadioButton(view, in: rect)
    case .textField:
      drawTextField(view, in: rect)
    case .scrollView:
      drawScrollView(view, in: rect, context: context)
    case .separator:
      drawSeparator(in: rect)
    case .spacer:
      break  // Spacers are invisible
    case .list:
      drawList(view, in: rect, context: context)
    case .groupBox:
      drawGroupBox(view, in: rect, context: context)
    case .progressBar:
      drawProgressBar(view, in: rect)
    case .popupMenu:
      drawPopupMenu(view, in: rect)
    case .icon:
      drawIcon(view, in: rect)
    case .textEditor:
      drawTextEditor(view, in: rect)
    case .rectangle:
      drawRectangle(view, in: rect)
    case .image:
      drawImage(view, in: rect)
    case .outlineView:
      drawOutlineView(view, in: rect)
    case .chasingArrows:
      drawChasingArrows(in: rect)
    case .columnListView:
      drawColumnListView(view, in: rect, context: context)
    case .tabView:
      drawTabBar(view, in: rect, context: context)
    case .tabItem:
      drawTabItem(view, in: rect, context: context)
    case .datePicker:
      drawDatePicker(view, in: rect)
    }
  }

  // MARK: - VStack / HStack

  private static func drawVStack(
    _ view: ViewDefinition,
    in rect: NSRect,
    context: RenderContext?
  ) {
    for child in view.children {
      if let frame = context?.layoutFrames[child.id] {
        draw(child, in: frame, context: context)
      }
    }

    if view.children.isEmpty {
      drawEmptyContainer(in: rect)
    }
  }

  private static func drawHStack(
    _ view: ViewDefinition,
    in rect: NSRect,
    context: RenderContext?
  ) {
    for child in view.children {
      if let frame = context?.layoutFrames[child.id] {
        draw(child, in: frame, context: context)
      }
    }

    if view.children.isEmpty {
      drawEmptyContainer(in: rect)
    }
  }

  private static func drawEmptyContainer(in rect: NSRect) {
    let dashPattern: [CGFloat] = [3, 3]
    midGray.setStroke()
    let path = NSBezierPath(rect: rect.insetBy(dx: 1, dy: 1))
    path.setLineDash(dashPattern, count: 2, phase: 0)
    path.lineWidth = 1
    path.stroke()
  }

  // MARK: - Text

  private static func drawText(_ view: ViewDefinition, in rect: NSRect) {
    let text = view.properties.title ?? view.name
    var attrs = textAttributes(for: view)

    let justify = view.layout.justifyContent ?? .flexStart
    let align = view.layout.alignItems ?? .flexStart

    let textSize = (text as NSString).size(withAttributes: attrs)

    // Vertical centering when justifyContent is center
    var drawRect = rect
    if justify == .center {
      let yOffset = max(0, (rect.height - textSize.height) / 2)
      drawRect.origin.y += yOffset
      drawRect.size.height = textSize.height
    }

    // Horizontal centering when alignItems is center
    if align == .center {
      let paraStyle = NSMutableParagraphStyle()
      paraStyle.alignment = .center
      attrs[.paragraphStyle] = paraStyle
    }

    (text as NSString).draw(in: drawRect, withAttributes: attrs)
  }

  // MARK: - Button

  private static func drawButton(_ view: ViewDefinition, in rect: NSRect) {
    let style = view.properties.buttonStyle ?? .pushButton
    switch style {
    case .pushButton:
      drawPushButton(view, in: rect)
    }
  }

  /// Draws a push button matching the PowerPlant LGAPushButtonImp
  /// ``DrawButtonNormalColor`` rendering: rounded rect frame, Gray2 face,
  /// white top-left bevel, Gray5/Gray8 shadow edges, and corner pixel fixups.
  private static func drawPushButton(_ view: ViewDefinition, in rect: NSRect) {
    let isDefault = view.properties.isDefault ?? false

    // The button face rect. Default buttons grow outward by 3px on each side
    // for the outline ring, so the inner button is inset from the full rect.
    let buttonRect: NSRect
    if isDefault {
      buttonRect = NSRect(
        x: rect.minX + 3,
        y: rect.minY + 3,
        width: rect.width - 6,
        height: min(rect.height - 6, buttonHeight)
      )
    } else {
      buttonRect = NSRect(
        x: rect.minX,
        y: rect.minY,
        width: rect.width,
        height: min(rect.height, buttonHeight)
      )
    }

    let l = buttonRect.minX
    let t = buttonRect.minY
    let r = buttonRect.maxX
    let b = buttonRect.maxY

    // --- Face: Gray2 filled rounded rect (inset 1px from frame) ---
    gaColor(2).setFill()
    NSBezierPath(roundedRect: buttonRect.insetBy(dx: 1, dy: 1), xRadius: 3, yRadius: 3).fill()

    // --- Black rounded rect frame ---
    black.setStroke()
    let framePath = NSBezierPath(roundedRect: buttonRect, xRadius: 4, yRadius: 4)
    framePath.lineWidth = 1
    framePath.stroke()

    // --- LIGHT EDGES (white bevel, top-left) ---
    // TopLeftSide(frame, top=2, left=2, bottom=3, right=3)
    // Top edge: from (left+3, top+1) to (right-3, top+1)
    white.setStroke()
    let topEdge = NSBezierPath()
    topEdge.move(to: NSPoint(x: l + 3, y: t + 1))
    topEdge.line(to: NSPoint(x: r - 3, y: t + 1))
    topEdge.lineWidth = 1
    topEdge.stroke()

    // Left edge: from (left+1, top+3) to (left+1, bottom-3)
    let leftEdge = NSBezierPath()
    leftEdge.move(to: NSPoint(x: l + 1, y: t + 3))
    leftEdge.line(to: NSPoint(x: l + 1, y: b - 3))
    leftEdge.lineWidth = 1
    leftEdge.stroke()

    // Second row of top bevel: (left+3, top+2) to (right-3, top+2)
    let topEdge2 = NSBezierPath()
    topEdge2.move(to: NSPoint(x: l + 3, y: t + 2))
    topEdge2.line(to: NSPoint(x: r - 3, y: t + 2))
    topEdge2.lineWidth = 1
    topEdge2.stroke()

    // Second column of left bevel: (left+2, top+3) to (left+2, bottom-3)
    let leftEdge2 = NSBezierPath()
    leftEdge2.move(to: NSPoint(x: l + 2, y: t + 3))
    leftEdge2.line(to: NSPoint(x: l + 2, y: b - 3))
    leftEdge2.lineWidth = 1
    leftEdge2.stroke()

    // Corner pixel fixups for rounded light edges
    // (left+3, top+3) = Gray2 (face color, hides bevel overlap)
    paintPixel(x: l + 3, y: t + 3, color: gaColor(2))
    // Gray4 corner pixels where rounded frame meets bevel
    let gray4 = gaColor(4)
    paintPixel(x: l + 1, y: t + 2, color: gray4)
    paintPixel(x: l + 2, y: t + 1, color: gray4)
    paintPixel(x: l + 1, y: b - 3, color: gray4)
    paintPixel(x: l + 2, y: b - 2, color: gray4)
    paintPixel(x: r - 3, y: t + 1, color: gray4)
    paintPixel(x: r - 2, y: t + 2, color: gray4)

    // --- SHADOW EDGES ---
    // Gray8 dark shadow lines on bottom and right
    let gray8 = gaColor(8)
    gray8.setStroke()
    let bottomShadow = NSBezierPath()
    bottomShadow.move(to: NSPoint(x: l + 3, y: b - 2))
    bottomShadow.line(to: NSPoint(x: r - 3, y: b - 2))
    bottomShadow.lineWidth = 1
    bottomShadow.stroke()

    let rightShadow = NSBezierPath()
    rightShadow.move(to: NSPoint(x: r - 2, y: b - 3))
    rightShadow.line(to: NSPoint(x: r - 2, y: t + 3))
    rightShadow.lineWidth = 1
    rightShadow.stroke()

    // Gray5 lighter shadow: BottomRightSide(frame, top=3, left=3, bottom=2, right=2)
    // Bottom edge: (left+3, bottom-1) to (right-3, bottom-1)
    let gray5 = gaColor(5)
    gray5.setStroke()
    let bottomEdge = NSBezierPath()
    bottomEdge.move(to: NSPoint(x: l + 3, y: b - 1))
    bottomEdge.line(to: NSPoint(x: r - 3, y: b - 1))
    bottomEdge.lineWidth = 1
    bottomEdge.stroke()

    // Right edge: (right-1, top+3) to (right-1, bottom-3)
    let rightEdge = NSBezierPath()
    rightEdge.move(to: NSPoint(x: r - 1, y: t + 3))
    rightEdge.line(to: NSPoint(x: r - 1, y: b - 3))
    rightEdge.lineWidth = 1
    rightEdge.stroke()

    // Corner fixups for shadow
    paintPixel(x: r - 3, y: b - 3, color: gray8)
    paintPixel(x: r - 4, y: b - 4, color: gray5)

    // --- Default button outline ---
    if isDefault {
      drawPushButtonDefaultOutline(buttonRect)
    }

    // --- Title ---
    let title = view.properties.title ?? view.name
    let attrs: [NSAttributedString.Key: Any] = [.font: systemFont, .foregroundColor: black]
    let textSize = (title as NSString).size(withAttributes: attrs)
    let textX = buttonRect.minX + (buttonRect.width - textSize.width) / 2
    let textY = buttonRect.minY + (buttonRect.height - textSize.height) / 2
    (title as NSString).draw(at: NSPoint(x: textX, y: textY), withAttributes: attrs)
  }

  /// Draws the default button outline ring (matching PowerPlant
  /// ``DrawDefaultOutline`` color path). The outline is drawn around
  /// the button frame rect, expanding 3px outward on each side.
  private static func drawPushButtonDefaultOutline(_ buttonRect: NSRect) {
    let outerRect = buttonRect.insetBy(dx: -3, dy: -3)
    let l = outerRect.minX
    let t = outerRect.minY
    let r = outerRect.maxX
    let b = outerRect.maxY

    // Outer black rounded frame with angled corners
    black.setStroke()
    let outerFrame = NSBezierPath(roundedRect: outerRect, xRadius: 5, yRadius: 5)
    outerFrame.lineWidth = 1
    outerFrame.stroke()

    // Gray2 ring (inset 1)
    gaColor(2).setStroke()
    let ring1 = NSBezierPath(roundedRect: outerRect.insetBy(dx: 1, dy: 1), xRadius: 4, yRadius: 4)
    ring1.lineWidth = 1
    ring1.stroke()

    // Gray5 ring (inset 2)
    gaColor(5).setStroke()
    let ring2 = NSBezierPath(roundedRect: outerRect.insetBy(dx: 2, dy: 2), xRadius: 3, yRadius: 3)
    ring2.lineWidth = 1
    ring2.stroke()

    // Gray8 shadow lines at bottom and right of the outline
    let gray8 = gaColor(8)
    gray8.setStroke()
    let bottomShadow = NSBezierPath()
    bottomShadow.move(to: NSPoint(x: l + 4, y: b - 2))
    bottomShadow.line(to: NSPoint(x: r - 4, y: b - 2))
    bottomShadow.lineWidth = 1
    bottomShadow.stroke()

    let rightShadow = NSBezierPath()
    rightShadow.move(to: NSPoint(x: r - 2, y: b - 4))
    rightShadow.line(to: NSPoint(x: r - 2, y: t + 4))
    rightShadow.lineWidth = 1
    rightShadow.stroke()
  }

  /// Paints a single pixel at the given coordinate.
  private static func paintPixel(x: CGFloat, y: CGFloat, color: NSColor) {
    color.setFill()
    NSRect(x: x, y: y, width: 1, height: 1).fill()
  }

  // MARK: - GA Disclosure Triangle (pixel-map based)

  // swiftlint:disable:next function_body_length
  private static func drawGADisclosureTriangle(
    x: CGFloat, y: CGFloat, expanded: Bool
  ) {
    // N = -1 (transparent), B = 0, P1 = 1, P2 = 2, P3 = 3, S = 4
    let n: Int8 = -1
    let colors: [NSColor] = [
      black,  // B
      NSColor(red: 204 / 255.0, green: 204 / 255.0, blue: 255 / 255.0, alpha: 1),  // P1
      NSColor(red: 153 / 255.0, green: 153 / 255.0, blue: 255 / 255.0, alpha: 1),  // P2
      NSColor(red: 102 / 255.0, green: 102 / 255.0, blue: 203 / 255.0, alpha: 1),  // P3
      NSColor(white: 170 / 255.0, alpha: 1),  // S (Gray5)
    ]

    let pixmap: [[Int8]]
    if expanded {
      pixmap = [
        [n, n, n, n, n, n, n, n, n, n, n, n],
        [n, n, n, n, n, n, n, n, n, n, n, n],
        [n, n, n, n, n, n, n, n, n, n, n, n],
        [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, n],
        [n, 0, 1, 1, 1, 1, 1, 1, 2, 0, 4, 4],
        [n, n, 0, 1, 2, 2, 2, 3, 0, 4, 4, n],
        [n, n, n, 0, 1, 2, 3, 0, 4, 4, n, n],
        [n, n, n, n, 0, 2, 0, 4, 4, n, n, n],
        [n, n, n, n, n, 0, 4, 4, n, n, n, n],
        [n, n, n, n, n, n, 4, n, n, n, n, n],
        [n, n, n, n, n, n, n, n, n, n, n, n],
        [n, n, n, n, n, n, n, n, n, n, n, n],
      ]
    } else {
      pixmap = [
        [n, n, n, n, 0, n, n, n, n, n, n, n],
        [n, n, n, n, 0, 0, n, n, n, n, n, n],
        [n, n, n, n, 0, 1, 0, n, n, n, n, n],
        [n, n, n, n, 0, 1, 1, 0, n, n, n, n],
        [n, n, n, n, 0, 1, 2, 1, 0, n, n, n],
        [n, n, n, n, 0, 1, 2, 2, 2, 0, n, n],
        [n, n, n, n, 0, 1, 2, 3, 0, 4, 4, n],
        [n, n, n, n, 0, 1, 3, 0, 4, 4, n, n],
        [n, n, n, n, 0, 2, 0, 4, 4, n, n, n],
        [n, n, n, n, 0, 0, 4, 4, n, n, n, n],
        [n, n, n, n, 0, 4, 4, n, n, n, n, n],
        [n, n, n, n, n, 4, n, n, n, n, n, n],
      ]
    }

    for (row, rowData) in pixmap.enumerated() {
      for (col, ci) in rowData.enumerated() {
        guard ci >= 0 else { continue }
        paintPixel(
          x: x + CGFloat(col),
          y: y + CGFloat(row),
          color: colors[Int(ci)]
        )
      }
    }
  }

  // MARK: - Checkbox

  private static func drawCheckbox(_ view: ViewDefinition, in rect: NSRect) {
    let boxY = rect.minY + (rect.height - checkboxSize) / 2
    let boxRect = NSRect(x: rect.minX, y: boxY, width: checkboxSize, height: checkboxSize)

    // Box background
    white.setFill()
    boxRect.fill()
    black.setStroke()
    NSBezierPath(rect: boxRect).stroke()

    // Check mark
    if view.properties.isChecked ?? false {
      let check = NSBezierPath()
      check.move(to: NSPoint(x: boxRect.minX + 2, y: boxRect.midY))
      check.line(to: NSPoint(x: boxRect.midX - 1, y: boxRect.maxY - 2))
      check.line(to: NSPoint(x: boxRect.maxX - 2, y: boxRect.minY + 2))
      check.lineWidth = 2
      black.setStroke()
      check.stroke()
    }

    // Label
    let title = view.properties.title ?? view.name
    let attrs: [NSAttributedString.Key: Any] = [.font: systemFont, .foregroundColor: black]
    let textSize = (title as NSString).size(withAttributes: attrs)
    let textY = rect.minY + (rect.height - textSize.height) / 2
    (title as NSString).draw(
      at: NSPoint(x: boxRect.maxX + 6, y: textY),
      withAttributes: attrs
    )
  }

  // MARK: - Radio Button

  private static func drawRadioButton(_ view: ViewDefinition, in rect: NSRect) {
    let centerY = rect.minY + rect.height / 2
    let circleRect = NSRect(
      x: rect.minX, y: centerY - radioSize / 2,
      width: radioSize, height: radioSize
    )

    // Outer circle
    white.setFill()
    let circle = NSBezierPath(ovalIn: circleRect)
    circle.fill()
    black.setStroke()
    circle.stroke()

    // Filled dot if checked
    if view.properties.isChecked ?? false {
      let dotRect = circleRect.insetBy(dx: 3, dy: 3)
      black.setFill()
      NSBezierPath(ovalIn: dotRect).fill()
    }

    // Label
    let title = view.properties.title ?? view.name
    let attrs: [NSAttributedString.Key: Any] = [.font: systemFont, .foregroundColor: black]
    let textSize = (title as NSString).size(withAttributes: attrs)
    let textY = rect.minY + (rect.height - textSize.height) / 2
    (title as NSString).draw(
      at: NSPoint(x: circleRect.maxX + 6, y: textY),
      withAttributes: attrs
    )
  }

  // MARK: - Text Field

  private static func drawTextField(_ view: ViewDefinition, in rect: NSRect) {
    let fieldRect = NSRect(
      x: rect.minX, y: rect.minY,
      width: rect.width, height: min(rect.height, textFieldHeight)
    )

    // White fill
    white.setFill()
    fieldRect.fill()

    // PowerPlant LGAEditTextImp border:
    // 1. Black 1px FrameRect at 1px inset
    let borderRect = fieldRect.insetBy(dx: 1, dy: 1)
    black.setStroke()
    let borderPath = NSBezierPath(rect: borderRect)
    borderPath.lineWidth = 1
    borderPath.stroke()

    // 2. 3D shadow at frame edge (sunken appearance)
    // Gray5 top-left shadow (stop 1px short of corners)
    gaColor(5).setStroke()
    let topLeft = NSBezierPath()
    topLeft.move(to: NSPoint(x: fieldRect.minX, y: fieldRect.maxY - 2))
    topLeft.line(to: NSPoint(x: fieldRect.minX, y: fieldRect.minY))
    topLeft.line(to: NSPoint(x: fieldRect.maxX - 2, y: fieldRect.minY))
    topLeft.lineWidth = 1
    topLeft.stroke()

    // White bottom-right highlight (start 1px from corner)
    white.setStroke()
    let bottomRight = NSBezierPath()
    bottomRight.move(to: NSPoint(x: fieldRect.minX + 1, y: fieldRect.maxY - 1))
    bottomRight.line(to: NSPoint(x: fieldRect.maxX - 1, y: fieldRect.maxY - 1))
    bottomRight.line(to: NSPoint(x: fieldRect.maxX - 1, y: fieldRect.minY + 1))
    bottomRight.lineWidth = 1
    bottomRight.stroke()

    // 3. Focus ring when focused (2px, overlaps shadow and border)
    if view.properties.isFocused == true {
      gaColor(8).setStroke()
      let ringPath = NSBezierPath(
        roundedRect: fieldRect,
        xRadius: 2,
        yRadius: 2
      )
      ringPath.lineWidth = 2
      ringPath.stroke()
    }

    // Placeholder or value text
    let text = view.properties.title ?? view.properties.placeholder ?? ""
    let isPlaceholder = view.properties.title == nil
    let color = isPlaceholder ? gaColor(5) : black
    let attrs: [NSAttributedString.Key: Any] = [.font: systemFont, .foregroundColor: color]
    let textSize = (text as NSString).size(withAttributes: attrs)
    let textY = fieldRect.minY + (fieldRect.height - textSize.height) / 2
    (text as NSString).draw(
      at: NSPoint(x: fieldRect.minX + 3, y: textY),
      withAttributes: attrs
    )
  }

  // MARK: - Scroll View

  private static func drawScrollView(
    _ view: ViewDefinition,
    in rect: NSRect,
    context: RenderContext?
  ) {
    // Draw a sunken border with scroll bar placeholder
    white.setFill()
    rect.fill()
    black.setStroke()
    NSBezierPath(rect: rect).stroke()

    // Scrollbar track on the right
    let scrollbarWidth: CGFloat = 15
    let scrollbarRect = NSRect(
      x: rect.maxX - scrollbarWidth, y: rect.minY,
      width: scrollbarWidth, height: rect.height
    )
    lightGray.setFill()
    scrollbarRect.fill()
    black.setStroke()
    NSBezierPath(rect: scrollbarRect).stroke()

    // Up/down arrows
    drawScrollArrow(
      in: NSRect(
        x: scrollbarRect.minX, y: scrollbarRect.minY,
        width: scrollbarWidth, height: scrollbarWidth
      ), pointingUp: true)
    drawScrollArrow(
      in: NSRect(
        x: scrollbarRect.minX, y: scrollbarRect.maxY - scrollbarWidth,
        width: scrollbarWidth, height: scrollbarWidth
      ), pointingUp: false)

    // Draw children using pre-computed flex frames
    for child in view.children {
      if let frame = context?.layoutFrames[child.id] {
        draw(child, in: frame, context: context)
      }
    }
  }

  private static func drawScrollArrow(in rect: NSRect, pointingUp: Bool) {
    white.setFill()
    rect.fill()
    black.setStroke()
    NSBezierPath(rect: rect).stroke()

    let arrow = NSBezierPath()
    let cx = rect.midX
    if pointingUp {
      arrow.move(to: NSPoint(x: cx, y: rect.minY + 4))
      arrow.line(to: NSPoint(x: rect.minX + 3, y: rect.maxY - 4))
      arrow.line(to: NSPoint(x: rect.maxX - 3, y: rect.maxY - 4))
    } else {
      arrow.move(to: NSPoint(x: cx, y: rect.maxY - 4))
      arrow.line(to: NSPoint(x: rect.minX + 3, y: rect.minY + 4))
      arrow.line(to: NSPoint(x: rect.maxX - 3, y: rect.minY + 4))
    }
    arrow.close()
    black.setFill()
    arrow.fill()
  }

  // MARK: - Separator

  private static func drawSeparator(in rect: NSRect) {
    // GA separator: Gray7 dark line + White light line (3D groove)
    let y = rect.minY + rect.height / 2
    gaColor(7).setStroke()
    let line = NSBezierPath()
    line.move(to: NSPoint(x: rect.minX, y: y))
    line.line(to: NSPoint(x: rect.maxX, y: y))
    line.lineWidth = 1
    line.stroke()

    white.setStroke()
    let highlight = NSBezierPath()
    highlight.move(to: NSPoint(x: rect.minX, y: y + 1))
    highlight.line(to: NSPoint(x: rect.maxX, y: y + 1))
    highlight.lineWidth = 1
    highlight.stroke()
  }

  // MARK: - List

  private static func drawList(
    _ view: ViewDefinition,
    in rect: NSRect,
    context: RenderContext?
  ) {
    // List is like a scroll view with alternating rows
    white.setFill()
    rect.fill()
    black.setStroke()
    NSBezierPath(rect: rect).stroke()

    let rowHeight: CGFloat = 18
    var y = rect.minY + 1

    for (index, child) in view.children.enumerated() {
      let rowRect = NSRect(
        x: rect.minX + 1, y: y,
        width: rect.width - 2, height: rowHeight
      )

      // Alternating row background
      if index.isMultiple(of: 2) {
        white.setFill()
      } else {
        NSColor(white: 0.93, alpha: 1.0).setFill()
      }
      rowRect.fill()

      draw(child, in: rowRect.insetBy(dx: 4, dy: 1), context: context)
      y += rowHeight
      if y > rect.maxY - 1 { break }
    }

    if view.children.isEmpty {
      drawEmptyContainer(in: rect)
    }
  }

  // MARK: - Outline View

  private static func drawOutlineView(
    _ view: ViewDefinition,
    in rect: NSRect
  ) {
    // Draw a preview representation of an OutlineView
    white.setFill()
    rect.fill()
    black.setStroke()
    NSBezierPath(rect: rect).stroke()

    let rowHeight: CGFloat = 18
    let indentWidth: CGFloat = 16
    let triangleSize: CGFloat = 12
    let attrs: [NSAttributedString.Key: Any] = [.font: systemFont, .foregroundColor: black]

    // Draw sample hierarchical rows
    let rows: [(String, Int, Bool)] = [
      ("Category A", 0, true),
      ("Item 1", 1, false),
      ("Item 2", 1, false),
      ("Category B", 0, false),
    ]

    for (index, row) in rows.enumerated() {
      let y = rect.minY + 1 + CGFloat(index) * rowHeight
      if y + rowHeight > rect.maxY { break }

      let rowRect = NSRect(
        x: rect.minX + 1, y: y,
        width: rect.width - 2, height: rowHeight
      )

      let indent = CGFloat(row.1) * indentWidth
      let textX = rowRect.minX + indent + triangleSize + 6

      // Draw GA disclosure triangle for parent rows
      if row.1 == 0 {
        let triX = rowRect.minX + indent + 4
        let triY = rowRect.minY + (rowHeight - triangleSize) / 2
        drawGADisclosureTriangle(x: triX, y: triY, expanded: row.2)
      }

      (row.0 as NSString).draw(
        at: NSPoint(x: textX, y: rowRect.minY + 2),
        withAttributes: attrs
      )
    }
  }

  // MARK: - Column List View

  private static func drawColumnListView(
    _ view: ViewDefinition,
    in rect: NSRect,
    context: RenderContext?
  ) {
    let props = view.properties
    let columns = props.columns ?? []
    let showsBorder = props.showsBorder ?? false
    let rowHeight = CGFloat(props.rowHeight ?? 18)
    let headerHeight: CGFloat = 18
    let hasHeaders =
      props.showsHeaders == true
      || columns.contains(where: { !$0.title.isEmpty })

    // Background
    white.setFill()
    rect.fill()
    if showsBorder {
      black.setStroke()
      NSBezierPath(rect: rect).stroke()
    }

    let contentMinY = rect.minY + (showsBorder ? 1 : 0)
    let contentMinX = rect.minX + (showsBorder ? 1 : 0)

    // Compute column widths with flex distribution
    let availableWidth = rect.width - (showsBorder ? 2 : 0)
    let columnWidths = computeColumnWidths(columns, availableWidth: availableWidth)

    // Draw column headers
    if hasHeaders {
      let boldAttrs: [NSAttributedString.Key: Any] = [
        .font: ClassicFontProvider.boldSystemFont(ofSize: 11),
        .foregroundColor: black,
      ]
      var x = contentMinX
      for (i, col) in columns.enumerated() {
        let colW = columnWidths[i]
        let headerRect = NSRect(x: x, y: contentMinY, width: colW, height: headerHeight)

        // GA bevel
        gaColor(2).setFill()
        headerRect.fill()
        white.setStroke()
        NSBezierPath(rect: headerRect.insetBy(dx: 0.5, dy: 0.5)).stroke()
        gaColor(7).setStroke()
        let shadow = NSBezierPath()
        shadow.move(to: NSPoint(x: headerRect.maxX - 0.5, y: headerRect.minY))
        shadow.line(to: NSPoint(x: headerRect.maxX - 0.5, y: headerRect.maxY))
        shadow.move(to: NSPoint(x: headerRect.minX, y: headerRect.maxY - 0.5))
        shadow.line(to: NSPoint(x: headerRect.maxX, y: headerRect.maxY - 0.5))
        shadow.stroke()

        if !col.title.isEmpty {
          (col.title as NSString).draw(
            at: NSPoint(x: x + 4, y: contentMinY + 2),
            withAttributes: boldAttrs
          )
        }
        x += colW
      }
    }

    // Draw sample rows
    let rowsStartY = contentMinY + (hasHeaders ? headerHeight : 0)
    for rowIndex in 0..<3 {
      let y = rowsStartY + CGFloat(rowIndex) * rowHeight
      if y + rowHeight > rect.maxY { break }

      var x = contentMinX
      for (i, col) in columns.enumerated() {
        let colW = columnWidths[i]
        let cellRect = NSRect(x: x, y: y, width: colW, height: rowHeight)

        // Custom prototype cell overrides the built-in cell type
        if let protoId = col.prototypeViewId,
          let protoView = context?.rootViews.first(where: { $0.id == protoId })
        {
          drawPrototypeCell(protoView, in: cellRect)
        } else {
          switch col.cellType {
          case .checkbox:
            drawCheckboxCell(in: cellRect, checked: rowIndex == 0)
          case .text:
            let text =
              col.sampleText.isEmpty ? "Row \(rowIndex + 1)" : col.sampleText
            let font: NSFont =
              col.isEditable
              ? italicSystemFont
              : systemFont
            drawTextCell(text, in: cellRect, font: font, alignment: col.alignment)
          case .empty:
            break
          }
        }
        x += colW
      }
    }
  }

  /// Computes effective column widths, distributing remaining space to columns with flexGrow.
  private static func computeColumnWidths(
    _ columns: [ColumnDefinition],
    availableWidth: CGFloat
  ) -> [CGFloat] {
    var widths = columns.map { CGFloat($0.width) }
    let totalFixed = widths.reduce(0, +)
    let remaining = max(0, availableWidth - totalFixed)
    let totalGrow = columns.reduce(Float(0)) { $0 + ($1.flexGrow ?? 0) }

    if totalGrow > 0 && remaining > 0 {
      for (i, col) in columns.enumerated() {
        let grow = col.flexGrow ?? 0
        if grow > 0 {
          widths[i] += remaining * CGFloat(grow / totalGrow)
        }
      }
    }
    return widths
  }

  /// Draws a prototype view tree inline within a cell rect.
  private static func drawPrototypeCell(
    _ view: ViewDefinition,
    in cellRect: NSRect
  ) {
    // Lay out the prototype view within the cell bounds, then draw it
    let layouts = FlexLayoutEngine.layout([view], in: cellRect)
    if let frame = layouts[view.id] {
      draw(view, in: frame)
    } else {
      // Fallback: draw a dashed outline with "?" indicator
      drawMissingPrototype(in: cellRect)
    }
  }

  /// Draws a dashed outline with "?" indicator for missing prototype references.
  private static func drawMissingPrototype(in rect: NSRect) {
    let path = NSBezierPath(rect: rect.insetBy(dx: 2, dy: 2))
    path.lineWidth = 1
    let pattern: [CGFloat] = [3, 3]
    path.setLineDash(pattern, count: 2, phase: 0)
    gaColor(7).setStroke()
    path.stroke()

    let attrs: [NSAttributedString.Key: Any] = [
      .font: systemFont,
      .foregroundColor: gaColor(7),
    ]
    let text = "?" as NSString
    let size = text.size(withAttributes: attrs)
    text.draw(
      at: NSPoint(
        x: rect.midX - size.width / 2,
        y: rect.midY - size.height / 2
      ),
      withAttributes: attrs
    )
  }

  /// Draws a 12x12 Classic Mac checkbox in the given cell rect.
  private static func drawCheckboxCell(in rect: NSRect, checked: Bool) {
    let boxY = rect.minY + (rect.height - checkboxSize) / 2
    let boxX = rect.minX + (rect.width - checkboxSize) / 2
    let boxRect = NSRect(x: boxX, y: boxY, width: checkboxSize, height: checkboxSize)

    white.setFill()
    boxRect.fill()
    black.setStroke()
    NSBezierPath(rect: boxRect).stroke()

    if checked {
      let check = NSBezierPath()
      check.move(to: NSPoint(x: boxRect.minX + 2, y: boxRect.midY))
      check.line(to: NSPoint(x: boxRect.midX - 1, y: boxRect.maxY - 2))
      check.line(to: NSPoint(x: boxRect.maxX - 2, y: boxRect.minY + 2))
      check.lineWidth = 2
      black.setStroke()
      check.stroke()
    }
  }

  /// Draws aligned text in a cell rect.
  private static func drawTextCell(
    _ text: String,
    in rect: NSRect,
    font: NSFont,
    alignment: Int
  ) {
    let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: black]
    let textSize = (text as NSString).size(withAttributes: attrs)
    let textY = rect.minY + (rect.height - textSize.height) / 2

    let textX: CGFloat
    switch alignment {
    case 1:  // center
      textX = rect.minX + (rect.width - textSize.width) / 2
    case 2:  // right
      textX = rect.maxX - textSize.width - 4
    default:  // left
      textX = rect.minX + 4
    }

    (text as NSString).draw(at: NSPoint(x: textX, y: textY), withAttributes: attrs)
  }

  /// Italic variant of the Classic Mac system font for editable text cells.
  private static var italicSystemFont: NSFont {
    NSFontManager.shared.convert(
      ClassicFontProvider.systemFont(ofSize: 11),
      toHaveTrait: .italicFontMask
    )
  }

  // MARK: - Group Box

  private static func drawGroupBox(
    _ view: ViewDefinition,
    in rect: NSRect,
    context: RenderContext?
  ) {
    let title = view.properties.groupTitle ?? view.properties.title ?? view.name
    let titleAttrs: [NSAttributedString.Key: Any] = [.font: systemFont, .foregroundColor: black]
    let titleSize = (title as NSString).size(withAttributes: titleAttrs)

    // Border starts at vertical midpoint of title
    let borderY = rect.minY + titleSize.height / 2
    let borderRect = NSRect(
      x: rect.minX + 3, y: borderY,
      width: rect.width - 6, height: rect.height - titleSize.height / 2 - 3
    )

    // GA beveled border: Gray7 dark on top-left, White light on bottom-right
    gaColor(7).setStroke()
    let darkEdge = NSBezierPath()
    darkEdge.move(to: NSPoint(x: borderRect.minX, y: borderRect.maxY - 1))
    darkEdge.line(to: NSPoint(x: borderRect.minX, y: borderRect.minY))
    darkEdge.line(to: NSPoint(x: borderRect.maxX - 1, y: borderRect.minY))
    darkEdge.lineWidth = 1
    darkEdge.stroke()

    white.setStroke()
    let lightEdge = NSBezierPath()
    lightEdge.move(to: NSPoint(x: borderRect.maxX - 1, y: borderRect.minY))
    lightEdge.line(to: NSPoint(x: borderRect.maxX - 1, y: borderRect.maxY - 1))
    lightEdge.line(to: NSPoint(x: borderRect.minX, y: borderRect.maxY - 1))
    lightEdge.lineWidth = 1
    lightEdge.stroke()

    // Inner complementary edges for groove effect
    let innerRect = borderRect.insetBy(dx: 1, dy: 1)
    white.setStroke()
    let innerLight = NSBezierPath()
    innerLight.move(to: NSPoint(x: innerRect.minX, y: innerRect.maxY - 1))
    innerLight.line(to: NSPoint(x: innerRect.minX, y: innerRect.minY))
    innerLight.line(to: NSPoint(x: innerRect.maxX - 1, y: innerRect.minY))
    innerLight.lineWidth = 1
    innerLight.stroke()

    gaColor(7).setStroke()
    let innerDark = NSBezierPath()
    innerDark.move(to: NSPoint(x: innerRect.maxX - 1, y: innerRect.minY))
    innerDark.line(to: NSPoint(x: innerRect.maxX - 1, y: innerRect.maxY - 1))
    innerDark.line(to: NSPoint(x: innerRect.minX, y: innerRect.maxY - 1))
    innerDark.lineWidth = 1
    innerDark.stroke()

    // Draw title background to clip through border
    let titleBgRect = NSRect(
      x: rect.minX + 8, y: rect.minY,
      width: titleSize.width + 4, height: titleSize.height + 2
    )
    windowBackground.setFill()
    titleBgRect.fill()
    (title as NSString).draw(
      at: NSPoint(x: rect.minX + 10, y: rect.minY),
      withAttributes: titleAttrs
    )

    // Draw children using pre-computed flex frames
    for child in view.children {
      if let frame = context?.layoutFrames[child.id] {
        draw(child, in: frame, context: context)
      }
    }
  }

  // MARK: - Tab Bar

  /// Draws a tab bar as TabBar.cpp does: the strip with its folder tabs,
  /// the panel below, and the pane of the tab it shows.
  private static func drawTabBar(
    _ view: ViewDefinition,
    in rect: NSRect,
    context: RenderContext?
  ) {
    // The strip, back to the window, so a tab that was taller vanishes.
    let strip = NSRect(
      x: rect.minX, y: rect.minY, width: rect.width, height: tabStripHeight)
    windowBackground.setFill()
    strip.fill()

    let selected = view.children.isEmpty
      ? nil
      : min(max(view.properties.selectedIndex ?? 0, 0), view.children.count - 1)

    // The tabs, from their titles with the SDK's metrics.
    let titleAttrs: [NSAttributedString.Key: Any] = [.font: systemFont, .foregroundColor: black]
    var tabRects: [NSRect] = []
    var x = rect.minX + tabInset
    for child in view.children {
      let title = child.properties.title ?? child.name
      let width =
        tabHPad * 2 + ceil((title as NSString).size(withAttributes: titleAttrs).width)
      tabRects.append(NSRect(x: x, y: rect.minY, width: width, height: tabStripHeight))
      x += width + tabSpacing
    }

    // The panel's outline, its top line opening at the selected tab.
    let panel = NSRect(
      x: rect.minX, y: rect.minY + tabStripHeight,
      width: rect.width, height: rect.height - tabStripHeight)
    let outline = NSBezierPath()
    outline.move(to: NSPoint(x: panel.minX, y: panel.minY))
    outline.line(to: NSPoint(x: panel.minX, y: panel.maxY - 1))
    outline.line(to: NSPoint(x: panel.maxX - 1, y: panel.maxY - 1))
    outline.line(to: NSPoint(x: panel.maxX - 1, y: panel.minY))
    if let selected, tabRects.indices.contains(selected) {
      outline.line(to: NSPoint(x: tabRects[selected].maxX - 1, y: panel.minY))
      outline.move(to: NSPoint(x: tabRects[selected].minX, y: panel.minY))
    }
    outline.line(to: NSPoint(x: panel.minX, y: panel.minY))
    black.setStroke()
    outline.lineWidth = 1
    outline.stroke()

    // The tabs, the selected one last so it owns the panel line's ends.
    for (index, tab) in tabRects.enumerated() where index != selected {
      drawTabShape(tab, selected: false)
    }
    if let selected, tabRects.indices.contains(selected) {
      drawTabShape(tabRects[selected], selected: true)
    }

    // The titles, centred in their tabs.
    for (index, tab) in tabRects.enumerated() {
      let title = view.children[index].properties.title ?? view.children[index].name
      let titleSize = (title as NSString).size(withAttributes: titleAttrs)
      let bodyTop = tab.minY + (index == selected ? 0 : 4)
      let bodyHeight = tab.height - (index == selected ? 0 : 4)
      let textRect = NSRect(
        x: tab.midX - titleSize.width / 2,
        y: bodyTop + max(0, (bodyHeight - titleSize.height) / 2),
        width: titleSize.width + 2,
        height: titleSize.height + 2)
      (title as NSString).draw(in: textRect, withAttributes: titleAttrs)
    }

    // The pane it shows (the hidden tabs have no frames).
    for child in view.children {
      if let frame = context?.layoutFrames[child.id] {
        draw(child, in: frame, context: context)
      }
    }
  }

  private static func drawTabShape(_ tab: NSRect, selected: Bool) {
    let body = selected
      ? tab
      : NSRect(x: tab.minX, y: tab.minY + 4, width: tab.width, height: tab.height - 4)
    (selected ? white : gaColor(3)).setFill()
    body.fill()

    // Rounded top corners, back to the window behind.
    windowBackground.setFill()
    NSRect(x: body.minX, y: body.minY, width: tabChamfer, height: tabChamfer).fill()
    NSRect(x: body.maxX - tabChamfer, y: body.minY, width: tabChamfer, height: tabChamfer)
      .fill()

    // The outline, open at the bottom where the panel's line runs.
    let l = body.minX
    let r = body.maxX - 1
    let t = body.minY
    let b = body.maxY - 1
    let path = NSBezierPath()
    path.move(to: NSPoint(x: l + tabChamfer, y: t))
    path.line(to: NSPoint(x: r - tabChamfer, y: t))
    path.line(to: NSPoint(x: r, y: t + tabChamfer))
    path.line(to: NSPoint(x: r, y: b))
    path.move(to: NSPoint(x: l + tabChamfer, y: t))
    path.line(to: NSPoint(x: l, y: t + tabChamfer))
    path.line(to: NSPoint(x: l, y: b))
    black.setStroke()
    path.lineWidth = 1
    path.stroke()
  }

  private static func drawTabItem(
    _ view: ViewDefinition,
    in rect: NSRect,
    context: RenderContext?
  ) {
    for child in view.children {
      if let frame = context?.layoutFrames[child.id] {
        draw(child, in: frame, context: context)
      }
    }
    if view.children.isEmpty {
      drawEmptyContainer(in: rect)
    }
  }

  // MARK: - Date Picker

  private static let monthNames = [
    "January", "February", "March", "April", "May", "June",
    "July", "August", "September", "October", "November", "December",
  ]

  /// Draws a date picker as DatePickerView.cpp does: a white card, a
  /// header with month arrows, and one month of days.
  private static func drawDatePicker(_ view: ViewDefinition, in rect: NSRect) {
    // The document's date, or today when it leaves the date out.
    var components = DateComponents()
    if let year = view.properties.year, year >= 1904,
      let month = view.properties.month, month >= 1, month <= 12,
      let day = view.properties.day, day >= 1
    {
      components.year = year
      components.month = month
      components.day = min(day, daysInMonth(year: year, month: month))
    } else {
      let now = Calendar.current.dateComponents([.year, .month, .day], from: Date())
      components.year = now.year
      components.month = now.month
      components.day = now.day
    }
    let year = components.year ?? 2026
    let month = components.month ?? 11
    let day = components.day ?? 1

    white.setFill()
    rect.fill()
    black.setStroke()
    let frame = NSBezierPath(
      rect: NSRect(x: rect.minX, y: rect.minY, width: rect.width - 1, height: rect.height - 1))
    frame.lineWidth = 1
    frame.stroke()

    let headerTop = rect.minY + datePaddingY
    let gridTop = headerTop + dateHeaderHeight + dateWeekdayHeight

    // The month arrows.
    let prev = NSRect(
      x: rect.minX + datePaddingX, y: headerTop, width: 20, height: 20)
    let next = NSRect(
      x: rect.maxX - datePaddingX - 20, y: headerTop, width: 20, height: 20)
    let arrowAttrs: [NSAttributedString.Key: Any] = [.font: systemFont, .foregroundColor: black]
    for (button, arrow) in [(prev, "<"), (next, ">")] {
      white.setFill()
      button.fill()
      NSBezierPath(rect: NSRect(x: button.minX, y: button.minY, width: button.width - 1, height: button.height - 1))
        .stroke()
      let size = (arrow as NSString).size(withAttributes: arrowAttrs)
      (arrow as NSString).draw(
        at: NSPoint(
          x: button.midX - size.width / 2,
          y: button.midY - size.height / 2),
        withAttributes: arrowAttrs)
    }

    // The month label.
    let label = "\(monthNames[month - 1]) \(year)"
    let labelAttrs: [NSAttributedString.Key: Any] = [.font: systemFont, .foregroundColor: black]
    let labelSize = (label as NSString).size(withAttributes: labelAttrs)
    (label as NSString).draw(
      at: NSPoint(
        x: rect.midX - labelSize.width / 2,
        y: headerTop + (dateHeaderHeight - labelSize.height) / 2),
      withAttributes: labelAttrs)

    // The weekday letters.
    let weekdayAttrs: [NSAttributedString.Key: Any] = [.font: smallFont, .foregroundColor: midGray]
    for (col, letter) in ["S", "M", "T", "W", "T", "F", "S"].enumerated() {
      let cellX = rect.minX + datePaddingX + CGFloat(col) * dateCellWidth
      let size = (letter as NSString).size(withAttributes: weekdayAttrs)
      (letter as NSString).draw(
        at: NSPoint(
          x: cellX + (dateCellWidth - size.width) / 2,
          y: headerTop + dateHeaderHeight + 2),
        withAttributes: weekdayAttrs)
    }

    // The days: leading and trailing days of the neighbouring months are
    // grey, the chosen day is a black cell with white text.
    let firstWeekday = weekdayOf(year: year, month: month, day: 1)  // 0 = Sunday
    let count = daysInMonth(year: year, month: month)
    let prevMonth = month == 1 ? 12 : month - 1
    let prevYear = month == 1 ? year - 1 : year
    let nextMonth = month == 12 ? 1 : month + 1
    let nextYear = month == 12 ? year + 1 : year

    for row in 0..<6 {
      for col in 0..<7 {
        let index = row * 7 + col - firstWeekday
        let cellX = rect.minX + datePaddingX + CGFloat(col) * dateCellWidth
        let cellY = gridTop + CGFloat(row) * dateCellHeight
        let cell = NSRect(
          x: cellX, y: cellY, width: dateCellWidth, height: dateCellHeight)

        var dayNumber: Int
        var cellYear = year
        var cellMonth = month
        var dimmed = false
        if index < 0 {
          dayNumber = index + daysInMonth(year: prevYear, month: prevMonth) + 1
          cellYear = prevYear
          cellMonth = prevMonth
          dimmed = true
        } else if index >= count {
          dayNumber = index - count + 1
          cellYear = nextYear
          cellMonth = nextMonth
          dimmed = true
        } else {
          dayNumber = index + 1
        }

        let isSelected = cellYear == year && cellMonth == month && dayNumber == day
        let text = String(dayNumber)
        if isSelected {
          black.setFill()
          cell.fill()
        } else if dimmed {
          let attrs: [NSAttributedString.Key: Any] = [.font: smallFont, .foregroundColor: midGray]
          let size = text.size(withAttributes: attrs)
          text.draw(
            at: NSPoint(
              x: cell.midX - size.width / 2,
              y: cell.minY + 4 + (dateCellHeight - 8 - size.height) / 2),
            withAttributes: attrs)
          continue
        }

        let attrs: [NSAttributedString.Key: Any] = [
          .font: smallFont,
          .foregroundColor: isSelected ? white : black,
        ]
        let size = text.size(withAttributes: attrs)
        text.draw(
          at: NSPoint(
            x: cell.midX - size.width / 2,
            y: cell.minY + 4 + (dateCellHeight - 8 - size.height) / 2),
          withAttributes: attrs)
      }
    }
  }

  private static func daysInMonth(year: Int, month: Int) -> Int {
    let leap = (year % 4 == 0 && year % 100 != 0) || year % 400 == 0
    let days = [31, leap ? 29 : 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]
    return days[month - 1]
  }

  private static func weekdayOf(year: Int, month: Int, day: Int) -> Int {
    var date = DateComponents()
    date.year = year
    date.month = month
    date.day = day
    guard
      let date = Calendar.current.date(from: date)
    else { return 0 }
    // Calendar counts Sunday as 1; the grid counts it as 0.
    return Calendar.current.component(.weekday, from: date) - 1
  }

  // MARK: - Progress Bar

  private static func drawProgressBar(_ view: ViewDefinition, in rect: NSRect) {
    let barHeight = min(rect.height, progressBarHeight)
    let yOffset = floor((rect.height - barHeight) / 2)
    let barRect = NSRect(
      x: rect.minX, y: rect.minY + yOffset,
      width: rect.width, height: barHeight
    )

    // GA outer bevel: Gray5 top-left (offset 0,0,1,1), White bottom-right (offset 1,1,0,0)
    gaColor(5).setStroke()
    let outerLight = NSBezierPath()
    outerLight.move(to: NSPoint(x: barRect.minX, y: barRect.maxY - 2))
    outerLight.line(to: NSPoint(x: barRect.minX, y: barRect.minY))
    outerLight.line(to: NSPoint(x: barRect.maxX - 2, y: barRect.minY))
    outerLight.lineWidth = 1
    outerLight.stroke()

    white.setStroke()
    let outerDark = NSBezierPath()
    outerDark.move(to: NSPoint(x: barRect.maxX - 1, y: barRect.minY + 1))
    outerDark.line(to: NSPoint(x: barRect.maxX - 1, y: barRect.maxY - 1))
    outerDark.line(to: NSPoint(x: barRect.minX + 1, y: barRect.maxY - 1))
    outerDark.lineWidth = 1
    outerDark.stroke()

    // Black inner frame
    let innerFrame = barRect.insetBy(dx: 1, dy: 1)
    black.setStroke()
    NSBezierPath(rect: innerFrame).stroke()

    // Track area
    let trackRect = barRect.insetBy(dx: 2, dy: 2)

    if view.properties.isIndeterminate == true {
      drawProgressBarIndeterminate(in: trackRect)
    } else {
      let progress = CGFloat(view.properties.progress ?? 0.5)
      let fillWidth = floor(trackRect.width * max(0, min(1, progress)))
      drawProgressBarDeterminate(in: trackRect, fillWidth: fillWidth)
    }
  }

  private static func drawProgressBarDeterminate(
    in trackRect: NSRect, fillWidth: CGFloat
  ) {
    let gradientColors: [Int] = [10, 8, 5, 3, 1, 3, 5, 8, 10, 12]

    // Gradient fill
    if fillWidth > 0 {
      let rowHeight = trackRect.height / CGFloat(gradientColors.count)
      for (i, colorIndex) in gradientColors.enumerated() {
        gaColor(colorIndex).setFill()
        NSRect(
          x: trackRect.minX,
          y: trackRect.minY + CGFloat(i) * rowHeight,
          width: fillWidth,
          height: rowHeight
        ).fill()
      }

      // Left end-cap (2 columns) when fill >= 2px
      if fillWidth >= 2 {
        // Column 0: Gray8 vertical line
        gaColor(8).setFill()
        NSRect(x: trackRect.minX, y: trackRect.minY, width: 1, height: trackRect.height).fill()

        // Column 1: pixel-by-pixel gradient
        let leftCapCol1: [Int] = [8, 5, 3, 1, 1, 1, 3, 5, 8, 10]
        let rowH = trackRect.height / CGFloat(leftCapCol1.count)
        for (i, ci) in leftCapCol1.enumerated() {
          paintPixel(
            x: trackRect.minX + 1,
            y: trackRect.minY + CGFloat(i) * rowH,
            color: gaColor(ci)
          )
        }
      }

      // Right end-cap (4 columns) when fill >= 6px
      if fillWidth >= 6 {
        let rightEdge = trackRect.minX + fillWidth - 1
        let rowH = trackRect.height / CGFloat(gradientColors.count)

        // Rightmost column: Black vertical line
        black.setFill()
        NSRect(x: rightEdge, y: trackRect.minY, width: 1, height: trackRect.height).fill()

        // Column -1: Gray12, Gray10 at top
        gaColor(12).setFill()
        NSRect(
          x: rightEdge - 1, y: trackRect.minY, width: 1, height: trackRect.height
        ).fill()
        paintPixel(x: rightEdge - 1, y: trackRect.minY, color: gaColor(10))

        // Column -2: Gray10, Gray8 at row 1, Gray12 at row 9
        gaColor(10).setFill()
        NSRect(
          x: rightEdge - 2, y: trackRect.minY, width: 1, height: trackRect.height
        ).fill()
        paintPixel(x: rightEdge - 2, y: trackRect.minY + rowH, color: gaColor(8))
        if trackRect.height >= 10 {
          paintPixel(x: rightEdge - 2, y: trackRect.minY + 9 * rowH, color: gaColor(12))
        }

        // Column -3: pixel gradient
        let rightCapCol3: [Int] = [10, 8, 5, 3, 3, 3, 5, 8, 10, 12]
        for (i, ci) in rightCapCol3.enumerated() {
          paintPixel(
            x: rightEdge - 3,
            y: trackRect.minY + CGFloat(i) * rowH,
            color: gaColor(ci)
          )
        }
      }
    }

    // Background for unfilled portion
    drawProgressBarBackground(in: trackRect, fillWidth: fillWidth)
  }

  private static func drawProgressBarBackground(
    in trackRect: NSRect, fillWidth: CGFloat
  ) {
    guard fillWidth < trackRect.width else { return }
    let bgLeft = trackRect.minX + fillWidth

    // Gray7 vertical line at left edge of unfilled area
    gaColor(7).setFill()
    NSRect(x: bgLeft, y: trackRect.minY, width: 1, height: trackRect.height).fill()

    // Gray7 horizontal line at top
    NSRect(x: bgLeft, y: trackRect.minY, width: trackRect.maxX - bgLeft, height: 1).fill()

    // Gray2 horizontal line at bottom
    gaColor(2).setFill()
    NSRect(
      x: bgLeft, y: trackRect.maxY - 1,
      width: trackRect.maxX - bgLeft, height: 1
    ).fill()

    // Gray4 pixel at top-right corner
    paintPixel(x: trackRect.maxX - 1, y: trackRect.minY, color: gaColor(4))

    // Gray4 fill for main unfilled area (inset from edge lines)
    let innerBgLeft = bgLeft + 1
    if innerBgLeft < trackRect.maxX && trackRect.minY + 1 < trackRect.maxY - 1 {
      gaColor(4).setFill()
      NSRect(
        x: innerBgLeft,
        y: trackRect.minY + 1,
        width: trackRect.maxX - innerBgLeft,
        height: trackRect.height - 2
      ).fill()
    }
  }

  // Indeterminate barber-pole pattern (10 rows x 16 columns)
  private static let indeterPattern: [[Int]] = [
    [10, 10, 14, 14, 14, 14, 14, 14, 14, 14, 10, 10, 10, 10, 10, 10],
    [8, 8, 8, 10, 10, 10, 10, 10, 10, 10, 10, 8, 8, 8, 8, 8],
    [5, 5, 5, 5, 8, 8, 8, 8, 8, 8, 8, 8, 5, 5, 5, 5],
    [2, 2, 2, 2, 2, 5, 5, 5, 5, 5, 5, 5, 5, 2, 2, 2],
    [0, 0, 0, 0, 0, 0, 3, 3, 3, 3, 3, 3, 3, 3, 0, 0],
    [2, 2, 2, 2, 2, 2, 2, 5, 5, 5, 5, 5, 5, 5, 5, 2],
    [4, 4, 4, 4, 4, 4, 4, 4, 8, 8, 8, 8, 8, 8, 8, 8],
    [10, 6, 6, 6, 6, 6, 6, 6, 6, 10, 10, 10, 10, 10, 10, 10],
    [14, 14, 8, 8, 8, 8, 8, 8, 8, 8, 14, 14, 14, 14, 14, 14],
    [12, 12, 12, 10, 10, 10, 10, 10, 10, 10, 10, 12, 12, 12, 12, 12],
  ]

  private static func drawProgressBarIndeterminate(in trackRect: NSRect) {
    let rowH = trackRect.height / CGFloat(indeterPattern.count)
    let trackWidth = Int(trackRect.width)

    for (row, rowColors) in indeterPattern.enumerated() {
      for col in 0..<trackWidth {
        let patCol = col % 16
        gaColor(rowColors[patCol]).setFill()
        NSRect(
          x: trackRect.minX + CGFloat(col),
          y: trackRect.minY + CGFloat(row) * rowH,
          width: 1,
          height: rowH
        ).fill()
      }
    }
  }

  // MARK: - Popup Menu

  private static func drawPopupMenu(_ view: ViewDefinition, in rect: NSRect) {
    let popupRect = NSRect(
      x: rect.minX, y: rect.minY,
      width: rect.width, height: min(rect.height, popupHeight)
    )

    // GA pop-up button, as the SDK's PopupMenuView draws it: a black frame
    // with rounded corners, a bevelled Gray2 face, and an arrow box divided
    // from the text by a groove.
    let face = popupRect.insetBy(dx: 1, dy: 1)
    gaColor(2).setFill()
    face.fill()

    white.setStroke()
    let lightBevel = NSBezierPath()
    lightBevel.move(to: NSPoint(x: face.minX + 0.5, y: face.maxY - 1))
    lightBevel.line(to: NSPoint(x: face.minX + 0.5, y: face.minY + 0.5))
    lightBevel.line(to: NSPoint(x: face.maxX - 1, y: face.minY + 0.5))
    lightBevel.lineWidth = 1
    lightBevel.stroke()

    gaColor(5).setStroke()
    let darkBevel = NSBezierPath()
    darkBevel.move(to: NSPoint(x: face.maxX - 0.5, y: face.minY + 1))
    darkBevel.line(to: NSPoint(x: face.maxX - 0.5, y: face.maxY - 0.5))
    darkBevel.line(to: NSPoint(x: face.minX + 1, y: face.maxY - 0.5))
    darkBevel.lineWidth = 1
    darkBevel.stroke()

    black.setStroke()
    let frame = NSBezierPath(roundedRect: popupRect.insetBy(dx: 0.5, dy: 0.5), xRadius: 3, yRadius: 3)
    frame.lineWidth = 1
    frame.stroke()

    let dividerX = popupRect.maxX - popupArrowBoxWidth
    for (offset, color) in [(CGFloat(0), gaColor(5)), (1, white)] {
      color.setFill()
      NSRect(x: dividerX + offset, y: face.minY + 1, width: 1, height: face.height - 2).fill()
    }

    // Filled down-pointing triangle, 7 by 4, centred in the arrow box.
    let arrowLeft = (dividerX + (popupRect.maxX - dividerX - 7) / 2 + 1).rounded(.down)
    let arrowTop = (popupRect.minY + (popupRect.height - 4) / 2).rounded(.down)
    black.setFill()
    for row in 0..<4 {
      let r = CGFloat(row)
      NSRect(x: arrowLeft + r, y: arrowTop + r, width: 7 - 2 * r, height: 1).fill()
    }

    // Selected option text
    let options = view.properties.options ?? []
    let title = options.first ?? view.properties.title ?? view.name
    let attrs: [NSAttributedString.Key: Any] = [.font: systemFont, .foregroundColor: black]
    let textSize = (title as NSString).size(withAttributes: attrs)
    let textY = popupRect.minY + (popupRect.height - textSize.height) / 2
    NSGraphicsContext.saveGraphicsState()
    NSRect(x: face.minX, y: face.minY, width: dividerX - 2 - face.minX, height: face.height).clip()
    (title as NSString).draw(
      at: NSPoint(x: popupRect.minX + 6, y: textY),
      withAttributes: attrs
    )
    NSGraphicsContext.restoreGraphicsState()
  }

  // MARK: - Icon

  private static func drawIcon(_ view: ViewDefinition, in rect: NSRect) {
    let size = min(rect.width, rect.height, iconSize)
    let iconRect = NSRect(
      x: rect.minX + (rect.width - size) / 2,
      y: rect.minY + (rect.height - size) / 2,
      width: size, height: size
    )

    // Draw a placeholder icon (diamond shape like classic Mac icons)
    lightGray.setFill()
    iconRect.fill()
    black.setStroke()
    NSBezierPath(rect: iconRect).stroke()

    // Diamond in the center
    let diamond = NSBezierPath()
    diamond.move(to: NSPoint(x: iconRect.midX, y: iconRect.minY + 4))
    diamond.line(to: NSPoint(x: iconRect.maxX - 4, y: iconRect.midY))
    diamond.line(to: NSPoint(x: iconRect.midX, y: iconRect.maxY - 4))
    diamond.line(to: NSPoint(x: iconRect.minX + 4, y: iconRect.midY))
    diamond.close()
    midGray.setFill()
    diamond.fill()
    black.setStroke()
    diamond.stroke()
  }

  // MARK: - Text Editor

  private static func drawTextEditor(_ view: ViewDefinition, in rect: NSRect) {
    // Drawn as the SDK's TextEditorView draws it: a framed text area whose
    // right edge is shared with a vertical scroll bar. The layout decides
    // the height (60 pt is only its measured default).
    let scrollBar = NSRect(x: rect.maxX - 16, y: rect.minY, width: 16, height: rect.height)
    let textArea = NSRect(x: rect.minX, y: rect.minY, width: rect.width - 15, height: rect.height)

    white.setFill()
    rect.fill()
    black.setStroke()
    NSBezierPath(rect: textArea.insetBy(dx: 0.5, dy: 0.5)).stroke()

    let text = view.properties.title ?? ""
    if text.isEmpty {
      // Faint sample text lines
      gaColor(3).setStroke()
      var lineY = textArea.minY + 4
      for _ in 0..<3 {
        lineY += 12
        if lineY > textArea.maxY - 4 { break }
        let textLine = NSBezierPath()
        textLine.move(to: NSPoint(x: textArea.minX + 4, y: lineY))
        textLine.line(to: NSPoint(x: textArea.minX + textArea.width * 0.7, y: lineY))
        textLine.lineWidth = 1
        textLine.stroke()
      }
    } else {
      // TextEditorView's default insets are 4 points on each side.
      (text as NSString).draw(
        with: textArea.insetBy(dx: 4, dy: 4),
        options: [.usesLineFragmentOrigin],
        attributes: [.font: systemFont, .foregroundColor: black]
      )
    }

    drawInactiveScrollBar(in: scrollBar)
  }

  /// A vertical scroll bar with nothing to scroll: framed, an empty track,
  /// and outlined arrows at each end.
  private static func drawInactiveScrollBar(in bar: NSRect) {
    white.setFill()
    bar.fill()
    black.setStroke()
    NSBezierPath(rect: bar.insetBy(dx: 0.5, dy: 0.5)).stroke()
    for (boxTop, pointsUp) in [(bar.minY, true), (bar.maxY - 16, false)] {
      let divider = pointsUp ? boxTop + 15.5 : boxTop + 0.5
      let line = NSBezierPath()
      line.move(to: NSPoint(x: bar.minX, y: divider))
      line.line(to: NSPoint(x: bar.maxX, y: divider))
      line.lineWidth = 1
      line.stroke()

      let midX = bar.midX, tipY = pointsUp ? boxTop + 4.5 : boxTop + 11.5
      let baseY = pointsUp ? tipY + 5 : tipY - 5
      let arrow = NSBezierPath()
      arrow.move(to: NSPoint(x: midX, y: tipY))
      arrow.line(to: NSPoint(x: midX + 5, y: baseY))
      arrow.line(to: NSPoint(x: midX - 5, y: baseY))
      arrow.close()
      gaColor(7).setStroke()
      arrow.lineWidth = 1
      arrow.stroke()
      black.setStroke()
    }
  }

  // MARK: - Rectangle

  private static func drawRectangle(_ view: ViewDefinition, in rect: NSRect) {
    let drawRect = NSRect(
      x: rect.minX, y: rect.minY,
      width: rect.width, height: min(rect.height, rectangleHeight)
    )

    // Gray-filled bordered rectangle
    midGray.setFill()
    drawRect.fill()
    black.setStroke()
    NSBezierPath(rect: drawRect).stroke()
  }

  // MARK: - Image

  private static func drawImage(_ view: ViewDefinition, in rect: NSRect) {
    let size = min(rect.width, rect.height, imageSize)
    let imgRect = NSRect(
      x: rect.minX + (rect.width - size) / 2,
      y: rect.minY + (rect.height - size) / 2,
      width: size, height: size
    )

    // Placeholder rectangle
    lightGray.setFill()
    imgRect.fill()
    black.setStroke()
    NSBezierPath(rect: imgRect).stroke()

    // Mountain/photo icon in center
    let mountain = NSBezierPath()
    // Left peak
    mountain.move(to: NSPoint(x: imgRect.minX + 4, y: imgRect.maxY - 8))
    mountain.line(to: NSPoint(x: imgRect.midX - 4, y: imgRect.minY + 12))
    mountain.line(to: NSPoint(x: imgRect.midX + 2, y: imgRect.maxY - 16))
    // Right peak
    mountain.line(to: NSPoint(x: imgRect.maxX - 8, y: imgRect.minY + 8))
    mountain.line(to: NSPoint(x: imgRect.maxX - 4, y: imgRect.maxY - 8))
    mountain.close()
    midGray.setFill()
    mountain.fill()
    darkGray.setStroke()
    mountain.stroke()

    // Sun circle
    let sunSize: CGFloat = 8
    let sunRect = NSRect(
      x: imgRect.maxX - 16, y: imgRect.minY + 6,
      width: sunSize, height: sunSize
    )
    darkGray.setFill()
    NSBezierPath(ovalIn: sunRect).fill()
  }

  // MARK: - Helpers

  private static func textAttributes(
    for view: ViewDefinition
  ) -> [NSAttributedString.Key: Any] {
    // As the Mac draws it: 12 points (the default) and up in the system
    // font, anything smaller in Geneva.
    let isBold = view.properties.bold ?? false
    let fontSize = CGFloat(view.properties.fontSize ?? 12)
    let font =
      fontSize < 12
      ? ClassicFontProvider.geneva(ofSize: fontSize, bold: isBold)
      : isBold
        ? ClassicFontProvider.boldSystemFont(ofSize: fontSize)
        : ClassicFontProvider.systemFont(ofSize: fontSize)
    return [.font: font, .foregroundColor: black]
  }

  // MARK: - Chasing Arrows

  // Frame 0 pixel data for static preview (16x16, true = black pixel)
  // swiftlint:disable:next function_body_length
  private static func drawChasingArrows(in rect: NSRect) {
    let frame: [[Bool]] = [
      [F, F, F, F, F, F, F, T, F, F, F, F, F, F, F, F],
      [F, F, F, F, F, F, F, T, T, F, F, F, F, F, F, F],
      [F, F, F, F, F, F, T, T, T, T, F, F, F, F, F, F],
      [F, F, F, F, T, T, F, T, T, F, F, F, F, F, F, F],
      [F, F, F, T, F, F, F, T, F, F, F, F, F, F, F, F],
      [F, F, F, T, F, F, F, F, F, F, F, F, T, F, F, F],
      [F, F, T, F, F, F, F, F, F, F, F, F, F, T, F, F],
      [F, F, T, F, F, F, F, F, F, F, F, F, F, T, F, F],
      [F, F, T, F, F, F, F, F, F, F, F, F, F, T, F, F],
      [F, F, T, F, F, F, F, F, F, F, F, F, F, T, F, F],
      [F, F, F, T, F, F, F, F, F, F, F, F, T, F, F, F],
      [F, F, F, F, F, F, F, F, T, F, F, F, T, F, F, F],
      [F, F, F, F, F, F, F, T, T, F, T, T, F, F, F, F],
      [F, F, F, F, F, F, T, T, T, T, F, F, F, F, F, F],
      [F, F, F, F, F, F, F, T, T, F, F, F, F, F, F, F],
      [F, F, F, F, F, F, F, F, T, F, F, F, F, F, F, F],
    ]

    let black = NSColor.black
    black.setFill()

    for (row, rowData) in frame.enumerated() {
      for (col, pixel) in rowData.enumerated() {
        if pixel {
          let pixelRect = NSRect(
            x: rect.minX + CGFloat(col),
            y: rect.minY + CGFloat(row),
            width: 1, height: 1
          )
          pixelRect.fill()
        }
      }
    }
  }

  private static let T = true
  private static let F = false
}
