import AppKit
import ClassicLivePreview
import ClassicRendering
import BeigeModels
import SwiftUI

/// NSView that composites a full Classic Mac screen: desktop pattern, menu bar,
/// and the C++ app framebuffer inside draggable/resizable window chrome.
///
/// On first launch, the inner window is sized using a golden-ratio algorithm
/// (ported from the Notion Classic app) that fills ~85% of the available desktop.
/// Position and size are persisted to UserDefaults so they survive across
/// preview sessions, just like a real Mac remembers window positions.
///
/// All drawing happens inside a scaled transform so classic pixels map to
/// `scale × scale` modern points. Mouse events are converted back to classic
/// pixel coordinates before forwarding to the session.
final class ClassicDeviceScreenNSView: NSView {
  private var session: ClassicPreviewSession
  private var menus: [MenuDefinition]
  private var windows: [WindowDefinition]
  private var screenSize: ClassicScreenSize
  private var scale: CGFloat

  nonisolated(unsafe) private var displayTimer: Timer?
  private var currentImage: CGImage?

  // MARK: - Window Chrome Constants

  /// Chrome overhead: 1px border + 17px title bar + 1px separator = 19px
  private static let windowChromeTop: CGFloat = 1 + ClassicWindowRenderer.titleBarHeight + 1
  /// 1px border on each side
  private static let windowChromeSide: CGFloat = 1
  /// 1px border + 1px shadow
  private static let windowChromeBottom: CGFloat = 1 + 1
  /// Size of the grow box in the bottom-right corner.
  private static let growBoxSize: CGFloat = 15

  // MARK: - Golden Ratio Layout Constants (from Notion Classic app)

  private static let phi: CGFloat = 1.61803398875
  /// Target fill percentage of available desktop area.
  private static let kFill: CGFloat = 0.85
  /// Padding around the screen edges in classic pixels.
  private static let kPadding: CGFloat = 24
  /// Minimum content dimensions.
  private static let kMinWidth: CGFloat = 200
  private static let kMinHeight: CGFloat = 150

  // MARK: - Persistence Keys

  private static let savedOriginXKey = "ClassicPreview.windowOriginX"
  private static let savedOriginYKey = "ClassicPreview.windowOriginY"
  private static let savedWidthKey = "ClassicPreview.contentWidth"
  private static let savedHeightKey = "ClassicPreview.contentHeight"
  private static let savedScreenKey = "ClassicPreview.screenSizeName"

  // MARK: - Window Position & Size State

  /// Window origin in classic pixels, relative to the desktop area
  /// (0,0 = top-left just below the menu bar).
  private var windowOrigin: CGPoint = .zero
  /// Content size in classic pixels. Nil means use the first WindowDefinition.
  private var localContentSize: CGSize?
  /// Whether initial layout has been computed.
  private var didComputeInitialLayout = false

  // MARK: - Drag State

  private enum DragMode {
    case none
    case move
    case resize
  }

  private var dragMode: DragMode = .none
  /// Classic-pixel coordinate where the drag started.
  private var dragStartClassic: CGPoint = .zero
  /// Snapshot of windowOrigin at drag start (for move).
  private var dragStartOrigin: CGPoint = .zero
  /// Snapshot of content size at drag start (for resize).
  private var dragStartSize: CGSize = .zero

  // MARK: - Init

  init(
    session: ClassicPreviewSession,
    menus: [MenuDefinition],
    windows: [WindowDefinition],
    screenSize: ClassicScreenSize,
    scale: CGFloat
  ) {
    self.session = session
    self.menus = menus
    self.windows = windows
    self.screenSize = screenSize
    self.scale = scale
    super.init(frame: .zero)
    computeInitialLayout()
    setupTimer()
  }

  @available(*, unavailable)
  required init?(coder _: NSCoder) {
    fatalError("init(coder:) is not supported")
  }

  deinit {
    displayTimer?.invalidate()
  }

  override var isFlipped: Bool { true }
  override var acceptsFirstResponder: Bool { true }

  // MARK: - Initial Layout

