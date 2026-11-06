import BeigeModels
import Foundation
import Network

// Talking to real Macs: SSH for Mac OS X, an AppleShare (Netatalk) volume for
// Mac OS 9 and earlier. Everything shells out to the system's ssh, scp, ditto
// and docker so it behaves exactly like the same commands in Terminal.

// MARK: - Processes

public struct ProcessResult: Sendable {
  var status: Int32
  var output: String
  var errors: String

  var succeeded: Bool { status == 0 }
  /// stderr, or stdout when stderr is empty, trimmed for showing to people.
  var message: String {
    let text = errors.isEmpty ? output : errors
    return text.trimmingCharacters(in: .whitespacesAndNewlines)
  }
}

/// Runs a process to completion. Never prompts: stdin is empty unless given.
func runProcess(
  _ executable: String, _ arguments: [String], environment: [String: String] = [:], input: Data? = nil
) async -> ProcessResult {
  let process = Process()
  process.executableURL = URL(fileURLWithPath: executable)
  process.arguments = arguments
  process.environment = ProcessInfo.processInfo.environment.merging(
    environment.merging(["PATH": "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"]) { old, _ in old }
  ) { _, new in new }
  let output = Pipe()
  let errors = Pipe()
  let stdin = Pipe()
  process.standardOutput = output
  process.standardError = errors
  process.standardInput = stdin
  let exited = AsyncStream<Void> { continuation in
    process.terminationHandler = { _ in
      continuation.yield()
      continuation.finish()
    }
  }
  do {
    try process.run()
  } catch {
    return ProcessResult(status: -1, output: "", errors: error.localizedDescription)
  }
  if let input { stdin.fileHandleForWriting.write(input) }
  try? stdin.fileHandleForWriting.close()
  // Read both pipes while the process runs so a full pipe can't stall it.
  async let out = Task.detached { output.fileHandleForReading.readDataToEndOfFile() }.value
  async let err = Task.detached { errors.fileHandleForReading.readDataToEndOfFile() }.value
  let (outData, errData) = await (out, err)
  for await _ in exited {}
  return ProcessResult(
    status: process.terminationStatus,
    output: String(decoding: outData, as: UTF8.self),
    errors: String(decoding: errData, as: UTF8.self)
  )
}

// MARK: - SSH

enum RealMacSSH {
  /// Options for every connection to this Mac: keys only, never a prompt,
  /// and the older algorithms early Mac OS X needs when the device asks for them.
  static func options(for device: RealDevice, batch: Bool = true) async -> [String] {
    var options = ["-o", "ConnectTimeout=6", "-o", "StrictHostKeyChecking=accept-new"]
    if batch { options += ["-o", "BatchMode=yes"] }
    if let key = device.identityFile, !key.isEmpty {
      options += ["-i", (key as NSString).expandingTildeInPath, "-o", "IdentitiesOnly=yes"]
    }
    if device.legacySSH { options += await legacyOptions() }
    return options
  }

  /// Old key exchange, host key and signature types, filtered to those this
  /// ssh still knows (an unknown name makes ssh refuse to start).
  static func legacyOptions() async -> [String] {
    async let kex = supported("kex")
    async let keys = supported("key")
    let (kexes, keyTypes) = await (kex, keys)
    var options: [String] = []
    let oldKex = ["diffie-hellman-group14-sha1", "diffie-hellman-group-exchange-sha1", "diffie-hellman-group1-sha1"]
      .filter(kexes.contains)
    if !oldKex.isEmpty { options += ["-o", "KexAlgorithms=+" + oldKex.joined(separator: ",")] }
    let oldKeys = ["ssh-rsa", "ssh-dss"].filter(keyTypes.contains)
    if !oldKeys.isEmpty {
      options += ["-o", "HostKeyAlgorithms=+" + oldKeys.joined(separator: ",")]
      options += ["-o", "PubkeyAcceptedAlgorithms=+" + oldKeys.joined(separator: ",")]
    }
    return options
  }

  private static func supported(_ query: String) async -> Set<String> {
    let result = await runProcess("/usr/bin/ssh", ["-Q", query])
    return Set(result.output.split(separator: "\n").map(String.init))
  }

  static func run(_ device: RealDevice, _ command: String, input: Data? = nil) async -> ProcessResult {
    await runProcess("/usr/bin/ssh", await options(for: device) + [device.host, command], input: input)
  }

