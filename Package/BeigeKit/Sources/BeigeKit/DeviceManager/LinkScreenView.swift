import AppKit
import SwiftUI

/// A real Mac's screen, live through Beige Link: only the rows that change
/// come over, so it's slow on old Macs but keeps up with most apps. Clicks on
/// it go to the Mac when Control is on.
struct LinkStage: View {
  let device: RealDevice
  let onSetup: () -> Void

  @State private var image: CGImage?
  @State private var status = "Connecting…"
  @State private var failed = false
  @State private var controlling = true
  @State private var frames = 0
  @State private var session: LinkSession?
  @State private var attempt = 0
  @State private var watchedDevice: String?
  /// Frames in black and white: an eighth of the data, for slow links.
  @AppStorage private var blackAndWhite: Bool

  init(device: RealDevice, onSetup: @escaping () -> Void) {
    self.device = device
    self.onSetup = onSetup
    _blackAndWhite = AppStorage(wrappedValue: false, "CodeBeige.linkBlackAndWhite-\(device.id)")
  }
  @State private var keys = LinkKeyForwarder()
  @FocusState private var focused: Bool

  var body: some View {
    ZStack(alignment: .bottom) {
      LinearGradient(colors: [Color(white: 0.96), Color(white: 0.9)], startPoint: .top, endPoint: .bottom)
        .ignoresSafeArea()
      if let image {
        // The whole stage: zoomed in, the screen scrolls edge to edge.
        screen(image)
      } else {
        VStack(spacing: 14) {
          Spacer(minLength: 20)
          VStack(spacing: 12) {
            Image(systemName: failed ? "antenna.radiowaves.left.and.right.slash" : "antenna.radiowaves.left.and.right")
              .font(.system(size: 56, weight: .thin))  // swiftlint:disable:this hardcoded_font
              .foregroundStyle(.secondary)
            Text(failed ? "Can’t reach \(AppBrand.linkName)" : "Connecting to \(device.name)…").font(.title3.weight(.semibold))
            Text(status)
              .foregroundStyle(.secondary)
              .multilineTextAlignment(.center)
              .frame(maxWidth: 420)
            if failed {
              HStack {
                Button("Try Again") { attempt += 1 }
                Button("Setup Checklist", action: onSetup)
              }
            }
          }
          .frame(maxWidth: .infinity, maxHeight: .infinity)
          Spacer(minLength: 70)
        }
        .padding(24)
      }

      // As soon as Code Beige is connected, so black and white can be chosen
      // before a slow first frame arrives.
      if image != nil || session != nil && !failed {
        HStack(spacing: 8) {
          Circle().fill(.green).frame(width: 8, height: 8)
          Text(status).font(.callout).foregroundStyle(.secondary)
          Spacer()
          Toggle("B&W", isOn: $blackAndWhite)
            .toggleStyle(.button)
            .help("Send the screen in black and white: an eighth of the data, for slow links. The Mac's own screen stays in colour.")
          ScreenZoomMenu(deviceID: device.id)
          SaveScreenshotButton(deviceName: device.name) {
            // What's on the stage, unless it came over in black and white.
            if let image, !blackAndWhite { return image }
            guard let session else { throw DeviceError("\(AppBrand.linkName) isn't connected.") }
            return try await session.screenshot(blackAndWhite: false)
          }
          LinkUpdateButton(device: device, compact: true)
          Toggle("Control", isOn: $controlling)
            .toggleStyle(.button)
            .help("Send clicks and typing on the screen to the Mac")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .glassEffect(in: Capsule())
        .padding(18)
      }
    }
    .task(id: "\(device.id)|\(device.host)|\(attempt)|\(blackAndWhite)") { await watch() }
  }

  private func screen(_ image: CGImage) -> some View {
    GeometryReader { geometry in
      let source = CGSize(width: image.width, height: image.height)
      let available = ScreenZoom.inset(geometry.size)
      let fit = ScreenZoom.fitScale(source, in: available)
      let scale = ScreenZoom.scale(zoom: ScreenZoomStore.shared.zoom(for: device.id), fit: fit)
      let size = CGSize(width: source.width * scale, height: source.height * scale)
      let picture = Image(decorative: image, scale: 1)
        .resizable()
        // Whole-number scales keep Classic pixels square and sharp.
        .interpolation(scale < 1 ? .medium : .none)
        .frame(width: size.width, height: size.height)
        .clipShape(RoundedRectangle(cornerRadius: scale > 1 ? 0 : 6))
        .shadow(color: .black.opacity(0.25), radius: 12, y: 4)
        // Press, drag and release go to the Mac as they happen, so menus
        // open and things can be dragged. Older Beige Links get a click.
        .gesture(
          DragGesture(minimumDistance: 0, coordinateSpace: .local)
            .onChanged { value in
              guard controlling, let session else { return }
              focused = true
              keys.press(x: Int(value.location.x / scale), y: Int(value.location.y / scale), on: session)
            }
            .onEnded { value in
              guard controlling, let session else { return }
              keys.release(x: Int(value.location.x / scale), y: Int(value.location.y / scale), on: session)
            }
        )
        .focusable(controlling)
        .focused($focused)
        .focusEffectDisabled()
        .onKeyPress(phases: [.down, .repeat]) { press in
          guard controlling, let session, let key = LinkKeyForwarder.character(for: press) else { return .ignored }
          keys.type(key.text, modifiers: key.modifiers, on: session)
          return .handled
        }
        // Code Beige's Edit menu takes ⌘V, ⌘C and ⌘X before the keys get here:
        // they share this Mac's clipboard with the other.
        .onCommand(#selector(NSText.paste(_:))) {
          guard controlling, let session else { return }
          keys.paste(on: session)
        }
        .onCommand(#selector(NSText.copy(_:))) {
          guard controlling, let session else { return }
          keys.copy(cut: false, on: session)
        }
        .onCommand(#selector(NSText.cut(_:))) {
          guard controlling, let session else { return }
          keys.copy(cut: true, on: session)
        }
      Group {
        if size.width <= available.width, size.height <= available.height {
          picture
            .frame(width: available.width, height: available.height)
            .padding(ScreenZoom.stageInsets)
        } else {
          // Bigger than the stage: it scrolls edge to edge, and two fingers
          // on the trackpad pan around.
          ScrollView([.horizontal, .vertical]) { picture.padding(ScreenZoom.stageInsets) }
            .defaultScrollAnchor(.center)
        }
      }
      .modifier(ScreenZoomControls(zoom: ScreenZoomStore.shared.binding(for: device.id), fit: fit))
    }
  }

  private func watch() async {
    // Switching black and white keeps the last frame up until the next
    // arrives; another Mac starts blank.
    if watchedDevice != device.id {
      image = nil
      session = nil
      watchedDevice = device.id
    }
    failed = false
    frames = 0
    status = "Connecting to \(device.hostName)…"
    do {
      let session = try await LinkSessions.session(for: device)
      self.session = session
      let info = await session.info
      let about = [info?.system, info?.screen].compactMap { $0 }.joined(separator: " · ")
      status = "Waiting for the first frame. A whole screen takes a few seconds on an old Mac."
      // How much of the first frame is in, for slow links.
      let progress = Task { @MainActor in
        while !Task.isCancelled, frames == 0 {
          if let incoming = await session.incomingFrame {
            status = "Receiving the screen: \(incoming.received / 1024) of \(incoming.total / 1024) KB"
          }
          try? await Task.sleep(for: .milliseconds(500))
        }
      }
      defer { progress.cancel() }
      // About four frames a second at most; Beige Link sends nothing while the screen is still.
      for await frame in try await session.screenUpdates(interval: 15, blackAndWhite: blackAndWhite) {
        image = frame
        frames += 1
        status = "\(device.name) · \(about)"
      }
      // An update swaps Beige Link out from under the stream: keep the last
      // frame up and watch again once the new copy answers.
      if LinkUpdates.shared.isUpdating(device.id) {
        status = "Updating \(AppBrand.linkName)…"
        while LinkUpdates.shared.isUpdating(device.id) { try? await Task.sleep(for: .milliseconds(500)) }
        attempt += 1
        return
      }
      status = "\(AppBrand.linkName) disconnected."
      failed = true
      image = nil
    } catch {
      status = error.localizedDescription
      failed = true
      image = nil
    }
  }
}

/// Updates the Mac's Beige Link, and shows how it's going: Update when the
/// Mac is behind this Code Beige, then sending, swapping in, and done or Try
/// Again. Compact, it's the status bar's pill; otherwise the inspector's
/// button. Up to date, the compact form is a quiet icon for forcing an update.
struct LinkUpdateButton: View {
  let device: RealDevice
  var compact = false
  private var updates: LinkUpdates { .shared }

