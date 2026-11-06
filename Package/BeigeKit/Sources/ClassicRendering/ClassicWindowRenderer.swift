import AppKit
import BeigeModels

/// Renders Classic Mac System 7 window chrome and content to NSImage.
///
/// Uses sliced image assets from an actual System 7 screenshot for pixel-perfect
/// reproduction. The title bar is assembled from 5 horizontal slices:
/// CloseWindow (left cap), WindowTop (tiling stripes), WindowResize (right cap),
/// plus 1px black borders for the content area edges.
public enum ClassicWindowRenderer {

  // MARK: - Layout Constants

  /// Title bar height derived from the source assets (17px).
  public static let titleBarHeight: CGFloat = 17

  /// Width of the close box cap on the left (13px).
  private static let closeCapWidth: CGFloat = 13

  /// Width of the resize/zoom cap on the right (13px).
  private static let resizeCapWidth: CGFloat = 13

  /// Width of the edge cap pieces (1px).
  private static let edgeWidth: CGFloat = 1

  /// Width of stripes outside the close/resize boxes (between box and edge piece).
  private static let outerStripeWidth: CGFloat = 6

  /// Gap in the tiling stripes where the title text is drawn.
  private static let titleGap: CGFloat = 8

  // MARK: - Cached Assets (as CGImage for direct context drawing)

  /// Loads a CGImage from the ClassicRendering module bundle.
  private static func loadCGImage(_ name: String) -> CGImage? {
    guard let url = Bundle.module.url(forResource: name, withExtension: "png"),
      let dataProvider = CGDataProvider(url: url as CFURL),
      let cgImage = CGImage(
        pngDataProviderSource: dataProvider,
        decode: nil,
        shouldInterpolate: false,
        intent: .defaultIntent
      )
    else { return nil }
    return cgImage
  }

  private static let closeWindowCG: CGImage? = loadCGImage("CloseWindow")
  private static let windowTopCG: CGImage? = loadCGImage("WindowTop")
  private static let windowResizeCG: CGImage? = loadCGImage("WindowResize")
  private static let windowEdgeLeftCG: CGImage? = loadCGImage("WindowEdgeLeft")
  private static let windowEdgeRightCG: CGImage? = loadCGImage("WindowEdgeRight")
  private static let windowTitleBackgroundCG: CGImage? = loadCGImage("WindowTitleBackground")

  // MARK: - Colors

  /// Window content background sampled from the System 7 screenshot.
  static let windowBackground = NSColor(white: 0.87, alpha: 1.0)
  static let black = NSColor.black

  // MARK: - Direct Drawing API

  /// Draws a complete Classic Mac window directly into the current CGContext.
  ///
  /// This avoids intermediate NSImage buffering, keeping pixel art crisp
  /// at any backing scale factor.
  ///
  /// - Parameters:
  ///   - title: Window title displayed in the title bar.
  ///   - rect: The rect to draw the window into (excluding shadow).
  public static func drawWindow(title: String, in rect: NSRect) {
    guard let context = NSGraphicsContext.current?.cgContext else { return }

    // Disable interpolation for crisp pixel art
    context.interpolationQuality = .none

    // Window content background
    windowBackground.setFill()
    rect.fill()

    // Black border around the entire window
    black.setStroke()
    let borderPath = NSBezierPath(rect: rect.insetBy(dx: 0.5, dy: 0.5))
    borderPath.lineWidth = 1
    borderPath.stroke()

    // 1px shadow on bottom and right
    let shadowPath = NSBezierPath()
    shadowPath.move(to: NSPoint(x: rect.minX + 1, y: rect.maxY + 0.5))
    shadowPath.line(to: NSPoint(x: rect.maxX + 0.5, y: rect.maxY + 0.5))
    shadowPath.line(to: NSPoint(x: rect.maxX + 0.5, y: rect.minY + 1))
    shadowPath.lineWidth = 1
    shadowPath.stroke()

    // Title bar (inset 1px from left/top/right so the outer border shows)
    let titleBarRect = NSRect(
      x: rect.minX + 1, y: rect.minY + 1,
      width: rect.width - 2, height: titleBarHeight
    )
    drawTitleBar(in: titleBarRect, title: title, context: context)

    // Title bar bottom border
    let bottomLine = NSBezierPath()
    black.setStroke()
    bottomLine.move(to: NSPoint(x: rect.minX, y: rect.minY + 1 + titleBarHeight + 0.5))
    bottomLine.line(to: NSPoint(x: rect.maxX, y: rect.minY + 1 + titleBarHeight + 0.5))
    bottomLine.lineWidth = 1
    bottomLine.stroke()
  }

  // MARK: - NSImage API (for snapshot tests)

