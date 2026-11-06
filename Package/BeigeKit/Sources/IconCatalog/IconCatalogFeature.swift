import ClassicIcons
import ComposableArchitecture
import Foundation

/// Where "Edit a Copy" sends an icon: the frontmost project, which the app
/// wires up. Returns false when no project is open.
@MainActor
public enum IconLibraryBridge {
  public static var editCopy: ((_ name: String, _ large: IconBitmap, _ small: IconBitmap?) -> Bool)?
}

@Reducer
public struct IconCatalogFeature {
  /// What the sidebar shows.
  public enum Section: Hashable, Sendable {
    case all
    case recent
    case source(String)
    case palette(String)
    case templates
  }

  /// Which resource types the grid shows.
  public enum TypeFilter: String, CaseIterable, Sendable {
    case all = "All types"
    case families = "Icon families"
    case cicn = "cicn"
    case cursors = "Cursors"
    case sicn = "SICN"

    func includes(_ type: String) -> Bool {
      switch self {
      case .all: true
      case .families: ["ICN#", "icl4", "icl8", "ics#", "ics4", "ics8", "ICON"].contains(type)
      case .cicn: type == "cicn"
      case .cursors: type == "CURS" || type == "crsr"
      case .sicn: type == "SICN"
      }
    }
  }

  /// Icons found in dropped files, waiting for the user to add them.
  public struct Extraction: Equatable, Sendable {
    public struct File: Equatable, Sendable, Identifiable {
      public var id: String { name }
      public var name: String
      public var kind: String
      public var count: Int
      public var included = true
    }
    public var title: String
    public var files: [File]
    public var skipped: [String]
    public var typeCounts: [(String, Int)]
    public var preview: [IconBitmap]
    var result: ExtractionResult

    public static func == (lhs: Self, rhs: Self) -> Bool {
      lhs.title == rhs.title && lhs.files == rhs.files && lhs.skipped == rhs.skipped
    }

    public var includedCount: Int { files.filter(\.included).map(\.count).reduce(0, +) }
  }

  @ObservableState
  public struct State: Equatable {
    public var allIcons: [IconCatalogEntry] = []
    public var palettes: [IconPalette] = []
    public var section: Section = .all
    public var typeFilter: TypeFilter = .all
    public var smallOnly = false
    public var searchText = ""
    public var selectedIconId: String?
    public var selectedTemplate: IconTemplate = .folder
    public var templateOptions = IconTemplate.Options()
    public var extraction: Extraction?
    public var isExtracting = false
    public var message: String?

    public init() {}

    public var sources: [(name: String, count: Int)] {
      Dictionary(grouping: allIcons, by: \.source).map { ($0.key, $0.value.count) }
        .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    public var recentIcons: [IconCatalogEntry] {
      guard let newest = allIcons.compactMap(\.addedAt).max() else { return [] }
      return allIcons.filter { ($0.addedAt ?? .distantPast) > newest.addingTimeInterval(-24 * 3600) }
    }

    /// The icons the grid shows, grouped by source.
    public var groups: [(source: String, icons: [IconCatalogEntry])] {
      var icons: [IconCatalogEntry]
      switch section {
      case .all, .palette, .templates: icons = allIcons
      case .recent: icons = recentIcons
      case .source(let name): icons = allIcons.filter { $0.source == name }
      }
      icons = icons.filter { typeFilter.includes($0.resourceType) && (!smallOnly || $0.width <= 16) }
      let query = searchText.trimmingCharacters(in: .whitespaces)
      if !query.isEmpty {
        icons = icons.filter {
          $0.name.localizedCaseInsensitiveContains(query) || $0.source.localizedCaseInsensitiveContains(query)
            || $0.resourceType.localizedCaseInsensitiveContains(query)
        }
      }
      return Dictionary(grouping: icons, by: \.source)
        .map { ($0.key, $0.value.sorted { ($0.resourceId, $0.resourceType) < ($1.resourceId, $1.resourceType) }) }
        .sorted { $0.0.localizedCaseInsensitiveCompare($1.0) == .orderedAscending }
    }

    public var selectedIcon: IconCatalogEntry? {
      selectedIconId.flatMap { id in allIcons.first { $0.id == id } }
    }

    public var selectedPalette: IconPalette? {
      if case .palette(let id) = section { return palettes.first { $0.id == id } }
      return nil
    }
  }

  public enum Action: BindableAction {
    case binding(BindingAction<State>)
    case onAppear
    case catalogLoaded([IconCatalogEntry], [IconPalette])
    case sectionSelected(Section)
    case iconTapped(String)
    case filesDropped([URL])
    case extracted(ExtractionResult, title: String)
    case extractionFileToggled(String)
    case extractionCancelled
    case extractionConfirmed
    case removeSourceTapped(String)
    case useColoursTapped(source: String)
    case deletePaletteTapped(String)
    case editCopyTapped
    case editTemplateTapped
    case copyPNGTapped
    case dismissMessage
  }

  public init() {}

