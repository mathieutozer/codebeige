import ComposableArchitecture
import Foundation

/// The Devices window: emulators (and their prefs), real Macs, and the ROMs,
/// disk images and shared folders they use.
@Reducer
public struct DeviceManagerFeature {
  @ObservableState
  public struct State: Equatable {
    @Shared(.devices) var registry
    /// The Workspace Setup emulator, read from the manifest on appear.
    var managed: EmulatorMachine?
    var selection: Selection? = .emulator(EmulatorMachine.managedID)
    var prefs: [String: EmulatorPrefs] = [:]
    var running: [String: Int32] = [:]
    /// Emulators being started, stopped or restarted; their controls are disabled.
    var busy: Set<String> = []
    /// Each real Mac's setup checklist, filled in as the checks run.
    var setups: [String: [SetupStep]] = [:]
    /// Real Macs with a key install or server start in progress.
    var setupBusy: Set<String> = []
    /// Macs with Remote Login on, found while choosing how to connect.
    var discovered: [DiscoveredMac] = []
    var errorMessage: String?
    /// The sidebar row whose name is being edited in place.
    var renaming: Selection?

    public init() {}

    var machines: [EmulatorMachine] { (managed.map { [$0] } ?? []) + registry.emulators }

    func machine(_ id: String) -> EmulatorMachine? { machines.first { $0.id == id } }

    func device(_ id: String) -> RealDevice? { registry.realDevices.first { $0.id == id } }

    /// Every step has passed.
    func isReady(_ id: String) -> Bool {
      guard let steps = setups[id], !steps.isEmpty else { return false }
      return steps.allSatisfy { $0.status == .done }
    }

    /// Every ROM in use or added, with the machines that boot from it.
    var roms: [ROMRow] {
      libraryFiles(\.rom, extra: registry.extraROMs).compactMap { file in
        ROMInfo(path: file.path).map { ROMRow(info: $0, usedBy: file.usedBy) }
      }
    }

    var diskImages: [LibraryFile] {
      libraryFiles({ $0.disks }, extra: registry.extraDiskImages)
    }

    var sharedFolders: [LibraryFile] {
      libraryFiles(\.sharedFolder, extra: [])
    }

    private func libraryFiles(_ paths: (EmulatorPrefs) -> [String], extra: [String]) -> [LibraryFile] {
      var users: [String: [String]] = [:]
      var order: [String] = []
      for machine in machines {
        for path in paths(prefs[machine.id] ?? EmulatorPrefs(text: "")) {
          if users[path] == nil { order.append(path) }
          users[path, default: []].append(machine.name)
        }
      }
      for path in extra where users[path] == nil {
        order.append(path)
        users[path] = []
      }
      return order.map { LibraryFile(path: $0, usedBy: users[$0] ?? []) }
    }

    private func libraryFiles(_ path: (EmulatorPrefs) -> String?, extra: [String]) -> [LibraryFile] {
      libraryFiles({ path($0).map { [$0] } ?? [] }, extra: extra)
    }
  }

  /// A library file and the emulators that use it.
  struct LibraryFile: Identifiable {
    let path: String
    let usedBy: [String]
    var id: String { path }
  }

  struct ROMRow: Identifiable {
    let info: ROMInfo
    let usedBy: [String]
    var id: String { info.path }
  }

  public enum Selection: Hashable, Sendable {
    case emulator(String)
    case device(String)
    case roms
    case diskImages
    case sharedFolders
  }

  public enum LibraryKind: Sendable {
    case rom, diskImage
  }

