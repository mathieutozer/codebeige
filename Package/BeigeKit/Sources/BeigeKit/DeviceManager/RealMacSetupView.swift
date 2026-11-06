import AppKit
import ComposableArchitecture
import DesignSystem
import SwiftUI

/// The stage for a real Mac: how to connect, then its setup checklist.
struct RealMacStage: View {
  let store: StoreOf<DeviceManagerFeature>
  let device: RealDevice

  var body: some View {
    ScrollView {
      Group {
        if device.transport == nil {
          RealMacChooser(store: store, device: device)
        } else {
          RealMacChecklist(store: store, device: device)
        }
      }
      .frame(maxWidth: 600, alignment: .leading)
      .padding(.horizontal, 40)
      .padding(.vertical, 32)
      .frame(maxWidth: .infinity)
    }
    .background(
      RadialGradient(
        colors: [Color(white: 0.96), Color(white: 0.91)], center: .center, startRadius: 0, endRadius: 700
      )
      .ignoresSafeArea()
    )
  }
}

// MARK: - Choosing how to connect

private struct RealMacChooser: View {
  let store: StoreOf<DeviceManagerFeature>
  let device: RealDevice

  var body: some View {
    VStack(alignment: .leading, spacing: 22) {
      VStack(alignment: .leading, spacing: 6) {
        Text("Run on a real Mac").font(.title.weight(.semibold))
        Text("Pick how this Mac talks to \(AppBrand.name). You can add more than one, and choose between them in the run destination menu.")
          .foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
      }

      HStack(alignment: .top, spacing: 14) {
        MethodCard(
          title: "Over SSH", systems: "Mac OS X 10.2 – 10.4 with Classic", symbol: "terminal", tint: .black,
          summary: "\(AppBrand.name) copies the app to the Mac and opens it in Classic. Best for a PowerPC Mac that also has Mac OS X.",
          needs: [
            ("switch.2", "Remote Login turned on in Sharing"),
            ("square.stack.3d.up", "Classic installed with a Mac OS 9 System Folder"),
            ("wifi", "On the same network as this Mac"),
          ],
          result: ("play", "Run copies and opens the app")
        ) { store.send(.transportChosen(id: device.id, .ssh)) }
        MethodCard(
          title: "AppleShare server", systems: "Mac OS 7.6 – 9.2.2", symbol: "server.rack", tint: .indigo,
          summary: "Netatalk, the open-source AppleShare server, runs in Docker. The old Mac mounts it in the Chooser and your app appears there.",
          needs: [
            ("shippingbox", "Docker Desktop, on this Mac or another"),
            ("network", "AppleShare over TCP/IP on the old Mac"),
            ("wifi", "On the same network as this Mac"),
          ],
          result: ("folder.badge.plus", "Run copies the app to the share")
        ) { store.send(.transportChosen(id: device.id, .appleShare)) }
      }

      MethodCard(
        title: AppBrand.linkName, systems: "System 7 – Mac OS 9, and Classic", symbol: "antenna.radiowaves.left.and.right", tint: .teal,
        summary: "A small app you leave running on the old Mac. Run sends it each build, it quits the old one and opens the new one, and the app’s log and the Mac’s screen come back to \(AppBrand.name), so an agent can run and test on its own.",
        needs: [
          ("network", "TCP/IP: MacTCP or Open Transport"),
          ("app.badge", "\(AppBrand.linkName) open on the Mac (copy it over once)"),
          ("wifi", "On the same network as this Mac"),
        ],
        result: ("play.display", "Run launches the app and shows its log and screen")
      ) { store.send(.transportChosen(id: device.id, .link)) }

      VStack(alignment: .leading, spacing: 8) {
        HStack {
          Text("FOUND ON YOUR NETWORK")
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.tertiary)
          Spacer()
          ProgressView().controlSize(.mini)
          Text("Looking for Macs with Remote Login…").font(.caption).foregroundStyle(.tertiary)
        }
        if store.discovered.isEmpty {
          Text("None yet.")
            .font(.callout)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(.background.opacity(0.7), in: RoundedRectangle(cornerRadius: 12))
        } else {
          VStack(spacing: 0) {
            ForEach(store.discovered) { mac in
              HStack(spacing: 10) {
                Image(systemName: "desktopcomputer").foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 1) {
                  Text(mac.name).fontWeight(.medium)
                  Text(mac.hostName).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Set Up") { store.send(.discoveredMacChosen(id: device.id, mac)) }
              }
              .padding(.vertical, 9)
              if mac != store.discovered.last { Divider() }
            }
          }
          .padding(.horizontal, 14)
          .background(.background.opacity(0.7), in: RoundedRectangle(cornerRadius: 12))
          .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.separator))
        }
      }

      Text("Don’t see your Mac? Macs running Mac OS 9 don’t announce themselves. Choose AppleShare server, or pick Over SSH and type an address in the inspector.")
        .font(.caption)
        .foregroundStyle(.tertiary)
        .fixedSize(horizontal: false, vertical: true)
    }
    .task {
      store.send(.discoveryStarted)
    }
    .onDisappear { store.send(.discoveryStopped) }
  }
}

