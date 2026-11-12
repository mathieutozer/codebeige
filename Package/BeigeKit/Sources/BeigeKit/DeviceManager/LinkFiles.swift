import Foundation

/// A disk, folder or file on a Mac, from Beige Link's LIST.
public struct LinkItem: Equatable, Sendable {
  public enum Kind: String, Sendable { case disk, folder, file }

  public var kind: Kind
  public var name: String
  /// Files only.
  public var type = ""
  public var creator = ""
  /// A file's data fork, a folder's item count, or a disk's free space.
  public var size = 0
  /// A file's resource fork, or a disk's capacity.
  public var resourceSize = 0
  public var modified: Date?
  public var finderFlags: UInt16 = 0
  /// "locked", and for disks "startup".
  public var attributes: [String] = []

  public var isInvisible: Bool { finderFlags & 0x4000 != 0 }
  public var isAlias: Bool { finderFlags & 0x8000 != 0 }
  /// The Finder label, 0 for none to 7.
  public var label: Int { Int(finderFlags >> 1) & 7 }

  init?(line: Substring) {
    let parts = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
    guard parts.count >= 9 else { return nil }
    switch parts[0] {
    case "V": kind = .disk
    case "D": kind = .folder
    case "F": kind = .file
    default: return nil
    }
    name = parts[1]
    type = parts[2]
    creator = parts[3]
    size = Int(parts[4]) ?? 0
    resourceSize = Int(parts[5]) ?? 0
    modified = UInt64(parts[6]).flatMap { $0 > 0 ? macDate($0) : nil }
    finderFlags = UInt16(parts[7], radix: 16) ?? 0
    attributes = parts[8].split(separator: ",").map(String.init)
  }
}

/// Seconds since 1904 in the Mac's local time, as the File Manager keeps them.
private func macDate(_ seconds: UInt64) -> Date {
  let utc = Double(seconds) - 2_082_844_800
  return Date(timeIntervalSince1970: utc - Double(TimeZone.current.secondsFromGMT()))
}

private func macRoman(_ text: String) -> Data {
  text.data(using: .macOSRoman, allowLossyConversion: true) ?? Data(text.utf8)
}

/// A path, then what follows it: u16 length first, as Beige Link reads two paths.
private func pathPair(_ first: String, _ second: String) -> Data {
  let path = macRoman(first)
  var data = Data()
  data.appendBigEndianShort(UInt16(path.count))
  data.append(path)
  data.append(macRoman(second))
  return data
}

extension Data {
  fileprivate mutating func appendBigEndianShort(_ value: UInt16) {
    append(UInt8(value >> 8))
    append(UInt8(value & 0xFF))
  }
}

// MARK: - Beige Link 12

extension LinkSession {
  var managesFiles: Bool { (info?.version ?? 0) >= 12 }

  private func requireFiles() throws {
    guard managesFiles else {
      throw LinkError.refused("This Mac's \(AppBrand.linkName) is too old to look after its files; update it to version 12.")
    }
  }

  /// A folder's contents, by full path ("Macintosh HD:System Folder"), or
  /// the disks with an empty path.
  func list(_ path: String) async throws -> [LinkItem] {
    try requireFiles()
    let reply = try await request("LIST", macRoman(path))
    if reply.type == "FAIL" { throw LinkError.refused(String(data: reply.payload, encoding: .macOSRoman) ?? "") }
    guard reply.type == "LIST" else { throw LinkError.badReply("LIST") }
    let text = String(data: reply.payload, encoding: .macOSRoman) ?? ""
    return text.split(separator: "\n").compactMap(LinkItem.init(line:))
  }

  func makeFolder(_ path: String) async throws {
    try requireFiles()
    try await command("MKDR", macRoman(path))
  }

  func rename(_ path: String, to name: String) async throws {
    try requireFiles()
    try await command("RNAM", pathPair(path, name))
  }

