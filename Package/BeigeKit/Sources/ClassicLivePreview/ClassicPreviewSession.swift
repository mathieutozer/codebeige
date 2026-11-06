import BeigeBrand
import AppKit
import CoreGraphics
import Foundation

/// Manages a live Classic Mac app preview session.
///
/// Loads `libclassicpreview.dylib` at runtime via `dlopen` and wraps the
/// C API (`cp_create`, `cp_render`, etc.) in a Swift-friendly interface.
/// The dylib is completely isolated — Retro68 headers never touch Swift.
public final class ClassicPreviewSession: @unchecked Sendable {
  /// Last error from a failed init, for UI display.
  public nonisolated(unsafe) static var lastError: String?

  private let handle: OpaquePointer
  private let dylib: UnsafeMutableRawPointer
  /// The private copy this session loaded (see `init`), removed on deinit.
  private let loadedCopy: URL?

  // Function pointers resolved via dlsym
  private let _destroy: @convention(c) (OpaquePointer) -> Void
  private let _render: @convention(c) (OpaquePointer) -> UnsafePointer<UInt8>?
  private let _getWidth: @convention(c) (OpaquePointer) -> Int32
  private let _getHeight: @convention(c) (OpaquePointer) -> Int32
  private let _mouseDown: @convention(c) (OpaquePointer, Int32, Int32) -> Void
  private let _mouseDragged: (@convention(c) (OpaquePointer, Int32, Int32) -> Void)?
  private let _mouseUp: @convention(c) (OpaquePointer, Int32, Int32) -> Void
  private let _keyDown: @convention(c) (OpaquePointer, Int32, Int32) -> Void
  private let _resize: @convention(c) (OpaquePointer, Int32, Int32) -> Void
  private let _needsDisplay: @convention(c) (OpaquePointer) -> Int32

  /// Creates a preview session by loading the dylib and calling `cp_create`.
  ///
  /// - Parameters:
  ///   - dylibPath: Path to `libclassicpreview.dylib`
  ///   - width: Initial framebuffer width
  ///   - height: Initial framebuffer height
  ///   - fontPath: Path to `ChicagoFLF.ttf`
  public init?(dylibPath: String, width: Int, height: Int, fontPath: String) {
    Self.lastError = nil

    // dlopen returns the already-loaded image for a path it has seen, so a
    // rebuilt dylib at the same path would never be picked up. Load each
    // build from its own copy instead.
    let copy = FileManager.default.temporaryDirectory
      .appendingPathComponent("codebeige-preview-\(UUID().uuidString).dylib")
    let loadPath: String
    if (try? FileManager.default.copyItem(at: URL(fileURLWithPath: dylibPath), to: copy)) != nil {
      loadPath = copy.path
      self.loadedCopy = copy
    } else {
      loadPath = dylibPath
      self.loadedCopy = nil
    }

    guard let lib = dlopen(loadPath, RTLD_NOW) else {
      let err = String(cString: dlerror())
      Self.lastError = "dlopen failed: \(err)"
      NSLog("ClassicPreviewSession: \(Self.lastError!)")
      if let loadedCopy { try? FileManager.default.removeItem(at: loadedCopy) }
      return nil
    }

    self.dylib = lib

    // Optional symbol (backward compatible with older dylibs)
    if let mouseDraggedFn = dlsym(lib, "cp_mouse_dragged") {
      self._mouseDragged = unsafeBitCast(
        mouseDraggedFn, to: (@convention(c) (OpaquePointer, Int32, Int32) -> Void).self)
    } else {
      self._mouseDragged = nil
    }

    // Resolve all cp_* symbols
    guard
      let createFn = dlsym(lib, "cp_create"),
      let destroyFn = dlsym(lib, "cp_destroy"),
      let renderFn = dlsym(lib, "cp_render"),
      let getWidthFn = dlsym(lib, "cp_get_width"),
      let getHeightFn = dlsym(lib, "cp_get_height"),
      let mouseDownFn = dlsym(lib, "cp_mouse_down"),
      let mouseUpFn = dlsym(lib, "cp_mouse_up"),
      let keyDownFn = dlsym(lib, "cp_key_down"),
      let resizeFn = dlsym(lib, "cp_resize"),
      let needsDisplayFn = dlsym(lib, "cp_needs_display")
    else {
      Self.lastError = "dlsym failed: could not find cp_* symbols in dylib"
      NSLog("ClassicPreviewSession: \(Self.lastError!)")
      dlclose(lib)
      if let loadedCopy { try? FileManager.default.removeItem(at: loadedCopy) }
      return nil
    }

    self._destroy = unsafeBitCast(destroyFn, to: (@convention(c) (OpaquePointer) -> Void).self)
    self._render = unsafeBitCast(
      renderFn, to: (@convention(c) (OpaquePointer) -> UnsafePointer<UInt8>?).self)
    self._getWidth = unsafeBitCast(
      getWidthFn, to: (@convention(c) (OpaquePointer) -> Int32).self)
    self._getHeight = unsafeBitCast(
      getHeightFn, to: (@convention(c) (OpaquePointer) -> Int32).self)
    self._mouseDown = unsafeBitCast(
      mouseDownFn, to: (@convention(c) (OpaquePointer, Int32, Int32) -> Void).self)
    self._mouseUp = unsafeBitCast(
      mouseUpFn, to: (@convention(c) (OpaquePointer, Int32, Int32) -> Void).self)
    self._keyDown = unsafeBitCast(
      keyDownFn, to: (@convention(c) (OpaquePointer, Int32, Int32) -> Void).self)
    self._resize = unsafeBitCast(
      resizeFn, to: (@convention(c) (OpaquePointer, Int32, Int32) -> Void).self)
    self._needsDisplay = unsafeBitCast(
      needsDisplayFn, to: (@convention(c) (OpaquePointer) -> Int32).self)

    // The Mac's own fonts, where Code Beige has copied them from the system disk
    // (scripts/extract-mac-fonts.py): the preview then draws text as the Mac
    // does. Older previews don't have the call.
    let macFonts = AppFolders.workspace.appendingPathComponent("fonts/Mac Fonts.rsrc").path
    if FileManager.default.fileExists(atPath: macFonts), let setFonts = dlsym(lib, "cp_set_mac_fonts") {
      typealias SetFontsFn = @convention(c) (UnsafePointer<CChar>) -> Int32
      _ = macFonts.withCString { unsafeBitCast(setFonts, to: SetFontsFn.self)($0) }
    }

    // Create the session
    typealias CreateFn = @convention(c) (Int32, Int32, UnsafePointer<CChar>) -> OpaquePointer?
    let create = unsafeBitCast(createFn, to: CreateFn.self)

    guard let sessionHandle = fontPath.withCString({ create(Int32(width), Int32(height), $0) })
    else {
      NSLog("ClassicPreviewSession: cp_create returned NULL")
      dlclose(lib)
      if let loadedCopy { try? FileManager.default.removeItem(at: loadedCopy) }
      return nil
    }

    self.handle = sessionHandle
  }

