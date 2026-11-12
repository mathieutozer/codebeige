import AppKit
import BeigeKit
import SwiftUI

@MainActor
final class SetupWindowController: NSWindowController, NSWindowDelegate {
  static let shared = SetupWindowController()
  let model = SetupModel()

  private init() {
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 616),
                          styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
    window.title = "Welcome to \(AppBrand.name)"
    window.titlebarAppearsTransparent = true
    window.backgroundColor = .windowBackgroundColor
    window.isOpaque = true
    window.isReleasedWhenClosed = false
    super.init(window: window)
    window.contentView = NSHostingView(rootView: SetupView(model: model))
    window.delegate = self
    window.center()
    window.setFrameAutosaveName("CodeBeige-WorkspaceSetup")
  }
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  /// Opens on the Updates page, from the Issue Navigator's Update Tools….
  func showUpdates() {
    model.checkUpdates()
    model.page = .updates
    show()
  }

  func show() {
    showWindow(nil)
    window?.makeKeyAndOrderFront(nil)
    NSApp.activate(ignoringOtherApps: true)
  }

  /// Closes setup. With no document open, the Projects window appears,
  /// unless the caller has already opened another window.
  func finish(showingProjects: Bool = true) {
    UserDefaults.standard.set(true, forKey: "CodeBeige.setupDismissed")
    close()
    if showingProjects { ProjectsWindow.showInPlaceOfBlankDocuments() }
  }

  /// Setup closed with its close button: the Projects window, if nothing else is open.
  func windowWillClose(_ notification: Notification) {
    UserDefaults.standard.set(true, forKey: "CodeBeige.setupDismissed")
    DispatchQueue.main.async { ProjectsWindow.showInPlaceOfBlankDocuments() }
  }
}

@MainActor
final class BeigeAppDelegate: NSObject, NSApplicationDelegate {
  func applicationWillFinishLaunching(_ notification: Notification) {
    // Not macOS's Open panel at launch: Code Beige shows its Projects window
    // instead (applicationShouldOpenUntitledFile).
    UserDefaults.standard.register(defaults: ["NSShowAppCentricOpenPanelInsteadOfUntitledFile": false])
    // Supporter links (codebeige://supporter?key=…). An Apple event handler, not
    // application(_:open:), which would take over opening documents too.
    NSAppleEventManager.shared().setEventHandler(
      self, andSelector: #selector(handleGetURL(_:withReplyEvent:)),
      forEventClass: AEEventClass(kInternetEventClass), andEventID: AEEventID(kAEGetURL))
  }

  /// Enters the key a supporter link carries, and says whether it worked.
  @objc private func handleGetURL(_ event: NSAppleEventDescriptor, withReplyEvent reply: NSAppleEventDescriptor) {
    guard let text = event.paramDescriptor(forKeyword: keyDirectObject)?.stringValue, let url = URL(string: text),
      let token = SupporterLink.key(from: url)
    else { return }
    // After the handler returns: a link that launches the app mustn't hold up its launch
    // (or the event's reply) behind a modal alert.
    // The Supporter Key window shows the badge, or what arrived and why it didn't work.
    DispatchQueue.main.async {
      SupporterKeyModel.shared.receive(link: token)
      NSApp.activate()
      // A link that launched the app can arrive before SwiftUI's openWindow is ready: then
      // the menu item, and failing that, once launch has finished.
      if !Self.showSupporterKey() { SupporterKeyModel.shared.requestPresentation() }
    }
  }

  @discardableResult
  private static func showSupporterKey() -> Bool {
    if let openWindow = WindowOpener.openWindow {
      openWindow(id: "supporter-key")
      return true
    }
    return AppMenu.perform(title: "Enter Supporter Key…")
  }

