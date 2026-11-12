import AppKit
import ComposableArchitecture
import Foundation

// Sees and drives a real Mac through Beige Link, the app that turns an old
// Mac into a run destination. `run` with a Beige Link device sends and
// launches the app; these tools look at the screen, click, type and read
// the app's log. Coordinates are the screenshot's pixels.

extension MCPServer {
  var deviceTools: [MCPTool] {
    let device = Schema.string("The real Mac's name or ID, from device_info. Defaults to the first \(AppBrand.linkName) device.")
    let screenshotAfter = Schema.boolean("Return a screenshot after the action (default true). Screenshots of a real Mac take a few seconds.")
    return [
      MCPTool(
        name: "device_info",
        description: "Lists the real Macs set up in Devices, and for each \(AppBrand.linkName) one, connects and reports its system, machine, screen size and the processes running. Run with a \(AppBrand.linkName) device copies the app over, quits the old copy, launches the new one and streams its log.",
        projectScoped: false
      ) { _ in
        @Shared(.devices) var devices
        var report: [[String: Any]] = []
        for device in devices.realDevices {
          var entry: [String: Any] = [
            "id": device.id, "name": device.name, "method": device.transport?.title ?? "not set up", "address": device.hostName,
          ]
          if device.transport == .link {
            do {
              let session = try await LinkSessions.session(for: device)
              if let info = await session.info { entry["mac"] = info.fields }
              entry["processes"] = try await session.processes().map { "\($0.name) (\($0.creator))\($0.isFront ? ", front" : "")" }
              // What Beige Link has done at interrupt time, for debugging it.
              if await session.takesLiveMouse, let stats = try? await session.command("STAT") {
                entry["linkStats"] = stats.split(separator: "\n").joined(separator: ", ")
              }
            } catch {
              entry["error"] = error.localizedDescription
            }
          }
          report.append(entry)
        }
        return .json(report)
      },

      MCPTool(
        name: "device_disconnect",
        description: "Closes this Mac's Code Beige connection, aborting a stuck transfer without restarting the Mac. The next device operation reconnects. Does not delete files.",
        properties: ["device": device],
        projectScoped: false
      ) { arguments in
        let device = try Self.linkDevice(named: arguments.string("device"))
        await LinkSessions.forget(device)
        return .text("Disconnected from \(device.name). The next operation reconnects.")
      },

      MCPTool(
        name: "device_transfer_status",
        description: "Returns the current or last file upload's byte progress and phase without waiting behind it. On 68k Macs progress is acknowledged by the receiver; on PPC it reflects network sends. No screenshot is requested.",
        properties: ["device": device],
        projectScoped: false
      ) { arguments in
        let (device, session) = try await Self.linkSession(arguments)
        guard let value = await session.uploadProgress else {
          return .json(["device": device.name, "phase": "idle"])
        }
        var result: [String: Any] = ["device": device.name, "name": value.name,
          "processedBytes": value.processedBytes, "totalBytes": value.totalBytes,
          "phase": value.phase, "receiverAcknowledged": value.acknowledged]
        if let error = value.error { result["error"] = error }
        return .json(result)
      },

      MCPTool(
        name: "device_startup",
        description: "Reads whether Beige Link opens at startup. Set enabled to create or remove the alias to this running copy in the Mac's Startup Items folder, then verify the setting. Requires Beige Link 10 or later. Does not restart the Mac.",
        properties: ["device": device, "enabled": Schema.boolean("Open Beige Link automatically after startup or restart. Omit to read the current setting.")],
        projectScoped: false
      ) { arguments in
        let (device, session) = try await Self.linkSession(arguments)
        guard await (session.info?.version ?? 0) >= 10 else {
          throw MCPError("Update Beige Link to version 10 or later to manage startup.")
        }
        let enabled = arguments.bool("enabled")
        if let enabled { try await session.command("STRT", Data([enabled ? 1 : 0])) }
        let reply = try await session.request("HELO")
        guard reply.type == "INFO", let text = String(data: reply.payload, encoding: .macOSRoman),
          let value = LinkInfo(text: text).fields["startsAtBoot"], value == "0" || value == "1"
        else { throw MCPError("Beige Link did not report its startup setting.") }
        let actual = value == "1"
        if let enabled, enabled != actual { throw MCPError("Beige Link's startup setting did not match the requested value.") }
        return .json(["device": device.name, "startsAtBoot": actual])
      },

      MCPTool(
        name: "device_screenshot",
        description: "Captures a real Mac's screen through \(AppBrand.linkName), as a PNG. Pixel coordinates in this image are what device_click takes. Takes a few seconds on old hardware.",
        properties: [
          "device": device, "wait_ms": Schema.integer("Wait this long first, e.g. for the app to finish launching."),
          "black_and_white": Schema.boolean("Send it in black and white (dithered): an eighth of the data, much faster over a slow link like an LC III's Wi-Fi. Fine for reading layout and text; leave off to check colours."),
        ],
        projectScoped: false
      ) { arguments in
        if let wait = arguments.int("wait_ms"), wait > 0 { try await Task.sleep(for: .milliseconds(min(wait, 60_000))) }
        let (device, session) = try await Self.linkSession(arguments)
        return try await Self.screenshot(session, device: device, blackAndWhite: arguments.bool("black_and_white") ?? false)
      },

      MCPTool(
        name: "device_click",
        description: "Clicks on a real Mac's screen at screenshot pixel coordinates, through \(AppBrand.linkName).",
        properties: [
          "x": Schema.integer("X in screenshot pixels."),
          "y": Schema.integer("Y in screenshot pixels."),
          "count": Schema.integer("2 for a double-click. Default 1."),
          "device": device,
          "screenshot": screenshotAfter,
        ],
        required: ["x", "y"],
        projectScoped: false
      ) { arguments in
        let (device, session) = try await Self.linkSession(arguments)
        try await session.click(x: try arguments.requireInt("x"), y: try arguments.requireInt("y"), count: arguments.int("count") ?? 1)
        return try await Self.result(session, device: device, withScreenshot: arguments.bool("screenshot") ?? true, "Clicked.")
      },

      MCPTool(
        name: "device_mouse",
        description: "Presses, moves or releases the mouse button on a real Mac at screenshot pixel coordinates, through \(AppBrand.linkName) 8 or later. Use it to open a menu and look before choosing: \"down\" on a menu title, device_screenshot (it works while the menu is held open), \"move\" to an item, \"up\" to choose it. The button stays down until \"up\": \(AppBrand.name) reminds the Mac every second.",
        properties: [
          "x": Schema.integer("X in screenshot pixels."),
          "y": Schema.integer("Y in screenshot pixels."),
          "action": Schema.string("What the button does.", enum: ["down", "move", "up"]),
          "device": device,
          "screenshot": Schema.boolean("Return a screenshot afterwards (default false for down and move, true for up)."),
        ],
        required: ["x", "y", "action"],
        projectScoped: false
      ) { arguments in
        let (device, session) = try await Self.linkSession(arguments)
        guard await session.takesLiveMouse else { throw MCPError("This Mac's \(AppBrand.linkName) is too old for device_mouse; update it to version 8.") }
        let action = try arguments.requireString("action")
        try await session.mouse(x: try arguments.requireInt("x"), y: try arguments.requireInt("y"), down: action != "up")
        return try await Self.result(session, device: device, withScreenshot: arguments.bool("screenshot") ?? (action == "up"), "Mouse \(action).")
      },

      MCPTool(
        name: "device_drag",
        description: "Drags on a real Mac from one point to another with the button held, through \(AppBrand.linkName) 8 or later: moving windows and icons, choosing from a menu (from the title to the item), dragging a scroll thumb.",
        properties: [
          "from_x": Schema.integer("Start X in screenshot pixels."),
          "from_y": Schema.integer("Start Y in screenshot pixels."),
          "to_x": Schema.integer("End X in screenshot pixels."),
          "to_y": Schema.integer("End Y in screenshot pixels."),
          "duration_ms": Schema.integer("How long the move takes. Default 600."),
          "screenshot_while_held": Schema.boolean("Take the screenshot at the end of the move, before letting go, e.g. to see the open menu. Default false."),
          "device": device,
          "screenshot": screenshotAfter,
        ],
        required: ["from_x", "from_y", "to_x", "to_y"],
        projectScoped: false
      ) { arguments in
        let (device, session) = try await Self.linkSession(arguments)
        guard await session.takesLiveMouse else { throw MCPError("This Mac's \(AppBrand.linkName) is too old for device_drag; update it to version 8.") }
        let from = (x: try arguments.requireInt("from_x"), y: try arguments.requireInt("from_y"))
        let to = (x: try arguments.requireInt("to_x"), y: try arguments.requireInt("to_y"))
        let duration = min(max(arguments.int("duration_ms") ?? 600, 0), 10_000)
        try await session.mouse(x: from.x, y: from.y, down: false)
        try await Task.sleep(for: .milliseconds(100))
        try await session.mouse(x: from.x, y: from.y, down: true)
        try await Task.sleep(for: .milliseconds(150))
        let steps = max(1, duration / 40)
        for step in 1...steps {
          let x = from.x + (to.x - from.x) * step / steps
          let y = from.y + (to.y - from.y) * step / steps
          try await session.mouse(x: x, y: y, down: true)
          try await Task.sleep(for: .milliseconds(duration / steps))
        }
        var held: MCPToolResult?
        if arguments.bool("screenshot_while_held") ?? false {
          try await Task.sleep(for: .milliseconds(200))
          held = try await Self.screenshot(session, device: device)
        }
        try await session.mouse(x: to.x, y: to.y, down: false)
        if let held { return held }
        return try await Self.result(session, device: device, withScreenshot: arguments.bool("screenshot") ?? true, "Dragged.")
      },

      MCPTool(
        name: "device_update_link",
        description: "Builds \(AppBrand.linkName) from the Classic SDK and swaps it in on a real Mac, as the Devices window's Update button does. Takes a minute or so; the Mac's \(AppBrand.linkName) restarts.",
        properties: ["device": device],
        projectScoped: false
      ) { arguments in
        let device = try Self.linkDevice(named: arguments.string("device"))
        guard await LinkUpdates.shared.update(device) else {
          if case .failed(let reason)? = await LinkUpdates.shared.phase(for: device.id) { throw MCPError(reason) }
          throw MCPError("The update didn't finish.")
        }
        let version = try? await LinkSessions.session(for: device).info?.version
        return .text("\(device.name) runs \(AppBrand.linkName) \(version.map(String.init) ?? "?") now.")
      },

      MCPTool(
        name: "emulator_setup_link",
        description: "Puts \(AppBrand.linkName) in the \(AppBrand.name) emulator: copies it to the shared folder, opens it there once and asks it to open at every startup, with BasiliskII forwarding this Mac's port 6801 to it. Run then launches apps through it instead of typing at the Finder. If the emulator was running without the port forward, it says to restart it and run this again.",
        projectScoped: false
      ) { _ in
        .text(try await EmulatorLink.setUp { _ in })
      },

      MCPTool(
        name: "device_restart",
        description: "Restarts a real Mac through \(AppBrand.linkName) 9 or later, as Special › Restart does: each app is asked to quit first. For loading an extension or control panel that Run installed. \(AppBrand.linkName) is back a minute or two later, if it's in the Startup Items folder.",
        properties: ["device": device],
        projectScoped: false
      ) { arguments in
        let (device, session) = try await Self.linkSession(arguments)
        guard await session.installsInSystemFolder else { throw MCPError("This Mac's \(AppBrand.linkName) is too old to restart it; update it to version 9.") }
        try await session.restart()
        await session.disconnect()
        return .text("\(device.name) is restarting.")
      },

      MCPTool(
        name: "device_type",
        description: "Types text on a real Mac through \(AppBrand.linkName), into whatever has the keyboard focus. Click a text field first.",
        properties: ["text": Schema.string("Text to type. Use \\n for Return."), "device": device, "screenshot": screenshotAfter],
        required: ["text"],
        projectScoped: false
      ) { arguments in
        let (device, session) = try await Self.linkSession(arguments)
        try await session.type(try arguments.requireString("text"))
        return try await Self.result(session, device: device, withScreenshot: arguments.bool("screenshot") ?? true, "Typed.")
      },

      MCPTool(
        name: "device_key",
        description: "Presses a key with optional modifiers on a real Mac, e.g. key \"q\" with [\"command\"] to quit the front app, \"return\", \"escape\", \"tab\", arrows.",
        properties: [
          "key": Schema.string("A single character, or: return, tab, space, delete, escape, left, right, up, down."),
          "modifiers": Schema.array("Held while pressing.", of: Schema.string("Modifier", enum: ["command", "shift", "option", "control"])),
          "device": device,
          "screenshot": screenshotAfter,
        ],
        required: ["key"],
        projectScoped: false
      ) { arguments in
        let (device, session) = try await Self.linkSession(arguments)
        let key = try arguments.requireString("key")
        let named: [String: String] = [
          "return": "\r", "enter": "\u{03}", "tab": "\t", "space": " ", "delete": "\u{08}", "escape": "\u{1B}",
          "left": "\u{1C}", "right": "\u{1D}", "up": "\u{1E}", "down": "\u{1F}",
        ]
        guard let character = named[key.lowercased()] ?? (key.count == 1 ? key : nil) else {
          throw MCPError("Unknown key “\(key)”.")
        }
        // The Event Manager's modifier bits.
        let bits: [String: UInt16] = ["command": 0x0100, "shift": 0x0200, "option": 0x0800, "control": 0x1000]
        let modifiers = ((arguments.values["modifiers"] as? [String]) ?? []).reduce(UInt16(0)) { $0 | (bits[$1] ?? 0) }
        try await session.type(character, modifiers: modifiers)
        return try await Self.result(session, device: device, withScreenshot: arguments.bool("screenshot") ?? true, "Pressed.")
      },

      MCPTool(
        name: "device_logs",
        description: "The debug log (DEBUG_LOG output) of the app last run on a real Mac through \(AppBrand.linkName), newest last. Logging must be on in the build: Debug builds, or the SDK debug logging build setting.",
        properties: [
          "device": device,
          "tail": Schema.integer("Only the last this many lines (default 200)."),
          "clear": Schema.boolean("Forget the lines returned, so the next call shows only new ones."),
        ],
        projectScoped: false
      ) { arguments in
        let (_, session) = try await Self.linkSession(arguments)
        try await session.setLogging(true)
        // Give Beige Link a moment to pass on what's new.
        try await Task.sleep(for: .milliseconds(600))
        let lines = await session.recentLog.suffix(max(1, arguments.int("tail") ?? 200))
        if arguments.bool("clear") == true { await session.clearLog() }
        return .text(lines.isEmpty ? "No log lines yet." : lines.joined(separator: "\n"))
      },

      MCPTool(
        name: "get_beige_link",
        description: "Builds \(AppBrand.linkName), the app an old Mac runs so \(AppBrand.name) can use it as a run destination, from the Classic SDK. Returns the app (with its resource fork, for AppleShare), a MacBinary copy and an 800K floppy image. It has to be copied to the Mac and opened there once by hand; then add the Mac in Devices with \(AppBrand.linkName) as its method.",
        properties: [
          "copy_to": Schema.string("An AppleShare device's name or ID (see device_info): also puts \(AppBrand.linkName) on its volume, resource fork intact, for the old Mac to copy from.")
        ],
        projectScoped: false
      ) { arguments in
        var share: RealDevice?
        if let name = arguments.string("copy_to") {
          @Shared(.devices) var devices
          share = devices.realDevices.first { ($0.id == name || $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame) && $0.transport == .appleShare }
          guard share != nil else { throw MCPError("No AppleShare device named “\(name)”.") }
        }
        let result = try await LinkInstaller.build { _ in }
        var report: [String: Any] = [
          "application": result.application.path, "macBinary": result.macBinary.path, "diskImage": result.diskImage.path,
        ]
        if let share {
          report["copiedTo"] = try await LinkInstaller.copy(result, to: share) { _ in }
        }
        return .json(report)
      },

      MCPTool(
        name: "update_beige_link",
        description: "Builds \(AppBrand.linkName) from the Classic SDK and replaces the copy running on a real Mac with it, through \(AppBrand.linkName) itself, then reconnects. Use after changing ClassicSDK/Link. Returns the version that answers afterwards; an error says if the Mac kept its old copy.",
        properties: ["device": device],
        projectScoped: false
      ) { arguments in
        let device = try Self.linkDevice(named: arguments.string("device"))
        // Through the shared store, so the Devices window shows its progress too.
        let updates = LinkUpdates.shared
        await updates.update(device)
        switch updates.phase(for: device.id) {
        case .updated(let version): return .text("\(AppBrand.linkName) on \(device.name) is now version \(version).")
        case .failed(let message): throw MCPError(message)
        default: return .text("\(AppBrand.linkName) on \(device.name) is up to date.")
        }
      },

      MCPTool(
        name: "device_launch",
        description: "Launches an application already installed in Beige Builds, by its HFS filename. Does not build or upload it. Use device_quit first for a fresh process; the launch reply does not mean its first frame has finished.",
        properties: ["name": Schema.string("Installed application's filename, such as Workbench."), "device": device],
        required: ["name"],
        projectScoped: false
      ) { arguments in
        let name = try arguments.requireString("name")
        guard !name.isEmpty, !name.contains(":"),
          let encoded = name.data(using: .macOSRoman), encoded.count <= 31
        else { throw MCPError("Give an HFS filename of 1–31 Mac Roman bytes, without colons.") }
        let (device, session) = try await Self.linkSession(arguments)
        try await session.launch(name: name)
        return .text("Launched \(name) on \(device.name). Its first frame may still be drawing.")
      },

      MCPTool(
        name: "device_quit",
        description: "Asks an app on a real Mac to quit, by its four-character creator code, through \(AppBrand.linkName). Apps built with this version of the Classic SDK take the Quit event.",
        properties: ["creator": Schema.string("The app's creator code, like \"ChLk\"."), "device": device],
        required: ["creator"],
        projectScoped: false
      ) { arguments in
        let (_, session) = try await Self.linkSession(arguments)
        let wasRunning = try await session.quit(creator: try arguments.requireString("creator"))
        return .text(wasRunning ? "It quit." : "It wasn’t running.")
      },
    ]
  }

