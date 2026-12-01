import BeigeEnvironment
import ComposableArchitecture
import BeigeModels
import CppGeneration
import Foundation
import GraphQLEditor
import IconEditor
import MenuEditor
import Omnibox
import RezGeneration
import ViewEditor

/// Which document node is currently selected in the sidebar.
public enum DocumentSelection: Equatable, Hashable, Sendable {
  case app
  case menuBar
  case menu(id: String)
  case menuItem(menuId: String, itemId: String)
  case api
  case apiOperation(id: String)
  case prototypeViews
  case prototypeView(id: String)
  case window(id: String)
  case view(windowId: String, viewId: String)
  case sources
  /// A source file, by its path relative to the project folder.
  case sourceFile(path: String)
  case icons
  case icon(id: String)
  /// The Store: the app's state and actions, as File's Owner was in
  /// Interface Builder; connections end here.
  case store
  case storeGroup(StoreGroup)
  case storeStateField(id: String)
  case storeAction(id: String)
  case storeBuiltin(BuiltinAction)
}

/// The Store's three groups in the outline.
public enum StoreGroup: String, CaseIterable, Hashable, Sendable {
  case state, actions, builtins
}

/// Build configuration variant.
public enum BuildVariant: String, Equatable, Sendable, CaseIterable, Identifiable {
  case debug = "Debug"
  case release = "Release"
  public var id: String { rawValue }
}

/// Target architecture.
public enum BuildArch: String, Equatable, Sendable, CaseIterable, Identifiable {
  case m68k = "68k"
  case ppc = "PPC"
  public var id: String { rawValue }
}

/// Where to run the built app.
public enum DeploymentTarget: String, Equatable, Sendable, CaseIterable, Identifiable {
  case emulator = "Emulator"
  case realMac = "Real Mac"
  public var id: String { rawValue }
}

/// Status of the Classic Mac build process.
public enum BuildStatus: Equatable, Sendable {
  case idle
  case building
  case cleaning
  case running
  case succeeded
  case failed(exitCode: Int32)

  public var isActive: Bool {
    switch self {
    case .building, .cleaning, .running: true
    default: false
    }
  }
}

/// Status of a preview dylib build (separate from the main build system).
public enum PreviewBuildStatus: Equatable, Sendable {
  case idle
  case building
  case succeeded
  case failed
}

@Reducer
public struct BeigeFeature {

  @ObservableState
  public struct State: Equatable {
    public var appInfo: AppInfo
    public var buildSettings = BuildSettings()
    /// The Classic SDK version the document pins ("sdk"), nil when unpinned.
    public var sdk: String?
    public var packages: [PackageReference] = []
    public var libraries: [String] = []
    public var generatesResources = true
    /// What the project builds: an application, extension or control panel.
    public var product: ProductKind = .application
    /// The project's C, C++, header and Rez files, relative to its folder (runtime-only).
    public var sourceFiles: [String] = []
    /// Which tab of the project editor is showing (runtime-only).
    public var projectEditorTab: ProjectEditorTab =
      UserDefaults.standard.string(forKey: "projectEditorTab").flatMap(ProjectEditorTab.init(rawValue:)) ?? .general
    /// The build setting Quick Help describes (runtime-only).
    public var selectedBuildSetting: BuildSettingInfo.Key?
    public var graphqlEditor: GraphQLEditorFeature.State
    public var menuEditor: MenuEditorFeature.State
    public var iconEditor = IconEditorFeature.State()
    public var windows: IdentifiedArrayOf<WindowDefinition>
    public var prototypeViews: IdentifiedArrayOf<ViewDefinition>
    public var actions: [ActionDefinition]
    public var bindings: [BindingDefinition]
    public var selection: DocumentSelection?
    public var omnibox: OmniboxFeature.State
    public var showingRezPreview: Bool

    // Runtime-only (not serialized in the document)
    public var documentURL: URL?
    /// Set when the project file changed on disk but couldn't be read; the
    /// editor keeps showing the last version that loaded.
    public var projectFileError: String?
    public var discoveredCpp: CppSourceParser.ParseResult?
    /// Set when a Store item was just made from a connection, so the
    /// outline starts renaming the selected row (runtime-only).
    public var renamingStoreItem = false

    // Build system (runtime-only)
    public var buildStatus: BuildStatus = .idle
    public var lastBuildDate: Date?
    public var buildLogLines: [String] = []
    /// Out-of-date tools and Beige Link Macs (see WorkspaceHealth).
    public var workspaceIssues: [ProjectIssue] = []
    /// Where the build has got to, for the toolbar (runtime-only).
    public var buildProgress = BuildProgress()
    /// Set when Run launched the app: the toolbar says it's running there.
    public var runningOn: String?
    /// Where the Run in progress will launch the app.
    var pendingRunTarget: String?
    public var showingBuildLog: Bool = false
    public var buildVariant: BuildVariant = .debug
    public var buildArch: BuildArch = .m68k
    public var deploymentTarget: DeploymentTarget = .emulator
    /// Where Run sends the app; also decides the architecture.
    public var runDestination: RunDestination = .default
    /// Which list the sidebar shows (runtime-only).
    public var navigatorTab: NavigatorTab = .project

    // Live preview (runtime-only)
    public var showingLivePreview: Bool = false
    public var livePreviewDylibPath: String?
    public var previewGeneration: Int = 0
    public var previewBuildStatus: PreviewBuildStatus = .idle
    public var previewBuildLogLines: [String] = []
    public var previewScreenSize: ClassicScreenSize = {
      if let name = UserDefaults.standard.string(forKey: "previewScreenSize"),
        let match = ClassicScreenSize.allPresets.first(where: { $0.name == name })
      {
        return match
      }
      return .macII13
    }()
    public var previewScale: CGFloat = {
      let saved = UserDefaults.standard.double(forKey: "previewScale")
      return saved > 0 ? saved : 2
    }()

    public init(
      appInfo: AppInfo = AppInfo(),
      graphqlEditor: GraphQLEditorFeature.State = GraphQLEditorFeature.State(),
      menuEditor: MenuEditorFeature.State = MenuEditorFeature.State(),
      windows: IdentifiedArrayOf<WindowDefinition> = [],
      prototypeViews: IdentifiedArrayOf<ViewDefinition> = [],
      actions: [ActionDefinition] = [],
      bindings: [BindingDefinition] = [],
      selection: DocumentSelection? = .app,
      omnibox: OmniboxFeature.State = OmniboxFeature.State(),
      showingRezPreview: Bool = false
    ) {
      self.appInfo = appInfo
      self.graphqlEditor = graphqlEditor
      self.menuEditor = menuEditor
      self.windows = windows
      self.prototypeViews = prototypeViews
      self.actions = actions
      self.bindings = bindings
      self.selection = selection
      self.omnibox = omnibox
      self.showingRezPreview = showingRezPreview
    }

    public var project: BeigeProject {
      BeigeProject(
        sdk: sdk,
        appInfo: appInfo,
        menus: Array(menuEditor.menus),
        windows: Array(windows),
        bindings: bindings,
        actions: actions,
        prototypeViews: Array(prototypeViews),
        graphql: graphqlEditor.config,
        buildSettings: buildSettings,
        packages: packages,
        libraries: libraries,
        icons: Array(iconEditor.icons),
        generatesResources: generatesResources,
        product: product
      )
    }

    public var generatedRez: String {
      RezGenerator.generate(from: project)
    }

    public var generatedResourceData: String {
      ResourceDataGenerator.generate(from: project)
    }

    public var generatedCpp: String {
      CppCodeGenerator.generate(
        from: project,
        stateTypeName: discoveredCpp?.stateTypeName,
        actionTypeName: discoveredCpp?.actionVariantName
      )
    }

    /// The TCA scaffold header (`Generated/<AppName>TCA.h`): the C++ state
    /// struct and action types for the document's bindings and actions, so
    /// a from-scratch app has something to wire. Schema only — the
    /// reducer is hand-written app code in `<AppName>Reducer.h` next to
    /// main.cpp, which main.cpp includes and passes to the store. Nil
    /// when the document declares neither.
    public var generatedTca: String? {
      TcaScaffoldGenerator.generate(
        from: project,
        stateTypeName: discoveredCpp?.stateTypeName,
        actionTypeName: discoveredCpp?.actionVariantName
      )
    }

    // MARK: - Convention-Based Paths

    /// Directory containing the `.beige` document.
    public var documentDirURL: URL? {
      documentURL?.deletingLastPathComponent()
    }

    /// Convention: `main.cpp` lives next to the `.beige` document.
    public var mainCppURL: URL? {
      documentDirURL?.appendingPathComponent("main.cpp")
    }

    /// Convention: generated files go in `Generated/` next to the document.
    /// Nil for an app that keeps its own resources, so nothing is written.
    public var generatedDirURL: URL? {
      generatesResources ? documentDirURL?.appendingPathComponent("Generated") : nil
    }

    /// Whether `main.cpp` exists next to the document.
    public var mainCppExists: Bool {
      guard let url = mainCppURL else { return false }
      return FileManager.default.fileExists(atPath: url.path)
    }

    // MARK: - Build System Paths

    /// The `retro68.sh` build script. Walks up from the document directory
    /// to find `bin/retro68.sh` (same approach as `findCodegenTool`).
    public var buildScriptPath: String? {
      if usesManagedBuild, let bundle = SetupLocations.bundleURL {
        return bundle.appendingPathComponent("project.sh").path
      }
      guard let docDir = documentDirURL else { return nil }
      var dir = docDir
      for _ in 0..<10 {
        let candidate = dir.appendingPathComponent("bin/retro68.sh").path
        if FileManager.default.isExecutableFile(atPath: candidate) {
          return candidate
        }
        dir = dir.deletingLastPathComponent()
      }
      return nil
    }

    /// Whether a CMakeLists.txt exists next to the document (i.e. this is a buildable app).
    public var isBuildable: Bool {
      guard let dir = documentDirURL else { return false }
      return FileManager.default.fileExists(
        atPath: dir.appendingPathComponent("CMakeLists.txt").path
      )
    }

    /// Whether the app has a live preview entry point: a `preview_main.cpp`
    /// next to the document, or `createPreviewApp()` in its `main.cpp`, where
    /// an app that runs its own code in the preview keeps it.
    public var hasPreviewMain: Bool {
      guard let dir = documentDirURL else { return false }
      if FileManager.default.fileExists(atPath: dir.appendingPathComponent("preview_main.cpp").path) {
        return true
      }
      let main = (try? String(contentsOf: dir.appendingPathComponent("main.cpp"), encoding: .utf8)) ?? ""
      return main.contains("createPreviewApp(")
    }

