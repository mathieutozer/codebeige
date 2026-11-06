import Foundation

/// One line of a real Mac's setup checklist.
public struct SetupStep: Equatable, Identifiable, Sendable {
  public enum ID: String, Sendable {
    case reach, signIn, classic, folder, docker, server, link
  }

  enum Status: Equatable, Sendable {
    case pending, checking, done, needsAction, failed
  }

  public let id: ID
  var status: Status = .pending
  var detail: String = ""
  /// A short fact shown at the end of the title row, like a version.
  var tag: String = ""
  /// The folder check: what the AppleShare server shares instead of the device's folder.
  var sharedVolumes: [AppleShareServer.SharedVolume] = []
}

/// What a check learned that belongs on the device itself.
public struct SetupFindings: Equatable, Sendable {
  var legacySSH: Bool?
  var systemVersion: String?
  var model: String?
  var linkVersion: Int?
  /// The name the server gives the device's folder, which the Mac sees in the Chooser.
  var volumeName: String?
}

enum RealMacSetup {
  /// The checklist for a device, in order.
  static func steps(for device: RealDevice) -> [SetupStep] {
    switch device.transport {
    case .ssh: [.init(id: .reach), .init(id: .signIn), .init(id: .classic), .init(id: .folder)]
    case .appleShare where device.sharesLocally: [.init(id: .docker), .init(id: .server), .init(id: .folder)]
    case .appleShare: [.init(id: .reach), .init(id: .signIn), .init(id: .server), .init(id: .folder)]
    case .link: [.init(id: .link)]
    case nil: []
    }
  }

  static func title(_ id: SetupStep.ID, device: RealDevice) -> String {
    switch id {
    case .reach: device.transport == .appleShare ? "Reach the server Mac" : "Reach the Mac"
    case .signIn: "Sign in without a password"
    case .classic: "Check Classic"
    case .folder: device.transport == .appleShare ? "Check the shared folder" : "Check the deploy folder"
    case .docker: "Docker is running"
    case .server: "AppleShare server answers"
    case .link: "\(AppBrand.linkName) answers"
    }
  }

  /// What a step is about before it has been checked.
  static func placeholder(_ id: SetupStep.ID, device: RealDevice) -> String {
    switch id {
    case .reach:
      device.transport == .appleShare
        ? "Connects to \(device.hostName) over SSH, which copies builds into its shared folder."
        : "On the old Mac, turn on System Preferences › Sharing › Remote Login."
    case .signIn: "\(AppBrand.name) signs in with a key, so Run never asks for a password."
    case .classic: "Looks for the Classic environment Mac OS X uses to run Mac OS 9 apps."
    case .folder:
      device.transport == .appleShare
        ? "Makes sure builds can be copied into \(device.deployFolder)."
        : "Makes sure \(device.deployFolder) exists and can be written to."
    case .docker: "\(AppBrand.name) runs Netatalk, the open-source AppleShare server, in Docker Desktop."
    case .server: "Asks the server on port 548 to describe itself."
    case .link: "Open \(AppBrand.linkName) on the Mac. Its window shows the address to type in the inspector."
    }
  }

  /// Checks every step in order, reporting each as it changes. A step that
  /// can't pass leaves the rest pending.
  static func check(
    _ device: RealDevice,
    update: @Sendable (SetupStep) async -> Void,
    found: @Sendable (SetupFindings) async -> Void
  ) async {
    var device = device
    for var step in steps(for: device) {
      step.status = .checking
      await update(step)
      let passed: Bool
      (step, passed) = await check(step, device: &device, found: found)
      await update(step)
      guard passed else { return }
    }
  }

