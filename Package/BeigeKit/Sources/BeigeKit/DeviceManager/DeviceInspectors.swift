import DesignSystem
import InspectorKit
@preconcurrency import ScreenCaptureKit
import SwiftUI

/// Settings for one emulator, written straight back to its prefs file.
struct EmulatorInspector: View {
  let machine: EmulatorMachine
  let prefs: EmulatorPrefs
  let isRunning: Bool
  let onPrefsChange: (EmulatorPrefs) -> Void
  let onMachineChange: (EmulatorMachine) -> Void
  let onRestart: () -> Void
  var onNewDisk: () -> Void = {}

  @Environment(\.design) var ds

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      if isRunning {
        notice("Machine settings take effect after restarting. CRT display changes apply immediately.", symbol: "arrow.counterclockwise.circle") {
          InspectorButton("Restart", icon: "arrow.counterclockwise", action: onRestart)
        }
      }
      if machine.isManaged {
        EmulatorLinkSetup(isRunning: isRunning)
      }

      InspectorSection("Machine") {
        InspectorGroup {
          if machine.isManaged {
            InspectorRow(label: "Emulator", value: machine.kind.rawValue)
          } else {
            TextFieldRow(label: "Name", value: Binding(get: { machine.name }, set: { name in update { $0.name = name } }))
            InspectorPickerRow(
              "Emulator", selection: machine.kind, options: EmulatorKind.allCases, title: \.rawValue
            ) { kind in update { $0.kind = kind } }
            TextFieldRow(label: "App", value: Binding(get: { machine.executable }, set: { path in update { $0.executable = path } }))
          }
          if machine.kind == .basiliskII {
            InspectorPickerRow(
              "Model",
              selection: prefs.modelID ?? -1,
              options: [-1] + emulatedModels.map(\.id),
              title: { id in emulatedModels.first { $0.id == id }?.name ?? "Not set" }
            ) { id in edit { $0.modelID = id < 0 ? nil : id } }
            InspectorPickerRow(
              "CPU",
              selection: prefs.cpu ?? -1,
              options: [-1] + emulatedCPUs.map(\.id),
              title: { id in emulatedCPUs.first { $0.id == id }?.name ?? "Not set" }
            ) { id in edit { $0.cpu = id < 0 ? nil : id } }
            InspectorToggleRow("FPU", isOn: Binding(get: { prefs.fpu }, set: { on in edit { $0.fpu = on } }))
          }
          InspectorPickerRow(
            "Memory",
            selection: prefs.memoryMB,
            options: Array(Set(memoryChoices + [prefs.memoryMB])).filter { $0 > 0 }.sorted(),
            title: { "\($0) MB" }
          ) { megabytes in edit { $0.memoryMB = megabytes } }
        }
      }

      Divider()

      InspectorSection("Display") {
        InspectorGroup {
          InspectorPickerRow(
            "Screen",
            selection: screenKey,
            options: screenOptions,
            title: screenTitle,
            width: 170
          ) { key in
            let parts = key.split(separator: "×").compactMap { Int($0) }
            if parts.count == 2 { edit { $0.screenSize = (parts[0], parts[1]) } }
          }
          InspectorPickerRow(
            "Colors",
            selection: prefs.colorDepth,
            options: colorDepthChoices.map(\.bits),
            title: { bits in colorDepthChoices.first { $0.bits == bits }?.name ?? "\(bits)-bit" }
          ) { bits in edit { $0.colorDepth = bits } }
          EmulatorDisplayOptions(machineID: machine.id)
        }
      }

      Divider()

