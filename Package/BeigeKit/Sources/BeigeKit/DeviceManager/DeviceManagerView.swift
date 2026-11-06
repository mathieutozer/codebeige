import AppKit
import ComposableArchitecture
import DesignSystem
import InspectorKit
import SwiftUI

/// The Devices window (⇧⌘2).
public struct DeviceManagerView: View {
  @Bindable var store: StoreOf<DeviceManagerFeature>
  @State private var showingInspector = true
  /// Beige Link Macs whose setup checklist is showing instead of their screen.
  @State private var showingChecklist: Set<String> = []
  @State private var sheet: Sheet?
  @Environment(\.design) var ds

  private enum Sheet: Identifiable {
    case newEmulator
    /// A blank disk, mounted on this emulator if one is given.
    case newDisk(attachTo: String?)

    var id: String {
      switch self {
      case .newEmulator: "emulator"
      case .newDisk(let id): "disk-\(id ?? "")"
      }
    }
  }

  public init(store: StoreOf<DeviceManagerFeature>) {
    self.store = store
  }

  public var body: some View {
    NavigationSplitView {
      sidebar
        .navigationSplitViewColumnWidth(min: 220, ideal: 250, max: 320)
    } detail: {
      detail
        .inspector(isPresented: $showingInspector) {
          ScrollView { inspector.padding(.horizontal, 14).padding(.top, 6).padding(.bottom, 14) }
            .inspectorColumnWidth(min: 260, ideal: 290, max: 340)
            .toolbar {
              ToolbarSpacer(.flexible)
              ToolbarItem {
                Button("Inspector", systemImage: "sidebar.trailing") { showingInspector.toggle() }
              }
            }
        }
    }
    .navigationTitle(title.0)
    .navigationSubtitle(title.1)
    .toolbar { toolbarContent }
    .onAppear { store.send(.onAppear) }
    .onDisappear { store.send(.onDisappear) }
    .sheet(item: $sheet) { sheet in
      switch sheet {
      case .newEmulator:
        NewEmulatorSheet(roms: store.state.roms, diskImages: store.state.diskImages) {
          store.send(.createEmulatorTapped($0))
        }
      case .newDisk(let attachTo):
        NewDiskImageSheet(machines: store.state.machines, attachTo: attachTo) { url, megabytes, machine in
          store.send(.createDiskTapped(url: url, megabytes: megabytes, attachTo: machine))
        }
      }
    }
    .alert(
      "Something went wrong",
      isPresented: Binding(get: { store.errorMessage != nil }, set: { if !$0 { store.errorMessage = nil } }),
      presenting: store.errorMessage
    ) { _ in
      Button("OK") {}
    } message: { Text($0) }
  }

  private var title: (String, String) {
    switch store.selection {
    case .emulator(let id):
      guard let machine = store.state.machine(id) else { return ("Devices", "") }
      let model = store.prefs[id]?.modelID.flatMap { id in emulatedModels.first { $0.id == id }?.name }
      return (machine.name, [machine.kind.rawValue, model].compactMap { $0 }.joined(separator: " · "))
    case .device(let id):
      let device = store.registry.realDevices.first { $0.id == id }
      let method = device?.transport.map(\.title)
      return (device?.name ?? "Device", (["Real device"] + [device?.systemVersion, method].compactMap { $0 }.filter { !$0.isEmpty }).joined(separator: " · "))
    case .roms: return ("ROMs", "\(store.state.roms.count) ROMs")
    case .diskImages: return ("Disk Images", "\(store.state.diskImages.count) images")
    case .sharedFolders: return ("Shared Folders", "Mac folders that show up on the Classic desktop")
    case nil: return ("Devices", "")
    }
  }

  // MARK: - Toolbar

