import Darwin
import Foundation

/// A classic Mac file, however it reached this Mac: its name, Finder type
/// and creator, and its resource fork.
public struct ClassicFile: Sendable {
  public let name: String
  public let type: String?
  public let creator: String?
  public let resourceFork: ResourceFork

  public init(name: String, type: String?, creator: String?, resourceFork: ResourceFork) {
    self.name = name
    self.type = type
    self.creator = creator
    self.resourceFork = resourceFork
  }
}

/// A file that says it's in a classic format but can't be read.
public struct ClassicFileError: Error, LocalizedError, CustomStringConvertible, Sendable {
  public let message: String

  public init(_ message: String) {
    self.message = message
  }

  public var description: String { message }
  public var errorDescription: String? { message }
}

/// Reads classic Mac files from the forms they take on a modern Mac:
/// MacBinary, AppleSingle, AppleDouble (`._name`, `%name.ad`), BinHex,
/// bare resource forks, and files with a real resource fork.
public enum ClassicFileReader {
  /// The file as a classic file, or nil if it has no resource fork.
  /// Throws only when a file claims a format but is damaged.
  public static func read(_ url: URL) throws -> ClassicFile? {
    let fileName = url.lastPathComponent
    let ext = url.pathExtension.lowercased()
    var isDirectory: ObjCBool = false
    guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), !isDirectory.boolValue else {
      return nil
    }
    let data = try contents(of: url)

    // Explicit containers, recognised by their bytes.
    if AppleSingle.magic(data) != nil {
      return try AppleSingle.read(data, fallbackName: displayName(for: fileName), companionOf: companionTarget(url))
    }
    if ext == "hqx" || BinHex.looksLikeBinHex(data) {
      if let file = try BinHex.read(data) { return file }
      if ext == "hqx" { throw ClassicFileError("“\(fileName)” isn't a valid BinHex file.") }
    }
    if MacBinary.isHeader(data) {
      return try MacBinary.read(data)
    }

    // A real resource fork, perhaps with an AppleDouble companion beside it.
    var finderInfo = nativeFinderInfo(url)
    var nativeError: Error?
    if let fork = nativeResourceFork(url) {
      do {
        let parsed = try parseFork(fork, in: fileName)
        if !parsed.isEmpty {
          return ClassicFile(name: fileName, type: finderInfo.type, creator: finderInfo.creator, resourceFork: parsed)
        }
      } catch {
        // Report it only if nothing else in the file reads.
        nativeError = error
      }
    }
    for companion in companions(of: url) {
      guard let companionData = try? Data(contentsOf: companion), AppleSingle.magic(companionData) != nil else {
        continue
      }
      if let file = try AppleSingle.read(companionData, fallbackName: fileName, companionOf: nil) {
        if finderInfo.type == nil { finderInfo = (file.type, file.creator) }
        return ClassicFile(
          name: displayName(for: fileName), type: finderInfo.type, creator: finderInfo.creator, resourceFork: file.resourceFork)
      }
    }