    /// Path to `Classic/Preview/CMakeLists.txt`, found by walking up from the document directory.
    public var previewCMakePath: URL? {
      guard let docDir = documentDirURL else { return nil }
      var dir = docDir
      for _ in 0..<10 {
        let candidate = dir.appendingPathComponent("Classic/Preview/CMakeLists.txt")
        if FileManager.default.fileExists(atPath: candidate.path) {
          return dir.appendingPathComponent("Classic/Preview")
        }
        dir = dir.deletingLastPathComponent()
      }
      return nil
    }

    /// Whether the live preview infrastructure is available (preview_main.cpp + CMake project).
    /// Built with Workspace Setup's toolchain and project script: SDK projects,
    /// and plain Retro68 projects that keep their own resources.
    public var usesManagedBuild: Bool { usesInstalledSDK || !generatesResources }

    public var usesInstalledSDK: Bool {
      guard let directory = documentDirURL,
        let cmake = try? String(contentsOf: directory.appendingPathComponent("CMakeLists.txt"), encoding: .utf8)
      else { return false }
      return cmake.contains("CLASSIC_SDK_ROOT")
    }

    public var isPreviewable: Bool {
      hasPreviewMain && (usesInstalledSDK ? SetupLocations.manifest != nil : previewCMakePath != nil)
    }

    /// Path to ChicagoFLF.ttf, found relative to the repo root.
    public var chicagoFontPath: String? {
      if usesInstalledSDK, let manifest = SetupLocations.manifest { return manifest.fontFile }
      guard let docDir = documentDirURL else { return nil }
      var dir = docDir
      for _ in 0..<10 {
        let candidate = dir.appendingPathComponent(
          "Package/BeigeKit/Sources/ClassicRendering/Resources/ChicagoFLF.ttf"
        )
        if FileManager.default.fileExists(atPath: candidate.path) {
          return candidate.path
        }
        dir = dir.deletingLastPathComponent()
      }
      return nil
    }

    /// Extra flags for `retro68.sh` based on current variant and arch selections.
    public var buildFlags: String {
      var flags: [String] = []
      if buildVariant == .release { flags.append("--release") }
      if buildArch == .ppc { flags.append("--ppc") }
      return flags.joined(separator: " ")
    }

    // MARK: - Selection Helpers

    /// The window ID derived from the current selection, if any.
    public var selectedWindowId: String? {
      switch selection {
      case .window(let id): id
      case .view(let windowId, _): windowId
      default: nil
      }
    }

    /// The currently selected window definition.
    public var selectedWindow: WindowDefinition? {
      guard let id = selectedWindowId else { return nil }
      return windows[id: id]
    }

    /// The currently selected view definition, if a view is selected.
    public var selectedView: ViewDefinition? {
      switch selection {
      case .view(let windowId, let viewId):
        guard let window = windows[id: windowId] else { return nil }
        return findView(id: viewId, in: window.views)
      case .prototypeView(let id):
        return prototypeViews[id: id]
      default:
        return nil
      }
    }
  }

  public enum Action: BindableAction {
    // App info
    case appInfoNameChanged(String)
    case productChanged(ProductKind)
    case appInfoCreatorChanged(String)
    case appInfoPreferredMemoryChanged(Int)
    case appInfoMinimumMemoryChanged(Int)
    case buildSettingsChanged(BuildSettings)
    case packagesChanged([PackageReference])
    case sdkPinChanged(String?)
    case scanSourceFiles
    case sourceFilesScanned([String])
    /// Checks the workspace now and whenever WorkspaceHealth says it changed.
    case watchWorkspace
    case workspaceChecked([ProjectIssue])

    // Binding
    case binding(BindingAction<State>)

    // Navigation
    case selectionChanged(DocumentSelection?)

    // Window management
    case addWindow
    case deleteWindow(id: String)
    case renameWindow(id: String, title: String)
    case resizeWindow(id: String, width: Int, height: Int)
    case windowStyleChanged(id: String, style: WindowStyle)

    // View mutations (scoped to a window)
    case addRootView(windowId: String, type: ViewType)
    case insertChild(windowId: String, parentId: String, type: ViewType)
    case deleteView(windowId: String, viewId: String)
    case renameView(windowId: String, viewId: String, name: String)
    case moveView(windowId: String, viewId: String, newParentId: String?, index: Int)
    case moveViewToWindow(
      viewId: String, sourceWindowId: String,
      targetWindowId: String, newParentId: String?, index: Int
    )
    case reorderWindow(id: String, index: Int)

    // Prototype view mutations (project-level, outside windows)
    case addPrototypeView(type: ViewType)
    case deletePrototypeView(id: String)
    case renamePrototypeView(id: String, name: String)
    case updatePrototypeViewProperties(viewId: String, properties: ViewProperties)
    case updatePrototypeViewLayout(viewId: String, layout: YogaLayout)

    case updateProperties(windowId: String, viewId: String, properties: ViewProperties)
    case updateLayout(windowId: String, viewId: String, layout: YogaLayout)
    case updateActionId(windowId: String, viewId: String, actionId: String?)
    case updateBindingId(windowId: String, viewId: String, bindingId: String?)

    // Connections (see Connections.swift)
    case connect(ConnectionSource, PlugKind, ConnectionTarget)
    case connectTwoWay(ConnectionSource, bindingId: String)
    case disconnect(ConnectionSource, PlugKind)
    case newActionFromPlug(ConnectionSource, PlugKind)
    case declareStateField
    case declareAction
    case renameAction(id: String, name: String)
    case renameStateField(id: String, name: String)
    case updateActionFields(id: String, fields: [CppField])
    case updateStateFieldType(id: String, type: BindingDefinition.BindingType)
    case deleteAction(id: String)
    case deleteStateField(id: String)
    case storeRenameStarted

    // OmniBox
    case showOmnibox
    case omnibox(OmniboxFeature.Action)

    // Scoped children
    case graphqlEditor(GraphQLEditorFeature.Action)
    case menuEditor(MenuEditorFeature.Action)
    case iconEditor(IconEditorFeature.Action)

    // Toolbar
    case rezPreviewButtonTapped
    case exportRezButtonTapped

    // Document URL (set by the app wrapper when the document opens)
    case setDocumentURL(URL?)

    // C++ source scanning (convention-based: main.cpp next to document)
    case scanCppSource
    case cppSourceScanned(CppSourceParser.ParseResult)
    case syncActionsFromCpp
    case syncBindingsFromCpp

    // Watcher for external edits to the .beige file (agents, git, editors)
    case startProjectFileWatcher
    case projectFileReloaded(BeigeProject)
    case projectFileFailedToLoad(String)
    case projectFileErrorDismissed

    // File watcher for main.cpp
    case startFileWatcher
    case stopFileWatcher
    case fileWatcherDetectedChange

    // Auto-write generated files
    case projectDidChange
    case writeGeneratedFiles
    case generatedFilesWritten

    // Delete / duplicate selected item
    case deleteSelected
    case duplicateSelected

    // Build system
    case buildButtonTapped
    case cleanButtonTapped
    case runButtonTapped
    case cancelBuildButtonTapped
    /// `remember` adds it to the shared recents (not when restoring a project's choice).
    case runDestinationSelected(RunDestination, remember: Bool = true)
    case buildLogToggled
    case clearBuildLog
    case buildOutputReceived([String])
    case buildCompleted(exitCode: Int32)
    case cleanCompleted(exitCode: Int32)

    // Live preview
    case previewButtonTapped
    case previewRebuildTriggered
    /// Watches a developer SDK checkout so SDK edits rebuild the live preview.
    case startSDKWatcher(URL)
    case sdkSourcesChanged
    case previewBuildCompleted(dylibPath: String)
    case previewBuildFailed
    case previewBuildOutputReceived([String])
    case previewScreenSizeChanged(ClassicScreenSize)
    case previewScaleChanged(CGFloat)
    case dismissPreview
  }

  public init() {}

