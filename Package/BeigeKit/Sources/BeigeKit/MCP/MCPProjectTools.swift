import AppKit
import BeigeEnvironment
import BeigeModels
import ComposableArchitecture
import Foundation

extension MCPServer {
  var projectTools: [MCPTool] {
    [
      MCPTool(
        name: "codebeige_status",
        description: "Start here. Lists open projects with their file paths, build status and the emulator, plus the recommended workflow.",
        projectScoped: false
      ) { _ in self.status() },

      MCPTool(
        name: "create_project",
        description: "Creates a new Classic Mac app project (.beige document, main.cpp, CMakeLists.txt) in a new folder and opens it in \(AppBrand.name).",
        properties: [
          "name": Schema.string("App name, e.g. \"Weather\". Also used for the folder and .beige file."),
          "directory": Schema.string("Parent directory; the project goes in <directory>/<name>."),
          "creator_code": Schema.string("Optional 4-character Mac creator code. Derived from the name if omitted."),
        ],
        required: ["name", "directory"],
        projectScoped: false
      ) { arguments in
        let name = try arguments.requireString("name")
        let parent = URL(fileURLWithPath: (try arguments.requireString("directory") as NSString).expandingTildeInPath)
        let folder = parent.appendingPathComponent(name)
        if let existing = SDKResolver.documentURL(inProject: folder) {
          throw MCPError("\(folder.path) already has \(existing.lastPathComponent). Use open_project instead.")
        }
        let creator = arguments.string("creator_code") ?? ProjectTemplateGenerator.creatorCode(from: name)
        let url = try ProjectTemplateGenerator.generate(projectName: name, creatorCode: creator, outputDirectory: folder)
        return try await self.open(url)
      },

      MCPTool(
        name: "create_sample_project",
        description: "Copies the bundled Star Wars sample into <directory>/Star Wars (or \"Star Wars 2\" when taken) and opens it. Includes editable UI, C++ source, GraphQL operations and generated types. The same as open_sample with \"star-wars\"; list_samples has the others. Use sample_services for the embedded HTTP proxy addresses.",
        properties: ["directory": Schema.string("Parent directory for a new Star Wars folder.")],
        required: ["directory"],
        projectScoped: false
      ) { arguments in
        let parent = URL(fileURLWithPath: (try arguments.requireString("directory") as NSString).expandingTildeInPath)
        return try await self.openSample("star-wars", in: parent)
      },

      MCPTool(
        name: "list_samples",
        description: "Lists \(AppBrand.name)'s sample apps, also shown in its Projects window (File › Projects). Each has an id, a summary, topics, the Classic SDK version it's pinned to, what a Mac needs to run it, and its state: bundled (opens offline), catalog (fetched from its git repository when opened, with the user's git credentials) or needsNewerBeige. openedFolder is where the user opened it before. To download and run one: open_sample, then run.",
        properties: ["refresh": Schema.boolean("Fetch the latest catalog from git first (the bundled one stays if that fails).")],
        projectScoped: false
      ) { arguments in
        var refreshError: String?
        if arguments.bool("refresh") == true {
          do { try await Task.detached { try SampleLibrary.refreshCatalog() }.value } catch { refreshError = error.localizedDescription }
        }
        guard let library = SampleLibrary.app() else { throw MCPError("This \(AppBrand.name) build has no sample catalog.") }
        var result: [String: Any] = [
          "samples": library.entries().map(\.json), "catalog": library.isRefreshed ? "refreshed" : "bundled",
          "next": "open_sample with an id, then run.",
        ]
        if let refreshError { result["refreshError"] = refreshError }
        return .json(result)
      },

      MCPTool(
        name: "open_sample",
        description: "Copies a sample app into a folder of its own and opens it in \(AppBrand.name): from \(AppBrand.name)'s bundle when it has the sample, else fetched from the sample's git repository at its pinned commit. It never replaces a folder (a second copy is \"<name> 2\"), and the copy's document is pinned to the sample's Classic SDK version. Then call run to build and launch it.",
        properties: [
          "sample": Schema.string("The sample's id or name, from list_samples."),
          "directory": Schema.string("The folder to put it in. Default: ~/Documents/\(AppFolders.supportName) Samples."),
        ],
        required: ["sample"],
        projectScoped: false
      ) { arguments in
        let parent = arguments.string("directory").map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath) }
        return try await self.openSample(try arguments.requireString("sample"), in: parent ?? SampleLibrary.defaultSamplesFolder)
      },

