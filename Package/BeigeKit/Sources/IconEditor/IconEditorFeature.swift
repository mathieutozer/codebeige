import BeigeModels
import ClassicIcons
import ComposableArchitecture
import Foundation

/// The classic colour type; DesignSystem has an IconColor of its own.
public typealias IconColor = ClassicIcons.RGBColor

/// The drawing tools. Ported from IconForge.
public enum IconTool: String, CaseIterable, Equatable, Sendable, Identifiable {
  case move, pencil, eraser, fill, eyedropper, line, rectangle, ellipse

  public var id: String { rawValue }

  public var title: String {
    switch self {
    case .move: "Move Layer"
    case .pencil: "Pencil"
    case .eraser: "Eraser"
    case .fill: "Fill"
    case .eyedropper: "Eyedropper"
    case .line: "Line"
    case .rectangle: "Rectangle"
    case .ellipse: "Oval"
    }
  }

  public var systemImage: String {
    switch self {
    case .move: "arrow.up.and.down.and.arrow.left.and.right"
    case .pencil: "pencil"
    case .eraser: "eraser"
    case .fill: "drop.fill"
    case .eyedropper: "eyedropper"
    case .line: "line.diagonal"
    case .rectangle: "rectangle"
    case .ellipse: "oval"
    }
  }

  public var shortcut: Character {
    switch self {
    case .move: "v"
    case .pencil: "p"
    case .eraser: "e"
    case .fill: "g"
    case .eyedropper: "i"
    case .line: "l"
    case .rectangle: "r"
    case .ellipse: "o"
    }
  }
}

/// Which of the icon's two sizes is on the canvas.
public enum IconSize: Int, CaseIterable, Equatable, Sendable {
  case large = 32
  case small = 16
}

@Reducer
public struct IconEditorFeature {
  @ObservableState
  public struct State: Equatable {
    public var icons: IdentifiedArrayOf<IconDefinition>
    public var selectedIconID: IconDefinition.ID?
    public var size: IconSize = .large
    public var tool: IconTool = .pencil
    public var foreground = IconColor(hex: "9999FF")!
    public var background = IconColor.white
    public var zoom = 14
    public var showGrid = true
    public var snapToPalette = true
    public var palettes: [IconPalette] = IconPalette.builtIn
    public var paletteID = IconPalette.apple8.id
    /// The pixel under the pointer, for the status bar.
    public var hover: Pixel?
    /// Layers being drawn on; written back to the icon when the stroke ends.
    public var stroke: Stroke?
    public var undoStack: [IconDefinition] = []
    public var redoStack: [IconDefinition] = []
    /// Counts new edits (not undos or redos), so the window's undo manager
    /// can offer each one to ⌘Z.
    public var editCount = 0
    @Presents public var newIcon: NewIconFeature.State?

    public init(icons: IdentifiedArrayOf<IconDefinition> = []) {
      self.icons = icons
    }

    public var selectedIcon: IconDefinition? { selectedIconID.flatMap { icons[id: $0] } }

    public var palette: IconPalette { palettes.first { $0.id == paletteID } ?? .apple8 }

    /// The layers on the canvas: mid-stroke ones, else the icon's own. A
    /// small icon nobody has drawn yet shows the large one shrunk.
    public var layers: IconLayerStack? {
      if let stroke { return stroke.layers }
      guard let icon = selectedIcon else { return nil }
      switch size {
      case .large: return icon.large
      case .small: return icon.small ?? IconLayerStack(size: 16, bitmap: icon.large.flattened().scaled(to: 16, 16))
      }
    }

    /// The icon as it will build, including any stroke in progress.
    public var family: IconFamily? {
      guard var icon = selectedIcon else { return nil }
      if let stroke {
        switch size {
        case .large: icon.large = stroke.layers
        case .small: icon.small = stroke.layers
        }
      }
      return icon.family
    }

    public var isSmallDerived: Bool { selectedIcon?.small == nil }
  }

  public struct Pixel: Equatable, Sendable {
    public var x: Int
    public var y: Int
    public init(_ x: Int, _ y: Int) {
      self.x = x
      self.y = y
    }
  }

