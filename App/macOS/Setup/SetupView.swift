import AppKit
import BeigeEnvironment
import BeigeKit
import DesignSystem
import InspectorKit
import SwiftUI

struct SetupView: View {
  @Bindable var model: SetupModel
  @Environment(\.design) private var ds
  @Environment(\.openWindow) private var openWindow

  var body: some View {
    HStack(spacing: 0) {
      sidebar.frame(width: 200)
      Divider()
      VStack(spacing: 0) {
        ScrollView {
          VStack(alignment: .leading, spacing: 20) {
            content
            if let issue = model.issue, model.page != .check {
              SetupMessage(issue, icon: "exclamationmark.triangle", warning: true)
            }
          }
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(.horizontal, 32).padding(.top, 28).padding(.bottom, 24)
        }
        Divider()
        footer.padding(.horizontal, 24).frame(height: 68)
          .background(ds.colors.backgroundSecondary)
      }
      .background(ds.colors.background)
    }
    .foregroundStyle(ds.colors.textPrimary)
    .font(.system(size: 13))
    .frame(width: 900, height: 616)
    .background(ds.colors.background)
    .task {
      await model.prepare()
      while !Task.isCancelled {
        do { try await Task.sleep(for: .seconds(3)) } catch { break }
        await model.refresh()
      }
    }
    .sheet(isPresented: $model.showingPrompt) {
      SetupTextSheet(title: "Full setup prompt", text: model.fullPrompt) {
        model.copyPrompt(); model.showingPrompt = false
      }
    }
    .sheet(isPresented: $model.showingDetails) {
      SetupTextSheet(title: "Setup details", text: model.details, export: { SetupDiagnostics.export(model: model) }) { model.copyPrompt(diagnostic: true) }
    }
    .sheet(isPresented: $model.showingUninstall) { uninstallSheet }
  }

  private var sidebar: some View {
    VStack(alignment: .leading, spacing: 24) {
      VStack(alignment: .leading, spacing: 10) {
        Image(systemName: "macwindow").font(.system(size: 29)).foregroundStyle(ds.colors.accent)
        Text(AppBrand.name).font(.system(size: 21, weight: .semibold))
        Text("Your Classic Mac workspace").font(.system(size: 11)).foregroundStyle(ds.colors.textSecondary)
      }.padding(.top, 28)
      VStack(spacing: 5) {
        nav("Welcome", icon: "hand.wave", page: .welcome)
        nav("Mac system", icon: "externaldrive", page: .system)
        nav("Agent setup", icon: "sparkles", page: .prompt)
        nav("Check setup", icon: "checkmark.circle", page: .check)
        nav("Ready", icon: "flag.checkered", page: .ready)
        if model.updateCount > 0 || model.page == .updates {
          nav("Updates", icon: "arrow.triangle.2.circlepath", page: .updates, badge: model.updateCount)
        }
      }
      Spacer()
      Button { model.showingDetails = true } label: {
        Label("Setup help & details", systemImage: "questionmark.circle")
      }.buttonStyle(.plain).foregroundStyle(ds.colors.textSecondary)
      Button { Task { await model.reviewUninstall() } } label: {
        Label("Reset or uninstall…", systemImage: "arrow.counterclockwise")
      }.buttonStyle(.plain).foregroundStyle(ds.colors.textSecondary)
        .disabled(model.busy)
    }.padding(.horizontal, 18).padding(.bottom, 24)
      .frame(maxHeight: .infinity).background(ds.colors.backgroundSecondary)
  }

  private func nav(_ title: String, icon: String, page: SetupModel.Page, badge: Int = 0) -> some View {
    let selected = model.page == page || (model.page == .sdk && page == .prompt)
    return Button {
      if page == .check { Task { await model.refresh(navigate: true) } }
      else { model.page = page }
    } label: {
      HStack(spacing: 10) {
        Image(systemName: icon).frame(width: 17)
        Text(title).fontWeight(selected ? .semibold : .regular)
        Spacer(minLength: 0)
        if badge > 0 {
          Text("\(badge)").font(.system(size: 10, weight: .semibold)).foregroundStyle(.white)
            .padding(.horizontal, 6).padding(.vertical, 1).background(.orange, in: Capsule())
        }
      }.padding(.horizontal, 10).frame(height: 34)
        .foregroundStyle(selected ? ds.colors.accent : ds.colors.textSecondary)
        .background(selected ? ds.colors.accent.opacity(0.1) : .clear, in: RoundedRectangle(cornerRadius: 7))
        .contentShape(Rectangle())
    }.buttonStyle(.plain)
      .disabled(page == .ready && !model.verified)
      .accessibilityAddTraits(selected ? .isSelected : [])
  }

