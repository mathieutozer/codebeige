import AppKit

/// Where a window goes: centred in the screen's visible area at the size asked for, or shrunk to
/// fit with its shape kept (so a golden-ratio window stays golden on a small screen).
enum WindowLayout {
  static let goldenRatio = (1 + 5.0.squareRoot()) / 2

  static func goldenHeight(forWidth width: Double) -> Double { (width / goldenRatio).rounded() }

  static func centered(width: Double, height: Double, in visible: CGRect) -> CGRect {
    let scale = min(1, visible.width / width, visible.height / height)
    let size = CGSize(width: (width * scale).rounded(), height: (height * scale).rounded())
    return CGRect(
      x: visible.minX + ((visible.width - size.width) / 2).rounded(.down),
      y: visible.minY + ((visible.height - size.height) / 2).rounded(.down),
      width: size.width, height: size.height)
  }
}

extension MCPServer {
  /// For screenshots and demos (scripts/screenshots.py): list the app's windows, open one, put one
  /// at an exact size, and switch the app between light and dark.
  var windowTools: [MCPTool] {
    [
      MCPTool(
        name: "app_windows",
        description: """
          \(AppBrand.name)'s own windows, for screenshots. action "list" returns each visible window's \
          number (for `screencapture -l`), title, id (document, preview, or a SwiftUI window's scene id \
          like devices) and frame. "open" opens devices, projects, samples \
          (Projects on its Samples section), icon-library or preview (the project's Preview window). \
          "frame" sizes a window (by title, or the frontmost) to width × height points, centred, and \
          brings it front; height defaults to the golden ratio. "appearance" sets light, dark or \
          system. "run-query" runs the GraphQL editor's operation, as its Run Query button does.
          """,
        properties: [
          "action": Schema.string("What to do.", enum: ["list", "open", "frame", "appearance", "run-query"]),
          "window": Schema.string("For open: devices, projects, samples, icon-library or preview. For frame: a window's id, or part of its title (default: the frontmost window)."),
          "width": Schema.integer("For frame: the width in points."),
          "height": Schema.integer("For frame: the height in points (default: width ÷ the golden ratio)."),
          "appearance": Schema.string("For appearance.", enum: ["light", "dark", "system"]),
        ],
        required: ["action"]
      ) { arguments in
        switch try arguments.requireString("action") {
        case "list":
          return .json(["windows": Self.visibleWindows().map(Self.describe)])

        case "open":
          let name = try arguments.requireString("window")
          if name == "preview" {
            try self.store(for: arguments).send(.previewButtonTapped)
          } else {
            let titles = ["devices": "Devices & Emulators", "projects": "Projects", "samples": "Projects", "icon-library": "Icon Library"]
            guard let title = titles[name] else { throw MCPError("No window called \(name): devices, projects, samples, icon-library or preview.") }
            guard AppMenu.perform(title: title) else { throw MCPError("The \(title) menu item isn't there.") }
            // After the menu item, which opens Projects on Recent.
            if name == "samples" { ProjectsModel.shared.section = .samples(.all) }
          }
          NSApp.activate()
          return .text("Opened \(name).")

        case "frame":
          let width = try arguments.requireInt("width")
          let height = arguments.int("height") ?? Int(WindowLayout.goldenHeight(forWidth: Double(width)))
          let windows = Self.visibleWindows()
          let window: NSWindow?
          if let title = arguments.string("window"), !title.isEmpty {
            // An exact id or title first: "Star Wars" is the document, not "Star Wars Preview".
            window = windows.first { Self.id(of: $0) == title || $0.title == title }
              ?? windows.first { $0.title.localizedCaseInsensitiveContains(title) }
          } else {
            window = NSApp.keyWindow ?? windows.first
          }
          guard let window, let screen = window.screen ?? NSScreen.main else { throw MCPError("No such window is open.") }
          window.setFrame(WindowLayout.centered(width: Double(width), height: Double(height), in: screen.visibleFrame), display: true)
          window.makeKeyAndOrderFront(nil)
          NSApp.activate()
          return .json(Self.describe(window))

        case "appearance":
          switch try arguments.requireString("appearance") {
          case "light": NSApp.appearance = NSAppearance(named: .aqua)
          case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
          default: NSApp.appearance = nil
          }
          return .text("Appearance set.")

        case "run-query":
          try self.store(for: arguments).send(.graphqlEditor(.runQueryTapped))
          return .text("Running the query.")

        case let action:
          throw MCPError("Unknown action \(action): list, open, frame, appearance or run-query.")
        }
      },
    ]
  }

  private static func visibleWindows() -> [NSWindow] {
    NSApp.orderedWindows.filter { $0.isVisible && (!$0.title.isEmpty || !id(of: $0).isEmpty) }
  }

  /// "document" for a project's window; "preview" for its Preview window; a SwiftUI window's
  /// scene id ("devices" for Window(…, id: "devices")) without the suffix SwiftUI adds; else empty.
  private static func id(of window: NSWindow) -> String {
    if window.windowController?.document != nil { return "document" }
    let raw = window.identifier?.rawValue ?? ""
    return raw.components(separatedBy: "-AppWindow-").first ?? raw
  }

  private static func describe(_ window: NSWindow) -> [String: Any] {
    let f = window.frame
    return [
      "number": window.windowNumber, "title": window.title, "id": id(of: window), "key": window.isKeyWindow,
      "frame": [Int(f.minX), Int(f.minY), Int(f.width), Int(f.height)],
    ]
  }
}
