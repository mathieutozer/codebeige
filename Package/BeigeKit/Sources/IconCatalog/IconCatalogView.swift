import AppKit
import ClassicIcons
import ComposableArchitecture
import DesignSystem
import SwiftUI
import UniformTypeIdentifiers
import BeigeBrand

/// The icon library: icons extracted from classic files, palettes taken
/// from them, and templates. Drop files on it to add their icons.
public struct IconCatalogView: View {
  @Bindable var store: StoreOf<IconCatalogFeature>
  @State private var dropTargeted = false
  @State private var showsInspector = true

  public init(store: StoreOf<IconCatalogFeature>) {
    self.store = store
  }

  public var body: some View {
    NavigationSplitView {
      sidebar
        .navigationSplitViewColumnWidth(min: 200, ideal: 240)
    } detail: {
      content
        .inspector(isPresented: $showsInspector) {
          inspector
            .inspectorColumnWidth(min: 260, ideal: 280)
        }
    }
    .searchable(text: $store.searchText, placement: .sidebar, prompt: "Search")
    .navigationTitle(title)
    .navigationSubtitle("\(store.allIcons.count) icons from \(store.sources.count) sources")
    .toolbar {
      ToolbarItem {
        Button("Add Files…", systemImage: "plus") { chooseFiles() }
      }
      ToolbarItem {
        Button("Inspector", systemImage: "sidebar.right") { showsInspector.toggle() }
      }
    }
    .onAppear { store.send(.onAppear) }
    .onReceive(NotificationCenter.default.publisher(for: IconLibrary.didChange)) { _ in store.send(.onAppear) }
    .sheet(item: Binding(get: { store.extraction.map(ExtractionBox.init) }, set: { if $0 == nil { store.send(.extractionCancelled) } })) { _ in
      if let extraction = store.extraction {
        ExtractionSheet(extraction: extraction, store: store)
      }
    }
    .alert(store.message ?? "", isPresented: Binding(get: { store.message != nil }, set: { if !$0 { store.send(.dismissMessage) } })) {
      Button("OK") { store.send(.dismissMessage) }
    }
  }

  private var title: String {
    switch store.section {
    case .all: "All Icons"
    case .recent: "Recently Added"
    case .source(let name): name
    case .palette: store.selectedPalette?.name ?? "Palette"
    case .templates: "Templates"
    }
  }

  // MARK: Sidebar

  private var sidebar: some View {
    List(selection: Binding(get: { store.section }, set: { if let s = $0 { store.send(.sectionSelected(s)) } })) {
      Section("Library") {
        row("All Icons", "photo.on.rectangle", store.allIcons.count).tag(IconCatalogFeature.Section.all)
        row("Recently Added", "clock.arrow.circlepath", store.recentIcons.count).tag(IconCatalogFeature.Section.recent)
      }
      if !store.sources.isEmpty {
        Section("Sources") {
          ForEach(store.sources, id: \.name) { source in
            row(source.name, "app.dashed", source.count)
              .tag(IconCatalogFeature.Section.source(source.name))
              .contextMenu {
                Button("Use Colours as a Palette") { store.send(.useColoursTapped(source: source.name)) }
                Divider()
                Button("Remove from Library", role: .destructive) { store.send(.removeSourceTapped(source.name)) }
              }
          }
        }
      }
      Section("Palettes") {
        ForEach(store.palettes) { palette in
          row(palette.name, "paintpalette", palette.colors.count)
            .tag(IconCatalogFeature.Section.palette(palette.id))
            .contextMenu {
              Button("Delete Palette", role: .destructive) { store.send(.deletePaletteTapped(palette.id)) }
            }
        }
        if store.palettes.isEmpty {
          Text("Right-click a source to make one")
            .font(.caption)
            .foregroundStyle(.tertiary)
        }
      }
      Section("Templates") {
        row("Templates", "square.on.square.dashed", IconTemplate.allCases.count).tag(IconCatalogFeature.Section.templates)
      }
    }
  }