  public var body: some ReducerOf<Self> {
    BindingReducer()

    Scope(state: \.graphqlEditor, action: \.graphqlEditor) {
      GraphQLEditorFeature()
    }

    Scope(state: \.menuEditor, action: \.menuEditor) {
      MenuEditorFeature()
    }

    Scope(state: \.iconEditor, action: \.iconEditor) {
      IconEditorFeature()
    }

    Scope(state: \.omnibox, action: \.omnibox) {
      OmniboxFeature()
    }

    Reduce { state, action in
      switch action {
      // MARK: - App Info

      case let .appInfoNameChanged(name):
        state.appInfo.name = name
        return .send(.projectDidChange)

      case let .productChanged(product):
        state.product = product
        return .send(.projectDidChange)

      case let .appInfoCreatorChanged(creator):
        state.appInfo.creator = creator
        return .send(.projectDidChange)

      case let .appInfoPreferredMemoryChanged(bytes):
        state.appInfo.preferredMemory = bytes
        return .send(.projectDidChange)

      case let .appInfoMinimumMemoryChanged(bytes):
        state.appInfo.minimumMemory = bytes
        return .send(.projectDidChange)

      case let .buildSettingsChanged(settings):
        state.buildSettings = settings.normalized()
        return .send(.projectDidChange)

      case let .packagesChanged(packages):
        state.packages = packages
        return .send(.projectDidChange)

      case let .sdkPinChanged(sdk):
        state.sdk = sdk
        return .send(.projectDidChange)

      case .watchWorkspace:
        return .run { send in
          await send(.workspaceChecked(WorkspaceHealth.issues()))
          for await _ in NotificationCenter.default.notifications(named: WorkspaceHealth.changed) {
            await send(.workspaceChecked(WorkspaceHealth.issues()))
          }
        }
        .cancellable(id: CancelID.workspace, cancelInFlight: true)

      case let .workspaceChecked(issues):
        state.workspaceIssues = issues
        return .none

      case .scanSourceFiles:
        guard let folder = state.documentDirURL else { return .none }
        return .run { send in
          await send(.sourceFilesScanned(scanSourceFiles(in: folder)))
        }

      case let .sourceFilesScanned(files):
        guard files != state.sourceFiles else { return .none }
        state.sourceFiles = files
        if case .sourceFile(let path) = state.selection, !files.contains(path) { state.selection = .sources }
        return .none

      // MARK: - Binding

      case .binding:
        return .none

      // MARK: - Selection

      case let .selectionChanged(selection):
        state.selection = selection
        // Sync menu selection with the menu editor
        switch selection {
        case .menu(let id):
          state.menuEditor.selectedMenuId = id
          state.menuEditor.selectedItemId = nil
        case .menuItem(let menuId, let itemId):
          state.menuEditor.selectedMenuId = menuId
          state.menuEditor.selectedItemId = itemId
        default:
          break
        }
        // The icon editor draws the selected icon.
        if case .icon(let id) = selection {
          return .send(.iconEditor(.selectIcon(id)))
        } else if case .icons = selection {
          return .send(.iconEditor(.selectIcon(nil)))
        }
        // Sync API operation selection with the graphql editor
        if case .apiOperation(let id) = selection {
          return .send(.graphqlEditor(.selectOperation(id: id)))
        } else if case .api = selection {
          return .send(.graphqlEditor(.selectOperation(id: nil)))
        }
        return .none

      // MARK: - Window Management

      case .addWindow:
        let window = WindowDefinition(
          title: "Window \(state.windows.count + 1)"
        )
        state.windows.append(window)
        state.selection = .window(id: window.id)
        return .send(.projectDidChange)

      case let .deleteWindow(id):
        state.windows.remove(id: id)
        if state.selectedWindowId == id {
          state.selection = .app
        }
        return .send(.projectDidChange)

      case let .renameWindow(id, title):
        state.windows[id: id]?.title = title
        return .send(.projectDidChange)

      case let .resizeWindow(id, width, height):
        state.windows[id: id]?.width = width
        state.windows[id: id]?.height = height
        return .send(.projectDidChange)

      case let .windowStyleChanged(id, style):
        state.windows[id: id]?.style = style == .document ? nil : style
        return .send(.projectDidChange)

      // MARK: - View Mutations

      case let .addRootView(windowId, type):
        let view = ViewDefinition(type: type, name: state.newViewName(for: type))
        state.windows[id: windowId]?.views.append(view)
        state.selection = .view(windowId: windowId, viewId: view.id)
        return .send(.projectDidChange)

      case let .insertChild(windowId, parentId, type):
        let child = ViewDefinition(type: type, name: state.newViewName(for: type))
        if var views = state.windows[id: windowId]?.views {
          mutateView(id: parentId, in: &views) { parent in
            parent.children.append(child)
          }
          state.windows[id: windowId]?.views = views
        }
        state.selection = .view(windowId: windowId, viewId: child.id)
        return .send(.projectDidChange)

      case let .deleteView(windowId, viewId):
        if var views = state.windows[id: windowId]?.views {
          removeView(id: viewId, from: &views)
          // Clear dangling prototype cell references to the deleted view
          clearPrototypeReferences(to: viewId, in: &views)
          state.windows[id: windowId]?.views = views
        }
        if case .view(windowId, viewId) = state.selection {
          state.selection = .window(id: windowId)
        }
        return .send(.projectDidChange)

      case let .renameView(windowId, viewId, name):
        if var views = state.windows[id: windowId]?.views {
          mutateView(id: viewId, in: &views) { view in
            view.name = name
          }
          state.windows[id: windowId]?.views = views
        }
        return .send(.projectDidChange)

      case let .moveView(windowId, viewId, newParentId, index):
        guard var views = state.windows[id: windowId]?.views else { return .none }
        guard let extracted = extractView(id: viewId, from: &views) else { return .none }
        if let parentId = newParentId {
          mutateView(id: parentId, in: &views) { parent in
            let clampedIndex = min(index, parent.children.count)
            parent.children.insert(extracted, at: clampedIndex)
          }
        } else {
          let clampedIndex = min(index, views.count)
          views.insert(extracted, at: clampedIndex)
        }
        state.windows[id: windowId]?.views = views
        return .send(.projectDidChange)

      case let .moveViewToWindow(viewId, sourceWindowId, targetWindowId, newParentId, index):
        guard var sourceViews = state.windows[id: sourceWindowId]?.views else { return .none }
        guard let extracted = extractView(id: viewId, from: &sourceViews) else { return .none }
        state.windows[id: sourceWindowId]?.views = sourceViews

        if let parentId = newParentId {
          if var targetViews = state.windows[id: targetWindowId]?.views {
            mutateView(id: parentId, in: &targetViews) { parent in
              let clampedIndex = min(index, parent.children.count)
              parent.children.insert(extracted, at: clampedIndex)
            }
            state.windows[id: targetWindowId]?.views = targetViews
          }
        } else {
          let clampedIndex = min(index, state.windows[id: targetWindowId]?.views.count ?? 0)
          state.windows[id: targetWindowId]?.views.insert(extracted, at: clampedIndex)
        }
        state.selection = .view(windowId: targetWindowId, viewId: viewId)
        return .send(.projectDidChange)

      case let .reorderWindow(id, index):
        guard let currentIndex = state.windows.index(id: id) else { return .none }
        let window = state.windows.remove(at: currentIndex)
        let clampedIndex = min(index, state.windows.count)
        state.windows.insert(window, at: clampedIndex)
        return .send(.projectDidChange)

      // MARK: - Prototype View Mutations

      case let .addPrototypeView(type):
        let view = ViewDefinition(type: type, name: state.newViewName(for: type))
        state.prototypeViews.append(view)
        state.selection = .prototypeView(id: view.id)
        return .send(.projectDidChange)

      case let .deletePrototypeView(id):
        state.prototypeViews.remove(id: id)
        // Clear dangling prototype cell references across all windows
        for index in state.windows.indices {
          clearPrototypeReferences(to: id, in: &state.windows[index].views)
        }
        if case .prototypeView(id) = state.selection {
          state.selection = .prototypeViews
        }
        return .send(.projectDidChange)

      case let .renamePrototypeView(id, name):
        state.prototypeViews[id: id]?.name = name
        return .send(.projectDidChange)

      case let .updatePrototypeViewProperties(viewId, properties):
        state.prototypeViews[id: viewId]?.properties = properties
        return .send(.projectDidChange)

      case let .updatePrototypeViewLayout(viewId, layout):
        state.prototypeViews[id: viewId]?.layout = layout
        return .send(.projectDidChange)

      case let .updateProperties(windowId, viewId, properties):
        if var views = state.windows[id: windowId]?.views {
          mutateView(id: viewId, in: &views) { view in
            view.properties = properties
          }
          state.windows[id: windowId]?.views = views
        }
        return .send(.projectDidChange)

      case let .updateLayout(windowId, viewId, layout):
        if var views = state.windows[id: windowId]?.views {
          mutateView(id: viewId, in: &views) { view in
            view.layout = layout
          }
          state.windows[id: windowId]?.views = views
        }
        return .send(.projectDidChange)

      case let .updateActionId(windowId, viewId, actionId):
        if var views = state.windows[id: windowId]?.views {
          mutateView(id: viewId, in: &views) { view in
            view.actionId = actionId
          }
          state.windows[id: windowId]?.views = views
        }
        return .send(.projectDidChange)

      case let .updateBindingId(windowId, viewId, bindingId):
        if var views = state.windows[id: windowId]?.views {
          mutateView(id: viewId, in: &views) { view in
            view.bindingId = bindingId
          }
          state.windows[id: windowId]?.views = views
        }
        return .send(.projectDidChange)

      // MARK: - Connections

      case let .connect(source, plug, target):
        state.connect(source, plug, to: target)
        return .send(.projectDidChange)

      case let .connectTwoWay(source, bindingId):
        state.connectTwoWay(source, bindingId: bindingId)
        return .send(.projectDidChange)

      case let .disconnect(source, plug):
        state.disconnect(source, plug)
        return .send(.projectDidChange)

      case let .newActionFromPlug(source, plug):
        guard let id = state.newAction(for: source, plug) else { return .none }
        state.selection = .storeAction(id: id)
        state.renamingStoreItem = true
        return .send(.projectDidChange)

      case .declareStateField:
        guard let id = state.declareStateField(named: "value", type: .text) else { return .none }
        state.selection = .storeStateField(id: id)
        state.renamingStoreItem = true
        return .send(.projectDidChange)

      case .declareAction:
        guard let id = state.declareAction(named: "Action", fields: []) else { return .none }
        state.selection = .storeAction(id: id)
        state.renamingStoreItem = true
        return .send(.projectDidChange)

      case let .renameAction(id, name):
        if let newId = state.renameAction(id: id, to: name), case .storeAction(id) = state.selection {
          state.selection = .storeAction(id: newId)
        }
        return .send(.projectDidChange)

      case let .renameStateField(id, name):
        if let newId = state.renameStateField(id: id, to: name), case .storeStateField(id) = state.selection {
          state.selection = .storeStateField(id: newId)
        }
        return .send(.projectDidChange)

      case let .updateActionFields(id, fields):
        state.updateActionFields(id: id, fields: fields)
        return .send(.projectDidChange)

      case let .updateStateFieldType(id, type):
        state.updateStateFieldType(id: id, type: type)
        return .send(.projectDidChange)

      case let .deleteAction(id):
        state.deleteAction(id: id)
        if case .storeAction(id) = state.selection { state.selection = .storeGroup(.actions) }
        return .send(.projectDidChange)

      case let .deleteStateField(id):
        state.deleteStateField(id: id)
        if case .storeStateField(id) = state.selection { state.selection = .storeGroup(.state) }
        return .send(.projectDidChange)

      case .storeRenameStarted:
        state.renamingStoreItem = false
        return .none

      // MARK: - OmniBox

      case .showOmnibox:
        ComponentOmnibox.present(&state.omnibox)
        return .none

      case let .omnibox(.delegate(.search(query))):
        state.omnibox.receive(query: query, sections: ComponentOmnibox.sections(matching: query))
        return .none

      case let .omnibox(.delegate(.selected(item, _))):
        guard let viewType = ComponentOmnibox.viewType(for: item) else { return .none }

        switch state.selection {
        case .view(let windowId, let viewId):
          if let window = state.windows[id: windowId],
            let selectedView = findView(id: viewId, in: window.views),
            selectedView.type.isContainer
          {
            return .send(
              .insertChild(
                windowId: windowId, parentId: viewId, type: viewType
              ))
          } else {
            return .send(.addRootView(windowId: windowId, type: viewType))
          }

        case .window(let windowId):
          return .send(.addRootView(windowId: windowId, type: viewType))

        case .prototypeViews, .prototypeView:
          return .send(.addPrototypeView(type: viewType))

        default:
          if let firstWindow = state.windows.first {
            return .send(.addRootView(windowId: firstWindow.id, type: viewType))
          }
          return .none
        }

      case .omnibox:
        return .none

      // MARK: - Scoped Children

      case .graphqlEditor(.delegate(.configChanged)):
        return .send(.projectDidChange)

      case .graphqlEditor:
        return .none

      case .iconEditor:
        // Adding or deleting an icon moves the editor's selection; follow it.
        switch state.selection {
        case .icons, .icon:
          let selection: DocumentSelection = state.iconEditor.selectedIconID.map { .icon(id: $0) } ?? .icons
          if selection != state.selection { state.selection = selection }
        default:
          break
        }
        return .none

      case .menuEditor:
        // Menu editor actions can change its own selection (add, delete);
        // keep the document selection in step while a menu node is selected.
        switch state.selection {
        case .menuBar, .menu, .menuItem:
          if let menuId = state.menuEditor.selectedMenuId, state.menuEditor.menus[id: menuId] != nil {
            if let itemId = state.menuEditor.selectedItemId {
              state.selection = .menuItem(menuId: menuId, itemId: itemId)
            } else {
              state.selection = .menu(id: menuId)
            }
          } else {
            state.selection = .menuBar
          }
        default:
          break
        }
        return .send(.projectDidChange)

      // MARK: - Toolbar

      case .rezPreviewButtonTapped:
        state.showingRezPreview.toggle()
        return .none

      case .exportRezButtonTapped:
        return .none

      // MARK: - Document URL

      case let .setDocumentURL(url):
        state.documentURL = url
        // Propagate document directory to graphql editor
        state.graphqlEditor.documentDirURL = state.documentDirURL

        var effects: [Effect<Action>] = []
        // For the Projects window's Recent section: when each project was last opened.
        if let url { effects.append(.run { _ in RecentProjects.recordOpened(url) }) }

        if url != nil {
          effects.append(.send(.startProjectFileWatcher))
          effects.append(.send(.scanSourceFiles))
          // A managed SDK never changes under the project; a developer
          // checkout does, and SDK edits should show up in the preview.
          if state.usesInstalledSDK, let manifest = SetupLocations.manifest, manifest.sdkMode != .managed {
            effects.append(.send(.startSDKWatcher(URL(fileURLWithPath: manifest.sdkRoot))))
          }
        }

        // Auto-scan and start watching if main.cpp exists
        if url != nil, state.mainCppExists {
          effects.append(.send(.scanCppSource))
          effects.append(.send(.startFileWatcher))
        }

        // Migrate operations from legacy JSON to individual files
        if !state.graphqlEditor.config.operations.isEmpty {
          effects.append(.send(.graphqlEditor(.migrateOperationsToFiles)))
        }

        // Load operations from graphql/ directory
        effects.append(.send(.graphqlEditor(.loadOperationsFromDirectory)))

        // Start watching graphql/ directory for external changes
        effects.append(.send(.graphqlEditor(.startDirectoryWatcher)))

        // Check if schema file already exists on disk
        if let schemaURL = state.graphqlEditor.schemaFileURL,
          FileManager.default.fileExists(atPath: schemaURL.path)
        {
          state.graphqlEditor.isSchemaLoaded = true
        }

        return effects.isEmpty ? .none : .merge(effects)

      // MARK: - C++ Source Scanning

      case .scanCppSource:
        guard let docDir = state.documentDirURL else { return .none }
        let dirURL = docDir
        return .run { send in
          let sources = collectHeaderSources(in: dirURL)
          guard !sources.isEmpty else { return }
          let concatenated = sources.joined(separator: "\n\n")
          let result = CppSourceParser.parse(concatenated)
          await send(.cppSourceScanned(result))
        }

      case let .cppSourceScanned(result):
        // Nothing discovered: the app's headers declare no TCA schema
        // (for example, only a hand-written reducer next to main.cpp).
        // Leave the document's actions and bindings alone.
        guard !result.actions.isEmpty || !result.stateFields.isEmpty else { return .none }
        state.discoveredCpp = result
        // Auto-sync actions and bindings from discovered C++
        return .merge(
          .send(.syncActionsFromCpp),
          .send(.syncBindingsFromCpp)
        )

      case .syncActionsFromCpp:
        guard let discovered = state.discoveredCpp else { return .none }
        // Build old→new ID mapping so we can update views that reference old action IDs.
        let oldActionsByType = Dictionary(
          state.actions.map { ($0.cppTypeName, $0.id) },
          uniquingKeysWith: { first, _ in first }
        )
        let newActions = discovered.actions.map { actionInfo in
          ActionDefinition(
            id: actionInfo.name.lowercasedFirst(),
            description: actionInfo.name,
            cppTypeName: actionInfo.name,
            cppFields: actionInfo.fields.map { CppField(name: $0.name, cppType: $0.cppType) },
            reducerNamespace: actionInfo.namespace
          )
        }
        var idMapping: [String: String] = [:]
        for action in newActions {
          if let oldId = oldActionsByType[action.cppTypeName], oldId != action.id {
            idMapping[oldId] = action.id
          }
        }
        state.actions = newActions
        // Remap view actionIds to match new action definition IDs.
        if !idMapping.isEmpty {
          for index in state.windows.indices {
            remapActionIds(idMapping, in: &state.windows[index].views)
          }
        }
        return .send(.projectDidChange)

      case .syncBindingsFromCpp:
        guard let discovered = state.discoveredCpp else { return .none }
        // Build old→new ID mapping so we can update views that reference old binding IDs.
        let oldBindingsById = Dictionary(
          state.bindings.map { ($0.cppStateField, $0.id) },
          uniquingKeysWith: { first, _ in first }
        )
        // The document's own half of a binding: C++ declares the field, the
        // document says which action its edits send. Keep it across rescans.
        let changeActions = Dictionary(
          state.bindings.compactMap { b in b.changeActionId.map { (b.cppStateField, $0) } },
          uniquingKeysWith: { first, _ in first }
        )
        let newBindings = discovered.stateFields.map { field in
          let stateField = field.statePath ?? field.name
          return BindingDefinition(
            id: field.name,
            type: field.bindingType,
            description: "\(field.cppType) \(field.name)",
            cppStateField: stateField,
            changeActionId: changeActions[stateField]
          )
        }
        var idMapping: [String: String] = [:]
        for binding in newBindings {
          if let oldId = oldBindingsById[binding.cppStateField], oldId != binding.id {
            idMapping[oldId] = binding.id
          }
        }
        state.bindings = newBindings
        // Remap view bindingIds to match new binding definition IDs.
        if !idMapping.isEmpty {
          for index in state.windows.indices {
            remapBindingIds(idMapping, in: &state.windows[index].views)
          }
        }
        return .send(.projectDidChange)

      // MARK: - Project File Watcher

      case .startProjectFileWatcher:
        guard let url = state.documentURL else { return .none }
        return .run { send in
          for await _ in fileChanges(at: url) {
            // Let the writer finish; a burst of events collapses because
            // unchanged contents are ignored on arrival.
            try await Task.sleep(for: .milliseconds(200))
            guard let data = try? Data(contentsOf: url) else { continue }
            do {
              let project = try BeigeProject.load(from: data)
              await acknowledgeExternalChange(to: url)
              await send(.projectFileReloaded(project))
            } catch {
              await send(.projectFileFailedToLoad(error.localizedDescription))
            }
          }
        }
        .cancellable(id: CancelID.projectFileWatcher, cancelInFlight: true)

      case let .projectFileReloaded(project):
        state.projectFileError = nil
        // Our own saves land here too; they match the current state.
        guard state.withOperationsKept(project) != state.project else { return .none }
        state.replaceProject(with: project)
        return .none

      case let .projectFileFailedToLoad(message):
        state.projectFileError = message
        return .none

      case .projectFileErrorDismissed:
        state.projectFileError = nil
        return .none

      // MARK: - File Watcher

      case .startFileWatcher:
        guard let mainCppURL = state.mainCppURL else { return .none }
        let path = mainCppURL.path
        return .run { send in
          let fd = open(path, O_EVTONLY)
          guard fd >= 0 else { return }
          let stream = AsyncStream<Void> { continuation in
            let source = DispatchSource.makeFileSystemObjectSource(
              fileDescriptor: fd,
              eventMask: [.write, .rename, .delete],
              queue: DispatchQueue.global()
            )
            source.setEventHandler { continuation.yield() }
            source.setCancelHandler {
              close(fd)
              continuation.finish()
            }
            continuation.onTermination = { @Sendable _ in source.cancel() }
            source.resume()
          }
          for await _ in stream {
            try await Task.sleep(for: .milliseconds(300))
            await send(.fileWatcherDetectedChange)
          }
        }
        .cancellable(id: CancelID.fileWatcher, cancelInFlight: true)

      case .stopFileWatcher:
        return .cancel(id: CancelID.fileWatcher)

      case .fileWatcherDetectedChange:
        return .send(.scanCppSource)

      // MARK: - Auto-Write Generated Files

      case .projectDidChange:
        // Debounce so rapid edits are batched into a single write.
        // The preview rebuild is triggered from .generatedFilesWritten (not here)
        // to guarantee files are on disk before cmake starts.
        return .send(.writeGeneratedFiles)
          .debounce(id: CancelID.writeDebounce, for: .seconds(1.0), scheduler: DispatchQueue.main)

      case .writeGeneratedFiles:
        guard let generatedDir = state.generatedDirURL else { return .none }
        let rezSource = state.generatedRez
        let cppSource = state.generatedCpp
        let tcaSource = state.generatedTca
        let resourceDataSource = state.generatedResourceData
        let appName = state.appInfo.name
        let hasCpp = state.discoveredCpp != nil

        return .run { send in
          try writeGeneratedSources(
            to: generatedDir,
            rez: rezSource,
            cpp: cppSource,
            tca: tcaSource,
            hasDiscoveredSchema: hasCpp,
            resourceData: resourceDataSource,
            appName: appName
          )
          await send(.generatedFilesWritten)
        } catch: { _, _ in
        }

      case let .startSDKWatcher(sdk):
        return .run { send in
          for await _ in directoryChanges(at: sdk) {
            await send(.sdkSourcesChanged)
          }
        }
        .cancellable(id: CancelID.sdkWatcher, cancelInFlight: true)

      case .sdkSourcesChanged:
        guard state.showingLivePreview else { return .none }
        return .send(.previewRebuildTriggered)
          .debounce(id: CancelID.sdkRebuildDebounce, for: .seconds(0.5), scheduler: DispatchQueue.main)

      case .generatedFilesWritten:
        if state.showingLivePreview {
          return .send(.previewRebuildTriggered)
        }
        return .none

      // MARK: - Delete Selected

      case .deleteSelected:
        switch state.selection {
        case .window(let id):
          return .send(.deleteWindow(id: id))
        case .view(let windowId, let viewId):
          return .send(.deleteView(windowId: windowId, viewId: viewId))
        case .prototypeView(let id):
          return .send(.deletePrototypeView(id: id))
        case .menu:
          return .send(.menuEditor(.deleteMenuButtonTapped))
        case .menuItem:
          return .send(.menuEditor(.deleteItemButtonTapped))
        case .storeStateField(let id):
          return .send(.deleteStateField(id: id))
        case .storeAction(let id):
          return .send(.deleteAction(id: id))
        default:
          return .none
        }

      // MARK: - Duplicate Selected

      case .duplicateSelected:
        switch state.selection {
        case .window(let id):
          guard let window = state.windows[id: id] else { return .none }
          var taken = Set(state.allViewNames)
          let copiedViews = window.views.map { view in
            var copy = deepCopyView(view)
            renameUniquely(&copy, taken: &taken)
            return copy
          }
          let newWindow = WindowDefinition(
            title: window.title + " Copy",
            width: window.width,
            height: window.height,
            views: copiedViews
          )
          if let index = state.windows.index(id: id) {
            state.windows.insert(newWindow, at: state.windows.index(after: index))
          } else {
            state.windows.append(newWindow)
          }
          state.selection = .window(id: newWindow.id)
          return .send(.projectDidChange)

        case .view(let windowId, let viewId):
          guard var views = state.windows[id: windowId]?.views,
            let original = findView(id: viewId, in: views)
          else { return .none }
          var clone = deepCopyView(original)
          var taken = Set(state.allViewNames)
          renameUniquely(&clone, taken: &taken)
          insertAfterView(id: viewId, clone: clone, in: &views)
          state.windows[id: windowId]?.views = views
          state.selection = .view(windowId: windowId, viewId: clone.id)
          return .send(.projectDidChange)

        case .prototypeView(let id):
          guard let original = state.prototypeViews[id: id] else { return .none }
          var clone = deepCopyView(original)
          var taken = Set(state.allViewNames)
          renameUniquely(&clone, taken: &taken)
          state.prototypeViews.append(clone)
          state.selection = .prototypeView(id: clone.id)
          return .send(.projectDidChange)

        default:
          return .none
        }

      // MARK: - Build System

      case .buildButtonTapped:
        guard !state.buildStatus.isActive else { return .none }
        guard let scriptPath = state.buildScriptPath,
          let appDir = state.documentDirURL
        else {
          state.showingBuildLog = true
          state.buildLogLines = ["Open \(AppBrand.name) → Workspace Setup to configure the build tools."]
          return .none
        }
        state.buildStatus = .building
        state.buildLogLines = []
        state.buildProgress = BuildProgress()
        state.runningOn = nil
        let appDirPath = appDir.path
        let flags = state.buildFlags
        let generatedDir = state.generatedDirURL
        let rezSource = state.generatedRez
        let cppSource = state.generatedCpp
        let tcaSource = state.generatedTca
        let resourceDataSource = state.generatedResourceData
        let appName = state.appInfo.name
        let hasCpp = state.discoveredCpp != nil
        let documentURL = state.documentURL
        let project = state.project
        let checkLimits = state.buildSettings.resolvedCheckLaunchLimits
        return .run { send in
          // Save the .beige document so CMake picks up the latest state
          if let docURL = documentURL {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(project)
            try data.write(to: docURL, options: .atomic)
          }
          // Write generated sources before building
          if let genDir = generatedDir {
            try writeGeneratedSources(
              to: genDir,
              rez: rezSource,
              cpp: cppSource,
              tca: tcaSource,
              hasDiscoveredSchema: hasCpp,
              resourceData: resourceDataSource,
              appName: appName
            )
          }
          let exitCode = await runBuildScript(
            scriptPath, command: "build", appDir: appDirPath, flags: flags, send: send
          )
          if exitCode == 0 {
            await analyze68kBinary(appDir: appDirPath, flags: flags, enabled: checkLimits, send: send)
          }
          await send(.buildCompleted(exitCode: exitCode))
        }
        .cancellable(id: CancelID.buildProcess, cancelInFlight: true)

      case .cleanButtonTapped:
        guard !state.buildStatus.isActive else { return .none }
        guard let scriptPath = state.buildScriptPath,
          let appDir = state.documentDirURL
        else { return .none }
        state.buildStatus = .cleaning
        state.buildLogLines = []
        state.buildProgress = BuildProgress(stage: "Cleaning")
        state.runningOn = nil
        let appDirPath = appDir.path
        let flags = state.buildFlags
        return .run { send in
          let exitCode = await runBuildScript(
            scriptPath, command: "clean", appDir: appDirPath, flags: flags, send: send
          )
          await send(.cleanCompleted(exitCode: exitCode))
        }
        .cancellable(id: CancelID.buildProcess, cancelInFlight: true)

      case let .runDestinationSelected(destination, remember):
        state.runDestination = destination
        @Shared(.devices) var devices
        switch destination {
        case .emulator(let id):
          state.deploymentTarget = .emulator
          let kind = devices.emulators.first { $0.id == id }?.kind ?? .basiliskII
          state.buildArch = kind == .basiliskII ? .m68k : .ppc
        case .device(let id):
          state.deploymentTarget = .realMac
          state.buildArch = devices.realDevices.first { $0.id == id }?.buildArch ?? .m68k
        case .anyMac(let arch):
          state.buildArch = arch
        case .livePreview:
          break
        }
        if remember { RunDestination.remember(destination) }
        return .none

      case .runButtonTapped:
        guard !state.buildStatus.isActive else { return .none }
        switch state.runDestination {
        case .livePreview:
          return .send(.previewButtonTapped)
        case .anyMac:
          return .send(.buildButtonTapped)
        case .emulator(let id) where id != EmulatorMachine.managedID:
          state.showingBuildLog = true
          state.buildLogLines = ["Run uses the \(AppBrand.name) Emulator for now. Choose it as the destination, or Build for any 68K Mac."]
          return .none
        default:
          break
        }
        guard let scriptPath = state.buildScriptPath,
          let appDir = state.documentDirURL
        else {
          state.showingBuildLog = true
          state.buildLogLines = ["Open \(AppBrand.name) → Workspace Setup to configure the build tools."]
          return .none
        }
        state.buildStatus = .building
        state.buildLogLines = []
        state.buildProgress = BuildProgress()
        state.runningOn = nil
        let appDirPath = appDir.path
        let flags = state.buildFlags
        let isRealMac = state.deploymentTarget == .realMac
        // Real Macs: build here, then RealMacDeploy copies the app over.
        // Extensions and control panels are installed, never launched.
        let product = state.project.product
        let command = isRealMac || product != .application ? "build" : "run"
        @Shared(.devices) var devices
        let device: RealDevice? =
          if case .device(let id) = state.runDestination {
            devices.realDevices.first { $0.id == id }
          } else {
            devices.realDevices.first
          }
        let deployDevice = isRealMac ? device : nil
        if isRealMac, deployDevice?.transport == nil {
          state.buildStatus = .idle
          state.showingBuildLog = true
          state.buildLogLines = [
            device.map { "Finish setting up \($0.name) in Devices & Emulators (⇧⌘2) to run on it." }
              ?? "Add a real Mac in Devices & Emulators (⇧⌘2) to run on it."
          ]
          return .none
        }
        state.pendingRunTarget = isRealMac ? deployDevice?.name ?? "Real Mac" : "\(AppBrand.name) Emulator"
        let generatedDir = state.generatedDirURL
        let rezSource = state.generatedRez
        let cppSource = state.generatedCpp
        let tcaSource = state.generatedTca
        let resourceDataSource = state.generatedResourceData
        let appName = state.appInfo.name
        let hasCpp = state.discoveredCpp != nil
        let documentURL = state.documentURL
        let project = state.project
        let checkLimits = state.buildSettings.resolvedCheckLaunchLimits
        // With the managed SDK, Run reuses an emulator that's already running.
        // Start the Code Beige emulator ourselves so it runs embedded in the
        // Devices window (screen shared, own window hidden) instead of in a
        // window of its own.
        let embeddedEmulator: EmulatorMachine? =
          if !isRealMac, product == .application, state.usesManagedBuild, let managed = EmulatorMachine.managed,
            EmulatorCapabilities.of(managed.executable).hiddenWindow
          {
            managed
          } else {
            nil
          }
        return .run { send in
          // Run starts the Code Beige Emulator if it isn't up; never while another
          // emulator (a duplicate, say) is running from the same disk.
          if !isRealMac, product == .application, let managed = EmulatorMachine.managed,
            EmulatorProcess.running([managed])[managed.id] == nil, let conflict = EmulatorProcess.startConflict(managed)
          {
            await send(.buildOutputReceived(["=== Not running: \(conflict) ==="]))
            await send(.buildCompleted(exitCode: 1))
            return
          }
          var startedEmulator = false
          if let emulator = embeddedEmulator, EmulatorProcess.running([emulator])[emulator.id] == nil {
            // Boots while the app builds.
            try? EmulatorProcess.start(emulator)
            startedEmulator = true
          }
          // Save the .beige document so CMake picks up the latest state
          if let docURL = documentURL {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(project)
            try data.write(to: docURL, options: .atomic)
          }
          // Write generated sources before building
          if let genDir = generatedDir {
            try writeGeneratedSources(
              to: genDir,
              rez: rezSource,
              cpp: cppSource,
              tca: tcaSource,
              hasDiscoveredSchema: hasCpp,
              resourceData: resourceDataSource,
              appName: appName
            )
          }
          if let emulator = embeddedEmulator {
            // Build first, then give the Mac time to finish starting up before
            // the app is launched into it.
            let built = await runBuildScript(scriptPath, command: "build", appDir: appDirPath, flags: flags, send: send)
            guard built == 0 else {
              await send(.buildCompleted(exitCode: built))
              return
            }
            guard await analyze68kBinary(appDir: appDirPath, flags: flags, enabled: checkLimits, send: send) else {
              await send(.buildOutputReceived(["=== Not running: the app would hang at launch. See Issues. ==="]))
              await send(.buildCompleted(exitCode: 1))
              return
            }
            if let pid = EmulatorProcess.running([emulator])[emulator.id] {
              await send(.buildOutputReceived(["=== Waiting for the emulator to finish starting up ==="]))
              await EmulatorProcess.waitUntilBooted(pid: pid)
            }
            // Beige Link opens at startup a little after the Finder.
            if await launchThroughEmulatorLink(appDir: appDirPath, waiting: startedEmulator ? 60 : 3, send: send) { return }
          } else if !isRealMac, product == .application {
            let built = await runBuildScript(scriptPath, command: "build", appDir: appDirPath, flags: flags, send: send)
            guard built == 0 else {
              await send(.buildCompleted(exitCode: built))
              return
            }
            if await analyze68kBinary(appDir: appDirPath, flags: flags, enabled: checkLimits, send: send),
              await launchThroughEmulatorLink(appDir: appDirPath, waiting: 3, send: send)
            {
              return
            }
          }
          let exitCode = await runBuildScript(
            scriptPath, command: command, appDir: appDirPath, flags: flags, send: send
          )
          if exitCode == 0, product != .application {
            let installed = await installProduct(product, appDir: appDirPath, device: deployDevice, send: send)
            await send(.buildCompleted(exitCode: installed ? 0 : 1))
            return
          }
          // The embedded path checked the binary before launching it.
          if exitCode == 0, embeddedEmulator == nil {
            let launches = await analyze68kBinary(appDir: appDirPath, flags: flags, enabled: checkLimits, send: send)
            if let deployDevice {
              guard launches else {
                await send(.buildOutputReceived(["=== Not copying to \(deployDevice.name): the app would hang at launch. See Issues. ==="]))
                await send(.buildCompleted(exitCode: 1))
                return
              }
              guard let application = RealMacDeploy.builtApplication(in: URL(fileURLWithPath: appDirPath)) else {
                await send(.buildOutputReceived(["No .APPL found in the build folders."]))
                await send(.buildCompleted(exitCode: 1))
                return
              }
              if deployDevice.transport == .link {
                guard let session = await LinkDeploy.deploy(application, to: deployDevice, log: { await send(.buildOutputReceived($0)) }) else {
                  await send(.buildCompleted(exitCode: 1))
                  return
                }
                await send(.buildCompleted(exitCode: 0))
                await streamLinkLog(session, application: application, on: deployDevice.name, send: send)
                return
              }
              await send(.buildOutputReceived(["=== Copying \(application.lastPathComponent) to \(deployDevice.name) ==="]))
              let copied = await RealMacDeploy.deploy(application, to: deployDevice) { await send(.buildOutputReceived($0)) }
              await send(.buildCompleted(exitCode: copied ? 0 : 1))
              return
            }
          }
          await send(.buildCompleted(exitCode: exitCode))
        }
        .cancellable(id: CancelID.buildProcess, cancelInFlight: true)

      case .cancelBuildButtonTapped:
        state.buildStatus = .idle
        state.pendingRunTarget = nil
        state.buildLogLines.append("=== Build cancelled ===")
        return .cancel(id: CancelID.buildProcess)

      case .buildLogToggled:
        state.showingBuildLog.toggle()
        return .none

      case .clearBuildLog:
        state.buildLogLines = []
        return .none

      case let .buildOutputReceived(lines):
        for line in lines {
          // Transfer progress updates one line instead of adding one per step.
          if line.hasPrefix("--- Sent "), state.buildLogLines.last?.hasPrefix("--- Sent ") == true {
            state.buildLogLines[state.buildLogLines.count - 1] = line
          } else {
            state.buildLogLines.append(line)
          }
        }
        for line in lines { state.buildProgress.consume(line) }
        return .none

      case let .buildCompleted(exitCode):
        state.buildStatus = exitCode == 0 ? .succeeded : .failed(exitCode: exitCode)
        state.lastBuildDate = Date()
        state.runningOn = exitCode == 0 ? state.pendingRunTarget : nil
        state.pendingRunTarget = nil
        return .none

      case let .cleanCompleted(exitCode):
        state.buildStatus = exitCode == 0 ? .idle : .failed(exitCode: exitCode)
        return .none

      // MARK: - Live Preview

      case .previewButtonTapped:
        guard !state.showingLivePreview else { return .none }
        guard state.isPreviewable else { return .none }
        state.showingLivePreview = true
        return .send(.writeGeneratedFiles)

      case .previewRebuildTriggered:
        guard state.showingLivePreview else { return .none }
        guard state.previewBuildStatus != .building else { return .none }
        guard let docDir = state.documentDirURL else { return .none }
        guard state.hasPreviewMain else { return .none }
        state.previewBuildStatus = .building
        state.previewBuildLogLines = []
        let appDirPath = docDir.path
        return .run { send in
          let dylibPath = await buildPreviewDylib(
            appDir: appDirPath,
            send: send,
            outputAction: { .previewBuildOutputReceived([$0]) }
          )
          if let dylibPath {
            await send(.previewBuildCompleted(dylibPath: dylibPath))
          } else {
            await send(.previewBuildFailed)
          }
        }
        .cancellable(id: CancelID.previewBuild, cancelInFlight: true)

      case let .previewBuildCompleted(dylibPath):
        let oldPath = state.livePreviewDylibPath
        state.previewBuildStatus = .succeeded
        state.livePreviewDylibPath = dylibPath
        state.previewGeneration += 1
        if let oldPath {
          return .run { _ in
            try? FileManager.default.removeItem(atPath: oldPath)
          }
        }
        return .none

      case .previewBuildFailed:
        state.previewBuildStatus = .failed
        state.buildLogLines = state.previewBuildLogLines
        state.showingBuildLog = true
        return .none

      case let .previewBuildOutputReceived(lines):
        state.previewBuildLogLines.append(contentsOf: lines)
        return .none

      case let .previewScreenSizeChanged(size):
        state.previewScreenSize = size
        UserDefaults.standard.set(size.name, forKey: "previewScreenSize")
        return .none

      case let .previewScaleChanged(scale):
        state.previewScale = scale
        UserDefaults.standard.set(scale, forKey: "previewScale")
        return .none

      case .dismissPreview:
        let oldPath = state.livePreviewDylibPath
        state.showingLivePreview = false
        state.livePreviewDylibPath = nil
        state.previewBuildStatus = .idle
        return .merge(
          .cancel(id: CancelID.previewBuild),
          .run { _ in
            if let oldPath {
              try? FileManager.default.removeItem(atPath: oldPath)
            }
          }
        )
      }
    }
  }
}

