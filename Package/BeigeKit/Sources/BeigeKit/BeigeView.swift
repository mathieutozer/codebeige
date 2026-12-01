import AppKit
import ClassicLivePreview
import ClassicRendering
import ComposableArchitecture
import BeigeModels
import CppGeneration
import DesignSystem
import GraphQLEditor
import InspectorKit
import MenuEditor
import Omnibox
import RezGeneration
import SourceEditor
import IconEditor
import SwiftUI
import ViewEditor

public struct BeigeView: View {
  @Bindable var store: StoreOf<BeigeFeature>
  @Environment(\.design) var ds
  @Environment(\.openWindow) private var openWindow
  @State private var columnVisibility: NavigationSplitViewVisibility = .all
  @AppStorage("buildLogHeight") private var buildLogHeight: Double = 180
  @State private var showingInspector = true

  public init(store: StoreOf<BeigeFeature>) {
    self.store = store
  }

  public var body: some View {
    NavigationSplitView(columnVisibility: $columnVisibility) {
      DocumentOutlineSidebarContainer(store: store)
        .navigationSplitViewColumnWidth(min: 200, ideal: 240, max: 320)
    } detail: {
      Group {
        if store.showingBuildLog {
          // A stack rather than VSplitView: AppKit's split view sizes the
          // window from its panes and kept making it grow wider.
          VStack(spacing: 0) {
            centerPane
              .frame(minWidth: 400, maxWidth: .infinity, minHeight: 200, maxHeight: .infinity)
            LogResizeHandle(height: $buildLogHeight)
            BuildLogPanel(store: store)
              .frame(height: buildLogHeight)
          }
        } else {
          centerPane
            .frame(minWidth: 400, maxHeight: .infinity)
        }
      }
      .toolbar { editorToolbarContent }
      .inspector(isPresented: $showingInspector) {
        InspectorPanel(store: store)
          .inspectorColumnWidth(min: 220, ideal: 260, max: 320)
          .toolbar { inspectorToolbarContent }
      }
    }
    .background { hiddenShortcuts }
    .onAppear { MCPServer.shared.register(store) }
    .task { await store.send(.watchWorkspace).finish() }
    .onDisappear { MCPServer.shared.unregister(store) }
    .omnibox(store: store.scope(state: \.omnibox, action: \.omnibox))
    .toolbar { toolbarContent }
    .toolbar(removing: .title)
    .sheet(isPresented: $store.showingRezPreview) {
      RezPreviewSheet(store: store)
    }
    .modifier(PreviewWindowModifier(store: store))
  }

  // MARK: - Toolbar

  @ToolbarContentBuilder
  private var toolbarContent: some ToolbarContent {
    ToolbarItemGroup(placement: .navigation) {
      Button {
        store.send(.runButtonTapped)
        // The Code Beige emulator runs embedded in the Devices window.
        if store.runDestination == .default, store.isBuildable {
          DeviceManagerStore.shared.send(.binding(.set(\.selection, .emulator(EmulatorMachine.managedID))))
          openWindow(id: "devices")
        }
      } label: {
        Label("Run", systemImage: "play.fill")
      }
      .help("Build and Run")
      .keyboardShortcut("r", modifiers: .command)
      .disabled(store.buildStatus.isActive || !store.isBuildable)

      Button {
        store.send(.cancelBuildButtonTapped)
      } label: {
        Label("Stop", systemImage: "stop.fill")
      }
      .help("Stop")
      .keyboardShortcut(".", modifiers: .command)
      .disabled(!store.buildStatus.isActive)
    }

    ToolbarItem(placement: .navigation) {
      ToolbarActivityView(
        appName: store.appInfo.name,
        status: store.buildStatus,
        lastBuildDate: store.lastBuildDate,
        targetName: store.runDestination == .livePreview ? "Live Preview" : store.deploymentTarget.rawValue,
        progress: store.buildProgress,
        runningOn: store.runningOn,
        onTap: { store.send(.binding(.set(\.showingBuildLog, !store.showingBuildLog))) }
      )
    }
    .sharedBackgroundVisibility(.hidden)

    ToolbarItem(placement: .principal) {
      HStack(spacing: 6) {
        schemeMenu
        Image(systemName: "chevron.forward")
          .font(.system(size: 9, weight: .semibold))  // swiftlint:disable:this hardcoded_font
          .foregroundStyle(.tertiary)
        RunDestinationButton(store: store)
          .padding(.trailing, 4)
          .disabled(store.buildStatus.isActive)
      }
    }

    if store.state.issueCounts.total > 0 {
      ToolbarSpacer(.fixed, placement: .principal)

      ToolbarItem(placement: .principal) {
        issuesButton
      }
    }
  }