  deinit {
    _destroy(handle)
    dlclose(dylib)
    if let loadedCopy { try? FileManager.default.removeItem(at: loadedCopy) }
  }

  /// Render the current state and return a CGImage.
  ///
  /// The image uses the FrameBuffer's RGBA pixel data directly via
  /// `CGContext` — no memcpy needed.
  public func render() -> CGImage? {
    guard let pixelPtr = _render(handle) else { return nil }

    let w = Int(_getWidth(handle))
    let h = Int(_getHeight(handle))
    guard w > 0, h > 0 else { return nil }

    let bytesPerRow = w * 4
    guard
      let ctx = CGContext(
        data: UnsafeMutableRawPointer(mutating: pixelPtr),
        width: w,
        height: h,
        bitsPerComponent: 8,
        bytesPerRow: bytesPerRow,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
      )
    else { return nil }

    return ctx.makeImage()
  }

  /// Width of the framebuffer in pixels.
  public var width: Int { Int(_getWidth(handle)) }

  /// Height of the framebuffer in pixels.
  public var height: Int { Int(_getHeight(handle)) }

  /// Send a mouse-down event at the given framebuffer coordinates.
  public func mouseDown(x: Int, y: Int) {
    _mouseDown(handle, Int32(x), Int32(y))
  }

  /// Send a mouse-dragged event at the given framebuffer coordinates.
  public func mouseDragged(x: Int, y: Int) {
    _mouseDragged?(handle, Int32(x), Int32(y))
  }

  /// Send a mouse-up event at the given framebuffer coordinates.
  public func mouseUp(x: Int, y: Int) {
    _mouseUp(handle, Int32(x), Int32(y))
  }

  /// Send a key-down event.
  ///
  /// - Parameters:
  ///   - charCode: ASCII character code
  ///   - modifiers: Classic Mac modifier bitmask (cmdKey=256, shiftKey=512, etc.)
  public func keyDown(charCode: Int, modifiers: Int = 0) {
    _keyDown(handle, Int32(charCode), Int32(modifiers))
  }

  /// Resize the framebuffer. Triggers re-layout on next render.
  public func resize(width: Int, height: Int) {
    _resize(handle, Int32(width), Int32(height))
  }

  /// Whether the display needs updating (state changed since last render).
  public var needsDisplay: Bool {
    _needsDisplay(handle) != 0
  }
}
