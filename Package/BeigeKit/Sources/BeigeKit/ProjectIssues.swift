import AppKit
import BeigeModels
import Foundation
import Synchronization

/// A problem with the project: from the last build (compiler, Rez, CMake,
/// linker) or found by checking the document itself.
public struct ProjectIssue: Identifiable, Equatable, Sendable {
  public enum Severity: String, Sendable {
    case error, warning
  }

  public enum Target: Equatable, Sendable {
    /// Something in the document to select in the editor.
    case document(DocumentSelection)
    /// A source file, at a line when the diagnostic gave one.
    case source(path: String, line: Int?, column: Int?)
    /// Workspace Setup's Updates page: an out-of-date tool.
    case workspaceSetup
    /// A device in the Devices window, by ID.
    case device(id: String)
    case none
  }

  public let severity: Severity
  public let message: String
  /// The navigator group: a source file name, "App", "Menu Bar", a window title…
  public let group: String
  public let groupSymbol: String
  /// What the issue is about within its group, e.g. "OK Button" or "line 12".
  public let detail: String?
  public let target: Target

  public var id: String { "\(severity.rawValue)|\(group)|\(detail ?? "")|\(message)" }
}

public enum NavigatorTab: String, CaseIterable, Sendable {
  case project, issues
}

extension BeigeFeature.State {
  public var issues: [ProjectIssue] { workspaceIssues + buildIssues + documentIssues }

  var issueCounts: BuildIssueCounts {
    let all = issues
    return BuildIssueCounts(
      errors: all.filter { $0.severity == .error }.count,
      warnings: all.filter { $0.severity == .warning }.count
    )
  }

  // MARK: - Build log

