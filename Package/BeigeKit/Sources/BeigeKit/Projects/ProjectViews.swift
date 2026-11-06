import AppKit
import BeigeEnvironment
import ClassicIcons
import SwiftUI

/// A first-launch tile. Before Workspace Setup, Get Set Up leads and New
/// Project waits; after it, the third tile connects the user's agent.
public struct StartTile: Equatable, Sendable {
  public enum Kind: Equatable, Sendable { case newProject, open, setUp, connectAgent }

  public var kind: Kind
  public var prominent: Bool
  public var dimmed: Bool

  public static func tiles(isSetUp: Bool) -> [StartTile] {
    isSetUp
      ? [StartTile(kind: .newProject, prominent: true, dimmed: false), StartTile(kind: .open, prominent: false, dimmed: false),
         StartTile(kind: .connectAgent, prominent: false, dimmed: false)]
      : [StartTile(kind: .setUp, prominent: true, dimmed: false), StartTile(kind: .newProject, prominent: false, dimmed: true),
         StartTile(kind: .open, prominent: false, dimmed: false)]
  }

  var symbol: String {
    switch kind {
    case .newProject: "plus.square"
    case .open: "folder"
    case .setUp: "externaldrive.badge.plus"
    case .connectAgent: "person.badge.key"
    }
  }

  var title: String {
    switch kind {
    case .newProject: "New Project"
    case .open: "Open…"
    case .setUp: "Get Set Up"
    case .connectAgent: "Connect Your Agent"
    }
  }

  var note: String {
    switch kind {
    case .newProject: dimmed ? "Ready once setup's done; you can design it now." : "A window, a menu bar and main.cpp, ready to build."
    case .open: "A \(AppBrand.name) project, or a Retro68 folder with a CMakeLists.txt."
    case .setUp: "Installs Retro68, the Classic SDK and an emulator, with your agent's help."
    case .connectAgent: "Copies the command that lets Claude Code build and run your apps."
    }
  }
}

/// What the Projects window shows with no recent projects.
struct FirstLaunchView: View {
  let model: ProjectsModel
  @Environment(\.openWindow) private var openWindow
  @State private var copied = false

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 22) {
        VStack(alignment: .leading, spacing: 6) {
          Text("Build something classic").font(.largeTitle.bold())
          Text("Start a new app, open one you have, or begin from a sample that already runs.")
            .foregroundStyle(.secondary)
        }
        .padding(.top, 8)
        HStack(alignment: .top, spacing: 14) {
          ForEach(StartTile.tiles(isSetUp: model.isSetUp), id: \.kind) { tile in
            Button { act(tile) } label: { tileView(tile) }
              .buttonStyle(.plain)
          }
        }
        HStack {
          Text("Start from a sample").font(.title3.bold())
          Spacer()
          Button("See all \(model.entries.count)") { model.section = .samples(.all) }
            .buttonStyle(.link)
        }
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 220, maximum: 320), spacing: 14)], spacing: 14) {
          ForEach(model.entries.prefix(3)) { entry in
            SampleCard(entry: entry, isSelected: false)
              .onTapGesture {
                model.selection = entry.id
                model.section = .samples(.all)
              }
          }
        }
      }
      .padding(24)
    }
  }

  private func tileView(_ tile: StartTile) -> some View {
    VStack(alignment: .leading, spacing: 6) {
      Image(systemName: tile.kind == .connectAgent && copied ? "checkmark" : tile.symbol)
        .font(.title2)
        .frame(height: 24, alignment: .leading)
        .foregroundStyle(tile.prominent ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
      Text(tile.kind == .connectAgent && copied ? "Copied" : tile.title).font(.headline)
      Text(tile.note).font(.callout).foregroundStyle(.secondary).lineLimit(2, reservesSpace: true)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(16)
    .background(tile.prominent ? AnyShapeStyle(.tint.opacity(0.1)) : AnyShapeStyle(.background), in: RoundedRectangle(cornerRadius: 12))
    .overlay(
      RoundedRectangle(cornerRadius: 12)
        .strokeBorder(tile.prominent ? AnyShapeStyle(.tint) : AnyShapeStyle(.separator))
    )
    .opacity(tile.dimmed ? 0.55 : 1)
    .contentShape(RoundedRectangle(cornerRadius: 12))
  }

  private func act(_ tile: StartTile) {
    switch tile.kind {
    case .newProject: openWindow(id: "new-project")
    case .open: NSDocumentController.shared.openDocument(nil)
    case .setUp: NotificationCenter.default.post(name: .showWorkspaceSetup, object: nil)
    case .connectAgent:
      NSPasteboard.general.clearContents()
      NSPasteboard.general.setString("claude mcp add --transport http codebeige \(MCPServer.endpoint)", forType: .string)
      copied = true
    }
  }
}

extension Notification.Name {
  /// Asks the app to show Workspace Setup (it lives in the app target).
  public static let showWorkspaceSetup = Notification.Name("CodeBeige.showWorkspaceSetup")
}

/// A classic Finder icon, pixel for pixel at 32 points: the project's own,
/// or the generic application icon the Finder shows for an app without one.
struct FinderIconView: View {
  let bitmap: IconBitmap?

  static let generic = IconTemplate.application.render(size: 32, options: .init())

  static func shown(_ bitmap: IconBitmap?) -> IconBitmap { bitmap ?? generic }

  var body: some View {
    if let image = Self.shown(bitmap).cgImage {
      Image(decorative: image, scale: 1)
        .resizable()
        .interpolation(.none)
        .frame(width: 32, height: 32)
    }
  }
}

/// A recent project in the grid: its first window, name, folder, when it was
/// opened, where it runs and its Classic SDK pin.
struct ProjectCard: View {
  let project: RecentProject
  let isSelected: Bool

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      ProjectThumbnail(project: project)
        .frame(height: 140)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.separator))
      HStack(alignment: .top, spacing: 8) {
        FinderIconView(bitmap: project.icon)
        VStack(alignment: .leading, spacing: 2) {
          HStack(spacing: 4) {
            Text(project.name).font(.headline)
            if project.isPinned { Image(systemName: "star.fill").font(.caption).foregroundStyle(.yellow) }
          }
          Text(abbreviated(project.folder)).font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
          if let opened = project.lastOpened {
            Label("Opened \(opened.formatted(.relative(presentation: .named)))", systemImage: "clock")
              .font(.caption)
              .foregroundStyle(.tertiary)
          }
        }
      }
      HStack(spacing: 4) {
        if let destination = project.destination { chip(destination, "display", tint: .secondary) }
        pinChip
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

  @ViewBuilder private var pinChip: some View {
    if project.sdk?.problem != nil {
      chip("No SDK fits", "exclamationmark.triangle", tint: .orange)
    } else if let pin = project.pin, let version = SDKVersion(pin) {
      chip("SDK \(version.line)", "shippingbox", tint: .accentColor)
    } else {
      chip("Not pinned", "shippingbox", tint: .secondary)
    }
  }

  private func chip(_ text: String, _ symbol: String, tint: Color) -> some View {
    Label(text, systemImage: symbol)
      .font(.caption)
      .foregroundStyle(tint)
      .padding(.horizontal, 6)
      .padding(.vertical, 2)
      .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 4))
  }
}