  /// Moves within one disk.
  func move(_ path: String, into folder: String) async throws {
    try requireFiles()
    try await command("MOVE", pathPair(path, folder))
  }

  /// Copies a file or a whole folder, to any disk. Big ones take a while.
  func copy(_ path: String, into folder: String) async throws {
    try requireFiles()
    try await command("DUPL", pathPair(path, folder), timeout: .seconds(900))
  }

  /// Moves it into its disk's Trash. Returns its name there, which gets a
  /// number if the Trash already held something of that name.
  @discardableResult
  func trash(_ path: String) async throws -> String {
    try requireFiles()
    return try await command("TRSH", macRoman(path))
  }

  /// Part of a fork: its whole length and up to 32 KB from `offset`.
  func read(_ path: String, resourceFork: Bool = false, offset: Int = 0, count: Int = 32 * 1024) async throws
    -> (length: Int, bytes: Data)
  {
    try requireFiles()
    var payload = Data([resourceFork ? 1 : 0])
    let boundedCount = info?.architecture == "PPC" ? count : min(count, 4096)
    for value in [UInt32(clamping: offset), UInt32(clamping: boundedCount)] {
      payload.append(contentsOf: [UInt8(value >> 24), UInt8((value >> 16) & 0xFF), UInt8((value >> 8) & 0xFF), UInt8(value & 0xFF)])
    }
    payload.append(macRoman(path))
    let reply = try await request("READ", payload)
    if reply.type == "FAIL" { throw LinkError.refused(String(data: reply.payload, encoding: .macOSRoman) ?? "") }
    guard reply.type == "BYTE", reply.payload.count >= 4 else { throw LinkError.badReply("READ") }
    let bytes = [UInt8](reply.payload.prefix(4))
    let length = Int(bytes[0]) << 24 | Int(bytes[1]) << 16 | Int(bytes[2]) << 8 | Int(bytes[3])
    return (length, Data(reply.payload.dropFirst(4)))
  }

  /// A whole fork, using small responses on 68k Macs.
  func readAll(_ path: String, resourceFork: Bool = false, limit: Int = 16 * 1024 * 1024) async throws -> Data {
    var data = Data()
    var length = Int.max
    while data.count < length {
      let piece = try await read(path, resourceFork: resourceFork, offset: data.count)
      guard length == Int.max || length == piece.length else { throw LinkError.refused("The file changed while reading it.") }
      length = piece.length
      guard length <= limit else { throw LinkError.refused("It's \(length / 1024) KB, more than \(AppBrand.name) will fetch.") }
      guard piece.bytes.count <= length - data.count else { throw LinkError.badReply("READ length") }
      if piece.bytes.isEmpty {
        guard data.count == length else { throw LinkError.refused("The file ended before its declared length.") }
        break
      }
      data.append(piece.bytes)
    }
    return data
  }
  /// Link 20 computes CRC32 on disk; older versions use bounded read-back.
  func checksum(_ path: String, resourceFork: Bool = false) async throws -> (length: Int, crc32: UInt32) {
    try requireFiles()
    if (info?.version ?? 0) >= 20 {
      let reply = try await request("CSUM", Data([resourceFork ? 1 : 0]) + macRoman(path), timeout: .seconds(120))
      if reply.type == "FAIL" { throw LinkError.refused(String(data: reply.payload, encoding: .macOSRoman) ?? "") }
      guard reply.type == "CSUM", reply.payload.count == 8 else { throw LinkError.badReply("CSUM") }
      let bytes = [UInt8](reply.payload)
      let size = bytes.prefix(4).reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
      let crc = bytes.suffix(4).reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
      return (Int(size), crc)
    }
    let data = try await readAll(path, resourceFork: resourceFork)
    var crc = UInt32.max
    for byte in data {
      crc ^= UInt32(byte)
      for _ in 0..<8 { crc = (crc >> 1) ^ (crc & 1 == 1 ? 0xedb88320 : 0) }
    }
    return (data.count, crc ^ UInt32.max)
  }

}