    // A bare resource fork in the data fork (.rsrc, .dfont, ResEdit-on-Unix exports).
    if ext == "rsrc" {
      guard !data.isEmpty else { return nil }
      let fork = try parseFork(data, in: fileName)
      return ClassicFile(name: displayName(for: fileName), type: finderInfo.type, creator: finderInfo.creator, resourceFork: fork)
    }
    if looksLikeResourceFork(data), let fork = try? ResourceFork(data: data), !fork.isEmpty {
      return ClassicFile(name: fileName, type: finderInfo.type, creator: finderInfo.creator, resourceFork: fork)
    }
    if let nativeError { throw nativeError }
    return nil
  }

  /// A short sentence when the file is a format this reader can't open
  /// (archives and disk images), or nil.
  public static func unsupportedReason(for url: URL) -> String? {
    var name = url.lastPathComponent.lowercased()
    // foo.sit.hqx and foo.sea.bin are still StuffIt archives inside.
    for wrapper in [".hqx", ".bin"] where name.hasSuffix(wrapper) {
      name = String(name.dropLast(wrapper.count))
    }
    let ext = (name as NSString).pathExtension
    if let reason = reason(forExtension: ext) { return reason }
    // Look at the first bytes for archives with the wrong name.
    guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
    defer { try? handle.close() }
    let head = (try? handle.read(upToCount: 1088)) ?? Data()
    return reason(forContents: head)
  }

  static func reason(forExtension ext: String) -> String? {
    switch ext {
    case "sit", "sitx", "sea":
      "StuffIt archives aren't supported yet. Expand it first, then drop the folder."
    case "cpt":
      "Compact Pro archives aren't supported yet. Expand it first, then drop the folder."
    case "zip":
      "Zip archives aren't supported yet. Expand it first, then drop the folder."
    case "dsk", "img", "image", "hfs", "dmg", "toast", "iso", "dc42", "diskcopy":
      "Disk images aren't supported yet."
    default:
      nil
    }
  }

  static func reason(forContents head: Data) -> String? {
    func starts(_ prefix: String) -> Bool { head.starts(with: Array(prefix.utf8)) }
    if starts("SIT!") || starts("StuffIt") {
      return reason(forExtension: "sit")
    }
    if starts("PK\u{03}\u{04}") { return reason(forExtension: "zip") }
    // An HFS ("BD") or HFS+ ("H+", "HX") volume header 1 KB in.
    if head.count >= 1026, [[0x42, 0x44], [0x48, 0x2B], [0x48, 0x58]].contains([head[1024], head[1025]]) {
      return reason(forExtension: "dsk")
    }
    return nil
  }

  /// When a decoded file turns out to be an archive or disk image.
  static func reason(forType type: String?, creator: String?) -> String? {
    switch type {
    case "SIT!", "SITD", "SIT5", "SITX": reason(forExtension: "sit")
    case "PACT": reason(forExtension: "cpt")
    case "dImg", "rohd", "hfsv": reason(forExtension: "dsk")
    default: creator == "SIT!" ? reason(forExtension: "sit") : nil
    }
  }

  // MARK: - Helpers

  static func contents(of url: URL) throws -> Data {
    do {
      return try Data(contentsOf: url, options: .mappedIfSafe)
    } catch {
      throw ClassicFileError("Couldn't read “\(url.lastPathComponent)”: \(error.localizedDescription)")
    }
  }

  static func parseFork(_ data: Data, in fileName: String) throws -> ResourceFork {
    do {
      return try ResourceFork(data: data)
    } catch let error as ResourceForkError {
      throw ClassicFileError("“\(fileName)” has a damaged resource fork: \(error.message)")
    }
  }

  /// The name a container's file goes by: `._Foo` and `%Foo.ad` are Foo.
  static func displayName(for fileName: String) -> String {
    if fileName.hasPrefix("._") { return String(fileName.dropFirst(2)) }
    if fileName.hasPrefix("%"), fileName.lowercased().hasSuffix(".ad") {
      return String(fileName.dropFirst().dropLast(3))
    }
    for ext in [".bin", ".hqx", ".rsrc", ".as", ".ad"] where fileName.lowercased().hasSuffix(ext) {
      return String(fileName.dropLast(ext.count))
    }
    return fileName
  }

  /// For an AppleDouble header (`._Foo`, `%Foo`, `%Foo.ad`), the names of
  /// the file it may describe, most likely first.
  static func companionTargetNames(_ name: String) -> [String] {
    if name.hasPrefix("._") { return [String(name.dropFirst(2))] }
    guard name.hasPrefix("%"), name.count > 1 else { return [] }
    let rest = String(name.dropFirst())
    return rest.lowercased().hasSuffix(".ad") ? [rest, String(rest.dropLast(3))] : [rest]
  }

  /// For an AppleDouble header, the file it belongs to, if it exists.
  static func companionTarget(_ url: URL) -> URL? {
    let folder = url.deletingLastPathComponent()
    return companionTargetNames(url.lastPathComponent).lazy.map { folder.appendingPathComponent($0) }
      .first { FileManager.default.fileExists(atPath: $0.path) }
  }

  /// AppleDouble headers that may hold this file's resource fork:
  /// `._Foo` (macOS), `%Foo` (Netatalk, Retro68) and `%Foo.ad`.
  static func companions(of url: URL) -> [URL] {
    let folder = url.deletingLastPathComponent()
    let name = url.lastPathComponent
    return ["._\(name)", "%\(name)", "%\(name).ad"].map { folder.appendingPathComponent($0) }
      .filter { FileManager.default.fileExists(atPath: $0.path) }
  }

  /// The file's own resource fork. Read as the extended attribute rather
  /// than `..namedfork/rsrc`, which on a compressed file hands back the
  /// compressed data instead.
  static func nativeResourceFork(_ url: URL) -> Data? {
    url.withUnsafeFileSystemRepresentation { path -> Data? in
      guard let path else { return nil }
      let size = getxattr(path, XATTR_RESOURCEFORK_NAME, nil, 0, 0, 0)
      guard size > 0 else { return nil }
      var buffer = [UInt8](repeating: 0, count: size)
      let read = getxattr(path, XATTR_RESOURCEFORK_NAME, &buffer, size, 0, 0)
      guard read > 0 else { return nil }
      return Data(buffer.prefix(read))
    }
  }

  static func nativeFinderInfo(_ url: URL) -> (type: String?, creator: String?) {
    var buffer = [UInt8](repeating: 0, count: 32)
    let length = url.withUnsafeFileSystemRepresentation { path -> Int in
      guard let path else { return -1 }
      return getxattr(path, "com.apple.FinderInfo", &buffer, buffer.count, 0, 0)
    }
    guard length >= 8 else { return (nil, nil) }
    let bytes = Data(buffer)
    return (MacRoman.code(bytes[0..<4]), MacRoman.code(bytes[4..<8]))
  }

  /// Cheap test before trying a full parse of an unlabelled file.
  static func looksLikeResourceFork(_ data: Data) -> Bool {
    guard data.count >= 16 + 30, data.count <= 16 << 20 else { return false }
    let reader = ByteReader(data)
    guard let dataOffset = try? reader.uint32(at: 0), let mapOffset = try? reader.uint32(at: 4),
      let dataLength = try? reader.uint32(at: 8), let mapLength = try? reader.uint32(at: 12)
    else { return false }
    guard dataOffset >= 16, mapLength >= 28 else { return false }
    // Forks are normally exactly as long as their two areas.
    let end = max(UInt64(dataOffset) + UInt64(dataLength), UInt64(mapOffset) + UInt64(mapLength))
    guard end <= UInt64(data.count) else { return false }
    // The map starts with a copy of the header (or zeros).
    guard let copy = try? reader.bytes(Int(mapOffset), 16) else { return false }
    return copy == data.prefix(16) || copy.allSatisfy { $0 == 0 }
  }
}