      InspectorSection("Storage") {
        InspectorGroup {
          SubsectionHeader("ROM")
          fileRow(
            prefs.rom,
            symbol: "cpu",
            detail: prefs.rom.flatMap(ROMInfo.init(path:)).map { $0.machine ?? "Unknown ROM \($0.checksum)" }
          ) {
            chooseFiles { urls in edit { $0.rom = urls[0].path } }
          }

          HStack {
            SubsectionHeader("DISKS")
            Spacer()
            Menu {
              Button("New Blank Disk…", action: onNewDisk)
              Button("Add Disk Image…") {
                chooseFiles(multiple: true) { urls in edit { $0.disks += urls.map(\.path) } }
              }
            } label: {
              Image(systemName: "plus")
            }
            .menuStyle(.button)
            .buttonStyle(.borderless)
            .menuIndicator(.hidden)
            .fixedSize()
          }
          ForEach(Array(prefs.disks.enumerated()), id: \.offset) { index, disk in
            HStack(spacing: 8) {
              Image(systemName: index == 0 ? "internaldrive" : "externaldrive")
                .foregroundStyle(ds.colors.textSecondary)
              VStack(alignment: .leading, spacing: 1) {
                Text((disk as NSString).lastPathComponent).font(ds.typography.caption).lineLimit(1)
                Text(index == 0 ? "Boot · \(formattedSize(fileSize(disk)))" : formattedSize(fileSize(disk)))
                  .font(ds.typography.caption2)
                  .foregroundStyle(ds.colors.textTertiary)
              }
              Spacer()
              if index > 0 {
                // The Mac starts up from the first disk with a System Folder.
                Button("Start Up From This Disk", systemImage: "arrow.up.to.line") {
                  edit { $0.disks.insert($0.disks.remove(at: index), at: 0) }
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .help("Mount this disk first, so the Mac starts up from it")
              }
              InspectorDeleteButton { edit { $0.disks.remove(at: index) } }
            }
          }

          SubsectionHeader("SHARED FOLDER")
          fileRow(prefs.sharedFolder, symbol: "folder", detail: nil) {
            chooseFiles(directories: true) { urls in edit { $0.sharedFolder = urls[0].path } }
          }
        }
      }

      Divider()

      InspectorSection("Options") {
        InspectorGroup {
          InspectorToggleRow("Networking", isOn: Binding(get: { prefs.networkingEnabled }, set: { on in edit { $0.networkingEnabled = on } }))
          InspectorToggleRow("Sound", isOn: Binding(get: { prefs.soundEnabled }, set: { on in edit { $0.soundEnabled = on } }))
          InspectorToggleRow("CD-ROM drive", isOn: Binding(get: { prefs.cdromEnabled }, set: { on in edit { $0.cdromEnabled = on } }))
          InspectorButton("Show Prefs File", icon: "doc.text.magnifyingglass") { reveal(machine.preferencesFile) }
        }
      }
    }
  }

  private func edit(_ change: (inout EmulatorPrefs) -> Void) {
    var copy = prefs
    change(&copy)
    onPrefsChange(copy)
  }

  private func update(_ change: (inout EmulatorMachine) -> Void) {
    var copy = machine
    change(&copy)
    onMachineChange(copy)
  }

  // MARK: Screen choices

  private var screenKey: String {
    prefs.screenSize.map { "\($0.width)×\($0.height)" } ?? "none"
  }

  private var screenOptions: [String] {
    let known = displayChoices.map { "\($0.width)×\($0.height)" }
    return known.contains(screenKey) || screenKey == "none" ? known : [screenKey] + known
  }

  private func screenTitle(_ key: String) -> String {
    let parts = key.split(separator: "×").compactMap { Int($0) }
    guard parts.count == 2 else { return "Not set" }
    let name = displayChoices.first { $0.width == parts[0] && $0.height == parts[1] }?.name ?? "Custom"
    return "\(parts[0]) × \(parts[1]) · \(name)"
  }

  // MARK: Pieces

  private func fileRow(_ path: String?, symbol: String, detail: String?, change: @escaping () -> Void) -> some View {
    HStack(spacing: 8) {
      Image(systemName: symbol).foregroundStyle(ds.colors.textSecondary)
      VStack(alignment: .leading, spacing: 1) {
        Text(path.map { ($0 as NSString).lastPathComponent } ?? "None")
          .font(ds.typography.caption)
          .lineLimit(1)
        if let detail {
          Text(detail).font(ds.typography.caption2).foregroundStyle(ds.colors.textTertiary)
        }
      }
      Spacer()
      InspectorButton("Change…", action: change)
    }
    .help(path ?? "")
  }

  private func notice<Accessory: View>(_ text: String, symbol: String, @ViewBuilder accessory: () -> Accessory) -> some View {
    HStack(alignment: .top, spacing: 8) {
      Image(systemName: symbol).foregroundStyle(ds.colors.accent)
      Text(text)
        .font(ds.typography.caption)
        .foregroundStyle(ds.colors.textSecondary)
        .fixedSize(horizontal: false, vertical: true)
      Spacer(minLength: 0)
      accessory()
    }
    .padding(10)
    .background(ds.colors.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
  }
}