// MARK: - Generated Source Writing Helper

/// Write generated Rez and (optionally) C++ wiring and TCA scaffold
/// sources to disk. Called both from the debounced auto-write and before
/// build/run.
///
/// The C++ schema comes from one of two places. When Code Beige found it
/// in the app's own headers (`hasDiscoveredSchema`), the wiring is written
/// against it and no scaffold is written, since it would redefine the
/// app's types. Otherwise the scaffold is the schema, so it is written
/// along with wiring that uses it; with neither, there is no C++ to write.
private func writeGeneratedSources(
  to generatedDir: URL,
  rez rezSource: String,
  cpp cppSource: String,
  tca tcaSource: String?,
  hasDiscoveredSchema: Bool,
  resourceData resourceDataSource: String?,
  appName: String
) throws {
  let cppSource: String? = hasDiscoveredSchema || tcaSource != nil ? cppSource : nil
  let tcaSource: String? = hasDiscoveredSchema ? nil : tcaSource
  let fm = FileManager.default
  try fm.createDirectory(at: generatedDir, withIntermediateDirectories: true)
  let rezURL = generatedDir.appendingPathComponent(
    appName.isEmpty ? "Resources.r" : "\(appName).r"
  )
  try rezSource.write(to: rezURL, atomically: true, encoding: .utf8)
  if let cppSource {
    let cppURL = generatedDir.appendingPathComponent("Wiring.cpp")
    try cppSource.write(to: cppURL, atomically: true, encoding: .utf8)
  }
  if let tcaSource {
    let tcaURL = generatedDir.appendingPathComponent(TcaScaffoldGenerator.fileName(for: appName))
    try tcaSource.write(to: tcaURL, atomically: true, encoding: .utf8)
  }
  if let resourceDataSource {
    let resDataURL = generatedDir.appendingPathComponent("ResourceData.cpp")
    try resourceDataSource.write(to: resDataURL, atomically: true, encoding: .utf8)
  }
}