  @ViewBuilder private var content: some View {
    switch model.page {
    case .welcome: welcome
    case .prompt: prompt
    case .check: checks
    case .system: system
    case .ready: ready
    case .sdk: sdk
    case .updates: updatesPage
    }
  }

  private var updatesPage: some View {
    VStack(alignment: .leading, spacing: 16) {
      let count = model.updateCount
      SetupHeading(
        count == 0 ? "Everything is up to date" : count == 1 ? "1 tool needs updating" : "\(count) tools need updating",
        detail: count == 0
          ? "This Mac's tools match what this \(AppBrand.name) expects."
          : "This \(AppBrand.name) expects newer tools than this Mac has. Projects open as usual, but builds can fail or miss features until you update.")
      VStack(spacing: 0) {
        ForEach(ToolUpdate.Kind.allCases, id: \.self) { kind in
          if let update = model.updates.first(where: { $0.kind == kind }) {
            SetupRow(update.name, detail: update.detail, icon: symbol(kind), status: "Update", state: .failed)
          } else if kind != .sdk || SetupLocations.manifest?.isManagedSDK == true {
            SetupRow(name(kind), detail: "Matches this \(AppBrand.name)", icon: symbol(kind), status: "Up to date", state: .passed)
          } else {
            SetupRow(name(kind), detail: "Your checkout: \(AppBrand.name) leaves it to you", icon: symbol(kind), status: "Checkout", state: .passed)
          }
        }
        ForEach(model.outdatedLinks) { device in
          SetupRow(
            "\(AppBrand.linkName) on \(device.name)",
            detail: "Version \(device.linkVersion ?? 0) on the Mac, \(AppBrand.name) has \(LinkUpdates.shared.latest ?? 0) · updates over the network",
            icon: "antenna.radiowaves.left.and.right", status: model.updating ? "Waiting" : "Update", state: model.updating ? .running : .failed)
        }
      }
      if model.updating {
        SetupMessage(model.updateProgress, icon: "hourglass")
      } else {
        SetupMessage("Updating keeps your projects, emulator disk, ROMs and shared folders. An SDK checkout you develop in is never changed.", icon: "checkmark.shield")
      }
    }
  }

  private func name(_ kind: ToolUpdate.Kind) -> String {
    switch kind {
    case .toolchain: "Retro68 toolchain"
    case .emulator: "BasiliskII emulator"
    case .sdk: "Classic SDK"
    }
  }

  private func symbol(_ kind: ToolUpdate.Kind) -> String {
    switch kind {
    case .toolchain: "hammer"
    case .emulator: "desktopcomputer"
    case .sdk: "shippingbox"
    }
  }

  private var welcome: some View {
    VStack(alignment: .leading, spacing: 22) {
      SetupHeading("Welcome to \(AppBrand.name)", detail: "Design a Classic Mac app, then build and run it with a little help from your AI agent.")
      VStack(spacing: 0) {
        SetupRow("Design your interface", detail: "Create your app with reusable Classic SDK components.", icon: "rectangle.3.group")
        SetupRow("Build your first app", detail: "Your agent prepares Retro68 and the development tools.", icon: "hammer")
        SetupRow("Run it in a Classic Mac", detail: "Launch the sample in your own BasiliskII workspace.", icon: "desktopcomputer")
      }
      SetupMessage("You’ll need an AI coding agent. To run apps in the emulator, add a Macintosh ROM and a System disk or installer, now or later.", icon: "info.circle")
      HStack {
        Text("Already set up?").foregroundStyle(ds.colors.textSecondary)
        Button("Check this Mac") { Task { await model.refresh(navigate: true) } }.buttonStyle(.link)
        Button("Choose installation…") { model.choose("environment") }.buttonStyle(.link)
      }
      Button { model.page = .sdk } label: {
        Label("For SDK development", systemImage: "chevron.right").font(.system(size: 12))
      }.buttonStyle(.plain).foregroundStyle(ds.colors.textSecondary)
    }
  }