private struct MethodCard: View {
  let title: String
  let systems: String
  let symbol: String
  let tint: Color
  let summary: String
  let needs: [(String, String)]
  let result: (String, String)
  let choose: () -> Void
  @State private var hovering = false

  var body: some View {
    Button(action: choose) {
      VStack(alignment: .leading, spacing: 10) {
        HStack(spacing: 10) {
          Image(systemName: symbol)
            .font(.system(size: 15, weight: .medium))  // swiftlint:disable:this hardcoded_font
            .foregroundStyle(.white)
            .frame(width: 34, height: 34)
            .background(tint, in: RoundedRectangle(cornerRadius: 9))
          VStack(alignment: .leading, spacing: 1) {
            Text(title).font(.headline)
            Text(systems).font(.caption).foregroundStyle(.secondary)
          }
        }
        Text(summary)
          .font(.callout)
          .foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
        VStack(alignment: .leading, spacing: 5) {
          ForEach(needs, id: \.1) { need in
            Label(need.1, systemImage: need.0)
              .font(.callout)
              .labelStyle(NeedLabelStyle())
          }
        }
        Spacer(minLength: 0)
        Label(result.1, systemImage: result.0)
          .font(.caption.weight(.medium))
          .foregroundStyle(hovering ? Color.accentColor : .secondary)
          .padding(.horizontal, 9)
          .padding(.vertical, 4)
          .background(hovering ? Color.accentColor.opacity(0.12) : Color.primary.opacity(0.05), in: Capsule())
      }
      .padding(16)
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
      .background(.background.opacity(hovering ? 1 : 0.75), in: RoundedRectangle(cornerRadius: 14))
      .overlay(
        RoundedRectangle(cornerRadius: 14)
          .strokeBorder(hovering ? Color.accentColor : Color.primary.opacity(0.1), lineWidth: hovering ? 2 : 1)
      )
      .contentShape(RoundedRectangle(cornerRadius: 14))
    }
    .buttonStyle(.plain)
    .onHover { hovering = $0 }
  }
}

private struct NeedLabelStyle: LabelStyle {
  func makeBody(configuration: Configuration) -> some View {
    HStack(alignment: .firstTextBaseline, spacing: 7) {
      configuration.icon.foregroundStyle(.tertiary).frame(width: 14)
      configuration.title.fixedSize(horizontal: false, vertical: true)
    }
  }
}

// MARK: - Checklist

private struct RealMacChecklist: View {
  let store: StoreOf<DeviceManagerFeature>
  let device: RealDevice
  @State private var password = ""

  private var steps: [SetupStep] { store.setups[device.id] ?? RealMacSetup.steps(for: device) }
  private var isChecking: Bool { steps.contains { $0.status == .checking } }
  private var isReady: Bool { store.state.isReady(device.id) }

  var body: some View {
    VStack(alignment: .leading, spacing: 18) {
      VStack(alignment: .leading, spacing: 6) {
        Text(heading).font(.title.weight(.semibold))
        Text(subheading)
          .foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
      }

      if needsAddress {
        Label("Type the Mac’s address in the inspector, like user@imac.local.", systemImage: "arrow.right.circle")
          .foregroundStyle(.secondary)
      }

      VStack(spacing: 0) {
        ForEach(steps) { step in
          StepRow(device: device, step: step, isLast: step.id == steps.last?.id) {
            accessory(for: step)
          }
        }
      }
      .padding(.horizontal, 18)
      .padding(.vertical, 4)
      .background(.background.opacity(0.8), in: RoundedRectangle(cornerRadius: 14))
      .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color.primary.opacity(0.1)))

      if device.transport == .appleShare, steps.first(where: { $0.id == .server })?.status == .done {
        ChooserInstructions(device: device)
      }