  public struct Stroke: Equatable, Sendable {
    public var before: IconLayerStack
    public var layers: IconLayerStack
    public var start: Pixel
    public var last: Pixel
    public var color: IconColor?
  }

  public enum Action: BindableAction {
    case binding(BindingAction<State>)
    case onAppear
    case palettesLoaded([IconPalette])
    case selectIcon(IconDefinition.ID?)
    case sizeSelected(IconSize)
    case toolSelected(IconTool)
    case colorPicked(IconColor)
    case backgroundColorPicked(IconColor)
    case swapColorsTapped
    case zoomChanged(Int)

    // Drawing; `secondary` draws with the background colour.
    case pointerDown(Pixel, secondary: Bool)
    case pointerDragged(Pixel)
    case pointerUp
    case pointerHovered(Pixel?)

    case undo
    case redo
    case flipHorizontally
    /// Moves the active layer's pixels; those pushed past the edge are lost.
    case nudge(dx: Int, dy: Int)
    case clearLayer
    case resetSmallIcon

    // Layers
    case layerSelected(UUID)
    case addLayer
    case deleteLayer(UUID)
    case layerVisibilityToggled(UUID)
    case layerLockToggled(UUID)
    case layerRenamed(UUID, String)
    case moveLayer(from: Int, to: Int)
    case duplicateLayer(UUID)
    case mergeDown
    case flattenLayers
    case imageDropped(Data)

    // The icon itself
    case iconRenamed(IconDefinition.ID, String)
    case resourceIDChanged(IconDefinition.ID, Int)
    case fileTypeChanged(IconDefinition.ID, String?)
    case deleteIcon(IconDefinition.ID)
    case addIcon(IconDefinition)
    /// A whole new version of an icon, from an agent; undoable like a stroke.
    case replaceIcon(IconDefinition)
    case newIconButtonTapped
    case newIcon(PresentationAction<NewIconFeature.Action>)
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
          await send(.palettesLoaded(IconLibraryLocation.loadPalettes()))
        }

      case .palettesLoaded(let library):
        state.palettes = IconPalette.builtIn + library
        if !state.palettes.contains(where: { $0.id == state.paletteID }) { state.paletteID = IconPalette.apple8.id }
        return .none

      case .selectIcon(let id):
        guard id != state.selectedIconID else { return .none }
        state.selectedIconID = id
        state.stroke = nil
        state.undoStack = []
        state.redoStack = []
        return .none

      case .sizeSelected(let size):
        state.size = size
        state.stroke = nil
        return .none

      case .toolSelected(let tool):
        state.tool = tool
        return .none

      case .colorPicked(let color):
        state.foreground = state.snapToPalette ? ApplePalette.nearest(to: color, in: state.palette.colors) : color
        return .none

      case .backgroundColorPicked(let color):
        state.background = state.snapToPalette ? ApplePalette.nearest(to: color, in: state.palette.colors) : color
        return .none

      case .swapColorsTapped:
        (state.foreground, state.background) = (state.background, state.foreground)
        return .none

      case .zoomChanged(let zoom):
        state.zoom = min(32, max(4, zoom))
        return .none

      // MARK: Drawing

      case .pointerDown(let pixel, let secondary):
        guard let layers = state.layers, let index = layers.activeIndex else { return .none }
        if state.tool == .eyedropper {
          let picked = layers.flattened()[pixel.x, pixel.y]
          if picked.isOpaque {
            if secondary { state.background = picked.color } else { state.foreground = picked.color }
          }
          return .none
        }
        guard !layers.layers[index].isLocked, layers.layers[index].isVisible else { return .none }
        let color: IconColor? = state.tool == .eraser ? nil : (secondary ? state.background : state.foreground)
        var stroke = Stroke(before: layers, layers: layers, start: pixel, last: pixel, color: color)
        switch state.tool {
        case .move:
          break
        case .pencil, .eraser:
          stroke.layers.layers[index].bitmap.plot(pixel.x, pixel.y, color)
        case .fill:
          stroke.layers.layers[index].bitmap.floodFill(pixel.x, pixel.y, color: color)
        case .line, .rectangle, .ellipse:
          drawShape(state.tool, &stroke, index: index)
        case .eyedropper:
          break
        }
        state.stroke = stroke
        return .none

