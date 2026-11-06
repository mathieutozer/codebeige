import AppKit
import BeigeEnvironment
import SwiftUI

/// The Projects window: recent projects and the sample apps in the sidebar, a
/// grid of either, and an inspector for the selected one. With no recent
/// projects it welcomes the user (File › Projects, ⇧⌘1).
public struct ProjectsView: View {
  @State private var model: ProjectsModel
  @State private var showsInspector = true
  @Environment(\.openWindow) private var openWindow
  @Environment(\.dismissWindow) private var dismissWindow
  private let loadsOnAppear: Bool

  /// The window, on the shared model the menus set a section on.
  public init() {
    _model = State(initialValue: ProjectsModel.shared)
    loadsOnAppear = true
  }

  /// A fixed model, for tests and previews.
  init(model: ProjectsModel) {
    _model = State(initialValue: model)
    loadsOnAppear = false
  }

  public var body: some View {
    NavigationSplitView {
      sidebar
        .navigationSplitViewColumnWidth(min: 240, ideal: 250)
    } detail: {
      // The detail column's own toolbar, so these sit beside the search
      // field rather than over the sidebar.
      detail
        .toolbar {
          ToolbarItem(placement: .primaryAction) {
            Button { openWindow(id: "new-project") } label: { Label("New Project", systemImage: "plus") }
              .help("Make a new Classic Mac app")
          }
          ToolbarItem(placement: .primaryAction) {
            Button {
              Task { await model.refresh() }
            } label: {
              if model.refreshing { ProgressView().controlSize(.small) } else { Label("Refresh Catalog", systemImage: "arrow.clockwise") }
            }
            .help("Fetch the latest sample catalog from git")
            .disabled(model.refreshing)
          }
          // Here rather than on the inspector, so it stays when the inspector is hidden.
          ToolbarItem(placement: .primaryAction) {
            Button { showsInspector.toggle() } label: { Label("Inspector", systemImage: "sidebar.trailing") }
              .help(showsInspector ? "Hide the inspector" : "Show the inspector")
          }
        }
        .inspector(isPresented: inspectorShown) {
          Group {
            if model.showsProjects {
              if let project = model.selectedProject {
                RecentProjectInspector(project: project, model: model)
              } else {
                ContentUnavailableView("No Project Selected", systemImage: "folder")
              }
            } else if let entry = model.selected {
              SampleInspector(entry: entry, model: model)
            } else {
              ContentUnavailableView("No Sample Selected", systemImage: "square.grid.2x2")
            }
          }
          .inspectorColumnWidth(min: 280, ideal: 300, max: 360)
        }
    }
    .navigationTitle("Projects")
    .navigationSubtitle(model.subtitle)
    .searchable(text: $model.search, placement: .toolbar, prompt: "Search projects and samples")
    .onAppear {
      if loadsOnAppear { model.reload() }
      // Opening a project or sample from here closes the window, as Xcode's welcome window does.
      model.onOpen = { dismissWindow(id: "projects") }
    }
    .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
      if loadsOnAppear { model.reload() }
    }
  }

  /// The first-launch layout has nothing to inspect.
  private var inspectorShown: Binding<Bool> {
    Binding(get: { showsInspector && !model.isFirstLaunch }, set: { showsInspector = $0 })
  }

  private var sidebar: some View {
    List(selection: $model.section) {
      Section("Projects") {
        Label("Recent", systemImage: "clock").badge(model.projects.count).tag(ProjectsModel.Section.recent)
        if model.pinnedCount > 0 {
          Label("Pinned", systemImage: "star").badge(model.pinnedCount).tag(ProjectsModel.Section.pinned)
        }
      }
      Section("Sample Apps") {
        row("All Samples", "square.grid.2x2", .all)
        row("Bundled with \(AppBrand.name)", "shippingbox", .bundled)
        row("From the Catalog", "icloud", .catalog)
        row("Already Opened", "folder", .opened)
      }
      Section("Topics") {
        ForEach(model.topics, id: \.self) { topic in row(topic, "tag", .topic(topic)) }
      }
    }
  }

  private func row(_ title: String, _ symbol: String, _ filter: ProjectsModel.Filter) -> some View {
    Label(title, systemImage: symbol)
      .badge(model.count(filter))
      .tag(ProjectsModel.Section.samples(filter))
  }

  @ViewBuilder private var detail: some View {
    if model.isFirstLaunch {
      FirstLaunchView(model: model)
    } else {
      grid
    }
  }

  private var grid: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 14) {
        if let problem = model.problem {
          Label(problem, systemImage: "exclamationmark.triangle.fill")
            .foregroundStyle(.orange)
            .font(.callout)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 220, maximum: 320), spacing: 14)], spacing: 14) {
          if model.showsProjects {
            ForEach(model.visibleProjects) { project in
              ProjectCard(project: project, isSelected: project.id == model.projectSelection)
                .onTapGesture { model.projectSelection = project.id }
                .simultaneousGesture(TapGesture(count: 2).onEnded { model.openProject(project) })
            }
            // Samples that match the search, after the projects.
            ForEach(model.matchingSamples) { entry in
              SampleCard(entry: entry, isSelected: false, isOpening: entry.id == model.opening)
                .onTapGesture {
                  model.selection = entry.id
                  model.section = .samples(.all)
                }
            }
          } else {
            ForEach(model.visible) { entry in
              SampleCard(entry: entry, isSelected: entry.id == model.selection, isOpening: entry.id == model.opening)
                .onTapGesture { model.selection = entry.id }
                .simultaneousGesture(TapGesture(count: 2).onEnded { model.open(entry, run: false) })
            }
          }
        }
      }
      .padding(20)
    }
    .overlay {
      if model.showsProjects ? model.visibleProjects.isEmpty && model.matchingSamples.isEmpty : model.visible.isEmpty {
        if model.search.isEmpty {
          ContentUnavailableView(model.showsProjects ? "No Projects Here" : "No Samples Here", systemImage: "tray")
        } else {
          ContentUnavailableView.search(text: model.search)
        }
      }
    }
  }
}

