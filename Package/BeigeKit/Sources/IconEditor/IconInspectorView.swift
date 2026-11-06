import BeigeModels
import ClassicIcons
import ComposableArchitecture
import DesignSystem
import InspectorKit
import SwiftUI

/// The icon inspector: what to draw with, the layers, how the icon looks
/// on a Mac, and how the app uses it.
public struct IconInspectorView: View {
  @Bindable var store: StoreOf<IconEditorFeature>
  @Environment(\.design) var ds

  public init(store: StoreOf<IconEditorFeature>) {
    self.store = store
  }

  public var body: some View {
    if let icon = store.selectedIcon, let family = store.family {
      VStack(alignment: .leading, spacing: 14) {
        paletteSection
        Divider()
        layersSection
        Divider()
        previewSection(family)
        Divider()
        resourceSection(icon)
      }
    } else {
      InspectorSection("Icons") {
        Text("Icons build into ICN#, icl4, icl8, ics#, ics4 and ics8 resources. Give one the app's file type to make it the app's Finder icon.")
          .font(ds.typography.caption)
          .foregroundStyle(ds.colors.textSecondary)
          .fixedSize(horizontal: false, vertical: true)
        InspectorButton("New Icon…", icon: "plus") { store.send(.newIconButtonTapped) }
      }
    }
  }

  // MARK: Palette

  private var paletteSection: some View {
    InspectorSection("Palette") {
      Picker("", selection: $store.paletteID) {
        ForEach(store.palettes.filter(\.isBuiltIn)) { Text("\($0.name) · \($0.colors.count)").tag($0.id) }
        let library = store.palettes.filter { !$0.isBuiltIn }
        if !library.isEmpty {
          Divider()
          ForEach(library) { Text("\($0.name) · \($0.colors.count)").tag($0.id) }
        }
      }
      .labelsHidden()
      .controlSize(.small)
      SwatchGrid(colors: store.palette.colors, foreground: store.foreground) { color, secondary in
        store.send(secondary ? .backgroundColorPicked(color) : .colorPicked(color))
      }
      Text(paletteNote)
        .font(.system(size: 11))
        .foregroundStyle(ds.colors.textTertiary)
        .fixedSize(horizontal: false, vertical: true)
    }
  }

  private var paletteNote: String {
    let palette = store.palette
    if let detail = palette.detail { return "\(detail). Option-click a colour for the background." }
    switch palette.id {
    case IconPalette.apple8.id: return "The System 7 colour table icl8 uses. Option-click a colour for the background."
    case IconPalette.apple4.id: return "The 16 colours icl4 is limited to. Option-click a colour for the background."
    default: return "Option-click a colour for the background."
    }
  }

  // MARK: Layers