  /// Editor actions, placed over the trailing edge of the detail column.
  @ToolbarContentBuilder
  private var editorToolbarContent: some ToolbarContent {
    ToolbarItem {
      Button {
        store.send(.showOmnibox)
      } label: {
        Label("Insert Component", systemImage: "plus.square")
      }
      .help("Insert Component")
      .keyboardShortcut("k", modifiers: .command)
    }

    ToolbarSpacer(.fixed)

    ToolbarItemGroup {
      Button {
        store.send(.previewButtonTapped)
      } label: {
        Label("Live Preview", systemImage: "eye")
      }
      .help("Live Preview")
      .keyboardShortcut("p", modifiers: [.command, .option])
      .disabled(!store.isPreviewable || store.showingLivePreview)

      Button {
        DeviceManagerStore.shared.send(.binding(.set(\.selection, .emulator(EmulatorMachine.managedID))))
        openWindow(id: "devices")
      } label: {
        Label("Devices & Emulators", systemImage: "desktopcomputer")
      }
      .help("Devices & Emulators (⇧⌘2)")
    }
  }

  /// The inspector column's own toolbar section; AppKit keeps it at the
  /// trailing edge when the inspector is collapsed.
  @ToolbarContentBuilder
  private var inspectorToolbarContent: some ToolbarContent {
    ToolbarSpacer(.flexible)

    ToolbarItem {
      inspectorToggle
    }
  }

  private var inspectorToggle: some View {
    Button {
      showingInspector.toggle()
    } label: {
      Label("Inspector", systemImage: "sidebar.trailing")
    }
    .help(showingInspector ? "Hide Inspector" : "Show Inspector")
    .keyboardShortcut("0", modifiers: [.command, .option])
  }

  /// Scheme › destination selector. Folds the old Variant / Arch / Target pickers
  /// into one menu, Xcode-style, along with Build and Clean.
  private var schemeMenu: some View {
    Menu {
      Section("Configuration") {
        Picker("Configuration", selection: $store.buildVariant) {
          ForEach(BuildVariant.allCases) { variant in
            Text(variant.rawValue).tag(variant)
          }
        }
        .pickerStyle(.inline)
        .labelsHidden()
      }

      Divider()

      Button("Build") {
        store.send(.buildButtonTapped)
      }
      .disabled(store.buildStatus.isActive || !store.isBuildable)

      Button("Clean Build Folder") {
        store.send(.cleanButtonTapped)
      }
      .disabled(store.buildStatus.isActive || !store.isBuildable)

      Divider()

      Button("Manage Devices…") {
        openWindow(id: "devices")
      }
      .keyboardShortcut("2", modifiers: [.command, .shift])
    } label: {
      HStack(spacing: 6) {
        ToolbarAppIcon(size: 16)
        Text(store.appInfo.name)
      }
      .padding(.leading, 4)
    }
    .menuIndicator(.hidden)
    .fixedSize()
    .disabled(store.buildStatus.isActive)
    .help("Configuration, Build and Clean")
  }

  private var issuesButton: some View {
    let counts = store.state.issueCounts
    return Button {
      store.send(.binding(.set(\.navigatorTab, .issues)))
    } label: {
      HStack(spacing: 10) {
        if counts.errors > 0 {
          HStack(spacing: 4) {
            Image(systemName: "xmark.circle.fill")
              .symbolRenderingMode(.palette)
              .foregroundStyle(.white, .red)
            Text("\(counts.errors)")
          }
        }
        if counts.warnings > 0 {
          HStack(spacing: 4) {
            Image(systemName: "exclamationmark.triangle.fill")
              .symbolRenderingMode(.multicolor)
            Text("\(counts.warnings)")
          }
        }
      }
      .monospacedDigit()
      .padding(.horizontal, 4)
    }
    .help("Show Issues")
  }