  /// Restores saved window frame from UserDefaults, or computes a balanced
  /// golden-ratio layout if no saved state exists (or it doesn't fit).
  private func computeInitialLayout() {
    guard !didComputeInitialLayout else { return }
    didComputeInitialLayout = true

    if let saved = loadSavedFrame(), frameFits(origin: saved.origin, size: saved.size) {
      windowOrigin = saved.origin
      localContentSize = saved.size
      let w = Int(saved.size.width)
      let h = Int(saved.size.height)
      if w != session.width || h != session.height {
        session.resize(width: w, height: h)
      }
    } else {
      let (origin, size) = computeBalancedLayout()
      windowOrigin = origin
      localContentSize = size
      let w = Int(size.width)
      let h = Int(size.height)
      if w != session.width || h != session.height {
        session.resize(width: w, height: h)
      }
    }
  }

  /// Computes a centered, golden-ratio window layout filling ~85% of the
  /// available desktop area. Ported from Classic/Apps/Notion/Preferences.cpp.
  private func computeBalancedLayout() -> (origin: CGPoint, size: CGSize) {
    let usable = usableDesktopRect()
    let usableWidth = usable.width
    let usableHeight = usable.height

    // Target dimensions with golden aspect ratio
    var targetWidth = usableWidth * Self.kFill
    var targetHeight = targetWidth / Self.phi
    if targetHeight > usableHeight * Self.kFill {
      targetHeight = usableHeight * Self.kFill
      targetWidth = targetHeight * Self.phi
    }

    // Clamp to min/max
    let width = min(max(targetWidth, Self.kMinWidth), usableWidth)
    let height = min(max(targetHeight, Self.kMinHeight), usableHeight)

    // Center on the usable desktop area
    let originX = usable.minX + (usableWidth - width) / 2
    let originY = usable.minY + (usableHeight - height) / 2

    // Account for chrome when computing the origin (windowOrigin is relative
    // to the desktop, and the chrome adds overhead above/left of the content)
    let chromeOriginX = originX - Self.windowChromeSide
    let chromeOriginY = originY - Self.windowChromeTop

    return (
      origin: CGPoint(x: max(0, chromeOriginX), y: max(0, chromeOriginY)),
      size: CGSize(width: width, height: height)
    )
  }

  /// The usable desktop rectangle in classic pixels (below menu bar, with padding).
  /// Origin is relative to the desktop area (0,0 = just below menu bar).
  private func usableDesktopRect() -> NSRect {
    let sw = CGFloat(screenSize.width)
    let sh = CGFloat(screenSize.height) - CGFloat(ClassicScreenSize.menuBarHeight)
    return NSRect(
      x: Self.kPadding,
      y: Self.kPadding,
      width: sw - Self.kPadding * 2,
      height: sh - Self.kPadding * 2
    )
  }

  /// Checks whether a window frame fits within the current screen.
  private func frameFits(origin: CGPoint, size: CGSize) -> Bool {
    let desktopWidth = CGFloat(screenSize.width)
    let desktopHeight = CGFloat(screenSize.height) - CGFloat(ClassicScreenSize.menuBarHeight)

    // Title bar must be at least partially visible
    let frameWidth = Self.windowChromeSide + size.width + Self.windowChromeSide
    guard origin.x + frameWidth > 0, origin.x < desktopWidth else { return false }
    guard origin.y >= 0, origin.y < desktopHeight else { return false }

    // Content must meet minimum size
    guard size.width >= Self.kMinWidth, size.height >= Self.kMinHeight else { return false }
    return true
  }

  // MARK: - Persistence

  private func saveFrame() {
    let defaults = UserDefaults.standard
    defaults.set(Double(windowOrigin.x), forKey: Self.savedOriginXKey)
    defaults.set(Double(windowOrigin.y), forKey: Self.savedOriginYKey)
    let cs = effectiveContentSize
    defaults.set(Double(cs.width), forKey: Self.savedWidthKey)
    defaults.set(Double(cs.height), forKey: Self.savedHeightKey)
    defaults.set(screenSize.name, forKey: Self.savedScreenKey)
  }

  private func loadSavedFrame() -> (origin: CGPoint, size: CGSize)? {
    let defaults = UserDefaults.standard

    // Only restore if the screen size matches (resolution change invalidates)
    guard let savedScreen = defaults.string(forKey: Self.savedScreenKey),
      savedScreen == screenSize.name
    else { return nil }

    let x = defaults.double(forKey: Self.savedOriginXKey)
    let y = defaults.double(forKey: Self.savedOriginYKey)
    let w = defaults.double(forKey: Self.savedWidthKey)
    let h = defaults.double(forKey: Self.savedHeightKey)

    // Must have non-zero size to be valid
    guard w > 0, h > 0 else { return nil }

    return (
      origin: CGPoint(x: x, y: y),
      size: CGSize(width: w, height: h)
    )
  }

