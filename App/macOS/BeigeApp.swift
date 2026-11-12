import AppKit
import ComposableArchitecture
import BeigeKit
import IconCatalog
import SwiftUI

@main
struct BeigeApp: App {
  @NSApplicationDelegateAdaptor(BeigeAppDelegate.self) private var appDelegate
  @Environment(\.openWindow) private var openWindow

  init() {
    // Sparkle starts here (or stays off: see UpdatePolicy), and the menu and Settings reach it
    // through AppUpdates.
    AppUpdates.shared.engine = AppUpdater()
    MCPServer.shared.start()
    // So the setup_window tool can drive Workspace Setup.
    SetupWindowHook.driver = { SetupWindowController.shared }
    // Reports that couldn't be sent last time go now.
    FeedbackStore.shared.send(.retryPending)
  }

  var body: some Scene {
    DocumentGroup(newDocument: { BeigeDocument() }) { configuration in
      DocumentContentView(document: configuration.document, fileURL: configuration.fileURL)
    }
    .defaultSize(width: 1100, height: 750)
    .commands {
      // Kept for AppKit code that opens SwiftUI windows (the Projects window at launch).
      let _ = WindowOpener.remember(openWindow)
      CommandGroup(replacing: .appInfo) {
        Button("About \(AppBrand.name)") { openWindow(id: "about") }
      }
      CommandGroup(after: .appInfo) {
        Button("Check for Updates…") { AppUpdates.shared.checkNow() }
          .disabled(!AppUpdates.shared.canCheck)
        Button("Support \(AppBrand.name)…") { NSWorkspace.shared.open(AppBrand.supportURL) }
        Button("Enter Supporter Key…") { openWindow(id: "supporter-key") }
      }
      CommandGroup(after: .appSettings) {
        Button("Workspace Setup…") { SetupWindowController.shared.show() }
      }
      // File: making and finding projects. Open… and Open Recent are the
      // document system's own, right after these.
      CommandGroup(replacing: .newItem) {
        Button("New Project…") {
          openWindow(id: "new-project")
        }
        .keyboardShortcut("n", modifiers: .command)

        Button("New Blank Document") {
          NSDocumentController.shared.newDocument(nil)
        }

        Divider()

        Button("Projects") {
          ProjectsModel.shared.section = .recent
          openWindow(id: "projects")
        }
        .keyboardShortcut("1", modifiers: [.command, .shift])

        Divider()
      }

      CommandGroup(before: .saveItem) {
        Button("Open Retro68 Project…") { openPlainProject() }
        Divider()
      }

      CommandGroup(after: .windowArrangement) {
        Button("Devices & Emulators") {
          openWindow(id: "devices")
        }
        .keyboardShortcut("2", modifiers: [.command, .shift])

        Button("Icon Library") {
          openWindow(id: "icon-catalog")
        }
        .keyboardShortcut("i", modifiers: [.command, .shift])
      }

      CommandGroup(after: .help) {
        Button("Send Feedback…") {
          FeedbackStore.shared.send(.show)
          openWindow(id: "feedback")
        }
        .keyboardShortcut("f", modifiers: [.command, .option, .control])

        Button("Copy Agent Setup Command") {
          NSPasteboard.general.clearContents()
          NSPasteboard.general.setString(
            "claude mcp add --transport http codebeige \(MCPServer.endpoint)",
            forType: .string
          )
        }
      }

      CommandGroup(after: .saveItem) {
        Button("Export Rez File…") {
          NotificationCenter.default.post(name: .exportRez, object: nil)
        }
        .keyboardShortcut("e", modifiers: [.command, .shift])
      }
    }

    Window("New Project", id: "new-project") {
      NewProjectView { beigeURL in
        NSDocumentController.shared.openDocument(
          withContentsOf: beigeURL,
          display: true
        ) { _, _, _ in }
      }
    }
    .windowStyle(.titleBar)
    .windowResizability(.contentSize)
    .defaultPosition(.center)

    Settings {
      SettingsWindowView()
    }

    Window("About \(AppBrand.name)", id: "about") {
      AboutWindow(supporter: .shared)
        .windowMinimizeBehavior(.disabled)
    }
    .windowStyle(.hiddenTitleBar)
    .windowResizability(.contentSize)
    .restorationBehavior(.disabled)
    .defaultPosition(.center)

    Window("Supporter Key", id: "supporter-key") {
      SupporterKeyWindow(model: .shared)
    }
    .windowResizability(.contentSize)
    .defaultPosition(.center)

    Window("Devices", id: "devices") {
      DeviceManagerView(store: DeviceManagerStore.shared)
    }
    .defaultSize(width: 1180, height: 760)
    // For trying device changes without clicking: -CodeBeige.openDevices YES
    .defaultLaunchBehavior(UserDefaults.standard.bool(forKey: "CodeBeige.openDevices") ? .presented : .automatic)

    Window("Send Feedback", id: "feedback") {
      FeedbackFormView(store: FeedbackStore.shared)
    }
    .defaultSize(width: 520, height: 640)
    .restorationBehavior(.disabled)
    .defaultPosition(.center)

    Window("Projects", id: "projects") {
      ProjectsView()
    }
    .defaultSize(width: 1180, height: 760)
    // For trying it without clicking: -CodeBeige.openProjects YES
    .defaultLaunchBehavior(UserDefaults.standard.bool(forKey: "CodeBeige.openProjects") ? .presented : .automatic)

    Window("Icon Library", id: "icon-catalog") {
      IconCatalogView(
        store: Store(initialState: IconCatalogFeature.State()) {
          IconCatalogFeature()
        }
      )
    }
    .defaultSize(width: 1180, height: 760)
    // For trying library changes without clicking: -CodeBeige.openIconLibrary YES
    .defaultLaunchBehavior(UserDefaults.standard.bool(forKey: "CodeBeige.openIconLibrary") ? .presented : .automatic)
  }
}

