import AppKit
import SwiftUI

/// The emulator's screen inside the Devices window, usable with the mouse and
/// keyboard: frames and input go through the shared framebuffer when the
/// emulator supports it, otherwise this falls back to a capture of its window.
///
/// The screen is drawn at a whole-number scale on device-pixel boundaries,
/// so Classic pixels are never resampled: the largest that fits, or the zoom
/// chosen in the status bar (see ScreenZoom), scrolling when it's bigger.
struct EmulatorScreen: View {
  let machine: EmulatorMachine
  let pid: Int32
  let screenHeight: Int?
  @AppStorage private var crtEnabled: Bool
  @AppStorage private var crtLook: String
  @AppStorage private var crtCurve: Bool

  @State private var image: CGImage?
  @State private var framebuffer: SharedFramebuffer?
  @State private var isShared = true
  @State private var isFocused = false
  @Environment(\.displayScale) private var displayScale

  init(machine: EmulatorMachine, pid: Int32, screenHeight: Int?) {
    self.machine = machine
    self.pid = pid
    self.screenHeight = screenHeight
    _crtEnabled = AppStorage(wrappedValue: false, EmulatorDisplayPreferences.crtKey(machineID: machine.id))
    _crtLook = AppStorage(wrappedValue: CRTLook.standard.rawValue, EmulatorDisplayPreferences.lookKey(machineID: machine.id))
    _crtCurve = AppStorage(wrappedValue: false, EmulatorDisplayPreferences.curveKey(machineID: machine.id))
  }

  /// The CRT as drawn: a supporter's look and curve, Standard and flat for everyone else.
  private var crt: CRTSettings {
    CRTSettings.effective(
      enabled: crtEnabled, look: CRTLook(rawValue: crtLook) ?? .standard, curve: crtCurve,
      unlocked: Supporter.shared.unlocksExtras)
  }

  var body: some View {
    GeometryReader { proxy in
      if let image, isShared {
        screen(image, in: proxy.size)
      } else if isShared {
        ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
      } else {
        EmulatorMirror(pid: pid, screenHeight: screenHeight, crt: crt)
      }
    }
    .task(id: pid) { await follow() }
  }

  private func screen(_ image: CGImage, in stage: CGSize) -> some View {
    let width = CGFloat(image.width)
    let height = CGFloat(image.height)
    // Fit and centre within the stage's margins, clear of the status bar.
    let insets = ScreenZoom.stageInsets
    let available = ScreenZoom.inset(stage)
    let fit = max(1, ScreenZoom.fitScale(CGSize(width: width, height: height), in: available))
    let scale = ScreenZoom.scale(zoom: ScreenZoomStore.shared.zoom(for: machine.id), fit: fit)
    let size = CGSize(width: width * scale, height: height * scale)
    // Keep the screen's edges on device pixels so nothing gets resampled.
    let origin = CGPoint(
      x: max(0, ((available.width - size.width) / 2 * displayScale).rounded(.down) / displayScale),
      y: max(0, ((available.height - size.height) / 2 * displayScale).rounded(.down) / displayScale)
    )
    let fits = size.width <= available.width && size.height <= available.height

    let content = ZStack {
      Image(decorative: image, scale: 1)
        .resizable()
        .interpolation(.none)
        .frame(width: size.width, height: size.height)
        .modifier(CRTDisplayEffect(sourceSize: CGSize(width: width, height: height), settings: crt))
      if framebuffer?.acceptsInput == true {
        EmulatorInputView(
          screenSize: CGSize(width: width, height: height),
          curved: crt.curve,
          isFocused: $isFocused,
          send: { framebuffer?.send($0) }
        )
        .frame(width: size.width, height: size.height)
      }
    }
    .overlay {
      RoundedRectangle(cornerRadius: 2)
        .strokeBorder(Color.accentColor.opacity(isFocused ? 0.8 : 0), lineWidth: 2)
        .padding(-3)
    }
    .shadow(color: .black.opacity(0.25), radius: 20, y: 10)

    return Group {
      if fits {
        // Padding rather than offset: offset only moves the drawing, which
        // would leave the input view somewhere else.
        content
          .frame(width: size.width, height: size.height)
          .padding(.leading, insets.leading + origin.x)
          .padding(.top, insets.top + origin.y)
          .frame(width: stage.width, height: stage.height, alignment: .topLeading)
      } else {
        ScrollView([.horizontal, .vertical]) { content.padding(insets) }
          .defaultScrollAnchor(.center)
      }
    }
    .modifier(ScreenZoomControls(zoom: ScreenZoomStore.shared.binding(for: machine.id), fit: fit))
  }