  /// The device the arguments name, or the first Beige Link device, connected.
  @MainActor
  static func linkDevice(named name: String?) throws -> RealDevice {
    @Shared(.devices) var devices
    let links = devices.realDevices.filter { $0.transport == .link }
    // The Code Beige emulator, reached through Beige Link inside it.
    if let name, ["emulator", EmulatorLink.device.id, EmulatorLink.device.name.lowercased()].contains(name.lowercased()) {
      return EmulatorLink.device
    }
    if let name, !name.isEmpty {
      guard let device = devices.realDevices.first(where: { $0.id == name || $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame })
      else { throw MCPError("No device named “\(name)”. device_info lists them.") }
      guard device.transport == .link else {
        throw MCPError("\(device.name) is set up for \(device.transport?.title ?? "nothing yet"), not \(AppBrand.linkName), so \(AppBrand.name) can't see its screen.")
      }
      return device
    }
    guard let device = links.first else {
      throw MCPError("No real Mac uses \(AppBrand.linkName). Add one in Devices & Emulators (⇧⌘2) and choose \(AppBrand.linkName).")
    }
    return device
  }

  @MainActor
  static func linkSession(_ arguments: MCPArguments) async throws -> (RealDevice, LinkSession) {
    let device = try linkDevice(named: arguments.string("device"))
    do {
      return (device, try await LinkSessions.session(for: device))
    } catch {
      throw MCPError(error.localizedDescription)
    }
  }

  static func screenshot(_ session: LinkSession, device: RealDevice, blackAndWhite: Bool = false) async throws -> MCPToolResult {
    let image = try await session.screenshot(blackAndWhite: blackAndWhite)
    guard let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
      throw MCPError("Couldn't encode the screenshot.")
    }
    return .image(png: png, caption: "\(device.name) screen, \(image.width)×\(image.height) px. Click coordinates use these pixels.")
  }

  static func result(_ session: LinkSession, device: RealDevice, withScreenshot: Bool, _ message: String) async throws -> MCPToolResult {
    guard withScreenshot else { return .text(message) }
    // Beige Link replies once the input is in; give the app a moment to draw.
    try await Task.sleep(for: .milliseconds(300))
    return try await screenshot(session, device: device)
  }
}