  private var layersSection: some View {
    InspectorSection("Layers") {
      if let layers = store.layers {
        VStack(spacing: 1) {
          ForEach(Array(layers.layers.enumerated()), id: \.element.id) { index, layer in
            LayerRow(
              layer: layer, isActive: layer.id == layers.activeLayerID,
              select: { store.send(.layerSelected(layer.id)) },
              toggleVisible: { store.send(.layerVisibilityToggled(layer.id)) },
              toggleLock: { store.send(.layerLockToggled(layer.id)) },
              rename: { store.send(.layerRenamed(layer.id, $0)) })
            .contextMenu {
              Button("Duplicate") { store.send(.duplicateLayer(layer.id)) }
              Button("Move Up") { store.send(.moveLayer(from: index, to: index - 1)) }.disabled(index == 0)
              Button("Move Down") { store.send(.moveLayer(from: index, to: index + 1)) }
                .disabled(index == layers.layers.count - 1)
              Divider()
              Button("Delete", role: .destructive) { store.send(.deleteLayer(layer.id)) }
                .disabled(layers.layers.count == 1)
            }
          }
        }
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.04)))
        HStack(spacing: 4) {
          layerButton("plus", "New layer") { store.send(.addLayer) }
          layerButton("minus", "Delete layer") {
            if let id = layers.activeLayerID { store.send(.deleteLayer(id)) }
          }
          .disabled(layers.layers.count == 1)
          layerButton("plus.square.on.square", "Duplicate layer") {
            if let id = layers.activeLayerID { store.send(.duplicateLayer(id)) }
          }
          Spacer()
          Menu {
            Button("Merge Down") { store.send(.mergeDown) }
              .disabled((layers.activeIndex ?? 0) >= layers.layers.count - 1)
            Button("Flatten") { store.send(.flattenLayers) }.disabled(layers.layers.count == 1)
            Divider()
            Button("Clear Layer") { store.send(.clearLayer) }
          } label: {
            Image(systemName: "ellipsis.circle")
          }
          .menuStyle(.borderlessButton)
          .menuIndicator(.hidden)
          .frame(width: 28)
        }
      }
    }
  }

  private func layerButton(_ symbol: String, _ help: String, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Image(systemName: symbol).frame(width: 22, height: 20)
    }
    .buttonStyle(.borderless)
    .help(help)
  }

  // MARK: Preview

  private func previewSection(_ family: IconFamily) -> some View {
    InspectorSection("Preview") {
      HStack(spacing: 6) {
        preview("Desktop", background: Color(red: 0.55, green: 0.55, blue: 0.71)) {
          IconImage(bitmap: family.preview(of: .icl8))
        }
        preview("Selected", background: .white) {
          IconImage(bitmap: selected(family.preview(of: .icl8)))
        }
        preview("Small", background: .white) {
          IconImage(bitmap: family.preview(of: .ics8))
        }
      }
    }
  }

  private func preview(_ title: String, background: Color, @ViewBuilder icon: () -> some View) -> some View {
    VStack(spacing: 4) {
      RoundedRectangle(cornerRadius: 6)
        .fill(background)
        .frame(height: 48)
        .overlay(icon())
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.primary.opacity(0.08)))
      Text(title)
        .font(.system(size: 10))
        .foregroundStyle(ds.colors.textTertiary)
    }
    .frame(maxWidth: .infinity)
  }

  /// The Finder's highlight: every pixel darkened.
  private func selected(_ bitmap: IconBitmap) -> IconBitmap {
    var result = bitmap
    for y in 0..<bitmap.height {
      for x in 0..<bitmap.width where bitmap[x, y].isOpaque {
        let c = bitmap[x, y].color
        result[x, y] = IconPixel(IconColor(c.r / 2, c.g / 2, c.b / 2))
      }
    }
    return result
  }

  // MARK: Resource

  private func resourceSection(_ icon: IconDefinition) -> some View {
    InspectorSection("Resource") {
      InspectorGroup {
        TextFieldRow(label: "Name", value: Binding(get: { icon.name }, set: { store.send(.iconRenamed(icon.id, $0)) }))
        TextFieldRow(
          label: "ID",
          value: Binding(
            get: { String(icon.resourceID) },
            set: { if let id = Int($0), (-32768...32767).contains(id) { store.send(.resourceIDChanged(icon.id, id)) } }))
        TextFieldRow(
          label: "File type",
          value: Binding(
            get: { icon.fileType ?? "" },
            set: { store.send(.fileTypeChanged(icon.id, String($0.prefix(4)))) }))
      }
      Text(roleNote(icon))
        .font(.system(size: 11))
        .foregroundStyle(ds.colors.textTertiary)
        .fixedSize(horizontal: false, vertical: true)
    }
  }

  private func roleNote(_ icon: IconDefinition) -> String {
    switch icon.fileType {
    case "APPL": "The app's Finder icon. Builds add it to the app's BNDL and set hasBundle."
    case let type?: "The Finder icon for '\(type)' documents the app creates."
    case nil: "Just a resource: load it with GetIcon, PlotIconID or GetIconSuite. Set the file type to APPL to make it the app's icon."
    }
  }
}

// MARK: - Pieces

/// Every colour of the palette; click for the foreground, option-click for
/// the background.
struct SwatchGrid: View {
  let colors: [IconColor]
  let foreground: IconColor
  let pick: (IconColor, Bool) -> Void

  var body: some View {
    let size: CGFloat = colors.count > 64 ? 13 : 22
    LazyVGrid(columns: Array(repeating: GridItem(.fixed(size), spacing: 2), count: colors.count > 64 ? 16 : 9), spacing: 2) {
      ForEach(Array(colors.enumerated()), id: \.offset) { _, color in
        RoundedRectangle(cornerRadius: size > 14 ? 4 : 2)
          .fill(Color(rgb: color))
          .frame(width: size, height: size)
          .overlay(
            RoundedRectangle(cornerRadius: size > 14 ? 4 : 2)
              .strokeBorder(color == foreground ? Color.accentColor : Color.black.opacity(0.2), lineWidth: color == foreground ? 2 : 1)
          )
          .onTapGesture { pick(color, NSEvent.modifierFlags.contains(.option)) }
          .help(color.hex)
      }
    }
  }
}

struct LayerRow: View {
  let layer: IconLayer
  let isActive: Bool
  let select: () -> Void
  let toggleVisible: () -> Void
  let toggleLock: () -> Void
  let rename: (String) -> Void
  @State private var name = ""
  @State private var editing = false

  var body: some View {
    HStack(spacing: 6) {
      Button(action: toggleVisible) {
        Image(systemName: layer.isVisible ? "eye" : "eye.slash")
          .frame(width: 18)
          .foregroundStyle(layer.isVisible ? Color.primary : Color.secondary)
      }
      .buttonStyle(.plain)
      IconImage(bitmap: layer.bitmap, scale: layer.bitmap.width == 16 ? 1 : 0.5)
        .frame(width: 16, height: 16)
        .background(Color.white)
        .overlay(Rectangle().strokeBorder(Color.black.opacity(0.15)))
      if editing {
        TextField("", text: $name)
          .textFieldStyle(.plain)
          .onSubmit {
            editing = false
            rename(name)
          }
      } else {
        Text(layer.name)
          .lineLimit(1)
          .frame(maxWidth: .infinity, alignment: .leading)
          .onTapGesture(count: 2) {
            name = layer.name
            editing = true
          }
      }
      Button(action: toggleLock) {
        Image(systemName: layer.isLocked ? "lock.fill" : "lock.open")
          .frame(width: 18)
          .foregroundStyle(layer.isLocked ? Color.primary : Color.secondary.opacity(0.6))
      }
      .buttonStyle(.plain)
    }
    .font(.system(size: 12))
    .padding(.horizontal, 8)
    .frame(height: 26)
    .background(RoundedRectangle(cornerRadius: 6).fill(isActive ? Color.accentColor.opacity(0.15) : .clear))
    .contentShape(Rectangle())
    .onTapGesture(perform: select)
  }
}

