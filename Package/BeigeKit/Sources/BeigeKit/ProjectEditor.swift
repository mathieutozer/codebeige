import BeigeEnvironment
import BeigeModels
import ComposableArchitecture
import DesignSystem
import InspectorKit
import SwiftUI

public enum ProjectEditorTab: String, CaseIterable, Sendable {
  case general = "General"
  case buildSettings = "Build Settings"
}

/// The App item's editor: identity and memory, and how the project builds.
struct ProjectEditorView: View {
  @Bindable var store: StoreOf<BeigeFeature>
  @Environment(\.design) var ds

  var body: some View {
    VStack(spacing: 0) {
      Picker("Tab", selection: $store.projectEditorTab) {
        ForEach(ProjectEditorTab.allCases, id: \.self) { Text($0.rawValue).tag($0) }
      }
      .pickerStyle(.segmented)
      .labelsHidden()
      .fixedSize()
      .padding(.vertical, 10)
      Divider()
      switch store.projectEditorTab {
      case .general: GeneralTab(store: store)
      case .buildSettings: BuildSettingsTab(store: store)
      }
    }
    .background(ds.colors.background)
  }
}

// MARK: - General

private struct GeneralTab: View {
  let store: StoreOf<BeigeFeature>
  @Environment(\.design) var ds

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 18) {
        if store.generatesResources {
          group("Identity") {
            row("Display Name") {
              TextField("", text: Binding(get: { store.appInfo.name }, set: { store.send(.appInfoNameChanged($0)) }))
                .frame(width: 220)
            }
            row("Product", note: store.product.systemFolder.map { "Run installs it in the \($0) folder" } ?? "Run launches it") {
              Picker("", selection: Binding(get: { store.product }, set: { store.send(.productChanged($0)) })) {
                ForEach(ProductKind.allCases, id: \.self) { Text($0.title).tag($0) }
              }
              .labelsHidden()
              .frame(width: 180)
            }
            row("Creator", note: "Four characters, unique to this app") {
              TextField(
                "", text: Binding(get: { store.appInfo.creator }, set: { store.send(.appInfoCreatorChanged(String($0.prefix(4)))) })
              )
              .font(.system(.body, design: .monospaced))
              .frame(width: 70)
            }
          }
          sdkGroup
          group("Memory (SIZE)") {
            row("Preferred Size") { megabytes(store.appInfo.preferredMemory) { store.send(.appInfoPreferredMemoryChanged($0)) } }
            row("Minimum Size") { megabytes(store.appInfo.minimumMemory) { store.send(.appInfoMinimumMemoryChanged($0)) } }
          }
          PackagesSection(store: store)
        } else {
          group("Identity") {
            row("Display Name") {
              TextField("", text: Binding(get: { store.appInfo.name }, set: { store.send(.appInfoNameChanged($0)) }))
                .frame(width: 220)
            }
            row("Product", note: store.product.systemFolder.map { "Run installs it in the \($0) folder" } ?? "Run launches it") {
              Picker("", selection: Binding(get: { store.product }, set: { store.send(.productChanged($0)) })) {
                ForEach(ProductKind.allCases, id: \.self) { Text($0.title).tag($0) }
              }
              .labelsHidden()
              .frame(width: 180)
            }
          }
          sdkGroup
          Label(
            "This app keeps its own Rez files, so its creator, memory sizes, menus and windows come from those. \(AppBrand.name) builds it with Workspace Setup’s toolchain, against the open Toolbox interfaces with the Classic SDK’s compatibility headers, and runs and deploys it like any other project.",
            systemImage: "info.circle"
          )
          .font(.callout)
          .foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
        }
      }
      .textFieldStyle(.roundedBorder)
      .frame(maxWidth: 620, alignment: .leading)
      .padding(24)
      .frame(maxWidth: .infinity, alignment: .leading)
    }
  }

  /// The Classic SDK version the document pins, what it builds with, and the
  /// one change worth offering (SDKPinSummary decides).
  private var sdkGroup: some View {
    let manifest = SetupLocations.manifest
    let summary = SDKPinSummary.make(pin: store.sdk, manifest: manifest)
    return group("Classic SDK") {
      row("Pinned to") {
        Text(summary.pinned ?? "Not pinned").foregroundStyle(summary.pinned == nil ? .secondary : .primary)
      }
      row("Builds with") {
        if !summary.isSetUp {
          Text("Set up \(AppBrand.name) to build").foregroundStyle(.secondary)
        } else if let sdk = summary.buildsWith {
          let kind = sdk.isDefault && manifest?.isManagedSDK != true ? "your checkout" : "managed"
          Text("\(sdk.version.description) · \(kind)").help(sdk.root)
        } else if let problem = summary.problem {
          Text(problem).font(.caption).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
        }
      }
      switch summary.action {
      case let .pin(version):
        row("") { Button("Pin to \(version.description)") { store.send(.sdkPinChanged(version.description)) } }
      case let .use(version):
        row("") { Button("Use \(version.description)") { store.send(.sdkPinChanged(version.description)) } }
      case nil:
        EmptyView()
      }
    }
  }

  private func group<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      Text(title).font(.headline)
      VStack(alignment: .leading, spacing: 10) { content() }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.primary.opacity(0.07)))
    }
  }

  private func row<Field: View>(_ label: String, note: String? = nil, @ViewBuilder field: () -> Field) -> some View {
    HStack(spacing: 12) {
      Text(label).foregroundStyle(.secondary).frame(width: 130, alignment: .trailing)
      field()
      if let note { Text(note).font(.caption).foregroundStyle(.tertiary) }
    }
  }

  private func megabytes(_ bytes: Int, set: @escaping (Int) -> Void) -> some View {
    let value = max(1, Int((Double(bytes) / 1_048_576).rounded()))
    return Stepper(value: Binding(get: { value }, set: { set($0 * 1_048_576) }), in: 1...256) {
      Text("\(value) MB").monospacedDigit().frame(width: 60, alignment: .leading)
    }
    .fixedSize()
  }
}

