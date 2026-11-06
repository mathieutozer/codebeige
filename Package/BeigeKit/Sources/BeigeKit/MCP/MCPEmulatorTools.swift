import AppKit
import ApplicationServices
import BeigeEnvironment
import ComposableArchitecture
import Foundation
@preconcurrency import ScreenCaptureKit

// Sees and drives the emulator. Code Beige's emulator build shares its screen
// and an input queue through a file, which needs no permissions; older
// builds fall back to capturing the emulator window with ScreenCaptureKit and
// posting real mouse and keyboard events. Coordinates are always in the
// screenshot's pixels.

extension MCPServer {
  var emulatorTools: [MCPTool] {
    let screenshotAfter = Schema.boolean("Return a screenshot after the action (default true).")
    return [
      MCPTool(
        name: "emulator_screenshot",
        description: "Captures the emulator's screen (BasiliskII or SheepShaver) as a PNG. Pixel coordinates in this image are what the other emulator_ tools take. With older emulator builds this is a capture of the emulator window, including its macOS title bar.",
        properties: ["wait_ms": Schema.integer("Wait this long first, e.g. for the app to finish launching.")],
        projectScoped: false
      ) { arguments in
        if let wait = arguments.int("wait_ms"), wait > 0 { try await Task.sleep(for: .milliseconds(min(wait, 30_000))) }
        if let screen = SharedEmulator.current() { return try SharedEmulator.screenshot(screen) }
        return try await EmulatorWindow.screenshot()
      },

      MCPTool(
        name: "emulator_click",
        description: "Clicks in the emulator at screenshot pixel coordinates.",
        properties: [
          "x": Schema.integer("X in screenshot pixels."),
          "y": Schema.integer("Y in screenshot pixels."),
          "count": Schema.integer("2 for a double-click (e.g. to open icons in the Finder). Default 1."),
          "screenshot": screenshotAfter,
        ],
        required: ["x", "y"],
        projectScoped: false
      ) { arguments in
        let x = try arguments.requireInt("x"), y = try arguments.requireInt("y")
        if let screen = SharedEmulator.current() {
          try await SharedEmulator.click(screen, x: x, y: y, count: arguments.int("count") ?? 1)
          return try await SharedEmulator.result(screen, withScreenshot: arguments.bool("screenshot") ?? true, "Clicked.")
        }
        let window = try await EmulatorWindow.find()
        try await EmulatorInput.click(
          at: window.point(x: x, y: y),
          count: arguments.int("count") ?? 1,
          in: window
        )
        return try await EmulatorWindow.result(withScreenshot: arguments.bool("screenshot") ?? true, "Clicked.")
      },

      MCPTool(
        name: "emulator_drag",
        description: "Drags with the mouse button held from one point to another (menus, scroll bars, moving windows, selecting text).",
        properties: [
          "from_x": Schema.integer("Start X in screenshot pixels."),
          "from_y": Schema.integer("Start Y."),
          "to_x": Schema.integer("End X."),
          "to_y": Schema.integer("End Y."),
          "screenshot": screenshotAfter,
        ],
        required: ["from_x", "from_y", "to_x", "to_y"],
        projectScoped: false
      ) { arguments in
        if let screen = SharedEmulator.current() {
          try await SharedEmulator.drag(
            screen,
            from: (try arguments.requireInt("from_x"), try arguments.requireInt("from_y")),
            to: (try arguments.requireInt("to_x"), try arguments.requireInt("to_y"))
          )
          return try await SharedEmulator.result(screen, withScreenshot: arguments.bool("screenshot") ?? true, "Dragged.")
        }
        let window = try await EmulatorWindow.find()
        try await EmulatorInput.drag(
          from: window.point(x: try arguments.requireInt("from_x"), y: try arguments.requireInt("from_y")),
          to: window.point(x: try arguments.requireInt("to_x"), y: try arguments.requireInt("to_y")),
          in: window
        )
        return try await EmulatorWindow.result(withScreenshot: arguments.bool("screenshot") ?? true, "Dragged.")
      },

      MCPTool(
        name: "emulator_type",
        description: "Types text into the emulator as key presses (US keyboard layout). Click a text field first.",
        properties: ["text": Schema.string("Text to type. Use \\n for Return."), "screenshot": screenshotAfter],
        required: ["text"],
        projectScoped: false
      ) { arguments in
        if let screen = SharedEmulator.current() {
          try await SharedEmulator.type(screen, try arguments.requireString("text"))
          return try await SharedEmulator.result(screen, withScreenshot: arguments.bool("screenshot") ?? true, "Typed.")
        }
        let window = try await EmulatorWindow.find()
        try await EmulatorInput.type(try arguments.requireString("text"), in: window)
        return try await EmulatorWindow.result(withScreenshot: arguments.bool("screenshot") ?? true, "Typed.")
      },

      MCPTool(
        name: "emulator_key",
        description: "Presses a key with optional modifiers, e.g. key \"q\" with [\"command\"] to quit, \"return\", \"escape\", \"tab\", arrows.",
        properties: [
          "key": Schema.string("A single character, or: return, enter, tab, space, delete, forward_delete, escape, left, right, up, down, home, end, page_up, page_down."),
          "modifiers": Schema.array("Held while pressing.", of: Schema.string("Modifier", enum: ["command", "shift", "option", "control"])),
          "screenshot": screenshotAfter,
        ],
        required: ["key"],
        projectScoped: false
      ) { arguments in
        let modifiers = (arguments.values["modifiers"] as? [String]) ?? []
        if let screen = SharedEmulator.current() {
          try await SharedEmulator.press(screen, try arguments.requireString("key"), modifiers: modifiers)
          return try await SharedEmulator.result(screen, withScreenshot: arguments.bool("screenshot") ?? true, "Pressed.")
        }
        let window = try await EmulatorWindow.find()
        try await EmulatorInput.press(try arguments.requireString("key"), modifiers: modifiers, in: window)
        return try await EmulatorWindow.result(withScreenshot: arguments.bool("screenshot") ?? true, "Pressed.")
      },
    ]
  }
}

