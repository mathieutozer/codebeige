import AppKit
import BeigeModels
import ClassicIcons
import ComposableArchitecture
import DesignSystem
import SwiftUI
import UniformTypeIdentifiers

/// The icon editor: the family across the top, the canvas with its tools,
/// and a status bar. The inspector holds palettes, layers and previews.
public struct IconEditorView: View {
  @Bindable var store: StoreOf<IconEditorFeature>
  @Environment(\.design) var ds
  @Environment(\.undoManager) private var undoManager
  @FocusState private var canvasFocused: Bool
  @State private var undoTarget = UndoTarget()

  public init(store: StoreOf<IconEditorFeature>) {
    self.store = store
  }

  public var body: some View {
    VStack(spacing: 0) {
      if let family = store.family {
        FamilyStrip(store: store, family: family)
        Divider()
        stage
        Divider()
        statusBar
      } else {
        ContentUnavailableView(
          "Icons", systemImage: "photo.on.rectangle",
          description: Text("Choose an icon, or make one from a template. Builds turn each into ICN#, icl4, icl8, ics#, ics4 and ics8."))
      }
    }
    .onAppear { store.send(.onAppear) }
    // Each edit goes on the window's undo stack, so ⌘Z and Edit ▸ Undo work.
    .onChange(of: store.editCount) { registerUndo() }
    .onChange(of: store.selectedIconID) { undoManager?.removeAllActions(withTarget: undoTarget) }
    .sheet(item: $store.scope(state: \.newIcon, action: \.newIcon)) { sheetStore in
      NewIconSheet(store: sheetStore)
    }
  }

  private var stage: some View {
    ZStack {
      Color(nsColor: .underPageBackgroundColor)
      ScrollView([.horizontal, .vertical]) {
        if let layers = store.layers {
          PixelCanvas(store: store, layers: layers) { canvasFocused = true }
            .padding(60)
            .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
        }
      }
      VStack {
        HStack(alignment: .top) {
          ToolPalette(store: store)
          Spacer()
        }
        Spacer()
        HStack {
          Spacer()
          ZoomControl(store: store, undo: undo, redo: redo)
        }
      }
      .padding(16)
    }
    .focusable()
    .focused($canvasFocused)
    .focusEffectDisabled()
    .onKeyPress(phases: [.down, .repeat], action: keyPressed)
    .onDrop(of: [.image], isTargeted: nil) { providers in
      guard let provider = providers.first else { return false }
      _ = provider.loadDataRepresentation(for: .image) { data, _ in
        guard let data else { return }
        Task { @MainActor in store.send(.imageDropped(data)) }
      }
      return true
    }
  }

  /// Arrows nudge the layer (Shift for 4 pixels); letters pick tools.
  private func keyPressed(_ press: KeyPress) -> KeyPress.Result {
    guard !press.modifiers.contains(.command) else { return .ignored }
    let step = press.modifiers.contains(.shift) ? 4 : 1
    switch press.key {
    case .leftArrow: store.send(.nudge(dx: -step, dy: 0))
    case .rightArrow: store.send(.nudge(dx: step, dy: 0))
    case .upArrow: store.send(.nudge(dx: 0, dy: -step))
    case .downArrow: store.send(.nudge(dx: 0, dy: step))
    default:
      guard press.phase == .down, let character = press.characters.lowercased().first else { return .ignored }
      if character == "x" {
        store.send(.swapColorsTapped)
      } else if let tool = IconTool.allCases.first(where: { $0.shortcut == character }) {
        store.send(.toolSelected(tool))
      } else {
        return .ignored
      }
    }
    return .handled
  }

  private func registerUndo() {
    guard let undoManager else { return }
    undoManager.registerUndo(withTarget: undoTarget) { [store] _ in
      MainActor.assumeIsolated {
        store.send(.undo)
        registerRedo()
      }
    }
    undoManager.setActionName("Icon Edit")
  }

  private func registerRedo() {
    undoManager?.registerUndo(withTarget: undoTarget) { [store] _ in
      MainActor.assumeIsolated {
        store.send(.redo)
        registerUndo()
      }
    }
    undoManager?.setActionName("Icon Edit")
  }

