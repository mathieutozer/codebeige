import DesignSystem
import SwiftUI

/// New Emulator: a Basilisk II set up from a ROM, an installer disk and a
/// blank hard disk, so a fresh System can be installed onto it.
struct NewEmulatorSheet: View {
  let roms: [DeviceManagerFeature.ROMRow]
  let diskImages: [DeviceManagerFeature.LibraryFile]
  let onCreate: (NewEmulatorRequest) -> Void

  @State private var request = NewEmulatorRequest()
  /// ROMs chosen from a file in this sheet, beyond the library's.
  @State private var otherROMs: [String] = []
  @Environment(\.design) private var ds
  @Environment(\.dismiss) private var dismiss

  private enum Preset: String, CaseIterable, Identifiable {
    case powerBook180 = "PowerBook 180"
    case classic = "Mac Classic (System 6)"
    case quadra650 = "Quadra 650"
    var id: String { rawValue }
  }

  private var romPaths: [String] {
    roms.map(\.info.path) + otherROMs.filter { path in !roms.contains { $0.info.path == path } }
  }

  private var romInfo: ROMInfo? { request.rom.flatMap(ROMInfo.init(path:)) }
  private var isCompact: Bool { romInfo?.isCompactMac ?? false }

  var body: some View {
    VStack(spacing: 0) {
      Form {
        Section {
          TextField("Name", text: $request.name)
          Picker("Start from", selection: Binding<Preset?>(get: { nil }, set: { $0.map(apply) })) {
            Text("Choose a Mac…").tag(Preset?.none)
            ForEach(Preset.allCases) { Text($0.rawValue).tag(Preset?.some($0)) }
          }
        }

        Section {
          Picker("ROM", selection: $request.rom) {
            Text("None").tag(String?.none)
            ForEach(romPaths, id: \.self) { path in
              Text(romTitle(path)).tag(String?.some(path))
            }
          }
          Button("Choose ROM File…") {
            chooseFiles { urls in
              otherROMs.append(urls[0].path)
              request.rom = urls[0].path
            }
          }
          if isCompact {
            note("An SE or Classic ROM runs as a 68000 with a 512 × 342 black-and-white screen and up to 4 MB. It's the only kind that starts System 6.")
          } else {
            Picker("Model", selection: $request.modelID) {
              ForEach(emulatedModels, id: \.id) { Text($0.name).tag($0.id) }
            }
            Picker("CPU", selection: $request.cpu) {
              ForEach(emulatedCPUs, id: \.id) { Text($0.name).tag($0.id) }
            }
            Picker("Screen", selection: screenKey) {
              ForEach(displayChoices, id: \.name) { choice in
                Text("\(choice.width) × \(choice.height) — \(choice.name)").tag("\(choice.width)×\(choice.height)")
              }
            }
            Picker("Colors", selection: $request.colorDepth) {
              ForEach(colorDepthChoices, id: \.bits) { Text($0.name).tag($0.bits) }
            }
          }
          Picker("Memory", selection: $request.memoryMB) {
            ForEach(isCompact ? [1, 2, 4] : memoryChoices, id: \.self) { Text("\($0) MB").tag($0) }
          }
        } header: {
          Text("Machine")
        }

        Section {
          LabeledContent("Installer") {
            HStack {
              Text(request.installDisk.map { ($0 as NSString).lastPathComponent } ?? "None")
                .foregroundStyle(request.installDisk == nil ? .secondary : .primary)
                .lineLimit(1)
                .truncationMode(.middle)
              Button("Choose…") { chooseFiles { request.installDisk = $0[0].path } }
              if request.installDisk != nil {
                Button("Clear", systemImage: "xmark.circle.fill") { request.installDisk = nil }
                  .labelStyle(.iconOnly)
                  .buttonStyle(.borderless)
              }
            }
          }
          Picker("Hard disk", selection: hardDiskKind) {
            Text("New blank disk").tag(0)
            if !diskImages.isEmpty { Text("Existing disk image").tag(1) }
            Text("None").tag(2)
          }
          switch request.hardDisk {
          case .new(let name, let megabytes):
            TextField("Disk name", text: Binding(get: { name }, set: { request.hardDisk = .new(name: $0, megabytes: megabytes) }))
            Picker("Size", selection: Binding(get: { megabytes }, set: { request.hardDisk = .new(name: name, megabytes: $0) })) {
              ForEach(diskSizeChoices, id: \.megabytes) { Text(diskSizeTitle($0.megabytes)).tag($0.megabytes) }
            }
          case .existing(let path):
            Picker("Disk image", selection: Binding(get: { path }, set: { request.hardDisk = .existing($0) })) {
              ForEach(diskImages) { Text(($0.path as NSString).lastPathComponent).tag($0.path) }
            }
          case .none:
            EmptyView()
          }
        } header: {
          Text("Disks")
        } footer: {
          Text(disksFooter)
            .font(ds.typography.caption)
            .foregroundStyle(ds.colors.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
        }

        Section {
          Toggle("Networking", isOn: $request.networking)
        }
      }
      .formStyle(.grouped)

      HStack {
        Spacer()
        Button("Cancel") { dismiss() }
          .keyboardShortcut(.cancelAction)
        Button("Create") {
          onCreate(request)
          dismiss()
        }
        .keyboardShortcut(.defaultAction)
        .disabled(request.rom == nil || request.name.trimmingCharacters(in: .whitespaces).isEmpty)
      }
      .padding(ds.spacing.lg)
    }
    .frame(width: 480, height: 640)
    .onAppear {
      if request.rom == nil { request.rom = roms.first { !$0.info.isCompactMac }?.info.path ?? roms.first?.info.path }
    }
  }

  private var disksFooter: String {
    var text = "The installer is mounted first, so the Mac starts up from it. A blank disk takes no room until it's used; the Mac offers to initialize it the first time it sees it."
    if request.installDisk != nil {
      text += " Once the System is installed, remove the installer from the emulator's disks to start up from the hard disk."
    }
    return text
  }

  private func romTitle(_ path: String) -> String {
    let name = (path as NSString).lastPathComponent
    guard let info = ROMInfo(path: path) else { return name }
    return info.machine.map { "\($0) — \(name)" } ?? name
  }

  private var screenKey: Binding<String> {
    Binding(
      get: { "\(request.screen.width)×\(request.screen.height)" },
      set: { key in
        let parts = key.split(separator: "×").compactMap { Int($0) }
        if parts.count == 2 { request.screen = (parts[0], parts[1]) }
      }
    )
  }

  private var hardDiskKind: Binding<Int> {
    Binding(
      get: {
        switch request.hardDisk {
        case .new: 0
        case .existing: 1
        case .none: 2
        }
      },
      set: { kind in
        switch kind {
        case 0: request.hardDisk = .new(name: "Macintosh HD", megabytes: isCompact ? 40 : 80)
        case 1: request.hardDisk = diskImages.first.map { .existing($0.path) } ?? .none
        default: request.hardDisk = .none
        }
      }
    )
  }

  private func apply(_ preset: Preset) {
    switch preset {
    case .powerBook180:
      // Its own ROM if it's in the library, otherwise any Mac II-class one.
      // Basilisk II's PowerBook model IDs expect hardware it doesn't have,
      // so it says it's a IIci. And it's a 68040, though the real one is an
      // '030: Code Beige's Basilisk II crashes or hangs as a 68030, whatever the ROM.
      request.name = "PowerBook 180"
      request.rom = roms.first { $0.info.checksum == "E33B2724" }?.info.path
        ?? roms.first { !$0.info.isCompactMac }?.info.path ?? request.rom
      request.modelID = 5
      request.cpu = 4
      request.memoryMB = 8
      request.screen = (640, 400)
      request.colorDepth = 4
      request.hardDisk = .new(name: "Macintosh HD", megabytes: 80)
    case .classic:
      request.name = "Mac Classic"
      request.rom = roms.first { $0.info.isCompactMac }?.info.path ?? request.rom
      request.memoryMB = 4
      request.hardDisk = .new(name: "Macintosh HD", megabytes: 40)
    case .quadra650:
      request.name = "Quadra 650"
      request.rom = roms.first { !$0.info.isCompactMac }?.info.path ?? request.rom
      request.modelID = 30
      request.cpu = 4
      request.memoryMB = 32
      request.screen = (640, 480)
      request.colorDepth = 8
      request.hardDisk = .new(name: "Macintosh HD", megabytes: 500)
    }
  }

  private func note(_ text: String) -> some View {
    Text(text)
      .font(ds.typography.caption)
      .foregroundStyle(ds.colors.textSecondary)
      .fixedSize(horizontal: false, vertical: true)
  }
}

/// New Disk Image: a blank hard disk of a size a real Mac could have.
struct NewDiskImageSheet: View {
  let machines: [EmulatorMachine]
  /// Mounted on this emulator when it's made; nil keeps it in the library.
  @State var attachTo: String?
  let onCreate: (URL, Int, String?) -> Void