  /// Renders a complete Classic Mac window (chrome + content) to an NSImage.
  ///
  /// Uses a 1x bitmap context (1 point = 1 pixel) so pixel art stays crisp
  /// regardless of the display's backing scale factor.
  public static func renderWindow(
    title: String,
    views: [ViewDefinition] = [],
    windowSize: NSSize
  ) -> NSImage {
    // Add 1px for shadow on bottom and right
    let totalSize = NSSize(
      width: windowSize.width + 1,
      height: windowSize.height + 1
    )
    return renderAt1x(size: totalSize) { _ in
      let rect = NSRect(
        x: 0, y: 0,
        width: windowSize.width, height: windowSize.height
      )

      drawWindow(title: title, in: rect)

      // Content area (below: 1px border + titleBarHeight + 1px separator)
      let contentTop = 1 + titleBarHeight + 1
      if !views.isEmpty {
        let contentRect = NSRect(
          x: 1,
          y: contentTop,
          width: rect.width - 2,
          height: rect.height - contentTop - 1
        )
        let image = ClassicViewRenderer.render(views, size: contentRect.size)
        image.draw(in: contentRect)
      }
    }
  }

  /// Renders just the title bar to an NSImage, useful for snapshot tests.
  public static func renderTitleBar(
    title: String,
    width: CGFloat
  ) -> NSImage {
    let size = NSSize(width: width, height: titleBarHeight)
    return renderAt1x(size: size) { rect in
      guard let context = NSGraphicsContext.current?.cgContext else { return }
      drawTitleBar(in: rect, title: title, context: context)
    }
  }

  /// Renders a desktop background pattern (checkerboard) to an NSImage.
  public static func renderDesktopPattern(size: NSSize) -> NSImage {
    renderAt1x(size: size) { rect in
      NSColor(white: 0.75, alpha: 1.0).setFill()
      rect.fill()
      drawDesktopPattern(in: rect)
    }
  }

  // MARK: - 1x Bitmap Rendering

  /// Creates an NSImage rendered at exactly 1x scale (1 point = 1 pixel),
  /// bypassing Retina 2x scaling so pixel art tiles map 1:1 to output pixels.
  ///
  /// Draws via `NSImage(size:flipped:)` first (so AppKit text rendering works
  /// correctly in flipped coordinates), then rasterises into a 1x bitmap rep.
  private static func renderAt1x(
    size: NSSize,
    drawing: @escaping @Sendable (NSRect) -> Void
  ) -> NSImage {
    // 1. Draw with proper flipped AppKit context (handles text correctly).
    let source = NSImage(size: size, flipped: true) { rect in
      guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
      ctx.interpolationQuality = .none
      drawing(rect)
      return true
    }

    // 2. Rasterise into an explicit 1x bitmap (1 point = 1 pixel).
    let w = Int(size.width)
    let h = Int(size.height)
    guard
      let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: w,
        pixelsHigh: h,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
      ),
      let gfx = NSGraphicsContext(bitmapImageRep: rep)
    else {
      return source
    }
    rep.size = size

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = gfx
    gfx.cgContext.interpolationQuality = .none
    source.draw(
      in: NSRect(origin: .zero, size: size),
      from: .zero,
      operation: .copy,
      fraction: 1.0
    )
    NSGraphicsContext.restoreGraphicsState()