  /// Reads frames while the emulator runs; gives up on sharing (and falls
  /// back to window capture) if the emulator doesn't publish its screen.
  private func follow() async {
    var lastFrame: UInt64 = 0
    let start = ContinuousClock.now
    while !Task.isCancelled {
      if framebuffer?.ownerPID != pid {
        // The emulator creates the file during startup; give it a moment.
        let candidate = SharedFramebuffer(path: machine.framebufferPath)
        framebuffer = candidate?.ownerPID == pid ? candidate : nil
        if framebuffer == nil, ContinuousClock.now - start > .seconds(5) { isShared = false }
      }
      if let framebuffer, framebuffer.frameNumber != lastFrame, let frame = framebuffer.snapshot() {
        lastFrame = framebuffer.frameNumber
        image = frame
        isShared = true
      }
      try? await Task.sleep(for: .milliseconds(framebuffer == nil ? 250 : 16))
    }
  }
}

/// Whether an emulator's screen is showing in one of Code Beige's windows: then
/// a ⌘Q that reaches Code Beige was probably meant for the Mac in the emulator.
@MainActor
public enum EmulatorScreens {
  fileprivate static var showing: Set<ObjectIdentifier> = []

  public static var isShowing: Bool { !showing.isEmpty }
}

/// Turns AppKit mouse and keyboard events over the screen into emulator input.
/// The host pointer hides over the screen, since the Mac draws its own.
private struct EmulatorInputView: NSViewRepresentable {
  let screenSize: CGSize
  /// The tube curves: a point on the screen shows the picture from a little further out.
  let curved: Bool
  @Binding var isFocused: Bool
  let send: ([SharedFramebuffer.InputEvent]) -> Void

  func makeNSView(context: Context) -> InputNSView {
    InputNSView()
  }

  func updateNSView(_ view: InputNSView, context: Context) {
    view.screenSize = screenSize
    view.curved = curved
    view.send = send
    view.onFocusChange = { focused in
      if isFocused != focused { isFocused = focused }
    }
  }

  final class InputNSView: NSView {
    var screenSize = CGSize.zero
    var curved = false
    var send: ([SharedFramebuffer.InputEvent]) -> Void = { _ in }
    var onFocusChange: (Bool) -> Void = { _ in }
    private var heldKeys: Set<Int> = []

    private static let hiddenCursor = NSCursor(image: NSImage(size: NSSize(width: 1, height: 1)), hotSpot: .zero)

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      if window != nil {
        EmulatorScreens.showing.insert(ObjectIdentifier(self))
      } else {
        EmulatorScreens.showing.remove(ObjectIdentifier(self))
      }
    }