// MARK: - Window

struct EmulatorWindow {
  let window: SCWindow

  var frame: CGRect { window.frame }
  var processID: pid_t { window.owningApplication?.processID ?? 0 }
  var appName: String { window.owningApplication?.applicationName ?? "emulator" }

  func point(x: Int, y: Int) throws -> CGPoint {
    guard (0...Int(frame.width)).contains(x), (0...Int(frame.height)).contains(y) else {
      throw MCPError("(\(x), \(y)) is outside the emulator window, which is \(Int(frame.width))×\(Int(frame.height)).")
    }
    return CGPoint(x: frame.minX + CGFloat(x), y: frame.minY + CGFloat(y))
  }

  static var processNames: Set<String> {
    var names: Set<String> = ["BasiliskII", "Basilisk II", "SheepShaver"]
    if let executable = SetupLocations.manifest?.emulator?.executable {
      names.insert(URL(fileURLWithPath: executable).deletingPathExtension().lastPathComponent)
    }
    return names
  }

  static func find() async throws -> EmulatorWindow {
    // Capturing without permission makes macOS ask again on every attempt.
    guard CGPreflightScreenCaptureAccess() else {
      throw MCPError("This emulator runs in its own window, and \(AppBrand.name) needs Screen Recording permission to see it. Start the emulator from \(AppBrand.name)'s Devices window instead (it then shares its screen with no permission needed), or ask the user to allow \(AppBrand.name) in System Settings → Privacy & Security → Screen & System Audio Recording and reopen \(AppBrand.name).")
    }
    let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
    let candidates = content.windows.filter { window in
      guard let app = window.owningApplication else { return false }
      return processNames.contains(app.applicationName) && window.windowLayer == 0 && window.frame.width > 100
    }
    guard let window = candidates.max(by: { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }) else {
      throw MCPError("The emulator isn't running (or its window is hidden or minimized). Use the run tool to build and launch the app in it.")
    }
    return EmulatorWindow(window: window)
  }