    let image = NSImage(size: size)
    image.addRepresentation(rep)
    return image
  }

  // MARK: - Title Bar Drawing (Image Sliced)

  /// Draws the title bar assembled from sliced assets.
  ///
  /// Layout (left to right, inside the outer 1px black border):
  /// `EdgeLeft(1) | stripes(6) | CloseBox(13) | stripes... | [title] | ...stripes | ResizeBox(13) | stripes(6) | EdgeRight(1)`
  private static func drawTitleBar(
    in rect: NSRect,
    title: String,
    context: CGContext
  ) {
    let height = rect.height

    // Compute horizontal positions for each piece.
    // The rect already excludes the outer 1px black border (drawn by drawWindow).
    let edgeLeftX = rect.minX
    let outerStripesLeftX = edgeLeftX + edgeWidth
    let closeBoxX = outerStripesLeftX + outerStripeWidth
    let innerStripesLeftX = closeBoxX + closeCapWidth

    let edgeRightX = rect.maxX - edgeWidth
    let outerStripesRightEndX = edgeRightX
    let resizeBoxX = outerStripesRightEndX - outerStripeWidth - resizeCapWidth
    let innerStripesRightEndX = resizeBoxX

    // 1. Draw edge caps (1px wide each)
    if let edgeLeftImg = windowEdgeLeftCG {
      drawCGImage(
        edgeLeftImg,
        in: CGRect(x: edgeLeftX, y: rect.minY, width: edgeWidth, height: height),
        context: context
      )
    }
    if let edgeRightImg = windowEdgeRightCG {
      drawCGImage(
        edgeRightImg,
        in: CGRect(x: edgeRightX, y: rect.minY, width: edgeWidth, height: height),
        context: context
      )
    }

    // 2. Draw close box
    if let closeImg = closeWindowCG {
      drawCGImage(
        closeImg,
        in: CGRect(x: closeBoxX, y: rect.minY, width: closeCapWidth, height: height),
        context: context
      )
    }

    // 3. Draw resize/zoom box
    if let resizeImg = windowResizeCG {
      drawCGImage(
        resizeImg,
        in: CGRect(x: resizeBoxX, y: rect.minY, width: resizeCapWidth, height: height),
        context: context
      )
    }

    // 4. Tile stripes in all stripe regions, leaving a gap for the title text.
    if let topImg = windowTopCG {
      // Measure title text
      let titleFont = ClassicFontProvider.boldSystemFont(ofSize: 12)
      let titleAttrs: [NSAttributedString.Key: Any] = [
        .font: titleFont,
        .foregroundColor: black,
      ]
      let titleSize = (title as NSString).size(withAttributes: titleAttrs)
      let titleX = floor(rect.minX + (rect.width - titleSize.width) / 2)

      let titleClearMinX = floor(titleX - titleGap)
      let titleClearMaxX = ceil(titleX + titleSize.width + titleGap)

      // Outer-left stripes (between edge piece and close box)
      tileCGImageHorizontally(
        topImg,
        from: outerStripesLeftX,
        to: closeBoxX,
        y: rect.minY, height: height, context: context
      )

      // Inner-left stripes (between close box and title gap)
      tileCGImageHorizontally(
        topImg,
        from: innerStripesLeftX,
        to: min(titleClearMinX, innerStripesRightEndX),
        y: rect.minY, height: height, context: context
      )

      // Inner-right stripes (between title gap and resize box)
      tileCGImageHorizontally(
        topImg,
        from: max(titleClearMaxX, innerStripesLeftX),
        to: innerStripesRightEndX,
        y: rect.minY, height: height, context: context
      )

      // Outer-right stripes (between resize box and edge piece)
      tileCGImageHorizontally(
        topImg,
        from: resizeBoxX + resizeCapWidth,
        to: outerStripesRightEndX,
        y: rect.minY, height: height, context: context
      )

      // 5. Fill the title gap with the title background pattern
      if let bgImg = windowTitleBackgroundCG {
        tileCGImageHorizontally(
          bgImg,
          from: titleClearMinX,
          to: titleClearMaxX,
          y: rect.minY, height: height, context: context
        )
      }

      // 6. Draw title text centered in the gap
      let titleY = rect.minY + (rect.height - titleSize.height) / 2
      (title as NSString).draw(
        at: NSPoint(x: titleX, y: titleY),
        withAttributes: titleAttrs
      )
    }
  }

  // MARK: - CGImage Drawing Helpers

  /// Draws a CGImage into a rect in a flipped coordinate system, without interpolation.
  private static func drawCGImage(
    _ image: CGImage,
    in rect: CGRect,
    context: CGContext
  ) {
    context.saveGState()
    // Flip vertically for the target rect (our context is flipped/top-down)
    context.translateBy(x: rect.minX, y: rect.minY + rect.height)
    context.scaleBy(x: 1, y: -1)
    context.draw(image, in: CGRect(origin: .zero, size: rect.size))
    context.restoreGState()
  }

  /// Tiles a 1px-wide CGImage horizontally across a range at 1:1 pixel scale.
  private static func tileCGImageHorizontally(
    _ image: CGImage,
    from startX: CGFloat,
    to endX: CGFloat,
    y: CGFloat,
    height: CGFloat,
    context: CGContext
  ) {
    guard startX < endX else { return }

    context.saveGState()
    context.clip(to: CGRect(x: startX, y: y, width: endX - startX, height: height))

    let imageWidth = CGFloat(image.width)
    var x = startX
    while x < endX {
      context.saveGState()
      context.translateBy(x: x, y: y + height)
      context.scaleBy(x: 1, y: -1)
      context.draw(image, in: CGRect(x: 0, y: 0, width: imageWidth, height: height))
      context.restoreGState()
      x += imageWidth
    }

    context.restoreGState()
  }

  // MARK: - Desktop Pattern

  public static func drawDesktopPattern(in rect: NSRect) {
    let patternSize: CGFloat = 2
    NSColor(white: 0.65, alpha: 1.0).setFill()
    guard let context = NSGraphicsContext.current?.cgContext else { return }
    var y = rect.minY
    while y < rect.maxY {
      var x: CGFloat = Int(y).isMultiple(of: 4) ? rect.minX : rect.minX + patternSize
      while x < rect.maxX {
        context.fill(CGRect(x: x, y: y, width: patternSize, height: patternSize))
        x += patternSize * 2
      }
      y += patternSize
    }
  }
}