// MARK: - File Scanning Helper

/// Collect all `.h` file contents in a directory, excluding `Generated/` and `build/`.
/// Runs synchronously (meant to be called from a `.run` effect).
private func collectHeaderSources(in dirURL: URL) -> [String] {
  let fm = FileManager.default
  guard
    let enumerator = fm.enumerator(
      at: dirURL,
      includingPropertiesForKeys: nil,
      options: [.skipsHiddenFiles]
    )
  else { return [] }

  var sources: [String] = []
  while let fileURL = enumerator.nextObject() as? URL {
    if fileURL.pathComponents.contains("Generated") { continue }
    if fileURL.pathComponents.contains("build") { continue }
    guard fileURL.pathExtension == "h" else { continue }
    if let content = try? String(contentsOf: fileURL, encoding: .utf8) {
      sources.append(content)
    }
  }
  return sources
}

// MARK: - Effect Cancel IDs

private enum CancelID {
  case workspace, projectFileWatcher, sdkWatcher, sdkRebuildDebounce, fileWatcher, writeDebounce, buildProcess, previewBuild, previewRebuild
}

// MARK: - Build Script Runner

/// Run `retro68.sh <command> <appDir> [flags]` and stream output back to the reducer.
///
/// Output lines are batched and flushed to the UI periodically (every ~100ms)
/// to avoid overwhelming the main actor with per-line updates during fast builds.
private func runBuildScript(
  _ scriptPath: String,
  command: String,
  appDir: String,
  flags: String = "",
  send: Send<BeigeFeature.Action>
) async -> Int32 {
  let process = Process()
  process.executableURL = URL(fileURLWithPath: "/bin/bash")
  process.arguments = [scriptPath, command, appDir] + flags.split(separator: " ").map(String.init)
  process.currentDirectoryURL = URL(fileURLWithPath: appDir)
  let extraEnv: [String: String] = [
    "CODE_BEIGE_ENVIRONMENT": SetupLocations.manifestURL.path,
    "PATH":
      "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:\(ProcessInfo.processInfo.environment["PATH"] ?? "")"
  ]
  process.environment = ProcessInfo.processInfo.environment.merging(extraEnv) { _, new in new }

  let stdoutPipe = Pipe()
  let stderrPipe = Pipe()
  process.standardOutput = stdoutPipe
  process.standardError = stderrPipe
  // waitUntilExit() spins a run loop for the exit notification, which can be
  // missed on a Swift concurrency thread and then waits forever.
  let exited = AsyncStream<Void> { continuation in
    process.terminationHandler = { _ in
      continuation.yield()
      continuation.finish()
    }
  }

  do {
    try process.run()
  } catch {
    await send(
      .buildOutputReceived(
        ["Failed to start build: \(error.localizedDescription)"]
      ))
    return -1
  }

  // Collect output lines from both pipes into a shared buffer, flushing periodically.
  let batcher = BuildOutputBatcher(send: send)

  return await withTaskCancellationHandler {
    await withTaskGroup(of: Void.self) { group in
      // Read pipes on background threads (availableData blocks), funnel into actor
      group.addTask {
        await readPipeIntoBatcher(stdoutPipe.fileHandleForReading, batcher: batcher)
      }
      group.addTask {
        await readPipeIntoBatcher(stderrPipe.fileHandleForReading, batcher: batcher)
      }
      // Flush timer runs on the actor's executor, interleaving with addLines calls
      group.addTask {
        await batcher.runFlushTimer()
      }
    }
    // Final flush for any remaining buffered lines
    await batcher.flush()
    for await _ in exited {}
    return process.terminationStatus
  } onCancel: {
    process.terminate()
  }
}