  static func screenshot() async throws -> MCPToolResult {
    let emulator = try await find()
    let configuration = SCStreamConfiguration()
    configuration.width = Int(emulator.frame.width)
    configuration.height = Int(emulator.frame.height)
    configuration.showsCursor = false
    configuration.ignoreShadowsSingleWindow = true
    let image = try await SCScreenshotManager.captureImage(
      contentFilter: SCContentFilter(desktopIndependentWindow: emulator.window),
      configuration: configuration
    )
    guard let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
      throw MCPError("Couldn't encode the screenshot.")
    }
    return .image(
      png: png,
      caption: "\(emulator.appName) window, \(image.width)×\(image.height) px. Click coordinates use these pixels."
    )
  }

  /// A screenshot after an input action, unless the caller opted out.
  static func result(withScreenshot: Bool, _ message: String) async throws -> MCPToolResult {
    guard withScreenshot else { return .text(message) }
    try await Task.sleep(for: .milliseconds(400))
    return try await screenshot()
  }

  static func statusDescription() -> [String: Any] {
    let running = NSWorkspace.shared.runningApplications.first { app in
      processNames.contains(app.localizedName ?? "") || processNames.contains(app.executableURL?.lastPathComponent ?? "")
    }
    return [
      "running": running?.localizedName ?? false,
      "screenRecordingPermission": CGPreflightScreenCaptureAccess(),
      "accessibilityPermission": AXIsProcessTrusted(),
    ]
  }
}

// MARK: - Input

enum EmulatorInput {
  static func click(at point: CGPoint, count: Int, in window: EmulatorWindow) async throws {
    try await focus(window)
    post(mouse: .mouseMoved, at: point)
    try await Task.sleep(for: .milliseconds(60))
    for click in 1...max(1, min(count, 3)) {
      post(mouse: .leftMouseDown, at: point, clickCount: click)
      try await Task.sleep(for: .milliseconds(40))
      post(mouse: .leftMouseUp, at: point, clickCount: click)
      try await Task.sleep(for: .milliseconds(80))
    }
  }

  static func drag(from start: CGPoint, to end: CGPoint, in window: EmulatorWindow) async throws {
    try await focus(window)
    post(mouse: .mouseMoved, at: start)
    try await Task.sleep(for: .milliseconds(60))
    post(mouse: .leftMouseDown, at: start)
    let steps = 12
    for step in 1...steps {
      let t = CGFloat(step) / CGFloat(steps)
      try await Task.sleep(for: .milliseconds(25))
      post(mouse: .leftMouseDragged, at: CGPoint(x: start.x + (end.x - start.x) * t, y: start.y + (end.y - start.y) * t))
    }
    try await Task.sleep(for: .milliseconds(80))
    post(mouse: .leftMouseUp, at: end)
  }

  static func type(_ text: String, in window: EmulatorWindow) async throws {
    try await focus(window)
    for character in text {
      guard let (code, shifted) = keyCode(for: character) else {
        throw MCPError("Can't type '\(character)': only US-keyboard characters are supported.")
      }
      try await stroke(code, modifiers: shifted ? ["shift"] : [])
    }
  }

  static func press(_ key: String, modifiers: [String], in window: EmulatorWindow) async throws {
    let (code, shifted) = try keyCode(forKey: key)
    try await focus(window)
    try await stroke(code, modifiers: shifted ? modifiers + ["shift"] : modifiers)
  }

  /// A named key ("return", "left", …) or single character, and whether it needs Shift.
  static func keyCode(forKey key: String) throws -> (CGKeyCode, Bool) {
    let named: [String: CGKeyCode] = [
      "return": 36, "enter": 76, "tab": 48, "space": 49, "delete": 51, "forward_delete": 117, "escape": 53,
      "left": 123, "right": 124, "down": 125, "up": 126, "home": 115, "end": 119, "page_up": 116, "page_down": 121,
    ]
    if let code = named[key.lowercased()] { return (code, false) }
    if key.count == 1, let found = keyCode(for: key.first!) { return found }
    throw MCPError("Unknown key '\(key)'.")
  }

  // MARK: Event posting