  @ToolbarContentBuilder
  private var toolbarContent: some ToolbarContent {
    ToolbarItem(placement: .navigation) {
      Menu {
        Button("New Emulator…", systemImage: "desktopcomputer") { sheet = .newEmulator }
        Button("Add Emulator…", systemImage: "doc.badge.plus") { chooseFiles(directories: false) { store.send(.emulatorAdded(prefsFile: $0[0])) } }
        Button("Add Real Mac", systemImage: "network") { store.send(.realDeviceAdded) }
        Divider()
        Button("Add ROM…", systemImage: "cpu") { chooseFiles(multiple: true) { store.send(.libraryFilesAdded($0, .rom)) } }
        Button("New Disk Image…", systemImage: "externaldrive.badge.plus") {
          if case .emulator(let id) = store.selection { sheet = .newDisk(attachTo: id) } else { sheet = .newDisk(attachTo: nil) }
        }
        Button("Add Disk Image…", systemImage: "externaldrive") { chooseFiles(multiple: true) { store.send(.libraryFilesAdded($0, .diskImage)) } }
      } label: {
        Label("Add", systemImage: "plus")
      }
    }
    if case .emulator(let id) = store.selection {
      ToolbarItemGroup(placement: .primaryAction) {
        if store.busy.contains(id) {
          ProgressView().controlSize(.small)
        } else if store.running[id] == nil {
          Button("Start", systemImage: "power") { store.send(.startTapped(id)) }
        } else {
          Button("Stop", systemImage: "stop.fill") { store.send(.stopTapped(id)) }
          Button("Restart", systemImage: "arrow.counterclockwise") { store.send(.restartTapped(id)) }
          if let machine = store.state.machine(id), !EmulatorCapabilities.of(machine.executable).hiddenWindow {
            Button("Show Window", systemImage: "macwindow") { store.send(.showWindowTapped(id)) }
          }
        }
      }
    }
  }

  // MARK: - Sidebar

  private var sidebar: some View {
    List(selection: $store.selection) {
      Section("Emulators") {
        ForEach(store.state.machines) { machine in
          DeviceRow(
            name: machine.name,
            subtitle: [machine.kind.rawValue, store.prefs[machine.id]?.modelID.flatMap { id in emulatedModels.first { $0.id == id }?.name }]
              .compactMap { $0 }.joined(separator: " · "),
            trailing: machine.kind.architecture,
            symbol: "desktopcomputer",
            status: store.running[machine.id] != nil ? .running : nil,
            rename: renameField(.emulator(machine.id), machine.name)
          )
          .tag(DeviceManagerFeature.Selection.emulator(machine.id))
        }
      }
      Section("Devices") {
        ForEach(store.registry.realDevices) { device in
          DeviceRow(
            name: device.name,
            subtitle: deviceSubtitle(device),
            trailing: device.systemVersion.replacingOccurrences(of: "Mac OS X ", with: "").replacingOccurrences(of: "Mac OS ", with: ""),
            symbol: device.transport == .appleShare ? "server.rack" : "display",
            status: setupStatus(device.id),
            updateTo: LinkUpdates.shared.isBehind(device) ? LinkUpdates.shared.latest : nil,
            rename: renameField(.device(device.id), device.name)
          )
          .tag(DeviceManagerFeature.Selection.device(device.id))
        }
      }
      Section("Library") {
        LibraryRow(title: "ROMs", symbol: "cpu", count: store.state.roms.count)
          .tag(DeviceManagerFeature.Selection.roms)
        LibraryRow(title: "Disk Images", symbol: "externaldrive", count: store.state.diskImages.count)
          .tag(DeviceManagerFeature.Selection.diskImages)
        LibraryRow(title: "Shared Folders", symbol: "folder", count: store.state.sharedFolders.count)
          .tag(DeviceManagerFeature.Selection.sharedFolders)
      }
    }
    .contextMenu(forSelectionType: DeviceManagerFeature.Selection.self) { items in
      if let item = items.first { menu(for: item) }
    } primaryAction: { items in
      // Double-click or Return renames, as in the Finder.
      if let item = items.first { store.send(.renameStarted(item)) }
    }
  }

  @ViewBuilder
  private func menu(for item: DeviceManagerFeature.Selection) -> some View {
    switch item {
    case .emulator(let id):
      if let machine = store.state.machine(id) {
        Button("Duplicate") { store.send(.duplicateTapped(id)) }
        Button("Rename") { store.send(.renameStarted(item)) }
        Divider()
        Button("Show Prefs in Finder") { reveal(machine.preferencesFile) }
        if !machine.isManaged {
          Divider()
          Button("Remove", role: .destructive) { store.send(.emulatorRemoved(id)) }
        }
      }
    case .device(let id):
      Button("Rename") { store.send(.renameStarted(item)) }
      Divider()
      Button("Remove", role: .destructive) { store.send(.realDeviceRemoved(id)) }
    case .roms, .diskImages, .sharedFolders:
      EmptyView()
    }
  }