  /// The buttons go through the undo manager too, so it stays in step.
  private func undo() {
    if let undoManager, undoManager.canUndo { undoManager.undo() } else { store.send(.undo) }
  }

  private func redo() {
    if let undoManager, undoManager.canRedo { undoManager.redo() } else { store.send(.redo) }
  }

  private var statusBar: some View {
    HStack(spacing: 14) {
      if let hover = store.hover {
        Text("\(hover.x), \(hover.y)")
          .font(.system(size: 11, design: .monospaced))
          .foregroundStyle(ds.colors.textSecondary)
          .frame(width: 44, alignment: .leading)
        if let pixel = store.layers?.flattened()[hover.x, hover.y], pixel.isOpaque {
          HStack(spacing: 5) {
            ColorSwatch(color: pixel.color, size: 10)
            Text("\(pixel.color.hex) · clut \(ApplePalette.nearestIndex(to: pixel.color, in: ApplePalette.eightBit))")
              .font(.system(size: 11, design: .monospaced))
              .foregroundStyle(ds.colors.textSecondary)
          }
        }
      } else {
        Text(store.size == .large ? "32 × 32" : "16 × 16")
          .font(.system(size: 11, design: .monospaced))
          .foregroundStyle(ds.colors.textSecondary)
      }
      Spacer()
      Toggle("Snap to palette", isOn: $store.snapToPalette)
        .toggleStyle(.checkbox)
        .font(.system(size: 11))
    }
    .padding(.horizontal, 16)
    .frame(height: 30)
  }
}

// MARK: - Family strip

/// Every resource the build will write, as the Mac will draw it. The 8-bit
/// icons are the ones you draw; the rest are made from them.
struct FamilyStrip: View {
  let store: StoreOf<IconEditorFeature>
  let family: IconFamily
  @Environment(\.design) var ds

  var body: some View {
    HStack(alignment: .top, spacing: 16) {
      group("LARGE · 32 × 32") {
        member("icl8", family.preview(of: .icl8), size: .large, editable: true)
        member("icl4", family.preview(of: .icl4), size: .large)
        member("ICN#", family.preview(of: .icnList), size: .large)
        member("Mask", family.maskPreview(size: 32), size: .large)
      }
      Divider().frame(height: 66)
      group("SMALL · 16 × 16") {
        member("ics8", family.preview(of: .ics8), size: .small, editable: true)
        member("ics4", family.preview(of: .ics4), size: .small)
        member("ics#", family.preview(of: .icsList), size: .small)
      }
      Spacer(minLength: 0)
      VStack(alignment: .leading, spacing: 4) {
        Label("Made from icl8 and ics8", systemImage: "wand.and.stars")
          .font(.system(size: 11))
          .foregroundStyle(ds.colors.textSecondary)
        Text(store.isSmallDerived ? "The small icon is the large one shrunk. Draw on ics8 to take it over." : "The small icon is drawn by hand.")
          .font(.system(size: 11))
          .foregroundStyle(ds.colors.textTertiary)
          .fixedSize(horizontal: false, vertical: true)
        if !store.isSmallDerived {
          Button("Shrink from Large Again") { store.send(.resetSmallIcon) }
            .buttonStyle(.link)
            .font(.system(size: 11))
        }
      }
      .frame(width: 190, alignment: .leading)
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 10)
  }

  private func group(_ title: String, @ViewBuilder members: () -> some View) -> some View {
    VStack(alignment: .leading, spacing: 6) {
      Text(title)
        .font(.system(size: 10, weight: .semibold))
        .kerning(0.4)
        .foregroundStyle(ds.colors.textTertiary)
      HStack(spacing: 6) { members() }
    }
  }