  private static func focus(_ window: EmulatorWindow) async throws {
    guard AXIsProcessTrusted() else {
      let prompt = "AXTrustedCheckOptionPrompt"  // kAXTrustedCheckOptionPrompt, which Swift 6 flags as mutable global state
      AXIsProcessTrustedWithOptions([prompt: true] as CFDictionary)
      throw MCPError("\(AppBrand.name) needs Accessibility permission to click and type in the emulator. Ask the user to allow \(AppBrand.name) in System Settings → Privacy & Security → Accessibility, then try again.")
    }
    let app = NSRunningApplication(processIdentifier: window.processID)
    if app?.isActive != true {
      app?.activate()
      try await Task.sleep(for: .milliseconds(250))
    }
  }

  private static func post(mouse type: CGEventType, at point: CGPoint, clickCount: Int = 1) {
    let event = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: point, mouseButton: .left)
    event?.setIntegerValueField(.mouseEventClickState, value: Int64(clickCount))
    event?.post(tap: .cghidEventTap)
  }

  private static let modifierKeys: [String: (code: CGKeyCode, flag: CGEventFlags)] = [
    "command": (55, .maskCommand), "shift": (56, .maskShift), "option": (58, .maskAlternate), "control": (59, .maskControl),
  ]

  /// Presses `code` with `modifiers` held, as separate key events so emulators
  /// that track modifier keys (rather than event flags) see them too.
  private static func stroke(_ code: CGKeyCode, modifiers: [String]) async throws {
    let held = modifiers.compactMap { modifierKeys[$0.lowercased()] }
    var flags: CGEventFlags = []
    for modifier in held {
      flags.insert(modifier.flag)
      postKey(modifier.code, down: true, flags: flags)
    }
    postKey(code, down: true, flags: flags)
    try await Task.sleep(for: .milliseconds(30))
    postKey(code, down: false, flags: flags)
    for modifier in held.reversed() {
      flags.remove(modifier.flag)
      postKey(modifier.code, down: false, flags: flags)
    }
    try await Task.sleep(for: .milliseconds(30))
  }

  private static func postKey(_ code: CGKeyCode, down: Bool, flags: CGEventFlags) {
    let event = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down)
    event?.flags = flags
    event?.post(tap: .cghidEventTap)
  }

  /// US ANSI virtual key code for a character, and whether it needs Shift.
  static func keyCode(for character: Character) -> (CGKeyCode, Bool)? {
    let plain: [Character: CGKeyCode] = [
      "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9, "b": 11, "q": 12, "w": 13,
      "e": 14, "r": 15, "y": 16, "t": 17, "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23, "=": 24, "9": 25,
      "7": 26, "-": 27, "8": 28, "0": 29, "]": 30, "o": 31, "u": 32, "[": 33, "i": 34, "p": 35, "l": 37, "j": 38,
      "'": 39, "k": 40, ";": 41, "\\": 42, ",": 43, "/": 44, "n": 45, "m": 46, ".": 47, "`": 50, " ": 49,
      "\n": 36, "\t": 48,
    ]
    let shifted: [Character: Character] = [
      "!": "1", "@": "2", "#": "3", "$": "4", "%": "5", "^": "6", "&": "7", "*": "8", "(": "9", ")": "0",
      "_": "-", "+": "=", "{": "[", "}": "]", "|": "\\", ":": ";", "\"": "'", "<": ",", ">": ".", "?": "/", "~": "`",
    ]
    if let code = plain[character] { return (code, false) }
    if let base = shifted[character], let code = plain[base] { return (code, true) }
    if character.isUppercase, let lower = character.lowercased().first, let code = plain[lower] { return (code, true) }
    return nil
  }
}

// MARK: - Shared screen

/// Drives an emulator that shares its screen and input queue (Code Beige's
/// BasiliskII build). Coordinates are Mac screen pixels, which are the
/// screenshot's pixels.
@MainActor
enum SharedEmulator {
  /// The first running emulator that publishes its screen, if any.
  static func current() -> SharedFramebuffer? {
    @Shared(.devices) var devices
    let machines = (EmulatorMachine.managed.map { [$0] } ?? []) + devices.emulators
    let running = EmulatorProcess.running(machines)
    for machine in machines {
      guard let pid = running[machine.id], let screen = SharedFramebuffer(path: machine.framebufferPath),
        screen.ownerPID == pid, screen.acceptsInput
      else { continue }
      return screen
    }
    return nil
  }