  private static func check(
    _ step: SetupStep, device: inout RealDevice, found: @Sendable (SetupFindings) async -> Void
  ) async -> (SetupStep, Bool) {
    var step = step
    switch step.id {
    case .reach:
      var result = await RealMacSSH.run(device, "true")
      var diagnosis = RealMacSSH.diagnose(result, host: device.hostName)
      if !result.succeeded, diagnosis.needsLegacy, !device.legacySSH {
        device.legacySSH = true
        await found(SetupFindings(legacySSH: true))
        result = await RealMacSSH.run(device, "true")
        diagnosis = RealMacSSH.diagnose(result, host: device.hostName)
      }
      if result.succeeded || diagnosis.reached && !diagnosis.needsLegacy {
        step.status = .done
        step.detail =
          device.legacySSH
          ? "Answered. Its SSH is older than this Mac’s, so \(AppBrand.name) uses older settings for this Mac only."
          : "Answered at \(device.hostName)."
        return (step, true)
      }
      step.status = .failed
      step.detail = diagnosis.message
      return (step, false)

    case .signIn:
      let result = await RealMacSSH.run(device, "true")
      if result.succeeded {
        step.status = .done
        step.detail = "Signs in with \(device.identityFile.map { ($0 as NSString).lastPathComponent } ?? "your SSH key")."
        return (step, true)
      }
      step.status = .needsAction
      step.detail = "\(AppBrand.name) makes a key just for this Mac and copies it over. Type the password for “\(device.host.split(separator: "@").first.map(String.init) ?? NSUserName())” once. It’s used for this step and not saved."
      return (step, false)

    case .classic:
      let result = await RealMacSSH.run(
        device,
        "sw_vers -productName; sw_vers -productVersion; sysctl -n hw.model; "
          + "if [ -d '/System/Library/CoreServices/Classic Startup.app' ]; then echo classic; else echo none; fi")
      let lines = result.output.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
      guard result.succeeded, lines.count >= 4 else {
        step.status = .failed
        step.detail = result.message.isEmpty ? "Couldn’t ask the Mac what it runs." : result.message
        return (step, false)
      }
      let system = "\(lines[0]) \(lines[1])"
      await found(SetupFindings(systemVersion: system, model: lines[2]))
      step.tag = system
      if lines[3] == "classic" {
        step.status = .done
        step.detail = "Classic is installed, so Mac OS 9 apps open in it."
        return (step, true)
      }
      let major = lines[1].split(separator: ".").dropFirst().first.flatMap { Int($0) } ?? 0
      step.status = .failed
      step.detail =
        lines[1].hasPrefix("10.") && major <= 4
        ? "Classic isn’t installed. Install it from the Mac OS X discs, with a Mac OS 9 System Folder."
        : "\(system) can’t run Classic apps. Use a Mac with Mac OS X 10.4 or earlier, or AppleShare."
      return (step, false)

    case .folder:
      if device.sharesLocally {
        let path = (device.deployFolder as NSString).expandingTildeInPath
        try? FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        guard FileManager.default.isWritableFile(atPath: path) else {
          step.status = .failed
          step.detail = "Can’t write to \(device.deployFolder)."
          return (step, false)
        }
        // Writable isn't enough: the server on port 548 has to share this
        // folder, or builds land where the old Mac never looks.
        if let volumes = await AppleShareServer.sharedVolumes(device), !volumes.isEmpty {
          if let volume = volumes.first(where: { $0.folder.map { sameFolder($0, path) } ?? false }) {
            if volume.name != device.volumeName {
              device.volumeName = volume.name
              await found(SetupFindings(volumeName: volume.name))
            }
            step.status = .done
            step.detail = "Builds go in \(device.deployFolder), which the server shares as “\(volume.name)”."
            return (step, true)
          }
          let shared = volumes.map { volume in
            "“\(volume.name)” (\(volume.folder.map(abbreviated) ?? "not a folder on this Mac"))"
          }
          step.status = .needsAction
          step.detail = "The server on port 548 doesn’t share \(device.deployFolder), so the Mac wouldn’t see builds. It shares \(shared.joined(separator: ", "))."
          step.sharedVolumes = volumes.filter { $0.folder != nil }
          return (step, false)
        }
        step.status = .done
        step.detail = "Builds go in \(device.deployFolder)."
        return (step, true)
      }
      let folder = remoteShellPath(device.deployFolder)
      let result = await RealMacSSH.run(device, "mkdir -p \(folder) && test -w \(folder) && echo ok")
      let ok = result.succeeded && result.output.contains("ok")
      step.status = ok ? .done : .failed
      step.detail = ok ? "Builds go in \(device.deployFolder) on \(device.hostName)." : "Can’t write to \(device.deployFolder): \(result.message)"
      return (step, ok)

    case .link:
      do {
        let session = try await LinkSessions.session(for: device)
        let info = await session.info
        let system = info?.system
        await found(
          SetupFindings(
            systemVersion: system, model: info?.machine?.trimmingCharacters(in: .whitespaces),
            linkVersion: info?.fields["version"].flatMap { Int($0) }))
        step.status = .done
        step.tag = system ?? ""
        let place = info?.isClassicEnvironment == true ? "in Mac OS X’s Classic" : (info?.architecture.map { "on a \($0) Mac" } ?? "")
        step.detail = "\(info?.name ?? device.hostName) answered\(place.isEmpty ? "" : " " + place), with a \(info?.screen ?? "") screen. Builds go in its \(AppBrand.buildsFolderName) folder."
        return (step, true)
      } catch {
        step.status = .failed
        step.detail = error.localizedDescription
        return (step, false)
      }

    case .docker:
      let result = await runProcess("/usr/bin/env", ["docker", "info", "--format", "{{.ServerVersion}}"])
      if result.succeeded {
        step.status = .done
        step.tag = "Docker " + result.output.trimmingCharacters(in: .whitespacesAndNewlines)
        step.detail = "Docker Desktop is running on this Mac."
        return (step, true)
      }
      let installed = FileManager.default.fileExists(atPath: "/Applications/Docker.app")
      step.status = .needsAction
      step.detail =
        installed
        ? "Docker Desktop is installed but not running. Open it, then check again."
        : "Install Docker Desktop, open it once, then check again."
      return (step, false)

    case .server:
      let address = serverAddress(device)
      switch await AppleShareProbe.status(host: address ?? device.hostName) {
      case .success(let status):
        step.status = .done
        step.tag = status.afpVersions.last.map { "\($0)" } ?? ""
        step.detail = "“\(status.serverName)” is serving at \(address ?? device.hostName), port 548."
        return (step, true)
      case .failure(let failure):
        let container = await AppleShareServer.container(device)
        step.status = .needsAction
        switch (failure, container) {
        case (.localNetworkDenied, _):
          step.detail =
            "macOS is keeping \(AppBrand.name) off your local network. Turn on \(AppBrand.name) in System Settings › Privacy & Security › Local Network; if it’s on already, turn it off and on again (macOS can forget it after \(AppBrand.name) is rebuilt)."
        case (_, .failure(let error)):
          step.detail = error.text
        case (.noServer, .success(nil)):
          step.detail =
            device.sharesLocally
            ? "No server yet. Start one and \(AppBrand.name) will share \(AppleShareServer.localFolder) as “\(device.volumeName)”."
            : "Nothing is serving AppleShare on \(device.hostName)."
        case (.notAnswering, .success(let found?)), (.noServer, .success(let found?)):
          step.detail = "“\(found.name)” is \(found.status.lowercased()) but isn’t answering. Restarting it usually fixes this."
          step.tag = found.name
        case (.other(let message), .success(let found?)):
          step.detail = "“\(found.name)” is \(found.status.lowercased()), but \(AppBrand.name) couldn’t connect: \(message)"
          step.tag = found.name
        case (.notAnswering, _):
          step.detail = "Port 548 is open but nothing answers."
        case (.other(let message), _):
          step.detail = message
        }
        return (step, false)
      }
    }
  }