// MARK: - CRC

/// CRC-16/XMODEM (CCITT polynomial, initial value 0), as MacBinary II
/// and BinHex use.
enum CRC16 {
  static func xmodem<S: Sequence>(_ bytes: S, initial: UInt16 = 0) -> UInt16 where S.Element == UInt8 {
    var crc = initial
    for byte in bytes {
      crc ^= UInt16(byte) << 8
      for _ in 0..<8 {
        crc = crc & 0x8000 != 0 ? crc << 1 ^ 0x1021 : crc << 1
      }
    }
    return crc
  }
}

// MARK: - MacBinary

enum MacBinary {
  /// Whether the first 128 bytes are a MacBinary I, II or III header.
  static func isHeader(_ data: Data) -> Bool {
    guard data.count >= 128 else { return false }
    let h = ByteReader(data.prefix(128))
    guard let header = try? h.bytes(0, 128) else { return false }
    guard header[0] == 0, header[74] == 0, header[82] == 0 else { return false }
    let nameLength = Int(header[1])
    guard (1...63).contains(nameLength) else { return false }
    guard let dataLength = try? h.uint32(at: 83), let rsrcLength = try? h.uint32(at: 87) else { return false }
    guard dataLength <= 0x7FFF_FFFF, rsrcLength <= 0x00FF_FFFF else { return false }
    let storedCRC = (try? h.uint16(at: 124)) ?? 0
    if storedCRC != 0 || header[122] != 0 {
      // MacBinary II and III carry a CRC of the first 124 bytes.
      return CRC16.xmodem(header.prefix(124)) == storedCRC
    }
    // MacBinary I: the tail of the header is unused, and the name is printable.
    guard header[99..<128].allSatisfy({ $0 == 0 }) else { return false }
    return header[2..<(2 + nameLength)].allSatisfy { $0 >= 0x20 }
  }