  /// The name field for the row being renamed, if it's this one.
  private func renameField(_ item: DeviceManagerFeature.Selection, _ name: String) -> InlineNameField? {
    guard store.renaming == item else { return nil }
    return InlineNameField(
      name: name, onCommit: { store.send(.renamed(item, $0)) }, onCancel: { store.send(.renameCancelled) })
  }

  private func setupStatus(_ id: String) -> DeviceRow.Status? {
    guard let steps = store.setups[id] else { return nil }
    if store.state.isReady(id) { return .running }
    return steps.contains { $0.status == .failed } ? .offline : nil
  }

  private func deviceSubtitle(_ device: RealDevice) -> String {
    switch device.transport {
    case nil: "Not set up"
    case .ssh: device.hostName.isEmpty ? "SSH · no address yet" : device.hostName
    case .appleShare: device.sharesLocally ? "AppleShare · this Mac" : "AppleShare · \(device.hostName)"
    case .link: device.hostName.isEmpty ? "\(AppBrand.linkName) · no address yet" : "\(AppBrand.linkName) · \(device.hostName)"
    }
  }

  // MARK: - Detail

  @ViewBuilder
  private var detail: some View {
    switch store.selection {
    case .emulator(let id):
      if let machine = store.state.machine(id) { emulatorStage(machine) }
    case .device(let id):
      if let device = store.registry.realDevices.first(where: { $0.id == id }) { deviceStage(device) }
    case .roms:
      Table(store.state.roms) {
        TableColumn("Name") { row in fileLabel(row.info.path, symbol: "cpu") }
        TableColumn("Machine") { row in Text(row.info.machine ?? "Unknown").foregroundStyle(row.info.machine == nil ? .secondary : .primary) }
        TableColumn("Checksum") { row in Text(row.info.checksum).font(.system(.body, design: .monospaced)) }
          .width(90)
        TableColumn("Size") { row in Text(formattedSize(row.info.size)) }
          .width(70)
        TableColumn("Used by") { row in usedBy(row.usedBy) }
      }
      .contextMenu(forSelectionType: String.self) { paths in
        if let path = paths.first { Button("Show in Finder") { reveal(path) } }
      }
    case .diskImages:
      Table(store.state.diskImages) {
        TableColumn("Name") { row in fileLabel(row.path, symbol: row.path.hasSuffix(".iso") ? "opticaldisc" : "externaldrive") }
        TableColumn("Size") { row in Text(formattedSize(fileSize(row.path))) }
          .width(80)
        TableColumn("Used by") { row in usedBy(row.usedBy) }
        TableColumn("Location") { row in Text(abbreviated(row.path)).foregroundStyle(.secondary).truncationMode(.middle) }
      }
      .contextMenu(forSelectionType: String.self) { paths in
        if let path = paths.first { Button("Show in Finder") { reveal(path) } }
      }
    case .sharedFolders:
      Table(store.state.sharedFolders) {
        TableColumn("Folder") { row in fileLabel(row.path, symbol: "folder") }
        TableColumn("Location") { row in Text(abbreviated(row.path)).foregroundStyle(.secondary) }
        TableColumn("Mounted by") { row in usedBy(row.usedBy) }
      }
      .contextMenu(forSelectionType: String.self) { paths in
        if let path = paths.first { Button("Show in Finder") { reveal(path) } }
      }
    case nil:
      ContentUnavailableView("No Selection", systemImage: "desktopcomputer")
    }
  }