  /// Build, Clean, Duplicate and Delete lost their toolbar buttons but keep
  /// their keyboard shortcuts.
  private var hiddenShortcuts: some View {
    Group {
      Button("Build") { store.send(.buildButtonTapped) }
        .keyboardShortcut("b", modifiers: .command)
        .disabled(store.buildStatus.isActive || !store.isBuildable)
      Button("Clean") { store.send(.cleanButtonTapped) }
        .keyboardShortcut("k", modifiers: [.command, .shift])
        .disabled(store.buildStatus.isActive || !store.isBuildable)
      Button("Duplicate") { store.send(.duplicateSelected) }
        .keyboardShortcut("d", modifiers: .command)
        .disabled(store.selection == nil)
      Button("Delete") { store.send(.deleteSelected) }
        .keyboardShortcut(.delete, modifiers: [])
        .disabled(store.selection == nil)
    }
    .opacity(0)
    .frame(width: 0, height: 0)
    .accessibilityHidden(true)
  }

  // MARK: - Center Pane

  private var centerPane: some View {
    VStack(spacing: 0) {
      if let error = store.projectFileError {
        projectFileErrorBanner(error)
      }
      pathBar
      editor
    }
  }

  private func projectFileErrorBanner(_ message: String) -> some View {
    HStack(alignment: .firstTextBaseline, spacing: 8) {
      Image(systemName: "exclamationmark.triangle.fill")
        .foregroundStyle(ds.colors.warning)
      VStack(alignment: .leading, spacing: 2) {
        Text("The project file changed on disk but couldn't be read. Showing the last version that loaded.")
          .font(ds.typography.caption.weight(.semibold))
        Text(message)
          .font(.system(size: 11, design: .monospaced))  // swiftlint:disable:this hardcoded_font
          .foregroundStyle(ds.colors.textSecondary)
          .textSelection(.enabled)
      }
      Spacer(minLength: 8)
      Button {
        store.send(.projectFileErrorDismissed)
      } label: {
        Image(systemName: "xmark")
      }
      .buttonStyle(.plain)
      .foregroundStyle(ds.colors.textSecondary)
      .help("Dismiss")
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 8)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(ds.colors.warning.opacity(0.12))
    .overlay(alignment: .bottom) { Divider() }
  }

  // MARK: - Path Bar

  @ViewBuilder
  private var pathBar: some View {
    switch store.selection {
    case .menuBar, .menu, .menuItem:
      menuPathBar
    case .window(let id), .view(let id, _):
      if let window = store.windows[id: id] {
        windowPathBar(window)
      }
    case .prototypeView(let id):
      if let view = store.prototypeViews[id: id] {
        PathBar([
          .init(id: "protos", title: "Prototype Views", icon: .symbol("rectangle.on.rectangle")),
          .init(
            id: view.id, title: view.name, icon: .symbol(view.type.systemImage),
            siblings: store.prototypeViews.map { proto in
              .init(id: proto.id, title: proto.name) { store.send(.selectionChanged(.prototypeView(id: proto.id))) }
            }
          ),
        ])
      }
    case .apiOperation:
      graphQLPathBar
    default:
      EmptyView()
    }
  }

  @ViewBuilder
  private var graphQLPathBar: some View {
    let editor = store.graphqlEditor
    if let operation = editor.selectedOperation {
      PathBar([
        .init(id: "graphql", title: "graphql", icon: .symbol("folder")),
        .init(
          id: operation.id, title: "\(operation.fileBaseName).graphql", icon: .symbol("doc.text"),
          siblings: editor.config.operations.map { op in
            .init(id: op.id, title: "\(op.fileBaseName).graphql") { store.send(.selectionChanged(.apiOperation(id: op.id))) }
          }
        ),
      ]) {
        Text(editor.isEdited ? "Edited" : "Saved")
      }
    }
  }

  private var menuPathBar: some View {
    let menus = Array(store.menuEditor.menus)
    var segments: [PathBar<Text>.Segment] = [
      .init(id: "menubar", title: "Menu Bar", icon: .symbol("menubar.rectangle"))
    ]
    if let menu = store.menuEditor.selectedMenu {
      segments.append(
        .init(
          id: menu.id, title: menu.menuType == .apple ? "Apple" : menu.title,
          icon: .symbol(menu.menuType == .apple ? "apple.logo" : "filemenu.and.selection"),
          siblings: menus.map { m in
            .init(id: m.id, title: m.menuType == .apple ? "Apple" : m.title) {
              store.send(.selectionChanged(.menu(id: m.id)))
            }
          }
        ))
      if let item = store.menuEditor.selectedItem {
        segments.append(
          .init(
            id: item.id, title: item.isSeparator ? "Separator" : item.title,
            icon: .symbol(item.isSeparator ? "minus" : "text.alignleft"),
            siblings: menu.items.filter { !$0.isSeparator }.map { i in
              .init(id: i.id, title: i.title) {
                store.send(.selectionChanged(.menuItem(menuId: menu.id, itemId: i.id)))
              }
            }
          ))
      }
    }
    return PathBar(segments) {
      Text("\(menus.count) menus · MBAR 128")
    }
  }