  /// Why a connection failed, in words, and whether the older algorithms would help.
  static func diagnose(_ result: ProcessResult, host: String) -> (message: String, needsLegacy: Bool, reached: Bool) {
    let text = result.message
    let lower = text.lowercased()
    if lower.contains("no matching key exchange") || lower.contains("no matching host key")
      || lower.contains("no matching cipher")
    {
      return ("Its SSH is older than this Mac’s.", true, true)
    }
    if lower.contains("permission denied") {
      return ("It answered, but wants a password.", false, true)
    }
    if lower.contains("could not resolve") || lower.contains("nodename nor servname") {
      return ("Couldn’t find \(host). Check the name, and that it’s on this network.", false, false)
    }
    if lower.contains("connection refused") {
      return ("\(host) isn’t accepting connections. Turn on Remote Login in System Preferences › Sharing.", false, false)
    }
    if lower.contains("timed out") || lower.contains("no route") || lower.contains("host is down") {
      return ("No answer from \(host). Is it awake and on this network?", false, false)
    }
    if lower.contains("host key verification failed") || lower.contains("remote host identification has changed") {
      return ("\(host)’s identity changed since it was last seen. Remove its line from ~/.ssh/known_hosts if that’s expected.", false, true)
    }
    return (text.isEmpty ? "ssh exited with \(result.status)" : text, false, false)
  }

  /// Makes a key for this Mac and appends it to the Mac's authorized_keys,
  /// signing in with the password once. The password goes to ssh through an
  /// askpass helper for this call only and is never written anywhere.
  static func installKey(on device: RealDevice, password: String) async -> Result<String, RealMacError> {
    let sshDir = FileManager.default.homeDirectoryForCurrentUser.appending(path: ".ssh")
    try? FileManager.default.createDirectory(at: sshDir, withIntermediateDirectories: true)
    let slug = device.hostName.split(separator: ".").first.map(String.init)?.lowercased() ?? "mac"
    let keyURL = sshDir.appending(path: "codebeige_\(slug)_rsa")
    if !FileManager.default.fileExists(atPath: keyURL.path) {
      // RSA, because Mac OS X 10.4's OpenSSH can't read newer key types.
      let made = await runProcess(
        "/usr/bin/ssh-keygen", ["-q", "-t", "rsa", "-b", "3072", "-N", "", "-C", "codebeige@\(device.hostName)", "-f", keyURL.path])
      guard made.succeeded else { return .failure(.message("Couldn’t make a key: \(made.message)")) }
    }
    guard let publicKey = try? Data(contentsOf: keyURL.appendingPathExtension("pub")) else {
      return .failure(.message("Couldn’t read \(keyURL.path).pub"))
    }

    let askpass = FileManager.default.temporaryDirectory.appending(path: "codebeige-askpass-\(UUID().uuidString)")
    do {
      try "#!/bin/sh\nprintf '%s\\n' \"$CODE_BEIGE_SSH_PASSWORD\"\n".write(to: askpass, atomically: true, encoding: .utf8)
      try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: askpass.path)
    } catch {
      return .failure(.message(error.localizedDescription))
    }
    defer { try? FileManager.default.removeItem(at: askpass) }

    var options = await options(for: device, batch: false)
    options += [
      "-o", "PubkeyAuthentication=no", "-o", "PreferredAuthentications=keyboard-interactive,password",
      "-o", "NumberOfPasswordPrompts=1",
    ]
    let result = await runProcess(
      "/usr/bin/ssh",
      options + [device.host, "umask 077; mkdir -p ~/.ssh && cat >> ~/.ssh/authorized_keys"],
      environment: [
        "SSH_ASKPASS": askpass.path, "SSH_ASKPASS_REQUIRE": "force", "DISPLAY": "codebeige:0",
        "CODE_BEIGE_SSH_PASSWORD": password,
      ],
      input: publicKey
    )
    guard result.succeeded else {
      let lower = result.message.lowercased()
      return .failure(.message(lower.contains("permission denied") ? "That password didn’t work." : diagnose(result, host: device.hostName).message))
    }
    return .success("~/.ssh/" + keyURL.lastPathComponent)
  }

  /// Private keys in ~/.ssh that have a public half, for the Key picker.
  static var availableKeys: [String] {
    let sshDir = FileManager.default.homeDirectoryForCurrentUser.appending(path: ".ssh")
    let names = (try? FileManager.default.contentsOfDirectory(atPath: sshDir.path)) ?? []
    return names.filter { names.contains($0 + ".pub") }.sorted().map { "~/.ssh/" + $0 }
  }
}

