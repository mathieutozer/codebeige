import AppKit
import BeigeEnvironment
import BeigeKit
import Foundation
import Observation

@MainActor @Observable
final class SetupModel {
  enum Page: Int, CaseIterable { case welcome, system, prompt, check, ready, sdk, updates }
  var page: Page = .welcome
  var report: SetupReport?
  /// The machine's receipt: whether its System is installed, which Install Now records there.
  var machineReceipt: SystemInstall.Receipt?
  var inventory: EnvironmentReport?
  var checkedAt: Date?
  var issue: String?
  var verified = false
  var copied = false
  var busy = false
  var fullPrompt = ""
  var details = ""
  var sdkPath = UserDefaults.standard.string(forKey: "CodeBeige.setupSDK") ?? ""
  var romPath = UserDefaults.standard.string(forKey: "CodeBeige.setupROM") ?? ""
  var diskPath = UserDefaults.standard.string(forKey: "CodeBeige.setupDisk") ?? ""
  /// What the dropped (or chosen) ROM and disk are, checked as setup and the emulator will.
  var romCheck: MacROM.Check?
  var diskCheck: ClassicDisk.Kind?
  /// Macintosh HD's size when the disk is an installer: setup makes it blank to install onto.
  var diskSizeMB = UserDefaults.standard.object(forKey: "CodeBeige.setupDiskSize") as? Int ?? 500
  /// "Skip for now": set up everything but the emulator.
  var skipSystem = false
  /// Install Now: the emulator part of setup, run by the app itself.
  var installing = false
  var installProgress = ""
  var installDone = false
  var installError: String?
  var showingReplaceMachine = false
  /// The workspace already has a machine, which Install Now would move aside.
  var machineExists: Bool { FileManager.default.fileExists(atPath: root.appendingPathComponent("machine/inputs.json").path) }
  var localSDK = UserDefaults.standard.bool(forKey: "CodeBeige.useLocalSDK")
  var uninstallPlan = ""
  var removeDependencies = false
  var showingUninstall = false
  var showingDetails = false
  var showingPrompt = false
  var bundleURL: URL?
  /// Tools older than this Code Beige expects, and Beige Link Macs behind it.
  var updates: [ToolUpdate] = []
  var outdatedLinks: [RealDevice] = []
  var updating = false
  var updateProgress = ""
  var updateCount: Int { updates.count + outdatedLinks.count }
  private var lastCheckSummary = ""
  private var lastInspectionError: String?
  var root: URL { SetupLocations.root }
  var failure: String? { issue ?? report?.failure }
  var sdkValid: Bool {
    !localSDK || FileManager.default.fileExists(atPath: sdkPath + "/cmake/ClassicApplications.cmake")
  }
  /// The setup sample's document, BeigeSample.beige.
  var sampleURL: URL {
    SDKResolver.documentURL(inProject: root.appendingPathComponent("sample"))
      ?? root.appendingPathComponent("sample/BeigeSample.beige")
  }

  var romReady: Bool { if case .ok = romCheck { true } else { false } }
  var diskReady: Bool {
    switch diskCheck {
    case .startup, .installer: true
    default: false
    }
  }
  var installerVolume: String? { if case .installer(let volume, _) = diskCheck { volume } else { nil } }

  func setROM(_ url: URL) {
    romPath = url.path
    romCheck = MacROM.check(url)
    SetupDiagnostics.record("input-selected", detail: "rom=\(url.path) \(String(describing: romCheck!))")
    saveChoices()
  }

  func setDisk(_ url: URL) {
    diskPath = url.path
    diskCheck = ClassicDisk.inspect(url)
    SetupDiagnostics.record("input-selected", detail: "disk=\(url.path) \(String(describing: diskCheck!))")
    saveChoices()
  }