  /// Diagnostics from the last build log, one per distinct problem.
  var buildIssues: [ProjectIssue] {
    var issues: [ProjectIssue] = []
    var seen = Set<String>()
    func add(_ issue: ProjectIssue) {
      if seen.insert(issue.id).inserted { issues.append(issue) }
    }

    let lines = buildLogLines
    for (index, line) in lines.enumerated() {
      if let match = line.firstMatch(of: compilerDiagnostic) {
        let path = String(match.1)
        // Warnings from SDK and toolchain headers can't be fixed in the project.
        if match.4 == "warning", let folder = documentDirURL?.path, path.hasPrefix("/"),
          !path.hasPrefix(folder), !path.hasPrefix("/private" + folder)
        {
          continue
        }
        let lineNumber = Int(match.2)
        let column = match.3.flatMap { Int($0) }
        add(
          sourceIssue(
            severity: match.4 == "warning" ? .warning : .error,
            message: String(match.5), path: path, line: lineNumber, column: column
          )
        )
      } else if line.contains("undefined reference to") {
        let message = line.components(separatedBy: ": ").last ?? line
        let path = line.firstMatch(of: /^(.+?):\(/).map { String($0.1) }
        add(
          path.map { sourceIssue(severity: .error, message: message, path: $0, line: nil, column: nil) }
            ?? ProjectIssue(
              severity: .error, message: message, group: "Linker", groupSymbol: "link",
              detail: nil, target: .none
            )
        )
      } else if let match = line.firstMatch(of: /### Rez - (Error|Warning): ?(.*)/) {
        // MPW-style Rez errors name the file and line on a following line.
        let location = lines[(index + 1)..<min(index + 4, lines.count)]
          .lazy.compactMap { $0.firstMatch(of: /File "(.+)"; Line (\d+)/) }.first
        let message = String(match.2).isEmpty ? "Rez \(match.1.lowercased())" : String(match.2)
        let severity: ProjectIssue.Severity = match.1 == "Warning" ? .warning : .error
        add(
          location.map { sourceIssue(severity: severity, message: message, path: String($0.1), line: Int($0.2), column: nil) }
            ?? ProjectIssue(
              severity: severity, message: message, group: "Resources", groupSymbol: "doc.text",
              detail: nil, target: .none
            )
        )
      } else if let match = line.firstMatch(of: /CMake Error at (.+?):(\d+)/) {
        // The explanation follows on indented lines.
        let message = lines[(index + 1)..<min(index + 6, lines.count)]
          .map { $0.trimmingCharacters(in: .whitespaces) }
          .first { !$0.isEmpty } ?? "CMake error"
        add(sourceIssue(severity: .error, message: message, path: String(match.1), line: Int(match.2), column: nil))
      } else if let match = line.firstMatch(of: /^68k binary: \[(ERROR|WARNING)\] (.+)$/),
        // Retro68 always builds one large segment; nothing to act on.
        !match.2.contains("single segment")
      {
        add(
          ProjectIssue(
            severity: match.1 == "ERROR" ? .error : .warning, message: String(match.2),
            group: "68k Binary", groupSymbol: "cpu", detail: nil, target: .none
          )
        )
      } else if line.hasPrefix("This project needs Classic SDK ") || line.hasPrefix("The document's \"sdk\" is ") {
        // project.py found no installed SDK for the document's pin; the line says how to fix it.
        add(
          ProjectIssue(
            severity: .error, message: line, group: "Classic SDK", groupSymbol: "shippingbox", detail: nil,
            target: .none
          )
        )
      } else if line.hasPrefix("CMake Error:") {
        add(
          ProjectIssue(
            severity: .error, message: String(line.dropFirst("CMake Error:".count)).trimmingCharacters(in: .whitespaces),
            group: "CMake", groupSymbol: "gearshape", detail: nil, target: .none
          )
        )
      }
    }
    return issues
  }

  private func sourceIssue(severity: ProjectIssue.Severity, message: String, path: String, line: Int?, column: Int?)
    -> ProjectIssue
  {
    let absolute = path.hasPrefix("/") ? path : documentDirURL?.appendingPathComponent(path).path ?? path
    return ProjectIssue(
      severity: severity, message: message,
      group: (path as NSString).lastPathComponent, groupSymbol: symbol(forSourcePath: path),
      detail: line.map { "line \($0)" }, target: .source(path: absolute, line: line, column: column)
    )
  }

  private func symbol(forSourcePath path: String) -> String {
    switch (path as NSString).pathExtension {
    case "r": "doc.text"
    case "txt", "cmake": "gearshape"
    default: "chevron.left.forwardslash.chevron.right"
    }
  }

  // MARK: - Document checks

  /// Problems visible from the document alone, before building.
  var documentIssues: [ProjectIssue] {
    var issues: [ProjectIssue] = []
    let actionIDs = Set(actions.map(\.id))

    // App
    func app(_ severity: ProjectIssue.Severity, _ message: String) {
      issues.append(
        ProjectIssue(severity: severity, message: message, group: "App", groupSymbol: "app", detail: nil, target: .document(.app))
      )
    }
    if appInfo.creator.count != 4 {
      app(.error, "Creator code '\(appInfo.creator)' must be exactly 4 characters")
    } else if appInfo.creator == "????" {
      app(.warning, "Creator code '????' isn't registered; pick 4 characters of your own")
    }

    // Menus
    let menus = Array(menuEditor.menus)
    func menuIssue(_ severity: ProjectIssue.Severity, _ message: String, _ detail: String?, _ selection: DocumentSelection) {
      issues.append(
        ProjectIssue(
          severity: severity, message: message, group: "Menu Bar", groupSymbol: "menubar.rectangle",
          detail: detail, target: .document(selection)
        )
      )
    }
    if let first = menus.first {
      if first.menuType != .apple {
        menuIssue(.warning, "The first menu should be the Apple menu", first.title, .menu(id: first.id))
      } else if !first.items.contains(where: { $0.title.hasPrefix("About") }) {
        menuIssue(.warning, "Apple menu has no About item", "Apple", .menu(id: first.id))
      }
    }
    // Menu item actions aren't checked: they name callbacks main.cpp
    // registers with the menu bar at run time, which the document can't see.
    var shortcuts: [String: [String]] = [:]
    for menu in menus {
      for item in menu.items where !item.isSeparator {
        if let shortcut = item.shortcut?.uppercased(), !shortcut.isEmpty {
          shortcuts[shortcut, default: []].append(item.title)
        }
      }
    }
    for (shortcut, titles) in shortcuts.sorted(by: { $0.key < $1.key }) where titles.count > 1 {
      menuIssue(.warning, "⌘\(shortcut) is used by \(titles.joined(separator: " and "))", nil, .menuBar)
    }

    let sourceStrings = documentDirURL.map(SourceStrings.literals(in:)) ?? []

    // Windows
    // Every window view, for the duplicate-id checks below.
    var allWindowViews: [ViewDefinition] = []
    for window in windows {
      let group = window.title.isEmpty ? "Untitled Window" : window.title
      func windowIssue(_ severity: ProjectIssue.Severity, _ message: String, _ detail: String?, _ selection: DocumentSelection) {
        issues.append(
          ProjectIssue(
            severity: severity, message: message, group: group, groupSymbol: "macwindow",
            detail: detail, target: .document(selection)
          )
        )
      }
      if window.views.isEmpty {
        windowIssue(.warning, "Window has no views", nil, .window(id: window.id))
      }
      func check(_ views: [ViewDefinition]) {
        for view in views {
          allWindowViews.append(view)
          let selection = DocumentSelection.view(windowId: window.id, viewId: view.id)
          // An ID that isn't in the document may still be used from C++ (for
          // example to find the view by its action ID), so only flag it when
          // the project's sources don't mention it either. An action ID that
          // just repeats the view's own ID is a tag, not a reference. The
          // built-ins (quit, closeWindow) resolve without an ActionDefinition.
          if let action = view.actionId, !action.isEmpty, action != view.id,
            !BuiltinAction.isBuiltin(action), !actionIDs.contains(action), !sourceStrings.contains(action)
          {
            windowIssue(.error, "Action '\(action)' isn't defined", view.name, selection)
          }
          // The generated wiring matches binding ids case-insensitively.
          if let binding = view.bindingId, !binding.isEmpty,
            !bindings.contains(where: { $0.id.caseInsensitiveCompare(binding) == .orderedSame }),
            !sourceStrings.contains(binding)
          {
            windowIssue(.error, "Binding '\(binding)' isn't defined", view.name, selection)
          }
          // A bound, editable control reports its edits only when its
          // binding names a change action; otherwise the state can't see
          // what the user types.
          if let bindingId = view.bindingId,
            let binding = bindings.first(where: { $0.id.caseInsensitiveCompare(bindingId) == .orderedSame }),
            binding.changeActionId == nil, editableBinding(view, binding)
          {
            windowIssue(.warning, "Edits never reach the state: the binding has no change action", view.name, selection)
          }
          // A checkbox's click and a text editor's edits are its one event;
          // once the binding sends a change action, its Sends never fires.
          if let action = view.actionId, !action.isEmpty,
            view.type == .checkbox || view.type == .textEditor,
            let bindingId = view.bindingId,
            let change = bindings.first(where: { $0.id.caseInsensitiveCompare(bindingId) == .orderedSame })?
              .changeActionId, !change.isEmpty
          {
            let event = view.type == .checkbox ? "its click already sends" : "its edits already send"
            windowIssue(.warning, "Sends never fires: \(event) '\(change)'", view.name, selection)
          }
          // The wiring finds a connected view by its name, as the Mac reads
          // it: Mac OS Roman.
          if !(view.actionId ?? "").isEmpty || !(view.bindingId ?? "").isEmpty {
            if view.name.isEmpty {
              windowIssue(.error, "A connected view has no name", view.type.displayName, selection)
            } else if view.name.data(using: .macOSRoman) == nil {
              windowIssue(.error, "View name '\(view.name)' can't be written in Mac OS Roman", nil, selection)
            }
          }
          if view.type == .button, (view.properties.title ?? "").isEmpty {
            windowIssue(.warning, "Button has no title", view.name, selection)
          }
          check(view.children)
        }
      }
      check(window.views)
    }

    // Bindings and actions: what the document declares on the C++ side.
    for binding in bindings {
      guard let change = binding.changeActionId, !change.isEmpty,
        !actions.contains(where: { $0.id == change })
      else { continue }
      issues.append(
        ProjectIssue(
          severity: .error,
          message: "Change action '\(change)' isn't defined",
          group: "Bindings", groupSymbol: "arrow.left.arrow.right", detail: binding.id,
          target: .document(.app)
        )
      )
    }
    // The generated wiring finds a connected view by its name, across every
    // window, so a connected view's name must be the only one of its kind:
    // the lookup would find whichever comes first. Several views may send
    // the same action or show the same binding.
    var viewsByName: [String: [ViewDefinition]] = [:]
    for view in allWindowViews { viewsByName[view.name, default: []].append(view) }
    for (name, views) in viewsByName.sorted(by: { $0.key < $1.key }) where views.count > 1 {
      let connected = views.contains { !($0.actionId ?? "").isEmpty || !($0.bindingId ?? "").isEmpty }
      guard connected else { continue }
      issues.append(
        ProjectIssue(
          severity: .error,
          message: "\(views.count) views are named '\(name)'",
          group: "Views", groupSymbol: "square.on.square", detail: name,
          target: .document(.app)
        )
      )
    }

    // C++ (only once Code Beige has read main.cpp)
    if let cpp = discoveredCpp {
      let handled = Set(cpp.actions.map(\.name))
      for action in actions where !action.cppTypeName.isEmpty && !handled.contains(action.cppTypeName) {
        issues.append(
          ProjectIssue(
            severity: .warning, message: "main.cpp doesn't define action '\(action.cppTypeName)'",
            group: "Actions", groupSymbol: "bolt", detail: action.id,
            target: mainCppURL.map { .source(path: $0.path, line: nil, column: nil) } ?? .none
          )
        )
      }
    }
    return issues
  }

  /// Whether the view is an editable control whose value the given binding
  /// can carry — the controls the one-way-binding check cares about.
  private func editableBinding(_ view: ViewDefinition, _ binding: BindingDefinition) -> Bool {
    switch view.type {
    case .textField, .textEditor:
      binding.type == .text
    case .checkbox:
      binding.type == .boolean
    default:
      false
    }
  }
}

/// String literals in a project's C++ sources, for telling whether an ID the
/// document mentions is used from code. Cached until a source file changes.
enum SourceStrings {
  private static let cache = Mutex<[String: (signature: String, literals: Set<String>)]>([:])
  private static let extensions: Set<String> = ["c", "cc", "cpp", "h", "hpp", "mm"]

