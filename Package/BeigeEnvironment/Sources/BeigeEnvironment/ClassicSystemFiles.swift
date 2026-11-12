import Foundation

/// A Macintosh ROM file, checked as setup and the emulator check it: 512 KB or 1 MB, and
/// 32-bit clean (ROM version $067C at offset 8: a IIci, LC, Quadra, Centris or Performa ROM).
public enum MacROM {
  public enum Check: Equatable, Sendable {
    case ok(String)
    case problem(String)
  }

  public static func check(_ url: URL) -> Check {
    guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
      let handle = try? FileHandle(forReadingFrom: url)
    else { return .problem("This file can't be read.") }
    defer { try? handle.close() }
    guard size == 512 * 1024 || size == 1024 * 1024 else {
      let actual = ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .binary)
      return .problem("A Mac ROM is 512 KB or 1 MB, and this file is \(actual).")
    }
    guard (try? handle.seek(toOffset: 8)) != nil, let version = try? handle.read(upToCount: 2), version == Data([0x06, 0x7C])
    else {
      return .problem("This ROM isn't 32-bit clean. The emulator needs one from a IIci or later (LC, Quadra, Centris, Performa).")
    }
    return .ok("\(size == 1024 * 1024 ? "1 MB" : "512 KB"), 32-bit clean")
  }
}

/// A disk image, read the way the pinned BasiliskII reads it: past a DiskCopy or other short
/// header, then into an Apple_HFS partition if there's a partition map (setup/hfs.py does the
/// same). It's a disk that starts up, an installer, or a problem said plainly.
public enum ClassicDisk {
  public enum Medium: Equatable, Sendable { case cd, floppy, disk }

  public enum Kind: Equatable, Sendable {
    /// Has a blessed System Folder: the emulator starts up from it as it is.
    case startup(volume: String, bytes: Int64)
    /// Starts up and has an installer at its top level, or one folder down.
    case installer(volume: String, medium: Medium)
    case problem(String)
  }

  public static func inspect(_ url: URL) -> Kind {
    guard let file = ImageFile(url) else { return .problem("This file can't be read.") }
    defer { file.close() }
    let (offset, partitionedForCD) = file.volumeOffset()
    guard let mdb = file.read(at: offset + 1024, count: 162), mdb.count == 162 else { return notADisk }
    let signature = mdb.u16(0)
    if signature == 0x482B || signature == 0x4858 || (signature == 0x4244 && mdb.u16(0x7C) == 0x482B) {
      return .problem("This disk is Mac OS Extended (HFS+). A 68k Mac can only start up from a standard HFS disk.")
    }
    guard signature == 0x4244 else { return notADisk }
    let name = String(data: mdb.subdata(in: 0x25..<(0x25 + min(Int(mdb[0x24]), 27))), encoding: .macOSRoman) ?? ""
    let bytes = Int64(mdb.u16(0x12)) * Int64(mdb.u32(0x14))
    let blessed = mdb.u32(0x5C) != 0
    if file.hasInstaller(volumeAt: offset, mdb: mdb) {
      guard blessed else {
        return .problem("\(name) has an installer, but it doesn't start up on its own, so the emulator can't run it.")
      }
      let isCD = partitionedForCD || ["iso", "toast", "cdr", "cdrom"].contains(url.pathExtension.lowercased())
      return .installer(volume: name, medium: isCD ? .cd : bytes <= 1_474_560 ? .floppy : .disk)
    }
    return blessed ? .startup(volume: name, bytes: bytes) : .problem("There's no System Folder on this disk, so it won't start up.")
  }

  private static let notADisk = Kind.problem("This isn't a Mac disk image the emulator can read.")
}

private final class ImageFile {
  let handle: FileHandle
  let size: UInt64

  init?(_ url: URL) {
    guard let handle = try? FileHandle(forReadingFrom: url), let size = try? handle.seekToEnd() else { return nil }
    self.handle = handle
    self.size = size
  }

  func close() { try? handle.close() }

  func read(at offset: UInt64, count: Int) -> Data? {
    guard offset < size, (try? handle.seek(toOffset: offset)) != nil else { return nil }
    return try? handle.read(upToCount: count)
  }

  /// BasiliskII's FileDiskLayout, then find_hfs_partition. Also whether a driver descriptor
  /// says 2048-byte blocks, as a CD's does.
  func volumeOffset() -> (UInt64, cd: Bool) {
    let start: UInt64 = size == 419_284 || size == 838_484 ? 84 : size & 0x1FF
    let isCD = read(at: start, count: 4).map { $0.count == 4 && $0.u16(0) == 0x4552 && $0.u16(2) == 2048 } ?? false
    for index in 0..<64 {
      guard let block = read(at: start + UInt64(index) * 512, count: 512), block.count == 512 else { break }
      if block.u16(0) == 0x504D, block.subdata(in: 48..<58) == Data("Apple_HFS\0".utf8) {
        return (start + UInt64(block.u32(8)) * 512, isCD)
      }
    }
    return (start, isCD)
  }