    override func updateTrackingAreas() {
      super.updateTrackingAreas()
      trackingAreas.forEach(removeTrackingArea)
      addTrackingArea(
        NSTrackingArea(
          rect: bounds, options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect, .cursorUpdate], owner: self
        )
      )
    }

    override func cursorUpdate(with event: NSEvent) {
      Self.hiddenCursor.set()
    }

    override func becomeFirstResponder() -> Bool {
      onFocusChange(true)
      return true
    }

    override func resignFirstResponder() -> Bool {
      // Let go of anything still held so the Mac doesn't see a stuck key.
      send(heldKeys.map { .keyUp(code: $0) })
      heldKeys.removeAll()
      onFocusChange(false)
      return true
    }

    // MARK: Mouse

    private func moved(_ event: NSEvent) -> SharedFramebuffer.InputEvent {
      let point = convert(event.locationInWindow, from: nil)
      var shown = CGPoint(x: point.x / bounds.width, y: point.y / bounds.height)
      // The pixel drawn under the pointer, wherever the tube's curve put it.
      if curved { shown = CRTCurve.sourcePoint(shown) }
      let x = Int((shown.x * screenSize.width).rounded(.down))
      let y = Int((shown.y * screenSize.height).rounded(.down))
      return .mouseMoved(
        x: min(max(x, 0), Int(screenSize.width) - 1),
        y: min(max(y, 0), Int(screenSize.height) - 1)
      )
    }

    override func mouseMoved(with event: NSEvent) { send([moved(event)]) }
    override func mouseDragged(with event: NSEvent) { send([moved(event)]) }

    override func mouseDown(with event: NSEvent) {
      window?.makeFirstResponder(self)
      send([moved(event), .mouseDown()])
    }

    override func mouseUp(with event: NSEvent) {
      send([moved(event), .mouseUp()])
    }

    // MARK: Keyboard

    // Every key goes to the Mac while the screen has focus, Command shortcuts
    // included; click outside the screen to give the keyboard back to Code Beige.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
      guard window?.firstResponder === self else { return false }
      keyDown(with: event)
      return true
    }

    override func keyDown(with event: NSEvent) {
      guard !event.isARepeat else { return }  // the Mac repeats held keys itself
      let code = macKeyCode(forHostKeyCode: event.keyCode)
      heldKeys.insert(code)
      send([.keyDown(code: code)])
      // Command combinations never deliver a key up to the view.
      if event.modifierFlags.contains(.command) {
        heldKeys.remove(code)
        send([.keyUp(code: code)])
        // ⌘C and ⌘X: what the Mac copied comes back to this Mac.
        if event.keyCode == 0x08 || event.keyCode == 0x07 { takeClipboardFromMac() }
      }
    }

    // MARK: Clipboard

    // Shared through Beige Link in the emulator (version 11 and later);
    // without it, the Mac keeps a clipboard of its own.
    private var sharedChangeCount = -1

    private func shareClipboardWithMac() {
      let pasteboard = NSPasteboard.general
      guard pasteboard.changeCount != sharedChangeCount, let text = pasteboard.string(forType: .string) else { return }
      sharedChangeCount = pasteboard.changeCount
      Task {
        guard let session = await EmulatorLink.session(waitingUpTo: 0), await session.sharesClipboard else { return }
        try? await session.putClipboard(text)
      }
    }

    private func takeClipboardFromMac() {
      Task {
        // The app copies as it handles the key, a moment after it's posted.
        try? await Task.sleep(for: .milliseconds(500))
        guard let session = await EmulatorLink.session(waitingUpTo: 0), await session.sharesClipboard,
          let text = try? await session.clipboard(), !text.isEmpty
        else { return }
        let pasteboard = NSPasteboard.general
        if pasteboard.string(forType: .string) == text { return }
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        sharedChangeCount = pasteboard.changeCount
      }
    }

    override func keyUp(with event: NSEvent) {
      let code = macKeyCode(forHostKeyCode: event.keyCode)
      heldKeys.remove(code)
      send([.keyUp(code: code)])
    }

    override func flagsChanged(with event: NSEvent) {
      let code = macKeyCode(forHostKeyCode: event.keyCode)
      let flag: NSEvent.ModifierFlags? =
        switch event.keyCode {
        case 0x37, 0x36: .command
        case 0x38, 0x3C: .shift
        case 0x3A, 0x3D: .option
        case 0x3B, 0x3E: .control
        case 0x39: .capsLock
        default: nil
        }
      guard let flag else { return }
      if event.modifierFlags.contains(flag) {
        // ⌘ goes down before V: in time to hand the Mac this Mac's clipboard.
        if flag == .command { shareClipboardWithMac() }
        heldKeys.insert(code)
        send([.keyDown(code: code)])
      } else {
        heldKeys.remove(code)
        send([.keyUp(code: code)])
      }
    }
  }
}