  static func screenshot(_ screen: SharedFramebuffer) throws -> MCPToolResult {
    guard let image = screen.snapshot(),
      let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
    else { throw MCPError("The emulator hasn't drawn its screen yet. Try again in a moment.") }
    return .image(png: png, caption: "Mac screen, \(image.width)×\(image.height) px. Click coordinates use these pixels.")
  }

  static func result(_ screen: SharedFramebuffer, withScreenshot: Bool, _ message: String) async throws -> MCPToolResult {
    guard withScreenshot else { return .text(message) }
    try await Task.sleep(for: .milliseconds(400))
    return try screenshot(screen)
  }

  /// The emulator reads the queue about 60 times a second; a press and
  /// release in the same pass can be missed, so pace them.
  private static func send(_ screen: SharedFramebuffer, _ events: [SharedFramebuffer.InputEvent], pause: Int = 40) async throws {
    for event in events {
      guard screen.send([event]) else { throw MCPError("The emulator isn't reading input.") }
      try await Task.sleep(for: .milliseconds(pause))
    }
  }

  private static func checked(_ screen: SharedFramebuffer, _ x: Int, _ y: Int) throws -> SharedFramebuffer.InputEvent {
    let size = screen.screenSize
    guard (0..<size.width).contains(x), (0..<size.height).contains(y) else {
      throw MCPError("(\(x), \(y)) is outside the Mac screen, which is \(size.width)×\(size.height).")
    }
    return .mouseMoved(x: x, y: y)
  }

  static func click(_ screen: SharedFramebuffer, x: Int, y: Int, count: Int) async throws {
    var events = [try checked(screen, x, y)]
    for _ in 0..<max(1, min(count, 3)) { events += [.mouseDown(), .mouseUp()] }
    try await send(screen, events, pause: 60)
  }

  static func drag(_ screen: SharedFramebuffer, from start: (Int, Int), to end: (Int, Int)) async throws {
    _ = try checked(screen, end.0, end.1)
    var events = [try checked(screen, start.0, start.1), .mouseDown()]
    for step in 1...12 {
      let t = Double(step) / 12
      events.append(.mouseMoved(x: start.0 + Int(Double(end.0 - start.0) * t), y: start.1 + Int(Double(end.1 - start.1) * t)))
    }
    events.append(.mouseUp())
    try await send(screen, events, pause: 30)
  }

  static func type(_ screen: SharedFramebuffer, _ text: String) async throws {
    for character in text {
      guard let (code, shifted) = EmulatorInput.keyCode(for: character) else {
        throw MCPError("Can't type '\(character)': only US-keyboard characters are supported.")
      }
      try await stroke(screen, macKeyCode(forHostKeyCode: code), modifiers: shifted ? ["shift"] : [])
    }
  }

  static func press(_ screen: SharedFramebuffer, _ key: String, modifiers: [String]) async throws {
    let (code, shifted) = try EmulatorInput.keyCode(forKey: key)
    try await stroke(screen, macKeyCode(forHostKeyCode: code), modifiers: shifted ? modifiers + ["shift"] : modifiers)
  }

  /// ADB numbers the modifiers differently from macOS.
  private static let modifierCodes = ["command": 0x37, "shift": 0x38, "option": 0x3A, "control": 0x36]

  private static func stroke(_ screen: SharedFramebuffer, _ code: Int, modifiers: [String]) async throws {
    let held = modifiers.compactMap { modifierCodes[$0.lowercased()] }
    let events: [SharedFramebuffer.InputEvent] =
      held.map { .keyDown(code: $0) } + [.keyDown(code: code), .keyUp(code: code)] + held.reversed().map { .keyUp(code: $0) }
    try await send(screen, events, pause: 30)
  }
}