/// A sample in the grid: its screen, name, state, summary and topics.
struct SampleCard: View {
  let entry: SampleEntry
  let isSelected: Bool
  var isOpening = false

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      SampleThumbnail(url: entry.imageURL)
        .frame(height: 140)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.separator))
      if isOpening {
        ProgressView().progressViewStyle(.linear).controlSize(.small)
      }
      HStack(spacing: 8) {
        FinderIconView(bitmap: entry.finderIcon())
        Text(entry.sample.name).font(.headline).lineLimit(1)
        Spacer(minLength: 6)
        StateBadge(entry: entry).fixedSize()
      }
      Text(entry.sample.summary)
        .font(.callout)
        .foregroundStyle(.secondary)
        .lineLimit(3, reservesSpace: true)
      HStack(spacing: 4) {
        ForEach(entry.sample.topics, id: \.self) { topic in
          Text(topic)
            .font(.caption)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(.quaternary, in: RoundedRectangle(cornerRadius: 4))
        }
      }
    }
    .padding(10)
    .background(.background, in: RoundedRectangle(cornerRadius: 10))
    .overlay(
      RoundedRectangle(cornerRadius: 10)
        .strokeBorder(isSelected ? AnyShapeStyle(.tint) : AnyShapeStyle(.separator), lineWidth: isSelected ? 2 : 1)
    )
    .contentShape(RoundedRectangle(cornerRadius: 10))
  }
}

struct StateBadge: View {
  let entry: SampleEntry

  var body: some View {
    let (symbol, text, tint): (String, String, Color) =
      switch entry.state {
      case .bundled: ("checkmark", "Bundled", .accentColor)
      case .catalog: ("arrow.down.circle", "Download", .secondary)
      case .needsNewerBeige: ("exclamationmark.triangle", "Update \(AppBrand.name)", .orange)
      }
    Label(text, systemImage: symbol)
      .font(.caption.weight(.semibold))
      .foregroundStyle(tint)
      .padding(.horizontal, 7)
      .padding(.vertical, 2)
      .background(tint.opacity(0.12), in: Capsule())
  }
}

/// A classic screen, scaled without smoothing so its pixels stay crisp.
struct SampleThumbnail: View {
  let url: URL?

  var body: some View {
    if let url, let image = NSImage(contentsOf: url) {
      Color.clear.overlay {
        Image(nsImage: image).resizable().interpolation(.none).aspectRatio(contentMode: .fill)
      }
      .clipped()
    } else {
      Rectangle().fill(.quaternary).overlay { Image(systemName: "macwindow").font(.largeTitle).foregroundStyle(.tertiary) }
    }
  }
}