  static func read(_ data: Data) throws -> ClassicFile? {
    let h = ByteReader(data)
    let header = try h.bytes(0, 128)
    let name = try h.pascalString(at: 1)
    let type = MacRoman.code(header[65..<69])
    let creator = MacRoman.code(header[69..<73])
    let dataLength = Int(try h.uint32(at: 83))
    let rsrcLength = Int(try h.uint32(at: 87))
    let secondaryLength = header[122] >= 129 ? Int(try h.uint16(at: 120)) : 0
    let dataStart = 128 + padded(secondaryLength)
    let rsrcStart = dataStart + padded(dataLength)
    guard rsrcLength > 0 else { return nil }
    guard rsrcStart <= data.count, rsrcLength <= data.count - rsrcStart else {
      throw ClassicFileError("The MacBinary file “\(name)” is cut short.")
    }
    let fork = try ClassicFileReader.parseFork(try h.bytes(rsrcStart, rsrcLength), in: name)
    return ClassicFile(name: name, type: type, creator: creator, resourceFork: fork)
  }

  static func padded(_ length: Int) -> Int { (length + 127) / 128 * 128 }
}

// MARK: - AppleSingle / AppleDouble

enum AppleSingle {
  static let singleMagic: UInt32 = 0x0005_1600
  static let doubleMagic: UInt32 = 0x0005_1607

  static func magic(_ data: Data) -> UInt32? {
    guard data.count >= 26, let magic = try? ByteReader(data.prefix(4)).uint32(at: 0) else { return nil }
    return magic == singleMagic || magic == doubleMagic ? magic : nil
  }

  /// `companionOf` is the file an AppleDouble header belongs to, whose
  /// name wins over the header's own.
  static func read(_ data: Data, fallbackName: String, companionOf target: URL?) throws -> ClassicFile? {
    let r = ByteReader(data)
    let entryCount = Int(try r.uint16(at: 24))
    var name = target.map { ClassicFileReader.displayName(for: $0.lastPathComponent) } ?? fallbackName
    var type: String?
    var creator: String?
    var fork: Data?
    for index in 0..<entryCount {
      let entry = 26 + index * 12
      guard let id = try? r.uint32(at: entry), let offset = try? r.uint32(at: entry + 4),
        let length = try? r.uint32(at: entry + 8)
      else {
        throw ClassicFileError("The AppleDouble file for “\(name)” has a truncated entry list.")
      }
      guard let body = try? r.bytes(Int(offset), Int(length)) else {
        throw ClassicFileError("The AppleDouble file for “\(name)” is cut short.")
      }
      switch id {
      case 2:
        fork = body
      case 3 where target == nil && !body.isEmpty:
        name = MacRoman.string(body)
      case 9 where body.count >= 8:
        type = MacRoman.code(body.prefix(4))
        creator = MacRoman.code(body.dropFirst(4).prefix(4))
      default:
        break
      }
    }
    guard let fork, !fork.isEmpty else { return nil }
    return ClassicFile(
      name: name, type: type, creator: creator, resourceFork: try ClassicFileReader.parseFork(fork, in: name))
  }
}

// MARK: - BinHex 4.0

enum BinHex {
  static let marker = Array("(This file must be converted with BinHex".utf8)
  static let alphabet = Array("!\"#$%&'()*+,-012345689@ABCDEFGHIJKLMNPQRSTUVXYZ[`abcdefhijklmpqr".utf8)

  static func looksLikeBinHex(_ data: Data) -> Bool {
    data.prefix(4096).firstRange(of: marker) != nil
  }