      case .pointerDragged(let pixel):
        state.hover = pixel
        guard var stroke = state.stroke, let index = stroke.layers.activeIndex, pixel != stroke.last else { return .none }
        switch state.tool {
        case .pencil, .eraser:
          stroke.layers.layers[index].bitmap.line(
            from: (stroke.last.x, stroke.last.y), to: (pixel.x, pixel.y), color: stroke.color)
          stroke.last = pixel
        case .line, .rectangle, .ellipse:
          stroke.last = pixel
          stroke.layers = stroke.before
          drawShape(state.tool, &stroke, index: index)
        case .move:
          // Always from where the drag began, so nothing is lost mid-drag.
          stroke.last = pixel
          stroke.layers.layers[index].bitmap = stroke.before.layers[index].bitmap.offset(
            dx: pixel.x - stroke.start.x, dy: pixel.y - stroke.start.y)
        case .fill, .eyedropper:
          break
        }
        state.stroke = stroke
        return .none

      case .pointerUp:
        guard let stroke = state.stroke else { return .none }
        state.stroke = nil
        guard stroke.layers != stroke.before else { return .none }
        commit(&state) { icon, size in icon.setLayers(stroke.layers, for: size) }
        return .none

      case .pointerHovered(let pixel):
        state.hover = pixel
        return .none

      case .undo:
        guard let previous = state.undoStack.popLast(), let current = state.selectedIcon else { return .none }
        state.redoStack.append(current)
        state.icons[id: previous.id] = previous
        return .none

      case .redo:
        guard let next = state.redoStack.popLast(), let current = state.selectedIcon else { return .none }
        state.undoStack.append(current)
        state.icons[id: next.id] = next
        return .none

      case .flipHorizontally:
        editActiveLayer(&state) { $0.bitmap = $0.bitmap.flippedHorizontally() }
        return .none

      case .nudge(let dx, let dy):
        editActiveLayer(&state) { $0.bitmap = $0.bitmap.offset(dx: dx, dy: dy) }
        return .none

      case .clearLayer:
        editActiveLayer(&state) { $0.bitmap = IconBitmap(size: $0.bitmap.width) }
        return .none

      case .resetSmallIcon:
        commit(&state) { icon, _ in icon.small = nil }
        return .none

      // MARK: Layers

      case .layerSelected(let id):
        guard let icon = state.selectedIcon else { return .none }
        var layers = icon.layers(for: state.size)
        layers.activeLayerID = id
        // Choosing a layer isn't an edit worth undoing.
        let size = state.size
        state.icons[id: icon.id]?.setLayers(layers, for: size)
        return .none

      case .addLayer:
        editLayers(&state) { $0.addLayer() }
        return .none

      case .deleteLayer(let id):
        editLayers(&state) { $0.removeLayer(id: id) }
        return .none

      case .layerVisibilityToggled(let id):
        editLayers(&state) { layers in
          if let i = layers.layers.firstIndex(where: { $0.id == id }) { layers.layers[i].isVisible.toggle() }
        }
        return .none

      case .layerLockToggled(let id):
        editLayers(&state) { layers in
          if let i = layers.layers.firstIndex(where: { $0.id == id }) { layers.layers[i].isLocked.toggle() }
        }
        return .none

      case .layerRenamed(let id, let name):
        editLayers(&state) { layers in
          if let i = layers.layers.firstIndex(where: { $0.id == id }) { layers.layers[i].name = name }
        }
        return .none

      case .moveLayer(let from, let to):
        editLayers(&state) { $0.moveLayer(from: from, to: to) }
        return .none

      case .duplicateLayer(let id):
        editLayers(&state) { $0.duplicateLayer(id: id) }
        return .none

      case .mergeDown:
        editLayers(&state) { $0.mergeDown() }
        return .none

      case .flattenLayers:
        editLayers(&state) { $0.flatten() }
        return .none

      case .imageDropped(let data):
        guard let image = IconBitmap(imageData: data) else { return .none }
        let size = state.size.rawValue
        // Scale to fit, keeping hard pixels, then snap to the palette.
        var bitmap = image.width == size && image.height == size ? image : image.scaled(to: size, size)
        if state.snapToPalette { bitmap = bitmap.mapped(to: state.palette.colors) }
        editLayers(&state) { layers in
          layers.addLayer(name: "Image")
          if let i = layers.activeIndex { layers.layers[i].bitmap = bitmap }
        }
        return .none