// MARK: - Packages

/// Other people's Classic code the app builds with, pinned to a commit.
private struct PackagesSection: View {
  let store: StoreOf<BeigeFeature>
  @State private var catalog: [PackageCatalogEntry] = []
  @State private var addingURL = false
  @State private var url = ""
  @State private var working: String?
  @State private var problem: String?
  /// Each package repository's newest commit, checked when the tab opens,
  /// so the row can say whether there's anything to update to.
  @State private var latest: [String: String] = [:]
  @State private var checkFailed: Set<String> = []

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack {
        Text("Packages").font(.headline)
        Spacer()
        if working != nil { ProgressView().controlSize(.small) }
        Menu {
          ForEach(catalog.filter { entry in !store.packages.contains { $0.name == entry.name } }) { entry in
            Button(entry.name) { add(entry.reference) }
          }
          if !catalog.isEmpty { Divider() }
          Button("Add from URL…") { addingURL = true }
        } label: {
          Label("Add Package", systemImage: "plus")
        }
        .menuStyle(.button)
        .fixedSize()
        .disabled(working != nil)
      }
      if addingURL {
        HStack {
          TextField("https://github.com/owner/repository", text: $url)
            .textFieldStyle(.roundedBorder)
            .onSubmit(addFromURL)
          Button("Add", action: addFromURL).disabled(url.isEmpty)
          Button("Cancel") { addingURL = false; url = "" }
        }
      }
      if let problem {
        Label(problem, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange)
      }
      if store.packages.isEmpty {
        Text("Packages are other people’s Classic code, fetched from git at a pinned commit and built with the app. MacHTTPS, for example, adds HTTPS.")
          .font(.callout)
          .foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
          .padding(14)
          .frame(maxWidth: .infinity, alignment: .leading)
          .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 10))
      } else {
        VStack(spacing: 0) {
          ForEach(store.packages) { package in
            packageRow(package)
            if package != store.packages.last { Divider() }
          }
        }
        .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.primary.opacity(0.07)))
      }
    }
    .task { catalog = PackageCatalog.entries() }
    .task(id: store.packages.map(\.url).joined(separator: " ")) { await checkForUpdates() }
  }

  private func packageRow(_ package: PackageReference) -> some View {
    let entry = PackageCatalog.entry(for: package, in: catalog)
    return VStack(alignment: .leading, spacing: 5) {
      HStack(alignment: .firstTextBaseline) {
        Image(systemName: "shippingbox").foregroundStyle(Color.accentColor)
        Text(package.name).fontWeight(.semibold)
        Text(package.shortRevision).font(.caption.monospaced()).foregroundStyle(.secondary)
        Spacer()
        updateControl(package)
        Button("Remove", systemImage: "minus.circle") { remove(package) }
          .labelStyle(.iconOnly)
          .buttonStyle(.borderless)
      }
      if let summary = entry?.summary { Text(summary).font(.callout).foregroundStyle(.secondary) }
      Link(package.url, destination: URL(string: package.url) ?? URL(fileURLWithPath: "/"))
        .font(.caption)
      if !package.products.isEmpty {
        Text("Links " + package.products.joined(separator: ", "))
          .font(.caption.monospaced())
          .foregroundStyle(.secondary)
      }
      if let entry {
        Text(entry.license).font(.caption).foregroundStyle(.tertiary)
        ForEach(entry.notes, id: \.self) { note in
          Label(note, systemImage: "info.circle").font(.caption).foregroundStyle(.secondary)
        }
      } else if package.recipe == nil {
        Label("No \(AppBrand.name) recipe: the package needs its own codebeige-package.cmake.", systemImage: "exclamationmark.triangle")
          .font(.caption)
          .foregroundStyle(.orange)
      }
    }
    .padding(12)
  }

  private func add(_ package: PackageReference) {
    problem = nil
    store.send(.packagesChanged(store.packages + [package]))
  }

  private func remove(_ package: PackageReference) {
    store.send(.packagesChanged(store.packages.filter { $0.name != package.name }))
  }

  private func addFromURL() {
    let address = url
    working = "adding"
    problem = nil
    Task {
      do {
        let package = try await PackageCatalog.reference(forURL: address, entries: catalog)
        if store.packages.contains(where: { $0.name == package.name }) {
          problem = "\(package.name) is already in the project."
        } else {
          add(package)
          addingURL = false
          url = ""
        }
      } catch {
        problem = error.localizedDescription
      }
      working = nil
    }
  }

  /// Up to date, Update to the newer commit, or (when the repository
  /// couldn't be reached) a button to try again.
  @ViewBuilder
  private func updateControl(_ package: PackageReference) -> some View {
    if let newest = latest[package.url] {
      if newest == package.revision {
        Text("Up to date").font(.callout).foregroundStyle(.secondary)
      } else {
        Button("Update to \(newest.prefix(7))") { update(package) }
          .disabled(working != nil)
          .help("\(package.name) has newer commits than the pinned \(package.shortRevision)")
      }
    } else if checkFailed.contains(package.url) {
      Button("Check for Update") { update(package) }.disabled(working != nil)
    } else {
      ProgressView().controlSize(.small)
    }
  }

  private func checkForUpdates() async {
    for package in store.packages where latest[package.url] == nil {
      if let revision = try? await PackageCatalog.latestRevision(of: package.url) {
        latest[package.url] = revision
        checkFailed.remove(package.url)
      } else {
        checkFailed.insert(package.url)
      }
    }
  }

  private func update(_ package: PackageReference) {
    working = package.name
    problem = nil
    Task {
      do {
        let revision = try await PackageCatalog.latestRevision(of: package.url)
        latest[package.url] = revision
        checkFailed.remove(package.url)
        if revision != package.revision {
          store.send(.packagesChanged(store.packages.map { $0.name == package.name ? updated($0, revision) : $0 }))
        }
      } catch {
        checkFailed.insert(package.url)
        problem = error.localizedDescription
      }
      working = nil
    }
  }

  private func updated(_ package: PackageReference, _ revision: String) -> PackageReference {
    var copy = package
    copy.revision = revision
    return copy
  }
}

