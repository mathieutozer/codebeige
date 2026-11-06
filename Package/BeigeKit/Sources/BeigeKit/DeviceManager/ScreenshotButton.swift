import AppKit
import SwiftUI

/// Saves a Mac's screen to the Desktop as a PNG, named like macOS's own
/// screenshots: "Chonky Eink 2026-11-02 at 9.41.22 AM.png". One pixel per
/// Classic pixel, as the Mac has it.
enum DeviceScreenshot {
  static func save(_ image: CGImage, deviceName: String) throws -> URL {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.dateFormat = "yyyy-MM-dd 'at' h.mm.ss a"
    let desktop = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask)[0]
    let safeName = deviceName.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
    var url = desktop.appending(path: "\(safeName) \(formatter.string(from: Date())).png")
    var copy = 2
    while FileManager.default.fileExists(atPath: url.path) {
      url = desktop.appending(path: "\(safeName) \(formatter.string(from: Date())) \(copy).png")
      copy += 1
    }
    guard let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
      throw DeviceError("Couldn't make a PNG of the screen.")
    }
    try png.write(to: url)
    return url
  }
}

/// The stage bar's camera: saves the screen to the Desktop, then shows a
/// tick for a moment.
struct SaveScreenshotButton: View {
  let deviceName: String
  let capture: () async throws -> CGImage

  private enum Phase { case idle, saving, saved(URL), failed(String) }
  @State private var phase = Phase.idle

  var body: some View {
    Button {
      Task { await save() }
    } label: {
      Label("Save Screenshot", systemImage: symbol)
        .labelStyle(.iconOnly)
        .contentTransition(.symbolEffect(.replace))
    }
    .buttonStyle(.borderless)
    .disabled(isSaving)
    .help(help)
  }

  private var isSaving: Bool {
    if case .saving = phase { return true }
    return false
  }

  private var symbol: String {
    switch phase {
    case .idle, .saving: "camera"
    case .saved: "checkmark.circle.fill"
    case .failed: "exclamationmark.triangle"
    }
  }

  private var help: String {
    switch phase {
    case .saved(let url): "Saved to the Desktop as “\(url.lastPathComponent)”"
    case .failed(let message): "Couldn't save the screenshot: \(message)"
    default: "Save a screenshot of \(deviceName) to the Desktop"
    }
  }

  private func save() async {
    phase = .saving
    do {
      let url = try DeviceScreenshot.save(try await capture(), deviceName: deviceName)
      phase = .saved(url)
    } catch {
      phase = .failed(error.localizedDescription)
    }
    try? await Task.sleep(for: .seconds(3))
    phase = .idle
  }
}