  private func windowPathBar(_ window: WindowDefinition) -> some View {
    var segments: [PathBar<Text>.Segment] = [
      .init(
        id: window.id, title: window.title, icon: .symbol("macwindow"),
        siblings: store.windows.map { w in
          .init(id: w.id, title: w.title) { store.send(.selectionChanged(.window(id: w.id))) }
        }
      )
    ]
    if let view = store.selectedView {
      segments.append(.init(id: view.id, title: view.name, icon: .symbol(view.type.systemImage)))
    }
    return PathBar(segments) {
      Text("\(window.width) × \(window.height)")
    }
  }

  // MARK: - Editor

  @ViewBuilder
  private var editor: some View {
    switch store.selection {
    case .app:
      ProjectEditorView(store: store)

    case .menuBar, .menu, .menuItem:
      MenuEditorView(
        store: store.scope(state: \.menuEditor, action: \.menuEditor)
      )

    case .api, .apiOperation:
      GraphQLEditorView(
        store: store.scope(state: \.graphqlEditor, action: \.graphqlEditor)
      )

    case .prototypeViews:
      emptyCanvasPlaceholder

    case .prototypeView(let id):
      if let view = store.prototypeViews[id: id] {
        ClassicCanvasView(
          views: [view],
          prototypeViews: Array(store.prototypeViews),
          showWindowChrome: false
        )
      } else {
        emptyCanvasPlaceholder
      }

    case .window(let id):
      if let window = store.windows[id: id] {
        canvasView(for: window)
      } else {
        emptyCanvasPlaceholder
      }

    case .view(let windowId, _):
      if let window = store.windows[id: windowId] {
        canvasView(for: window)
      } else {
        emptyCanvasPlaceholder
      }

    case .sources:
      ContentUnavailableView(
        "Sources", systemImage: "curlybraces",
        description: Text("Choose a file to edit it. Completion comes from clangd, using the project’s own build settings."))

    case .sourceFile(let path):
      if let folder = store.documentDirURL {
        SourceEditorView(
          file: folder.appendingPathComponent(path),
          clangd: SourceIndex.shared.session(for: folder)
        )
        .id(path)
        .onAppear { SourceIndex.shared.prepare(project: folder, usesSDK: store.usesInstalledSDK) }
      }

    case .icons, .icon:
      IconEditorView(store: store.scope(state: \.iconEditor, action: \.iconEditor))

    case .store, .storeGroup, .storeStateField, .storeAction, .storeBuiltin:
      // The Store has no canvas of its own: keep a window in view, as
      // Interface Builder kept the nib's windows open beside File's Owner,
      // so its controls stay there to connect.
      if let window = store.windows.first {
        canvasView(for: window)
      } else {
        emptyCanvasPlaceholder
      }

    case .none:
      emptyCanvasPlaceholder
    }
  }

  private func canvasView(for window: WindowDefinition) -> some View {
    ClassicCanvasView(
      views: window.views,
      prototypeViews: Array(store.prototypeViews),
      windowTitle: window.title,
      windowWidth: window.width,
      windowHeight: window.height,
      selectedViewId: store.selectedView?.id,
      highlightedViewId: store.connectionHighlight?.viewId,
      windowId: window.id,
      onViewSelected: { viewId in
        if let viewId {
          store.send(.selectionChanged(.view(windowId: window.id, viewId: viewId)))
        } else {
          store.send(.selectionChanged(.window(id: window.id)))
        }
      },
      onWindowResized: { width, height in
        store.send(.resizeWindow(id: window.id, width: width, height: height))
      }
    )
  }

  private var emptyCanvasPlaceholder: some View {
    VStack(spacing: ds.spacing.md) {
      Spacer()
      Image(systemName: "rectangle.dashed")
        .font(.system(size: 48))
        .foregroundStyle(ds.colors.textTertiary)
      Text("Select a window to view the canvas")
        .font(ds.typography.headline)
        .foregroundStyle(ds.colors.textSecondary)
      Spacer()
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background(ds.colors.backgroundSecondary)
  }
}

// MARK: - App Summary View

// MARK: - Rez Preview Sheet

struct RezPreviewSheet: View {
  let store: StoreOf<BeigeFeature>
  @Environment(\.dismiss) private var dismiss
  @Environment(\.design) var ds