  var body: some View {
    let phase = updates.phase(for: device.id)
    switch phase {
    case .building:
      pill("Building \(AppBrand.linkName)…", symbol: nil, tint: .accentColor, busy: true)
    case .sending(let sent, let total):
      pill("Sending \(sent / 1024) of \(total / 1024) KB", symbol: nil, tint: .accentColor, busy: true)
    case .swapping:
      pill("Starting \(AppBrand.linkName) \(updates.latest.map(String.init) ?? "")…", symbol: nil, tint: .accentColor, busy: true)
    case .updated(let version):
      pill("\(AppBrand.linkName) \(version)", symbol: "checkmark.circle.fill", tint: .green)
    case .failed(let message):
      Button { update() } label: {
        pillLabel("Try Again", symbol: "exclamationmark.circle", tint: .red)
      }
      .buttonStyle(.plain)
      .help(message)
    case nil:
      if updates.isBehind(device) {
        Button { update() } label: {
          pillLabel(compact ? "Update \(AppBrand.linkName)" : "Update", symbol: "arrow.up.circle", tint: .orange)
        }
        .buttonStyle(.plain)
        .help("\(AppBrand.linkName) \(device.linkVersion ?? 0) is on the Mac; this \(AppBrand.name) has \(updates.latest ?? 0).")
      } else if compact {
        Button("Update \(AppBrand.linkName)", systemImage: "arrow.triangle.2.circlepath") { update() }
          .labelStyle(.iconOnly)
          .help("Build \(AppBrand.linkName) from the Classic SDK and swap it in on the Mac")
      }
    }
  }