      MCPTool(
        name: "open_project",
        description: "Opens an existing project (its .beige document) in \(AppBrand.name) (or focuses it if already open). A folder with a CMakeLists.txt and no .beige file is a plain Retro68 project: \(AppBrand.name) adds a small .beige file for it, generates nothing, and builds, runs and deploys it with its own Rez files.",
        properties: ["path": Schema.string("Path to the .beige file, or the folder containing it or a CMakeLists.txt.")],
        required: ["path"],
        projectScoped: false
      ) { arguments in
        var url = URL(fileURLWithPath: (try arguments.requireString("path") as NSString).expandingTildeInPath)
        if url.lastPathComponent == "CMakeLists.txt" { url.deleteLastPathComponent() }
        if !DocumentFile.isDocument(url) { url = try PlainProject.document(forFolder: url) }
        return try await self.open(url)
      },

      MCPTool(
        name: "get_reference",
        description: "Reference for the .beige document model: every view type, view properties, the flexbox layout model, menus, actions and bindings, with a complete example project.",
        projectScoped: false
      ) { _ in .text(MCPReference.documentModel) },

      MCPTool(
        name: "get_project",
        description: "Returns the project document as JSON (app info, menus, windows with their view trees, actions, bindings, prototype views, GraphQL settings).",
        properties: [
          "section": Schema.string(
            "Return only one top-level section.",
            enum: ["appInfo", "menus", "windows", "actions", "bindings", "prototypeViews", "graphql", "buildSettings", "packages"]
          )
        ]
      ) { arguments in
        let store = try self.store(for: arguments)
        let data = try JSONEncoder.pretty.encode(store.withState(\.project))
        guard let section = arguments.string("section") else { return .text(String(decoding: data, as: UTF8.self)) }
        let object = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        return .json(object?[section] ?? NSNull())
      },

      MCPTool(
        name: "update_project",
        description: "Replaces the whole project document with the given JSON (same shape as get_project). It is validated first; errors name the exact JSON path. The editor updates live and the file is saved.",
        properties: ["document": Schema.object("The complete project document.")],
        required: ["document"]
      ) { arguments in
        let store = try self.store(for: arguments)
        let data = try JSONSerialization.data(withJSONObject: withGeneratedIDs(try arguments.requireObject("document")))
        let project = try BeigeProject.load(from: data)
        try self.apply(project, to: store)
        return .text("Project updated: \(project.windows.count) windows, \(project.menus.count) menus, \(project.actions.count) actions, \(project.bindings.count) bindings.")
      },

      MCPTool(
        name: "add_window",
        description: "Adds a window. Pass any WindowDefinition fields (title, width, height, views); views may be nested view objects as in add_view.",
        properties: ["window": Schema.object("Window fields, e.g. {\"title\": \"Settings\", \"width\": 320, \"height\": 200, \"views\": [...]}.")]
      ) { arguments in
        let store = try self.store(for: arguments)
        var project = store.withState(\.project)
        var patch = arguments.object("window") ?? [:]
        let views = try (patch.removeValue(forKey: "views") as? [[String: Any]] ?? []).map(makeView)
        var window = try decode(
          WindowDefinition.self,
          base: WindowDefinition(title: "Window \(project.windows.count + 1)"),
          patch: patch
        )
        window.views = views
        project.windows.append(window)
        try self.apply(project, to: store)
        store.send(.selectionChanged(.window(id: window.id)))
        return .json(["windowId": window.id, "title": window.title])
      },

