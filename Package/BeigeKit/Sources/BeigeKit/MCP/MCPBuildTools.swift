import BeigeEnvironment
import BeigeModels
import ComposableArchitecture
import Foundation

extension MCPServer {
  var sourceTools: [MCPTool] {
    [
      MCPTool(
        name: "get_source_context",
        description: "Where the app's C++ lives and what it builds against: main.cpp and other sources, the generated files \(AppBrand.name) writes on every change (resources, view wiring), the ClassicUI SDK headers and docs, and the C++ state/action types \(AppBrand.name) detected in main.cpp.",
        properties: [
          "include_generated": Schema.boolean("Include the generated Wiring.cpp text (default true).")
        ]
      ) { arguments in
        let store = try self.store(for: arguments)
        return .json(store.withState { state in
          sourceContext(state, includeGenerated: arguments.bool("include_generated") ?? true)
        })
      }
    ]
  }

  var buildTools: [MCPTool] {
    [
      MCPTool(
        name: "build",
        description: "Builds the app with Retro68 and waits for the result. Returns success or failure, compiler and Rez errors/warnings, and the end of the build log. The project is saved and generated sources are rewritten first.",
        properties: [
          "clean": Schema.boolean("Clean the build folder first."),
          "architecture": Schema.string("CPU to build for. Keeps the current setting if omitted.", enum: ["68k", "ppc"]),
          "configuration": Schema.string("Keeps the current setting if omitted.", enum: ["debug", "release"]),
        ]
      ) { arguments in
        let store = try self.store(for: arguments)
        try self.configureBuild(store, arguments)
        if arguments.bool("clean") == true {
          store.send(.cleanButtonTapped)
          _ = await self.waitUntil(timeout: .seconds(120)) { !store.buildStatus.isActive }
        }
        return await self.runBuild(store, action: .buildButtonTapped, verb: "Build")
      },

      MCPTool(
        name: "run",
        description: "Builds the app, then launches it: in the BasiliskII emulator, or on a real Mac. Waits until it's launched. Then use emulator_screenshot to see it, or device_screenshot and device_logs for a real Mac with \(AppBrand.linkName).",
        properties: [
          "target": Schema.string("Where to run. Keeps the current setting if omitted.", enum: ["emulator", "real_mac"]),
          "device": Schema.string("The real Mac to run on, by name or ID (see device_info). Implies target real_mac."),
          "architecture": Schema.string("CPU to build for. Keeps the current setting if omitted.", enum: ["68k", "ppc"]),
          "configuration": Schema.string("Keeps the current setting if omitted.", enum: ["debug", "release"]),
        ]
      ) { arguments in
        let store = try self.store(for: arguments)
        try self.configureBuild(store, arguments)
        switch arguments.string("device") != nil ? "real_mac" : arguments.string("target") {
        case "emulator": store.send(.runDestinationSelected(.default))
        case "real_mac":
          @Shared(.devices) var devices
          let name = arguments.string("device")
          let device =
            name.map { name in devices.realDevices.first { $0.id == name || $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame } }
            ?? devices.realDevices.first
          guard let device else {
            throw MCPError("No real Mac is set up. Add one in Devices & Emulators (⇧⌘2).")
          }
          store.send(.runDestinationSelected(.device(id: device.id)))
        default: break
        }
        return await self.runBuild(store, action: .runButtonTapped, verb: "Run")
      },

      MCPTool(
        name: "stop_build",
        description: "Cancels a build or launch in progress."
      ) { arguments in
        let store = try self.store(for: arguments)
        store.send(.cancelBuildButtonTapped)
        return .text("Cancelled.")
      },

      MCPTool(
        name: "get_issues",
        description: "Errors and warnings, as in \(AppBrand.name)'s Issues navigator: from the last build (compiler, Rez, CMake and linker, with file and line) and from checking the project document (actions or bindings that don't exist, actions main.cpp doesn't define, menu problems).",
        properties: ["severity": Schema.string("Only these.", enum: ["error", "warning"])]
      ) { arguments in
        let store = try self.store(for: arguments)
        let issues = store.state.issues.filter { arguments.string("severity") == nil || $0.severity.rawValue == arguments.string("severity") }
        guard !issues.isEmpty else { return .text("No issues.") }
        return .json(issues.map { issue -> [String: Any] in
          var entry: [String: Any] = ["severity": issue.severity.rawValue, "message": issue.message, "group": issue.group]
          if let detail = issue.detail { entry["detail"] = detail }
          switch issue.target {
          case .source(let path, let line, let column):
            entry["file"] = path
            if let line { entry["line"] = line }
            if let column { entry["column"] = column }
          case .document(let selection):
            entry["in"] = String(describing: selection)
          case .workspaceSetup:
            entry["fix"] = "Update the tools in Workspace Setup › Updates, or rerun setup"
          case .device(let id):
            entry["fix"] = "update_beige_link with device \(id)"
          case .none:
            break
          }
          return entry
        })
      },

      MCPTool(
        name: "get_build_log",
        description: "Returns the most recent build log.",
        properties: ["lines": Schema.integer("How many lines from the end (default 200).")]
      ) { arguments in
        let store = try self.store(for: arguments)
        let lines = store.buildLogLines.suffix(arguments.int("lines") ?? 200)
        return .text(lines.isEmpty ? "(The build log is empty.)" : lines.joined(separator: "\n"))
      },
    ]
  }

  private func configureBuild(_ store: StoreOf<BeigeFeature>, _ arguments: MCPArguments) throws {
    guard !store.buildStatus.isActive else {
      throw MCPError("A build is already in progress. Wait for it, or call stop_build.")
    }
    switch arguments.string("architecture") {
    case "68k": store.send(.binding(.set(\.buildArch, .m68k)))
    case "ppc": store.send(.binding(.set(\.buildArch, .ppc)))
    default: break
    }
    switch arguments.string("configuration") {
    case "debug": store.send(.binding(.set(\.buildVariant, .debug)))
    case "release": store.send(.binding(.set(\.buildVariant, .release)))
    default: break
    }
  }