  private func row(_ title: String, _ symbol: String, _ count: Int) -> some View {
    HStack {
      Label(title, systemImage: symbol)
      Spacer()
      Text("\(count)").font(.caption).foregroundStyle(.secondary)
    }
  }

  // MARK: Content

  @ViewBuilder
  private var content: some View {
    switch store.section {
    case .palette:
      if let palette = store.selectedPalette { PaletteDetail(palette: palette) }
    case .templates:
      TemplateGallery(store: store)
    default:
      ScrollView {
        VStack(alignment: .leading, spacing: 16) {
          filterBar
          dropZone
          if store.groups.isEmpty {
            Text(store.allIcons.isEmpty ? "The library is empty. Drop classic files above." : "No icons match.")
              .foregroundStyle(.secondary)
              .frame(maxWidth: .infinity, minHeight: 120)
          }
          ForEach(store.groups, id: \.source) { group in
            VStack(alignment: .leading, spacing: 8) {
              HStack(spacing: 8) {
                Text(group.source).font(.system(size: 12, weight: .semibold))
                Text("\(group.icons.count) icons").font(.system(size: 11)).foregroundStyle(.tertiary)
              }
              Divider()
              LazyVGrid(columns: [GridItem(.adaptive(minimum: 76, maximum: 84), spacing: 8)], spacing: 8) {
                ForEach(group.icons) { icon in
                  IconTile(icon: icon, isSelected: store.selectedIconId == icon.id)
                    .onTapGesture { store.send(.iconTapped(icon.id)) }
                    .onTapGesture(count: 2) {
                      store.send(.iconTapped(icon.id))
                      store.send(.editCopyTapped)
                    }
                }
              }
            }
          }
        }
        .padding(20)
      }
      .onDrop(of: [.fileURL], isTargeted: $dropTargeted) { providers in
        loadURLs(providers)
        return true
      }
    }
  }

  private var filterBar: some View {
    HStack(spacing: 8) {
      // Scrolls rather than widening the column, which the split view can't take mid-layout.
      ScrollView(.horizontal, showsIndicators: false) {
        HStack(spacing: 6) {
          ForEach(IconCatalogFeature.TypeFilter.allCases, id: \.self) { filter in
            let on = store.typeFilter == filter
            Button(filter.rawValue) { store.send(.binding(.set(\.typeFilter, filter))) }
              .buttonStyle(.plain)
              .font(.system(size: 11, weight: on ? .semibold : .regular))
              .lineLimit(1)
              .padding(.horizontal, 10)
              .padding(.vertical, 4)
              .foregroundStyle(on ? Color.white : Color.primary)
              .background(Capsule().fill(on ? Color.accentColor : Color.primary.opacity(0.05)))
          }
        }
      }
      Toggle("Small only", isOn: $store.smallOnly)
        .toggleStyle(.checkbox)
        .font(.system(size: 11))
        .lineLimit(1)
    }
  }

  private var dropZone: some View {
    HStack(spacing: 12) {
      if store.isExtracting {
        ProgressView().controlSize(.small)
      } else {
        Image(systemName: "doc.badge.arrow.up").font(.system(size: 18)).foregroundStyle(.tertiary)
      }
      VStack(alignment: .leading, spacing: 2) {
        Text(store.isExtracting ? "Reading resource forks…" : "Drop a .bin, .hqx, .rsrc, AppleDouble file, app or folder to extract its icons")
          .font(.system(size: 13, weight: .medium))
          .foregroundStyle(.secondary)
        Text("\(AppBrand.name) reads the resource fork and adds every icon, colour icon and cursor it finds. They stay on this Mac.")
          .font(.system(size: 11))
          .foregroundStyle(.tertiary)
      }
      Spacer()
      Button("Choose…") { chooseFiles() }.controlSize(.small)
    }
    .padding(.horizontal, 16)
    .frame(height: 58)
    .background(RoundedRectangle(cornerRadius: 12).fill(dropTargeted ? Color.accentColor.opacity(0.1) : Color.primary.opacity(0.02)))
    .overlay(
      RoundedRectangle(cornerRadius: 12)
        .strokeBorder(dropTargeted ? Color.accentColor : Color.primary.opacity(0.18), style: StrokeStyle(lineWidth: 1.5, dash: [5, 3]))
    )
  }