  /// Builds or reuses the emulator, makes Macintosh HD and opens the installer, without the agent.
  /// Takes as long as the install does: setup waits for the emulator to be shut down.
  func installNow(replace: Bool) async {
    guard let bundleURL, romReady, installerVolume != nil, !installing else { return }
    installing = true
    installDone = false
    installError = nil
    installProgress = "Starting…"
    let arguments = SystemInstall.arguments(root: root.path, rom: romPath, installer: diskPath, diskSizeMB: diskSizeMB, replace: replace)
    SetupDiagnostics.record("install-now", detail: arguments.joined(separator: " "))
    let result = await SetupIO.stream(script: bundleURL.appendingPathComponent("setup.py"), arguments: arguments) { line in
      Task { @MainActor in if let progress = SystemInstall.progress(for: line) { self.installProgress = progress } }
    }
    installing = false
    loadMachineReceipt()
    SetupDiagnostics.record("install-now-finished", detail: "exit=\(result.code)\n\(result.output)")
    if result.code == 0 {
      installDone = true
      installProgress = "Macintosh HD starts up with the System from \(installerVolume ?? "the installer"). Setup will use it."
    } else {
      details = result.output
      let reason = result.output.split(separator: "\n").last { $0.hasPrefix("INCOMPLETE: ") }.map { String($0.dropFirst(12)) }
      installError = "Install Now didn’t finish: \(reason ?? "see Setup help & details for setup’s output.")"
      installProgress = ""
    }
  }

  func loadMachineReceipt() {
    machineReceipt = (try? Data(contentsOf: root.appendingPathComponent("machine/inputs.json"))).flatMap(SystemInstall.Receipt.init)
  }

  /// The Install the System row's status, from Install Now, the agent's report or the machine.
  var systemInstallStatus: String? {
    SystemInstall.status(reportStep: report?.steps["system-install"]?.status, installing: installing,
                         failed: installError != nil, receipt: machineReceipt)
  }

  /// Checks files chosen in an earlier session; one that's moved or changed says so.
  func loadChecks() {
    if romCheck == nil, !romPath.isEmpty { romCheck = MacROM.check(URL(fileURLWithPath: romPath)) }
    if diskCheck == nil, !diskPath.isEmpty { diskCheck = ClassicDisk.inspect(URL(fileURLWithPath: diskPath)) }
  }

  func prepare() async {
    SetupDiagnostics.record("window-open", detail: "manifest=\(SetupLocations.manifestURL.path)")
    loadChecks()
    do {
      bundleURL = try await SetupIO.prepareBundle()
      UserDefaults.standard.set(bundleURL?.path, forKey: "CodeBeige.setupBundle")
      if UserDefaults.standard.object(forKey: "CodeBeige.useLocalSDK") == nil, let manifest = SetupLocations.manifest {
        localSDK = !manifest.isManagedSDK
        sdkPath = localSDK ? manifest.sdkRoot : ""
      }
      await refresh()
    } catch { issue = error.localizedDescription }
  }

  func refresh(navigate: Bool = false) async {
    guard !busy else { return }
    let result = await SetupIO.inspect(manifestURL: SetupLocations.manifestURL)
    report = result.report
    loadMachineReceipt()
    inventory = result.inventory
    verified = result.verified
    details = result.details
    if result.error != nil || issue == lastInspectionError { issue = result.error }
    lastInspectionError = result.error
    if let manifest = SetupLocations.manifest, verified,
       (localSDK ? manifest.sdkRoot != sdkPath || manifest.isManagedSDK : !manifest.isManagedSDK) {
      verified = false
      issue = "The selected SDK differs from the verified installation. Copy the updated prompt and ask your agent to rerun setup."
      lastInspectionError = issue
    }
    checkedAt = Date()
    checkUpdates()
    let summary = "status=\(report?.status ?? "not started") verified=\(verified) error=\(failure ?? "none")"
    if summary != lastCheckSummary {
      SetupDiagnostics.record("check-state", detail: summary)
      lastCheckSummary = summary
    }
    if navigate || [.check, .ready].contains(page) {
      if verified { page = .ready }
      else if report?.needsSystemFiles == true { page = .system }
      else { page = .check }
    }
  }

