import AppKit
import CoreText

/// Centralized provider for Classic Mac fonts used by all renderers.
///
/// Loads the bundled ChicagoFLF font (a Public Domain recreation of the
/// original Macintosh system font) and vends `NSFont` instances for use
/// in ``ClassicViewRenderer``, ``ClassicWindowRenderer``, and
/// ``ClassicMenuBarView``.
public enum ClassicFontProvider {

  /// PostScript name of the bundled Chicago font.
  private static let chicagoFontName = "ChicagoFLF"

  private static let registrationLock = NSLock()
  nonisolated(unsafe) private static var isRegistered = false

  /// Registers the bundled Classic Mac fonts with Core Text.
  ///
  /// Safe to call multiple times — registration only happens once.
  /// Call this early in app startup (e.g. in `App.init()`).
  public static func registerFonts() {
    registrationLock.lock()
    defer { registrationLock.unlock() }
    guard !isRegistered else { return }
    isRegistered = true

    guard
      let url = Bundle.module.url(
        forResource: "ChicagoFLF", withExtension: "ttf"
      )
    else { return }

    var error: Unmanaged<CFError>?
    CTFontManagerRegisterFontsForURL(url as CFURL, .process, &error)
  }

  /// The Classic Mac system font (Chicago) at the given size.
  public static func systemFont(ofSize size: CGFloat) -> NSFont {
    registerFonts()
    return NSFont(name: chicagoFontName, size: size)
      ?? NSFont.systemFont(ofSize: size)
  }

  /// Geneva, the Classic Mac's application font, for text under 12 points.
  /// macOS still ships it.
  public static func geneva(ofSize size: CGFloat, bold: Bool = false) -> NSFont {
    let base = NSFont(name: "Geneva", size: size) ?? NSFont.systemFont(ofSize: size)
    return bold ? NSFontManager.shared.convert(base, toHaveTrait: .boldFontMask) : base
  }

  /// Bold variant of the Classic Mac system font.
  ///
  /// ChicagoFLF is a single-weight font, so this applies a synthetic
  /// bold trait via the font manager.
  public static func boldSystemFont(ofSize size: CGFloat) -> NSFont {
    registerFonts()
    let base =
      NSFont(name: chicagoFontName, size: size)
      ?? NSFont.boldSystemFont(ofSize: size)
    return NSFontManager.shared.convert(base, toHaveTrait: .boldFontMask)
  }
}
