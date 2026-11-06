import CoreGraphics
import Foundation
import Synchronization

/// Reads the screen that Code Beige's BasiliskII build publishes with
/// `--sharedfb <path>`, and sends it mouse and keyboard input: a
/// memory-mapped file holding a 4 KB header (with an input queue from
/// version 2) and the latest frame. No screen recording or accessibility
/// permission is involved.
///
/// The layout mirrors `shared_framebuffer_header` and `shared_input_queue`
/// in macemu's video_sdl2.cpp.
final class SharedFramebuffer {
  private static let headerSize = 4096
  private static let pixelCapacity = 16 * 1024 * 1024

  private let base: UnsafeMutableRawPointer
  private let length: Int

  init?(path: String) {
    let fd = open(path, O_RDWR)
    guard fd >= 0 else { return nil }
    defer { close(fd) }
    let length = Self.headerSize + Self.pixelCapacity
    guard fileSize(path) >= Int64(length),
      let base = mmap(nil, length, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0), base != MAP_FAILED
    else { return nil }
    self.base = base
    self.length = length
    guard magic == "CHFB", version == 1 || version == 2 else {
      munmap(base, length)
      return nil
    }
  }

  deinit {
    munmap(base, length)
  }

  private var magic: String { String(decoding: UnsafeRawBufferPointer(start: base, count: 4), as: UTF8.self) }
  private func word(_ index: Int) -> UInt32 { base.load(fromByteOffset: index * 4, as: UInt32.self) }
  private var version: UInt32 { word(1) }
  /// Odd while the emulator is writing a frame (a seqlock).
  private var sequence: UInt32 { word(10) }

  /// The Mac screen's size in pixels (zero until the first frame).
  var screenSize: (width: Int, height: Int) { (Int(word(2)), Int(word(3))) }

  /// Whether the emulator reads the input queue.
  var acceptsInput: Bool { version >= 2 }

  /// The process that publishes frames; stale files from a quit emulator keep its old pid.
  var ownerPID: Int32 { Int32(bitPattern: word(11)) }
  var frameNumber: UInt64 { base.load(fromByteOffset: 48, as: UInt64.self) }

  /// The latest complete frame, or nil if none is available yet.
  func snapshot() -> CGImage? {
    for _ in 0..<4 {
      let before = sequence
      guard before % 2 == 0 else { continue }
      let width = Int(word(2)), height = Int(word(3)), bytesPerRow = Int(word(4))
      let (red, green, blue) = (word(6), word(7), word(8))
      guard width > 0, height > 0, word(5) == 32, bytesPerRow * height <= Self.pixelCapacity,
        let bitmapInfo = Self.bitmapInfo(red: red, green: green, blue: blue)
      else { return nil }
      let pixels = Data(bytes: base + Self.headerSize, count: bytesPerRow * height)
      guard sequence == before, let provider = CGDataProvider(data: pixels as CFData) else { continue }
      return CGImage(
        width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: bytesPerRow,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: bitmapInfo, provider: provider,
        decode: nil, shouldInterpolate: false, intent: .defaultIntent
      )
    }
    return nil
  }

  // MARK: - Input

  enum InputEvent {
    /// Absolute position in Mac screen pixels.
    case mouseMoved(x: Int, y: Int)
    case mouseDown(button: Int = 0)
    case mouseUp(button: Int = 0)
    /// Mac (ADB) key codes; see `macKeyCode(forHostKeyCode:)`.
    case keyDown(code: Int)
    case keyUp(code: Int)
  }

  private static let inputOffset = 1024
  private static let inputCapacity: UInt32 = 128

  /// Queues events for the emulator, which picks them up on its next event
  /// pass (about 60 times a second). Returns false if the queue is full.
  @discardableResult
  func send(_ events: [InputEvent]) -> Bool {
    guard acceptsInput else { return false }
    let queue = base + Self.inputOffset
    var write = queue.load(as: UInt32.self)
    let read = queue.load(fromByteOffset: 4, as: UInt32.self)
    guard write &- read &+ UInt32(events.count) <= Self.inputCapacity else { return false }
    for event in events {
      let slot = queue + 16 + Int(write % Self.inputCapacity) * 16
      let (type, x, y, code): (UInt32, Int32, Int32, UInt32) =
        switch event {
        case let .mouseMoved(x, y): (1, Int32(x), Int32(y), 0)
        case let .mouseDown(button): (2, 0, 0, UInt32(button))
        case let .mouseUp(button): (3, 0, 0, UInt32(button))
        case let .keyDown(code): (4, 0, 0, UInt32(code))
        case let .keyUp(code): (5, 0, 0, UInt32(code))
        }
      slot.storeBytes(of: type, as: UInt32.self)
      slot.storeBytes(of: x, toByteOffset: 4, as: Int32.self)
      slot.storeBytes(of: y, toByteOffset: 8, as: Int32.self)
      slot.storeBytes(of: code, toByteOffset: 12, as: UInt32.self)
      write &+= 1
    }
    // Publish the events before the index that makes them visible.
    OSMemoryBarrier()
    queue.storeBytes(of: write, as: UInt32.self)
    return true
  }

