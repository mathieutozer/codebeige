import Foundation

// A Mac's disks and folders through Beige Link 12: look around, make
// folders, rename, move, copy, put things in the Trash, read files, and copy
// files between this Mac and that one. Paths are Mac OS's own, full and
// colon-separated: "Macintosh HD:System Folder:Extensions". Nothing is ever
// deleted outright; the Trash is as far as these tools go.

extension MCPServer {
  var deviceFileTools: [MCPTool] {
    let device = Schema.string("The Mac's name or ID from device_info, or \"emulator\" for the \(AppBrand.name) emulator. Defaults to the first \(AppBrand.linkName) device.")
    let paths = Schema.array("Full Mac paths, like \"Macintosh HD:Stuff:ReadMe\".", of: Schema.string("A full path"))
    return [
      MCPTool(
        name: "device_files_list",
        description: "Lists a folder on a Mac through \(AppBrand.linkName) 12, or its disks when path is empty. Each item has its kind, name, size (a folder's: its item count; a disk's: free space), resource fork size, type and creator, modified date, Finder label and flags. Invisible items (Desktop Folder, Trash, the Desktop file) are left out unless asked for; what's on the desktop is in each disk's Desktop Folder.",
        properties: [
          "path": Schema.string("A folder's full path, like \"Macintosh HD:System Folder\", or empty for the disks."),
          "show_invisible": Schema.boolean("Include invisible items."),
          "device": device,
        ],
        projectScoped: false
      ) { arguments in
        let (_, session) = try await Self.linkSession(arguments)
        let path = arguments.string("path") ?? ""
        let items = try await session.list(path)
        let shown = (arguments.bool("show_invisible") ?? false) ? items : items.filter { !$0.isInvisible }
        let formatter = ISO8601DateFormatter()
        formatter.timeZone = .current
        return .json([
          "path": path.isEmpty ? "(disks)" : path,
          "hiddenInvisible": items.count - shown.count,
          "items": shown.map { item -> [String: Any] in
            var entry: [String: Any] = ["kind": item.kind.rawValue, "name": item.name]
            switch item.kind {
            case .disk:
              entry["free"] = formattedSize(Int64(item.size))
              entry["capacity"] = formattedSize(Int64(item.resourceSize))
            case .folder:
              entry["items"] = item.size
            case .file:
              entry["type"] = item.type
              entry["creator"] = item.creator
              entry["dataFork"] = item.size
              entry["resourceFork"] = item.resourceSize
              if item.isAlias { entry["alias"] = true }
            }
            if let modified = item.modified { entry["modified"] = formatter.string(from: modified) }
            if item.label != 0 { entry["label"] = item.label }
            if item.isInvisible { entry["invisible"] = true }
            if !item.attributes.isEmpty { entry["attributes"] = item.attributes }
            return entry
          },
        ])
      },

      MCPTool(
        name: "device_files_new_folder",
        description: "Makes a folder on a Mac through \(AppBrand.linkName) 12. The folder it goes in must exist.",
        properties: ["path": Schema.string("The new folder's full path, like \"Macintosh HD:Archive\"."), "device": device],
        required: ["path"],
        projectScoped: false
      ) { arguments in
        let (_, session) = try await Self.linkSession(arguments)
        let path = try arguments.requireString("path")
        try await session.makeFolder(path)
        return .text("Made \(path).")
      },

      MCPTool(
        name: "device_files_rename",
        description: "Renames a file or folder on a Mac through \(AppBrand.linkName) 12. Names are 1 to 31 characters with no colons. The System Folder and \(AppBrand.linkName)'s own files can't be renamed.",
        properties: [
          "path": Schema.string("The item's full path."), "name": Schema.string("Its new name (just the name, not a path)."), "device": device,
        ],
        required: ["path", "name"],
        projectScoped: false
      ) { arguments in
        let (_, session) = try await Self.linkSession(arguments)
        try await session.rename(try arguments.requireString("path"), to: try arguments.requireString("name"))
        return .text("Renamed.")
      },

      MCPTool(
        name: "device_files_move",
        description: "Moves files or folders into another folder on the same disk, through \(AppBrand.linkName) 12. To another disk, copy and then trash the original. The System Folder and \(AppBrand.linkName)'s own files stay put.",
        properties: ["paths": paths, "to": Schema.string("The folder they go in, as a full path."), "device": device],
        required: ["paths", "to"],
        projectScoped: false
      ) { arguments in
        let (_, session) = try await Self.linkSession(arguments)
        let folder = try arguments.requireString("to")
        return try await Self.eachPath(arguments) { try await session.move($0, into: folder) }
      },

      MCPTool(
        name: "device_files_copy",
        description: "Copies files or whole folders into a folder on any disk of a Mac, through \(AppBrand.linkName) 12, with both forks and their type and creator. Fails rather than replace something of the same name. Big copies take a while on old Macs.",
        properties: ["paths": paths, "to": Schema.string("The folder the copies go in, as a full path."), "device": device],
        required: ["paths", "to"],
        projectScoped: false
      ) { arguments in
        let (_, session) = try await Self.linkSession(arguments)
        let folder = try arguments.requireString("to")
        return try await Self.eachPath(arguments) { try await session.copy($0, into: folder) }
      },

      MCPTool(
        name: "device_files_trash",
        description: "Puts files or folders in their disk's Trash on a Mac, through \(AppBrand.linkName) 12, as dragging them there would. Nothing is deleted: emptying the Trash is left to the Mac's owner. An item whose name the Trash already has gets a number. The System Folder and \(AppBrand.linkName)'s own files can't be trashed.",
        properties: ["paths": paths, "device": device],
        required: ["paths"],
        projectScoped: false
      ) { arguments in
        let (_, session) = try await Self.linkSession(arguments)
        return try await Self.eachPath(arguments) { path in
          let name = try await session.trash(path)
          let original = path.split(separator: ":").last.map(String.init) ?? path
          return name == original ? nil : "in the Trash as \(name)"
        }
      },

      MCPTool(
        name: "device_files_checksum",
        description: "Checks a file fork's byte length and CRC32. Beige Link 20 computes it on the Mac and returns eight bytes; older versions use bounded read-back. Useful for verifying uploads without downloading large assets.",
        properties: ["path": Schema.string("The file's full Classic path."), "resource_fork": Schema.boolean("Checksum the resource fork instead of data."), "device": device],
        required: ["path"],
        projectScoped: false
      ) { arguments in
        let (_, session) = try await Self.linkSession(arguments)
        let value = try await session.checksum(try arguments.requireString("path"), resourceFork: arguments.bool("resource_fork") ?? false)
        let onDevice = await (session.info?.version ?? 0) >= 20
        return .json(["bytes": value.length, "crc32": value.crc32, "onDevice": onDevice])
      },

      MCPTool(
        name: "device_files_read",
        description: "Reads a file on a Mac through \(AppBrand.linkName) 12: text files (type TEXT, or ones that look like text) come back as text, with returns turned into newlines; anything else as a hex dump. Reads up to 32 KB from offset; the reply says the fork's whole length.",
        properties: [
          "path": Schema.string("The file's full path."),
          "resource_fork": Schema.boolean("Read the resource fork instead of the data fork."),
          "offset": Schema.integer("Where to start, in bytes (default 0)."),
          "length": Schema.integer("How much to read, at most 32768 (the default)."),
          "device": device,
        ],
        required: ["path"],
        projectScoped: false
      ) { arguments in
        let (_, session) = try await Self.linkSession(arguments)
        let path = try arguments.requireString("path")
        let offset = max(0, arguments.int("offset") ?? 0)
        let piece = try await session.read(
          path, resourceFork: arguments.bool("resource_fork") ?? false, offset: offset, count: min(32 * 1024, arguments.int("length") ?? 32 * 1024))
        let end = offset + piece.bytes.count
        let header = "\(path): bytes \(offset)–\(end) of \(piece.length)\(end < piece.length ? " (more with offset \(end))" : "")."
        let looksLikeText = !(arguments.bool("resource_fork") ?? false)
          && piece.bytes.prefix(512).allSatisfy { $0 == 9 || $0 == 10 || $0 == 13 || $0 >= 32 }
        if looksLikeText, let text = String(data: piece.bytes, encoding: .macOSRoman) {
          return .text(header + "\n\n" + text.replacingOccurrences(of: "\r", with: "\n"))
        }
        return .text(header + "\n\n" + Self.hexDump(piece.bytes, startingAt: offset))
      },

      MCPTool(
        name: "device_files_download",
        description: "Copies a file from a Mac to this Mac through \(AppBrand.linkName) 12, both forks and its type and creator (as a macOS file with a resource fork). Up to 16 MB.",
        properties: [
          "path": Schema.string("The file's full path on the old Mac."),
          "to": Schema.string("A folder on this Mac to put it in (default ~/Downloads)."),
          "device": device,
        ],
        required: ["path"],
        projectScoped: false
      ) { arguments in
        let (_, session) = try await Self.linkSession(arguments)
        let path = try arguments.requireString("path")
        let parts = path.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
        guard parts.count >= 2, let name = parts.last, !name.isEmpty else { throw MCPError("That's not a file's full path.") }
        let parent = parts.dropLast().joined(separator: ":")
        guard let item = try await session.list(parent).first(where: { $0.name == name && $0.kind == .file }) else {
          throw MCPError("There's no file called \(name) in \(parent).")
        }
        let data = try await session.readAll(path)
        let resource = item.resourceSize > 0 ? try await session.readAll(path, resourceFork: true) : Data()
        let folder = URL(fileURLWithPath: ((arguments.string("to") ?? "~/Downloads") as NSString).expandingTildeInPath)
        let url = MachineFactory.unusedURL(in: folder, name: name.replacingOccurrences(of: "/", with: ":"), pathExtension: "")
        try data.write(to: url)
        if !resource.isEmpty { try resource.write(to: url.appending(path: "..namedfork/rsrc")) }
        var info = Data(item.type.utf8.prefix(4)) + Data(item.creator.utf8.prefix(4))
        info.append(contentsOf: [UInt8(item.finderFlags >> 8), UInt8(item.finderFlags & 0xFF)])
        info.append(Data(repeating: 0, count: 32 - info.count))
        Self.setFinderInfo(info, on: url)
        return .text("Saved \(url.path) (\(data.count) bytes of data, \(resource.count) of resources, \(item.type)/\(item.creator)).")
      },

      MCPTool(
        name: "device_files_upload",
        description: "Copies a file from this Mac into a folder on an old Mac through \(AppBrand.linkName) 12, with its resource fork and Finder type and creator. Fails rather than replace something of the same name there. Files without Finder info get type TEXT / creator ttxt if they end in .txt, and ????/???? otherwise, unless type and creator are given.",
        properties: [
          "file": Schema.string("The file on this Mac."),
          "to": Schema.string("The folder on the old Mac, as a full path."),
          "name": Schema.string("Its name there (default: the file's name, up to 31 characters)."),
          "type": Schema.string("Four-character file type to give it, like TEXT."),
          "creator": Schema.string("Four-character creator to give it, like ttxt."),
          "device": device,
        ],
        required: ["file", "to"],
        projectScoped: false
      ) { arguments in
        let (_, session) = try await Self.linkSession(arguments)
        guard await session.managesFiles else { throw MCPError("This Mac's \(AppBrand.linkName) is too old for that; update it to version 12.") }
        let file = URL(fileURLWithPath: (try arguments.requireString("file") as NSString).expandingTildeInPath)
        var forks = try ClassicFileForks(contentsOf: file)
        if forks.type == "APPL" && forks.creator == "????" {
          // No Finder info: not an app, whatever ClassicFileForks assumes.
          let text = file.pathExtension.lowercased() == "txt"
          forks.type = text ? "TEXT" : "????"
          forks.creator = text ? "ttxt" : "????"
          if text, let string = String(data: forks.data, encoding: .utf8) {
            forks.data = string.replacingOccurrences(of: "\r\n", with: "\r").replacingOccurrences(of: "\n", with: "\r")
              .data(using: .macOSRoman, allowLossyConversion: true) ?? forks.data
          }
        }
        if let type = arguments.string("type"), type.count == 4 { forks.type = type }
        if let creator = arguments.string("creator"), creator.count == 4 { forks.creator = creator }
        let name = String((arguments.string("name") ?? file.lastPathComponent).prefix(31))
        let folder = try arguments.requireString("to")
        try await session.put(name: name, forks: forks, path: folder) { _, _ in }
        return .text("Copied \(name) into \(folder) (\(forks.type)/\(forks.creator)).")
      },
    ]
  }