  private var prompt: some View {
    VStack(alignment: .leading, spacing: 20) {
      SetupHeading("Give your agent the setup prompt", detail: "Copy the prompt and paste it into the AI coding agent you use on this Mac. Your agent will handle installation and verification.")
      VStack(alignment: .leading, spacing: 14) {
        Label("CODE BEIGE WORKSPACE SETUP", systemImage: "text.bubble").font(.system(size: 10, weight: .semibold)).foregroundStyle(ds.colors.textSecondary)
        Text("Set up \(AppBrand.name) on this Mac. Install the pinned tools, build the Classic SDK sample, verify the native preview, and run it in BasiliskII.\n\nPreserve existing projects and SDK edits. Ask me for my Macintosh ROM and system disk if needed.")
          .font(.system(size: 12, design: .monospaced)).lineSpacing(5)
        Divider()
        HStack {
          Text(model.localSDK ? "Local SDK checkout" : "Managed SDK · pinned tools").font(.system(size: 11)).foregroundStyle(ds.colors.textSecondary)
          Spacer()
          Button("View full prompt") { model.viewPrompt() }.buttonStyle(.link)
        }
      }.padding(18).background(ds.colors.backgroundSecondary, in: RoundedRectangle(cornerRadius: 9))
      SetupMessage("Your agent may ask you to finish a macOS installer or select your ROM and disk. Keep \(AppBrand.name) open to follow progress.", icon: "person.crop.circle")
      HStack {
        Text("Already handed it to your agent?").foregroundStyle(ds.colors.textSecondary)
        Button("Check setup") { Task { await model.refresh(navigate: true) } }.buttonStyle(.link)
      }
    }
  }

  private var checks: some View {
    VStack(alignment: .leading, spacing: 18) {
      SetupHeading(model.failure == nil ? "Preparing your workspace" : "Let’s finish your setup",
                   detail: model.failure == nil ? "Keep working with your agent. \(AppBrand.name) checks the results as they become available." : "One step needs attention. Give your agent the diagnostic, then check again.")
      environmentRows
      if model.report?.steps["system-install"]?.status == "running" {
        SetupMessage(
          "The emulator is open, starting up from \(model.installerVolume ?? "the installer") with a blank Macintosh HD. In it: open the installer, choose Macintosh HD and click Install. When it’s done, choose Shut Down from the Special menu. Setup carries on when the emulator closes. Stuck? Ask your agent: it can see the emulator’s screen.",
          icon: "play.display")
      }
      if let failure = model.failure {
        SetupMessage(failure, icon: "exclamationmark.triangle", warning: true)
        Button("View diagnostic details") { model.showingDetails = true }.buttonStyle(.link)
      } else {
        HStack(spacing: 12) {
          if model.report?.steps.values.contains(where: { $0.status == "running" }) == true { ProgressView().controlSize(.small) }
          Text(model.report == nil ? "Waiting for your agent to start setup." : "Watching for setup updates…")
            .foregroundStyle(ds.colors.textSecondary)
        }.padding(.top, 8)
        SetupMessage("The first compiler build can take a while. Completed steps are reused when your agent reruns setup.", icon: "clock")
      }
      if model.copied { Label("Prompt copied — paste it into your agent", systemImage: "checkmark").foregroundStyle(ds.colors.success) }
      Button("Choose an existing installation…") { model.choose("environment") }.buttonStyle(.link)
    }
  }

  private var environmentRows: some View {
    VStack(spacing: 0) {
      statusRow("Classic SDK", detail: model.localSDK ? model.sdkPath : "Reusable Classic Mac components", icon: "shippingbox", step: "sdk")
      statusRow("Retro68 compiler", detail: "Build your app for a 68k Macintosh", icon: "hammer", step: "retro68")
      statusRow("Native preview", detail: "Compile, load, render, and test the preview", icon: "macwindow", step: "native-preview")
      statusRow("BasiliskII", detail: "Build the \(AppBrand.name) macemu fork", icon: "desktopcomputer", step: "macemu")
      if model.installerVolume != nil || model.report?.steps["system-install"] != nil || model.machineReceipt?.installerName != nil {
        statusRow("Install the System", detail: "From \(model.installerVolume ?? model.machineReceipt?.installerName ?? "the installer") onto Macintosh HD, in the emulator",
                  icon: "opticaldisc", status: model.systemInstallStatus)
      }
      statusRow("Sample app", detail: "Build and verify the app’s event loop", icon: "play.rectangle", step: "sample-launch")
      if let steps = model.report?.steps, steps["link-build"] != nil || steps["beige-link"] != nil {
        linkRow(steps["beige-link"]?.status ?? (steps["link-build"]?.status == "running" ? "running" : nil))
      }
    }
  }

