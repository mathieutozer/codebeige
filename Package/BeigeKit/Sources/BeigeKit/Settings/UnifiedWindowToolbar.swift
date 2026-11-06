import AppKit
import SwiftUI

extension View {
  /// One title bar row, as in System Settings: the window's toolbar uses the unified style.
  public func unifiedWindowToolbar() -> some View {
    background(UnifiedWindowToolbar())
  }

  /// Keeps the title bar's height steady while pages push and pop: a pane's root has no
  /// toolbar items of its own.
  public func keepsWindowToolbar() -> some View {
    toolbar { WindowToolbarKeeper() }
  }
}

private struct WindowToolbarKeeper: ToolbarContent {
  var body: some ToolbarContent {
    ToolbarItem(placement: .navigation) {
      Color.clear.frame(width: 1, height: 1).accessibilityHidden(true)
    }
    .sharedBackgroundVisibility(.hidden)
  }
}

private struct UnifiedWindowToolbar: NSViewRepresentable {
  func makeNSView(context: Context) -> WindowObserver { WindowObserver() }
  func updateNSView(_ view: WindowObserver, context: Context) { view.applyStyle() }

  final class WindowObserver: NSView {
    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      applyStyle()
    }

    func applyStyle() {
      guard let window, window.toolbarStyle != .unified else { return }
      window.toolbarStyle = .unified
    }
  }
}
