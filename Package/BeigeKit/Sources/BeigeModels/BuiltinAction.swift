import Foundation

/// Reserved action ids the C++ generator resolves without an ActionDefinition.
///
/// A document references these by id — on a view's `actionId` or a menu
/// item's — and the generated wiring uses the Classic SDK's built-in
/// behaviors, so a fresh project's File > Quit works before any C++ exists.
/// The generator checks these before looking up the project's actions, and
/// the lint rules treat them as wired. The set is deliberately tiny; more
/// built-ins are a follow-up.
public enum BuiltinAction: String, CaseIterable, Sendable {
  /// Ends the app's event loop and exits, as File > Quit would.
  case quit
  /// Closes the window that shows the view, as its close box would.
  case closeWindow

  /// Whether an action id names a built-in rather than a project action.
  public static func isBuiltin(_ actionId: String?) -> Bool {
    actionId.flatMap(BuiltinAction.init(rawValue:)) != nil
  }

  /// The name the Store shows.
  public var displayName: String {
    switch self {
    case .quit: "Quit"
    case .closeWindow: "Close Window"
    }
  }

  /// One-line description for editors and documentation.
  public var description: String {
    switch self {
    case .quit: "Quit the app"
    case .closeWindow: "Close the view's window"
    }
  }

  /// The callback body for a view callback, where `v` is the raw view
  /// pointer in scope. The closeWindow body needs it, so the generator
  /// captures `v` only for that one.
  public var viewCallbackBody: String {
    switch self {
    case .quit:
      "ClassicUI::quit();"
    case .closeWindow:
      "if (auto* win = ClassicWindow::lookup(windowForView(v))) win->close();"
    }
  }

  /// The callback body for a menu bar callback, where no view is in scope:
  /// the front window is the one being closed.
  public var menuCallbackBody: String {
    switch self {
    case .quit:
      "ClassicUI::quit();"
    case .closeWindow:
      "if (auto* win = ClassicWindow::lookup(GetFrontWindow())) win->close();"
    }
  }
}