public enum RealMacError: Error, Equatable {
  case message(String)

  var text: String {
    switch self { case .message(let text): text }
  }
}

/// A folder on the remote Mac as a shell word: `~/Apps` becomes `"$HOME/Apps"`.
func remoteShellPath(_ path: String) -> String {
  let escaped = path.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
    .replacingOccurrences(of: "$", with: "\\$").replacingOccurrences(of: "`", with: "\\`")
  if escaped == "~" { return "\"$HOME\"" }
  if escaped.hasPrefix("~/") { return "\"$HOME/" + escaped.dropFirst(2) + "\"" }
  return "\"" + escaped + "\""
}

// MARK: - AppleShare

/// What an AppleShare server says about itself (DSIGetStatus, no sign-in needed).
struct AppleShareStatus: Equatable, Sendable {
  var serverName: String
  var afpVersions: [String]
}

enum AppleShareProbe {
  enum Failure: Error, Equatable {
    /// Nothing listening on port 548.
    case noServer
    /// Something accepted the connection and then dropped it: a Docker port
    /// with nothing behind it, typically.
    case notAnswering
    /// macOS Local Network privacy is keeping Code Beige from connecting.
    case localNetworkDenied
    case other(String)
  }

  static func status(host: String, timeout: Duration = .seconds(5)) async -> Result<AppleShareStatus, Failure> {
    let connection = NWConnection(host: NWEndpoint.Host(host), port: 548, using: .tcp)
    let probe = Probe(connection: connection)
    return await withTaskGroup(of: Result<AppleShareStatus, Failure>.self) { group in
      group.addTask { await probe.run() }
      group.addTask {
        try? await Task.sleep(for: timeout)
        return .failure(.other("No answer within \(timeout.components.seconds) seconds."))
      }
      let first = await group.next() ?? .failure(.noServer)
      group.cancelAll()
      connection.cancel()
      return first
    }
  }

  private final class Probe: @unchecked Sendable {
    let connection: NWConnection
    private var continuation: CheckedContinuation<Result<AppleShareStatus, Failure>, Never>?
    private let lock = NSLock()

    init(connection: NWConnection) { self.connection = connection }

    func run() async -> Result<AppleShareStatus, Failure> {
      await withCheckedContinuation { continuation in
        lock.withLock { self.continuation = continuation }
        connection.stateUpdateHandler = { [self] state in
          switch state {
          case .ready:
            // DSI header: request, DSIGetStatus (3), request ID 1, no payload.
            var header = Data([0, 3, 0, 1])
            header.append(Data(count: 12))
            connection.send(content: header, completion: .contentProcessed { _ in })
            receive(16) { [self] header in
              guard let header, header.count == 16 else { return finish(.failure(.notAnswering)) }
              let length = header[8..<12].reduce(0) { $0 << 8 | Int($1) }
              receive(length) { [self] body in
                guard let body, let status = Self.parse(body) else { return finish(.failure(.notAnswering)) }
                finish(.success(status))
              }
            }
          case .failed(let error), .waiting(let error):
            // Local Network privacy shows up as "network is down".
            if connection.currentPath?.unsatisfiedReason == .localNetworkDenied || error == .posix(.ENETDOWN) {
              finish(.failure(.localNetworkDenied))
            } else if case .posix(let code) = error, code == .ECONNREFUSED {
              finish(.failure(.noServer))
            } else if case .posix(let code) = error, code == .ECONNRESET {
              finish(.failure(.notAnswering))
            } else {
              finish(.failure(.other(error.localizedDescription)))
            }
          default:
            break
          }
        }
        connection.start(queue: .global())
      }
    }

    private func receive(_ count: Int, then handle: @escaping (Data?) -> Void) {
      guard count > 0 else { return handle(Data()) }
      connection.receive(minimumIncompleteLength: count, maximumLength: count) { data, _, _, error in
        handle(error == nil ? data : nil)
      }
    }

    private func finish(_ result: Result<AppleShareStatus, Failure>) {
      let continuation = lock.withLock {
        let continuation = self.continuation
        self.continuation = nil
        return continuation
      }
      continuation?.resume(returning: result)
    }