  private func member(_ type: String, _ bitmap: IconBitmap, size: IconSize, editable: Bool = false) -> some View {
    let selected = editable && store.size == size
    return Button {
      store.send(.sizeSelected(size))
    } label: {
      VStack(spacing: 3) {
        IconImage(bitmap: bitmap, scale: 1)
          .frame(width: 32, height: 32)
        HStack(spacing: 2) {
          Text(type).font(.system(size: 9, design: .monospaced))
          if !editable { Image(systemName: "wand.and.stars").font(.system(size: 7)) }
        }
        .foregroundStyle(ds.colors.textSecondary)
      }
      .frame(width: 54)
      .padding(.top, 6)
      .padding(.bottom, 4)
      .background(
        RoundedRectangle(cornerRadius: 7)
          .fill(selected ? Color.accentColor.opacity(0.12) : Color(nsColor: .controlBackgroundColor))
      )
      .overlay(
        RoundedRectangle(cornerRadius: 7)
          .strokeBorder(selected ? Color.accentColor : Color.primary.opacity(0.08), lineWidth: selected ? 1.5 : 1)
      )
    }
    .buttonStyle(.plain)
    .help(editable ? "Draw the \(size == .large ? "large" : "small") icon" : "\(type) is made from the \(size == .large ? "icl8" : "ics8") when the app builds")
  }
}

// MARK: - Canvas

/// The pixels at the current zoom, on a checkerboard, with a grid.
struct PixelCanvas: View {
  let store: StoreOf<IconEditorFeature>
  let layers: IconLayerStack
  var onPress: () -> Void = {}
  @State private var dragging = false

  var body: some View {
    let flat = layers.flattened()
    let zoom = CGFloat(store.zoom)
    let side = CGFloat(flat.width) * zoom
    Canvas { context, _ in
      for y in 0..<flat.height {
        for x in 0..<flat.width {
          let rect = CGRect(x: CGFloat(x) * zoom, y: CGFloat(y) * zoom, width: zoom, height: zoom)
          let pixel = flat[x, y]
          if pixel.isOpaque {
            context.fill(Path(rect), with: .color(Color(rgb: pixel.color)))
          } else {
            let light = (x + y).isMultiple(of: 2)
            context.fill(Path(rect), with: .color(light ? .white : Color(white: 0.94)))
          }
        }
      }
      if store.showGrid && zoom >= 6 {
        var grid = Path()
        for i in 1..<flat.width {
          let p = CGFloat(i) * zoom
          grid.move(to: CGPoint(x: p, y: 0))
          grid.addLine(to: CGPoint(x: p, y: side))
          grid.move(to: CGPoint(x: 0, y: p))
          grid.addLine(to: CGPoint(x: side, y: p))
        }
        context.stroke(grid, with: .color(.black.opacity(0.12)), lineWidth: 1 / (NSScreen.main?.backingScaleFactor ?? 2))
      }
    }
    .frame(width: side, height: side)
    .overlay(Rectangle().strokeBorder(Color.black.opacity(0.2), lineWidth: 1))
    .shadow(color: .black.opacity(0.1), radius: 4, y: 2)
    .gesture(
      DragGesture(minimumDistance: 0)
        .onChanged { value in
          let pixel = pixel(at: value.location, size: flat.width)
          if dragging {
            store.send(.pointerDragged(pixel))
          } else {
            dragging = true
            onPress()
            let secondary = NSEvent.modifierFlags.contains(.option)
            store.send(.pointerDown(pixel, secondary: secondary))
          }
        }
        .onEnded { _ in
          dragging = false
          store.send(.pointerUp)
        }
    )
    .onContinuousHover { phase in
      switch phase {
      case .active(let location): store.send(.pointerHovered(pixel(at: location, size: flat.width)))
      case .ended: store.send(.pointerHovered(nil))
      }
    }
    .help("Option-click draws with the background colour")
  }

  private func pixel(at point: CGPoint, size: Int) -> IconEditorFeature.Pixel {
    let zoom = CGFloat(store.zoom)
    return .init(min(size - 1, max(0, Int(point.x / zoom))), min(size - 1, max(0, Int(point.y / zoom))))
  }
}

// MARK: - Tools

struct ToolPalette: View {
  @Bindable var store: StoreOf<IconEditorFeature>