/// Opens a folder with its own CMakeLists.txt, adding a .beige file if it has none.
@MainActor
private func openPlainProject() {
  let panel = NSOpenPanel()
  panel.canChooseDirectories = true
  panel.canChooseFiles = false
  panel.message = "Choose a Retro68 project folder (one with a CMakeLists.txt)."
  panel.prompt = "Open"
  panel.begin { response in
    guard response == .OK, let folder = panel.url else { return }
    do {
      let document = try PlainProject.document(forFolder: folder)
      NSDocumentController.shared.openDocument(withContentsOf: document, display: true) { _, _, _ in }
    } catch {
      NSAlert(error: error).runModal()
    }
  }
}

/// Wrapper that keeps the document's serializable snapshot in sync with TCA state.
struct DocumentContentView: View {
  @ObservedObject var document: BeigeDocument
  let fileURL: URL?
  @Environment(\.openWindow) private var openWindow

  // Persist build settings per project (keyed by filename)
  @AppStorage private var storedVariant: String
  @AppStorage private var storedArch: String
  @AppStorage private var storedDestination: String

  init(document: BeigeDocument, fileURL: URL?) {
    self.document = document
    self.fileURL = fileURL
    let key = fileURL?.deletingPathExtension().lastPathComponent ?? "default"
    _storedVariant = AppStorage(wrappedValue: "Debug", "buildVariant.\(key)")
    _storedArch = AppStorage(wrappedValue: "68k", "buildArch.\(key)")
    _storedDestination = AppStorage(wrappedValue: RunDestination.default.rawValue, "runDestination.\(key)")
  }

  var body: some View {
    beigeView
      .background(
        WindowFrameSaver(
          name: "CodeBeige-\(fileURL?.lastPathComponent ?? "untitled")"
        )
      )
      .onChange(of: document.store.buildVariant) { _, newValue in
        storedVariant = newValue.rawValue
      }
      .onChange(of: document.store.buildArch) { _, newValue in
        storedArch = newValue.rawValue
      }
      .onChange(of: document.store.runDestination) { _, newValue in
        storedDestination = newValue.rawValue
      }
      .onReceive(NotificationCenter.default.publisher(for: IconLibrary.showRequested)) { _ in
        openWindow(id: "icon-catalog")
      }
      .onChange(of: document.store.projectEditorTab) { _, newValue in
        UserDefaults.standard.set(newValue.rawValue, forKey: "projectEditorTab")
      }
      .onAppear {
        document.updateSnapshot()
        document.store.send(.setDocumentURL(fileURL))
        if let variant = BuildVariant(rawValue: storedVariant) {
          document.store.send(.set(\.buildVariant, variant))
        }
        if let arch = BuildArch(rawValue: storedArch) {
          document.store.send(.set(\.buildArch, arch))
        }
        if let destination = RunDestination(rawValue: storedDestination) {
          document.store.send(.runDestinationSelected(destination, remember: false))
        }
      }
  }

  private var beigeView: some View {
    BeigeView(store: document.store)
      .onChange(of: document.store.appInfo) { _, _ in onProjectChange() }
      .onChange(of: document.store.menuEditor.menus) { _, _ in onProjectChange() }
      .onChange(of: document.store.windows) { _, _ in onProjectChange() }
      .onChange(of: document.store.actions) { _, _ in onProjectChange() }
      .onChange(of: document.store.bindings) { _, _ in onProjectChange() }
      .onChange(of: document.store.graphqlEditor.config) { _, _ in onProjectChange() }
      .onChange(of: document.store.buildSettings) { _, _ in onProjectChange() }
      .onChange(of: document.store.sdk) { _, _ in onProjectChange() }
      .onChange(of: document.store.packages) { _, _ in onProjectChange() }
      .onChange(of: document.store.libraries) { _, _ in onProjectChange() }
      .onChange(of: document.store.iconEditor.icons) { _, _ in onProjectChange() }
  }

  private func onProjectChange() {
    document.updateSnapshot()
    document.store.send(.projectDidChange)
  }
}

/// Sets `NSWindow.setFrameAutosaveName` so macOS automatically persists and
/// restores the window's position and size across launches.
struct WindowFrameSaver: NSViewRepresentable {
  let name: String

  func makeNSView(context: Context) -> NSView {
    let view = NSView()
    DispatchQueue.main.async {
      view.window?.setFrameAutosaveName(name)
    }
    return view
  }

  func updateNSView(_ nsView: NSView, context: Context) {}
}

extension Notification.Name {
  static let exportRez = Notification.Name("exportRez")
}