      MCPTool(
        name: "add_view",
        description: "Adds a view (optionally with nested children) to a window or container view. Only 'type' is required; other fields default. See get_reference for types and properties.",
        properties: [
          "parent_id": Schema.string("A window id (adds a root view), a container view id (VStack, HStack, ScrollView, List, GroupBox), or \"prototypes\" for a reusable prototype view."),
          "view": Schema.object("View fields, e.g. {\"type\": \"button\", \"name\": \"Save\", \"properties\": {\"title\": \"Save\", \"isDefault\": true}, \"actionId\": \"save\"}. May include \"children\"."),
          "index": Schema.integer("Position among the parent's children. Appends if omitted."),
        ],
        required: ["parent_id", "view"]
      ) { arguments in
        let store = try self.store(for: arguments)
        var project = store.withState(\.project)
        let view = try makeView(try arguments.requireObject("view"))
        let windowId = try insert(view, into: try arguments.requireString("parent_id"), at: arguments.int("index"), in: &project)
        try self.apply(project, to: store)
        if let windowId { store.send(.selectionChanged(.view(windowId: windowId, viewId: view.id))) }
        return .json(["viewId": view.id, "ids": allIDs(of: view)])
      },

      MCPTool(
        name: "update_view",
        description: "Changes fields of an existing view, or of a window (title, width, height...) when given a window id. Objects merge (so {\"properties\": {\"title\": \"OK\"}} keeps other properties); null removes a field. Passing \"children\" replaces all children.",
        properties: [
          "id": Schema.string("The view or window id."),
          "changes": Schema.object("Fields to change."),
        ],
        required: ["id", "changes"]
      ) { arguments in
        let store = try self.store(for: arguments)
        var project = store.withState(\.project)
        var changes = try arguments.requireObject("changes")
        let id = try arguments.requireString("id")
        changes["id"] = nil
        if let index = project.windows.firstIndex(where: { $0.id == id }) {
          // A window's views are edited through add_view and update_view.
          guard changes["views"] == nil else {
            throw MCPError("Change a window's views with add_view, update_view or remove_view.")
          }
          project.windows[index] = try decode(WindowDefinition.self, base: project.windows[index], patch: changes)
          try self.apply(project, to: store)
          return .text("Updated window \(id).")
        }
        let children = try (changes.removeValue(forKey: "children") as? [[String: Any]])?.map(makeView)
        try updateView(id: try arguments.requireString("id"), in: &project) { view in
          let kept = view.children
          view = try decode(ViewDefinition.self, base: view, patch: changes)
          view.children = children ?? kept
        }
        try self.apply(project, to: store)
        return .text("Updated view \(try arguments.requireString("id")).")
      },

      MCPTool(
        name: "remove_view",
        description: "Removes a view (and its children) by id.",
        properties: ["id": Schema.string("The view id.")],
        required: ["id"]
      ) { arguments in
        let store = try self.store(for: arguments)
        var project = store.withState(\.project)
        let id = try arguments.requireString("id")
        try updateView(id: id, in: &project) { _ in }
        for index in project.windows.indices { removeView(id: id, from: &project.windows[index].views) }
        removeView(id: id, from: &project.prototypeViews)
        try self.apply(project, to: store)
        return .text("Removed view \(id).")
      },

      MCPTool(
        name: "get_build_settings",
        description: "Lists the project's build settings (optimization, C++ exceptions and runtime types, SDK debug logging, the 68K launch-limit check) with what each does, its Debug and Release values, and whether it's customized. They apply to Classic SDK projects."
      ) { arguments in
        let store = try self.store(for: arguments)
        return .json(buildSettingsListing(store.withState(\.buildSettings)))
      },

      MCPTool(
        name: "set_build_settings",
        description: "Changes build settings. Pass only the keys to change; null resets one to its default. Per-configuration settings take {\"debug\": …, \"release\": …}. Example: {\"optimization\": {\"release\": \"Os\"}, \"cppExceptions\": false}. The editor updates and the file is saved; the next build reconfigures.",
        properties: [
          "settings": Schema.object(
            "optimization {debug?, release?: O0|O1|O2|O3|Os}, cppExceptions, cppRuntimeTypes, debugLogging {debug?, release?: Bool}, checkLaunchLimits."
          )
        ],
        required: ["settings"]
      ) { arguments in
        let store = try self.store(for: arguments)
        var project = store.withState(\.project)
        project.buildSettings = try decode(BuildSettings.self, base: project.buildSettings, patch: try arguments.requireObject("settings"))
          .normalized()
        try self.apply(project, to: store)
        return .json(buildSettingsListing(project.buildSettings))
      },