// MARK: - New Icon

struct NewIconSheet: View {
  @Bindable var store: StoreOf<NewIconFeature>
  @Environment(\.design) var ds

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      VStack(alignment: .leading, spacing: 2) {
        Text("New Icon").font(.system(size: 15, weight: .bold))
        Text("Start from a template or a blank canvas")
          .font(.system(size: 11))
          .foregroundStyle(ds.colors.textSecondary)
      }
      HStack(alignment: .top, spacing: 20) {
        templates
        options
      }
      HStack(spacing: 8) {
        Text("Name").font(.system(size: 12)).foregroundStyle(ds.colors.textSecondary)
        TextField("", text: $store.name).frame(width: 180)
        Spacer()
        Button("Cancel") { store.send(.cancelTapped) }
          .keyboardShortcut(.cancelAction)
        Button("Create Icon") { store.send(.createTapped) }
          .keyboardShortcut(.defaultAction)
      }
    }
    .padding(20)
    .frame(width: 700)
  }

  private var templates: some View {
    let items: [IconTemplate?] = IconTemplate.allCases.map(Optional.some) + [nil]
    return LazyVGrid(columns: Array(repeating: GridItem(.fixed(84), spacing: 8), count: 4), spacing: 8) {
      ForEach(items, id: \.self) { template in
        let selected = store.template == template
        Button {
          store.send(.templateSelected(template))
        } label: {
          VStack(spacing: 6) {
            if let template {
              IconImage(bitmap: template.render(size: 32, options: store.options), scale: 2)
            } else {
              RoundedRectangle(cornerRadius: 2)
                .strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [3]))
                .foregroundStyle(.secondary)
                .frame(width: 48, height: 48)
                .padding(8)
            }
            Text(template?.title ?? "Blank")
              .font(.system(size: 11, weight: selected ? .semibold : .regular))
          }
          .frame(width: 84, height: 96)
          .background(RoundedRectangle(cornerRadius: 10).fill(selected ? Color.accentColor.opacity(0.12) : Color.primary.opacity(0.04)))
          .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(selected ? Color.accentColor : .clear, lineWidth: 1.5))
        }
        .buttonStyle(.plain)
      }
    }
    .frame(width: 360)
  }

  private var options: some View {
    VStack(alignment: .leading, spacing: 12) {
      RoundedRectangle(cornerRadius: 10)
        .fill(Color(red: 0.55, green: 0.55, blue: 0.71))
        .frame(height: 150)
        .overlay {
          if let template = store.template {
            HStack(spacing: 24) {
              IconImage(bitmap: template.render(size: 32, options: store.options), scale: 4)
              IconImage(bitmap: template.render(size: 16, options: store.options), scale: 2)
            }
          }
        }
      if let template = store.template {
        if template.usesColor {
          row("Colour") {
            HStack(spacing: 6) {
              ForEach(IconTemplate.suggestedColors, id: \.self) { color in
                Circle()
                  .fill(Color(rgb: color))
                  .frame(width: 20, height: 20)
                  .overlay(
                    Circle().strokeBorder(
                      store.options.color == color ? Color.accentColor : Color.black.opacity(0.2),
                      lineWidth: store.options.color == color ? 2.5 : 1))
                  .onTapGesture { store.options.color = color }
              }
            }
          }
        }
        row("Shading") {
          Picker("", selection: $store.options.shading) {
            ForEach(IconTemplate.Shading.allCases, id: \.self) { Text($0.title).tag($0) }
          }
          .pickerStyle(.segmented)
          .labelsHidden()
          .frame(width: 220)
        }
        row("Shadow") {
          Toggle("", isOn: $store.options.shadow).toggleStyle(.switch).labelsHidden().controlSize(.small)
        }
      }
      row("Used for") {
        Picker("", selection: $store.role) {
          ForEach(NewIconFeature.Role.allCases, id: \.self) { Text($0.title).tag($0) }
        }
        .labelsHidden()
        .frame(width: 160)
        if store.role == .document {
          TextField("TEXT", text: $store.documentType).frame(width: 52)
        }
      }
      row("ID") {
        TextField("", value: $store.resourceID, format: .number.grouping(.never)).frame(width: 60)
      }
    }
  }

  private func row(_ label: String, @ViewBuilder content: () -> some View) -> some View {
    HStack(spacing: 10) {
      Text(label)
        .font(.system(size: 12))
        .foregroundStyle(ds.colors.textSecondary)
        .frame(width: 64, alignment: .trailing)
      content()
    }
  }
}
