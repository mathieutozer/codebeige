import Foundation

/// The names people see, in one place, so the app can be renamed without hunting for them.
/// Folders are AppFolders, documents DocumentFile. Its own module, so every module that shows
/// text can reach it; BeigeKit re-exports it.
public enum AppBrand {
  /// The app's name in menus, windows, alerts and messages.
  public static let name = "Code Beige"
  /// The classic Mac app that lets the app use a real Mac or an emulator as a run destination
  /// (the Classic SDK's Link).
  public static let linkName = "Beige Link"
  /// The folder Link keeps builds in, beside itself on the old Mac.
  public static let buildsFolderName = "Beige Builds"
  /// The URL scheme for supporter links. Project.swift's CFBundleURLTypes must match it.
  public static let urlScheme = "codebeige"
  /// The supporter key service.
  public static let serviceURL = URL(string: "https://codebeige.mathieutozer.com")!
  /// Where Support sends people: the service starts a Stripe Checkout from there.
  public static var supportURL: URL { serviceURL.appending(path: "support") }
  /// The open-source components the app is built from, credited in the About box.
  public static let acknowledgementsURL = URL(string: "https://github.com/mathieutozer/codebeige/blob/main/THIRD-PARTY.md")!
  /// The key service's Ed25519 public key (32 raw bytes, base64), from scripts/make-keys.ts.
  /// Its private half is a Fly secret; changing this would invalidate every key sold.
  public static let supporterPublicKey = "+mbLHCxtXmszQ2TVOxM5XfQEZM13QT6r0nhA9mvse/0="
}