      MCPTool(
        name: "list_packages",
        description: "Packages are other people's Classic code the app builds with: a git repository pinned to a commit, built by a recipe and linked into the app (MacHTTPS adds HTTPS). Lists the project's packages and the ones the Classic SDK has recipes for, with licenses, products and notes such as prebuilt binaries."
      ) { arguments in
        let store = try self.store(for: arguments)
        let catalog = PackageCatalog.entries()
        let project = store.withState(\.packages).map { package -> [String: Any] in
          var entry = (try? JSONSerialization.jsonObject(with: JSONEncoder().encode(package))) as? [String: Any] ?? [:]
          if let known = PackageCatalog.entry(for: package, in: catalog) {
            entry["license"] = known.license
            entry["notes"] = known.notes
          } else if package.recipe == nil {
            entry["notes"] = ["No \(AppBrand.name) recipe: the package needs its own codebeige-package.cmake."]
          }
          return entry
        }
        let available = catalog.map { (try? JSONSerialization.jsonObject(with: JSONEncoder().encode($0))) ?? [:] }
        return .json(["packages": project, "available": available])
      },

      MCPTool(
        name: "add_package",
        description: "Adds a package by catalog name (see list_packages) or git URL, pinned to the repository's newest commit unless you give a revision. Its products are linked into the app on the next build, which fetches it.",
        properties: [
          "package": Schema.string("A catalog name like \"MacHTTPS\", or a repository URL."),
          "revision": Schema.string("A full commit hash to pin instead of the newest."),
        ],
        required: ["package"]
      ) { arguments in
        let store = try self.store(for: arguments)
        let query = try arguments.requireString("package")
        let catalog = PackageCatalog.entries()
        var package: PackageReference
        if let entry = catalog.first(where: { $0.name.caseInsensitiveCompare(query) == .orderedSame }) {
          package = entry.reference
          if arguments.string("revision") == nil { package.revision = try await PackageCatalog.latestRevision(of: entry.url) }
        } else {
          package = try await PackageCatalog.reference(forURL: query, entries: catalog)
        }
        if let revision = arguments.string("revision") { package.revision = revision }
        var project = store.withState(\.project)
        guard !project.packages.contains(where: { $0.name == package.name }) else {
          throw MCPError("\(package.name) is already in the project.")
        }
        project.packages.append(package)
        try self.apply(project, to: store)
        let note = package.recipe == nil ? " It has no \(AppBrand.name) recipe, so it must include codebeige-package.cmake." : ""
        return .text("Added \(package.name) at \(package.shortRevision), linking \(package.products.joined(separator: ", ")).\(note)")
      },

      MCPTool(
        name: "update_package",
        description: "Moves a package to its repository's newest commit, or to the given revision.",
        properties: ["name": Schema.string("The package name."), "revision": Schema.string("A full commit hash.")],
        required: ["name"]
      ) { arguments in
        let store = try self.store(for: arguments)
        let name = try arguments.requireString("name")
        var project = store.withState(\.project)
        guard let index = project.packages.firstIndex(where: { $0.name == name }) else {
          throw MCPError("No package named \(name).")
        }
        let old = project.packages[index].shortRevision
        if let revision = arguments.string("revision") {
          project.packages[index].revision = revision
        } else {
          project.packages[index].revision = try await PackageCatalog.latestRevision(of: project.packages[index].url)
        }
        try self.apply(project, to: store)
        return .text("\(name): \(old) → \(project.packages[index].shortRevision).")
      },