  /// Setup passes without Beige Link (Run types at the Finder instead), so it's never a failure here.
  private func linkRow(_ status: String?) -> some View {
    SetupRow(AppBrand.linkName,
             detail: status == "failed" ? "Not set up: Run types at the Finder instead. Set it up from Devices" : "Opens in the emulator at startup, so Run sends apps through it",
             icon: "link",
             status: status == "passed" ? "Passed" : status == "failed" ? "Not set up" : status == "running" ? "Working" : "Waiting",
             state: status == "passed" ? .passed : status == "running" ? .running : .waiting)
  }

  private func statusRow(_ title: String, detail: String, icon: String, step: String) -> some View {
    statusRow(title, detail: detail, icon: icon, status: model.report?.steps[step]?.status)
  }

  private func statusRow(_ title: String, detail: String, icon: String, status: String?) -> some View {
    SetupRow(title, detail: detail, icon: icon,
                    status: status == "passed" ? "Passed" : status == "failed" ? "Needs attention" : status == "running" ? "Working" : "Waiting",
                    state: status == "passed" ? .passed : status == "failed" ? .failed : status == "running" ? .running : .waiting)
  }

  private var system: some View {
    VStack(alignment: .leading, spacing: 16) {
      SetupHeading("Add your Mac’s ROM and System disk",
                   detail: "The emulator needs both to start up. Drop them here and they’re checked straight away, so setup won’t stop at the end.")
      HStack(alignment: .top, spacing: 16) {
        SetupDropWell(
          title: "Macintosh ROM", icon: "cpu", path: model.romPath,
          emptyDetail: "Drop a ROM file here\n512 KB or 1 MB, from a IIci or later",
          state: {
            switch model.romCheck {
            case .ok(let summary): .checked("✓ " + summary + "\nReady for the emulator")
            case .problem(let message): .problem(message)
            case nil: .empty
            }
          }(),
          drop: model.setROM, choose: { model.choose("rom") })
        SetupDropWell(
          title: "Startup disk or installer", icon: "externaldrive", path: model.diskPath,
          emptyDetail: "Drop a hard disk that starts up,\nor an install CD or floppy image",
          state: {
            switch model.diskCheck {
            case .startup(let volume, let bytes):
              .checked("✓ Starts up: \(volume), \(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .binary))\nUsed as it is, nothing to install")
            case .installer(let volume, let medium):
              .checked("✓ \(medium == .cd ? "Install CD" : "Installer"): \(volume)\nInstalls onto a new hard disk")
            case .problem(let message): .problem(message)
            case nil: .empty
            }
          }(),
          checkedIcon: model.installerVolume != nil ? "opticaldisc" : nil,
          drop: model.setDisk, choose: { model.choose("disk") })
      }
      if model.installerVolume != nil {
        VStack(alignment: .leading, spacing: 10) {
          HStack(spacing: 10) {
            Image(systemName: "internaldrive").font(.system(size: 18)).foregroundStyle(ds.colors.textSecondary)
            VStack(alignment: .leading, spacing: 3) {
              Text("New hard disk").fontWeight(.semibold)
              Text("Macintosh HD · HFS · empty").font(.system(size: 11)).foregroundStyle(ds.colors.textSecondary)
            }
            Spacer()
            Picker("Size", selection: $model.diskSizeMB) {
              Text("250 MB").tag(250)
              Text("500 MB").tag(500)
              Text("1 GB").tag(1024)
              Text("2 GB").tag(2048)
            }.pickerStyle(.segmented).labelsHidden().frame(width: 300)
              .onChange(of: model.diskSizeMB) { model.saveChoices() }
          }
          Text("500 MB holds the System and plenty of apps. Bigger disks use bigger blocks, so small files take more room.")
            .font(.system(size: 11)).foregroundStyle(ds.colors.textSecondary).fixedSize(horizontal: false, vertical: true)
        }.padding(.vertical, 14).padding(.horizontal, 16)
          .background(ds.colors.backgroundSecondary, in: RoundedRectangle(cornerRadius: 8))
          .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(ds.colors.textPrimary.opacity(0.1)))
      }
      if let volume = model.installerVolume {
        SetupMessage("After the build, the emulator starts up from \(volume) with Macintosh HD attached, and you run the installer. Your agent can see the screen if you get stuck.", icon: "play.display")
        if model.romReady { installNow }
      } else if case .startup = model.diskCheck {
        SetupMessage("No install needed. Once the build is done, the emulator starts up from a private copy of this disk. Your original stays where it is.", icon: "checkmark.circle")
      } else {
        SetupMessage("Setup works from private copies. Your original files stay where they are.", icon: "doc.on.doc")
      }
      DisclosureGroup {
        VStack(alignment: .leading, spacing: 6) {
          Text("ROM: copy it from a Mac you own, a IIci or later (LC, Quadra, Centris, Performa). There’s no legal download.")
          Text("System disk: a disk that already starts up, or an install CD or floppy image you own. If it’s an installer, \(AppBrand.name) makes the hard disk to install onto.")
          Text("Without them you can still design, build and preview. Running in the emulator waits until you add them.")
        }.font(.system(size: 12)).foregroundStyle(ds.colors.textSecondary).fixedSize(horizontal: false, vertical: true)
          .padding(.top, 6)
      } label: {
        HStack(spacing: 8) {
          Text("Don’t have them?").fontWeight(.medium)
          Text("Both are optional").font(.system(size: 11)).foregroundStyle(ds.colors.textSecondary)
        }
      }
    }
  }

  /// Install Now: the emulator part of setup straight away, without the agent.
  private var installNow: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack(spacing: 12) {
        VStack(alignment: .leading, spacing: 3) {
          Text("Or install it now, without your agent").fontWeight(.medium)
          Text("Builds the emulator if it isn’t built yet, makes Macintosh HD and opens the installer.")
            .font(.system(size: 11)).foregroundStyle(ds.colors.textSecondary).fixedSize(horizontal: false, vertical: true)
        }
        Spacer()
        if model.installing { ProgressView().controlSize(.small) }
        SetupAction(model.installDone ? "Install Again" : "Install Now") {
          if model.machineExists { model.showingReplaceMachine = true } else { Task { await model.installNow(replace: false) } }
        }.disabled(model.installing || model.bundleURL == nil)
      }
      if let error = model.installError {
        Label(error, systemImage: "exclamationmark.triangle").font(.system(size: 12)).foregroundStyle(ds.colors.error)
          .fixedSize(horizontal: false, vertical: true)
        Button("View setup’s output") { model.showingDetails = true }.buttonStyle(.link).font(.system(size: 12))
      } else if !model.installProgress.isEmpty {
        Label(model.installProgress, systemImage: model.installDone ? "checkmark.circle" : "hourglass")
          .font(.system(size: 12)).foregroundStyle(model.installDone ? ds.colors.success : ds.colors.textPrimary)
          .fixedSize(horizontal: false, vertical: true)
      }
    }
    .alert("Replace this workspace’s Mac?", isPresented: $model.showingReplaceMachine) {
      Button("Cancel", role: .cancel) {}
      Button("Replace") { Task { await model.installNow(replace: true) } }
    } message: {
      Text("Install Now makes a new Mac from the installer. Your current one, with its ROM and disk, is moved to a machine folder with today’s date in \(model.root.path), not deleted.")
    }
  }

  private var ready: some View {
    VStack(alignment: .leading, spacing: 16) {
      let withoutEmulator = model.report?.emulatorSkipped == true
      SetupHeading(withoutEmulator ? "Your workspace is ready" : "Your first app is ready",
                   detail: withoutEmulator
                     ? "The sample built and rendered in native preview. Add a ROM and System disk whenever you like to run apps in the emulator."
                     : "The sample built, rendered in native preview, and responded in BasiliskII. Start from one of \(AppBrand.name)'s sample apps, or open the one setup just built.")
      if let path = model.report?.launchProof?.screenshot, let image = NSImage(contentsOfFile: path) {
        Image(nsImage: image).resizable().interpolation(.none).scaledToFit().frame(maxWidth: .infinity, maxHeight: 190)
          .padding(10).background(ds.colors.backgroundSecondary, in: RoundedRectangle(cornerRadius: 8))
          .accessibilityLabel("Screenshot of the sample captured during successful emulator verification")
      }
      VStack(spacing: 0) {
        SetupRow("Build", detail: "Classic SDK + Retro68 sample compiled", icon: "hammer", status: "Verified", state: .passed)
        SetupRow("Preview", detail: "Loaded, rendered, accepted input, and resized", icon: "macwindow", status: "Verified", state: .passed)
        if withoutEmulator {
          SetupRow("Run", detail: "Add a ROM and System disk to run apps in the emulator", icon: "desktopcomputer", status: "Not set up", state: .waiting)
        } else {
          SetupRow("Run", detail: "Two advancing sample event-loop heartbeats", icon: "desktopcomputer", status: "Verified", state: .passed)
          if let status = model.report?.steps["beige-link"]?.status { linkRow(status) }
        }
      }
      if withoutEmulator {
        Button("Add a ROM and System disk…") { model.page = .system }.buttonStyle(.link)
      }
    }
  }

  private var sdk: some View {
    VStack(alignment: .leading, spacing: 22) {
      SetupHeading("Use your own SDK checkout", detail: "Develop \(AppBrand.name) apps and the Classic SDK together. Your projects build against the checkout you choose.")
      Picker("SDK source", selection: $model.localSDK) {
        Text("Managed SDK").tag(false)
        Text("Local checkout").tag(true)
      }.pickerStyle(.segmented).onChange(of: model.localSDK) { model.saveChoices() }
      if model.localSDK {
        SetupFileRow("Classic SDK checkout", path: model.sdkPath, placeholder: "Choose your classic-sdk folder", icon: "folder") { model.choose("sdk") }
        SetupMessage("Your checkout stays yours. Setup never resets, replaces, or commits it. SDK edits are picked up by subsequent builds.", icon: "lock.shield")
        SetupRow("SDK checkout", detail: "Requires cmake/ClassicApplications.cmake", icon: "checkmark.seal", status: model.sdkValid ? "Found" : "Choose folder", state: model.sdkValid ? .passed : .waiting)
      } else {
        SetupMessage("Use the versioned SDK bundled with \(AppBrand.name). You can switch to a local checkout here later.", icon: "shippingbox")
      }
      SetupRow("Development tools", detail: "Reuse the pinned Retro68 and BasiliskII installations", icon: "wrench.and.screwdriver")
    }
  }

  private var footer: some View {
    HStack(spacing: 10) {
      Group {
        if model.busy || model.updating { ProgressView().controlSize(.small) }
        else if let checked = model.checkedAt, model.page != .welcome {
          Text("Checked \(checked.formatted(date: .omitted, time: .shortened))")
        } else { Text("Set up once. Build something classic.") }
      }.font(.system(size: 11)).foregroundStyle(ds.colors.textSecondary)
      Spacer(minLength: 4)
      switch model.page {
      case .welcome:
        SetupAction("Not now") { SetupWindowController.shared.finish() }
        SetupAction("Set up with agent", prominent: true) {
          Task { if model.bundleURL == nil { await model.prepare() }; model.page = .system }
        }
      case .prompt:
        SetupAction("Back") { model.page = .system }
        SetupAction("Copy setup prompt", prominent: true) { model.copyPrompt() }.disabled(model.bundleURL == nil)
      case .check:
        SetupAction("Check again") { Task { await model.refresh(navigate: true) } }
        SetupAction(model.failure == nil ? "Copy prompt again" : "Copy diagnostic", prominent: true) { model.copyPrompt(diagnostic: model.failure != nil) }
      case .system:
        SetupAction("Skip for now") { model.skipSystem = true; model.page = .prompt }
        SetupAction("Continue", prominent: true) { model.skipSystem = false; model.saveChoices(); model.page = .prompt }
          .disabled(!model.romReady || !model.diskReady)
      case .ready:
        SetupAction("View setup details") { model.showingDetails = true }
        SetupAction("Open setup sample") { model.openSample() }
        SetupAction("Browse Sample Apps", prominent: true) {
          ProjectsModel.shared.section = .samples(.all)
          openWindow(id: "projects")
          SetupWindowController.shared.finish(showingProjects: false)
        }
      case .updates:
        SetupAction("Copy prompt for agent") { model.copyUpdatePrompt() }.disabled(model.updateCount == 0)
        SetupAction("Update All", prominent: true) { Task { await model.updateAll() } }
          .disabled(model.updateCount == 0 || model.updating)
      case .sdk:
        SetupAction("Back") { model.page = .welcome }
        SetupAction(model.localSDK ? "Use this checkout" : "Use managed SDK", prominent: true) { model.saveChoices(); model.page = .prompt }.disabled(!model.sdkValid)
      }
    }.disabled(model.busy)
  }

  private var uninstallSheet: some View {
    VStack(alignment: .leading, spacing: 18) {
      SetupHeading("Reset or uninstall \(AppBrand.name)’s tools", detail: "Review the exact paths below. This permanently removes the managed workspace, including sample edits and changes saved to its private emulator disk.")
      ScrollView { Text(model.uninstallPlan).font(.system(size: 11, design: .monospaced)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(12) }
        .frame(height: 220).background(ds.colors.backgroundSecondary, in: RoundedRectangle(cornerRadius: 8))
      Toggle("Also remove Homebrew packages installed by setup", isOn: $model.removeDependencies)
      SetupMessage("Packages used by other installed software are kept. Existing tools, Homebrew itself, Apple developer tools, external SDK checkouts, and original ROM/disk files are preserved.", icon: "lock.shield")
      HStack {
        if model.busy { ProgressView().controlSize(.small); Text("Removing the reviewed installation…") }
        Spacer()
        SetupAction("Cancel") { model.showingUninstall = false }.disabled(model.busy)
        Button("Remove installation", role: .destructive) { Task { await model.uninstall() } }
          .disabled(model.busy)
      }
    }.padding(28).frame(width: 650).background(ds.colors.background)
      .interactiveDismissDisabled(model.busy)
  }
}