/// A real Mac: what it is, and how builds reach it.
/// Puts Beige Link in the Code Beige emulator, so Run launches apps through
/// it rather than typing at the Finder. Shown only when the running emulator's
/// Beige Link doesn't answer: once it's set up there's nothing to do here.
private struct EmulatorLinkSetup: View {
  let isRunning: Bool
  /// Whether Beige Link answered in the emulator; nil until it's known.
  @State private var linked: Bool?
  @State private var progress: String?
  @State private var result: String?
  @Environment(\.design) var ds

  var body: some View {
    Group {
      if linked == false || progress != nil || result != nil { card }
    }
    .task(id: isRunning) { await check() }
  }

  /// Asks for Beige Link for most of a minute before offering to set it up:
  /// it opens a little after the Finder, at startup.
  private func check() async {
    linked = nil
    guard isRunning else { return }
    for _ in 0..<12 {
      if await EmulatorLink.session(waitingUpTo: 0) != nil {
        linked = true
        return
      }
      try? await Task.sleep(for: .seconds(1))
      if Task.isCancelled { return }
    }
    linked = false
  }

  private var card: some View {
    HStack(alignment: .top, spacing: 8) {
      Image(systemName: "link").foregroundStyle(ds.colors.accent)
      Text(result ?? progress ?? "Run launches apps most reliably through \(AppBrand.linkName) in the emulator. Set it up once and it opens at every startup.")
        .font(ds.typography.caption)
        .foregroundStyle(ds.colors.textSecondary)
        .fixedSize(horizontal: false, vertical: true)
      Spacer(minLength: 0)
      InspectorButton("Set Up", icon: "link") { setUp() }
        .disabled(progress != nil)
    }
    .padding(10)
    .background(ds.colors.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
  }

  private func setUp() {
    result = nil
    progress = "Setting up…"
    Task {
      do {
        result = try await EmulatorLink.setUp { line in await MainActor.run { progress = line } }
      } catch {
        result = error.localizedDescription
      }
      progress = nil
    }
  }
}

struct RealDeviceInspector: View {
  let device: RealDevice
  let onChange: (RealDevice) -> Void
  /// Re-runs the setup checks after an address or folder is committed.
  let onCommit: () -> Void
  let onRemove: () -> Void

  @Environment(\.design) var ds

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      InspectorSection("Device") {
        InspectorGroup {
          field("Name", \.name)
          field("Model", \.model)
          field("System", \.systemVersion)
          InspectorPickerRow(
            "Build for", selection: device.buildArch, options: BuildArch.allCases,
            title: { $0 == .m68k ? "68K" : "PowerPC" }
          ) { arch in update { $0.architecture = arch.rawValue } }
        }
      }
      if let transport = device.transport {
        Divider()
        InspectorSection("Connection") {
          InspectorGroup {
            InspectorPickerRow(
              "Method", selection: transport, options: [.ssh, .appleShare, .link],
              title: \.title
            ) { method in update { $0.transport = method } }
            if transport == .link {
              field("Address", \.host, placeholder: "192.168.1.20", commits: true)
            } else if transport == .ssh {
              field("Address", \.host, placeholder: "user@imac.local", commits: true)
              field("Deploy to", \.deployFolder, commits: true)
            } else {
              field("Server Mac", \.host, placeholder: "This Mac", commits: true)
              field("Folder", \.deployFolder, commits: true)
              field("Volume", \.volumeName)
            }
            if transport == .ssh || transport == .appleShare && !device.sharesLocally {
              InspectorPickerRow(
                "Key", selection: device.identityFile ?? "", options: [""] + keys,
                title: { $0.isEmpty ? "Default keys" : ($0 as NSString).lastPathComponent }
              ) { key in update { $0.identityFile = key.isEmpty ? nil : key } }
              InspectorToggleRow("Older SSH", isOn: Binding(get: { device.legacySSH }, set: { on in update { $0.legacySSH = on } }))
            }
          }
        }
        Text(note(for: transport))
          .font(ds.typography.caption)
          .foregroundStyle(ds.colors.textSecondary)
          .fixedSize(horizontal: false, vertical: true)
          .padding(10)
          .background(ds.colors.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
        if transport == .link { linkSection }
        if transport == .appleShare { ShareBeigeLinkSection(share: device) }
      }
      Divider()
      InspectorSection("") {
        InspectorButton("Remove Device", icon: "trash", role: .destructive, action: onRemove)
      }
    }
  }