  var body: some View {
    VStack(spacing: 0) {
      HStack {
        Text("Generated Rez Source")
          .font(ds.typography.headline)
        Spacer()
        Button("Copy") {
          NSPasteboard.general.clearContents()
          NSPasteboard.general.setString(store.generatedRez, forType: .string)
        }
        Button("Done") { dismiss() }
      }
      .padding(ds.spacing.md)

      Divider()

      ScrollView {
        Text(store.generatedRez)
          .font(.system(.body, design: .monospaced))
          .textSelection(.enabled)
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(ds.spacing.md)
      }
    }
    .frame(minWidth: 600, minHeight: 500)
  }
}

// MARK: - Preview Window

/// Manages a standalone NSWindow for the live Classic Mac preview.
///
/// Opens/closes the window in response to `showingLivePreview` state changes.
/// When the dylib path changes (rebuild completed), the session is recreated
/// to load the fresh dylib.
struct PreviewWindowModifier: ViewModifier {
  let store: StoreOf<BeigeFeature>
  @State private var windowController: PreviewWindowController?

  func body(content: Content) -> some View {
    content
      .onChange(of: store.showingLivePreview) { _, showing in
        if showing {
          openWindow()
        } else {
          windowController?.close()
          windowController = nil
        }
      }
      .onChange(of: store.previewScreenSize) { _, _ in
        windowController?.resizeToFit(store: store)
      }
      .onChange(of: store.previewScale) { _, _ in
        windowController?.resizeToFit(store: store)
      }
  }

  private func openWindow() {
    let controller = PreviewWindowController(store: store)
    controller.showWindow(nil)
    windowController = controller
  }
}

/// NSWindowController that hosts the live preview in its own window, in the
/// Devices window's glass style: the app's name over the screen it runs on
/// (a menu of screens), rebuild and zoom in the toolbar, and the screen on a
/// stage with the reload status and its controls below.
final class PreviewWindowController: NSWindowController, NSWindowDelegate {
  private let store: StoreOf<BeigeFeature>

  /// Available pixel density options for the preview.
  static let scaleOptions: [CGFloat] = [1, 1.5, 2, 3]

  /// Room around the screen on the stage.
  static let stageMargin: CGFloat = 40
  /// The unified toolbar's height, which the content runs under.
  static let toolbarHeight: CGFloat = 52
  /// The status pill and the controls under the screen, with their gaps.
  static let controlsHeight: CGFloat = 18 + 30 + 18 + 36

  private static let autosaveName = "ClassicPreviewWindow"

  init(store: StoreOf<BeigeFeature>) {
    self.store = store
    let hosting = NSHostingController(rootView: LivePreviewContent(store: store))
    // The SwiftUI toolbar and title become the window's own.
    hosting.sceneBridgingOptions = [.toolbars, .title]
    hosting.sizingOptions = []
    let window = NSWindow(contentViewController: hosting)
    window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
    window.toolbarStyle = .unified
    window.titleVisibility = .hidden  // the toolbar shows the name, over its screen menu
    window.isReleasedWhenClosed = false
    window.identifier = NSUserInterfaceItemIdentifier("preview")  // for app_windows: its title is the document's
    window.contentMinSize = NSSize(width: 480, height: 400)
    super.init(window: window)
    window.delegate = self
    if !window.setFrameUsingName(Self.autosaveName) {
      window.setContentSize(Self.contentSize(store: store))
      window.center()
    }
    window.setFrameAutosaveName(Self.autosaveName)
    resizeToFit(store: store, animate: false)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) is not supported")
  }

  func windowWillClose(_ notification: Notification) {
    store.send(.dismissPreview)
  }

  /// Sizes the window to the screen at its zoom, keeping its top left where it is.
  func resizeToFit(store: StoreOf<BeigeFeature>, animate: Bool = true) {
    guard let window else { return }
    let size = Self.contentSize(store: store)
    var frame = window.frameRect(forContentRect: NSRect(origin: .zero, size: size))
    frame.origin = NSPoint(x: window.frame.minX, y: window.frame.maxY - frame.height)
    window.setFrame(frame, display: true, animate: animate)
  }