  /// Core Graphics layout for 32-bit pixels described by little-endian channel masks.
  private static func bitmapInfo(red: UInt32, green: UInt32, blue: UInt32) -> CGBitmapInfo? {
    let layout: (CGBitmapInfo, CGImageAlphaInfo)
    switch (red, green, blue) {
    case (0x00FF_0000, 0x0000_FF00, 0x0000_00FF): layout = (.byteOrder32Little, .noneSkipFirst)  // B G R X
    case (0x0000_FF00, 0x00FF_0000, 0xFF00_0000): layout = (.byteOrder32Big, .noneSkipFirst)  // X R G B
    case (0x0000_00FF, 0x0000_FF00, 0x00FF_0000): layout = (.byteOrder32Big, .noneSkipLast)  // R G B X
    case (0xFF00_0000, 0x00FF_0000, 0x0000_FF00): layout = (.byteOrder32Little, .noneSkipLast)  // X B G R
    default: return nil
    }
    return CGBitmapInfo(rawValue: layout.0.rawValue | layout.1.rawValue)
  }
}

/// The Mac (ADB) key code for a macOS virtual key code. They're the same
/// scheme except for the modifier keys, which ADB numbers differently and
/// doesn't split into left and right, and the arrow keys, which ADB keeps at
/// 0x3B-0x3E (macOS moved them to 0x7B-0x7E; ADB 0x7E-0x7F are the power key).
func macKeyCode(forHostKeyCode code: UInt16) -> Int {
  switch code {
  case 0x36: 0x37  // right Command → Command
  case 0x3B, 0x3E: 0x36  // Control, right Control
  case 0x3C: 0x38  // right Shift → Shift
  case 0x3D: 0x3A  // right Option → Option
  case 0x7B: 0x3B  // Left arrow
  case 0x7C: 0x3C  // Right arrow
  case 0x7D: 0x3D  // Down arrow
  case 0x7E: 0x3E  // Up arrow
  default: Int(code)
  }
}

extension EmulatorMachine {
  /// Where this emulator publishes its screen, next to its prefs file.
  var framebufferPath: String { preferencesFile + ".screen" }
}

/// What an emulator build supports. Older builds refuse to start when given
/// an option they don't know, so check before passing `--sharedfb` or
/// `--hidewindow`. Cached per binary, since this reads the whole executable.
struct EmulatorCapabilities: Sendable {
  /// Publishes its screen and reads input through a shared file (`--sharedfb`).
  var sharedScreen = false
  /// Can keep its own window hidden (`--hidewindow`), so it runs embedded in Code Beige.
  var hiddenWindow = false
  /// Keeps its prefs and PRAM in a folder of its own (`--vmdir`).
  var machineFolder = false

  private static let cache = Mutex<[String: (Date, EmulatorCapabilities)]>([:])

  static func of(_ executable: String) -> EmulatorCapabilities {
    let modified = (try? FileManager.default.attributesOfItem(atPath: executable))?[.modificationDate] as? Date ?? .distantPast
    if let (date, capabilities) = cache.withLock({ $0[executable] }), date == modified { return capabilities }
    var capabilities = EmulatorCapabilities()
    if let data = FileManager.default.contents(atPath: executable) {
      capabilities.sharedScreen = data.range(of: Data("sharedfb".utf8)) != nil
      capabilities.hiddenWindow = capabilities.sharedScreen && data.range(of: Data("hidewindow".utf8)) != nil
      capabilities.machineFolder = data.range(of: Data("--vmdir".utf8)) != nil
    }
    cache.withLock { $0[executable] = (modified, capabilities) }
    return capabilities
  }
}
