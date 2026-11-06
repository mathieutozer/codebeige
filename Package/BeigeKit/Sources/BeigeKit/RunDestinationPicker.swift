import ComposableArchitecture
import SwiftUI

/// The toolbar's destination control: shows where Run goes and opens the
/// destination popover.
struct RunDestinationButton: View {
  let store: StoreOf<BeigeFeature>
  @Shared(.devices) private var devices
  @State private var showingPicker = false

  var body: some View {
    Button {
      showingPicker.toggle()
    } label: {
      HStack(spacing: 6) {
        Image(systemName: label.symbol).foregroundStyle(.secondary)
        Text(label.name)
          .lineLimit(1)
          .truncationMode(.middle)
          .frame(maxWidth: 160, alignment: .leading)
          .fixedSize(horizontal: true, vertical: false)
        if let arch = label.architecture {
          Text(arch == .ppc ? "PPC" : "68K").font(.caption).foregroundStyle(.secondary)
        }
      }
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .help("Choose where Run sends the app")
    .popover(isPresented: $showingPicker, arrowEdge: .bottom) {
      RunDestinationPicker(
        options: RunDestinationOption.all(
          devices: devices, managed: EmulatorMachine.managed, isPreviewable: store.isPreviewable
        ),
        selected: store.runDestination
      ) { destination in
        store.send(.runDestinationSelected(destination))
        showingPicker = false
      } onManage: {
        showingPicker = false
      }
    }
  }

  private var label: (name: String, symbol: String, architecture: BuildArch?) {
    switch store.runDestination {
    case .emulator(let id):
      let machine = id == EmulatorMachine.managedID ? nil : devices.emulators.first { $0.id == id }
      return (machine?.name ?? "\(AppBrand.name) Emulator", "desktopcomputer", store.buildArch)
    case .device(let id):
      return (devices.realDevices.first { $0.id == id }?.name ?? "Real Mac", "display", store.buildArch)
    case .livePreview:
      return ("Live Preview", "bolt.fill", nil)
    case .anyMac(let arch):
      return (arch == .ppc ? "Any PowerPC Mac" : "Any 68K Mac", "hammer", arch)
    }
  }
}

/// The list of destinations, like Xcode's run destination menu.
struct RunDestinationPicker: View {
  let options: [RunDestinationOption]
  let selected: RunDestination
  let onSelect: (RunDestination) -> Void
  let onManage: () -> Void

  @State private var filter = ""
  @State private var highlighted: String?
  @State private var showsIncompatible = false
  @State private var listHeight: CGFloat = 0
  @FocusState private var filterFocused: Bool
  @Environment(\.openWindow) private var openWindow

  private struct Section: Identifiable {
    let title: String
    let options: [RunDestinationOption]
    var id: String { title }
  }

  private var matching: [RunDestinationOption] {
    let query = filter.trimmingCharacters(in: .whitespaces)
    guard !query.isEmpty else { return options }
    return options.filter { $0.name.localizedCaseInsensitiveContains(query) || $0.subtitle.localizedCaseInsensitiveContains(query) }
  }

  private var sections: [Section] {
    let usable = matching.filter { $0.problem == nil }
    let recents = filter.isEmpty
      ? RunDestination.recents.compactMap { recent in usable.first { $0.destination == recent } }
      : []
    return [
      Section(title: "Recent", options: recents),
      Section(title: "Preview", options: usable.filter { $0.kind == .preview }),
      Section(title: "Devices", options: usable.filter { $0.kind == .device }),
      Section(title: "Emulators", options: usable.filter { $0.kind == .emulator }),
      Section(title: "Build", options: usable.filter { $0.kind == .build }),
    ]
    .filter { !$0.options.isEmpty }
  }

  private var incompatible: [RunDestinationOption] { matching.filter { $0.problem != nil } }

  /// Selectable rows in display order, for the arrow keys.
  private var order: [RunDestinationOption] { sections.flatMap(\.options) }