  public var body: some ReducerOf<Self> {
    BindingReducer()
    Reduce { state, action in
      switch action {
      case .binding:
        return .none

      case .onAppear:
        return .run { send in
          await send(.catalogLoaded((try? IconCatalogLoader.loadCatalog()) ?? [], IconLibraryLocation.loadPalettes()))
        }

      case let .catalogLoaded(icons, palettes):
        state.allIcons = icons
        state.palettes = palettes
        if let id = state.selectedIconId, !icons.contains(where: { $0.id == id }) { state.selectedIconId = nil }
        return .none

      case let .sectionSelected(section):
        state.section = section
        return .none

      case let .iconTapped(id):
        state.selectedIconId = id
        return .none

      case let .filesDropped(urls):
        guard !urls.isEmpty else { return .none }
        state.isExtracting = true
        let title = urls.count == 1 ? urls[0].lastPathComponent : "\(urls.count) items"
        return .run { send in
          let result = await Task.detached { IconExtractor.extract(from: urls) }.value
          await send(.extracted(result, title: title))
        }

      case let .extracted(result, title):
        state.isExtracting = false
        guard !result.files.isEmpty else {
          state.message = result.skipped.first.map { "\($0.name): \($0.reason)" } ?? "No icons in \(title)."
          return .none
        }
        var counts: [String: Int] = [:]
        for file in result.files { for icon in file.icons { counts[icon.type, default: 0] += 1 } }
        let order = ["ICN#", "icl4", "icl8", "ics#", "ics4", "ics8", "cicn", "ICON", "SICN", "CURS"]
        state.extraction = Extraction(
          title: title,
          files: result.files.map { file in
            let kind = [file.type.map { "'\($0)'" }, file.creator.map { "by '\($0)'" }].compactMap { $0 }.joined(separator: " ")
            return .init(name: file.name, kind: kind.isEmpty ? "Classic file" : kind, count: file.icons.count)
          },
          skipped: result.skipped.map { "\($0.name): \($0.reason)" },
          typeCounts: counts.sorted { (order.firstIndex(of: $0.key) ?? 99) < (order.firstIndex(of: $1.key) ?? 99) },
          preview: Array(result.files.flatMap(\.icons).filter { $0.bitmap.width == 32 }.prefix(14).map(\.bitmap)),
          result: result)
        return .none

      case let .extractionFileToggled(name):
        if let index = state.extraction?.files.firstIndex(where: { $0.name == name }) {
          state.extraction?.files[index].included.toggle()
        }
        return .none

      case .extractionCancelled:
        state.extraction = nil
        return .none

      case .extractionConfirmed:
        guard let extraction = state.extraction else { return .none }
        state.extraction = nil
        let included = Set(extraction.files.filter(\.included).map(\.name))
        let files = extraction.result.files.filter { included.contains($0.name) }
        return .run { send in
          do {
            _ = try IconLibraryStore.add(files, origin: extraction.title)
            await MainActor.run { NotificationCenter.default.post(name: IconLibrary.didChange, object: nil) }
          } catch {
            await send(.binding(.set(\.message, "Couldn't add the icons: \(error.localizedDescription)")))
          }
          await send(.sectionSelected(.recent))
          await send(.onAppear)
        }

      case let .removeSourceTapped(source):
        if state.section == .source(source) { state.section = .all }
        return .run { send in
          try? IconLibraryStore.removeSource(source)
          await send(.onAppear)
        }

      case let .useColoursTapped(source):
        let entries = state.allIcons.filter { $0.source == source }
        return .run { send in
          let bitmaps = entries.compactMap(IconLibraryStore.bitmap(for:))
          let palette = IconPalette.harvest(
            from: bitmaps, name: source, detail: "Colours from \(bitmaps.count) icons in \(source)")
          try? IconLibraryStore.savePalette(palette)
          await send(.onAppear)
          await send(.sectionSelected(.palette(palette.id)))
        }

      case let .deletePaletteTapped(id):
        if state.section == .palette(id) { state.section = .all }
        return .run { send in
          try? IconLibraryStore.deletePalette(id: id)
          await send(.onAppear)
        }

      case .editCopyTapped:
        guard let entry = state.selectedIcon,
          let family = IconLibraryStore.editableFamily(of: entry, in: state.allIcons)
        else { return .none }
        let name = entry.resourceName.isEmpty ? "\(entry.source) \(entry.resourceId)" : entry.resourceName
        return .run { send in
          let sent = await MainActor.run { IconLibraryBridge.editCopy?(name, family.large, family.small) ?? false }
          if !sent { await send(.binding(.set(\.message, "Open a project first. The copy goes into its Icons."))) }
        }

      case .editTemplateTapped:
        let template = state.selectedTemplate
        let options = state.templateOptions
        return .run { send in
          let sent = await MainActor.run {
            IconLibraryBridge.editCopy?(
              template.title, template.render(size: 32, options: options), template.render(size: 16, options: options)) ?? false
          }
          if !sent { await send(.binding(.set(\.message, "Open a project first. The icon goes into its Icons."))) }
        }

      case .copyPNGTapped:
        guard let entry = state.selectedIcon, let url = IconCatalogLoader.imageURL(for: entry) else { return .none }
        return .run { _ in
          await MainActor.run { IconPasteboard.copyPNG(at: url) }
        }

      case .dismissMessage:
        state.message = nil
        return .none
      }
    }
  }
}