  private func emulatorStage(_ machine: EmulatorMachine) -> some View {
    let pid = store.running[machine.id]
    let prefs = store.prefs[machine.id]
    return ZStack(alignment: .bottom) {
      LinearGradient(colors: [Color(white: 0.96), Color(white: 0.9)], startPoint: .top, endPoint: .bottom)
        .ignoresSafeArea()
      if let pid {
        // The whole stage: zoomed in, the screen scrolls edge to edge.
        EmulatorScreen(machine: machine, pid: pid, screenHeight: prefs?.screenSize?.height)
      } else {
        VStack(spacing: 14) {
          Spacer(minLength: 20)
          VStack(spacing: 12) {
            Image(systemName: "desktopcomputer")
              .font(.system(size: 64, weight: .thin))  // swiftlint:disable:this hardcoded_font
              .foregroundStyle(.secondary)
            Text("\(machine.name) isn't running").font(.title3.weight(.semibold))
            Text(summary(prefs)).foregroundStyle(.secondary)
            Button("Start", systemImage: "power") { store.send(.startTapped(machine.id)) }
              .buttonStyle(.glassProminent)
              .controlSize(.large)
              .disabled(store.busy.contains(machine.id))
          }
          .frame(maxWidth: .infinity, maxHeight: .infinity)
          Spacer(minLength: 70)
        }
        .padding(24)
      }

      if pid != nil {
        HStack(spacing: 8) {
          Circle().fill(.green).frame(width: 8, height: 8)
          Text(store.busy.contains(machine.id) ? "Shutting down… (force-quits if the Mac doesn't respond)" : "Running · \(summary(prefs))")
            .foregroundStyle(.secondary)
          Divider().frame(height: 14)
          ScreenZoomMenu(deviceID: machine.id)
          SaveScreenshotButton(deviceName: machine.name) {
            guard let image = SharedFramebuffer(path: machine.framebufferPath)?.snapshot() else {
              throw DeviceError("This emulator doesn't share its screen with \(AppBrand.name).")
            }
            return image
          }
        }
        .padding(.horizontal, 14)
        .frame(height: 32)
        .glassEffect(.regular, in: .capsule)
        .padding(.bottom, 20)
      }
    }
  }

  @ViewBuilder
  private func deviceStage(_ device: RealDevice) -> some View {
    // A Beige Link Mac that has answered before shows its screen.
    if device.transport == .link, !device.hostName.isEmpty, !device.systemVersion.isEmpty,
      !showingChecklist.contains(device.id) || store.state.isReady(device.id)
    {
      LinkStage(device: device) { showingChecklist.insert(device.id) }
    } else {
      RealMacStage(store: store, device: device)
    }
  }

  // MARK: - Inspector

  @ViewBuilder
  private var inspector: some View {
    switch store.selection {
    case .emulator(let id):
      if let machine = store.state.machine(id) {
        EmulatorInspector(
          machine: machine,
          prefs: store.prefs[id] ?? EmulatorPrefs(text: ""),
          isRunning: store.running[id] != nil && !store.busy.contains(id),
          onPrefsChange: { store.send(.prefsChanged(machineID: id, $0)) },
          onMachineChange: { store.send(.machineChanged($0)) },
          onRestart: { store.send(.restartTapped(id)) },
          onNewDisk: { sheet = .newDisk(attachTo: id) }
        )
      }
    case .device(let id):
      if let device = store.registry.realDevices.first(where: { $0.id == id }) {
        RealDeviceInspector(
          device: device,
          onChange: { store.send(.realDeviceChanged($0)) },
          onCommit: { store.send(.setupCheckTapped(id)) },
          onRemove: { store.send(.realDeviceRemoved(id)) }
        )
      }
    case .roms:
      libraryNote("ROMs", "Each emulator boots from a ROM dumped from a real Mac. \(AppBrand.name) identifies known ROMs by the checksum in their first 4 bytes. Add ROMs here to make them easy to pick in an emulator's settings.")
    case .diskImages:
      libraryNote("Disk Images", "Hard disk and CD images the emulators mount. The first disk is usually the boot disk with the System Folder on it.")
    case .sharedFolders:
      libraryNote("Shared Folders", "Basilisk II and SheepShaver mount one Mac folder each on the Classic desktop. Run copies the built app into the \(AppBrand.name) emulator's shared folder.")
    case nil:
      EmptyView()
    }
  }

  private func libraryNote(_ title: String, _ text: String) -> some View {
    InspectorSection(title) {
      Text(text)
        .font(ds.typography.caption)
        .foregroundStyle(ds.colors.textSecondary)
        .fixedSize(horizontal: false, vertical: true)
    }
  }

  // MARK: - Helpers