// Shared components mirror the reusable setup components in Pen.
struct SetupHeading: View {
  let title: String
  let detail: String
  init(_ title: String, detail: String) { self.title = title; self.detail = detail }
  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      Text(title).font(.system(size: 26, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
      Text(detail).font(.system(size: 13)).foregroundStyle(.secondary).lineSpacing(4).fixedSize(horizontal: false, vertical: true)
    }
  }
}

struct SetupAction: View {
  let title: String
  var prominent = false
  let action: () -> Void
  @Environment(\.isEnabled) private var enabled
  init(_ title: String, prominent: Bool = false, action: @escaping () -> Void) {
    self.title = title; self.prominent = prominent; self.action = action
  }
  var body: some View {
    InspectorButton(title, isProminent: prominent, action: action).controlSize(.large)
      .padding(.vertical, 4).opacity(enabled ? 1 : 0.45)
  }
}

struct SetupMessage: View {
  let text: String
  let icon: String
  var warning = false
  @Environment(\.design) private var ds
  init(_ text: String, icon: String, warning: Bool = false) { self.text = text; self.icon = icon; self.warning = warning }
  var body: some View {
    HStack(alignment: .top, spacing: 10) {
      Image(systemName: icon).foregroundStyle(warning ? ds.colors.error : ds.colors.textSecondary)
      Text(text).font(.system(size: 12)).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
    }.padding(14).frame(maxWidth: .infinity, alignment: .leading)
      .background(warning ? ds.colors.error.opacity(0.1) : ds.colors.backgroundSecondary, in: RoundedRectangle(cornerRadius: 8))
  }
}