  private func loadURLs(_ providers: [NSItemProvider]) {
    Task {
      var urls: [URL] = []
      for provider in providers {
        if let url = try? await provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier) as? Data,
          let fileURL = URL(dataRepresentation: url, relativeTo: nil)
        {
          urls.append(fileURL)
        }
      }
      store.send(.filesDropped(urls))
    }
  }

  private func chooseFiles() {
    let panel = NSOpenPanel()
    panel.allowsMultipleSelection = true
    panel.canChooseDirectories = true
    panel.message = "Choose classic files or folders to extract icons from"
    if panel.runModal() == .OK { store.send(.filesDropped(panel.urls)) }
  }

  // MARK: Inspector

  @ViewBuilder
  private var inspector: some View {
    ScrollView {
      if store.section == .templates {
        TemplateInspector(store: store)
      } else if let icon = store.selectedIcon {
        IconInspector(icon: icon, family: IconLibraryStore.family(of: icon, in: store.allIcons), store: store)
      } else {
        Text("Select an icon to see it larger, its family and its colours.")
          .font(.callout)
          .foregroundStyle(.secondary)
          .padding()
      }
    }
  }
}

private struct ExtractionBox: Identifiable {
  let id: String
  init(_ extraction: IconCatalogFeature.Extraction) { id = extraction.title }
}

// MARK: - Tiles

struct IconTile: View {
  let icon: IconCatalogEntry
  let isSelected: Bool

  var body: some View {
    VStack(spacing: 4) {
      PixelImage(url: IconCatalogLoader.imageURL(for: icon), size: icon.width <= 16 ? 32 : 64)
        .frame(width: 64, height: 64)
      Text(icon.resourceName.isEmpty ? "\(icon.resourceId)" : icon.resourceName)
        .font(.system(size: 10))
        .lineLimit(1)
        .frame(width: 72)
      Text("\(icon.resourceType) \(icon.resourceId)")
        .font(.system(size: 9, design: .monospaced))
        .foregroundStyle(.tertiary)
    }
    .padding(.vertical, 6)
    .frame(width: 80)
    .background(RoundedRectangle(cornerRadius: 8).fill(isSelected ? Color.accentColor.opacity(0.12) : .clear))
    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(isSelected ? Color.accentColor : .clear, lineWidth: 1.5))
    .contentShape(Rectangle())
  }
}

/// A PNG drawn with hard pixels.
struct PixelImage: View {
  let url: URL?
  let size: CGFloat

  var body: some View {
    if let url, let image = NSImage(contentsOf: url) {
      Image(nsImage: image).interpolation(.none).resizable().scaledToFit().frame(width: size, height: size)
    } else {
      Image(systemName: "questionmark.square.dashed").foregroundStyle(.tertiary)
    }
  }
}

struct BitmapImage: View {
  let bitmap: IconBitmap
  let scale: CGFloat

  var body: some View {
    if let image = bitmap.cgImage {
      Image(decorative: image, scale: 1)
        .resizable()
        .interpolation(.none)
        .frame(width: CGFloat(bitmap.width) * scale, height: CGFloat(bitmap.height) * scale)
    }
  }
}

// MARK: - Inspector

struct IconInspector: View {
  let icon: IconCatalogEntry
  let family: [IconCatalogEntry]
  let store: StoreOf<IconCatalogFeature>

