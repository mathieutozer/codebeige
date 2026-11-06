import Foundation

/// What went wrong reading a resource fork.
public struct ResourceForkError: Error, LocalizedError, CustomStringConvertible, Sendable, Equatable {
  public let message: String

  public init(_ message: String) {
    self.message = message
  }

  public var description: String { message }
  public var errorDescription: String? { message }
}

/// A classic Mac resource fork: a header, the resources' data, and a map
/// listing each resource by type and ID.
public struct ResourceFork: Sendable {
  public struct Resource: Sendable, Hashable {
    /// Four characters, MacRoman.
    public let type: String
    public let id: Int16
    public let name: String?
    public let data: Data

    public init(type: String, id: Int16, name: String?, data: Data) {
      self.type = type
      self.id = id
      self.name = name
      self.data = data
    }
  }

  public let resources: [Resource]

  public init(data: Data) throws {
    let bytes = ByteReader(data)
    guard bytes.count >= 16 else { throw ResourceForkError("The resource fork is too short to have a header.") }
    let dataOffset = Int(try bytes.uint32(at: 0))
    let mapOffset = Int(try bytes.uint32(at: 4))
    let dataLength = Int(try bytes.uint32(at: 8))
    let mapLength = Int(try bytes.uint32(at: 12))
    guard dataOffset >= 16, dataOffset <= bytes.count, dataLength <= bytes.count - dataOffset else {
      throw ResourceForkError("The resource fork's data area lies outside the file.")
    }
    guard mapOffset >= 16, mapLength >= 28, mapOffset <= bytes.count, mapLength <= bytes.count - mapOffset else {
      throw ResourceForkError("The resource fork's map lies outside the file.")
    }
    let map = try bytes.slice(mapOffset, mapLength)
    let typeListOffset = Int(try map.uint16(at: 24))
    let nameListOffset = Int(try map.uint16(at: 26))
    guard typeListOffset + 2 <= map.count else { throw ResourceForkError("The resource map's type list is missing.") }
    let typeList = try map.slice(typeListOffset, map.count - typeListOffset)
    let names = nameListOffset <= map.count ? try map.slice(nameListOffset, map.count - nameListOffset) : ByteReader(Data())
    let resourceData = try bytes.slice(dataOffset, dataLength)

    // The count is stored minus one, so an empty map says 0xFFFF.
    let rawTypeCount = try typeList.uint16(at: 0)
    let typeCount = rawTypeCount == 0xFFFF ? 0 : Int(rawTypeCount) + 1
    var resources: [Resource] = []
    for typeIndex in 0..<typeCount {
      let entry = 2 + typeIndex * 8
      let type = try typeList.fourCharCode(at: entry)
      let refCount = Int(try typeList.uint16(at: entry + 4)) + 1
      let refListOffset = Int(try typeList.uint16(at: entry + 6))
      for refIndex in 0..<refCount {
        let ref = refListOffset + refIndex * 12
        guard ref + 12 <= typeList.count else {
          throw ResourceForkError("The resource map's list of '\(type)' resources is cut short.")
        }
        let id = Int16(bitPattern: try typeList.uint16(at: ref))
        let nameOffset = try typeList.uint16(at: ref + 2)
        let attributesAndOffset = try typeList.uint32(at: ref + 4)
        let offset = Int(attributesAndOffset & 0x00FF_FFFF)
        guard offset + 4 <= resourceData.count else {
          throw ResourceForkError("Resource '\(type)' \(id) points outside the resource data.")
        }
        let length = Int(try resourceData.uint32(at: offset))
        guard length <= resourceData.count - offset - 4 else {
          throw ResourceForkError("Resource '\(type)' \(id) runs past the end of the resource data.")
        }
        let body = try resourceData.slice(offset + 4, length).data
        var name: String?
        if nameOffset != 0xFFFF, Int(nameOffset) < names.count {
          name = try? names.pascalString(at: Int(nameOffset))
        }
        resources.append(Resource(type: type, id: id, name: name, data: body))
      }
    }
    self.resources = resources
  }

  public init(resources: [Resource]) {
    self.resources = resources
  }

  public func resource(_ type: String, _ id: Int16) -> Resource? {
    resources.first { $0.type == type && $0.id == id }
  }

  public func resources(ofType type: String) -> [Resource] {
    resources.filter { $0.type == type }
  }

  public var isEmpty: Bool { resources.isEmpty }
}

// MARK: - Reading bytes

/// Big-endian reads that throw rather than trap when out of bounds.
/// Indices are relative to the start of `data`, whatever its own indices are.
struct ByteReader {
  let data: Data

  init(_ data: Data) {
    // Rebase so index 0 is the first byte.
    self.data = data.startIndex == 0 ? data : Data(data)
  }

  var count: Int { data.count }

  func check(_ offset: Int, _ length: Int) throws {
    guard offset >= 0, length >= 0, offset <= data.count, length <= data.count - offset else {
      throw ResourceForkError("Tried to read \(length) bytes at offset \(offset) of a \(data.count)-byte block.")
    }
  }

  func uint8(at offset: Int) throws -> UInt8 {
    try check(offset, 1)
    return data[offset]
  }

  func uint16(at offset: Int) throws -> UInt16 {
    try check(offset, 2)
    return UInt16(data[offset]) << 8 | UInt16(data[offset + 1])
  }

  func int16(at offset: Int) throws -> Int16 {
    Int16(bitPattern: try uint16(at: offset))
  }

  func uint32(at offset: Int) throws -> UInt32 {
    try check(offset, 4)
    return UInt32(data[offset]) << 24 | UInt32(data[offset + 1]) << 16 | UInt32(data[offset + 2]) << 8
      | UInt32(data[offset + 3])
  }

  func slice(_ offset: Int, _ length: Int) throws -> ByteReader {
    try check(offset, length)
    return ByteReader(Data(data[offset..<offset + length]))
  }

  func bytes(_ offset: Int, _ length: Int) throws -> Data {
    try check(offset, length)
    return Data(data[offset..<offset + length])
  }

  func fourCharCode(at offset: Int) throws -> String {
    MacRoman.string(try bytes(offset, 4))
  }

  /// A length byte, then that many MacRoman characters.
  func pascalString(at offset: Int) throws -> String {
    let length = Int(try uint8(at: offset))
    return MacRoman.string(try bytes(offset + 1, length))
  }
}

enum MacRoman {
  static func string(_ bytes: Data) -> String {
    String(data: bytes, encoding: .macOSRoman) ?? String(decoding: bytes, as: UTF8.self)
  }

  /// A four-character code, or nil when it's all zeros (no type set).
  static func code(_ bytes: Data) -> String? {
    guard bytes.count == 4, bytes.contains(where: { $0 != 0 }) else { return nil }
    return string(bytes)
  }
}
