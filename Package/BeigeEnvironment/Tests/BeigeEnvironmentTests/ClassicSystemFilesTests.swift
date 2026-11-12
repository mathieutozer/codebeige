import Foundation
import Testing
@testable import BeigeEnvironment

struct ClassicSystemFilesTests {
  private let folder: URL = {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("ClassicSystemFilesTests-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
  }()

  private func write(_ data: Data, _ name: String) -> URL {
    let url = folder.appendingPathComponent(name)
    try? data.write(to: url)
    return url
  }

  // MARK: ROM

  private func rom(size: Int = 1024 * 1024, version: [UInt8] = [0x06, 0x7C]) -> URL {
    var data = Data(count: size)
    data.replaceSubrange(8..<10, with: version)
    return write(data, "Mac.ROM")
  }

  @Test func a32BitCleanROMIsReady() {
    #expect(MacROM.check(rom()) == .ok("1 MB, 32-bit clean"))
    #expect(MacROM.check(rom(size: 512 * 1024)) == .ok("512 KB, 32-bit clean"))
  }

  @Test func romProblemsSaySoPlainly() {
    guard case .problem(let old) = MacROM.check(rom(version: [0x00, 0x78])) else { Issue.record("accepted a 24-bit ROM"); return }
    #expect(old.contains("isn't 32-bit clean") && old.contains("IIci or later"))
    guard case .problem(let big) = MacROM.check(rom(size: 4 * 1024 * 1024)) else { Issue.record("accepted 4 MB"); return }
    #expect(big.contains("512 KB or 1 MB"))
  }

  // MARK: Disks

  @Test func aDiskWithABlessedSystemFolderStartsUp() {
    let disk = write(HFSImage(name: "Macintosh HD", size: 2 * 1024 * 1024, blessed: true).data, "HD.dsk")
    #expect(ClassicDisk.inspect(disk) == .startup(volume: "Macintosh HD", bytes: HFSImage.volumeBytes(2 * 1024 * 1024)))
  }

  @Test func anInstallerIsFoundAtTheTopOrOneFolderDown() {
    let cd = HFSImage(name: "Mac OS 8.1", size: 2 * 1024 * 1024, blessed: true,
                      entries: [.folder("System Folder", id: 20), .file("Read Me", type: "ttro"), .file("Mac OS Install", type: "APPL")])
    #expect(ClassicDisk.inspect(write(cd.data, "MacOS81.iso")) == .installer(volume: "Mac OS 8.1", medium: .cd))
    let floppy = HFSImage(name: "Install 1", size: 1_474_560, blessed: true,
                          entries: [.folder("System Folder", id: 20), .folder("Installer Folder", id: 21),
                                    .file("Installer", type: "APPL", parent: 21)])
    #expect(ClassicDisk.inspect(write(floppy.data, "Install 1.image")) == .installer(volume: "Install 1", medium: .floppy))
  }

  @Test func aStartupDiskWithAnInstallerDeepInsideIsStillAStartupDisk() {
    let disk = HFSImage(name: "Work", size: 2 * 1024 * 1024, blessed: true,
                        entries: [.folder("Utilities", id: 20), .folder("Old", id: 21, parent: 20),
                                  .file("Installer", type: "APPL", parent: 21), .file("Install Notes", type: "TEXT")])
    #expect(ClassicDisk.inspect(write(disk.data, "Work.dsk")) == .startup(volume: "Work", bytes: HFSImage.volumeBytes(2 * 1024 * 1024)))
  }

  @Test func findsTheVolumeBehindHeadersAndPartitionMapsAsTheEmulatorDoes() {
    let volume = HFSImage(name: "Mac OS 8.1", size: 2 * 1024 * 1024, blessed: true, entries: [.file("Mac OS Install", type: "APPL")]).data
    var map = Data(count: 64 * 512)
    map.replaceSubrange(0..<4, with: [0x45, 0x52, 0x08, 0x00])  // "ER", 2048-byte blocks: a CD
    for (index, (kind, start, count)) in [("Apple_partition_map", 1, 63), ("Apple_HFS", 64, volume.count / 512)].enumerated() {
      var entry = Data(count: 512)
      entry.replaceSubrange(0..<2, with: Array("PM".utf8))
      entry.replaceSubrange(8..<12, with: UInt32(start).bigEndianBytes)
      entry.replaceSubrange(12..<16, with: UInt32(count).bigEndianBytes)
      entry.replaceSubrange(48..<(48 + kind.utf8.count), with: Array(kind.utf8))
      map.replaceSubrange((index + 1) * 512..<(index + 2) * 512, with: entry)
    }
    #expect(ClassicDisk.inspect(write(map + volume, "cd.img")) == .installer(volume: "Mac OS 8.1", medium: .cd))
    let floppy = HFSImage(name: "Disk Tools", size: 1_474_560, blessed: true).data
    #expect(ClassicDisk.inspect(write(Data(count: 84) + floppy, "Disk Tools.image")) == .startup(volume: "Disk Tools", bytes: HFSImage.volumeBytes(1_474_560)))
  }

  @Test func disksThatCantStartUpSaySoPlainly() {
    func problem(_ url: URL) -> String {
      if case .problem(let message) = ClassicDisk.inspect(url) { return message }
      return ""
    }
    #expect(problem(write(HFSImage(name: "Blank", size: 2 * 1024 * 1024).data, "Blank.dsk")).contains("no System Folder"))
    var plus = Data(count: 4096)
    plus.replaceSubrange(1024..<1026, with: Array("H+".utf8))
    #expect(problem(write(plus, "Plus.dsk")).contains("Mac OS Extended"))
    #expect(problem(write(Data("hello".utf8), "notes.txt")).contains("isn't a Mac disk image"))
    let installerOnly = HFSImage(name: "Mac OS 8.1", size: 2 * 1024 * 1024, entries: [.file("Mac OS Install", type: "APPL")])
    #expect(problem(write(installerOnly.data, "data.iso")).contains("doesn't start up"))
  }
}

struct SystemInstallTests {
  @Test func installNowRunsOnlyTheEmulatorPartOfSetup() {
    #expect(SystemInstall.arguments(root: "/Users/me/.codebeige", rom: "/r/PERFORMA.ROM", installer: "/i/Mac OS 8.1.iso", diskSizeMB: 500, replace: false)
      == ["--root", "/Users/me/.codebeige", "--system-only", "--rom", "/r/PERFORMA.ROM", "--installer", "/i/Mac OS 8.1.iso", "--disk-size", "500"])
    #expect(SystemInstall.arguments(root: "/w", rom: "/r", installer: "/i", diskSizeMB: 2048, replace: true).suffix(3)
      == ["--disk-size", "2048", "--replace-machine"])
  }

  @Test func setupsOutputBecomesWhatsHappening() {
    #expect(SystemInstall.progress(for: "macemu…")?.contains("emulator") == true)
    #expect(SystemInstall.progress(for: "system-install…")?.contains("Shut Down") == true)
    #expect(SystemInstall.progress(for: "Your previous machine is kept in /w/machine-20261107-1200") == "Your previous Mac is kept in /w/machine-20261107-1200.")
    #expect(SystemInstall.progress(for: "  Log: /w/logs/x/copy-rom.log") == nil)
  }

  @Test func theAgentsCommandKeepsAnExistingMachine() {
    #expect(SystemInstall.setupArguments(rom: "/r", disk: "/i.toast", isInstaller: true, diskSizeMB: 500, machineExists: false)
      == ["--rom", "/r", "--installer", "/i.toast", "--disk-size", "500"])
    #expect(SystemInstall.setupArguments(rom: "/r", disk: "/hd.dsk", isInstaller: false, diskSizeMB: 500, machineExists: false)
      == ["--rom", "/r", "--disk", "/hd.dsk"])
    // Setup reuses the machine, and refuses inputs other than the ones it was made from: after
    // Install Now the ROM chosen is the machine's own copy, not the file it was copied from.
    #expect(SystemInstall.setupArguments(rom: "/w/machine/rom", disk: "/i.toast", isInstaller: true, diskSizeMB: 500, machineExists: true) == [])
  }

  @Test func theInstallRowFollowsTheMachineAsWellAsTheReport() throws {
    let installed = try #require(SystemInstall.Receipt(Data(#"{"installerName": "Mac OS 7.6.1", "systemInstalled": true}"#.utf8)))
    let pending = try #require(SystemInstall.Receipt(Data(#"{"installerName": "Mac OS 7.6.1", "systemInstalled": false}"#.utf8)))
    #expect(installed.installerName == "Mac OS 7.6.1")
    // Install Now reports to its own log, not report.json: the machine says it's done.
    #expect(SystemInstall.status(reportStep: nil, installing: false, failed: false, receipt: installed) == "passed")
    #expect(SystemInstall.status(reportStep: "failed", installing: false, failed: false, receipt: installed) == "passed")
    #expect(SystemInstall.status(reportStep: nil, installing: true, failed: false, receipt: pending) == "running")
    #expect(SystemInstall.status(reportStep: nil, installing: false, failed: true, receipt: pending) == "failed")
    #expect(SystemInstall.status(reportStep: "running", installing: false, failed: false, receipt: pending) == "running")
    #expect(SystemInstall.status(reportStep: nil, installing: false, failed: false, receipt: pending) == nil)
    #expect(SystemInstall.status(reportStep: nil, installing: false, failed: false, receipt: nil) == nil)
    #expect(SystemInstall.Receipt(Data("not json".utf8)) == nil)
  }
}