    /// FPGetSrvrInfo reply: offsets to the machine type, AFP versions and UAMs,
    /// then the server name as a Pascal string at byte 10.
    static func parse(_ data: Data) -> AppleShareStatus? {
      let bytes = [UInt8](data)
      guard bytes.count > 11 else { return nil }
      func pascal(_ offset: Int) -> (String, Int)? {
        guard offset < bytes.count else { return nil }
        let length = Int(bytes[offset])
        guard offset + 1 + length <= bytes.count else { return nil }
        let text = String(decoding: bytes[(offset + 1)..<(offset + 1 + length)], as: UTF8.self)
        return (text, offset + 1 + length)
      }
      guard let (name, _) = pascal(10) else { return nil }
      let versionsOffset = Int(bytes[2]) << 8 | Int(bytes[3])
      var versions: [String] = []
      if versionsOffset < bytes.count {
        var offset = versionsOffset + 1
        for _ in 0..<Int(bytes[versionsOffset]) {
          guard let (version, next) = pascal(offset) else { break }
          versions.append(version)
          offset = next
        }
      }
      return AppleShareStatus(serverName: name, afpVersions: versions)
    }
  }

  /// The IPv4 address an old Mac should type in the Chooser: it can't look up
  /// `.local` names.
  static func ipv4Address(for host: String) -> String? {
    var hints = addrinfo(ai_flags: 0, ai_family: AF_INET, ai_socktype: SOCK_STREAM, ai_protocol: 0, ai_addrlen: 0, ai_canonname: nil, ai_addr: nil, ai_next: nil)
    var result: UnsafeMutablePointer<addrinfo>?
    guard getaddrinfo(host, nil, &hints, &result) == 0, let first = result else { return nil }
    defer { freeaddrinfo(result) }
    return first.pointee.ai_addr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { address in
      var buffer = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
      var inAddr = address.pointee.sin_addr
      inet_ntop(AF_INET, &inAddr, &buffer, socklen_t(INET_ADDRSTRLEN))
      return String(cString: buffer)
    }
  }

  /// This Mac's address on the local network.
  static var localIPv4Address: String? {
    var interfaces: UnsafeMutablePointer<ifaddrs>?
    guard getifaddrs(&interfaces) == 0, let first = interfaces else { return nil }
    defer { freeifaddrs(interfaces) }
    var candidates: [(name: String, address: String)] = []
    for pointer in sequence(first: first, next: { $0.pointee.ifa_next }) {
      let interface = pointer.pointee
      guard let address = interface.ifa_addr, address.pointee.sa_family == UInt8(AF_INET),
        interface.ifa_flags & UInt32(IFF_LOOPBACK) == 0, interface.ifa_flags & UInt32(IFF_UP) != 0
      else { continue }
      let name = String(cString: interface.ifa_name)
      guard name.hasPrefix("en") else { continue }
      var buffer = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
      address.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { inet in
        var inAddr = inet.pointee.sin_addr
        inet_ntop(AF_INET, &inAddr, &buffer, socklen_t(INET_ADDRSTRLEN))
      }
      candidates.append((name, String(cString: buffer)))
    }
    return candidates.sorted { $0.name < $1.name }.first?.address
  }
}

/// The Netatalk container serving AppleShare, on this Mac or one reached over SSH.
enum AppleShareServer {
  static let containerName = "codebeige-appleshare"
  static let image = "servercontainers/netatalk"
  static let localFolder = "~/\(AppFolders.workspaceName)/appleshare"

  struct Container: Equatable, Sendable {
    var name: String
    var image: String
    var status: String
  }

  /// Runs a docker command where the share lives.
  static func docker(_ device: RealDevice, _ arguments: [String]) async -> ProcessResult {
    if device.sharesLocally {
      return await runProcess("/usr/bin/env", ["docker"] + arguments)
    }
    let quoted = arguments.map { "'" + $0.replacingOccurrences(of: "'", with: "'\\''") + "'" }.joined(separator: " ")
    return await RealMacSSH.run(device, "PATH=/usr/local/bin:/opt/homebrew/bin:$PATH docker " + quoted)
  }