  var body: some View {
    VStack(spacing: 0) {
      filterField
        .padding(8)
      Divider()
      ScrollView {
        VStack(alignment: .leading, spacing: 0) {
          ForEach(sections) { section in
            header(section.title)
            ForEach(section.options) { option in
              row(option, rowID: "\(section.title)-\(option.id)")
            }
          }
          if !incompatible.isEmpty {
            incompatibleHeader
            if showsIncompatible || !filter.isEmpty {
              ForEach(incompatible) { option in
                row(option, rowID: "incompatible-\(option.id)")
              }
            }
          }
          if sections.isEmpty && incompatible.isEmpty {
            Text("No destinations match “\(filter)”")
              .foregroundStyle(.secondary)
              .frame(maxWidth: .infinity)
              .padding(20)
          }
        }
        .padding(6)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { listHeight = $0 }
      }
      // A scroll view doesn't grow with its content; size it to fit, up to a limit.
      .frame(height: min(max(listHeight, 1), 460))
      Divider()
      Button {
        onManage()
        openWindow(id: "devices")
      } label: {
        HStack {
          Text("Manage Devices…")
          Spacer()
          Text("⇧⌘2").foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 14)
        .frame(height: 30)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .padding(.vertical, 4)
    }
    .frame(width: 400)
    .onAppear {
      filterFocused = true
      highlighted = order.first { $0.destination == selected }.map(rowID) ?? order.first.map(rowID)
    }
  }

  private var filterField: some View {
    HStack(spacing: 6) {
      Image(systemName: "line.3.horizontal.decrease").foregroundStyle(.secondary)
      TextField("Filter", text: $filter)
        .textFieldStyle(.plain)
        .focused($filterFocused)
        .onChange(of: filter) { _, _ in highlighted = order.first.map(rowID) }
        .onKeyPress(.downArrow) { move(1) }
        .onKeyPress(.upArrow) { move(-1) }
        .onKeyPress(.return) {
          guard let option = order.first(where: { rowID($0) == highlighted }) else { return .ignored }
          onSelect(option.destination)
          return .handled
        }
    }
    .padding(.horizontal, 10)
    .frame(height: 28)
    .background(.quaternary.opacity(0.6), in: Capsule())
  }

  private func rowID(_ option: RunDestinationOption) -> String {
    // The first section an option appears in (Recent repeats others).
    let section = sections.first { $0.options.contains(option) }?.title ?? "incompatible"
    return "\(section)-\(option.id)"
  }

  private func move(_ step: Int) -> KeyPress.Result {
    let ids = order.map(rowID)
    guard !ids.isEmpty else { return .ignored }
    let index = highlighted.flatMap { ids.firstIndex(of: $0) } ?? -step
    highlighted = ids[(index + step + ids.count) % ids.count]
    return .handled
  }

  private func header(_ title: String) -> some View {
    Text(title)
      .font(.caption.weight(.semibold))
      .foregroundStyle(.secondary)
      .padding(.horizontal, 8)
      .padding(.top, 10)
      .padding(.bottom, 3)
  }

  private var incompatibleHeader: some View {
    Button {
      showsIncompatible.toggle()
    } label: {
      HStack {
        Text("Incompatible").fontWeight(.medium)
        Text("\(incompatible.count)").font(.caption).foregroundStyle(.secondary)
        Spacer()
        Image(systemName: "chevron.down")
          .rotationEffect(.degrees(showsIncompatible || !filter.isEmpty ? 0 : -90))
          .foregroundStyle(.secondary)
      }
      .padding(.horizontal, 8)
      .frame(height: 26)
      .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 6))
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .padding(.top, 8)
  }

  private func row(_ option: RunDestinationOption, rowID id: String) -> some View {
    let usable = option.problem == nil
    let isHighlighted = usable && highlighted == id
    let primary: Color = isHighlighted ? .white : .primary
    let secondary: Color = isHighlighted ? .white.opacity(0.75) : .secondary
    return Button {
      onSelect(option.destination)
    } label: {
      HStack(spacing: 7) {
        Image(systemName: "checkmark")
          .font(.caption.weight(.bold))
          .foregroundStyle(primary)
          .opacity(option.destination == selected ? 1 : 0)
          .frame(width: 12)
        Image(systemName: usable ? option.symbol : "exclamationmark.triangle")
          .foregroundStyle(usable ? secondary : .orange)
          .frame(width: 16)
        // Name above details, so neither has to share a line and truncate.
        VStack(alignment: .leading, spacing: 1) {
          Text(option.name).foregroundStyle(primary).lineLimit(1)
          Text(option.problem ?? option.subtitle)
            .font(.caption)
            .foregroundStyle(secondary)
            .lineLimit(1)
            .truncationMode(.middle)
        }
        Spacer(minLength: 6)
        if let arch = option.architecture {
          Text(arch == .ppc ? "PPC" : "68K")
            .font(.system(size: 9, weight: .semibold))  // swiftlint:disable:this hardcoded_font
            .foregroundStyle(secondary)
            .padding(.horizontal, 4)
            .padding(.vertical, 1)
            .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(secondary.opacity(0.6)))
        }
        Text(option.version)
          .font(.caption)
          .foregroundStyle(secondary)
          .frame(width: 34, alignment: .trailing)
      }
      .padding(.horizontal, 8)
      .frame(height: 38)
      .background(isHighlighted ? Color.accentColor : .clear, in: RoundedRectangle(cornerRadius: 6))
      .contentShape(Rectangle())
      .opacity(usable ? 1 : 0.55)
    }
    .buttonStyle(.plain)
    .disabled(!usable)
    .onHover { hovering in
      if hovering && usable { highlighted = id }
    }
  }
}