      HStack(spacing: 10) {
        Image(systemName: "sparkles").foregroundStyle(.secondary)
        Text("Rather have your agent do it?").foregroundStyle(.secondary)
        Button("Copy setup prompt") {
          NSPasteboard.general.clearContents()
          NSPasteboard.general.setString(RealMacSetup.agentPrompt(for: device), forType: .string)
        }
        .buttonStyle(.link)
        Spacer()
        Button("Check Again") { store.send(.setupCheckTapped(device.id)) }
          .disabled(isChecking || needsAddress)
      }
      .font(.callout)
    }
  }

  private var needsAddress: Bool {
    (device.transport == .ssh || !device.sharesLocally) && device.hostName.isEmpty
  }

  private var heading: String {
    if isReady { return "\(device.name) is ready" }
    return device.transport == .appleShare ? "Share builds with \(device.name)" : "Set up \(device.name)"
  }

  private var subheading: String {
    if isReady {
      return device.transport == .appleShare
        ? "Choose it in the run destination menu. Run copies each build to the “\(device.volumeName)” volume for you to open on the Mac."
        : "Choose it in the run destination menu. Run builds for this Mac, copies the app over and opens it."
    }
    return device.transport == .appleShare
      ? "Netatalk, the open-source AppleShare server, runs in Docker\(device.sharesLocally ? " on this Mac" : " on \(device.hostName)"). The old Mac mounts it like any file server, and Run drops each new build there."
      : "\(AppBrand.name) checks each step and fixes what it can. Once everything is ticked, Run builds for this Mac, copies the app over and opens it."
  }

  @ViewBuilder
  private func accessory(for step: SetupStep) -> some View {
    let busy = store.setupBusy.contains(device.id)
    switch (step.id, step.status) {
    case (.signIn, .needsAction):
      HStack(spacing: 8) {
        SecureField("Password", text: $password)
          .textFieldStyle(.roundedBorder)
          .onSubmit(installKey)
        Button("Install Key", systemImage: "key", action: installKey)
          .buttonStyle(.borderedProminent)
          .disabled(password.isEmpty || busy)
        if busy { ProgressView().controlSize(.small) }
      }
      .padding(.top, 4)
    case (.docker, .needsAction):
      HStack {
        if FileManager.default.fileExists(atPath: "/Applications/Docker.app") {
          Button("Open Docker") { NSWorkspace.shared.open(URL(fileURLWithPath: "/Applications/Docker.app")) }
        } else {
          Button("Get Docker Desktop") { NSWorkspace.shared.open(URL(string: "https://www.docker.com/products/docker-desktop/")!) }
        }
      }
      .padding(.top, 4)
    case (.server, .needsAction):
      HStack(spacing: 8) {
        if !step.tag.isEmpty {
          Button("Restart Server") { store.send(.restartServerTapped(id: device.id, container: step.tag)) }
            .disabled(busy)
        } else if device.sharesLocally {
          Button("Start Server") { store.send(.startServerTapped(device.id)) }
            .buttonStyle(.borderedProminent)
            .disabled(busy)
        }
        if busy { ProgressView().controlSize(.small) }
      }
      .padding(.top, 4)
    case (.folder, .needsAction):
      HStack(spacing: 8) {
        ForEach(step.sharedVolumes, id: \.name) { volume in
          if let folder = volume.folder {
            Button("Use “\(volume.name)”", systemImage: "externaldrive.connected.to.line.below") {
              store.send(.useSharedVolumeTapped(id: device.id, folder: folder, volumeName: volume.name))
            }
            .help("Copy builds into \(abbreviated(folder)), which the server shares as “\(volume.name)”")
          }
        }
      }
      .padding(.top, 4)
    case (.link, .failed), (.link, .pending):
      GetBeigeLinkButton().padding(.top, 4)
    default:
      EmptyView()
    }
  }

  private func installKey() {
    guard !password.isEmpty else { return }
    store.send(.installKeyTapped(id: device.id, password: password))
    password = ""
  }
}

private struct StepRow<Accessory: View>: View {
  let device: RealDevice
  let step: SetupStep
  let isLast: Bool
  @ViewBuilder let accessory: Accessory

  var body: some View {
    HStack(alignment: .firstTextBaseline, spacing: 12) {
      icon.frame(width: 18)
      VStack(alignment: .leading, spacing: 4) {
        HStack {
          Text(RealMacSetup.title(step.id, device: device))
            .fontWeight(step.status == .needsAction || step.status == .failed ? .semibold : .medium)
            .foregroundStyle(step.status == .pending ? .secondary : .primary)
          Spacer()
          // A server step's tag names its container, which the Restart button uses.
          if !step.tag.isEmpty, step.id != .server || step.status == .done {
            Text(step.tag).font(.caption).foregroundStyle(.tertiary)
          }
        }
        Text(step.detail.isEmpty ? RealMacSetup.placeholder(step.id, device: device) : step.detail)
          .font(.callout)
          .foregroundStyle(step.status == .failed ? Color.red : .secondary)
          .fixedSize(horizontal: false, vertical: true)
          .textSelection(.enabled)
        accessory
      }
    }
    .padding(.vertical, 13)
    .overlay(alignment: .bottom) {
      if !isLast { Divider() }
    }
  }

