import Foundation

/// Workspace Setup's window, which lives in the app target: the setup_window tool reads and
/// drives it through this, so an agent can check the Mac system step the way a person uses it.
@MainActor public protocol SetupWindowDriving: AnyObject {
  var setupState: [String: Any] { get }
  /// Does `action` with `arguments` and says what happened; throws if it can't.
  func setupPerform(_ action: String, arguments: [String: Any]) throws -> String
}

@MainActor public enum SetupWindowHook {
  /// Set by the app at launch; nil in builds without Workspace Setup.
  public static var driver: (@MainActor () -> SetupWindowDriving)?
}

extension MCPServer {
  var setupTools: [MCPTool] {
    [
      MCPTool(
        name: "setup_window",
        description: """
          Workspace Setup, driven as a person would. action "state" reports the page, the ROM and \
          disk with what their checks found, Macintosh HD's size, and Install Now's progress or \
          error. "open" shows the window (on `page` if given); "page" goes to welcome, system, \
          prompt, check, ready, sdk or updates; "set" chooses `rom` and/or `disk` (absolute paths, \
          checked as if dropped) and/or `disk_size` (250, 500, 1024 or 2048 MB); "install-now" \
          presses Install Now (`replace`: true to move an existing machine aside, as its \
          confirmation would) and returns at once: poll "state"; "continue" and "skip" press the \
          Mac system page's buttons; "refresh" checks the workspace again. Every action returns \
          the state afterwards. app_windows' list gives the window's number for a screenshot.
          """,
        properties: [
          "action": Schema.string("What to do.", enum: ["state", "open", "page", "set", "install-now", "continue", "skip", "refresh"]),
          "page": Schema.string("For open and page.", enum: ["welcome", "system", "prompt", "check", "ready", "sdk", "updates"]),
          "rom": Schema.string("For set: a ROM file's absolute path."),
          "disk": Schema.string("For set: a disk image's absolute path (a startup disk or an installer)."),
          "disk_size": Schema.integer("For set: Macintosh HD's size in MB, for an installer."),
          "replace": Schema.boolean("For install-now: move the workspace's existing machine aside first."),
        ],
        required: ["action"]
      ) { arguments in
        guard let driver = SetupWindowHook.driver?() else { throw MCPError("Workspace Setup isn't in this build.") }
        let action = try arguments.requireString("action")
        var result: [String: Any] = [:]
        if action != "state" {
          do { result["result"] = try driver.setupPerform(action, arguments: arguments.values) }
          catch { throw MCPError(error.localizedDescription) }
        }
        result["state"] = driver.setupState
        return .json(result)
      },
    ]
  }
}