struct SetupRow: View {
  enum State { case passed, failed, running, waiting }
  let title: String
  let detail: String
  let icon: String
  var status: String? = nil
  var state: State = .waiting
  @Environment(\.design) private var ds
  init(_ title: String, detail: String, icon: String, status: String? = nil, state: State = .waiting) {
    self.title = title; self.detail = detail; self.icon = icon; self.status = status; self.state = state
  }
  var body: some View {
    HStack(spacing: 13) {
      Image(systemName: icon).font(.system(size: 18)).frame(width: 28).foregroundStyle(ds.colors.textSecondary)
      VStack(alignment: .leading, spacing: 5) {
        Text(title).fontWeight(.medium)
        Text(detail).font(.system(size: 11)).foregroundStyle(ds.colors.textSecondary).lineLimit(2).truncationMode(.middle)
      }
      Spacer(minLength: 8)
      if let status {
        HStack(spacing: 5) {
          if state == .running { ProgressView().controlSize(.mini) }
          else if state == .passed { Image(systemName: "checkmark.circle.fill") }
          else if state == .failed { Image(systemName: "exclamationmark.circle.fill") }
          Text(status).font(.system(size: 11, weight: .medium))
        }.foregroundStyle(state == .passed ? ds.colors.success : state == .failed ? ds.colors.error : ds.colors.textSecondary)
      }
    }.frame(minHeight: 60).accessibilityElement(children: .combine)
  }
}