  var body: some View {
    let bitmap = IconLibraryStore.bitmap(for: icon)
    VStack(alignment: .leading, spacing: 14) {
      Text(icon.resourceName.isEmpty ? "\(icon.source) \(icon.resourceId)" : icon.resourceName)
        .font(.headline)
      VStack(spacing: 8) {
        RoundedRectangle(cornerRadius: 8)
          .fill(Color.white)
          .frame(height: 104)
          .overlay(PixelImage(url: IconCatalogLoader.imageURL(for: icon), size: CGFloat(icon.width * (icon.width <= 16 ? 4 : 2))))
        if let bitmap {
          HStack(spacing: 6) {
            state("Desktop", Color(red: 0.55, green: 0.55, blue: 0.71)) { BitmapImage(bitmap: bitmap, scale: 1) }
            state("White", .white) { BitmapImage(bitmap: bitmap, scale: 1) }
            state("Selected", .white) { BitmapImage(bitmap: darkened(bitmap), scale: 1) }
          }
        }
      }
      .padding(10)
      .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.04)))

      section("Resource") {
        info("Type", icon.resourceType, mono: true)
        info("ID", "\(icon.resourceId)", mono: true)
        info("Size", "\(icon.width) × \(icon.height)")
        info("Depth", depthLabel(bitmap))
        info("Source", icon.source)
      }

      if family.count > 1 {
        section("Family") {
          HStack(spacing: 6) {
            ForEach(family) { member in
              VStack(spacing: 3) {
                PixelImage(url: IconCatalogLoader.imageURL(for: member), size: CGFloat(member.width))
                  .frame(width: 32, height: 32)
                Text(member.resourceType).font(.system(size: 9, design: .monospaced)).foregroundStyle(.secondary)
              }
              .padding(4)
              .background(RoundedRectangle(cornerRadius: 6).fill(member.id == icon.id ? Color.accentColor.opacity(0.15) : .white))
              .onTapGesture { store.send(.iconTapped(member.id)) }
            }
          }
        }
      }

      if let bitmap {
        section("Colours") {
          LazyVGrid(columns: Array(repeating: GridItem(.fixed(22), spacing: 4), count: 9), spacing: 4) {
            ForEach(bitmap.colors.prefix(36), id: \.self) { color in
              RoundedRectangle(cornerRadius: 4)
                .fill(Color(.sRGB, red: Double(color.r) / 255, green: Double(color.g) / 255, blue: Double(color.b) / 255))
                .frame(width: 22, height: 22)
                .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Color.black.opacity(0.2)))
                .help(color.hex)
            }
          }
        }
      }

      VStack(spacing: 6) {
        Button {
          store.send(.editCopyTapped)
        } label: {
          Label("Edit a Copy", systemImage: "square.and.pencil").frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .help("Adds the icon to the open project's Icons, where you can change it")
        HStack(spacing: 6) {
          Button {
            store.send(.useColoursTapped(source: icon.source))
          } label: {
            Label("Use Colours", systemImage: "paintpalette").frame(maxWidth: .infinity)
          }
          .help("Makes a palette from every icon in \(icon.source)")
          Button {
            store.send(.copyPNGTapped)
          } label: {
            Label("Copy PNG", systemImage: "doc.on.doc").frame(maxWidth: .infinity)
          }
        }
      }
      .controlSize(.large)
    }
    .padding(14)
  }

  private func depthLabel(_ bitmap: IconBitmap?) -> String {
    let colors = bitmap?.colors.count ?? 0
    return "\(icon.colorDepth)-bit · \(colors) colour\(colors == 1 ? "" : "s")"
  }

  private func darkened(_ bitmap: IconBitmap) -> IconBitmap {
    var result = bitmap
    for y in 0..<bitmap.height {
      for x in 0..<bitmap.width where bitmap[x, y].isOpaque {
        let c = bitmap[x, y].color
        result[x, y] = IconPixel(RGBColor(c.r / 2, c.g / 2, c.b / 2))
      }
    }
    return result
  }

  private func state(_ title: String, _ background: Color, @ViewBuilder icon: () -> some View) -> some View {
    VStack(spacing: 3) {
      RoundedRectangle(cornerRadius: 6).fill(background).frame(height: 44)
        .overlay(icon())
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.primary.opacity(0.08)))
      Text(title).font(.system(size: 10)).foregroundStyle(.tertiary)
    }
    .frame(maxWidth: .infinity)
  }

  private func section(_ title: String, @ViewBuilder content: () -> some View) -> some View {
    VStack(alignment: .leading, spacing: 6) {
      Text(title).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
      VStack(alignment: .leading, spacing: 0) { content() }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.04)))
    }
  }

  private func info(_ label: String, _ value: String, mono: Bool = false) -> some View {
    HStack {
      Text(label).font(.system(size: 12))
      Spacer()
      Text(value)
        .font(mono ? .system(size: 11, design: .monospaced) : .system(size: 12))
        .foregroundStyle(.secondary)
    }
    .padding(.vertical, 5)
  }
}