  private func summary(_ prefs: EmulatorPrefs?) -> String {
    guard let prefs else { return "" }
    var parts: [String] = []
    if let size = prefs.screenSize { parts.append("\(size.width) × \(size.height)") }
    parts.append(colorDepthChoices.first { $0.bits == prefs.colorDepth }?.name ?? "\(prefs.colorDepth)-bit")
    if prefs.memoryMB > 0 { parts.append("\(prefs.memoryMB) MB") }
    return parts.joined(separator: " · ")
  }

  private func fileLabel(_ path: String, symbol: String) -> some View {
    Label((path as NSString).lastPathComponent, systemImage: symbol)
  }

  private func usedBy(_ names: [String]) -> some View {
    Text(names.isEmpty ? "Not used" : names.joined(separator: ", "))
      .foregroundStyle(names.isEmpty ? .secondary : .primary)
  }
}

// MARK: - Sidebar rows

private struct DeviceRow: View {
  enum Status { case running, offline }

  let name: String
  let subtitle: String
  let trailing: String
  let symbol: String
  let status: Status?
  /// A newer Beige Link for this Mac, shown as "↑ 6" beside its system version.
  var updateTo: Int? = nil
  /// Shown in place of the name while it's being renamed.
  var rename: InlineNameField? = nil

  var body: some View {
    HStack(spacing: 10) {
      Image(systemName: symbol)
        .font(.system(size: 14))  // swiftlint:disable:this hardcoded_font
        .frame(width: 30, height: 30)
        .background(.background, in: Circle())
        .overlay(Circle().strokeBorder(.separator))
      VStack(alignment: .leading, spacing: 1) {
        if let rename {
          rename
        } else {
          Text(name).fontWeight(.medium).lineLimit(1)
        }
        HStack(spacing: 4) {
          if let status {
            Circle().fill(status == .running ? .green : .red).frame(width: 6, height: 6)
          }
          Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
        }
      }
      Spacer(minLength: 4)
      if let updateTo {
        Label("\(updateTo)", systemImage: "arrow.up")
          .labelStyle(.titleAndIcon)
          .font(.caption2.weight(.semibold))
          .foregroundStyle(.orange)
          .padding(.horizontal, 5)
          .padding(.vertical, 1)
          .background(Color.orange.opacity(0.15), in: Capsule())
          .help("\(AppBrand.linkName) \(updateTo) is available for this Mac")
      }
      Text(trailing).font(.caption).foregroundStyle(.secondary)
    }
    .padding(.vertical, 3)
  }
}

/// A sidebar name edited in place: Return or clicking away keeps it, Escape
/// puts the old one back (and so does an empty name).
private struct InlineNameField: View {
  let name: String
  let onCommit: (String) -> Void
  let onCancel: () -> Void
  @State private var draft = ""
  @State private var finished = false
  @FocusState private var focused: Bool

  var body: some View {
    TextField("Name", text: $draft)
      .textFieldStyle(.roundedBorder)
      .fontWeight(.medium)
      .focused($focused)
      .onAppear {
        draft = name
        // After the row has the field, or the focus doesn't take.
        DispatchQueue.main.async { focused = true }
      }
      .onSubmit { finish { onCommit(draft) } }
      .onExitCommand { finish { onCancel() } }
      .onChange(of: focused) { _, isFocused in
        if !isFocused { finish { onCommit(draft) } }
      }
  }

  private func finish(_ action: () -> Void) {
    guard !finished else { return }
    finished = true
    action()
  }
}

private struct LibraryRow: View {
  let title: String
  let symbol: String
  let count: Int

  var body: some View {
    Label {
      HStack {
        Text(title)
        Spacer()
        Text("\(count)").font(.caption).foregroundStyle(.secondary)
      }
    } icon: {
      Image(systemName: symbol)
    }
  }
}

// MARK: - Shared helpers

@MainActor
func chooseFiles(multiple: Bool = false, directories: Bool = false, then handle: @escaping ([URL]) -> Void) {
  let panel = NSOpenPanel()
  panel.allowsMultipleSelection = multiple
  panel.canChooseDirectories = directories
  panel.canChooseFiles = !directories
  panel.begin { response in
    if response == .OK, !panel.urls.isEmpty { handle(panel.urls) }
  }
}

func reveal(_ path: String) {
  NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
}

func abbreviated(_ path: String) -> String {
  (path as NSString).abbreviatingWithTildeInPath
}