  // MARK: - Updates

  func updateMenus(_ newMenus: [MenuDefinition]) {
    menus = newMenus
    needsDisplay = true
  }

  func updateWindows(_ newWindows: [WindowDefinition]) {
    windows = newWindows
    needsDisplay = true
  }

  func updateScale(_ newScale: CGFloat) {
    scale = newScale
    needsDisplay = true
  }

  func updateScreenSize(_ newSize: ClassicScreenSize) {
    let oldName = screenSize.name
    screenSize = newSize
    // If the screen size changed, validate that the window still fits
    if newSize.name != oldName {
      if !frameFits(origin: windowOrigin, size: effectiveContentSize) {
        let (origin, size) = computeBalancedLayout()
        windowOrigin = origin
        localContentSize = size
        session.resize(width: Int(size.width), height: Int(size.height))
      }
      saveFrame()
    }
    needsDisplay = true
  }

  func replaceSession(_ newSession: ClassicPreviewSession) {
    guard newSession !== session else { return }
    session = newSession
    currentImage = nil
    // Re-apply persisted size to the new session
    if let size = localContentSize {
      let w = Int(size.width)
      let h = Int(size.height)
      if w != newSession.width || h != newSession.height {
        newSession.resize(width: w, height: h)
      }
    }
    DispatchQueue.main.async { [weak self] in
      guard let self else { return }
      self.currentImage = self.session.render()
      self.needsDisplay = true
    }
  }

  // MARK: - Timer