// MARK: - Palettes and templates

struct PaletteDetail: View {
  let palette: IconPalette

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 12) {
        Text(palette.detail ?? "\(palette.colors.count) colours").foregroundStyle(.secondary)
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 56), spacing: 10)], spacing: 10) {
          ForEach(palette.colors, id: \.self) { color in
            VStack(spacing: 4) {
              RoundedRectangle(cornerRadius: 8)
                .fill(Color(.sRGB, red: Double(color.r) / 255, green: Double(color.g) / 255, blue: Double(color.b) / 255))
                .frame(width: 56, height: 56)
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.black.opacity(0.15)))
              Text(color.hex).font(.system(size: 10, design: .monospaced)).foregroundStyle(.secondary)
            }
          }
        }
        Text("The icon editor's Palette menu lists this palette. Drawing with it keeps an icon in the style of these icons.")
          .font(.callout)
          .foregroundStyle(.tertiary)
      }
      .padding(20)
    }
  }
}

struct TemplateGallery: View {
  let store: StoreOf<IconCatalogFeature>

  var body: some View {
    ScrollView {
      LazyVGrid(columns: [GridItem(.adaptive(minimum: 110), spacing: 12)], spacing: 12) {
        ForEach(IconTemplate.allCases) { template in
          let selected = store.selectedTemplate == template
          VStack(spacing: 8) {
            BitmapImage(bitmap: template.render(size: 32, options: store.templateOptions), scale: 2)
            Text(template.title).font(.system(size: 12, weight: selected ? .semibold : .regular))
          }
          .frame(width: 110, height: 110)
          .background(RoundedRectangle(cornerRadius: 10).fill(selected ? Color.accentColor.opacity(0.12) : Color.primary.opacity(0.04)))
          .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(selected ? Color.accentColor : .clear, lineWidth: 1.5))
          .onTapGesture { store.send(.binding(.set(\.selectedTemplate, template))) }
          .onTapGesture(count: 2) {
            store.send(.binding(.set(\.selectedTemplate, template)))
            store.send(.editTemplateTapped)
          }
        }
      }
      .padding(20)
    }
  }
}

struct TemplateInspector: View {
  @Bindable var store: StoreOf<IconCatalogFeature>

