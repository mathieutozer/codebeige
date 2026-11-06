import Foundation

/// Where the app keeps things, by the names people see.
public enum AppFolders {
  static var home: URL { FileManager.default.homeDirectoryForCurrentUser }

  /// The workspace's folder name: the toolchain, SDKs, emulator, packages and sample checkouts.
  public static let workspaceName = ".codebeige"
  /// Application Support's and Logs' folder name.
  public static let supportName = "Code Beige"

  /// `~/.codebeige`, hidden.
  public static var workspace: URL { home.appending(path: workspaceName) }
  /// `~/Library/Application Support/Code Beige`: devices, emulators, disks, Link builds.
  public static var support: URL { URL.applicationSupportDirectory.appending(path: supportName) }
  /// `~/Library/Logs/Code Beige`.
  public static var logs: URL { home.appending(path: "Library/Logs/\(supportName)") }
  /// `~/Documents/Code Beige Samples`, where samples open by default.
  public static var samples: URL { home.appending(path: "Documents/\(supportName) Samples") }
}
