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
        nav("Agent setup", icon: "sparkles", page: .prompt)
        nav("Check setup", icon: "checkmark.circle", page: .check)
        nav("Finish setup", icon: "externaldrive", page: .files)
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
      .disabled((page == .ready && !model.verified) || (page == .files && model.report?.passed("sample-build") != true))
      .accessibilityAddTraits(selected ? .isSelected : [])
  }

  @ViewBuilder private var content: some View {
    switch model.page {
    case .welcome: welcome
    case .prompt: prompt
    case .check: checks
    case .files: files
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
      SetupMessage("You’ll need an AI coding agent, a compatible Macintosh ROM, and a bootable System 7 or 8 disk.", icon: "info.circle")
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
      statusRow("Sample app", detail: "Build and verify the app’s event loop", icon: "play.rectangle", step: "sample-launch")
    }
  }

  private func statusRow(_ title: String, detail: String, icon: String, step: String) -> some View {
    let status = model.report?.steps[step]?.status
    return SetupRow(title, detail: detail, icon: icon,
                    status: status == "passed" ? "Passed" : status == "failed" ? "Needs attention" : status == "running" ? "Working" : "Waiting",
                    state: status == "passed" ? .passed : status == "failed" ? .failed : status == "running" ? .running : .waiting)
  }

  private var files: some View {
    VStack(alignment: .leading, spacing: 20) {
      SetupHeading("Add your Classic Mac system", detail: "The sample build is complete. Your agent needs a compatible ROM and bootable system disk to finish Run setup.")
      SetupFileRow("Macintosh ROM", path: model.romPath, placeholder: "32-bit-clean · 512 KB or 1 MB", icon: "cpu") { model.choose("rom") }
      SetupFileRow("System disk", path: model.diskPath, placeholder: "Bootable System 7 or 8 disk image", icon: "externaldrive") { model.choose("disk") }
      SetupMessage("Setup makes private copies in your \(AppBrand.name) workspace. Your original files and global emulator preferences stay intact.", icon: "doc.on.doc")
      SetupRow("Build", detail: "The sample compiled successfully", icon: "hammer", status: "Passed", state: .passed)
      SetupRow("Native preview", detail: "Independent load and rendering check", icon: "macwindow", status: model.report?.passed("native-preview") == true ? "Passed" : "Waiting", state: model.report?.passed("native-preview") == true ? .passed : .waiting)
      Text("After selecting files, copy the updated prompt to your agent to resume setup.").foregroundStyle(ds.colors.textSecondary)
    }
  }

  private var ready: some View {
    VStack(alignment: .leading, spacing: 16) {
      SetupHeading("Your first app is ready", detail: "The sample built, rendered in native preview, and responded in BasiliskII. Start from one of \(AppBrand.name)'s sample apps, or open the one setup just built.")
      if let path = model.report?.launchProof?.screenshot, let image = NSImage(contentsOfFile: path) {
        Image(nsImage: image).resizable().interpolation(.none).scaledToFit().frame(maxWidth: .infinity, maxHeight: 190)
          .padding(10).background(ds.colors.backgroundSecondary, in: RoundedRectangle(cornerRadius: 8))
          .accessibilityLabel("Screenshot of the sample captured during successful emulator verification")
      }
      VStack(spacing: 0) {
        SetupRow("Build", detail: "Classic SDK + Retro68 sample compiled", icon: "hammer", status: "Verified", state: .passed)
        SetupRow("Preview", detail: "Loaded, rendered, accepted input, and resized", icon: "macwindow", status: "Verified", state: .passed)
        SetupRow("Run", detail: "Two advancing sample event-loop heartbeats", icon: "desktopcomputer", status: "Verified", state: .passed)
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
          Task { if model.bundleURL == nil { await model.prepare() }; model.page = .prompt }
        }
      case .prompt:
        SetupAction("Back") { model.page = .welcome }
        SetupAction("Copy setup prompt", prominent: true) { model.copyPrompt() }.disabled(model.bundleURL == nil)
      case .check:
        SetupAction("Check again") { Task { await model.refresh(navigate: true) } }
        SetupAction(model.failure == nil ? "Copy prompt again" : "Copy diagnostic", prominent: true) { model.copyPrompt(diagnostic: model.failure != nil) }
      case .files:
        SetupAction("Continue without Run") { SetupWindowController.shared.finish() }
        SetupAction("Copy updated prompt", prominent: true) { model.copyPrompt() }.disabled(model.romPath.isEmpty || model.diskPath.isEmpty)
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