  var body: some View {
    VStack(spacing: 2) {
      ForEach(IconTool.allCases) { tool in
        Button {
          store.send(.toolSelected(tool))
        } label: {
          Image(systemName: tool.systemImage)
            .font(.system(size: 14))
            .frame(width: 30, height: 30)
            .foregroundStyle(store.tool == tool ? Color.white : Color.primary)
            .background(RoundedRectangle(cornerRadius: 7).fill(store.tool == tool ? Color.accentColor : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("\(tool.title) (\(String(tool.shortcut).uppercased()))")
      }
      Divider().frame(width: 28).padding(.vertical, 3)
      Button { store.send(.flipHorizontally) } label: {
        Image(systemName: "arrow.left.and.right.righttriangle.left.righttriangle.right")
          .font(.system(size: 13))
          .frame(width: 30, height: 30)
          .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .help("Flip the layer horizontally")
      Divider().frame(width: 28).padding(.vertical, 3)
      ColorWell(store: store)
    }
    .padding(5)
    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
    .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.primary.opacity(0.08)))
    .shadow(color: .black.opacity(0.08), radius: 8, y: 3)
  }
}

/// Foreground over background, as in every paint program since MacPaint.
struct ColorWell: View {
  let store: StoreOf<IconEditorFeature>

  var body: some View {
    ZStack(alignment: .topLeading) {
      ColorSwatch(color: store.background, size: 18)
        .offset(x: 10, y: 11)
        .onTapGesture { store.send(.swapColorsTapped) }
      ColorSwatch(color: store.foreground, size: 18)
        .onTapGesture { store.send(.swapColorsTapped) }
    }
    .frame(width: 30, height: 32, alignment: .topLeading)
    .help("Foreground and background colours. Click to swap.")
  }
}

struct ZoomControl: View {
  let store: StoreOf<IconEditorFeature>
  let undo: () -> Void
  let redo: () -> Void

  var body: some View {
    HStack(spacing: 2) {
      Button { store.send(.zoomChanged(store.zoom - 2)) } label: { Image(systemName: "minus").frame(width: 24, height: 22) }
      Text("\(store.zoom)×")
        .font(.system(size: 11, weight: .semibold))
        .frame(width: 32)
      Button { store.send(.zoomChanged(store.zoom + 2)) } label: { Image(systemName: "plus").frame(width: 24, height: 22) }
      Button { store.send(.binding(.set(\.showGrid, !store.showGrid))) } label: {
        Image(systemName: "grid")
          .frame(width: 26, height: 22)
          .background(RoundedRectangle(cornerRadius: 5).fill(store.showGrid ? Color.primary.opacity(0.08) : .clear))
      }
      .help("Show the pixel grid")
      Divider().frame(height: 16)
      Button(action: undo) { Image(systemName: "arrow.uturn.backward").frame(width: 26, height: 22) }
        .disabled(store.undoStack.isEmpty)
        .help("Undo (⌘Z)")
      Button(action: redo) { Image(systemName: "arrow.uturn.forward").frame(width: 26, height: 22) }
        .disabled(store.redoStack.isEmpty)
        .help("Redo (⇧⌘Z)")
    }
    .buttonStyle(.plain)
    .padding(3)
    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.primary.opacity(0.08)))
  }
}

// MARK: - Shared pieces

/// A bitmap drawn with hard pixels.
public struct IconImage: View {
  let bitmap: IconBitmap
  let scale: CGFloat

  public init(bitmap: IconBitmap, scale: CGFloat = 1) {
    self.bitmap = bitmap
    self.scale = scale
  }

  public var body: some View {
    if let image = bitmap.cgImage {
      Image(decorative: image, scale: 1)
        .resizable()
        .interpolation(.none)
        .frame(width: CGFloat(bitmap.width) * scale, height: CGFloat(bitmap.height) * scale)
    }
  }
}

struct ColorSwatch: View {
  let color: IconColor
  let size: CGFloat

  var body: some View {
    RoundedRectangle(cornerRadius: size > 12 ? 3 : 2)
      .fill(Color(rgb: color))
      .frame(width: size, height: size)
      .overlay(RoundedRectangle(cornerRadius: size > 12 ? 3 : 2).strokeBorder(Color.black.opacity(0.25), lineWidth: 1))
  }
}

extension Color {
  init(rgb: IconColor) {
    self.init(.sRGB, red: Double(rgb.r) / 255, green: Double(rgb.g) / 255, blue: Double(rgb.b) / 255)
  }
}

/// What the window's undo manager files icon edits under.
final class UndoTarget {}