  /// The Beige Link the Mac last reported, and an update card when this
  /// Code Beige has a newer one (or an update is under way).
  @ViewBuilder private var linkSection: some View {
    let updates = LinkUpdates.shared
    InspectorSection(AppBrand.linkName) {
      InspectorGroup {
        InspectorRow {
          InspectorLabel("Version")
          Spacer(minLength: 8)
          if updates.isBehind(device) { Circle().fill(.orange).frame(width: 6, height: 6) }
          Text(linkVersionText).font(ds.typography.caption).foregroundStyle(ds.colors.textSecondary)
        }
      }
    }
    if updates.isBehind(device) || updates.phase(for: device.id) != nil {
      VStack(alignment: .leading, spacing: 8) {
        Label(cardTitle, systemImage: "arrow.up.circle")
          .font(ds.typography.caption.weight(.semibold))
          .foregroundStyle(ds.colors.textPrimary)
        Text(cardDetail)
          .font(ds.typography.caption)
          .foregroundStyle(ds.colors.textSecondary)
          .fixedSize(horizontal: false, vertical: true)
        LinkUpdateButton(device: device)
      }
      .padding(12)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
      .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.orange.opacity(0.25)))
    }
  }

  private var linkVersionText: String {
    let latest = LinkUpdates.shared.latest
    switch (device.linkVersion, latest) {
    case let (version?, latest?) where version < latest: return "\(version) · \(latest) available"
    case let (version?, _): return "\(version)"
    default: return "Not connected yet"
    }
  }

  private var cardTitle: String {
    if case .failed = LinkUpdates.shared.phase(for: device.id) { return "\(AppBrand.linkName) didn’t update" }
    return "\(AppBrand.linkName) \(LinkUpdates.shared.latest.map(String.init) ?? "") is available"
  }

  private var cardDetail: String {
    if case .failed(let message) = LinkUpdates.shared.phase(for: device.id) { return message }
    return "\(AppBrand.name) builds it from the Classic SDK and sends it over, about 320 KB. The new copy swaps itself in and reconnects, and apps on the Mac keep running."
  }

  private var keys: [String] {
    let found = RealMacSSH.availableKeys
    guard let current = device.identityFile, !current.isEmpty, !found.contains(current) else { return found }
    return [current] + found
  }

  private func note(for transport: RealDevice.Transport) -> String {
    switch transport {
    case .ssh:
      "68K apps run on every Mac in Classic. Pick PowerPC for a faster native build on G3 and G4 Macs."
    case .link:
      "\(AppBrand.linkName) sends each build to its \(AppBrand.buildsFolderName) folder, quits the old one and opens the new one. Logs and the screen come back here and to agents."
    case .appleShare:
      device.sharesLocally
        ? "Leave Server Mac empty to run the server on this Mac. Or type user@host for a Mac already running Netatalk, and Run copies builds to it over SSH."
        : "Run copies builds over SSH into this folder on \(device.hostName), which its Netatalk server shares as “\(device.volumeName)”."
    }
  }

  private func update(_ change: (inout RealDevice) -> Void) {
    var copy = device
    change(&copy)
    onChange(copy)
  }

  private func field(
    _ label: String, _ keyPath: WritableKeyPath<RealDevice, String>, placeholder: String = "", commits: Bool = false
  ) -> some View {
    InspectorRow {
      InspectorLabel(label)
      Spacer(minLength: 8)
      TextField(
        placeholder,
        text: Binding(get: { device[keyPath: keyPath] }, set: { value in update { $0[keyPath: keyPath] = value } })
      )
      .font(ds.typography.caption)
      .textFieldStyle(.roundedBorder)
      .frame(maxWidth: 170)
      .onSubmit { if commits { onCommit() } }
    }
  }
}

/// Builds Beige Link and puts it on an AppleShare volume, for an old Mac to
/// copy the first time, or to get it back after an update that didn't start.
private struct ShareBeigeLinkSection: View {
  let share: RealDevice

  @Environment(\.design) var ds
  @State private var progress: String?
  @State private var result: String?
  @State private var failed = false