  public enum Action: BindableAction {
    case binding(BindingAction<State>)
    case onAppear
    case onDisappear
    case refreshRunning
    case prefsLoaded([String: EmulatorPrefs])
    case runningChanged([String: Int32])
    case prefsChanged(machineID: String, EmulatorPrefs)
    case machineChanged(EmulatorMachine)
    case startTapped(String)
    case stopTapped(String)
    case restartTapped(String)
    case operationFinished(String)
    case showWindowTapped(String)
    case emulatorAdded(prefsFile: URL)
    /// New Emulator: a folder with prefs and a blank hard disk.
    case createEmulatorTapped(NewEmulatorRequest)
    case emulatorCreated(EmulatorMachine, EmulatorPrefs)
    /// Duplicate: the same prefs (ROM, disks, screen) in a folder of its own.
    case duplicateTapped(String)
    case emulatorDuplicated(EmulatorMachine, EmulatorPrefs, source: String)
    /// Renaming an emulator or device in place in the sidebar.
    case renameStarted(Selection)
    case renamed(Selection, String)
    case renameCancelled
    /// New Disk Image: a blank disk, mounted on an emulator if one is given.
    case createDiskTapped(url: URL, megabytes: Int, attachTo: String?)
    case diskCreated(path: String, attachTo: String?)
    case emulatorRemoved(String)
    case realDeviceAdded
    case realDeviceChanged(RealDevice)
    case realDeviceRemoved(String)
    case transportChosen(id: String, RealDevice.Transport)
    case discoveryStarted
    case discoveryStopped
    case discoveredChanged([DiscoveredMac])
    case discoveredMacChosen(id: String, DiscoveredMac)
    case setupCheckTapped(String)
    case setupStepUpdated(id: String, SetupStep)
    case setupFound(id: String, SetupFindings)
    case installKeyTapped(id: String, password: String)
    case keyInstalled(id: String, Result<String, RealMacError>)
    case startServerTapped(String)
    case restartServerTapped(id: String, container: String)
    /// Point an AppleShare device at a folder the running server already shares.
    case useSharedVolumeTapped(id: String, folder: String, volumeName: String)
    case serverActionFinished(id: String, ProcessResult)
    case libraryFilesAdded([URL], LibraryKind)
    case failed(String)
  }

  private enum CancelID: Hashable {
    case refresh
    case discovery
    case setup(String)
  }

  @Dependency(\.continuousClock) var clock

  public init() {}