/// Checks a 68k build with the SDK's analyzer, which catches binaries that
/// hang at launch (a jump table past its 32 KB A5 limit and the like), and adds its
/// findings to the build log as "68k binary:" lines for the Issues navigator.
/// Returns false if it found errors.
@discardableResult
/// Run in the Code Beige emulator through the Beige Link there, when it
/// answers: it quits the old copy with a Quit event and launches the new one,
/// where the launch script typed at the Finder. False to use the script.
private func launchThroughEmulatorLink(appDir: String, waiting seconds: Double, send: Send<BeigeFeature.Action>) async
  -> Bool
{
  guard let application = RealMacDeploy.builtApplication(in: URL(fileURLWithPath: appDir)),
    await EmulatorLink.session(waitingUpTo: seconds) != nil
  else { return false }
  guard let session = await LinkDeploy.deploy(application, to: EmulatorLink.device, log: { await send(.buildOutputReceived($0)) })
  else { return false }
  await send(.buildCompleted(exitCode: 0))
  await streamLinkLog(session, application: application, on: EmulatorLink.device.name, send: send)
  return true
}

/// The app's log through Beige Link, until it quits or the next build starts.
private func streamLinkLog(_ session: LinkSession, application: URL, on name: String, send: Send<BeigeFeature.Action>) async {
  guard let lines = try? await session.logLines() else { return }
  let exits = await session.exits()
  await withTaskGroup(of: Void.self) { group in
    group.addTask {
      for await line in lines { await send(.buildOutputReceived([line])) }
    }
    group.addTask {
      for await _ in exits {
        await send(.buildOutputReceived(["=== \(application.deletingPathExtension().lastPathComponent) quit on \(name) ==="]))
        break
      }
    }
    await group.next()
    group.cancelAll()
  }
}