extension FixedWidthInteger {
  var bigEndianBytes: [UInt8] { withUnsafeBytes(of: bigEndian, Array.init) }
}

/// A small HFS volume for tests: a master directory block and a catalog of 512-byte leaf
/// nodes holding the root folder, its thread and the given entries (in key order).
struct HFSImage {
  enum Entry {
    case folder(String, id: UInt32, parent: UInt32 = 2)
    case file(String, type: String, parent: UInt32 = 2)
  }
  static let blockSize = 512
  static func volumeBytes(_ size: Int) -> Int64 { Int64((size / 512 - 8) * blockSize) }

  let data: Data

  init(name: String, size: Int, blessed: Bool = false, entries: [Entry] = []) {
    var records: [(parent: UInt32, name: String, body: [UInt8])] = [
      (1, name, [1, 0, 0, 0, 0, 0] + UInt32(2).bigEndianBytes + [UInt8](repeating: 0, count: 60)),
      (2, "", [3, 0] + [UInt8](repeating: 0, count: 8) + UInt32(1).bigEndianBytes + [UInt8(name.utf8.count)]
        + Array(name.utf8) + [UInt8](repeating: 0, count: 31 - name.utf8.count)),
    ]
    for entry in entries {
      switch entry {
      case .folder(let name, let id, let parent):
        records.append((parent, name, [1, 0, 0, 0, 0, 0] + id.bigEndianBytes + [UInt8](repeating: 0, count: 60)))
      case .file(let name, let type, let parent):
        records.append((parent, name, [2, 0, 0, 0] + Array(type.utf8) + Array("test".utf8) + [UInt8](repeating: 0, count: 94)))
      }
    }
    records.sort { ($0.parent, $0.name) < ($1.parent, $1.name) }
    var leaves: [[[UInt8]]] = [[]]
    for record in records {
      var bytes = [UInt8(6 + record.name.utf8.count), 0] + record.parent.bigEndianBytes + [UInt8(record.name.utf8.count)] + Array(record.name.utf8)
      if bytes.count % 2 == 1 { bytes.append(0) }
      bytes += record.body
      let used = 14 + leaves[leaves.count - 1].reduce(0) { $0 + $1.count + 2 }
      if used + bytes.count + 4 > 512 { leaves.append([]) }
      leaves[leaves.count - 1].append(bytes)
    }
    var catalog = [UInt8](repeating: 0, count: 512 * (leaves.count + 1))
    func put(_ bytes: [UInt8], at offset: Int) { catalog.replaceSubrange(offset..<offset + bytes.count, with: bytes) }
    put([0, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 3], at: 0)
    put(UInt16(1).bigEndianBytes + UInt32(1).bigEndianBytes + UInt32(records.count).bigEndianBytes
      + UInt32(1).bigEndianBytes + UInt32(leaves.count).bigEndianBytes + UInt16(512).bigEndianBytes, at: 14)
    for (index, records) in leaves.enumerated() {
      let base = (index + 1) * 512
      let next = UInt32(index + 1 < leaves.count ? index + 2 : 0)
      put(next.bigEndianBytes + UInt32(0).bigEndianBytes + [0xFF, 1] + UInt16(records.count).bigEndianBytes, at: base)
      var offset = 14
      for (number, record) in records.enumerated() {
        put(record, at: base + offset)
        put(UInt16(offset).bigEndianBytes, at: base + 512 - 2 * (number + 1))
        offset += record.count
      }
    }
    let sectors = size / 512
    var image = [UInt8](repeating: 0, count: size)
    var mdb = Array("BD".utf8) + [UInt8](repeating: 0, count: 160)
    func field(_ bytes: [UInt8], _ offset: Int) { mdb.replaceSubrange(offset..<offset + bytes.count, with: bytes) }
    field(UInt16(sectors - 8).bigEndianBytes, 0x12)  // allocation blocks
    field(UInt32(Self.blockSize).bigEndianBytes, 0x14)
    field(UInt16(4).bigEndianBytes, 0x1C)  // first allocation block, in sectors
    field([UInt8(name.utf8.count)] + Array(name.utf8), 0x24)
    if blessed { field(UInt32(20).bigEndianBytes, 0x5C) }
    field(UInt32(catalog.count).bigEndianBytes, 0x92)
    field(UInt16(0).bigEndianBytes + UInt16(catalog.count / Self.blockSize).bigEndianBytes, 0x96)
    image.replaceSubrange(1024..<1024 + mdb.count, with: mdb)
    image.replaceSubrange(4 * 512..<4 * 512 + catalog.count, with: catalog)
    data = Data(image)
  }
}