  static func read(_ data: Data) throws -> ClassicFile? {
    guard let encoded = encodedBody(data) else { return nil }
    guard let sixBit = decodeSixBit(encoded) else {
      throw ClassicFileError("The BinHex file has characters BinHex doesn't use.")
    }
    let bytes = ByteReader(Data(expandRuns(sixBit)))
    func corrupt() -> ClassicFileError { ClassicFileError("The BinHex file is damaged or cut short.") }

    guard let nameLength = try? Int(bytes.uint8(at: 0)), (1...63).contains(nameLength) else { throw corrupt() }
    let headerLength = 1 + nameLength + 1 + 4 + 4 + 2 + 4 + 4
    guard let header = try? bytes.bytes(0, headerLength), let storedHeaderCRC = try? bytes.uint16(at: headerLength)
    else { throw corrupt() }
    let name = MacRoman.string(header[1..<(1 + nameLength)])
    let base = 1 + nameLength + 1
    let type = MacRoman.code(header[base..<(base + 4)])
    let creator = MacRoman.code(header[(base + 4)..<(base + 8)])
    let dataLength = Int(try bytes.uint32(at: base + 10))
    let rsrcLength = Int(try bytes.uint32(at: base + 14))
    guard CRC16.xmodem(header) == storedHeaderCRC else {
      throw ClassicFileError("The BinHex file “\(name)” has a damaged header.")
    }
    let rsrcStart = headerLength + 2 + dataLength + 2
    guard rsrcLength > 0 else { return nil }
    guard let fork = try? bytes.bytes(rsrcStart, rsrcLength) else {
      throw ClassicFileError("The BinHex file “\(name)” is cut short.")
    }
    if let storedCRC = try? bytes.uint16(at: rsrcStart + rsrcLength), CRC16.xmodem(fork) != storedCRC {
      throw ClassicFileError("The BinHex file “\(name)” failed its checksum.")
    }
    return ClassicFile(
      name: name, type: type, creator: creator, resourceFork: try ClassicFileReader.parseFork(fork, in: name))
  }

  /// The characters between the opening and closing colons.
  static func encodedBody(_ data: Data) -> [UInt8]? {
    let bytes = [UInt8](data)
    var start = 0
    if let range = data.firstRange(of: marker) {
      start = range.upperBound - data.startIndex
    }
    // The body starts with a colon at the beginning of a line.
    var index = start
    var atLineStart = start == 0
    var open: Int?
    while index < bytes.count {
      let byte = bytes[index]
      if byte == UInt8(ascii: ":"), atLineStart {
        open = index + 1
        break
      }
      atLineStart = byte == 0x0A || byte == 0x0D
      index += 1
    }
    guard let open else { return nil }
    guard let close = bytes[open...].firstIndex(of: UInt8(ascii: ":")) else { return nil }
    return Array(bytes[open..<close])
  }

  static func decodeSixBit(_ encoded: [UInt8]) -> [UInt8]? {
    var table = [Int8](repeating: -1, count: 256)
    for (value, character) in alphabet.enumerated() { table[Int(character)] = Int8(value) }
    var output: [UInt8] = []
    output.reserveCapacity(encoded.count * 3 / 4)
    var accumulator: UInt32 = 0
    var bits = 0
    for character in encoded {
      if character == 0x0A || character == 0x0D || character == 0x20 || character == 0x09 { continue }
      let value = table[Int(character)]
      guard value >= 0 else { return nil }
      accumulator = accumulator << 6 | UInt32(value)
      bits += 6
      if bits >= 8 {
        bits -= 8
        output.append(UInt8(truncatingIfNeeded: accumulator >> UInt32(bits)))
      }
    }
    return output
  }

  /// 0x90 n repeats the previous byte to n copies in all; 0x90 0 is a literal 0x90.
  static func expandRuns(_ input: [UInt8]) -> [UInt8] {
    var output: [UInt8] = []
    output.reserveCapacity(input.count)
    var index = 0
    while index < input.count {
      let byte = input[index]
      if byte == 0x90, index + 1 < input.count {
        let count = Int(input[index + 1])
        index += 2
        if count == 0 {
          output.append(0x90)
        } else if let last = output.last, count > 1 {
          output.append(contentsOf: repeatElement(last, count: count - 1))
        }
        continue
      }
      output.append(byte)
      index += 1
    }
    return output
  }
}