  private func runBuild(_ store: StoreOf<BeigeFeature>, action: BeigeFeature.Action, verb: String) async -> MCPToolResult {
    let start = ContinuousClock.now
    store.send(action)
    let finished = await waitUntil(timeout: .seconds(600)) { !store.buildStatus.isActive }
    let seconds = (ContinuousClock.now - start).components.seconds
    let lines = store.buildLogLines
    // The Issues navigator's list: one line per problem, SDK warnings left out.
    let issues = store.state.buildIssues.map { issue -> String in
      var location = issue.group
      if case .source(let path, let line, let column) = issue.target {
        location = path + (line.map { ":\($0)" } ?? "") + (column.map { ":\($0)" } ?? "")
      }
      return "\(location): \(issue.severity.rawValue): \(issue.message)"
    }

    var report = ""
    switch store.buildStatus {
    case _ where !finished:
      report = "\(verb) is still going after \(seconds)s. Check again with get_build_log."
    case .succeeded:
      report = "\(verb) succeeded in \(seconds)s (\(store.buildArch.rawValue), \(store.buildVariant.rawValue))."
    case .failed(let code):
      report = "\(verb) FAILED with exit code \(code) after \(seconds)s."
    default:
      report = "\(verb) didn't start."
    }
    if !issues.isEmpty {
      report += "\n\nIssues (\(issues.count)):\n" + issues.prefix(60).joined(separator: "\n")
    }
    let tailLength = store.buildStatus == .succeeded ? 15 : 60
    report += "\n\nLast \(min(tailLength, lines.count)) log lines:\n" + lines.suffix(tailLength).joined(separator: "\n")
    if store.buildStatus == .succeeded, verb == "Run", store.deploymentTarget == .emulator {
      report += "\n\nThe app is launching in the emulator. Call emulator_screenshot to see it."
    }
    return MCPToolResult(content: [["type": "text", "text": report]], isError: store.buildStatus != .succeeded)
  }
}

private func sourceContext(_ state: BeigeFeature.State, includeGenerated: Bool) -> [String: Any] {
  let fileManager = FileManager.default
  var context: [String: Any] = [:]
  guard let folder = state.documentDirURL else { return ["error": "The project hasn't been saved yet."] }

  context["folder"] = folder.path
  context["document"] = state.documentURL?.path
  context["mainCpp"] = state.mainCppURL?.path
  let sources = (try? fileManager.contentsOfDirectory(atPath: folder.path))?
    .filter { ["cpp", "c", "h", "hpp", "txt"].contains(($0 as NSString).pathExtension) }
    .sorted() ?? []
  context["sourceFiles"] = sources

  if let generated = state.generatedDirURL {
    context["generatedFolder"] = generated.path
    context["generatedFiles"] = (try? fileManager.contentsOfDirectory(atPath: generated.path))?.sorted() ?? []
    context["generatedNote"] = "\(AppBrand.name) rewrites Generated/ whenever the document changes. Don't edit these files; change the document instead."
  }

  if let parsed = state.discoveredCpp {
    context["detectedCpp"] = [
      "stateType": parsed.stateTypeName ?? "(none)",
      "actionType": parsed.actionVariantName ?? "(none)",
      "actions": parsed.actions.map { String(describing: $0) },
      "stateFields": parsed.stateFields.map { String(describing: $0) },
    ]
  }
  if includeGenerated, state.discoveredCpp != nil {
    context["generatedWiring"] = state.generatedCpp
  }

  if let sdk = classicUIDirectory(near: folder) {
    context["classicUIHeaders"] = sdk.path
    var docs = ["CLASSICUI.md"].map { sdk.appendingPathComponent($0) }
    if let extra = try? fileManager.contentsOfDirectory(at: sdk.appendingPathComponent("docs"), includingPropertiesForKeys: nil) {
      docs += extra.filter { $0.pathExtension == "md" }
    }
    context["classicUIDocs"] = docs.filter { fileManager.fileExists(atPath: $0.path) }.map(\.path)
    // The SDK's pitfalls list sits at its root, above Apps/ClassicUI.
    let gotchas = [sdk.deletingLastPathComponent(), sdk.deletingLastPathComponent().deletingLastPathComponent()]
      .map { $0.appendingPathComponent("GOTCHAS.md") }
      .first { fileManager.fileExists(atPath: $0.path) }
    if let gotchas { context["gotchas"] = gotchas.path }
  }
  context["resourceIDs"] = MCPReference.resourceIDs
  return context
}

/// Finds the ClassicUI headers: the installed SDK, else a checkout above the project.
private func classicUIDirectory(near folder: URL) -> URL? {
  var roots: [URL] = []
  if let manifest = SetupLocations.manifest {
    // The SDK the project builds with (its document's pin), else the installed one.
    let sdk = SDKResolver.resolve(project: folder, manifest: manifest).root ?? manifest.sdkRoot
    roots.append(URL(fileURLWithPath: sdk))
  }
  var directory = folder
  for _ in 0..<6 {
    roots.append(directory)
    directory.deleteLastPathComponent()
  }
  for root in roots {
    for candidate in ["ClassicUI", "Apps/ClassicUI", "Classic/Apps/ClassicUI", "include/ClassicUI"] {
      let url = root.appendingPathComponent(candidate)
      if FileManager.default.fileExists(atPath: url.appendingPathComponent("ClassicUI.h").path) { return url }
    }
  }
  return nil
}