  private func setupTimer() {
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

  // MARK: - Window Geometry (in classic pixels)

  private var effectiveContentSize: CGSize {
    if let local = localContentSize { return local }
    if let win = windows.first {
      return CGSize(width: CGFloat(win.width), height: CGFloat(win.height))
    }
    return CGSize(width: CGFloat(session.width), height: CGFloat(session.height))
  }

  /// The rect for the window chrome (excluding the 1px shadow) in classic pixels.
  private var windowRect: NSRect {
    let cs = effectiveContentSize
    let menuBarHeight = CGFloat(ClassicScreenSize.menuBarHeight)
    let frameWidth = Self.windowChromeSide + cs.width + Self.windowChromeSide
    let frameHeight = Self.windowChromeTop + cs.height + Self.windowChromeBottom - 1

    return NSRect(
      x: windowOrigin.x,
      y: menuBarHeight + windowOrigin.y,
      width: frameWidth,
      height: frameHeight
    )
  }

  /// The rect where the framebuffer content is drawn, in classic pixels.
  private var contentRect: NSRect {
    let wr = windowRect
    return NSRect(
      x: wr.minX + Self.windowChromeSide,
      y: wr.minY + Self.windowChromeTop,
      width: wr.width - Self.windowChromeSide * 2,
      height: wr.height - Self.windowChromeTop - Self.windowChromeBottom + 1
    )
  }

  /// The title bar rect (for drag-to-move hit testing), in classic pixels.
  private var titleBarRect: NSRect {
    let wr = windowRect
    return NSRect(
      x: wr.minX + 1,
      y: wr.minY + 1,
      width: wr.width - 2,
      height: ClassicWindowRenderer.titleBarHeight
    )
  }

  /// The grow box rect at the bottom-right of the window, in classic pixels.
  private var growBoxRect: NSRect {
    let wr = windowRect
    return NSRect(
      x: wr.maxX - Self.growBoxSize,
      y: wr.maxY - Self.growBoxSize,
      width: Self.growBoxSize,
      height: Self.growBoxSize
    )
  }

  // MARK: - Drag Clamping

  /// Clamps the window origin so the title bar stays below the menu bar
  /// and at least part of the window is visible on screen.
  private func clampedOrigin(_ origin: CGPoint) -> CGPoint {
    let desktopWidth = CGFloat(screenSize.width)
    let desktopHeight = CGFloat(screenSize.height) - CGFloat(ClassicScreenSize.menuBarHeight)
    let cs = effectiveContentSize
    let frameWidth = Self.windowChromeSide + cs.width + Self.windowChromeSide

    return CGPoint(
      // Keep at least 40px of title bar visible horizontally
      x: min(max(origin.x, -(frameWidth - 40)), desktopWidth - 40),
      // Never above the menu bar (y >= 0), and keep title bar reachable
      y: min(max(origin.y, 0), desktopHeight - Self.windowChromeTop)
    )
  }

  // MARK: - Snapshot

  /// The screen as the Mac shows it, one pixel per classic pixel: desktop,
  /// menu bar, window and the app, drawn once at scale 1.
  func snapshot() -> CGImage? {
    let width = screenSize.width
    let height = screenSize.height
    guard let space = CGColorSpace(name: CGColorSpace.sRGB),
      let ctx = CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { return nil }
    // Top-left origin, as this view draws.
    ctx.translateBy(x: 0, y: CGFloat(height))
    ctx.scaleBy(x: 1, y: -1)
    let shownScale = scale
    scale = 1
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
    draw(NSRect(x: 0, y: 0, width: width, height: height))
    NSGraphicsContext.restoreGraphicsState()
    scale = shownScale
    return ctx.makeImage()
  }

  // MARK: - Drawing

  override func draw(_ dirtyRect: NSRect) {
    guard let ctx = NSGraphicsContext.current?.cgContext else { return }

    ctx.saveGState()
    ctx.interpolationQuality = .none

    // Scale up: each classic pixel → scale × scale modern points
    ctx.scaleBy(x: scale, y: scale)

    let classicWidth = CGFloat(screenSize.width)
    let classicHeight = CGFloat(screenSize.height)
    let menuBarHeight = CGFloat(ClassicScreenSize.menuBarHeight)

    // 1. Desktop background — full screen
    let fullRect = NSRect(x: 0, y: 0, width: classicWidth, height: classicHeight)
    NSColor(white: 0.75, alpha: 1.0).setFill()
    fullRect.fill()
    ClassicWindowRenderer.drawDesktopPattern(in: fullRect)

    // 2. Menu bar — top 20 classic pixels
    let menuBarRect = NSRect(x: 0, y: 0, width: classicWidth, height: menuBarHeight)
    ClassicMenuBarRenderer.drawMenuBar(menus: menus, in: menuBarRect)

    // 3. Window chrome
    let winTitle = windows.first?.title ?? "Untitled"
    ClassicWindowRenderer.drawWindow(title: winTitle, in: windowRect)

    // 4. App framebuffer — inside the window content area
    if currentImage == nil {
      currentImage = session.render()
    }
    if let image = currentImage {
      let cr = contentRect
      ctx.saveGState()
      ctx.translateBy(x: cr.minX, y: cr.minY + cr.height)
      ctx.scaleBy(x: 1, y: -1)
      ctx.draw(image, in: CGRect(origin: .zero, size: cr.size))
      ctx.restoreGState()
    }

    // 5. Grow box at bottom-right corner of the window
    drawGrowBox(in: growBoxRect, context: ctx)

    ctx.restoreGState()
  }

  /// Draws a Classic Mac grow box (resize handle) — a small square with
  /// nested rectangles in the bottom-right corner of the window.
  private func drawGrowBox(in rect: NSRect, context ctx: CGContext) {
    // White background
    NSColor.white.setFill()
    rect.fill()

    // Border (top and left edges only — right and bottom are the window border)
    NSColor.black.setStroke()
    let border = NSBezierPath()
    border.move(to: NSPoint(x: rect.minX, y: rect.maxY))
    border.line(to: NSPoint(x: rect.minX, y: rect.minY))
    border.move(to: NSPoint(x: rect.minX, y: rect.minY))
    border.line(to: NSPoint(x: rect.maxX, y: rect.minY))
    border.lineWidth = 1
    border.stroke()

    // Inner box (the classic grow box pattern)
    let inset: CGFloat = 3
    let innerRect = rect.insetBy(dx: inset, dy: inset)
    NSColor.black.setStroke()
    NSBezierPath.stroke(innerRect.insetBy(dx: 0.5, dy: 0.5))

    // Small inner-inner box
    let innerRect2 = NSRect(
      x: innerRect.minX + 3, y: innerRect.minY + 3,
      width: innerRect.width - 3, height: innerRect.height - 3
    )
    NSBezierPath.stroke(innerRect2.insetBy(dx: 0.5, dy: 0.5))
  }

  // MARK: - Classic Pixel Conversion

  /// Converts a mouse event location to classic pixel coordinates.
  private func classicPoint(from event: NSEvent) -> CGPoint {
    let pt = convert(event.locationInWindow, from: nil)
    return CGPoint(x: pt.x / scale, y: pt.y / scale)
  }

  // MARK: - Mouse Events

  override func mouseDown(with event: NSEvent) {
    let cp = classicPoint(from: event)

    // Check grow box first (it overlaps the content area)
    if growBoxRect.contains(cp) {
      dragMode = .resize
      dragStartClassic = cp
      dragStartSize = effectiveContentSize
      return
    }

    // Check title bar for move
    if titleBarRect.contains(cp) {
      dragMode = .move
      dragStartClassic = cp
      dragStartOrigin = windowOrigin
      return
    }

    // Forward to session if inside content area
    let cr = contentRect
    if cr.contains(cp) {
      let localX = Int(cp.x - cr.minX)
      let localY = Int(cp.y - cr.minY)
      session.mouseDown(x: localX, y: localY)
      currentImage = session.render()
      needsDisplay = true
    }
  }

  override func mouseDragged(with event: NSEvent) {
    let cp = classicPoint(from: event)
    let dx = cp.x - dragStartClassic.x
    let dy = cp.y - dragStartClassic.y

    switch dragMode {
    case .move:
      let raw = CGPoint(x: dragStartOrigin.x + dx, y: dragStartOrigin.y + dy)
      windowOrigin = clampedOrigin(raw)
      needsDisplay = true

    case .resize:
      let newWidth = max(Self.kMinWidth, dragStartSize.width + dx)
      let newHeight = max(Self.kMinHeight, dragStartSize.height + dy)
      localContentSize = CGSize(width: newWidth, height: newHeight)
      needsDisplay = true

    case .none:
      break
    }
  }

  override func mouseUp(with event: NSEvent) {
    if dragMode == .resize, let size = localContentSize {
      let w = Int(size.width)
      let h = Int(size.height)
      session.resize(width: w, height: h)
      currentImage = session.render()
      needsDisplay = true
      saveFrame()
    }

    if dragMode == .move {
      saveFrame()
    }

    if dragMode == .none {
      // Forward mouse-up to session if inside content area
      let cp = classicPoint(from: event)
      let cr = contentRect
      if cr.contains(cp) {
        let localX = Int(cp.x - cr.minX)
        let localY = Int(cp.y - cr.minY)
        session.mouseUp(x: localX, y: localY)
        currentImage = session.render()
        needsDisplay = true
      }
    }

    dragMode = .none
  }

  // MARK: - Keyboard Events

  override func keyDown(with event: NSEvent) {
    guard let chars = event.characters, let scalar = chars.unicodeScalars.first else { return }

    var modifiers: Int = 0
    if event.modifierFlags.contains(.command) { modifiers |= 256 }
    if event.modifierFlags.contains(.shift) { modifiers |= 512 }
    if event.modifierFlags.contains(.option) { modifiers |= 2048 }
    if event.modifierFlags.contains(.control) { modifiers |= 4096 }

    session.keyDown(charCode: Int(scalar.value), modifiers: modifiers)
    currentImage = session.render()
    needsDisplay = true
  }
}

// MARK: - SwiftUI Wrapper

/// SwiftUI wrapper for ``ClassicDeviceScreenNSView``.
///
/// Composites the Classic Mac desktop, menu bar, window chrome, and app
/// framebuffer into a single view at the given scale factor.
struct ClassicDeviceScreen: NSViewRepresentable {
  let session: ClassicPreviewSession
  let menus: [MenuDefinition]
  let windows: [WindowDefinition]
  let screenSize: ClassicScreenSize
  let scale: CGFloat
  /// Where SwiftUI asks for a snapshot of the screen (the screenshot button).
  var capture: PreviewScreenCapture?

  func makeNSView(context _: Context) -> ClassicDeviceScreenNSView {
    let view = ClassicDeviceScreenNSView(
      session: session,
      menus: menus,
      windows: windows,
      screenSize: screenSize,
      scale: scale
    )
    capture?.view = view
    return view
  }

  func updateNSView(_ nsView: ClassicDeviceScreenNSView, context _: Context) {
    capture?.view = nsView
    nsView.replaceSession(session)
    nsView.updateMenus(menus)
    nsView.updateWindows(windows)
    nsView.updateScale(scale)
    nsView.updateScreenSize(screenSize)
  }
}

/// Lets SwiftUI ask a ``ClassicDeviceScreen`` for a snapshot of its screen.
@MainActor
final class PreviewScreenCapture {
  weak var view: ClassicDeviceScreenNSView?

  func snapshot() -> CGImage? { view?.snapshot() }
}