/// Run for an extension or control panel: into the System Folder of a
/// Beige Link Mac, or onto the emulator's shared volume to drag in.
private func installProduct(_ product: ProductKind, appDir: String, device: RealDevice?, send: Send<BeigeFeature.Action>) async
  -> Bool
{
  guard let built = RealMacDeploy.builtProduct(in: URL(fileURLWithPath: appDir), product: product) else {
    await send(.buildOutputReceived(["The build made no \(product.title.lowercased()) (a file of type \(product.fileType))."]))
    return false
  }
  let folder = product.systemFolder ?? ""
  if let device {
    guard device.transport == .link else {
      await send(.buildOutputReceived(["Installing a \(product.title.lowercased()) needs \(AppBrand.linkName) on \(device.name). Copy \(built.lastPathComponent) into its \(folder) folder by hand."]))
      return false
    }
    return await LinkDeploy.install(built, product: product, to: device) { await send(.buildOutputReceived($0)) }
  }
  guard let shared = SetupLocations.manifest?.emulator?.sharedDirectory else {
    await send(.buildOutputReceived(["Built \(built.path). Set up the emulator in Workspace Setup to try it there."]))
    return false
  }
  let copy = URL(fileURLWithPath: shared).appending(path: built.lastPathComponent)
  let copied = await runProcess("/usr/bin/ditto", [built.path, copy.path])
  await send(.buildOutputReceived([
    copied.succeeded
      ? "=== Copied \(built.lastPathComponent) to the emulator's Unix volume. Drag it into the System Folder's \(folder) folder, then restart. ==="
      : "Couldn't copy \(built.lastPathComponent) to \(shared): \(copied.message)"
  ]))
  return copied.succeeded
}

private func analyze68kBinary(appDir: String, flags: String, enabled: Bool, send: Send<BeigeFeature.Action>) async -> Bool {
  guard enabled, !flags.contains("--ppc"), let manifest = SetupLocations.manifest,
    let sdk = SDKResolver.resolve(project: URL(fileURLWithPath: appDir), manifest: manifest).root
  else { return true }
  let script = URL(fileURLWithPath: sdk).appendingPathComponent("Tools/analyze-68k-binary.py")
  let buildDir = URL(fileURLWithPath: appDir)
    .appendingPathComponent(flags.contains("--release") ? "build-beige-release" : "build-beige-debug")
  guard FileManager.default.fileExists(atPath: script.path),
    let binary = (try? FileManager.default.contentsOfDirectory(at: buildDir, includingPropertiesForKeys: nil))?
      .first(where: { url in
        // <App>.bin is the MacBinary app; skip the code and resource pieces beside it.
        url.pathExtension == "bin" && ![".code.bin", ".rsrc.bin"].contains { url.lastPathComponent.hasSuffix($0) }
      })
  else { return true }

  let process = Process()
  process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
  process.arguments = ["-I", script.path, "--quiet", binary.path]
  let pipe = Pipe()
  process.standardOutput = pipe
  process.standardError = pipe
  let output = Task.detached { pipe.fileHandleForReading.readDataToEndOfFile() }
  guard (try? await process.runToCompletion()) != nil else { return true }
  let findings = String(decoding: await output.value, as: UTF8.self)
    .split(separator: "\n")
    .filter { $0.hasPrefix("[ERROR]") || $0.hasPrefix("[WARNING]") }
    .map { "68k binary: " + $0 }
  await send(.buildOutputReceived(findings))
  return !findings.contains { $0.contains("[ERROR]") }
}

extension Process {
  /// Runs and waits without blocking a thread. waitUntilExit() spins a run
  /// loop for the exit notification, which can be missed on a Swift
  /// concurrency thread and then waits forever.
  ///
  /// Cancelling the task terminates the process but still waits for it to
  /// exit: reading terminationStatus while it runs raises an Objective-C
  /// exception that crashes the app.
  func runToCompletion() async throws {
    try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
        terminationHandler = { _ in continuation.resume() }
        do {
          try run()
        } catch {
          terminationHandler = nil
          continuation.resume(throwing: error)
        }
      }
    } onCancel: {
      if isRunning { terminate() }
    }
  }
}

/// Reads data from a pipe in chunks and feeds lines into the batcher actor.
///
/// This runs the blocking `availableData` call outside the actor so it doesn't
/// block the batcher's flush timer or the other pipe's reads.
private func readPipeIntoBatcher(
  _ handle: FileHandle,
  batcher: BuildOutputBatcher
) async {
  var leftover = ""
  while true {
    let data = handle.availableData
    if data.isEmpty { break }
    guard let chunk = String(data: data, encoding: .utf8) else { continue }
    let combined = leftover + chunk
    var lines = combined.split(separator: "\n", omittingEmptySubsequences: false)
      .map(String.init)
    // Last element is either empty (chunk ended with \n) or a partial line
    leftover = lines.removeLast()
    if !lines.isEmpty {
      await batcher.addLines(lines)
    }
  }
  if !leftover.isEmpty {
    await batcher.addLines([leftover])
  }
  await batcher.pipeFinished()
}

/// Accumulates build output lines and flushes them to the store in batches.
///
/// This avoids sending one TCA action per line, which would cause the UI to lag
/// behind fast-producing builds due to per-line main-actor hops.
private actor BuildOutputBatcher {
  private var buffer: [String] = []
  private var finished = false
  private var activePipes = 2
  private let send: Send<BeigeFeature.Action>

  init(send: Send<BeigeFeature.Action>) {
    self.send = send
  }

  func addLines(_ lines: [String]) {
    buffer.append(contentsOf: lines)
  }

  func pipeFinished() {
    activePipes -= 1
    if activePipes <= 0 {
      finished = true
    }
  }

  func flush() async {
    guard !buffer.isEmpty else { return }
    let lines = buffer
    buffer = []
    await send(.buildOutputReceived(lines))
  }

  /// Periodically flushes accumulated lines to the UI (~100ms intervals).
  func runFlushTimer() async {
    while !finished {
      try? await Task.sleep(for: .milliseconds(100))
      await flush()
    }
  }
}

// MARK: - Preview Dylib Builder