  static func contentSize(store: StoreOf<BeigeFeature>) -> NSSize {
    let screenSize = store.previewScreenSize
    let scale = store.previewScale
    return NSSize(
      width: max(CGFloat(screenSize.width) * scale + stageMargin * 2, 480),
      height: toolbarHeight + stageMargin + CGFloat(screenSize.height) * scale + controlsHeight + stageMargin
    )
  }
}

/// Content view for the preview window.
///
/// Recreates the `ClassicPreviewSession` whenever `livePreviewDylibPath` changes,
/// which happens after each successful preview rebuild.
struct LivePreviewContent: View {
  let store: StoreOf<BeigeFeature>
  @State private var session: ClassicPreviewSession?
  @State private var loadError: String?
  @State private var capture = PreviewScreenCapture()
  @State private var buildStarted: Date?
  @State private var lastBuild: LastBuild?

  private struct LastBuild: Equatable {
    let seconds: TimeInterval
    let finished: Date
  }

  var body: some View {
    let screenSize = store.previewScreenSize
    let scale = store.previewScale

    ZStack {
      LinearGradient(colors: [Color(white: 0.96), Color(white: 0.9)], startPoint: .top, endPoint: .bottom)
        .ignoresSafeArea()

      VStack(spacing: 18) {
        screen(screenSize, scale: scale)
          .frame(width: CGFloat(screenSize.width) * scale, height: CGFloat(screenSize.height) * scale)
          .clipShape(.rect(cornerRadius: 8))
          .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(.black.opacity(0.15)) }
          .shadow(color: .black.opacity(0.19), radius: 17, y: 14)
        statusPill
        controls
      }
      .padding(PreviewWindowController.stageMargin)
    }
    .navigationTitle("\(store.appInfo.name) Preview")
    .toolbar { toolbarContent }
    .onChange(of: store.previewBuildStatus) { _, status in noteBuild(status) }
    .onChange(of: store.previewGeneration) { _, _ in
      reloadSession(dylibPath: store.livePreviewDylibPath)
    }
    .onAppear {
      noteBuild(store.previewBuildStatus)
      reloadSession(dylibPath: store.livePreviewDylibPath)
    }
  }

  // MARK: Toolbar

  @ToolbarContentBuilder
  private var toolbarContent: some ToolbarContent {
    ToolbarItem(placement: .navigation) {
      VStack(alignment: .leading, spacing: 1) {
        Text(store.appInfo.name)
          .font(.headline)
        Menu {
          Picker("Screen", selection: screenBinding) {
            ForEach(ClassicScreenSize.allPresets) { preset in
              Text(preset.name).tag(preset)
            }
          }
          .pickerStyle(.inline)
        } label: {
          HStack(spacing: 3) {
            Text(Self.screenLabel(store.previewScreenSize))
            Image(systemName: "chevron.up.chevron.down")
              .imageScale(.small)
          }
          .font(.caption)
          .foregroundStyle(.secondary)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("The Mac screen the app runs on")
      }
      .padding(.leading, 4)
    }
    .sharedBackgroundVisibility(.hidden)

    ToolbarItem {
      Button("Rebuild", systemImage: "arrow.clockwise") {
        store.send(.previewRebuildTriggered)
      }
      .disabled(store.previewBuildStatus == .building)
      .help("Rebuild the preview")
    }

    ToolbarSpacer(.fixed)

    ToolbarItemGroup {
      Button("Zoom Out", systemImage: "minus.magnifyingglass") { zoom(by: -1) }
        .disabled(scaleIndex == 0)
        .keyboardShortcut("-")
      Menu {
        Picker("Zoom", selection: scaleBinding) {
          ForEach(PreviewWindowController.scaleOptions, id: \.self) { option in
            Text(Self.scaleLabel(option)).tag(option)
          }
        }
        .pickerStyle(.inline)
      } label: {
        Text(Self.scaleLabel(store.previewScale))
          .monospacedDigit()
      }
      .menuIndicator(.hidden)
      .help("Zoom")
      Button("Zoom In", systemImage: "plus.magnifyingglass") { zoom(by: 1) }
        .disabled(scaleIndex == PreviewWindowController.scaleOptions.count - 1)
        .keyboardShortcut("=")
    }

    ToolbarSpacer(.fixed)

    ToolbarItem {
      Menu("More", systemImage: "ellipsis") {
        Button("Show Build Log") { store.send(.buildLogToggled) }
        Divider()
        Button("Close Preview") { store.send(.dismissPreview) }
      }
      .menuIndicator(.hidden)
    }
  }

  // MARK: Stage

  @ViewBuilder
  private func screen(_ screenSize: ClassicScreenSize, scale: CGFloat) -> some View {
    if let session {
      ClassicDeviceScreen(
        session: session,
        menus: Array(store.menuEditor.menus),
        windows: Array(store.windows),
        screenSize: screenSize,
        scale: scale,
        capture: capture
      )
    } else if let loadError {
      ContentUnavailableView(
        "Preview Failed",
        systemImage: "exclamationmark.triangle",
        description: Text(loadError)
      )
      .background(.background)
    } else {
      VStack(spacing: 12) {
        ProgressView()
          .controlSize(.large)
        Text("Building preview…")
          .foregroundStyle(.secondary)
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .background(.background)
    }
  }

  private var statusPill: some View {
    HStack(spacing: 8) {
      switch store.previewBuildStatus {
      case .building:
        ProgressView()
          .controlSize(.small)
        Text("Rebuilding…")
      case .failed:
        Circle().fill(.red).frame(width: 8, height: 8)
        Text("The preview didn't build")
        Button("Show Log") { store.send(.buildLogToggled) }
          .buttonStyle(.link)
      case .idle, .succeeded:
        Circle().fill(.green).frame(width: 8, height: 8)
        Text(statusText)
      }
    }
    .font(.callout)
    .foregroundStyle(.secondary)
    .padding(.horizontal, 12)
    .frame(height: 30)
    .glassEffect(.regular, in: .capsule)
  }

  private var statusText: String {
    guard let lastBuild else { return "Live · runs your app's code on this Mac" }
    let seconds = lastBuild.seconds.formatted(.number.precision(.fractionLength(1)))
    return "Reloaded in \(seconds) s · \(lastBuild.finished.formatted(date: .omitted, time: .shortened))"
  }

  private var controls: some View {
    HStack(spacing: 10) {
      SaveScreenshotButton(deviceName: "\(store.appInfo.name) Preview") {
        guard let image = await capture.snapshot() else {
          throw DeviceError("The preview has nothing on screen yet.")
        }
        return image
      }
      .padding(.horizontal, 12)
      .frame(height: 36)
      .glassEffect(.regular.interactive(), in: .capsule)

      Button("Run in Emulator", systemImage: "play.display") {
        store.send(.runDestinationSelected(.default, remember: false))
        store.send(.runButtonTapped)
      }
      .buttonStyle(.glass)
      .controlSize(.large)
      .disabled(store.buildStatus.isActive)
      .help("Build the app for 68K and run it in the \(AppBrand.name) Emulator")
    }
  }

  // MARK: Helpers

  private var screenBinding: Binding<ClassicScreenSize> {
    Binding(
      get: { store.previewScreenSize },
      set: { store.send(.previewScreenSizeChanged($0)) }
    )
  }

  private var scaleBinding: Binding<CGFloat> {
    Binding(
      get: { store.previewScale },
      set: { store.send(.previewScaleChanged($0)) }
    )
  }

  private var scaleIndex: Int {
    PreviewWindowController.scaleOptions.firstIndex(of: store.previewScale) ?? 0
  }

  private func zoom(by step: Int) {
    let options = PreviewWindowController.scaleOptions
    let index = min(max(scaleIndex + step, 0), options.count - 1)
    store.send(.previewScaleChanged(options[index]))
  }

  /// "Mac II 13″ · 640 × 480" from "Mac II 13″ (640×480)".
  static func screenLabel(_ size: ClassicScreenSize) -> String {
    let model = size.name.components(separatedBy: " (").first ?? size.name
    return "\(model) · \(size.width) × \(size.height)"
  }

  static func scaleLabel(_ value: CGFloat) -> String {
    value == value.rounded() ? "\(Int(value))×" : String(format: "%.1f×", Double(value))
  }

  private func noteBuild(_ status: PreviewBuildStatus) {
    switch status {
    case .building:
      buildStarted = Date()
    case .succeeded:
      if let buildStarted {
        lastBuild = LastBuild(seconds: Date().timeIntervalSince(buildStarted), finished: Date())
      }
      buildStarted = nil
    case .idle, .failed:
      buildStarted = nil
    }
  }

  /// Framebuffer dimensions based on the first window definition.
  private var framebufferSize: (width: Int, height: Int) {
    if let win = store.windows.first {
      return (win.width, win.height)
    }
    return (400, 300)
  }

  private func reloadSession(dylibPath: String?) {
    guard let dylibPath else { return }
    loadError = nil
    let fb = framebufferSize

    guard let fontPath = store.chicagoFontPath else {
      loadError = "Could not find ChicagoFLF.ttf font file."
      return
    }

    guard
      let newSession = ClassicPreviewSession(
        dylibPath: dylibPath,
        width: fb.width,
        height: fb.height,
        fontPath: fontPath
      )
    else {
      loadError =
        ClassicPreviewSession.lastError ?? "Failed to load \(dylibPath)"
      return
    }
    session = newSession
  }
}

// MARK: - Build Log Panel

struct BuildLogPanel: View {
  let store: StoreOf<BeigeFeature>
  @Environment(\.design) var ds

  var body: some View {
    VStack(spacing: 0) {
      HStack(spacing: ds.spacing.sm) {
        Text("Build Output")
          .font(ds.typography.subheadline)
          .foregroundStyle(ds.colors.textSecondary)

        Spacer()

        if store.buildStatus.isActive {
          Button {
            store.send(.cancelBuildButtonTapped)
          } label: {
            Image(systemName: "stop.fill")
          }
          .buttonStyle(.borderless)
          .help("Cancel Build")
        }

        Button {
          store.send(.clearBuildLog)
        } label: {
          Image(systemName: "trash")
        }
        .buttonStyle(.borderless)
        .help("Clear Log")

        Button {
          store.send(.buildLogToggled)
        } label: {
          Image(systemName: "xmark")
        }
        .buttonStyle(.borderless)
        .help("Close Build Log")
      }
      .padding(.horizontal, ds.spacing.md)
      .padding(.vertical, ds.spacing.xs)

      Divider()

      BuildLogTextView(lines: store.buildLogLines)
      .background(ds.colors.background)
    }
  }
}

/// The build log as an AppKit text view: it wraps to whatever width it's
/// given, so long lines (CMake paths) can't make the window grow, and it
/// stays pinned to the end while you're reading the end.
private struct BuildLogTextView: NSViewRepresentable {
  let lines: [String]

  final class Coordinator {
    var shownLines = 0
  }

  func makeCoordinator() -> Coordinator { Coordinator() }

  func makeNSView(context: Context) -> NSScrollView {
    let scrollView = NSTextView.scrollableTextView()
    scrollView.drawsBackground = false
    scrollView.hasHorizontalScroller = false
    if let textView = scrollView.documentView as? NSTextView {
      textView.isEditable = false
      textView.isSelectable = true
      textView.drawsBackground = false
      textView.textContainerInset = NSSize(width: 6, height: 6)
    }
    return scrollView
  }

  func updateNSView(_ scrollView: NSScrollView, context: Context) {
    guard let textView = scrollView.documentView as? NSTextView, let storage = textView.textStorage else { return }
    let coordinator = context.coordinator
    let attributes: [NSAttributedString.Key: Any] = [
      .font: NSFont.monospacedSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular),
      .foregroundColor: NSColor.labelColor,
    ]
    if lines.count < coordinator.shownLines {
      // Cleared or restarted.
      storage.setAttributedString(NSAttributedString())
      coordinator.shownLines = 0
    }
    guard lines.count > coordinator.shownLines else { return }
    let visible = scrollView.contentView.bounds
    let wasAtEnd = visible.maxY >= textView.bounds.maxY - 24
    let added = lines[coordinator.shownLines...].map { $0 + "\n" }.joined()
    storage.append(NSAttributedString(string: added, attributes: attributes))
    coordinator.shownLines = lines.count
    if wasAtEnd { textView.scrollToEndOfDocument(nil) }
  }
}

/// The draggable edge between the editor and the build log.
private struct LogResizeHandle: View {
  @Binding var height: Double
  @State private var startHeight: Double?

  var body: some View {
    Divider()
      .overlay {
        Color.clear
          .frame(height: 8)
          .contentShape(Rectangle())
          .onHover { inside in
            if inside { NSCursor.resizeUpDown.push() } else { NSCursor.pop() }
          }
          .gesture(
            DragGesture(minimumDistance: 1, coordinateSpace: .global)
              .onChanged { drag in
                let start = startHeight ?? height
                startHeight = start
                height = min(max(start - drag.translation.height, 80), 400)
              }
              .onEnded { _ in startHeight = nil }
          )
      }
  }
}