  /// Runs `action` on each of `paths`, carrying on past failures, and says
  /// what happened to each. The action may return a note for its line.
  static func eachPath(_ arguments: MCPArguments, _ action: (String) async throws -> String?) async throws -> MCPToolResult {
    let paths = (arguments.values["paths"] as? [String]) ?? []
    guard !paths.isEmpty else { throw MCPError("Give at least one path.") }
    var lines: [String] = []
    var failures = 0
    for path in paths {
      do {
        let note = try await action(path)
        lines.append("✓ \(path)\(note.map { " — \($0)" } ?? "")")
      } catch {
        failures += 1
        lines.append("✗ \(path) — \(error.localizedDescription)")
      }
    }
    if failures == paths.count, paths.count == 1 { throw MCPError(lines[0]) }
    return .text(lines.joined(separator: "\n"))
  }

  static func eachPath(_ arguments: MCPArguments, _ action: (String) async throws -> Void) async throws -> MCPToolResult {
    try await eachPath(arguments) { path -> String? in
      try await action(path)
      return nil
    }
  }

  static func hexDump(_ data: Data, startingAt offset: Int) -> String {
    let bytes = [UInt8](data.prefix(4096))
    var lines: [String] = []
    for row in stride(from: 0, to: bytes.count, by: 16) {
      let chunk = bytes[row..<min(row + 16, bytes.count)]
      let hex = chunk.map { String(format: "%02x", $0) }.joined(separator: " ")
      let text = String(chunk.map { $0 >= 32 && $0 < 127 ? Character(UnicodeScalar($0)) : "." })
      lines.append(String(format: "%08x  ", offset + row) + hex.padding(toLength: 48, withPad: " ", startingAt: 0) + " " + text)
    }
    if data.count > bytes.count { lines.append("… \(data.count - bytes.count) more bytes") }
    return lines.joined(separator: "\n")
  }

  static func setFinderInfo(_ info: Data, on url: URL) {
    url.withUnsafeFileSystemRepresentation { path in
      guard let path else { return }
      _ = info.withUnsafeBytes { setxattr(path, "com.apple.FinderInfo", $0.baseAddress, info.count, 0, 0) }
    }
  }
}