/// Builds `libclassicpreview.dylib` via CMake for the given app directory.
///
/// The CMake project at `Classic/Preview/` compiles the app's `preview_main.cpp`
/// along with the Code Beige framework, ToolboxStubs, and mock networking into
/// a shared library. Returns the path to the built dylib, or nil on failure.
private func buildPreviewDylib(
  appDir: String,
  send: Send<BeigeFeature.Action>,
  outputAction: @escaping (String) -> BeigeFeature.Action = {
    .buildOutputReceived([$0])
  }
) async -> String? {
  let projectURL = URL(fileURLWithPath: appDir)
  let usesSDK = (try? String(contentsOf: projectURL.appendingPathComponent("CMakeLists.txt"), encoding: .utf8))?.contains("CLASSIC_SDK_ROOT") == true
  let installed = usesSDK ? SetupLocations.manifest : nil
  // The installed SDK the document pins, as project.py picks it for the 68K build.
  var sdkRoot = installed?.sdkRoot
  if let installed {
    switch SDKResolver.resolve(project: projectURL, manifest: installed) {
    case let .resolved(sdk, _): sdkRoot = sdk.root
    case let .failed(message):
      await send(outputAction(message + "\n"))
      return nil
    }
  }
  // Walk up from app dir to find Classic/Preview/CMakeLists.txt
  var searchDir = URL(fileURLWithPath: appDir)
  var previewDir: URL?
  for _ in 0..<10 {
    let candidate = searchDir.appendingPathComponent("Classic/Preview/CMakeLists.txt")
    if FileManager.default.fileExists(atPath: candidate.path) {
      previewDir = searchDir.appendingPathComponent("Classic/Preview")
      break
    }
    searchDir = searchDir.deletingLastPathComponent()
  }

  if usesSDK, installed != nil { previewDir = projectURL }
  guard let previewDir else {
    await send(outputAction("Could not find Classic/Preview/CMakeLists.txt\n"))
    return nil
  }

  let buildDir = previewDir.appendingPathComponent(usesSDK ? "build-beige-preview" : "build")
  let dylibPath = buildDir.appendingPathComponent("libclassicpreview.dylib").path

  // Configure + build
  let cmakeConfig = Process()
  cmakeConfig.executableURL = URL(fileURLWithPath: "/usr/bin/env")
  cmakeConfig.arguments = [
    "cmake", "..",
    "-DPREVIEW_APP_DIR=\(appDir)",
  ]
  if let installed {
    cmakeConfig.executableURL = URL(fileURLWithPath: installed.cmakeExecutable)
    cmakeConfig.arguments = ["-S", appDir, "-B", buildDir.path,
      "-DCLASSIC_SDK_ROOT=\(sdkRoot ?? installed.sdkRoot)", "-DCLASSIC_SDK_NATIVE=ON",
      "-DRETRO68_CINCLUDES=\(installed.multiversalIncludes)",
      "-DCMAKE_CXX_COMPILER=\(installed.hostCompilerExecutable)"]
  }
  cmakeConfig.currentDirectoryURL = buildDir
  cmakeConfig.environment = ProcessInfo.processInfo.environment.merging([
    "PATH":
      "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:\(ProcessInfo.processInfo.environment["PATH"] ?? "")"
  ]) { _, new in new }

  // Ensure build directory exists
  try? FileManager.default.createDirectory(at: buildDir, withIntermediateDirectories: true)

  let configPipe = Pipe()
  cmakeConfig.standardOutput = configPipe
  cmakeConfig.standardError = configPipe

  do {
    await send(outputAction("=== Configuring preview dylib ===\n"))
    // Read while it runs: a full pipe would stop it from ever finishing.
    let output = Task.detached { configPipe.fileHandleForReading.readDataToEndOfFile() }
    try await cmakeConfig.runToCompletion()

    if let text = String(data: await output.value, encoding: .utf8), !text.isEmpty {
      await send(outputAction(text))
    }

    guard cmakeConfig.terminationStatus == 0 else {
      await send(
        outputAction(
          "CMake configure failed (exit \(cmakeConfig.terminationStatus))\n"))
      return nil
    }
  } catch {
    await send(outputAction("Failed to run cmake: \(error.localizedDescription)\n"))
    return nil
  }

  // Build
  let cmakeBuild = Process()
  cmakeBuild.executableURL = URL(fileURLWithPath: "/usr/bin/env")
  cmakeBuild.arguments = ["cmake", "--build", ".", "--parallel"]
  if let installed {
    cmakeBuild.executableURL = URL(fileURLWithPath: installed.cmakeExecutable)
    cmakeBuild.arguments = ["--build", buildDir.path, "--parallel", "4"]
  }
  cmakeBuild.currentDirectoryURL = buildDir
  cmakeBuild.environment = cmakeConfig.environment

  let buildPipe = Pipe()
  cmakeBuild.standardOutput = buildPipe
  cmakeBuild.standardError = buildPipe

  do {
    await send(outputAction("=== Building preview dylib ===\n"))
    // Read while it runs: a full pipe would stop it from ever finishing.
    let output = Task.detached { buildPipe.fileHandleForReading.readDataToEndOfFile() }
    try await cmakeBuild.runToCompletion()

    if let text = String(data: await output.value, encoding: .utf8), !text.isEmpty {
      await send(outputAction(text))
    }

    guard cmakeBuild.terminationStatus == 0 else {
      await send(
        outputAction(
          "CMake build failed (exit \(cmakeBuild.terminationStatus))\n"))
      return nil
    }
  } catch {
    await send(outputAction("Failed to run cmake build: \(error.localizedDescription)\n"))
    return nil
  }

  guard FileManager.default.fileExists(atPath: dylibPath) else {
    await send(outputAction("Dylib not found at \(dylibPath)\n"))
    return nil
  }

  // Copy to a unique path so dlopen doesn't return a cached handle.
  // macOS dlclose does not truly unload dylibs, so dlopen with the same path
  // returns stale code. A copy with a fresh filename forces a cache miss.
  let uniqueName = "libclassicpreview_\(ProcessInfo.processInfo.globallyUniqueString).dylib"
  let uniquePath = buildDir.appendingPathComponent(uniqueName).path
  do {
    try FileManager.default.copyItem(atPath: dylibPath, toPath: uniquePath)
  } catch {
    await send(
      outputAction("Warning: copy failed (\(error.localizedDescription)), using original path\n"))
    await send(outputAction("=== Preview dylib built successfully ===\n"))
    return dylibPath
  }

  // Ad-hoc re-sign the copy so macOS accepts it. The original's ad-hoc
  // signature embeds the original filename as its identity, which won't
  // match the renamed copy.
  let codesign = Process()
  codesign.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
  codesign.arguments = ["-f", "-s", "-", uniquePath]
  codesign.environment = ProcessInfo.processInfo.environment
  do {
    try await codesign.runToCompletion()
    if codesign.terminationStatus != 0 {
      await send(outputAction("Warning: codesign exited with \(codesign.terminationStatus)\n"))
    }
  } catch {
    await send(outputAction("Warning: codesign failed: \(error.localizedDescription)\n"))
  }

  await send(outputAction("=== Preview dylib built successfully ===\n"))
  NSLog("ClassicPreview: built dylib at %@", uniquePath)
  return uniquePath
}

// MARK: - Serialization

extension BeigeFeature.State {
  public init(from project: BeigeProject) {
    self.init(
      appInfo: project.appInfo,
      graphqlEditor: GraphQLEditorFeature.State(
        config: project.graphql ?? GraphQLConfig()
      ),
      menuEditor: MenuEditorFeature.State(
        menus: IdentifiedArray(uniqueElements: project.menus)
      ),
      windows: IdentifiedArray(uniqueElements: project.windows),
      prototypeViews: IdentifiedArray(uniqueElements: project.prototypeViews),
      actions: project.actions,
      bindings: project.bindings
    )
    buildSettings = project.buildSettings
    sdk = project.sdk
    packages = project.packages
    libraries = project.libraries
    generatesResources = project.generatesResources
    product = project.product
    iconEditor.icons = IdentifiedArray(uniqueElements: project.icons)
  }

  public func toProject() -> BeigeProject {
    project
  }

  /// GraphQL operations live in `graphql/`, not in the project file, so a
  /// reloaded file must not wipe the ones already loaded from disk.
  func withOperationsKept(_ project: BeigeProject) -> BeigeProject {
    var project = project
    var config = project.graphql ?? GraphQLConfig()
    config.operations = graphqlEditor.config.operations
    project.graphql = config
    return project
  }

  /// Swaps in a project that changed on disk, keeping editor state such as
  /// the build log and preview. Selections that point at things the new file
  /// no longer has fall back to their nearest surviving parent.
  mutating func replaceProject(with newProject: BeigeProject) {
    let project = withOperationsKept(newProject)
    appInfo = project.appInfo
    buildSettings = project.buildSettings
    sdk = project.sdk
    packages = project.packages
    libraries = project.libraries
    generatesResources = project.generatesResources
    product = project.product
    windows = IdentifiedArray(uniqueElements: project.windows)
    prototypeViews = IdentifiedArray(uniqueElements: project.prototypeViews)
    actions = project.actions
    bindings = project.bindings
    menuEditor.menus = IdentifiedArray(uniqueElements: project.menus)
    graphqlEditor.config = project.graphql ?? GraphQLConfig()
    iconEditor.icons = IdentifiedArray(uniqueElements: project.icons)
    if let id = iconEditor.selectedIconID, iconEditor.icons[id: id] == nil { iconEditor.selectedIconID = nil }

    if let menuId = menuEditor.selectedMenuId, menuEditor.menus[id: menuId] == nil {
      menuEditor.selectedMenuId = nil
      menuEditor.selectedItemId = nil
    } else if let itemId = menuEditor.selectedItemId,
      menuEditor.selectedMenu?.items.contains(where: { $0.id == itemId }) != true
    {
      menuEditor.selectedItemId = nil
    }
    if let selection {
      self.selection = surviving(selection)
    }
  }

  private func surviving(_ selection: DocumentSelection) -> DocumentSelection {
    switch selection {
    case .app, .menuBar, .api, .prototypeViews, .sources, .icons:
      return selection
    case .icon(let id):
      return iconEditor.icons[id: id] == nil ? .icons : selection
    case .sourceFile(let path):
      return sourceFiles.contains(path) ? selection : .sources
    case .menu(let id):
      return menuEditor.menus[id: id] == nil ? .menuBar : selection
    case .menuItem(let menuId, let itemId):
      guard let menu = menuEditor.menus[id: menuId] else { return .menuBar }
      return menu.items.contains { $0.id == itemId } ? selection : .menu(id: menuId)
    case .apiOperation(let id):
      return graphqlEditor.config.operations.contains { $0.id == id } ? selection : .api
    case .prototypeView(let id):
      return prototypeViews[id: id] == nil ? .prototypeViews : selection
    case .window(let id):
      return windows[id: id] == nil ? .app : selection
    case .view(let windowId, let viewId):
      guard let window = windows[id: windowId] else { return .app }
      return findView(id: viewId, in: window.views) == nil ? .window(id: windowId) : selection
    case .store, .storeGroup, .storeBuiltin:
      return selection
    case .storeStateField(let id):
      return bindings.contains { $0.id == id } ? selection : .storeGroup(.state)
    case .storeAction(let id):
      return actions.contains { $0.id == id } ? selection : .storeGroup(.actions)
    }
  }
}

// MARK: - String Helpers

extension String {
  /// Lowercase the first character: "Increment" → "increment"
  func lowercasedFirst() -> String {
    guard let first = self.first else { return self }
    return first.lowercased() + self.dropFirst()
  }
}

/// C, C++, header and Rez files under a project folder, skipping build
/// output, generated code and version control.
private func scanSourceFiles(in folder: URL) -> [String] {
  let extensions: Set<String> = ["c", "cc", "cpp", "cxx", "h", "hh", "hpp", "inc", "r"]
  let skipped: Set<String> = [".git", "Generated", "node_modules", ".build", "DerivedData"]
  guard let walker = FileManager.default.enumerator(
    at: folder, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles, .skipsPackageDescendants])
  else { return [] }
  var files: [String] = []
  let base = folder.standardizedFileURL.path + "/"
  for case let url as URL in walker {
    let name = url.lastPathComponent
    if (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
      if skipped.contains(name) || name.hasPrefix("build") { walker.skipDescendants() }
      continue
    }
    guard extensions.contains(url.pathExtension.lowercased()) else { continue }
    files.append(String(url.standardizedFileURL.path.dropFirst(base.count)))
    if files.count >= 2000 { break }
  }
  return files.sorted()
}