  /// An application whose name has "install" in it, at the volume's top level or in one of
  /// its folders: Installer, Mac OS Install, Install Mac OS. Walks the catalog's leaf nodes
  /// only as far as the top-level folders' contents (records are sorted by parent).
  func hasInstaller(volumeAt offset: UInt64, mdb: Data) -> Bool {
    let blockSize = UInt64(mdb.u32(0x14))
    let firstBlock = UInt64(mdb.u16(0x1C)) * 512
    var catalog = Data()
    for extent in 0..<3 {
      let start = UInt64(mdb.u16(0x96 + extent * 4)), count = UInt64(mdb.u16(0x98 + extent * 4))
      guard count > 0, catalog.count < 16 << 20,
        let bytes = read(at: offset + firstBlock + start * blockSize, count: Int(min(count * blockSize, 16 << 20)))
      else { break }
      catalog.append(bytes)
    }
    guard catalog.count >= 512 else { return false }
    let nodeSize = Int(catalog.u16(32))
    guard nodeSize >= 512, catalog.count % nodeSize == 0 else { return false }
    var node = Int(catalog.u32(24))
    var topFolders: Set<UInt32> = []
    var visited = 0
    while node > 0, (node + 1) * nodeSize <= catalog.count, visited < catalog.count / nodeSize {
      visited += 1
      let base = node * nodeSize
      for index in 0..<Int(catalog.u16(base + 10)) {
        let at = base + Int(catalog.u16(base + nodeSize - 2 * (index + 1)))
        guard at + 7 < base + nodeSize else { return false }
        let parent = catalog.u32(at + 2)
        if parent > 2, parent > (topFolders.max() ?? 0) { return false }
        let nameLength = Int(catalog[at + 6])
        let body = at + ((Int(catalog[at]) + 2) & ~1)
        guard body + 12 <= base + nodeSize, at + 7 + nameLength <= base + nodeSize else { return false }
        if parent == 2, catalog[body] == 1 { topFolders.insert(catalog.u32(body + 6)) }
        if (parent == 2 || topFolders.contains(parent)), catalog[body] == 2,
          catalog.subdata(in: (body + 4)..<(body + 8)) == Data("APPL".utf8),
          let name = String(data: catalog.subdata(in: (at + 7)..<(at + 7 + nameLength)), encoding: .macOSRoman),
          name.localizedCaseInsensitiveContains("install")
        {
          return true
        }
      }
      node = Int(catalog.u32(base))
    }
    return false
  }
}

extension Data {
  fileprivate func u16(_ offset: Int) -> UInt16 {
    UInt16(self[startIndex + offset]) << 8 | UInt16(self[startIndex + offset + 1])
  }
  fileprivate func u32(_ offset: Int) -> UInt32 {
    UInt32(u16(offset)) << 16 | UInt32(u16(offset + 2))
  }
}

/// Workspace Setup's Install Now: setup.py's emulator part on its own, without an agent. It
/// builds or reuses BasiliskII, makes a blank Macintosh HD, opens the emulator on the installer
/// and waits while the person installs the System.
public enum SystemInstall {
  /// What the machine's receipt (machine/inputs.json) says about its System.
  public struct Receipt: Equatable, Sendable {
    public var installerName: String?
    public var systemInstalled: Bool
    public init?(_ data: Data) {
      guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
      installerName = object["installerName"] as? String
      systemInstalled = object["systemInstalled"] as? Bool ?? false
    }
  }

  /// The Install the System row: "passed", "failed" or "running", or nil while it waits. Install
  /// Now reports to its own log and leaves report.json alone, so the machine says when it's done.
  public static func status(reportStep: String?, installing: Bool, failed: Bool, receipt: Receipt?) -> String? {
    if installing { return "running" }
    if failed { return "failed" }
    if receipt?.systemInstalled == true { return "passed" }
    return reportStep
  }

  /// The emulator part of the agent's setup command. A workspace that already has a machine keeps
  /// it: setup reuses it, and refuses inputs other than the files it was made from.
  public static func setupArguments(rom: String, disk: String, isInstaller: Bool, diskSizeMB: Int, machineExists: Bool) -> [String] {
    if machineExists { return [] }
    return ["--rom", rom] + (isInstaller ? ["--installer", disk, "--disk-size", String(diskSizeMB)] : ["--disk", disk])
  }

  public static func arguments(root: String, rom: String, installer: String, diskSizeMB: Int, replace: Bool) -> [String] {
    ["--root", root, "--system-only", "--rom", rom, "--installer", installer, "--disk-size", String(diskSizeMB)]
      + (replace ? ["--replace-machine"] : [])
  }

  /// What a line of setup's output means to the person watching, or nil to keep showing the last.
  public static func progress(for line: String) -> String? {
    let line = line.trimmingCharacters(in: .whitespaces)
    switch line {
    case "dependencies…": return "Checking the developer tools…"
    case "macemu…": return "Getting the emulator ready. Building it the first time takes a few minutes…"
    case "emulator-inputs…": return "Copying the ROM and installer, and making Macintosh HD…"
    case "system-install…":
      return "The emulator is open, starting up from the installer. In it, open the installer, choose Macintosh HD and click Install. When it’s done, choose Shut Down from the Special menu."
    default:
      if line.hasPrefix("PASS:") { return "Done: Macintosh HD starts up with its System." }
      if line.hasPrefix("Your previous machine is kept in ") {
        return "Your previous Mac is kept in " + line.dropFirst("Your previous machine is kept in ".count) + "."
      }
      return nil
    }
  }
}