  /// Whether two paths on this Mac are the same folder, through `~` and symbolic links.
  private static func sameFolder(_ a: String, _ b: String) -> Bool {
    func resolved(_ path: String) -> String {
      URL(fileURLWithPath: (path as NSString).expandingTildeInPath).resolvingSymlinksInPath().standardizedFileURL.path
    }
    return resolved(a) == resolved(b)
  }

  /// The address the old Mac types into the Chooser.
  static func serverAddress(_ device: RealDevice) -> String? {
    device.sharesLocally ? AppleShareProbe.localIPv4Address : AppleShareProbe.ipv4Address(for: device.hostName)
  }

  /// Steps for an agent to follow, for people who'd rather hand this off.
  static func agentPrompt(for device: RealDevice) -> String {
    switch device.transport {
    case .link:
      """
      Help me set up \(AppBrand.linkName) on my old Mac (\(device.hostName.isEmpty ? "address unknown" : device.hostName)) so \(AppBrand.name) can run apps on it.
      \(AppBrand.linkName) is the \(AppBrand.name) project in the Classic SDK's Link folder; build it for 68K and copy it to the Mac \
      (over AppleShare or SSH, keeping its resource fork), then open it there. It needs TCP/IP (MacTCP or Open Transport) \
      and listens on port 6800. Check `nc -z <address> 6800` succeeds from this Mac, and tell me the address its window shows.
      Don't download or copy any Apple software.
      """
    case .appleShare:
      """
      Help me set up an AppleShare file server so my Classic Mac can open apps built by \(AppBrand.name).
      Run Netatalk in Docker (image \(AppleShareServer.image)) on \(device.sharesLocally ? "this Mac" : device.hostName), \
      publishing port 548, with guest access and plain-text passwords allowed (Mac OS 8 and earlier need them), \
      sharing \(device.deployFolder) as the volume “\(device.volumeName)” with `ea = sys` so resource forks survive. \
      Then check port 548 answers and tell me the IP address to type in the old Mac's Chooser.
      Don't download or copy any Apple software.
      """
    default:
      """
      Help me set up SSH from this Mac to my old Mac (\(device.host)), which runs Mac OS X with Classic.
      Check Remote Login is on, make an RSA key just for it (its OpenSSH is too old for ed25519), \
      install the key in its ~/.ssh/authorized_keys, and work out which older KexAlgorithms or \
      HostKeyAlgorithms it needs. Then check `ssh -o BatchMode=yes \(device.host) true` works and that \
      \(device.deployFolder) exists. Don't edit ~/.ssh/config without asking me first.
      """
    }
  }
}
