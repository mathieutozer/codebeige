// screenshots-backdrop <rrggbb>: a plain colour over the whole desktop, behind every app's windows,
// until it's killed. scripts/screenshots.py runs it while it captures: a Mac window's sidebar,
// toolbar and inspector are glass, and show a blur of whatever is behind the window. Over a photo
// wallpaper that is an uneven wash of its colours; over this it is the website's own desktop.
import AppKit

let hex = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "d6d6d6"
let value = UInt32(hex, radix: 16) ?? 0xd6d6d6
let colour = NSColor(
  srgbRed: CGFloat((value >> 16) & 255) / 255, green: CGFloat((value >> 8) & 255) / 255,
  blue: CGFloat(value & 255) / 255, alpha: 1)

let app = NSApplication.shared
app.setActivationPolicy(.accessory)   // no Dock icon, no menu bar, never the active app
var windows: [NSWindow] = []
for screen in NSScreen.screens {
  let window = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
  window.backgroundColor = colour
  window.isOpaque = true
  window.hasShadow = false
  window.ignoresMouseEvents = true
  // Just above the desktop's icons, so under every ordinary window.
  window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
  window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
  window.setFrame(screen.frame, display: true)
  window.orderFrontRegardless()
  windows.append(window)
}
app.run()