  var body: some View {
    InspectorSection(AppBrand.linkName) {
      InspectorButton("Copy \(AppBrand.linkName) to “\(share.volumeName)”", icon: "externaldrive.connected.to.line.below", action: copy)
        .disabled(progress != nil)
        .help("Build \(AppBrand.linkName) from the Classic SDK and put it on the \(share.volumeName) volume, resource fork and all")
      if let progress {
        HStack(spacing: 6) {
          ProgressView().controlSize(.small)
          Text(progress).font(ds.typography.caption).foregroundStyle(ds.colors.textSecondary)
        }
      } else if let result {
        Text(result)
          .font(ds.typography.caption)
          .foregroundStyle(failed ? AnyShapeStyle(.red) : AnyShapeStyle(ds.colors.textSecondary))
          .fixedSize(horizontal: false, vertical: true)
      }
    }
  }

  private func copy() {
    progress = "Building…"
    result = nil
    failed = false
    let share = share
    Task {
      do {
        let report: @Sendable (String) async -> Void = { line in await MainActor.run { progress = line } }
        let built = try await LinkInstaller.build(log: report)
        result = try await LinkInstaller.copy(built, to: share, log: report)
      } catch {
        result = error.localizedDescription
        failed = true
      }
      progress = nil
    }
  }
}

/// A live view of a running emulator's screen, captured twice a second.
/// Only used for emulators that don't share their screen with Code Beige.
struct EmulatorMirror: View {
  let pid: Int32
  /// The emulated screen height, used to crop off the emulator's title bar.
  let screenHeight: Int?
  var crt = CRTSettings.off

  @State private var image: CGImage?
  /// Capturing without permission makes macOS ask again on every attempt, so
  /// only capture once it's granted; asking is left to the user's button.
  @State private var hasPermission = CGPreflightScreenCaptureAccess()

  var body: some View {
    Group {
      if let image {
        Image(decorative: image, scale: 1)
          .resizable()
          .interpolation(.none)
          .aspectRatio(contentMode: .fit)
          .modifier(CRTDisplayEffect(sourceSize: CGSize(width: image.width, height: image.height), settings: crt))
          .clipShape(RoundedRectangle(cornerRadius: 4))
          .shadow(color: .black.opacity(0.25), radius: 20, y: 10)
      } else if !hasPermission {
        VStack(spacing: 10) {
          Image(systemName: "rectangle.dashed.badge.record").font(.largeTitle).foregroundStyle(.secondary)
          Text("This emulator runs in its own window.").foregroundStyle(.secondary)
          Text("Allow Screen Recording to mirror it here; after allowing it, quit and reopen \(AppBrand.name).")
            .font(.caption)
            .foregroundStyle(.tertiary)
            .multilineTextAlignment(.center)
          Button("Allow Screen Recording…") {
            CGRequestScreenCaptureAccess()
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)
          }
        }
        .frame(maxWidth: 360)
      } else {
        ProgressView()
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .task(id: pid) {
      guard hasPermission else { return }
      while !Task.isCancelled {
        if let captured = try? await capture() { image = captured }
        try? await Task.sleep(for: .milliseconds(500))
      }
    }
  }

  private func capture() async throws -> CGImage? {
    let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
    guard let window = content.windows
      .filter({ $0.owningApplication?.processID == pid && $0.windowLayer == 0 })
      .max(by: { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height })
    else { return nil }
    let configuration = SCStreamConfiguration()
    var source = CGRect(origin: .zero, size: window.frame.size)
    if let screenHeight, CGFloat(screenHeight) < window.frame.height {
      source.origin.y = window.frame.height - CGFloat(screenHeight)
      source.size.height = CGFloat(screenHeight)
    }
    configuration.sourceRect = source
    configuration.width = Int(source.width)
    configuration.height = Int(source.height)
    configuration.showsCursor = false
    configuration.ignoreShadowsSingleWindow = true
    return try await SCScreenshotManager.captureImage(
      contentFilter: SCContentFilter(desktopIndependentWindow: window),
      configuration: configuration
    )
  }
}

// MARK: - Previews

#Preview("Emulator · Basilisk II") {
  EmulatorInspectorPreview(machine: PreviewDevices.basilisk, prefs: PreviewDevices.basiliskPrefs)
}

#Preview("Emulator · Running") {
  EmulatorInspectorPreview(
    machine: PreviewDevices.basilisk, prefs: PreviewDevices.basiliskPrefs, isRunning: true
  )
}

#Preview("Emulator · Managed") {
  EmulatorInspectorPreview(machine: PreviewDevices.managed, prefs: PreviewDevices.basiliskPrefs)
}