// MARK: - Build Settings

private struct BuildSettingsTab: View {
  let store: StoreOf<BeigeFeature>
  @State private var showsCustomizedOnly = false
  @State private var search = ""
  @State private var expanded: Set<BuildSettingInfo.Key> = [.optimization]
  @Environment(\.design) var ds

  private var settings: BuildSettings { store.buildSettings }

  private var visible: [BuildSettingInfo] {
    BuildSettingInfo.all.filter { info in
      // A plain project's CMakeLists.txt sets its own flags; Code Beige only checks the result.
      (store.generatesResources || info.key == .checkLaunchLimits)
        && (!showsCustomizedOnly || isCustomized(info.key))
        && (search.isEmpty || info.title.localizedCaseInsensitiveContains(search)
          || info.group.localizedCaseInsensitiveContains(search))
    }
  }

  private var groups: [String] {
    visible.map(\.group).reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
  }

  var body: some View {
    VStack(spacing: 0) {
      HStack(spacing: 10) {
        Picker("Show", selection: $showsCustomizedOnly) {
          Text("All").tag(false)
          Text("Customized").tag(true)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
        Spacer()
        TextField("Search", text: $search)
          .textFieldStyle(.roundedBorder)
          .frame(width: 170)
      }
      .padding(.horizontal, 14)
      .padding(.vertical, 8)
      Divider()
      if !store.generatesResources {
        Label("This project’s CMakeLists.txt sets its own compiler flags. \(AppBrand.name) checks the app it builds.", systemImage: "info.circle")
          .font(.caption)
          .foregroundStyle(.secondary)
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(.horizontal, 16)
          .padding(.vertical, 8)
          .background(Color.accentColor.opacity(0.06))
      } else if !store.usesInstalledSDK {
        Label("These settings apply to Classic SDK projects. This project builds with its own CMake file.", systemImage: "info.circle")
          .font(.caption)
          .foregroundStyle(.secondary)
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(.horizontal, 16)
          .padding(.vertical, 8)
          .background(Color.accentColor.opacity(0.06))
      }
      ScrollView {
        VStack(alignment: .leading, spacing: 0) {
          HStack {
            Text("Setting").frame(width: 240, alignment: .leading)
            Text(store.appInfo.name)
          }
          .font(.caption.weight(.semibold))
          .foregroundStyle(.secondary)
          .padding(.horizontal, 16)
          .padding(.vertical, 6)
          Divider()
          ForEach(groups, id: \.self) { group in
            Text(group)
              .font(.callout.weight(.semibold))
              .padding(.horizontal, 16)
              .padding(.top, 12)
              .padding(.bottom, 4)
            ForEach(visible.filter { $0.group == group }) { info in
              settingRows(info)
            }
          }
          if visible.isEmpty {
            Text(showsCustomizedOnly && search.isEmpty ? "No settings are customized." : "No settings match “\(search)”.")
              .foregroundStyle(.secondary)
              .frame(maxWidth: .infinity)
              .padding(30)
          }
        }
        .padding(.bottom, 16)
      }
    }
  }

  // MARK: Rows

  @ViewBuilder
  private func settingRows(_ info: BuildSettingInfo) -> some View {
    switch info.kind {
    case .toggle:
      row(info, title: info.title, indent: false, customized: isCustomized(info.key)) {
        yesNo(toggleValue(info.key), isDefault: toggleIsDefault(info.key)) { setToggle(info.key, $0) }
      }
    case .choicePerConfiguration, .togglePerConfiguration:
      let isOpen = expanded.contains(info.key)
      row(info, title: info.title, indent: false, customized: isCustomized(info.key), disclosure: isOpen) {
        Text(summary(info.key)).fontWeight(isCustomized(info.key) ? .semibold : .regular)
      }
      if isOpen {
        ForEach(BuildSettings.Configuration.allCases, id: \.self) { configuration in
          row(info, title: configuration == .debug ? "Debug" : "Release", indent: true, customized: isCustomized(info.key, configuration)) {
            if info.key == .optimization {
              optimizationPicker(configuration)
            } else {
              yesNo(settings.debugLogging(for: configuration), isDefault: settings.debugLogging?[configuration] == nil) {
                var copy = settings
                var values = copy.debugLogging ?? .init()
                values[configuration] = $0 == false ? nil : true
                copy.debugLogging = values
                store.send(.buildSettingsChanged(copy))
              }
            }
          }
        }
      }
    }
  }

  private func row<Value: View>(
    _ info: BuildSettingInfo, title: String, indent: Bool, customized: Bool, disclosure: Bool? = nil,
    @ViewBuilder value: () -> Value
  ) -> some View {
    let isSelected = store.selectedBuildSetting == info.key && !indent
    return HStack(spacing: 0) {
      HStack(spacing: 4) {
        if let disclosure {
          Image(systemName: disclosure ? "chevron.down" : "chevron.right")
            .font(.caption2.weight(.semibold))
            .foregroundStyle(isSelected ? .white : .secondary)
            .frame(width: 10)
        }
        Text(title)
          .fontWeight(customized ? .semibold : .regular)
          .foregroundStyle(isSelected ? Color.white : indent ? .secondary : .primary)
      }
      .padding(.leading, indent ? 28 : disclosure == nil ? 14 : 0)
      .frame(width: 240, alignment: .leading)
      value()
        .foregroundStyle(isSelected ? .white : .primary)
      Spacer(minLength: 0)
    }
    .padding(.horizontal, 16)
    .frame(height: 26)
    .background(isSelected ? Color.accentColor : .clear)
    .contentShape(Rectangle())
    .onTapGesture {
      store.send(.binding(.set(\.selectedBuildSetting, info.key)))
      if disclosure != nil {
        if expanded.contains(info.key) { expanded.remove(info.key) } else { expanded.insert(info.key) }
      }
    }
    .contextMenu {
      Button("Reset to Default") { reset(info.key) }
        .disabled(!isCustomized(info.key))
    }
  }

  private func optimizationPicker(_ configuration: BuildSettings.Configuration) -> some View {
    let current = settings.optimization?[configuration]
    let fallback = BuildSettings.defaultOptimization[configuration]
    return Picker(
      "",
      selection: Binding<BuildSettings.Optimization?>(
        get: { current },
        set: { value in
          var copy = settings
          var values = copy.optimization ?? .init()
          values[configuration] = value
          copy.optimization = values
          store.send(.buildSettingsChanged(copy))
        })
    ) {
      Text("Default (\(fallback.map { "\($0.title) \($0.flag)" } ?? "CMake’s"))").tag(BuildSettings.Optimization?.none)
      Divider()
      ForEach(BuildSettings.Optimization.allCases, id: \.self) { level in
        Text("\(level.title) \(level.flag)").tag(Optional(level))
      }
    }
    .labelsHidden()
    .fixedSize()
    .fontWeight(current == nil ? .regular : .semibold)
  }

  private func yesNo(_ value: Bool, isDefault: Bool, set: @escaping (Bool) -> Void) -> some View {
    Picker("", selection: Binding(get: { value }, set: set)) {
      Text("Yes").tag(true)
      Text("No").tag(false)
    }
    .labelsHidden()
    .fixedSize()
    .fontWeight(isDefault ? .regular : .semibold)
  }

  // MARK: Values

  private func summary(_ key: BuildSettingInfo.Key) -> String {
    switch key {
    case .optimization:
      let debug = settings.optimization(for: .debug)
      let release = settings.optimization(for: .release)
      return debug == release ? (release?.title ?? "Default") : "<Multiple values>"
    case .debugLogging:
      let debug = settings.debugLogging(for: .debug)
      return debug == settings.debugLogging(for: .release) ? (debug ? "Yes" : "No") : "<Multiple values>"
    default:
      return ""
    }
  }

  private func toggleValue(_ key: BuildSettingInfo.Key) -> Bool {
    switch key {
    case .cppExceptions: settings.resolvedExceptions
    case .cppRuntimeTypes: settings.resolvedRuntimeTypes
    case .checkLaunchLimits: settings.resolvedCheckLaunchLimits
    default: false
    }
  }

  private func toggleIsDefault(_ key: BuildSettingInfo.Key) -> Bool { !isCustomized(key) }

  /// Every toggle defaults to Yes, so No is the only value worth storing.
  private func setToggle(_ key: BuildSettingInfo.Key, _ value: Bool) {
    var copy = settings
    let stored: Bool? = value ? nil : false
    switch key {
    case .cppExceptions: copy.cppExceptions = stored
    case .cppRuntimeTypes: copy.cppRuntimeTypes = stored
    case .checkLaunchLimits: copy.checkLaunchLimits = stored
    default: return
    }
    store.send(.buildSettingsChanged(copy))
  }

  private func isCustomized(_ key: BuildSettingInfo.Key, _ configuration: BuildSettings.Configuration? = nil) -> Bool {
    switch key {
    case .optimization: configuration.map { settings.optimization?[$0] != nil } ?? (settings.optimization != nil)
    case .debugLogging: configuration.map { settings.debugLogging?[$0] != nil } ?? (settings.debugLogging != nil)
    case .cppExceptions: settings.cppExceptions != nil
    case .cppRuntimeTypes: settings.cppRuntimeTypes != nil
    case .checkLaunchLimits: settings.checkLaunchLimits != nil
    }
  }

  private func reset(_ key: BuildSettingInfo.Key) {
    var copy = settings
    switch key {
    case .optimization: copy.optimization = nil
    case .debugLogging: copy.debugLogging = nil
    case .cppExceptions: copy.cppExceptions = nil
    case .cppRuntimeTypes: copy.cppRuntimeTypes = nil
    case .checkLaunchLimits: copy.checkLaunchLimits = nil
    }
    store.send(.buildSettingsChanged(copy))
  }
}

// MARK: - Inspector

/// The App item's inspector: Quick Help for the selected build setting, or
/// the last build when the General tab is showing.
struct ProjectInspector: View {
  let store: StoreOf<BeigeFeature>
  @Environment(\.design) var ds