/// The selected sample: its screen, where it comes from, what it needs, which
/// emulators can run it, and Open.
struct SampleInspector: View {
  let entry: SampleEntry
  let model: ProjectsModel

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 14) {
        SampleThumbnail(url: entry.imageURL)
          .frame(height: 170)
          .clipShape(RoundedRectangle(cornerRadius: 8))
          .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.separator))
        HStack(spacing: 10) {
          FinderIconView(bitmap: entry.finderIcon())
          VStack(alignment: .leading, spacing: 3) {
            Text(entry.sample.name).font(.title3.bold())
            Label(source, systemImage: "arrow.triangle.branch")
              .font(.caption)
              .foregroundStyle(.secondary)
              .help(entry.sample.source.repository)
          }
        }
        Text(entry.sample.description)
          .font(.callout)
          .foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
        if case let .needsNewerBeige(message) = entry.state {
          Label(message, systemImage: "exclamationmark.triangle.fill")
            .font(.callout)
            .foregroundStyle(.orange)
            .fixedSize(horizontal: false, vertical: true)
        }
        section("Requires") {
          requirement("shippingbox", "Classic SDK \(entry.sample.sdk)", sdkStatus.0, ok: sdkStatus.1)
          if entry.sample.requires.color == true { requirement("paintpalette", "Color screen", "256 colors or more") }
          if let memory = memoryText { requirement("memorychip", "Memory", memory) }
          if let width = entry.sample.requires.screenWidth, let height = entry.sample.requires.screenHeight {
            requirement("rectangle.dashed", "Screen", "\(width) × \(height) or larger")
          }
        }
        if !model.emulators.isEmpty {
          section("Runs On") {
            ForEach(Array(model.emulators.enumerated()), id: \.offset) { _, machine in
              let reason = SampleCompatibility.check(entry.sample.requires, on: machine)
              HStack(spacing: 8) {
                Image(systemName: "desktopcomputer").foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 1) {
                  Text(machine.name).font(.callout.weight(.medium))
                  Text(reason ?? "\(machine.screenWidth) × \(machine.screenHeight), \(machine.colorBits)-bit, \(machine.ramMB) MB")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: reason == nil ? "checkmark.circle" : "minus.circle")
                  .foregroundStyle(reason == nil ? AnyShapeStyle(.green) : AnyShapeStyle(.tertiary))
              }
            }
          }
        }
        if let folder = entry.openedFolder {
          Button("Show Your Copy in Finder", systemImage: "folder") {
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: folder)])
          }
          .buttonStyle(.link)
        }
        VStack(spacing: 8) {
          Button {
            model.open(entry, run: false)
          } label: {
            Label(entry.state == .bundled ? "Open" : "Download and Open", systemImage: "arrow.down.to.line")
              .frame(maxWidth: .infinity)
          }
          .buttonStyle(.borderedProminent)
          .controlSize(.large)
          Button {
            model.open(entry, run: true)
          } label: {
            Label("Open and Run in Emulator", systemImage: "play").frame(maxWidth: .infinity)
          }
          .controlSize(.large)
          Text("Commit \(entry.sample.source.commit.prefix(7)) · Classic SDK \(entry.sample.sdk)")
            .font(.caption2)
            .foregroundStyle(.tertiary)
        }
        .disabled(!model.canOpen(entry))
        .padding(.top, 4)
      }
      .padding(16)
    }
  }

  private var source: String {
    let repository = entry.sample.source.repository
    let name = repository.split(whereSeparator: { "/:".contains($0) }).last.map { String($0).replacingOccurrences(of: ".git", with: "") }
    return (name ?? repository) + " › " + entry.sample.source.path
  }

  private var sdkStatus: (String, Bool) {
    switch entry.state {
    case .needsNewerBeige: ("Not installed", false)
    default: ("Installed", true)
    }
  }

  private var memoryText: String? {
    let requires = entry.sample.requires
    guard let memory = requires.memoryKB else { return nil }
    let mb = { (kb: Int) in kb % 1024 == 0 ? "\(kb / 1024) MB" : String(format: "%.1f MB", Double(kb) / 1024) }
    if let minimum = requires.minimumMemoryKB, minimum != memory { return "\(mb(memory)), \(mb(minimum)) minimum" }
    return mb(memory)
  }

  private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
    VStack(alignment: .leading, spacing: 6) {
      Text(title.uppercased()).font(.caption2.weight(.semibold)).foregroundStyle(.tertiary)
      content()
    }
  }

  private func requirement(_ symbol: String, _ label: String, _ value: String, ok: Bool = false) -> some View {
    HStack(spacing: 8) {
      Image(systemName: symbol).frame(width: 16).foregroundStyle(.secondary)
      Text(label).font(.callout)
      Spacer()
      Text(value).font(.caption).foregroundStyle(ok ? AnyShapeStyle(.green) : AnyShapeStyle(.secondary))
    }
  }
}