  public var body: some ReducerOf<Self> {
    BindingReducer()
    Reduce { state, action in
      switch action {
      case .binding(\.selection):
        // Check a real Mac the first time it's shown.
        guard case .device(let id) = state.selection, state.setups[id] == nil,
          state.device(id)?.transport != nil
        else { return .none }
        return .send(.setupCheckTapped(id))

      case .binding:
        return .none

      case .onAppear:
        state.managed = EmulatorMachine.managed
        if state.selection == nil || state.selection == .emulator(EmulatorMachine.managedID) && state.managed == nil {
          state.selection = state.machines.first.map { .emulator($0.id) } ?? .roms
        }
        let machines = state.machines
        // For trying device changes without clicking: -CodeBeige.selectDevice <id>
        var selectDevice = Effect<Action>.none
        if let id = UserDefaults.standard.string(forKey: "CodeBeige.selectDevice"), state.device(id) != nil {
          state.selection = .device(id)
          if state.setups[id] == nil { selectDevice = .send(.setupCheckTapped(id)) }
        }
        return .merge(
          selectDevice,
          .run { send in
            var prefs: [String: EmulatorPrefs] = [:]
            for machine in machines {
              let text = (try? String(contentsOfFile: machine.preferencesFile, encoding: .utf8)) ?? ""
              prefs[machine.id] = EmulatorPrefs(text: text)
            }
            await send(.prefsLoaded(prefs))
          },
          .run { [clock] send in
            await send(.refreshRunning)
            for await _ in clock.timer(interval: .seconds(2)) {
              await send(.refreshRunning)
            }
          }
          .cancellable(id: CancelID.refresh, cancelInFlight: true)
        )

      case .onDisappear:
        return .cancel(id: CancelID.refresh)

      case .refreshRunning:
        let machines = state.machines
        return .run { send in
          await send(.runningChanged(EmulatorProcess.running(machines)))
        }

      case let .prefsLoaded(prefs):
        state.prefs = prefs
        return .none

      case let .runningChanged(running):
        guard running != state.running else { return .none }
        state.running = running
        return .none

      case let .prefsChanged(id, prefs):
        guard let machine = state.machine(id), state.prefs[id] != prefs else { return .none }
        state.prefs[id] = prefs
        let path = machine.preferencesFile
        let text = prefs.text
        return .run { send in
          do {
            try text.write(toFile: path, atomically: true, encoding: .utf8)
          } catch {
            await send(.failed("Couldn't save \(path): \(error.localizedDescription)"))
          }
        }

      case let .machineChanged(machine):
        guard !machine.isManaged, let index = state.registry.emulators.firstIndex(where: { $0.id == machine.id }) else {
          return .none
        }
        state.$registry.withLock { $0.emulators[index] = machine }
        return .none

      case let .startTapped(id):
        guard let machine = state.machine(id), state.running[id] == nil, !state.busy.contains(id) else { return .none }
        state.busy.insert(id)
        return .run { [clock] send in
          do {
            try EmulatorProcess.start(machine)
            try await clock.sleep(for: .seconds(1))
          } catch {
            await send(.failed(error.localizedDescription))
          }
          await send(.operationFinished(id))
        }

      case let .stopTapped(id):
        guard let pid = state.running[id], let machine = state.machine(id), !state.busy.contains(id) else {
          return .none
        }
        state.busy.insert(id)
        return .run { send in
          await EmulatorProcess.stopAndWait(machine, pid: pid)
          await send(.operationFinished(id))
        }

      case let .restartTapped(id):
        guard let pid = state.running[id], let machine = state.machine(id), !state.busy.contains(id) else { return .none }
        state.busy.insert(id)
        return .run { [clock] send in
          // Never start a second copy: both would want the same disk images.
          if await EmulatorProcess.stopAndWait(machine, pid: pid) {
            do {
              try EmulatorProcess.start(machine)
              try await clock.sleep(for: .seconds(1))
            } catch {
              await send(.failed(error.localizedDescription))
            }
          } else {
            await send(.failed("\(machine.name) didn't quit, so it wasn't restarted."))
          }
          await send(.operationFinished(id))
        }

      case let .operationFinished(id):
        state.busy.remove(id)
        return .send(.refreshRunning)

      case let .showWindowTapped(id):
        guard let pid = state.running[id] else { return .none }
        return .run { _ in await EmulatorProcess.bringToFront(pid: pid) }

      case let .emulatorAdded(url):
        let text = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        let prefs = EmulatorPrefs(text: text)
        // SheepShaver prefs have no 68k model or CPU settings.
        let kind: EmulatorKind = prefs.modelID == nil && prefs.cpu == nil && !text.isEmpty ? .sheepShaver : .basiliskII
        let executable =
          kind == .basiliskII
          ? state.managed?.executable ?? "/Applications/BasiliskII.app/Contents/MacOS/BasiliskII"
          : "/Applications/SheepShaver.app/Contents/MacOS/SheepShaver"
        let machine = EmulatorMachine(
          id: UUID().uuidString,
          name: url.deletingPathExtension().lastPathComponent,
          kind: kind,
          executable: executable,
          preferencesFile: url.path
        )
        state.$registry.withLock { $0.emulators.append(machine) }
        state.prefs[machine.id] = prefs
        state.selection = .emulator(machine.id)
        return .none

      case let .createEmulatorTapped(request):
        let executable = state.managed?.executable ?? "/Applications/BasiliskII.app/Contents/MacOS/BasiliskII"
        return .run { send in
          do {
            let (machine, prefs) = try MachineFactory.createEmulator(request, executable: executable)
            await send(.emulatorCreated(machine, prefs))
          } catch {
            await send(.failed("Couldn't make \(request.name): \(error.localizedDescription)"))
          }
        }

      case let .emulatorCreated(machine, prefs):
        state.$registry.withLock { $0.emulators.append(machine) }
        state.prefs[machine.id] = prefs
        state.selection = .emulator(machine.id)
        return .none

      case let .duplicateTapped(id):
        guard let machine = state.machine(id) else { return .none }
        let name = MachineFactory.duplicateName(of: machine.name, existing: state.machines.map(\.name))
        return .run { send in
          do {
            let (copy, prefs) = try MachineFactory.duplicateEmulator(machine, name: name)
            MachineFactory.copyDisplaySettings(from: machine.id, to: copy.id)
            await send(.emulatorDuplicated(copy, prefs, source: id))
          } catch {
            await send(.failed("Couldn't duplicate \(machine.name): \(error.localizedDescription)"))
          }
        }

      case let .emulatorDuplicated(copy, prefs, source):
        state.$registry.withLock { registry in
          // Right under its original; a copy of the Code Beige Emulator comes first.
          let index = registry.emulators.firstIndex { $0.id == source }.map { $0 + 1 } ?? 0
          registry.emulators.insert(copy, at: index)
        }
        state.prefs[copy.id] = prefs
        state.selection = .emulator(copy.id)
        state.renaming = .emulator(copy.id)
        return .none

      case let .renameStarted(selection):
        switch selection {
        case .emulator(let id) where state.machine(id) != nil: state.renaming = selection
        case .device(let id) where state.device(id) != nil: state.renaming = selection
        default: break
        }
        return .none

      case let .renamed(selection, name):
        state.renaming = nil
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return .none }
        switch selection {
        case .emulator(EmulatorMachine.managedID):
          state.$registry.withLock { $0.managedName = name }
          state.managed?.name = name
        case .emulator(let id):
          state.$registry.withLock { registry in
            if let index = registry.emulators.firstIndex(where: { $0.id == id }) { registry.emulators[index].name = name }
          }
        case .device(let id):
          state.$registry.withLock { registry in
            if let index = registry.realDevices.firstIndex(where: { $0.id == id }) { registry.realDevices[index].name = name }
          }
        default:
          break
        }
        return .none

      case .renameCancelled:
        state.renaming = nil
        return .none

      case let .createDiskTapped(url, megabytes, attachTo):
        return .run { send in
          do {
            try MachineFactory.createBlankDisk(at: url, megabytes: megabytes)
            await send(.diskCreated(path: url.path, attachTo: attachTo))
          } catch {
            await send(.failed("Couldn't make \(url.lastPathComponent): \(error.localizedDescription)"))
          }
        }

      case let .diskCreated(path, attachTo):
        if let id = attachTo, var prefs = state.prefs[id] {
          prefs.disks.append(path)
          return .send(.prefsChanged(machineID: id, prefs))
        }
        state.$registry.withLock { $0.extraDiskImages.append(path) }
        state.selection = .diskImages
        return .none

      case let .emulatorRemoved(id):
        state.$registry.withLock { $0.emulators.removeAll { $0.id == id } }
        state.prefs[id] = nil
        if state.selection == .emulator(id) { state.selection = state.machines.first.map { .emulator($0.id) } }
        return .none

      case .realDeviceAdded:
        let device = RealDevice(name: "New Mac", host: "")
        state.$registry.withLock { $0.realDevices.append(device) }
        state.selection = .device(device.id)
        return .none

      case let .realDeviceChanged(device):
        guard let index = state.registry.realDevices.firstIndex(where: { $0.id == device.id }) else { return .none }
        let old = state.registry.realDevices[index]
        state.$registry.withLock { $0.realDevices[index] = device }
        if let transport = device.transport, old.transport != device.transport {
          return .send(.transportChosen(id: device.id, transport))
        }
        // A new address or key means the old checks no longer apply.
        if old.host != device.host || old.identityFile != device.identityFile || old.legacySSH != device.legacySSH {
          state.setups[device.id] = nil
        }
        return .none

      case let .realDeviceRemoved(id):
        state.$registry.withLock { $0.realDevices.removeAll { $0.id == id } }
        state.setups[id] = nil
        if state.selection == .device(id) { state.selection = state.machines.first.map { .emulator($0.id) } }
        return .cancel(id: CancelID.setup(id))

      case let .transportChosen(id, transport):
        guard var device = state.device(id) else { return .none }
        device.transport = transport
        switch transport {
        case .ssh:
          device.deployFolder = "~/Apps"
          if device.name == "New Mac", !device.hostName.isEmpty { device.name = device.hostName }
        case .appleShare:
          // Shared from this Mac until a server Mac is given.
          device.host = ""
          device.deployFolder = AppleShareServer.localFolder
          if device.name == "New Mac" { device.name = "Classic Mac" }
        case .link:
          // An address from SSH discovery still works; drop the user name.
          device.host = device.hostName
          device.deployFolder = AppBrand.buildsFolderName
          if device.name == "New Mac" { device.name = device.hostName.isEmpty ? "Classic Mac" : device.hostName }
        }
        state.$registry.withLock { registry in
          if let index = registry.realDevices.firstIndex(where: { $0.id == id }) { registry.realDevices[index] = device }
        }
        state.setups[id] = nil
        return .send(.setupCheckTapped(id))

      case .discoveryStarted:
        return .run { send in
          for await macs in SSHServiceBrowser.stream() {
            await send(.discoveredChanged(macs))
          }
        }
        .cancellable(id: CancelID.discovery, cancelInFlight: true)

      case .discoveryStopped:
        return .cancel(id: CancelID.discovery)

      case let .discoveredChanged(macs):
        state.discovered = macs
        return .none

      case let .discoveredMacChosen(id, mac):
        guard var device = state.device(id) else { return .none }
        device.host = "\(NSUserName())@\(mac.hostName)"
        device.name = mac.name
        state.$registry.withLock { registry in
          if let index = registry.realDevices.firstIndex(where: { $0.id == id }) { registry.realDevices[index] = device }
        }
        return .send(.transportChosen(id: id, .ssh))

      case let .setupCheckTapped(id):
        guard let device = state.device(id), device.transport != nil else { return .none }
        if device.transport == .ssh || !device.sharesLocally, device.hostName.isEmpty {
          // Nothing to check until there's an address.
          state.setups[id] = RealMacSetup.steps(for: device)
          return .none
        }
        state.setups[id] = RealMacSetup.steps(for: device)
        return .run { send in
          await RealMacSetup.check(
            device,
            update: { step in await send(.setupStepUpdated(id: id, step)) },
            found: { findings in await send(.setupFound(id: id, findings)) }
          )
        }
        .cancellable(id: CancelID.setup(id), cancelInFlight: true)

      case let .setupStepUpdated(id, step):
        guard let index = state.setups[id]?.firstIndex(where: { $0.id == step.id }) else { return .none }
        state.setups[id]?[index] = step
        return .none

      case let .setupFound(id, findings):
        state.$registry.withLock { registry in
          guard let index = registry.realDevices.firstIndex(where: { $0.id == id }) else { return }
          if let legacy = findings.legacySSH { registry.realDevices[index].legacySSH = legacy }
          if let system = findings.systemVersion { registry.realDevices[index].systemVersion = system }
          if let model = findings.model, registry.realDevices[index].model.isEmpty { registry.realDevices[index].model = model }
          if let version = findings.linkVersion { registry.realDevices[index].linkVersion = version }
          if let volume = findings.volumeName { registry.realDevices[index].volumeName = volume }
        }
        return .none

      case let .useSharedVolumeTapped(id, folder, volumeName):
        state.$registry.withLock { registry in
          guard let index = registry.realDevices.firstIndex(where: { $0.id == id }) else { return }
          registry.realDevices[index].deployFolder = abbreviated(folder)
          registry.realDevices[index].volumeName = volumeName
        }
        return .send(.setupCheckTapped(id))

      case let .installKeyTapped(id, password):
        guard let device = state.device(id), !password.isEmpty else { return .none }
        state.setupBusy.insert(id)
        return .run { send in
          await send(.keyInstalled(id: id, await RealMacSSH.installKey(on: device, password: password)))
        }

      case let .keyInstalled(id, result):
        state.setupBusy.remove(id)
        switch result {
        case .success(let key):
          state.$registry.withLock { registry in
            if let index = registry.realDevices.firstIndex(where: { $0.id == id }) { registry.realDevices[index].identityFile = key }
          }
          return .send(.setupCheckTapped(id))
        case .failure(let error):
          if let index = state.setups[id]?.firstIndex(where: { $0.id == .signIn }) {
            state.setups[id]?[index].detail = error.text
          }
          return .none
        }

      case let .startServerTapped(id):
        guard let device = state.device(id) else { return .none }
        state.setupBusy.insert(id)
        return .run { send in
          await send(.serverActionFinished(id: id, await AppleShareServer.startLocal(volumeName: device.volumeName)))
        }

      case let .restartServerTapped(id, container):
        guard let device = state.device(id) else { return .none }
        state.setupBusy.insert(id)
        return .run { [clock] send in
          let result = await AppleShareServer.restart(device, container: container)
          // Give Netatalk a moment to start listening.
          try? await clock.sleep(for: .seconds(4))
          await send(.serverActionFinished(id: id, result))
        }

      case let .serverActionFinished(id, result):
        state.setupBusy.remove(id)
        if !result.succeeded {
          state.errorMessage = result.message
          return .none
        }
        return .send(.setupCheckTapped(id))

      case let .libraryFilesAdded(urls, kind):
        let paths = urls.map(\.path)
        state.$registry.withLock { registry in
          switch kind {
          case .rom: registry.extraROMs += paths.filter { !registry.extraROMs.contains($0) }
          case .diskImage: registry.extraDiskImages += paths.filter { !registry.extraDiskImages.contains($0) }
          }
        }
        return .none

      case let .failed(message):
        state.errorMessage = message
        return .none
      }
    }
  }
}

/// The one Devices window's store; device state is app-wide, not per document.
@MainActor
public enum DeviceManagerStore {
  public static let shared = Store(initialState: DeviceManagerFeature.State()) {
    DeviceManagerFeature()
  }
}