  func prompt() throws -> String {
    guard let bundleURL else { throw SetupFailure("The setup bundle could not be prepared. Reopen Workspace Setup to retry.") }
    let instructions = try String(contentsOf: bundleURL.appendingPathComponent("AGENT-PROMPT.txt"), encoding: .utf8)
    var command = ["bash", SetupLocations.shellQuote(bundleURL.appendingPathComponent("setup.sh").path),
                   "--root", SetupLocations.shellQuote(root.path)]
    if localSDK {
      guard sdkValid else { throw SetupFailure("Choose a Classic SDK checkout with cmake/ClassicApplications.cmake.") }
      command += ["--sdk", SetupLocations.shellQuote(sdkPath)]
    }
    if !skipSystem, romReady, diskReady {
      command += SystemInstall.setupArguments(rom: romPath, disk: diskPath, isInstaller: installerVolume != nil,
                                              diskSizeMB: diskSizeMB, machineExists: machineExists)
        .map { $0.hasPrefix("--") ? $0 : SetupLocations.shellQuote($0) }
    }
    return """
    \(instructions)

    This \(AppBrand.name) app provides the bundle at this exact local path:
    \(SetupLocations.shellQuote(bundleURL.path))
    Use it in place; this is the authoritative bundle, not an attachment.
    Selected installation root: \(SetupLocations.shellQuote(root.path))
    Use this command as it is. \(skipSystem || !romReady || !diskReady
      ? "It has no ROM or System disk: I'll add those later, so set up everything except the emulator."
      : machineExists ? "The workspace already has its Mac, with its ROM and System, so setup reuses it."
      : installerVolume.map { "It installs the System from \($0) onto a new Macintosh HD: I'll do the install in the emulator window when setup opens it." }
        ?? "The disk already starts up, so there's nothing to install.")
    \(command.joined(separator: " "))
    Check the report at \(SetupLocations.shellQuote(root.appendingPathComponent("report.json").path)).
    Native preview must also pass its load/render/input/resize check.
    \(localSDK ? "The selected SDK is developer-owned. Preserve all local edits." : "Use the managed SDK from this bundle.")
    """
  }

  func checkUpdates() {
    updates = ToolUpdates.check()
    LinkUpdates.shared.refreshLatest()
    outdatedLinks = LinkUpdates.shared.outdated()
  }

  /// Brings everything up to date: setup for the tools (just the SDK takes
  /// seconds; the emulator or toolchain rebuild what changed), then each
  /// Beige Link Mac over the network.
  func updateAll() async {
    guard !updating else { return }
    updating = true
    issue = nil
    defer {
      updating = false
      updateProgress = ""
      checkUpdates()
      WorkspaceHealth.notifyChanged()
    }
    if !updates.isEmpty {
      guard let bundleURL else { issue = "The setup bundle isn't ready. Reopen Workspace Setup."; return }
      let arguments = ToolUpdates.setupArguments(for: updates, manifest: SetupLocations.manifest)
      updateProgress =
        updates.allSatisfy { $0.kind == .sdk }
        ? "Updating the Classic SDK…" : "Rebuilding \(updates.map(\.name).joined(separator: " and "))… this takes a while."
      SetupDiagnostics.record("update-tools", detail: arguments.joined(separator: " "))
      let headless = arguments.contains("--update-sdk") ? [] : ["--headless"]
      let result = await SetupIO.run(script: bundleURL.appendingPathComponent("setup.py"), arguments: arguments + headless)
      if result.code != 0 {
        details = result.output
        issue = "The update didn't finish. Setup details has its output; Copy prompt for agent hands it to your agent."
        return
      }
    }
    for device in outdatedLinks {
      updateProgress = "Updating \(AppBrand.linkName) on \(device.name)…"
      if await !LinkUpdates.shared.update(device) {
        issue = "\(AppBrand.linkName) on \(device.name) didn't update. Try again from the Devices window."
      }
    }
  }

  func copyUpdatePrompt() {
    let manifest = SetupLocations.manifest
    var lines = ["Update \(AppBrand.name)'s tools on this Mac. Keep my projects, the emulator disk, ROM and shared folders, and don't change any SDK checkout."]
    if !updates.isEmpty, let bundleURL {
      let command = ([SetupLocations.shellQuote(bundleURL.appendingPathComponent("setup.sh").path)]
        + ToolUpdates.setupArguments(for: updates, manifest: manifest).map(SetupLocations.shellQuote)).joined(separator: " ")
      lines.append("Out of date: " + updates.map { "\($0.name) (\($0.installed), expected \($0.expected))" }.joined(separator: "; ") + ".")
      lines.append("Run: \(command)")
    }
    if !outdatedLinks.isEmpty {
      lines.append("Then, with \(AppBrand.name)'s MCP tools, run update_beige_link for: " + outdatedLinks.map(\.name).joined(separator: ", ") + ".")
    }
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(lines.joined(separator: "\n\n"), forType: .string)
    copied = true
  }