  private func update() {
    Task { await updates.update(device) }
  }

  private func pill(_ title: String, symbol: String?, tint: Color, busy: Bool = false) -> some View {
    HStack(spacing: 5) {
      if busy { ProgressView().controlSize(.mini) }
      pillLabel(title, symbol: symbol, tint: tint)
    }
  }

  private func pillLabel(_ title: String, symbol: String?, tint: Color) -> some View {
    HStack(spacing: 4) {
      if let symbol { Image(systemName: symbol) }
      Text(title).fontWeight(.semibold)
    }
    .font(.callout)
    .foregroundStyle(tint)
    .padding(.horizontal, 10)
    .padding(.vertical, 3)
    .background(tint.opacity(0.14), in: Capsule())
  }
}

/// Sends clicks and keys to the Mac in the order they happened. Each waits
/// for the one before, since Beige Link answers once its input is in.
@MainActor
final class LinkKeyForwarder {
  private var last: Task<Void, Never>?
  /// Where a press started, while the button is down, and where it was last sent.
  private var pressedAt: (x: Int, y: Int)?
  private var lastSent: (x: Int, y: Int)?

  func click(x: Int, y: Int, on session: LinkSession) {
    enqueue { try? await session.click(x: x, y: y) }
  }

  /// The button down, or the pointer moving with it down.
  func press(x: Int, y: Int, on session: LinkSession) {
    let x = max(0, x), y = max(0, y)
    if pressedAt == nil { pressedAt = (x, y) }
    if let lastSent, lastSent == (x, y) { return }
    lastSent = (x, y)
    let modifiers = Self.heldModifiers()
    enqueue {
      guard await session.takesLiveMouse else { return }
      try? await session.mouse(x: x, y: y, down: true, modifiers: modifiers)
    }
  }

  func release(x: Int, y: Int, on session: LinkSession) {
    let x = max(0, x), y = max(0, y)
    let start = pressedAt ?? (x, y)
    pressedAt = nil
    lastSent = nil
    let modifiers = Self.heldModifiers()
    enqueue {
      if await session.takesLiveMouse {
        try? await session.mouse(x: x, y: y, down: false, modifiers: modifiers)
      } else {
        try? await session.click(x: start.x, y: start.y, modifiers: modifiers)
      }
    }
  }

  /// Event Manager modifiers for the keys held on this Mac's keyboard.
  private static func heldModifiers() -> UInt16 {
    let flags = NSEvent.modifierFlags
    var modifiers: UInt16 = 0
    if flags.contains(.command) { modifiers |= 0x0100 }
    if flags.contains(.shift) { modifiers |= 0x0200 }
    if flags.contains(.option) { modifiers |= 0x0800 }
    if flags.contains(.control) { modifiers |= 0x1000 }
    return modifiers
  }

  func type(_ text: String, modifiers: UInt16, on session: LinkSession) {
    enqueue { try? await session.type(text, modifiers: modifiers) }
  }

  /// What's on this Mac's clipboard, pasted into the app in front there.
  func paste(on session: LinkSession) {
    guard let text = NSPasteboard.general.string(forType: .string), !text.isEmpty else { return }
    enqueue { try? await session.paste(text) }
  }

  /// ⌘C or ⌘X on the Mac, then what it copied onto this Mac's clipboard.
  func copy(cut: Bool, on session: LinkSession) {
    enqueue {
      try? await session.type(cut ? "x" : "c", modifiers: 0x0100)
      guard await session.sharesClipboard else { return }
      // The app copies as it handles the key, a moment after it's posted.
      try? await Task.sleep(for: .milliseconds(300))
      guard let text = try? await session.clipboard(), !text.isEmpty else { return }
      await MainActor.run {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
      }
    }
  }

  private func enqueue(_ work: @escaping @Sendable () async -> Void) {
    let previous = last
    last = Task {
      await previous?.value
      await work()
    }
  }

  /// The Mac character and Event Manager modifiers for a key press. Command
  /// shortcuts Code Beige's own menus claim never get here.
  static func character(for press: KeyPress) -> (text: String, modifiers: UInt16)? {
    var modifiers: UInt16 = 0
    if press.modifiers.contains(.command) { modifiers |= 0x0100 }
    if press.modifiers.contains(.shift) { modifiers |= 0x0200 }
    if press.modifiers.contains(.option) { modifiers |= 0x0800 }
    if press.modifiers.contains(.control) { modifiers |= 0x1000 }
    let named: [KeyEquivalent: String] = [
      .return: "\r", .delete: "\u{08}", .escape: "\u{1B}", .tab: "\t", .space: " ",
      .leftArrow: "\u{1C}", .rightArrow: "\u{1D}", .upArrow: "\u{1E}", .downArrow: "\u{1F}",
    ]
    if let text = named[press.key] { return (text, modifiers) }
    let text = press.modifiers.contains(.command) ? String(press.key.character).lowercased() : press.characters
    return text.isEmpty ? nil : (text, modifiers)
  }
}
