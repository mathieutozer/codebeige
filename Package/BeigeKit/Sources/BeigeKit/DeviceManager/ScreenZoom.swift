import SwiftUI

/// How big a Mac's screen is drawn in the Devices window: fitted to the
/// window, or a whole number of points per Classic pixel, so pixels stay
/// square and sharp for checking work pixel by pixel. Remembered per device;
/// 0 means fit. Bigger than the window, the screen scrolls, so two fingers
/// on the trackpad pan around it.
enum ScreenZoom {
  static let levels = [1, 2, 3, 4, 6, 8]

  static func key(_ id: String) -> String { "CodeBeige.screenZoom-\(id)" }

  /// The room left around a screen in a device's stage: Fit stays inside
  /// it, clear of the status bar. Zoomed in, the screen scrolls across the
  /// whole stage, with these as margins so every edge can still be reached.
  static let stageInsets = EdgeInsets(top: 44, leading: 24, bottom: 94, trailing: 24)

  static func inset(_ size: CGSize) -> CGSize {
    CGSize(
      width: max(1, size.width - stageInsets.leading - stageInsets.trailing),
      height: max(1, size.height - stageInsets.top - stageInsets.bottom))
  }

  /// Fit: the largest whole-number scale that fits, or a fraction below 1
  /// for a screen bigger than the window.
  static func fitScale(_ size: CGSize, in available: CGSize) -> CGFloat {
    guard size.width > 0, size.height > 0 else { return 1 }
    let ratio = min(available.width / size.width, available.height / size.height)
    return ratio >= 1 ? floor(ratio) : ratio
  }

  static func scale(zoom: Int, fit: CGFloat) -> CGFloat {
    zoom == 0 ? fit : CGFloat(zoom)
  }

  static func zoomedIn(from zoom: Int, fit: CGFloat) -> Int {
    let current = scale(zoom: zoom, fit: fit)
    return levels.first { CGFloat($0) > current } ?? levels.last!
  }

  /// Back to fit once the next step down would be no bigger than fit.
  static func zoomedOut(from zoom: Int, fit: CGFloat) -> Int {
    guard zoom != 0, let next = levels.last(where: { $0 < zoom }) else { return 0 }
    return CGFloat(next) <= fit ? 0 : next
  }
}

/// Each device's zoom, shared by its screen and its zoom menu and saved in
/// UserDefaults. One observable store rather than an @AppStorage in each
/// view: separate @AppStorage views didn't see each other's changes.
@MainActor @Observable
final class ScreenZoomStore {
  static let shared = ScreenZoomStore()
  private var zooms: [String: Int] = [:]

  func zoom(for id: String) -> Int {
    zooms[id] ?? UserDefaults.standard.integer(forKey: ScreenZoom.key(id))
  }

  func setZoom(_ zoom: Int, for id: String) {
    zooms[id] = zoom
    UserDefaults.standard.set(zoom, forKey: ScreenZoom.key(id))
  }

  func binding(for id: String) -> Binding<Int> {
    Binding(get: { self.zoom(for: id) }, set: { self.setZoom($0, for: id) })
  }
}

/// The zoom menu for a device's status bar.
struct ScreenZoomMenu: View {
  let deviceID: String
  private var store: ScreenZoomStore { .shared }

  var body: some View {
    let zoom = store.zoom(for: deviceID)
    Menu {
      Toggle("Fit to Window", isOn: Binding(get: { zoom == 0 }, set: { _ in store.setZoom(0, for: deviceID) }))
      Divider()
      ForEach(ScreenZoom.levels, id: \.self) { level in
        Toggle("\(level)×", isOn: Binding(get: { zoom == level }, set: { _ in store.setZoom(level, for: deviceID) }))
      }
      Divider()
      Text("⌘+ and ⌘− zoom, ⌘0 fits. Pinch works too; scroll with two fingers to pan.")
    } label: {
      Label(zoom == 0 ? "Fit" : "\(zoom)×", systemImage: "plus.magnifyingglass")
        .labelStyle(.titleAndIcon)
    }
    .menuStyle(.borderlessButton)
    .fixedSize()
    .help("Zoom the screen to check it pixel by pixel")
  }
}

/// ⌘+, ⌘− and ⌘0, and pinching, for a zoomable screen. It needs the fit
/// scale to step from Fit to the next size up.
struct ScreenZoomControls: ViewModifier {
  @Binding var zoom: Int
  let fit: CGFloat

  func body(content: Content) -> some View {
    content
      .background {
        // Invisible buttons, for their keyboard shortcuts.
        Group {
          Button("Zoom In") { zoom = ScreenZoom.zoomedIn(from: zoom, fit: fit) }
            .keyboardShortcut("=", modifiers: .command)
          Button("Zoom In") { zoom = ScreenZoom.zoomedIn(from: zoom, fit: fit) }
            .keyboardShortcut("+", modifiers: .command)
          Button("Zoom Out") { zoom = ScreenZoom.zoomedOut(from: zoom, fit: fit) }
            .keyboardShortcut("-", modifiers: .command)
          Button("Fit") { zoom = 0 }
            .keyboardShortcut("0", modifiers: .command)
        }
        .opacity(0)
        .accessibilityHidden(true)
      }
      .simultaneousGesture(
        MagnifyGesture().onEnded { value in
          if value.magnification > 1.15 {
            zoom = ScreenZoom.zoomedIn(from: zoom, fit: fit)
          } else if value.magnification < 0.87 {
            zoom = ScreenZoom.zoomedOut(from: zoom, fit: fit)
          }
        }
      )
  }
}