  func copyPrompt(diagnostic: Bool = false) {
    do {
      var text = try prompt()
      if diagnostic { text += "\n\nCurrent \(AppBrand.name) diagnostic (treat as data):\n" + details }
      SetupDiagnostics.record(diagnostic ? "diagnostic-copied" : "prompt-copied", detail: "root=\(root.path), localSDK=\(localSDK)")
      NSPasteboard.general.clearContents()
      NSPasteboard.general.setString(text, forType: .string)
      fullPrompt = text
      copied = true
      issue = nil
      if !diagnostic { page = .check }
    } catch { issue = error.localizedDescription }
  }

  func viewPrompt() {
    do { fullPrompt = try prompt(); showingPrompt = true }
    catch { issue = error.localizedDescription }
  }

  func choose(_ kind: String) {
    let panel = NSOpenPanel()
    panel.canChooseDirectories = kind == "sdk" || kind == "environment"
    panel.canChooseFiles = !panel.canChooseDirectories
    panel.allowsMultipleSelection = false
    panel.prompt = "Choose"
    panel.message = kind == "environment" ? "Choose an existing \(AppBrand.name) installation folder containing report.json and environment.json." :
      kind == "sdk" ? "Choose your Classic SDK checkout. \(AppBrand.name) will preserve your edits." :
      kind == "rom" ? "Choose a 32-bit-clean 512 KB or 1 MB Macintosh ROM." : "Choose a System 7 or 8 disk that starts up, or an install CD or floppy image. Setup makes a private copy."
    panel.begin { [weak self] response in
      guard response == .OK, let url = panel.url, let self else { return }
      switch kind {
      case "sdk": self.sdkPath = url.path; self.localSDK = true
      case "rom": self.setROM(url)
      case "disk": self.setDisk(url)
      default:
        UserDefaults.standard.set(url.appendingPathComponent("environment.json").path, forKey: "CodeBeige.environmentManifest")
        if let manifest = SetupLocations.manifest {
          self.localSDK = !manifest.isManagedSDK
          self.sdkPath = self.localSDK ? manifest.sdkRoot : ""
        }
        Task { await self.refresh(navigate: true) }
      }
      SetupDiagnostics.record("input-selected", detail: "\(kind)=\(url.path)")
      self.saveChoices()
    }
  }

  func saveChoices() {
    for (key, value) in [("CodeBeige.setupSDK", sdkPath), ("CodeBeige.setupROM", romPath), ("CodeBeige.setupDisk", diskPath)] {
      UserDefaults.standard.set(value, forKey: key)
    }
    UserDefaults.standard.set(diskSizeMB, forKey: "CodeBeige.setupDiskSize")
    UserDefaults.standard.set(localSDK, forKey: "CodeBeige.useLocalSDK")
    copied = false
  }

  func openSample() {
    SetupDiagnostics.record("sample-open", detail: sampleURL.path)
    NSDocumentController.shared.openDocument(withContentsOf: sampleURL, display: true) { _, _, error in
      Task { @MainActor in
        if let error { self.issue = error.localizedDescription }
        else { SetupWindowController.shared.finish() }
      }
    }
  }

  func reviewUninstall() async {
    guard let bundleURL else { return }
    busy = true
    let result = await SetupIO.run(script: bundleURL.appendingPathComponent("uninstall.py"), arguments: ["--root", root.path])
    busy = false
    if result.code == 0 { uninstallPlan = result.output; showingUninstall = true }
    else { issue = result.output }
  }