  var body: some View {
    switch store.projectEditorTab {
    case .buildSettings: quickHelp(BuildSettingInfo.info(store.selectedBuildSetting ?? .optimization))
    case .general: lastBuild
    }
  }

  private func quickHelp(_ info: BuildSettingInfo) -> some View {
    VStack(alignment: .leading, spacing: 10) {
      Text("QUICK HELP").font(.caption2.weight(.semibold)).foregroundStyle(.tertiary)
      Text(info.title).font(.headline)
      Text(info.summary)
        .font(ds.typography.caption)
        .foregroundStyle(ds.colors.textSecondary)
        .fixedSize(horizontal: false, vertical: true)
      InspectorSection("In the build") {
        Text(info.effect)
          .font(ds.typography.caption)
          .foregroundStyle(ds.colors.textSecondary)
          .fixedSize(horizontal: false, vertical: true)
      }
    }
  }

  @ViewBuilder
  private var lastBuild: some View {
    let application = store.documentDirURL.flatMap(RealMacDeploy.builtApplication(in:))
    InspectorSection("Last Build") {
      InspectorGroup {
        if let application, let values = try? application.resourceValues(forKeys: [.contentModificationDateKey]) {
          InspectorRow(label: "Built", value: values.contentModificationDate?.formatted(date: .abbreviated, time: .shortened) ?? "")
          InspectorRow(label: "Folder", value: application.deletingLastPathComponent().lastPathComponent)
          InspectorRow(label: "Size", value: ByteCountFormatter.string(fromByteCount: Int64(applicationSize(application)), countStyle: .file))
        } else {
          Text("Not built yet.")
            .font(ds.typography.caption)
            .foregroundStyle(ds.colors.textSecondary)
        }
      }
    }
  }

  /// A Classic app's code lives in its resource fork; the data fork is usually empty.
  private func applicationSize(_ url: URL) -> Int {
    let data = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
    let resources = url.withUnsafeFileSystemRepresentation { path in
      path.map { getxattr($0, "com.apple.ResourceFork", nil, 0, 0, 0) } ?? 0
    }
    return data + max(0, resources)
  }
}