      // MARK: Icons

      case .iconRenamed(let id, let name):
        state.icons[id: id]?.name = name
        return .none

      case .resourceIDChanged(let id, let resourceID):
        state.icons[id: id]?.resourceID = resourceID
        return .none

      case .fileTypeChanged(let id, let type):
        state.icons[id: id]?.fileType = type.flatMap { $0.isEmpty ? nil : $0 }
        return .none

      case .deleteIcon(let id):
        state.icons.remove(id: id)
        if state.selectedIconID == id {
          state.selectedIconID = nil
          state.undoStack = []
          state.redoStack = []
        }
        return .none

      case .addIcon(let icon):
        state.icons.append(icon)
        state.selectedIconID = icon.id
        state.size = .large
        state.undoStack = []
        state.redoStack = []
        return .none

      case .replaceIcon(let icon):
        guard let before = state.icons[id: icon.id], before != icon else { return .none }
        if state.selectedIconID == icon.id {
          state.stroke = nil
          state.undoStack.append(before)
          state.redoStack = []
          state.editCount += 1
        }
        state.icons[id: icon.id] = icon
        return .none

      case .newIconButtonTapped:
        let hasAppIcon = state.icons.contains { $0.fileType == "APPL" }
        state.newIcon = NewIconFeature.State(
          resourceID: state.icons.isEmpty ? 128 : Array(state.icons).nextResourceID,
          name: hasAppIcon ? "Untitled Icon" : "App Icon",
          role: hasAppIcon ? .none : .application)
        return .none

      case .newIcon(.presented(.delegate(.create(let icon)))):
        state.newIcon = nil
        return .send(.addIcon(icon))

      case .newIcon:
        return .none
      }
    }
    .ifLet(\.$newIcon, action: \.newIcon) {
      NewIconFeature()
    }
  }

  /// Draws the stroke's line, rectangle or oval from its start to its end.
  private func drawShape(_ tool: IconTool, _ stroke: inout Stroke, index: Int) {
    let from = (stroke.start.x, stroke.start.y)
    let to = (stroke.last.x, stroke.last.y)
    switch tool {
    case .line: stroke.layers.layers[index].bitmap.line(from: from, to: to, color: stroke.color)
    case .rectangle: stroke.layers.layers[index].bitmap.rectangle(from: from, to: to, color: stroke.color)
    case .ellipse: stroke.layers.layers[index].bitmap.ellipse(from: from, to: to, color: stroke.color)
    default: break
    }
  }

  /// Changes the selected icon, remembering it for undo.
  private func commit(_ state: inout State, _ change: (inout IconDefinition, IconSize) -> Void) {
    guard var icon = state.selectedIcon else { return }
    let before = icon
    change(&icon, state.size)
    guard icon != before else { return }
    state.undoStack.append(before)
    if state.undoStack.count > 100 { state.undoStack.removeFirst() }
    state.redoStack = []
    state.editCount += 1
    state.icons[id: icon.id] = icon
  }

  private func editLayers(_ state: inout State, _ change: (inout IconLayerStack) -> Void) {
    commit(&state) { icon, size in
      var layers = icon.layers(for: size)
      change(&layers)
      icon.setLayers(layers, for: size)
    }
  }

  private func editActiveLayer(_ state: inout State, _ change: (inout IconLayer) -> Void) {
    editLayers(&state) { layers in
      guard let i = layers.activeIndex, !layers.layers[i].isLocked else { return }
      change(&layers.layers[i])
    }
  }
}

extension IconDefinition {
  /// The layers for one size; a small icon not drawn yet starts from the
  /// large one shrunk.
  public func layers(for size: IconSize) -> IconLayerStack {
    switch size {
    case .large: large
    case .small: small ?? IconLayerStack(size: 16, bitmap: large.flattened().scaled(to: 16, 16))
    }
  }

  public mutating func setLayers(_ layers: IconLayerStack, for size: IconSize) {
    switch size {
    case .large: large = layers
    case .small: small = layers
    }
  }
}