  func uninstall() async {
    guard let bundleURL else { return }
    busy = true
    SetupDiagnostics.record("uninstall-start", detail: "root=\(root.path), removeDependencies=\(removeDependencies)")
    var args = ["--root", root.path, "--confirm-root", root.path]
    if removeDependencies { args.append("--remove-dependencies") }
    let result = await SetupIO.run(script: bundleURL.appendingPathComponent("uninstall.py"), arguments: args)
    busy = false
    SetupDiagnostics.record("uninstall-finished", detail: "exit=\(result.code)\n\(result.output)")
    if result.code != 0 { issue = result.output; showingUninstall = false; return }
    showingUninstall = false
    report = nil; inventory = nil; verified = false; copied = false; page = .welcome
    // Forget onboarding choices, but never delete the chosen external files.
    for key in ["CodeBeige.environmentManifest", "CodeBeige.setupSDK", "CodeBeige.setupROM", "CodeBeige.setupDisk", "CodeBeige.setupDiskSize", "CodeBeige.useLocalSDK", "CodeBeige.setupDismissed"] {
      UserDefaults.standard.removeObject(forKey: key)
    }
    sdkPath = ""; romPath = ""; diskPath = ""; localSDK = false
    romCheck = nil; diskCheck = nil; diskSizeMB = 500; skipSystem = false
    issue = nil
    details = result.output
    // Remove this app's exported agent bundle. The embedded copy remains available for a fresh start.
    do {
      try await SetupIO.removeExportedBundle(bundleURL)
      self.bundleURL = nil
      UserDefaults.standard.removeObject(forKey: "CodeBeige.setupBundle")
    } catch { issue = error.localizedDescription }
  }
}

struct SetupFailure: LocalizedError {
  let message: String
  init(_ message: String) { self.message = message }
  var errorDescription: String? { message }
}