  func applicationDidFinishLaunching(_ notification: Notification) {
    // A supporter's chosen icon in the Dock, following the key as it comes and goes.
    AppIconChoice.shared.keepApplied()
    let setUp = UserDefaults.standard.bool(forKey: "CodeBeige.setupDismissed")
    if !setUp { SetupWindowController.shared.show() }
    // Builds run the setup helper an earlier version unpacked until Workspace Setup opens again:
    // after an update, point them at this version's (unpacked once, by its checksum).
    if UserDefaults.standard.string(forKey: "CodeBeige.setupBundle") != nil {
      Task {
        if let bundle = try? await SetupIO.prepareBundle() {
          UserDefaults.standard.set(bundle.path, forKey: "CodeBeige.setupBundle")
        }
      }
    }
    // Once documents have had their chance to reopen: nothing but the blank
    // one SwiftUI opens at launch means the Projects window in its place, now
    // or when setup closes. (Documents macOS restores have files, so they stay.)
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
      if SupporterKeyModel.shared.takePresentationRequest() { Self.showSupporterKey() }
      if setUp { ProjectsWindow.showInPlaceOfBlankDocuments() } else { ProjectsWindow.closeBlankDocuments() }
    }
    NotificationCenter.default.addObserver(forName: WorkspaceHealth.openUpdates, object: nil, queue: .main) { _ in
      MainActor.assumeIsolated { SetupWindowController.shared.showUpdates() }
    }
    NotificationCenter.default.addObserver(forName: .showWorkspaceSetup, object: nil, queue: .main) { _ in
      MainActor.assumeIsolated { SetupWindowController.shared.show() }
    }
  }

  /// Not a blank document at launch where AppKit asks (applicationDidFinishLaunching
  /// shows the Projects window instead).
  func applicationShouldOpenUntitledFile(_ sender: NSApplication) -> Bool { false }

  /// The Dock icon with no windows open brings back the Projects window.
  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
    if !flag { ProjectsWindow.show() }
    return flag
  }

  // ⌘Q goes to the Mac in the emulator while its screen has the keyboard; one
  // that reaches Code Beige with the emulator showing was probably meant for it,
  // so ask first. A second ⌘Q quits. (Quit from the menu, logging out and
  // shutting down don't ask.)
  func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    guard EmulatorScreens.isShowing, let event = NSApp.currentEvent, event.type == .keyDown,
      event.modifierFlags.contains(.command), event.charactersIgnoringModifiers?.lowercased() == "q"
    else { return .terminateNow }
    let alert = NSAlert()
    alert.messageText = "Quit \(AppBrand.name)?"
    alert.informativeText = "The emulator is open. To quit an app in the emulator with ⌘Q, click its screen first."
    alert.addButton(withTitle: "Cancel")
    let quit = alert.addButton(withTitle: "Quit \(AppBrand.name)")
    quit.keyEquivalent = "q"
    quit.keyEquivalentModifierMask = .command
    return alert.runModal() == .alertSecondButtonReturn ? .terminateNow : .terminateCancel
  }
}

/// SwiftUI's openWindow, kept from the app's commands for AppKit code.
@MainActor
enum WindowOpener {
  static var openWindow: OpenWindowAction?

  static func remember(_ action: OpenWindowAction) { openWindow = action }
}

/// Opens the Projects window from AppKit code.
@MainActor
enum ProjectsWindow {
  /// Whether it opened: through SwiftUI's openWindow, else its File menu item.
  @discardableResult
  static func show() -> Bool {
    ProjectsModel.shared.section = .recent
    if let openWindow = WindowOpener.openWindow {
      openWindow(id: "projects")
      return true
    }
    let items = NSApp.mainMenu?.items.compactMap(\.submenu).flatMap(\.items) ?? []
    guard let item = items.first(where: { $0.title == "Projects" && $0.keyEquivalent == "1" }), let action = item.action
    else { return false }
    return NSApp.sendAction(action, to: item.target, from: item)
  }

  /// SwiftUI's untouched blank documents (it opens one at launch without asking).
  static var blankDocuments: [NSDocument] {
    NSDocumentController.shared.documents.filter { $0.fileURL == nil && !$0.isDocumentEdited && $0.autosavedContentsFileURL == nil }
  }