  /// The container publishing port 548, if Docker is running one.
  static func container(_ device: RealDevice) async -> Result<Container?, RealMacError> {
    let result = await docker(device, ["ps", "-a", "--filter", "publish=548", "--format", "{{.Names}}|{{.Image}}|{{.Status}}"])
    guard result.succeeded else {
      let text = result.message
      if text.contains("command not found") || text.contains("No such file") {
        return .failure(.message("Docker isn’t installed."))
      }
      if text.contains("Cannot connect to the Docker daemon") || text.contains("docker daemon running") {
        return .failure(.message("Docker isn’t running. Open Docker Desktop."))
      }
      return .failure(.message(text))
    }
    let parts = result.output.split(separator: "\n").first?.split(separator: "|").map(String.init) ?? []
    guard parts.count == 3 else { return .success(nil) }
    return .success(Container(name: parts[0], image: parts[1], status: parts[2]))
  }

  /// A volume the server shares, and the folder behind it on the server Mac.
  struct SharedVolume: Equatable, Sendable {
    var name: String
    /// Nil when the volume isn't a folder mounted into the container.
    var folder: String?
  }

  /// The volumes a Netatalk container shares, from its afp.conf, and the
  /// folders on the server Mac they come from, from its mounts. Nil when
  /// Docker can't say (no container on port 548, or it isn't Netatalk).
  static func sharedVolumes(_ device: RealDevice) async -> [SharedVolume]? {
    guard case .success(let found?) = await container(device) else { return nil }
    let mounts = await docker(device, ["inspect", "-f", "{{json .Mounts}}", found.name])
    let config = await docker(device, ["exec", found.name, "cat", "/etc/afp.conf"])
    guard mounts.succeeded, config.succeeded,
      let data = mounts.output.data(using: .utf8),
      let list = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]]
    else { return nil }
    let binds = list.compactMap { mount -> (source: String, destination: String)? in
      guard let source = mount["Source"] as? String, let destination = mount["Destination"] as? String else { return nil }
      return (source, destination)
    }
    return afpVolumes(config.output).map { name, path in
      // The deepest mount holding the path is the one Netatalk reads.
      let mount = binds
        .filter { path == $0.destination || path.hasPrefix($0.destination + "/") }
        .max { $0.destination.count < $1.destination.count }
      return SharedVolume(name: name, folder: mount.map { $0.source + path.dropFirst($0.destination.count) })
    }
  }

  /// Each `[Volume]` section of an afp.conf and its `path`, in order.
  static func afpVolumes(_ config: String) -> [(name: String, path: String)] {
    var volumes: [(name: String, path: String)] = []
    var section: String?
    for rawLine in config.split(separator: "\n") {
      let line = rawLine.trimmingCharacters(in: .whitespaces)
      if line.hasPrefix(";") || line.hasPrefix("#") { continue }
      if line.hasPrefix("["), line.hasSuffix("]") {
        let name = String(line.dropFirst().dropLast())
        // [Global] and [Homes] aren't volumes a Mac can pick by name.
        section = ["Global", "Homes"].contains(name) ? nil : name
        continue
      }
      guard let section else { continue }
      let parts = line.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
      if parts.count == 2, parts[0] == "path" { volumes.append((section, parts[1])) }
    }
    return volumes
  }

  /// Restarts the server. Netatalk refuses to start when its lock file names
  /// a PID that another process got after a container restart, so clear it first.
  static func restart(_ device: RealDevice, container: String) async -> ProcessResult {
    _ = await docker(device, ["exec", container, "rm", "-f", "/var/lock/netatalk", "/run/lock/netatalk"])
    return await docker(device, ["restart", container])
  }

  /// Starts Code Beige's own server on this Mac, sharing `localFolder`.
  static func startLocal(volumeName: String) async -> ProcessResult {
    let base = AppFolders.workspace
    let share = base.appending(path: "appleshare")
    let config = base.appending(path: "appleshare-afp.conf")
    do {
      try FileManager.default.createDirectory(at: share, withIntermediateDirectories: true)
      try afpConfig(volumeName: volumeName).write(to: config, atomically: true, encoding: .utf8)
    } catch {
      return ProcessResult(status: -1, output: "", errors: error.localizedDescription)
    }
    _ = await runProcess("/usr/bin/env", ["docker", "rm", "-f", containerName])
    return await runProcess(
      "/usr/bin/env",
      [
        "docker", "run", "-d", "--name", containerName, "--restart", "unless-stopped", "-p", "548:548",
        "-v", "\(config.path):/etc/afp.conf:ro", "-v", "\(share.path):/shares/codebeige", image,
      ])
  }

  /// Guest access and plain-text passwords, because Mac OS 8 and earlier
  /// can't do anything else. Resource forks come from macOS's extended attributes.
  static func afpConfig(volumeName: String) -> String {
    """
    ; Written by \(AppBrand.name) for Classic Mac clients.
    [Global]
      mimic model = Macintosh
      log file = /dev/stdout
      log level = default:warn
      uam list = uams_clrtxt.so uams_dhx2.so uams_guest.so
      afp listen = 0.0.0.0:548
      guest account = nobody
      ea = sys

    [\(volumeName)]
      path = /shares/codebeige
      guest ok = yes
      ea = sys

    """
  }
}