      MCPTool(
        name: "remove_package",
        description: "Removes a package; the app stops linking it on the next build.",
        properties: ["name": Schema.string("The package name.")],
        required: ["name"]
      ) { arguments in
        let store = try self.store(for: arguments)
        let name = try arguments.requireString("name")
        var project = store.withState(\.project)
        guard project.packages.contains(where: { $0.name == name }) else { throw MCPError("No package named \(name).") }
        project.packages.removeAll { $0.name == name }
        try self.apply(project, to: store)
        return .text("Removed \(name).")
      },

      MCPTool(
        name: "show_in_editor",
        description: "Selects a window, view, menu, menu item or GraphQL operation in \(AppBrand.name)'s editor so the user can see what you're working on.",
        properties: ["id": Schema.string("A window, view, menu or menu item id; a GraphQL operation name (e.g. \"Chat\") or file name (\"Chat.query\"); \"api\"; \"general\" / \"buildSettings\" for the project editor's tabs; an icon's name; \"icons\"; or a source file's path in the project, like \"src/main.cpp\".")],
        required: ["id"]
      ) { arguments in
        let store = try self.store(for: arguments)
        let id = try arguments.requireString("id")
        guard let selection = store.withState({ $0.selection(forID: id) }) else {
          throw MCPError("Nothing in the project has id \(id).")
        }
        store.send(.selectionChanged(selection))
        if let tab = ["general": ProjectEditorTab.general, "buildSettings": .buildSettings][id] {
          store.send(.binding(.set(\.projectEditorTab, tab)))
        }
        NSApp.activate()
        return .text("Showing \(id) in the editor.")
      },
    ]
  }

  private func status() -> MCPToolResult {
    let projects = openStores.map { store -> [String: Any] in
      store.withState { state in
        var info: [String: Any] = [
          "name": state.appInfo.name,
          "document": state.documentURL?.path ?? "(unsaved)",
          "folder": state.documentDirURL?.path ?? "",
          "build": state.buildStatus.description,
          "windows": state.windows.count,
          // The Preview window's build: idle, building, succeeded or failed.
          "preview": "\(state.previewBuildStatus)",
          "menus": state.menuEditor.menus.count,
          "architecture": state.buildArch.rawValue,
          "configuration": state.buildVariant.rawValue,
          "runTarget": state.deploymentTarget.rawValue,
        ]
        // The Classic SDK the document pins, and what it builds with.
        let summary = SDKPinSummary.make(pin: state.sdk, manifest: SetupLocations.manifest)
        var sdk: [String: Any] = ["pinned": summary.pinned ?? NSNull()]
        if let built = summary.buildsWith {
          sdk["buildsWith"] = built.version.description
          sdk["root"] = built.root
        }
        if let problem = summary.problem { sdk["problem"] = problem }
        info["sdk"] = sdk
        if let error = state.projectFileError { info["projectFileError"] = error }
        if state.buildScriptPath == nil { info["buildTools"] = "Not set up. Run \(AppBrand.name) → Workspace Setup." }
        return info
      }
    }
    return .json([
      "projects": projects,
      "emulator": EmulatorWindow.statusDescription(),
      "workflow": MCPReference.workflow,
    ])
  }

  /// Copies a catalog sample into `parent` (git can take a while, so off the
  /// main thread) and opens it.
  private func openSample(_ query: String, in parent: URL) async throws -> MCPToolResult {
    guard let library = SampleLibrary.app() else { throw MCPError("This \(AppBrand.name) build has no sample catalog.") }
    guard let entry = library.entry(matching: query) else {
      throw MCPError("No sample called \"\(query)\". list_samples has: \(library.entries().map(\.sample.id).joined(separator: ", ")).")
    }
    let document = try await Task.detached { try library.install(entry, into: parent) }.value
    return try await open(document, next: "Call run to build and launch it (target emulator, or device for a real Mac). get_source_context has its code.")
  }

  private func open(_ url: URL, next: String? = nil) async throws -> MCPToolResult {
    guard FileManager.default.fileExists(atPath: url.path) else { throw MCPError("No such file: \(url.path)") }
    _ = try await NSDocumentController.shared.openDocument(withContentsOf: url, display: true)
    let standardized = url.standardizedFileURL.path
    let opened = await waitUntil(timeout: .seconds(10)) {
      openStores.contains { $0.documentURL?.standardizedFileURL.path == standardized }
    }
    guard opened, let store = openStores.first(where: { $0.documentURL?.standardizedFileURL.path == standardized }) else {
      throw MCPError("\(AppBrand.name) opened \(url.lastPathComponent) but its window didn't appear.")
    }
    markActive(store)
    if !store.withState(\.generatesResources) {
      return .json([
        "document": url.path,
        "folder": url.deletingLastPathComponent().path,
        "kind": "A plain Retro68 project: its own CMakeLists.txt and Rez files, which \(AppBrand.name) doesn't edit or generate.",
        "next": next ?? "Use build, run, get_issues and the emulator tools. Edit its sources directly; get_build_settings covers the launch-limit check.",
      ])
    }
    return .json([
      "document": url.path,
      "folder": url.deletingLastPathComponent().path,
      "mainCpp": url.deletingLastPathComponent().appendingPathComponent("main.cpp").path,
      "next": next ?? "Call get_reference for the document model and get_source_context for the C++ side.",
    ])
  }
}