  var body: some View {
    let template = store.selectedTemplate
    VStack(alignment: .leading, spacing: 14) {
      Text(template.title).font(.headline)
      RoundedRectangle(cornerRadius: 10)
        .fill(Color(red: 0.55, green: 0.55, blue: 0.71))
        .frame(height: 150)
        .overlay {
          HStack(spacing: 20) {
            BitmapImage(bitmap: template.render(size: 32, options: store.templateOptions), scale: 3)
            BitmapImage(bitmap: template.render(size: 16, options: store.templateOptions), scale: 2)
          }
        }
      if template.usesColor {
        HStack(spacing: 6) {
          Text("Colour").font(.system(size: 12)).foregroundStyle(.secondary).frame(width: 56, alignment: .leading)
          ForEach(IconTemplate.suggestedColors, id: \.self) { color in
            Circle()
              .fill(Color(.sRGB, red: Double(color.r) / 255, green: Double(color.g) / 255, blue: Double(color.b) / 255))
              .frame(width: 20, height: 20)
              .overlay(
                Circle().strokeBorder(
                  store.templateOptions.color == color ? Color.accentColor : Color.black.opacity(0.2),
                  lineWidth: store.templateOptions.color == color ? 2.5 : 1))
              .onTapGesture { store.templateOptions.color = color }
          }
        }
      }
      HStack {
        Text("Shading").font(.system(size: 12)).foregroundStyle(.secondary).frame(width: 56, alignment: .leading)
        Picker("", selection: $store.templateOptions.shading) {
          ForEach(IconTemplate.Shading.allCases, id: \.self) { Text($0.title).tag($0) }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
      }
      Toggle("Drop shadow", isOn: $store.templateOptions.shadow)
      Button {
        store.send(.editTemplateTapped)
      } label: {
        Label("Add to Project", systemImage: "plus").frame(maxWidth: .infinity)
      }
      .buttonStyle(.borderedProminent)
      .controlSize(.large)
      Text("Templates are drawn in code from a few shapes, so colour and shading change without losing the pixel style.")
        .font(.callout)
        .foregroundStyle(.tertiary)
    }
    .padding(14)
  }
}

// MARK: - Extraction sheet

struct ExtractionSheet: View {
  let extraction: IconCatalogFeature.Extraction
  let store: StoreOf<IconCatalogFeature>

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      HStack(spacing: 12) {
        Image(systemName: "shippingbox").font(.system(size: 20)).foregroundStyle(.secondary)
          .frame(width: 40, height: 40)
          .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.05)))
        VStack(alignment: .leading, spacing: 2) {
          Text("Add icons from \(extraction.title)").font(.system(size: 15, weight: .bold))
          Text("\(extraction.files.count) file\(extraction.files.count == 1 ? "" : "s") with icons")
            .font(.system(size: 11)).foregroundStyle(.secondary)
        }
      }
      Text("Files").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
      VStack(spacing: 0) {
        ForEach(extraction.files) { file in
          HStack(spacing: 10) {
            Toggle("", isOn: Binding(get: { file.included }, set: { _ in store.send(.extractionFileToggled(file.name)) }))
              .toggleStyle(.checkbox)
              .labelsHidden()
            VStack(alignment: .leading, spacing: 1) {
              Text(file.name).font(.system(size: 12, weight: .medium))
              Text(file.kind).font(.system(size: 11)).foregroundStyle(.tertiary)
            }
            Spacer()
            Text("\(file.count)").font(.system(size: 11)).foregroundStyle(.secondary)
          }
          .padding(.horizontal, 12)
          .frame(height: 44)
          Divider()
        }
        ForEach(extraction.skipped, id: \.self) { reason in
          HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange)
            Text(reason).font(.system(size: 11)).foregroundStyle(.orange)
            Spacer()
          }
          .padding(.horizontal, 12)
          .frame(minHeight: 36)
        }
      }
      .background(RoundedRectangle(cornerRadius: 10).fill(Color(nsColor: .controlBackgroundColor)))
      .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.primary.opacity(0.08)))
      Text("Found").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
      HStack(spacing: 6) {
        ForEach(extraction.typeCounts, id: \.0) { type, count in
          HStack(spacing: 5) {
            Text(type).font(.system(size: 11, design: .monospaced))
            Text("\(count)").font(.system(size: 11)).foregroundStyle(.tertiary)
          }
          .padding(.horizontal, 8)
          .padding(.vertical, 4)
          .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.05)))
        }
      }
      HStack(spacing: 6) {
        ForEach(Array(extraction.preview.enumerated()), id: \.offset) { _, bitmap in
          BitmapImage(bitmap: bitmap, scale: 1)
        }
        Spacer(minLength: 0)
      }
      .padding(10)
      .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.04)))
      Label("Icons stay in your library on this Mac. \(AppBrand.name) only puts icons you draw or edit into a project.", systemImage: "lock")
        .font(.system(size: 11))
        .foregroundStyle(.tertiary)
      HStack {
        Spacer()
        Button("Cancel") { store.send(.extractionCancelled) }.keyboardShortcut(.cancelAction)
        Button("Add \(extraction.includedCount) Icons") { store.send(.extractionConfirmed) }
          .keyboardShortcut(.defaultAction)
          .disabled(extraction.includedCount == 0)
      }
    }
    .padding(20)
    .frame(width: 580)
  }
}

@MainActor
enum IconPasteboard {
  static func copyPNG(at url: URL) {
    guard let data = try? Data(contentsOf: url) else { return }
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setData(data, forType: .png)
  }
}