// MARK: - Copying builds

enum RealMacDeploy {
  /// The newest application a build of this project produced.
  static func builtApplication(in projectDirectory: URL) -> URL? {
    let fileManager = FileManager.default
    let buildDirectories = ((try? fileManager.contentsOfDirectory(at: projectDirectory, includingPropertiesForKeys: nil)) ?? [])
      .filter { $0.lastPathComponent.hasPrefix("build") && !$0.lastPathComponent.contains("preview") }
    let applications = buildDirectories.flatMap { directory in
      ((try? fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [])
        .filter { $0.pathExtension == "APPL" }
    }
    return applications.max { modified($0) < modified($1) }
  }

  /// The newest thing a build of this project produced: its application, or
  /// for an extension or control panel the file of that type, resource fork
  /// and all, that Rez wrote beside the MacBinary copy.
  static func builtProduct(in projectDirectory: URL, product: ProductKind) -> URL? {
    if product == .application { return builtApplication(in: projectDirectory) }
    let fileManager = FileManager.default
    let buildDirectories = ((try? fileManager.contentsOfDirectory(at: projectDirectory, includingPropertiesForKeys: nil)) ?? [])
      .filter { $0.lastPathComponent.hasPrefix("build") && !$0.lastPathComponent.contains("preview") }
    let products = buildDirectories.flatMap { directory in
      ((try? fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [])
        .filter { $0.pathExtension.isEmpty && !$0.lastPathComponent.hasPrefix("%") }
        .filter { (try? ClassicFileForks(contentsOf: $0))?.type == product.fileType }
    }
    return products.max { modified($0) < modified($1) }
  }

  private static func modified(_ url: URL) -> Date {
    (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
  }

  /// Copies the app, keeping its resource fork. SSH Macs get `Name.APPL` and
  /// open it. AppleShare volumes get a plain `Name`, the way Classic Macs name
  /// apps, with its resource fork and Finder info in a Netatalk AppleDouble file
  /// beside it: Netatalk in Docker can't see macOS's extended attributes.
  static func deploy(_ application: URL, to device: RealDevice, log: @Sendable ([String]) async -> Void) async -> Bool {
    let baseName = application.deletingPathExtension().lastPathComponent
    let isAppleShare = device.transport == .appleShare
    let targetName = isAppleShare ? baseName : baseName + ".APPL"
    let staging = FileManager.default.temporaryDirectory.appending(path: "codebeige-deploy-\(UUID().uuidString)")
    let payload = staging.appending(path: "payload")
    defer { try? FileManager.default.removeItem(at: staging) }
    do {
      try FileManager.default.createDirectory(at: payload, withIntermediateDirectories: true)
      if isAppleShare {
        let forks = try NetatalkAppleDouble.contents(of: application, name: baseName)
        // The data fork alone; everything else goes in the AppleDouble file.
        try forks.dataFork.write(to: payload.appending(path: targetName))
        let doubles = payload.appending(path: ".AppleDouble")
        try FileManager.default.createDirectory(at: doubles, withIntermediateDirectories: true)
        try forks.appleDouble.write(to: doubles.appending(path: targetName))
      }
    } catch {
      await log(["Couldn’t prepare \(application.lastPathComponent): \(error.localizedDescription)"])
      return false
    }
    if !isAppleShare {
      let copied = await runProcess("/usr/bin/ditto", [application.path, payload.appending(path: targetName).path])
      guard copied.succeeded else {
        await log(["Couldn’t copy \(application.lastPathComponent): \(copied.message)"])
        return false
      }
    }

    if device.sharesLocally {
      let folder = URL(fileURLWithPath: (device.deployFolder as NSString).expandingTildeInPath)
      try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
      try? FileManager.default.removeItem(at: folder.appending(path: targetName))
      let result = await runProcess("/usr/bin/ditto", [payload.path, folder.path])
      await log([result.succeeded ? "=== Copied \(targetName) to the \(device.volumeName) volume ===" : result.message])
      return result.succeeded
    }

    await log(["--- Packaging \(targetName) with its resource fork ---"])
    let zip = staging.appending(path: "\(baseName).zip")
    let zipped = await runProcess("/usr/bin/ditto", ["-c", "-k", "--sequesterRsrc", payload.path, zip.path])
    guard zipped.succeeded else {
      await log([zipped.message])
      return false
    }
    let remoteZip = "/tmp/codebeige-\(UUID().uuidString.prefix(8)).zip"
    await log(["--- Copying to \(device.hostName) ---"])
    let sent = await runProcess("/usr/bin/scp", await RealMacSSH.options(for: device) + [zip.path, "\(device.host):\(remoteZip)"])
    guard sent.succeeded else {
      await log([RealMacSSH.diagnose(sent, host: device.hostName).message])
      return false
    }
    let folder = remoteShellPath(device.deployFolder)
    let target = remoteShellPath(device.deployFolder + "/" + targetName)
    // ditto merges the archive into the folder, .AppleDouble included. The
    // exit code goes in its own variable: zsh, macOS's login shell, reserves `status`.
    var command = "mkdir -p \(folder) && rm -rf \(target) && ditto -x -k \(remoteZip) \(folder); unpacked=$?; rm -f \(remoteZip); [ $unpacked -eq 0 ]"
    if !isAppleShare { command += " && open \(target)" }
    let unpacked = await RealMacSSH.run(device, command)
    guard unpacked.succeeded else {
      await log([unpacked.message.isEmpty ? "Unpacking on \(device.hostName) failed." : unpacked.message])
      return false
    }
    await log([
      isAppleShare
        ? "=== \(baseName) is on the \(device.volumeName) volume. Open it on the Mac. ==="
        : "=== Opened \(targetName) on \(device.name) ==="
    ])
    return true
  }
}

/// Netatalk's own AppleDouble v2 layout, as it writes in a volume's
/// `.AppleDouble` folder: a 741-byte header of 13 entries, then the resource fork.
enum NetatalkAppleDouble {
  struct Forks {
    var dataFork: Data
    var appleDouble: Data
  }

  enum Failure: LocalizedError {
    case unreadable(String)
    var errorDescription: String? {
      switch self { case .unreadable(let what): "Couldn’t read its \(what)." }
    }
  }

  static func contents(of file: URL, name: String) throws -> Forks {
    let data = try Data(contentsOf: file)
    let resourceFork = extendedAttribute("com.apple.ResourceFork", of: file) ?? Data()
    var finderInfo = extendedAttribute("com.apple.FinderInfo", of: file) ?? Data(count: 32)
    guard finderInfo.count >= 16 else { throw Failure.unreadable("Finder info") }
    finderInfo = finderInfo.prefix(32) + Data(count: max(0, 32 - finderInfo.count))
    return Forks(dataFork: data, appleDouble: make(name: name, finderInfo: finderInfo, resourceFork: resourceFork))
  }

  static func make(name: String, finderInfo: Data, resourceFork: Data, date: Date = Date()) -> Data {
    let headerLength = 741
    var bytes = [UInt8](repeating: 0, count: headerLength)
    func put32(_ value: UInt32, at offset: Int) {
      for index in 0..<4 { bytes[offset + index] = UInt8(truncatingIfNeeded: value >> (24 - 8 * UInt32(index))) }
    }
    put32(0x0005_1607, at: 0)  // AppleDouble magic
    put32(0x0002_0000, at: 4)  // version 2
    bytes[24] = 0
    bytes[25] = 13
    let macName = Array((name.data(using: .macOSRoman) ?? Data(name.utf8)).prefix(31))
    // (id, offset, length) in Netatalk's fixed v2 layout. The private
    // device, inode and volume entries stay zero, so Netatalk treats the
    // file as new and gives it a fresh catalog ID.
    let entries: [(UInt32, Int, Int)] = [
      (2, 741, resourceFork.count),  // resource fork
      (3, 182, macName.count),  // real name
      (4, 437, 0),  // comment
      (8, 637, 16),  // file dates
      (9, 653, 32),  // Finder info
      (11, 705, 8),  // AFP file info
      (13, 693, 0),  // short name
      (14, 689, 4),  // AFP file info
      (15, 685, 4),  // parent directory ID
      (0x8044_4556, 713, 8),  // private: device
      (0x8049_4E4F, 721, 8),  // private: inode
      (0x8053_594E, 729, 8),  // private: volume signature
      (0x8053_567E, 737, 4),  // private: catalog ID
    ]
    for (index, entry) in entries.enumerated() {
      let base = 26 + 12 * index
      put32(entry.0, at: base)
      put32(UInt32(entry.1), at: base + 4)
      put32(UInt32(entry.2), at: base + 8)
    }
    bytes.replaceSubrange(182..<(182 + macName.count), with: macName)
    // Dates are seconds since 2000; backup is "never".
    let seconds = UInt32(bitPattern: Int32(clamping: Int(date.timeIntervalSince(Date(timeIntervalSince1970: 946_684_800)))))
    put32(seconds, at: 637)
    put32(seconds, at: 641)
    put32(0x8000_0000, at: 645)
    put32(seconds, at: 649)
    bytes.replaceSubrange(653..<685, with: [UInt8](finderInfo))
    put32(2, at: 685)  // the volume's root folder
    return Data(bytes) + resourceFork
  }

  private static func extendedAttribute(_ name: String, of file: URL) -> Data? {
    file.withUnsafeFileSystemRepresentation { path -> Data? in
      guard let path else { return nil }
      let size = getxattr(path, name, nil, 0, 0, 0)
      guard size > 0 else { return nil }
      var data = Data(count: size)
      let read = data.withUnsafeMutableBytes { getxattr(path, name, $0.baseAddress, size, 0, 0) }
      return read == size ? data : nil
    }
  }
}

// MARK: - Discovery

/// A Mac on the network with Remote Login turned on.
public struct DiscoveredMac: Equatable, Identifiable, Sendable {
  var name: String
  var hostName: String
  public var id: String { hostName }
}

/// Browses Bonjour for `_ssh._tcp` and resolves each to a host name. Created
/// on the main thread, so NetService calls its delegate there too.
final class SSHServiceBrowser: NSObject, NetServiceBrowserDelegate, NetServiceDelegate, @unchecked Sendable {
  private let browser = NetServiceBrowser()
  private var services: [NetService] = []
  private var found: [String: DiscoveredMac] = [:]
  private let onChange: @Sendable ([DiscoveredMac]) -> Void

  init(onChange: @escaping @Sendable ([DiscoveredMac]) -> Void) {
    self.onChange = onChange
    super.init()
    browser.delegate = self
  }

  func start() { browser.searchForServices(ofType: "_ssh._tcp.", inDomain: "local.") }

  func stop() {
    browser.stop()
    services.forEach { $0.stop() }
    services = []
  }

  /// Streams the Macs found until the consumer stops listening.
  static func stream() -> AsyncStream<[DiscoveredMac]> {
    AsyncStream { continuation in
      Task { @MainActor in
        let browser = SSHServiceBrowser { continuation.yield($0) }
        browser.start()
        continuation.onTermination = { _ in Task { @MainActor in browser.stop() } }
      }
    }
  }

  func netServiceBrowser(_ browser: NetServiceBrowser, didFind service: NetService, moreComing: Bool) {
    services.append(service)
    service.delegate = self
    service.resolve(withTimeout: 5)
  }

  func netServiceBrowser(_ browser: NetServiceBrowser, didRemove service: NetService, moreComing: Bool) {
    found = found.filter { $0.value.name != service.name }
    onChange(Array(found.values).sorted { $0.name < $1.name })
  }

  func netServiceDidResolveAddress(_ sender: NetService) {
    guard var hostName = sender.hostName else { return }
    if hostName.hasSuffix(".") { hostName.removeLast() }
    // Skip this Mac itself.
    if hostName.lowercased() == ProcessInfo.processInfo.hostName.lowercased() { return }
    found[hostName] = DiscoveredMac(name: sender.name, hostName: hostName)
    onChange(Array(found.values).sorted { $0.name < $1.name })
  }
}