// MARK: - View tree editing

/// Builds a view from a partial JSON object, recursing into `children`.
/// Gives new windows, views, menus and menu items an id, as get_reference
/// promises: agents may omit it when adding things.
private func withGeneratedIDs(_ document: [String: Any]) -> [String: Any] {
  func identified(_ object: [String: Any], nested keys: [String]) -> [String: Any] {
    var object = object
    if (object["id"] as? String)?.isEmpty != false { object["id"] = UUID().uuidString }
    for key in keys {
      if let children = object[key] as? [[String: Any]] {
        object[key] = children.map { identified($0, nested: ["children"]) }
      }
    }
    return object
  }
  var document = document
  if let windows = document["windows"] as? [[String: Any]] {
    document["windows"] = windows.map { identified($0, nested: ["views"]) }
  }
  if let menus = document["menus"] as? [[String: Any]] {
    document["menus"] = menus.map { identified($0, nested: []) }.map { menu in
      var menu = menu
      if let items = menu["items"] as? [[String: Any]] {
        menu["items"] = items.map { identified($0, nested: []) }
      }
      return menu
    }
  }
  if let prototypes = document["prototypeViews"] as? [[String: Any]] {
    document["prototypeViews"] = prototypes.map { identified($0, nested: ["children"]) }
  }
  return document
}

private func makeView(_ object: [String: Any]) throws -> ViewDefinition {
  var object = object
  let children = object.removeValue(forKey: "children") as? [[String: Any]] ?? []
  guard let typeName = object["type"] as? String, let type = ViewType(rawValue: typeName) else {
    let valid = ViewType.allCases.map(\.rawValue).joined(separator: ", ")
    throw MCPError("Each view needs a valid 'type' (got \(object["type"] ?? "nothing")). Valid types: \(valid).")
  }
  var view = try decode(ViewDefinition.self, base: ViewDefinition(type: type), patch: object)
  view.children = try children.map(makeView)
  return view
}

/// Inserts `view` under a window, container view or the prototype list.
/// Returns the id of the window it landed in, if any.
private func insert(_ view: ViewDefinition, into parentId: String, at index: Int?, in project: inout BeigeProject) throws -> String? {
  func clamped(_ count: Int) -> Int { min(max(index ?? count, 0), count) }

  if parentId == "prototypes" {
    project.prototypeViews.insert(view, at: clamped(project.prototypeViews.count))
    return nil
  }
  if let window = project.windows.firstIndex(where: { $0.id == parentId }) {
    project.windows[window].views.insert(view, at: clamped(project.windows[window].views.count))
    return parentId
  }
  try updateView(id: parentId, in: &project) { parent in
    guard parent.type.isContainer else {
      throw MCPError("\(parent.name) is a \(parent.type.rawValue), which can't contain views. Containers: vStack, hStack, scrollView, list, groupBox.")
    }
    parent.children.insert(view, at: clamped(parent.children.count))
  }
  return project.windows.first { findView(id: view.id, in: $0.views) != nil }?.id
}