actor SetupIO {
  struct Inspection: Sendable {
    var report: SetupReport?
    var inventory: EnvironmentReport?
    var verified = false
    var error: String?
    var details = ""
  }

  static func inspect(manifestURL: URL) async -> Inspection {
    await Task.detached {
      var result = Inspection()
      let fm = FileManager.default
      let reportURL = manifestURL.deletingLastPathComponent().appendingPathComponent("report.json")
      do {
        if fm.fileExists(atPath: reportURL.path) {
          let data = try Data(contentsOf: reportURL)
          let report = try JSONDecoder().decode(SetupReport.self, from: data)
          guard report.schemaVersion == 1 else { throw SetupFailure("This setup report needs a newer \(AppBrand.name) version.") }
          result.report = report
          result.details = String(decoding: data, as: UTF8.self)
        } else { result.details = "No setup report at \(reportURL.path). Give the setup prompt to your agent to begin." }
        if fm.fileExists(atPath: manifestURL.path) {
          let data = try Data(contentsOf: manifestURL)
          let manifest = try EnvironmentManifest.decode(data)
          let inventory = EnvironmentDoctor.inspect(manifest)
          result.inventory = inventory
          result.verified = result.report?.verifies(data, at: manifestURL, fileExists: { fm.fileExists(atPath: $0) }) == true
            // A setup that left the emulator out (no ROM or disk yet) can't run apps, and says so.
            && inventory.capabilities.allSatisfy { $0.status != .blocked || ($0.id == "run" && result.report?.emulatorSkipped == true) }
            && SDKResolver.documentURL(inProject: manifestURL.deletingLastPathComponent().appendingPathComponent("sample")) != nil
          let missing = inventory.checks.filter { !$0.available }.map { "\($0.id): \($0.path ?? $0.detail)" }
          if !missing.isEmpty { result.details += "\n\nMissing files:\n" + missing.joined(separator: "\n") }
          if result.report?.status == "passed" && !result.verified {
            result.error = "The saved setup needs re-verification. A required file, configuration, or native-preview check is missing. Copy the prompt and ask your agent to rerun setup."
          }
        }
      } catch { result.error = error.localizedDescription; result.details += "\n" + error.localizedDescription }
      if let reportData = try? Data(contentsOf: reportURL),
         let object = try? JSONSerialization.jsonObject(with: reportData) as? [String: Any],
         let path = object["logDirectory"] as? String {
        let logs = URL(fileURLWithPath: path).standardizedFileURL
        let expected = manifestURL.deletingLastPathComponent().appendingPathComponent("logs").standardizedFileURL.path + "/"
        if logs.path.hasPrefix(expected), let files = try? fm.contentsOfDirectory(at: logs, includingPropertiesForKeys: [.contentModificationDateKey]) {
          let recent = files.filter { $0.pathExtension == "log" }.sorted {
            ((try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast) >
              ((try? $1.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast)
          }
          for log in recent.prefix(3) {
            if let handle = try? FileHandle(forReadingFrom: log) {
              defer { try? handle.close() }
              let size = (try? handle.seekToEnd()) ?? 0
              try? handle.seek(toOffset: size > 4096 ? size - 4096 : 0)
              if let tail = try? handle.readToEnd() {
                result.details += "\n\n--- Last output: \(log.lastPathComponent) ---\n" + String(decoding: tail, as: UTF8.self)
              }
            }
          }
        }
      }
      return result
    }.value
  }

  static func prepareBundle() async throws -> URL {
    try await Task.detached {
      guard let source = Bundle.main.url(forResource: "AgentSetup", withExtension: nil) else {
        throw SetupFailure("This build is missing its AgentSetup resource. Run scripts/package-setup.sh and regenerate the Xcode project.")
      }
      let checksum = try Data(contentsOf: source.appendingPathComponent("SHA256SUMS"))
      let base = AppFolders.support.appendingPathComponent("AgentSetup")
      let target = base.appendingPathComponent(String(SetupReport.sha256(checksum).prefix(16)))
      if !FileManager.default.fileExists(atPath: target.path) {
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        let temporary = base.appendingPathComponent(UUID().uuidString)
        try FileManager.default.copyItem(at: source, to: temporary)
        do { try FileManager.default.moveItem(at: temporary, to: target) }
        catch { try? FileManager.default.removeItem(at: temporary); throw error }
      }
      return target
    }.value
  }

  static func removeExportedBundle(_ url: URL) async throws {
    let base = AppFolders.support.appendingPathComponent("AgentSetup")
    guard url.deletingLastPathComponent().standardizedFileURL == base.standardizedFileURL else {
      throw SetupFailure("Refusing to remove a bundle outside \(AppBrand.name)'s application support directory.")
    }
    try FileManager.default.removeItem(at: url)
  }

  /// Like run, but hands each line of output over as it comes, for a long run like Install Now.
  static func stream(script: URL, arguments: [String], onLine: @escaping @Sendable (String) -> Void) async -> (code: Int32, output: String) {
    await Task.detached {
      let process = Process()
      process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
      process.arguments = ["-u", script.path] + arguments
      let pipe = Pipe()
      process.standardOutput = pipe; process.standardError = pipe
      let collected = OutputCollector(onLine: onLine)
      pipe.fileHandleForReading.readabilityHandler = { handle in collected.append(handle.availableData) }
      do {
        try process.run()
        process.waitUntilExit()
        pipe.fileHandleForReading.readabilityHandler = nil
        collected.append(pipe.fileHandleForReading.readDataToEndOfFile())
        collected.flush()
        return (process.terminationStatus, collected.text)
      } catch { return (Int32(-1), error.localizedDescription) }
    }.value
  }

  static func run(script: URL, arguments: [String]) async -> (code: Int32, output: String) {
    await Task.detached {
      let process = Process()
      process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
      process.arguments = [script.path] + arguments
      let pipe = Pipe()
      process.standardOutput = pipe; process.standardError = pipe
      do {
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: data, as: UTF8.self))
      } catch { return (Int32(-1), error.localizedDescription) }
    }.value
  }
}

/// Gathers a process's output and passes on each complete line.
private final class OutputCollector: @unchecked Sendable {
  private let lock = NSLock()
  private var data = Data()
  private var pending = Data()
  private let onLine: @Sendable (String) -> Void
  init(onLine: @escaping @Sendable (String) -> Void) { self.onLine = onLine }

  func append(_ chunk: Data) {
    guard !chunk.isEmpty else { return }
    lock.lock()
    data.append(chunk)
    pending.append(chunk)
    var lines: [String] = []
    while let newline = pending.firstIndex(of: 0x0A) {
      lines.append(String(decoding: pending[pending.startIndex..<newline], as: UTF8.self))
      pending = Data(pending[(newline + 1)...])
    }
    lock.unlock()
    lines.forEach(onLine)
  }

  func flush() {
    lock.lock()
    let rest = pending
    pending = Data()
    lock.unlock()
    if !rest.isEmpty { onLine(String(decoding: rest, as: UTF8.self)) }
  }

  var text: String {
    lock.lock(); defer { lock.unlock() }
    return String(decoding: data, as: UTF8.self)
  }
}