struct SetupFileRow: View {
  let title: String
  let path: String
  let placeholder: String
  let icon: String
  let action: () -> Void
  @Environment(\.design) private var ds
  init(_ title: String, path: String, placeholder: String, icon: String, action: @escaping () -> Void) {
    self.title = title; self.path = path; self.placeholder = placeholder; self.icon = icon; self.action = action
  }
  var body: some View {
    HStack(spacing: 12) {
      Image(systemName: icon).font(.system(size: 20)).foregroundStyle(ds.colors.textSecondary)
      VStack(alignment: .leading, spacing: 6) {
        Text(title).fontWeight(.medium)
        Text(path.isEmpty ? placeholder : path).font(.system(size: 11)).foregroundStyle(ds.colors.textSecondary).lineLimit(2).truncationMode(.middle).help(path)
      }
      Spacer()
      SetupAction(path.isEmpty ? "Choose…" : "Change…", action: action)
    }.padding(16).background(ds.colors.backgroundSecondary, in: RoundedRectangle(cornerRadius: 8))
  }
}

/// A file well: drop a file on it or choose one, and it shows at once whether the file will
/// do (green), or what's wrong with it, said plainly (red). "Setup / Drop well" in Pen.
struct SetupDropWell: View {
  enum State: Equatable {
    case empty
    case checked(String)
    case problem(String)
  }
  let title: String
  let icon: String
  let path: String
  let emptyDetail: String
  let state: State
  var checkedIcon: String? = nil
  let drop: (URL) -> Void
  let choose: () -> Void
  @SwiftUI.State private var targeted = false
  @Environment(\.design) private var ds