  static func closeBlankDocuments() { blankDocuments.forEach { $0.close() } }

  /// With nothing open but blank documents, the Projects window instead;
  /// they close only once it's open, so Code Beige is never left without a window.
  static func showInPlaceOfBlankDocuments() {
    let blank = blankDocuments
    guard blank.count == NSDocumentController.shared.documents.count, show() else { return }
    blank.forEach { $0.close() }
  }
}

// MARK: - Driven by an agent (the setup_window MCP tool)

extension SetupWindowController: SetupWindowDriving {
  var setupState: [String: Any] {
    func describe(_ value: Any?) -> Any { value.map { String(describing: $0) } ?? NSNull() }
    return [
      "windowVisible": window?.isVisible ?? false,
      "page": String(describing: model.page),
      "rom": model.romPath, "romCheck": describe(model.romCheck),
      "disk": model.diskPath, "diskCheck": describe(model.diskCheck),
      "diskSizeMB": model.diskSizeMB, "machineExists": model.machineExists,
      "canContinue": model.romReady && model.diskReady,
      "installing": model.installing, "installProgress": model.installProgress,
      "installDone": model.installDone, "installError": model.installError ?? NSNull(),
      "issue": model.issue ?? NSNull(), "bundleReady": model.bundleURL != nil,
      "verified": model.verified, "reportStatus": model.report?.status ?? NSNull(),
    ]
  }

  func setupPerform(_ action: String, arguments: [String: Any]) throws -> String {
    func page(_ name: String?) throws -> SetupModel.Page? {
      guard let name else { return nil }
      guard let page = SetupModel.Page.allCases.first(where: { String(describing: $0) == name }) else {
        throw SetupFailure("No page called \(name).")
      }
      return page
    }
    switch action {
    case "open":
      if let page = try page(arguments["page"] as? String) { model.page = page }
      show()
      if model.bundleURL == nil { Task { await model.prepare() } }
      return "Opened Workspace Setup on \(model.page)."
    case "page":
      guard let page = try page(arguments["page"] as? String) else { throw SetupFailure("Give a page.") }
      model.page = page
      return "On \(page)."
    case "set":
      var done: [String] = []
      if let rom = arguments["rom"] as? String { model.setROM(URL(fileURLWithPath: rom)); done.append("ROM") }
      if let disk = arguments["disk"] as? String { model.setDisk(URL(fileURLWithPath: disk)); done.append("disk") }
      if let size = (arguments["disk_size"] as? NSNumber)?.intValue {
        guard [250, 500, 1024, 2048].contains(size) else { throw SetupFailure("disk_size is 250, 500, 1024 or 2048.") }
        model.diskSizeMB = size
        model.saveChoices()
        done.append("size")
      }
      guard !done.isEmpty else { throw SetupFailure("Give rom, disk or disk_size.") }
      return "Set " + done.joined(separator: ", ") + "."
    case "install-now":
      guard model.romReady, model.installerVolume != nil else { throw SetupFailure("Install Now needs a ROM and an installer that check out.") }
      guard !model.installing else { throw SetupFailure("Install Now is already running.") }
      let replace = (arguments["replace"] as? NSNumber)?.boolValue ?? false
      if model.machineExists && !replace {
        throw SetupFailure("The workspace already has a machine: pass replace: true to move it aside, as the confirmation does.")
      }
      Task { await model.installNow(replace: replace) }
      return "Install Now started. Poll state for its progress."
    case "continue":
      guard model.romReady, model.diskReady else { throw SetupFailure("Continue needs a ROM and a disk that check out.") }
      model.skipSystem = false
      model.saveChoices()
      model.page = .prompt
      return "Continued to Agent setup."
    case "skip":
      model.skipSystem = true
      model.page = .prompt
      return "Skipped to Agent setup without the emulator."
    case "refresh":
      Task { await model.refresh(navigate: true) }
      return "Checking the workspace again."
    default:
      throw SetupFailure("Unknown action \(action).")
    }
  }
}
