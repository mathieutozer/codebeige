import AppKit
import BeigeEnvironment
import Foundation
import Observation

/// What the Projects window shows and does: recent projects, and the sample
/// apps from the catalog.
@MainActor
@Observable
public final class ProjectsModel {
  public enum Filter: Hashable {
    case all, bundled, catalog, opened
    case topic(String)
  }

  public enum Section: Hashable {
    case recent, pinned
    case samples(Filter)
  }

  /// The window's model, so menus can choose a section before opening it.
  public static let shared = ProjectsModel()

  public var section: Section = .recent
  public var search = ""
  public var library: SampleLibrary?
  public var entries: [SampleEntry] = []
  public var emulators: [MachineSpec] = []
  public var selection: SampleEntry.ID?
  public var projects: [RecentProject] = []
  public var projectSelection: RecentProject.ID?
  public var isSetUp = false
  public var refreshing = false
  /// The sample being copied, while it is.
  public var opening: SampleEntry.ID?
  /// The last thing that went wrong, for the window to show.
  public var problem: String?

  public init(library: SampleLibrary? = nil, emulators: [MachineSpec]? = nil, projects: [RecentProject] = []) {
    self.library = library
    if let library { entries = library.entries() }
    if let emulators { self.emulators = emulators }
    self.projects = projects
    selection = entries.first?.id
    projectSelection = projects.first?.id
  }

  /// Reads the recent projects, the catalog, what was opened and the emulators again.
  public func reload() {
    library = SampleLibrary.app()
    entries = library?.entries() ?? []
    emulators = SampleLibrary.emulatorSpecs()
    isSetUp = SetupLocations.manifest != nil
    // -CodeBeige.projectsHideRecents YES shows the first-launch layout, for trying it.
    projects = UserDefaults.standard.bool(forKey: "CodeBeige.projectsHideRecents") ? [] : RecentProjects.app().projects
    if selection == nil || !entries.contains(where: { $0.id == selection }) { selection = entries.first?.id }
    if projectSelection == nil || !projects.contains(where: { $0.id == projectSelection }) { projectSelection = projects.first?.id }
  }

  // MARK: - What's shown

  public var showsProjects: Bool {
    if case .samples = section { return false }
    return true
  }

  /// No recent projects: the welcome, the start tiles and a few samples.
  public var isFirstLaunch: Bool { section == .recent && projects.isEmpty && search.isEmpty }

  public var selected: SampleEntry? { entries.first { $0.id == selection } }
  public var selectedProject: RecentProject? { projects.first { $0.id == projectSelection } }

  public var topics: [String] { Array(Set(entries.flatMap(\.sample.topics))).sorted() }

  public var visibleProjects: [RecentProject] {
    projects.filter { (section != .pinned || $0.isPinned) && matchesSearch([$0.name, $0.folder]) }
  }

  public var visible: [SampleEntry] {
    guard case let .samples(filter) = section else { return [] }
    return entries.filter { matches($0, filter) && matchesSample($0) }
  }

  /// Searching from Recent or Pinned reaches the sample apps too.
  public var matchingSamples: [SampleEntry] {
    guard showsProjects, !search.trimmingCharacters(in: .whitespaces).isEmpty else { return [] }
    return entries.filter(matchesSample)
  }

  private func matchesSample(_ entry: SampleEntry) -> Bool {
    matchesSearch([entry.sample.name, entry.sample.summary] + entry.sample.topics)
  }

  public func count(_ filter: Filter) -> Int { entries.filter { matches($0, filter) }.count }
  public var pinnedCount: Int { projects.filter(\.isPinned).count }

  public var subtitle: String {
    let recent = projects.isEmpty ? "No recent projects yet" : "\(projects.count) recent \(projects.count == 1 ? "project" : "projects")"
    return "\(recent) · \(entries.count) sample \(entries.count == 1 ? "app" : "apps")"
  }

  private func matches(_ entry: SampleEntry, _ filter: Filter) -> Bool {
    switch filter {
    case .all: true
    case .bundled: entry.state == .bundled
    case .catalog: entry.state != .bundled
    case .opened: entry.openedFolder != nil
    case let .topic(topic): entry.sample.topics.contains(topic)
    }
  }

  private func matchesSearch(_ fields: [String]) -> Bool {
    let query = search.trimmingCharacters(in: .whitespaces)
    return query.isEmpty || fields.contains { $0.localizedCaseInsensitiveContains(query) }
  }

  // MARK: - Projects

  /// Called once a project or sample is opening, so the window can step aside.
  public var onOpen: (() -> Void)?

  public func openProject(_ project: RecentProject) {
    NSDocumentController.shared.openDocument(withContentsOf: project.url, display: true) { _, _, error in
      Task { @MainActor in
        if let error { self.problem = error.localizedDescription } else { self.onOpen?() }
      }
    }
  }

  public func pinProject(_ project: RecentProject, to version: String) {
    do {
      try RecentProjects.pin(project, to: version)
      problem = nil
    } catch {
      problem = "Couldn't pin \(project.name): \(error.localizedDescription)"
    }
    reload()
  }

  public func setPinned(_ project: RecentProject, _ pinned: Bool) {
    RecentProjects.setPinned(project.url, pinned)
    reload()
  }

  public func removeFromRecent(_ project: RecentProject) {
    RecentProjects.hide(project.url)
    reload()
  }

  // MARK: - Samples

  public func refresh() async {
    refreshing = true
    defer { refreshing = false }
    do {
      try await Task.detached { try SampleLibrary.refreshCatalog() }.value
      problem = nil
    } catch {
      problem = "Couldn't refresh the catalog: \(error.localizedDescription)"
    }
    reload()
  }

  /// Whether the sample can be opened now: not one pinned past every installed
  /// SDK, and one at a time.
  public func canOpen(_ entry: SampleEntry) -> Bool {
    if case .needsNewerBeige = entry.state { return false }
    return opening == nil
  }

  /// Asks where to put the sample, copies it there, opens it, and runs it in
  /// the emulator when asked to.
  public func open(_ entry: SampleEntry, run: Bool) {
    guard let library, canOpen(entry) else { return }
    let panel = NSOpenPanel()
    panel.canChooseDirectories = true
    panel.canChooseFiles = false
    panel.canCreateDirectories = true
    panel.prompt = "Put It Here"
    panel.message = "Choose a folder for \(entry.sample.name). It gets a folder of its own inside."
    try? FileManager.default.createDirectory(at: SampleLibrary.defaultSamplesFolder, withIntermediateDirectories: true)
    panel.directoryURL = SampleLibrary.defaultSamplesFolder
    guard panel.runModal() == .OK, let parent = panel.url else { return }
    opening = entry.id
    Task {
      defer { opening = nil }
      do {
        let document = try await Task.detached { try library.install(entry, into: parent) }.value
        problem = nil
        reload()
        try await Self.openDocument(document, run: run)
        onOpen?()
      } catch {
        problem = error.localizedDescription
      }
    }
  }

  private static func openDocument(_ url: URL, run: Bool) async throws {
    _ = try await NSDocumentController.shared.openDocument(withContentsOf: url, display: true)
    guard run else { return }
    let path = url.standardizedFileURL.path
    for _ in 0..<50 {
      if let store = MCPServer.shared.openStores.first(where: { $0.documentURL?.standardizedFileURL.path == path }) {
        store.send(.runDestinationSelected(.default))
        store.send(.runButtonTapped)
        return
      }
      try await Task.sleep(for: .milliseconds(200))
    }
  }
}