#Preview("Emulator · SheepShaver") {
  EmulatorInspectorPreview(machine: PreviewDevices.sheepShaver, prefs: PreviewDevices.sheepShaverPrefs)
}

#Preview("Emulator · Empty Prefs") {
  EmulatorInspectorPreview(machine: PreviewDevices.basilisk, prefs: EmulatorPrefs(text: ""))
}

private struct EmulatorInspectorPreview: View {
  @State var machine: EmulatorMachine
  @State var prefs: EmulatorPrefs
  @State var isRunning = false

  var body: some View {
    EmulatorInspector(
      machine: machine,
      prefs: prefs,
      isRunning: isRunning,
      onPrefsChange: { prefs = $0 },
      onMachineChange: { machine = $0 },
      onRestart: { isRunning = false }
    )
    .inspectorPreview(width: 290, height: 900)
  }
}

#Preview("Device · SSH") {
  RealDeviceInspectorPreview(device: PreviewDevices.sshMac)
}

#Preview("Device · AppleShare (This Mac)") {
  RealDeviceInspectorPreview(device: PreviewDevices.localShareMac)
}

#Preview("Device · AppleShare (Server Mac)") {
  RealDeviceInspectorPreview(device: PreviewDevices.remoteShareMac)
}

#Preview("Device · Not Set Up") {
  RealDeviceInspectorPreview(device: RealDevice(name: "Power Mac G3", host: ""))
}

private struct RealDeviceInspectorPreview: View {
  @State var device: RealDevice

  var body: some View {
    RealDeviceInspector(device: device, onChange: { device = $0 }, onCommit: {}, onRemove: {})
      .inspectorPreview(width: 290)
  }
}

private enum PreviewDevices {
  static let basilisk = EmulatorMachine(
    id: "quadra", name: "Quadra 650", kind: .basiliskII,
    executable: "/Applications/BasiliskII.app", preferencesFile: "~/.basilisk_ii_prefs"
  )

  static let managed = EmulatorMachine(
    id: EmulatorMachine.managedID, name: "\(AppBrand.name) Emulator", kind: .basiliskII,
    executable: "~/Library/Application Support/\(AppFolders.supportName)/BasiliskII.app",
    preferencesFile: "~/Library/Application Support/\(AppFolders.supportName)/prefs", isManaged: true
  )

  static let sheepShaver = EmulatorMachine(
    id: "g4", name: "Power Mac G4", kind: .sheepShaver,
    executable: "/Applications/SheepShaver.app", preferencesFile: "~/.sheepshaver_prefs"
  )

  static let basiliskPrefs = EmulatorPrefs(text: """
    rom ~/Classic/ROMs/Quadra650.rom
    disk ~/Classic/Disks/System 7.6.1.dsk
    disk ~/Classic/Disks/Apps.dsk
    extfs ~/Classic/Shared
    ramsize 67108864
    screen win/640/480
    displaycolordepth 8
    modelid 30
    cpu 4
    fpu true
    ether slirp
    nocdrom true
    """)

  static let sheepShaverPrefs = EmulatorPrefs(text: """
    rom ~/Classic/ROMs/NewWorld.rom
    disk ~/Classic/Disks/MacOS 9.2.2.dsk
    extfs ~/Classic/Shared
    ramsize 268435456
    screen win/1024/768
    displaycolordepth 16
    nosound true
    """)

  static let sshMac: RealDevice = {
    var device = RealDevice(
      id: "imac", name: "iMac G4", model: "iMac G4 (Flat Panel)", systemVersion: "Mac OS X 10.4.11",
      transport: .ssh, host: "user@imac.local"
    )
    device.architecture = BuildArch.ppc.rawValue
    device.legacySSH = true
    return device
  }()

  static let localShareMac = RealDevice(
    id: "se30", name: "Macintosh SE/30", model: "SE/30", systemVersion: "System 7.1",
    transport: .appleShare, host: "", deployFolder: "~/\(AppBrand.name) Share"
  )

  static let remoteShareMac: RealDevice = {
    var device = RealDevice(
      id: "beige", name: "Power Mac G3", model: "Beige G3", systemVersion: "Mac OS 9.2.2",
      transport: .appleShare, host: "pi@netatalk.local", deployFolder: "/srv/afp/CodeBeige"
    )
    device.volumeName = "Builds"
    return device
  }()
}
