import Foundation

/// How a Classic SDK project is compiled. Stored in the `.beige` file, so the
/// SDK's CMake reads the same values whether Code Beige, `make` or an agent builds.
/// A nil setting means Code Beige's default; only customized values are written.
public struct BuildSettings: Codable, Equatable, Sendable {
  public enum Configuration: String, Codable, CaseIterable, Sendable {
    case debug, release
  }

  public enum Optimization: String, Codable, CaseIterable, Sendable {
    case disabled = "O0"
    case some = "O1"
    case more = "O2"
    case fastest = "O3"
    case smallest = "Os"

    public var title: String {
      switch self {
      case .disabled: "None"
      case .some: "Some"
      case .more: "More"
      case .fastest: "Fastest"
      case .smallest: "Smallest"
      }
    }

    public var flag: String { "-" + rawValue }
  }

  /// A setting with its own value for Debug and Release builds.
  public struct PerConfiguration<Value: Codable & Equatable & Sendable>: Codable, Equatable, Sendable {
    public var debug: Value?
    public var release: Value?

    public init(debug: Value? = nil, release: Value? = nil) {
      self.debug = debug
      self.release = release
    }

    public subscript(configuration: Configuration) -> Value? {
      get { configuration == .debug ? debug : release }
      set {
        if configuration == .debug { debug = newValue } else { release = newValue }
      }
    }

    var isEmpty: Bool { debug == nil && release == nil }
  }

  public var optimization: PerConfiguration<Optimization>?
  public var cppExceptions: Bool?
  public var cppRuntimeTypes: Bool?
  public var debugLogging: PerConfiguration<Bool>?
  /// Checked by Code Beige after each build; not passed to the compiler.
  public var checkLaunchLimits: Bool?

  public init(
    optimization: PerConfiguration<Optimization>? = nil,
    cppExceptions: Bool? = nil,
    cppRuntimeTypes: Bool? = nil,
    debugLogging: PerConfiguration<Bool>? = nil,
    checkLaunchLimits: Bool? = nil
  ) {
    self.optimization = optimization
    self.cppExceptions = cppExceptions
    self.cppRuntimeTypes = cppRuntimeTypes
    self.debugLogging = debugLogging
    self.checkLaunchLimits = checkLaunchLimits
  }

  public var isEmpty: Bool { self == BuildSettings() }

  // MARK: - Resolved values

  public static let defaultOptimization = PerConfiguration<Optimization>(debug: nil, release: .smallest)

  /// Nil for Debug's default, which leaves CMake's own flags alone.
  public func optimization(for configuration: Configuration) -> Optimization? {
    optimization?[configuration] ?? Self.defaultOptimization[configuration]
  }

  public var resolvedExceptions: Bool { cppExceptions ?? true }
  public var resolvedRuntimeTypes: Bool { cppRuntimeTypes ?? true }
  public func debugLogging(for configuration: Configuration) -> Bool { debugLogging?[configuration] ?? false }
  public var resolvedCheckLaunchLimits: Bool { checkLaunchLimits ?? true }

  /// Drops per-configuration settings left with no values, so the file stays tidy.
  public func normalized() -> BuildSettings {
    var copy = self
    if copy.optimization?.isEmpty == true { copy.optimization = nil }
    if copy.debugLogging?.isEmpty == true { copy.debugLogging = nil }
    return copy
  }
}

// MARK: - Catalog

/// Everything the editor and MCP show about one setting.
public struct BuildSettingInfo: Identifiable, Sendable {
  public enum Key: String, CaseIterable, Sendable {
    case optimization, cppExceptions, cppRuntimeTypes, debugLogging, checkLaunchLimits
  }

  public enum Kind: Sendable {
    /// One of `options`, set per configuration.
    case choicePerConfiguration
    /// Yes or no for every configuration.
    case toggle
    /// Yes or no, set per configuration.
    case togglePerConfiguration
  }

  public let key: Key
  public let title: String
  public let group: String
  public let kind: Kind
  public let summary: String
  /// What changes in the build, for Quick Help.
  public let effect: String

  public var id: Key { key }

  public static let all: [BuildSettingInfo] = [
    BuildSettingInfo(
      key: .optimization, title: "Optimization Level", group: "Optimization", kind: .choicePerConfiguration,
      summary: "How hard the compiler works to make code faster or smaller. On 68K Macs, smaller usually wins: code has to fit in memory beside the app’s heap.",
      effect: "Passes -O0, -O1, -O2, -O3 or -Os for the app and the Classic SDK libraries it links. Debug leaves the level unset by default; Release defaults to Smallest."
    ),
    BuildSettingInfo(
      key: .checkLaunchLimits, title: "Check 68K Launch Limits", group: "Optimization", kind: .toggle,
      summary: "After each 68K build, checks the app against limits that make it hang at launch, like a jump table past 32 KB.",
      effect: "Runs the SDK’s analyze-68k-binary.py after building, and stops Run when it finds a problem."
    ),
    BuildSettingInfo(
      key: .cppExceptions, title: "Enable C++ Exceptions", group: "C++ Language", kind: .toggle,
      summary: "Lets C++ code throw and catch. Turning it off saves the unwind tables, often 100 KB or more, but code that uses try or throw won’t compile.",
      effect: "Passes -fexceptions or -fno-exceptions for the app and the Classic SDK libraries."
    ),
    BuildSettingInfo(
      key: .cppRuntimeTypes, title: "Enable C++ Runtime Types", group: "C++ Language", kind: .toggle,
      summary: "Keeps type information for dynamic_cast and typeid. The Classic SDK doesn’t need it; turning it off makes the app smaller.",
      effect: "Passes -frtti or -fno-rtti for the app and the Classic SDK libraries."
    ),
    BuildSettingInfo(
      key: .debugLogging, title: "Debug Logging", group: "Classic SDK", kind: .togglePerConfiguration,
      summary: "Keeps the SDK’s SerialDebug logging, written to serial_debug.log on the Unix volume in the emulator.",
      effect: "Leaves SERIALDEBUG_DISABLE and RELEASE_BUILD undefined. Logging adds a few KB of global data."
    ),
  ]

  public static func info(_ key: Key) -> BuildSettingInfo { all.first { $0.key == key }! }
}