/// A project's first window, drawn by Code Beige, crisp and centred on a quiet backdrop.
struct ProjectThumbnail: View {
  let project: RecentProject

  var body: some View {
    ZStack {
      Rectangle().fill(.quaternary.opacity(0.5))
      if let image = project.thumbnail() {
        Image(nsImage: image).resizable().interpolation(.none).aspectRatio(contentMode: .fit).padding(8)
      } else {
        VStack(spacing: 6) {
          Image(systemName: "macwindow").font(.title)
          Text("No preview yet").font(.caption)
        }
        .foregroundStyle(.tertiary)
      }
    }
  }
}

/// The selected recent project: where it is, what it is, where it runs, its
/// Classic SDK pin, and Open.
struct RecentProjectInspector: View {
  let project: RecentProject
  let model: ProjectsModel

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 14) {
        ProjectThumbnail(project: project)
          .frame(height: 170)
          .clipShape(RoundedRectangle(cornerRadius: 8))
          .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.separator))
        HStack(spacing: 10) {
          FinderIconView(bitmap: project.icon)
          VStack(alignment: .leading, spacing: 3) {
            Text(project.name).font(.title3.bold())
            Label(abbreviated(project.folder), systemImage: "folder").font(.caption).foregroundStyle(.secondary)
          }
        }
        section("Project") {
          if let opened = project.lastOpened {
            row("clock", "Last opened", opened.formatted(date: .abbreviated, time: .shortened))
          }
          if let product = project.productTitle {
            row("app", "Product", [product, project.creator].compactMap { $0 }.joined(separator: " · "))
          }
          if let destination = project.destination { row("display", "Runs on", destination) }
        }
        section("Classic SDK") {
          row("shippingbox", "Pinned to", project.pin ?? "Not pinned")
          if let sdk = project.sdk?.buildsWith {
            row("hammer", "Builds with", "\(sdk.version) · \(sdk.isDefault && SetupLocations.manifest?.isManagedSDK != true ? "your checkout" : "managed")")
          } else if let problem = project.sdk?.problem {
            Text(problem).font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
          } else if project.sdk?.isSetUp == false {
            row("hammer", "Builds with", "Set up \(AppBrand.name) to build")
          }
          switch project.sdk?.action {
          case let .pin(version):
            Button("Pin to \(version)", systemImage: "pin") { model.pinProject(project, to: version.description) }.buttonStyle(.link)
          case let .use(version):
            Button("Use \(version)", systemImage: "arrow.up.circle") { model.pinProject(project, to: version.description) }.buttonStyle(.link)
          case nil:
            EmptyView()
          }
        }
        VStack(spacing: 8) {
          Button {
            model.openProject(project)
          } label: {
            Label("Open", systemImage: "folder").frame(maxWidth: .infinity)
          }
          .buttonStyle(.borderedProminent)
          .controlSize(.large)
          Button {
            NSWorkspace.shared.activateFileViewerSelecting([project.url])
          } label: {
            Label("Show in Finder", systemImage: "magnifyingglass").frame(maxWidth: .infinity)
          }
          .controlSize(.large)
          HStack {
            Button(project.isPinned ? "Unpin" : "Pin to Projects") { model.setPinned(project, !project.isPinned) }
            Spacer()
            Button("Remove from Recent") { model.removeFromRecent(project) }
          }
          .buttonStyle(.link)
          .font(.caption)
        }
        .padding(.top, 4)
      }
      .padding(16)
    }
  }

  private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
    VStack(alignment: .leading, spacing: 6) {
      Text(title.uppercased()).font(.caption2.weight(.semibold)).foregroundStyle(.tertiary)
      content()
    }
  }

  private func row(_ symbol: String, _ label: String, _ value: String) -> some View {
    HStack(spacing: 8) {
      Image(systemName: symbol).frame(width: 16).foregroundStyle(.secondary)
      Text(label).font(.callout)
      Spacer()
      Text(value).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
    }
  }
}