  @State private var name = "Macintosh HD"
  @State private var megabytes = 80
  @State private var chosenFolder: URL?
  @Environment(\.design) private var ds
  @Environment(\.dismiss) private var dismiss

  /// Next to the emulator's prefs when it has a folder of its own.
  private var folder: URL {
    if let chosenFolder { return chosenFolder }
    if let machine = machines.first(where: { $0.id == attachTo }), machine.ownsFolder == true {
      return URL(fileURLWithPath: machine.preferencesFile).deletingLastPathComponent()
    }
    return MachineFactory.disksFolder
  }

  private var url: URL { MachineFactory.unusedURL(in: folder, name: name) }

  var body: some View {
    VStack(spacing: 0) {
      Form {
        Section {
          TextField("Name", text: $name)
          Picker("Size", selection: $megabytes) {
            ForEach(diskSizeChoices, id: \.megabytes) { Text(diskSizeTitle($0.megabytes)).tag($0.megabytes) }
          }
          LabeledContent("Save in") {
            HStack {
              Text(abbreviated(folder.path)).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
              Button("Choose…") { chooseFiles(directories: true) { chosenFolder = $0[0] } }
            }
          }
          Picker("Mount on", selection: $attachTo) {
            Text("No emulator").tag(String?.none)
            ForEach(machines) { Text($0.name).tag(String?.some($0.id)) }
          }
        } footer: {
          Text("The disk is blank and takes no room until it's used. The Mac offers to initialize it the first time it sees it, then it's an HFS volume of this size. PowerBook 160 and 180s came with 80 or 120 MB drives.")
            .font(ds.typography.caption)
            .foregroundStyle(ds.colors.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
        }
      }
      .formStyle(.grouped)
      .scrollDisabled(true)

      HStack {
        Text(url.lastPathComponent).font(ds.typography.caption).foregroundStyle(ds.colors.textTertiary)
        Spacer()
        Button("Cancel") { dismiss() }
          .keyboardShortcut(.cancelAction)
        Button("Create") {
          onCreate(url, megabytes, attachTo)
          dismiss()
        }
        .keyboardShortcut(.defaultAction)
        .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
      }
      .padding(ds.spacing.lg)
    }
    .frame(width: 440, height: 340)
  }
}
