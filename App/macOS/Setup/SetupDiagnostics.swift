import AppKit
import BeigeBrand
import BeigeEnvironment
import Foundation
import OSLog

/// A small persistent UI log, separate from installer logs, survives a workspace reset.
@MainActor
enum SetupDiagnostics {
  static let directory = AppFolders.logs
  private static let logger = Logger(subsystem: "com.tozer.codebeige", category: "WorkspaceSetup")

  static func record(_ event: String, detail: String = "") {
    logger.info("\(event, privacy: .public): \(detail, privacy: .private)")
    do {
      let fm = FileManager.default
      try fm.createDirectory(at: directory, withIntermediateDirectories: true)
      let url = directory.appendingPathComponent("workspace-setup.jsonl")
      if let size = (try? fm.attributesOfItem(atPath: url.path)[.size]) as? NSNumber, size.intValue > 1_048_576 {
        let previous = directory.appendingPathComponent("workspace-setup.previous.jsonl")
        try? fm.removeItem(at: previous)
        try fm.moveItem(at: url, to: previous)
      }
      let data = try JSONSerialization.data(withJSONObject: [
        "time": Date().ISO8601Format(), "event": event, "detail": detail,
        "appVersion": Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "development",
        "os": ProcessInfo.processInfo.operatingSystemVersionString,
      ], options: [.sortedKeys]) + Data([10])
      if !fm.fileExists(atPath: url.path) { fm.createFile(atPath: url.path, contents: nil) }
      let file = try FileHandle(forWritingTo: url)
      defer { try? file.close() }
      try file.seekToEnd(); try file.write(contentsOf: data)
    } catch { logger.error("Could not write setup log: \(error.localizedDescription)") }
  }

  static func export(model: SetupModel) {
    let panel = NSSavePanel()
    panel.nameFieldStringValue = "\(AppBrand.name) Diagnostics \(Date().ISO8601Format().prefix(10)).zip"
    panel.message = "Includes setup reports, paths, versions, and recent logs. No ROM, disk image, or SDK source files are included."
    panel.begin { response in
      guard response == .OK, let destination = panel.url else { return }
      Task { @MainActor in
        model.busy = true
        record("diagnostics-export-start", detail: destination.path)
        do {
          try await SetupIO.exportDiagnostics(root: model.root, uiLogs: directory, details: model.details, to: destination)
          record("diagnostics-export-finished", detail: destination.path)
          NSWorkspace.shared.activateFileViewerSelecting([destination])
        } catch { model.issue = error.localizedDescription; record("diagnostics-export-failed", detail: error.localizedDescription) }
        model.busy = false
      }
    }
  }
}

extension SetupIO {
  static func exportDiagnostics(root: URL, uiLogs: URL, details: String, to destination: URL) async throws {
    try await Task.detached {
      let fm = FileManager.default
      let temporary = fm.temporaryDirectory.appendingPathComponent("CodeBeige-Diagnostics-" + UUID().uuidString)
      try fm.createDirectory(at: temporary, withIntermediateDirectories: true)
      defer { try? fm.removeItem(at: temporary) }
      try details.write(to: temporary.appendingPathComponent("app-diagnostic.txt"), atomically: true, encoding: .utf8)
      var included: [String] = []
      func copyTail(_ source: URL, relative: String) throws {
        let values = try source.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true else { return }
        let handle = try FileHandle(forReadingFrom: source)
        defer { try? handle.close() }
        let size = try handle.seekToEnd()
        let limit: UInt64 = 512 * 1024
        try handle.seek(toOffset: size > limit ? size - limit : 0)
        var data = try handle.readToEnd() ?? Data()
        if size > limit { data = Data("[Earlier output truncated; last 512 KiB follows]\n".utf8) + data }
        let target = temporary.appendingPathComponent(relative)
        try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: target)
        included.append(relative)
      }
      for file in ["report.json", "environment.json", "installation.json", "dependencies.json", "retro68-build.json", "macemu-build.json"] {
        let source = root.appendingPathComponent(file)
        if fm.fileExists(atPath: source.path) { try copyTail(source, relative: file) }
      }
      for (directory, prefix) in [(root.appendingPathComponent("logs"), "installer"), (uiLogs, "app")] {
        guard let enumerator = fm.enumerator(at: directory, includingPropertiesForKeys: [.contentModificationDateKey, .isSymbolicLinkKey], options: [.skipsHiddenFiles]) else { continue }
        func modified(_ url: URL) -> Date {
          (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
        }
        let logs = enumerator.compactMap { $0 as? URL }.filter { ["log", "jsonl"].contains($0.pathExtension) }
          .sorted { modified($0) > modified($1) }
        for source in logs.prefix(40) {
          let relative = source.path.replacingOccurrences(of: directory.path + "/", with: "")
          try copyTail(source, relative: prefix + "/" + relative)
        }
      }
      let notes = "\(AppBrand.name) diagnostics\nCreated: \(Date().ISO8601Format())\nInstallation: \(root.path)\nSystem: \(ProcessInfo.processInfo.operatingSystemVersionString)\nUp to 40 recent logs per category, each capped to its last 512 KiB.\nConfiguration includes local filesystem paths. No disks, ROMs, SDK sources, or shell environment were collected.\n\n" + included.joined(separator: "\n")
      try notes.write(to: temporary.appendingPathComponent("README.txt"), atomically: true, encoding: .utf8)
      let process = Process()
      process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
      process.arguments = ["-c", "-k", "--keepParent", temporary.path, destination.path]
      try process.run(); process.waitUntilExit()
      guard process.terminationStatus == 0 else { throw SetupFailure("Could not create the diagnostics archive (ditto exit \(process.terminationStatus)).") }
    }.value
  }
}