  static func literals(in folder: URL) -> Set<String> {
    let files = ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [])
      .filter { extensions.contains($0.pathExtension) }
      .sorted { $0.path < $1.path }
    let signature = files.map { file in
      let modified = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
      return "\(file.lastPathComponent)@\(modified?.timeIntervalSince1970 ?? 0)"
    }.joined(separator: "|")
    if let cached = cache.withLock({ $0[folder.path] }), cached.signature == signature { return cached.literals }
    var literals = Set<String>()
    for file in files {
      guard let text = try? String(contentsOf: file, encoding: .utf8) else { continue }
      for match in text.matches(of: /"([A-Za-z_][A-Za-z0-9_.\-]{0,63})"/) { literals.insert(String(match.1)) }
    }
    cache.withLock { $0[folder.path] = (signature, literals) }
    return literals
  }
}

/// `file:line[:column]: error|warning|fatal error: message` (GCC and Clang).
private nonisolated(unsafe) let compilerDiagnostic =
  /^(.+?):(\d+):(?:(\d+):)? (fatal error|error|warning): (.+)$/

/// Opens a source file at a line: in Xcode when it's installed, else the default app.
@MainActor
func openSource(path: String, line: Int?) {
  if let line, FileManager.default.isExecutableFile(atPath: "/usr/bin/xed") {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/xed")
    process.arguments = ["--line", String(line), path]
    if (try? process.run()) != nil { return }
  }
  NSWorkspace.shared.open(URL(fileURLWithPath: path))
}