/// Applies `transform` to the view with `id` wherever it lives.
private func updateView(
  id: String,
  in project: inout BeigeProject,
  _ transform: (inout ViewDefinition) throws -> Void
) throws {
  var found = false
  var failure: Error?
  func visit(_ views: inout [ViewDefinition]) {
    for index in views.indices where !found {
      if views[index].id == id {
        found = true
        do { try transform(&views[index]) } catch { failure = error }
        return
      }
      visit(&views[index].children)
    }
  }
  for index in project.windows.indices { visit(&project.windows[index].views) }
  visit(&project.prototypeViews)
  if let failure { throw failure }
  guard found else { throw MCPError("No view has id \(id). Use get_project to see view ids.") }
}

private func allIDs(of view: ViewDefinition) -> [String: String] {
  var ids = ["\(view.name)": view.id]
  for child in view.children { ids.merge(allIDs(of: child)) { first, _ in first } }
  return ids
}

extension BeigeFeature.State {
  /// The editor selection that shows the thing with `id`.
  func selection(forID id: String) -> DocumentSelection? {
    if ["app", "general", "buildSettings"].contains(id) { return .app }
    if sourceFiles.contains(id) { return .sourceFile(path: id) }
    if id == "icons" { return .icons }
    if let icon = iconEditor.icons.first(where: { $0.id == id || $0.name == id }) { return .icon(id: icon.id) }
    if windows[id: id] != nil { return .window(id: id) }
    if let window = windows.first(where: { findView(id: id, in: $0.views) != nil }) {
      return .view(windowId: window.id, viewId: id)
    }
    if prototypeViews[id: id] != nil { return .prototypeView(id: id) }
    if menuEditor.menus[id: id] != nil { return .menu(id: id) }
    if let menu = menuEditor.menus.first(where: { $0.items.contains { $0.id == id } }) {
      return .menuItem(menuId: menu.id, itemId: id)
    }
    if let operation = graphqlEditor.config.operations.first(where: { $0.id == id || $0.name == id }) {
      return .apiOperation(id: operation.id)
    }
    if id == "api" { return .api }
    return nil
  }
}

extension BuildStatus {
  var description: String {
    switch self {
    case .idle: "idle"
    case .building: "building"
    case .cleaning: "cleaning"
    case .running: "running"
    case .succeeded: "succeeded"
    case .failed(let code): "failed (exit \(code))"
    }
  }
}

extension JSONEncoder {
  static var pretty: JSONEncoder {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    return encoder
  }
}

/// Every build setting with its description and resolved values, for agents.
private func buildSettingsListing(_ settings: BuildSettings) -> [String: Any] {
  func value(_ key: BuildSettingInfo.Key, _ configuration: BuildSettings.Configuration) -> Any {
    switch key {
    case .optimization: settings.optimization(for: configuration)?.rawValue ?? "default (CMake's own flags)"
    case .debugLogging: settings.debugLogging(for: configuration)
    case .cppExceptions: settings.resolvedExceptions
    case .cppRuntimeTypes: settings.resolvedRuntimeTypes
    case .checkLaunchLimits: settings.resolvedCheckLaunchLimits
    }
  }
  let stored = (try? JSONSerialization.jsonObject(with: JSONEncoder().encode(settings))) ?? [:]
  return [
    "stored": stored,
    "settings": BuildSettingInfo.all.map { info -> [String: Any] in
      var entry: [String: Any] = [
        "key": info.key.rawValue, "title": info.title, "group": info.group,
        "summary": info.summary, "effect": info.effect,
        "debug": value(info.key, .debug), "release": value(info.key, .release),
        "customized": (stored as? [String: Any])?[info.key.rawValue] != nil,
      ]
      switch info.kind {
      case .choicePerConfiguration:
        entry["perConfiguration"] = true
        entry["values"] = BuildSettings.Optimization.allCases.map(\.rawValue)
      case .togglePerConfiguration:
        entry["perConfiguration"] = true
        entry["values"] = [true, false]
      case .toggle:
        entry["perConfiguration"] = false
        entry["values"] = [true, false]
      }
      return entry
    },
  ]
}