  private var tint: Color {
    if targeted { return ds.colors.accent }
    switch state {
    case .empty: return ds.colors.textSecondary
    case .checked: return ds.colors.success
    case .problem: return ds.colors.error
    }
  }

  var body: some View {
    VStack(spacing: 6) {
      Image(systemName: targeted ? "arrow.down.to.line" : state == .empty ? icon : checkedIcon ?? icon)
        .font(.system(size: 26)).foregroundStyle(tint).frame(height: 32)
      Text(targeted ? "Release to add" : path.isEmpty ? title : URL(fileURLWithPath: path).lastPathComponent)
        .fontWeight(.semibold).lineLimit(1).truncationMode(.middle).help(path)
      Group {
        switch state {
        case .empty: Text(emptyDetail).foregroundStyle(ds.colors.textSecondary)
        case .checked(let text), .problem(let text): Text(text).foregroundStyle(tint).fontWeight(.medium)
        }
      }.font(.system(size: 11)).multilineTextAlignment(.center).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
      SetupAction(path.isEmpty ? "Choose…" : state == .empty || !isProblem ? "Change…" : "Choose another…", action: choose)
        .padding(.top, 4)
    }
    .padding(16).frame(maxWidth: .infinity, minHeight: 184)
    .background(targeted ? ds.colors.accent.opacity(0.12) : isProblem ? ds.colors.error.opacity(0.08) : ds.colors.backgroundSecondary,
                in: RoundedRectangle(cornerRadius: 8))
    .overlay(
      RoundedRectangle(cornerRadius: 8).strokeBorder(
        state == .empty && !targeted ? ds.colors.textSecondary.opacity(0.5) : tint,
        style: StrokeStyle(lineWidth: targeted ? 2 : 1.5, dash: state == .empty && !targeted ? [5, 4] : [])))
    .dropDestination(for: URL.self) { urls, _ in
      guard let url = urls.first, url.isFileURL else { return false }
      drop(url)
      return true
    } isTargeted: { targeted = $0 }
    .accessibilityElement(children: .combine)
  }

  private var isProblem: Bool { if case .problem = state { true } else { false } }
}

struct SetupTextSheet: View {
  let title: String
  let text: String
  var export: (() -> Void)? = nil
  let copy: () -> Void
  @Environment(\.dismiss) private var dismiss
  @Environment(\.design) private var ds
  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      Text(title).font(.title2.weight(.semibold))
      ScrollView { Text(text).font(.system(size: 12, design: .monospaced)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(12) }
        .background(ds.colors.backgroundSecondary, in: RoundedRectangle(cornerRadius: 8))
      HStack { if let export { SetupAction("Export diagnostics…", action: export) }; Spacer(); SetupAction("Done") { dismiss() }; SetupAction("Copy prompt", prominent: true, action: copy) }
    }.padding(24).frame(width: 680, height: 530).background(ds.colors.background)
  }
}

#Preview("Welcome") { SetupView(model: SetupModel()) }

#Preview("Mac system · empty") {
  let model = SetupModel()
  model.page = .system
  model.romPath = ""; model.diskPath = ""
  return SetupView(model: model)
}

#Preview("Mac system · install CD") {
  let model = SetupModel()
  model.page = .system
  model.romPath = "/Users/me/PERFORMA.ROM"; model.romCheck = .ok("1 MB, 32-bit clean")
  model.diskPath = "/Users/me/Mac OS 8.1 CD.iso"; model.diskCheck = .installer(volume: "Mac OS 8.1", medium: .cd)
  return SetupView(model: model)
}

#Preview("Mac system · problems") {
  let model = SetupModel()
  model.page = .system
  model.romPath = "/Users/me/MacII.ROM"
  model.romCheck = .problem("This ROM isn't 32-bit clean. The emulator needs one from a IIci or later (LC, Quadra, Centris, Performa).")
  model.diskPath = "/Users/me/Macintosh HD.dsk"; model.diskCheck = .startup(volume: "Macintosh HD", bytes: 1 << 30)
  return SetupView(model: model)
}