  @ViewBuilder
  private var icon: some View {
    switch step.status {
    case .pending: Image(systemName: "circle").foregroundStyle(.quaternary)
    case .checking: ProgressView().controlSize(.small)
    case .done: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
    case .needsAction: Image(systemName: "smallcircle.filled.circle").foregroundStyle(Color.accentColor)
    case .failed: Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.red)
    }
  }
}

/// How to mount the volume on the old Mac, with the address to type.
private struct ChooserInstructions: View {
  let device: RealDevice

  var body: some View {
    let address = RealMacSetup.serverAddress(device) ?? device.hostName
    HStack(alignment: .top, spacing: 16) {
      VStack(alignment: .leading, spacing: 8) {
        Text("Connect from the old Mac").font(.headline)
        instruction(1, "Open the Chooser from the Apple menu and click AppleShare.")
        instruction(2, "Click Server IP Address… and type the address on the right.")
        instruction(3, "Connect as Guest, then choose the “\(device.volumeName)” volume.")
        Text("Tick the volume’s checkbox in the Chooser so it mounts every time the Mac starts up.")
          .font(.caption)
          .foregroundStyle(.tertiary)
          .padding(.leading, 26)
          .fixedSize(horizontal: false, vertical: true)
      }
      Spacer(minLength: 0)
      VStack(alignment: .leading, spacing: 10) {
        field("Server IP address", address, large: true)
        field("Volume", device.volumeName)
      }
      .padding(14)
      .frame(width: 210, alignment: .leading)
      .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 12))
    }
    .padding(18)
    .background(.background.opacity(0.8), in: RoundedRectangle(cornerRadius: 14))
    .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color.primary.opacity(0.1)))
  }

  private func instruction(_ number: Int, _ text: String) -> some View {
    HStack(alignment: .firstTextBaseline, spacing: 8) {
      Text("\(number)")
        .font(.caption2.weight(.semibold))
        .foregroundStyle(Color.accentColor)
        .frame(width: 18, height: 18)
        .background(Color.accentColor.opacity(0.12), in: Circle())
      Text(text).font(.callout).fixedSize(horizontal: false, vertical: true)
    }
  }

  private func field(_ label: String, _ value: String, large: Bool = false) -> some View {
    VStack(alignment: .leading, spacing: 2) {
      Text(label.uppercased()).font(.caption2.weight(.semibold)).foregroundStyle(.tertiary)
      HStack {
        Text(value)
          .font(.system(large ? .title2 : .body, design: .monospaced).weight(large ? .semibold : .regular))
          .textSelection(.enabled)
        Spacer()
        Button("Copy", systemImage: "doc.on.doc") {
          NSPasteboard.general.clearContents()
          NSPasteboard.general.setString(value, forType: .string)
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
      }
    }
  }
}

/// Builds Beige Link and shows it in the Finder, ready to copy to the old
/// Mac: the app for AppleShare, MacBinary, or an 800K floppy image.
private struct GetBeigeLinkButton: View {
  @Shared(.devices) private var devices
  @State private var progress: String?
  @State private var failure: String?
  @State private var done: String?

  /// AppleShare volumes Code Beige can copy to, keeping the resource fork.
  private var shares: [RealDevice] { devices.realDevices.filter { $0.transport == .appleShare } }

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack(spacing: 8) {
        Button("Get \(AppBrand.linkName)", systemImage: "arrow.down.app") { build(copyingTo: nil) }
          .disabled(progress != nil)
        ForEach(shares) { share in
          Button("Copy to “\(share.volumeName)”", systemImage: "externaldrive.connected.to.line.below") { build(copyingTo: share) }
            .disabled(progress != nil)
            .help("Build \(AppBrand.linkName) and put it on the \(share.volumeName) AppleShare volume, resource fork and all")
        }
        if let progress {
          ProgressView().controlSize(.small)
          Text(progress).font(.caption).foregroundStyle(.secondary)
        }
      }
      Text(failure ?? done ?? "Copy it to the Mac once: on an AppleShare volume, as MacBinary, or on the 800K disk image. Open it there, and put it in Startup Items to have it always running.")
        .font(.caption)
        .foregroundStyle(failure == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(.red))
        .fixedSize(horizontal: false, vertical: true)
    }
  }

  private func build(copyingTo share: RealDevice?) {
    progress = "Building…"
    failure = nil
    done = nil
    Task {
      do {
        let report: @Sendable (String) async -> Void = { line in await MainActor.run { progress = line } }
        let result = try await LinkInstaller.build(log: report)
        if let share {
          done = try await LinkInstaller.copy(result, to: share, log: report)
        } else {
          NSWorkspace.shared.activateFileViewerSelecting([result.application, result.macBinary, result.diskImage])
        }
      } catch {
        failure = error.localizedDescription
      }
      progress = nil
    }
  }
}
