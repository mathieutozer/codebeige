import BeigeModels
import ClassicIcons
import ComposableArchitecture
import Foundation
import IconEditor

/// Tools for drawing an icon pixel by pixel: an agent paints with
/// operations, reads the pixels back as text, and works in layers.
extension MCPServer {
  var iconDrawingTools: [MCPTool] {
    [
      MCPTool(
        name: "draw_icon",
        description: """
          Draws on one layer of an icon with a list of operations, applied in order as one undoable change, and returns a picture of the result. \
          Coordinates are pixels from the top left: 0…31 for the large icon, 0…15 for the small. Colours are "#RRGGBB" or "clear". \
          Operations: {"op":"pixels","points":[[x,y],…],"color"}, {"op":"line","from":[x,y],"to":[x,y],"color"}, \
          {"op":"rect","from","to","color","filled":bool}, {"op":"oval","from","to","color","filled":bool}, {"op":"fill","at":[x,y],"color"} (flood fill), \
          {"op":"rows","origin":[x,y],"rows":["..KK..",…],"legend":{"K":"#000000","W":"#FFFFFF","x":"clear"}} (one character per pixel; characters not in the legend leave the pixel as it is — the easiest way to paint a whole icon), \
          {"op":"replace_color","from":"#RRGGBB","to"}, {"op":"adjust","hue":degrees,"saturation":×,"brightness":×,"contrast":×}, \
          {"op":"map_palette","palette":"Apple 4-bit"}, {"op":"shift","dx","dy"}, {"op":"flip","axis":"horizontal"|"vertical"}, \
          {"op":"outline","color"} (draws round the shape's edge), {"op":"clear"}. \
          Classic icons are drawn with a 1-pixel black outline, a light fill, a lighter edge top-left, a darker edge bottom-right and a drop shadow; read_icon_pixels shows a template's pixels for reference.
          """,
        properties: [
          "icon": Schema.string("The icon's name or ID."),
          "size": Schema.string("Which icon to draw on. Drawing on the small one stops it being made from the large.", enum: ["large", "small"]),
          "layer": Schema.string("Optional layer name. Defaults to the active layer; a name that doesn't exist makes a new layer on top."),
          "operations": Schema.array("The drawing operations.", of: ["type": "object"]),
          "snap": Schema.string("Optional palette every colour snaps to: \"Apple 8-bit\" (the default, what icl8 can hold), \"Apple 4-bit\", \"Black & White\", a library palette's name, or \"none\"."),
        ],
        required: ["icon", "operations"]
      ) { arguments in
        let store = try self.store(for: arguments)
        var icon = try self.icon(named: try arguments.requireString("icon"), in: store)
        let size: IconSize = arguments.string("size") == "small" ? .small : .large
        guard let operations = arguments.values["operations"] as? [[String: Any]], !operations.isEmpty else {
          throw MCPError("operations must be a list of objects.")
        }
        let edits = try operations.enumerated().map { index, operation in
          do { return try Self.edit(from: operation, palettes: self.palettes()) } catch let error as MCPError {
            throw MCPError("Operation \(index + 1): \(error.message)")
          }
        }
        let palette = try self.snapPalette(arguments.string("snap"))
        var layers = icon.layers(for: size)
        let index = Self.layerIndex(named: arguments.string("layer"), in: &layers)
        guard !layers.layers[index].isLocked else { throw MCPError("Layer \(layers.layers[index].name) is locked.") }
        for edit in edits { layers.layers[index].bitmap.apply(edit, snapTo: palette) }
        icon.setLayers(layers, for: size)
        store.send(.selectionChanged(.icon(id: icon.id)))
        store.send(.iconEditor(.sizeSelected(size)))
        store.send(.iconEditor(.replaceIcon(icon)))
        try self.save(store)
        return try self.preview(icon, caption: "\(icon.name), layer \(layers.layers[index].name): \(edits.count) operation\(edits.count == 1 ? "" : "s") applied.")
      },

      MCPTool(
        name: "read_icon_pixels",
        description: "Returns an icon's pixels as text rows, one character per pixel, \".\" for clear, with a legend of the colours. Reads one layer, or by default all visible layers flattened. Also lists the layers. Useful to see a template's pixels before drawing your own.",
        properties: [
          "icon": Schema.string("The icon's name or ID."),
          "size": Schema.string("Which icon to read.", enum: ["large", "small"]),
          "layer": Schema.string("Optional layer name; leave out for all visible layers together."),
        ],
        required: ["icon"]
      ) { arguments in
        let store = try self.store(for: arguments)
        let icon = try self.icon(named: try arguments.requireString("icon"), in: store)
        let size: IconSize = arguments.string("size") == "small" ? .small : .large
        let layers = icon.layers(for: size)
        let bitmap: IconBitmap
        if let name = arguments.string("layer") {
          guard let layer = layers.layers.first(where: { $0.name == name }) else {
            throw MCPError("No layer named \(name). Layers: \(layers.layers.map(\.name).joined(separator: ", ")).")
          }
          bitmap = layer.bitmap
        } else {
          bitmap = layers.flattened()
        }
        let art = bitmap.asciiArt()
        return .json([
          "icon": icon.name, "size": "\(bitmap.width)×\(bitmap.height)", "rows": art.rows, "legend": art.legend,
          "layers": layers.layers.map {
            ["name": $0.name, "visible": $0.isVisible, "locked": $0.isLocked, "active": $0.id == layers.activeLayerID] as [String: Any]
          },
          "smallIsDrawn": icon.small != nil,
        ])
      },

      MCPTool(
        name: "icon_layers",
        description: "Changes an icon's layers. Layers are listed topmost first. Actions: add (name), delete, rename (name), move (to_index, 0 is the top), hide, show, lock, unlock, duplicate, merge_down, flatten, select.",
        properties: [
          "icon": Schema.string("The icon's name or ID."),
          "size": Schema.string("Which icon's layers.", enum: ["large", "small"]),
          "action": Schema.string(
            "What to do.",
            enum: ["add", "delete", "rename", "move", "hide", "show", "lock", "unlock", "duplicate", "merge_down", "flatten", "select"]),
          "layer": Schema.string("The layer to act on; defaults to the active one."),
          "name": Schema.string("New name, for add and rename."),
          "to_index": Schema.integer("New position for move; 0 is the top."),
        ],
        required: ["icon", "action"]
      ) { arguments in
        let store = try self.store(for: arguments)
        var icon = try self.icon(named: try arguments.requireString("icon"), in: store)
        let size: IconSize = arguments.string("size") == "small" ? .small : .large
        var layers = icon.layers(for: size)
        let action = try arguments.requireString("action")
        let target: Int
        if let name = arguments.string("layer") {
          guard let index = layers.layers.firstIndex(where: { $0.name == name }) else {
            throw MCPError("No layer named \(name). Layers: \(layers.layers.map(\.name).joined(separator: ", ")).")
          }
          target = index
        } else {
          target = layers.activeIndex ?? 0
        }
        let id = layers.layers[target].id
        switch action {
        case "add": layers.addLayer(name: arguments.string("name"))
        case "delete":
          guard layers.layers.count > 1 else { throw MCPError("An icon keeps at least one layer.") }
          layers.removeLayer(id: id)
        case "rename": layers.layers[target].name = try arguments.requireString("name")
        case "move": layers.moveLayer(from: target, to: min(max(0, try arguments.requireInt("to_index")), layers.layers.count - 1))
        case "hide": layers.layers[target].isVisible = false
        case "show": layers.layers[target].isVisible = true
        case "lock": layers.layers[target].isLocked = true
        case "unlock": layers.layers[target].isLocked = false
        case "duplicate": layers.duplicateLayer(id: id)
        case "merge_down":
          layers.activeLayerID = id
          layers.mergeDown()
        case "flatten": layers.flatten()
        case "select": layers.activeLayerID = id
        default: throw MCPError("Unknown action \(action).")
        }
        icon.setLayers(layers, for: size)
        store.send(.selectionChanged(.icon(id: icon.id)))
        store.send(.iconEditor(.sizeSelected(size)))
        store.send(.iconEditor(.replaceIcon(icon)))
        try self.save(store)
        let list = layers.layers.map { ($0.id == layers.activeLayerID ? "*" : "") + $0.name + ($0.isVisible ? "" : " (hidden)") }
        return .text("Layers, top first: \(list.joined(separator: ", ")).")
      },

      MCPTool(
        name: "set_icon_properties",
        description: "Changes an icon's name, resource ID or Finder file type (APPL for the app's own icon, a document type, or \"\" for none). With small: \"derive\", the 16×16 goes back to being made from the 32×32.",
        properties: [
          "icon": Schema.string("The icon's name or ID."),
          "name": Schema.string("Optional new name."),
          "resource_id": Schema.integer("Optional new resource ID."),
          "file_type": Schema.string("Optional 4-character file type, or \"\" for none."),
          "small": Schema.string("Optional; \"derive\" makes the small icon from the large again.", enum: ["derive"]),
        ],
        required: ["icon"]
      ) { arguments in
        let store = try self.store(for: arguments)
        var icon = try self.icon(named: try arguments.requireString("icon"), in: store)
        let others = store.withState { Array($0.iconEditor.icons) }.filter { $0.id != icon.id }
        if let name = arguments.string("name") { icon.name = name }
        if let id = arguments.int("resource_id") {
          guard (-32768...32767).contains(id), !others.contains(where: { $0.resourceID == id }) else {
            throw MCPError("Resource ID \(id) is taken or out of range.")
          }
          icon.resourceID = id
        }
        if let type = arguments.string("file_type") {
          guard type.isEmpty || type.count == 4 else { throw MCPError("file_type must be 4 characters, or empty.") }
          icon.fileType = type.isEmpty ? nil : type
        }
        if arguments.string("small") == "derive" { icon.small = nil }
        store.send(.iconEditor(.replaceIcon(icon)))
        try self.save(store)
        return .text("\(icon.name): ID \(icon.resourceID), file type \(icon.fileType ?? "none"), small icon \(icon.small == nil ? "made from the large one" : "drawn").")
      },
    ]
  }

  // MARK: - Helpers

  /// The family enlarged, as the Mac will draw each type.
  func preview(_ icon: IconDefinition, caption: String) throws -> MCPToolResult {
    let family = icon.family
    let tiles = [
      family.preview(of: .icl8), family.preview(of: .icl4), family.preview(of: .icnList),
      family.preview(of: .ics8), family.preview(of: .ics4), family.preview(of: .icsList),
    ]
    let scale = 4
    var sheet = IconBitmap(width: tiles.count * 40 * scale, height: 40 * scale)
    for (column, tile) in tiles.enumerated() {
      for y in 0..<tile.height * scale {
        for x in 0..<tile.width * scale {
          sheet[column * 40 * scale + 4 * scale + x, 4 * scale + y] = tile[x / scale, y / scale]
        }
      }
    }
    for y in 0..<sheet.height {
      for x in 0..<sheet.width where !sheet[x, y].isOpaque { sheet[x, y] = IconPixel(RGBColor(0xDD, 0xDD, 0xE6)) }
    }
    guard let png = sheet.pngData() else { throw MCPError("Couldn't render the icon.") }
    return .image(png: png, caption: caption + " Shown: icl8, icl4, ICN#, ics8, ics4, ics#.")
  }

  func palettes() -> [IconPalette] {
    IconPalette.builtIn + IconLibraryLocation.loadPalettes()
  }

  private func snapPalette(_ name: String?) throws -> [RGBColor]? {
    guard let name else { return ApplePalette.eightBit }
    if name.lowercased() == "none" { return nil }
    guard let palette = palettes().first(where: { $0.name.lowercased() == name.lowercased() }) else {
      throw MCPError("No palette named \(name). Palettes: \(palettes().map(\.name).joined(separator: ", ")), none.")
    }
    return palette.colors
  }

  /// The named layer, made on top when it doesn't exist; else the active one.
  private static func layerIndex(named name: String?, in layers: inout IconLayerStack) -> Int {
    guard let name else { return layers.activeIndex ?? 0 }
    if let index = layers.layers.firstIndex(where: { $0.name == name }) { return index }
    layers.activeLayerID = layers.layers.first?.id
    layers.addLayer(name: name)
    return layers.activeIndex ?? 0
  }

  static func edit(from operation: [String: Any], palettes: [IconPalette]) throws -> IconEdit {
    guard let op = operation["op"] as? String else { throw MCPError("each operation needs an \"op\".") }
    func point(_ key: String) throws -> (x: Int, y: Int) {
      guard let values = operation[key] as? [Any], values.count == 2,
        let x = (values[0] as? NSNumber)?.intValue, let y = (values[1] as? NSNumber)?.intValue
      else { throw MCPError("\(op) needs \"\(key)\": [x, y].") }
      return (x, y)
    }
    func color(_ key: String = "color") throws -> RGBColor? {
      guard let string = operation[key] as? String else { throw MCPError("\(op) needs \"\(key)\": \"#RRGGBB\" or \"clear\".") }
      return try parseColor(string)
    }
    func parseColor(_ string: String) throws -> RGBColor? {
      if string.lowercased() == "clear" { return nil }
      guard let parsed = RGBColor(hex: string) else { throw MCPError("\(string) isn't a colour; use #RRGGBB or clear.") }
      return parsed
    }
    func number(_ key: String, _ fallback: Double) -> Double { (operation[key] as? NSNumber)?.doubleValue ?? fallback }
    let filled = (operation["filled"] as? Bool) ?? false

    switch op {
    case "pixels":
      guard let points = operation["points"] as? [[Any]] else { throw MCPError("pixels needs \"points\": [[x, y], …].") }
      let parsed = points.compactMap { p -> (x: Int, y: Int)? in
        guard p.count == 2, let x = (p[0] as? NSNumber)?.intValue, let y = (p[1] as? NSNumber)?.intValue else { return nil }
        return (x, y)
      }
      return .pixels(parsed, try color())
    case "line": return .line(from: try point("from"), to: try point("to"), try color())
    case "rect", "rectangle": return .rectangle(from: try point("from"), to: try point("to"), try color(), filled: filled)
    case "oval", "ellipse": return .oval(from: try point("from"), to: try point("to"), try color(), filled: filled)
    case "fill": return .fill(at: try point("at"), try color())
    case "rows":
      guard let rows = operation["rows"] as? [String], let legend = operation["legend"] as? [String: String] else {
        throw MCPError("rows needs \"rows\": [\"…\"] and \"legend\": {\"K\": \"#000000\"}.")
      }
      var map: [Character: RGBColor?] = [:]
      for (key, value) in legend {
        guard key.count == 1, let character = key.first else { throw MCPError("legend keys are single characters.") }
        map[character] = try parseColor(value)
      }
      return .rows(origin: (try? point("origin")) ?? (0, 0), rows: rows, legend: map)
    case "replace_color":
      guard let from = try color("from") else { throw MCPError("replace_color needs a \"from\" colour.") }
      return .replaceColor(from, with: try color("to"))
    case "adjust":
      return .adjust(
        ColorAdjustment(
          hue: number("hue", 0), saturation: number("saturation", 1), brightness: number("brightness", 1),
          contrast: number("contrast", 1)))
    case "map_palette":
      let name = (operation["palette"] as? String) ?? "Apple 8-bit"
      guard let palette = palettes.first(where: { $0.name.lowercased() == name.lowercased() }) else {
        throw MCPError("No palette named \(name).")
      }
      return .mapToPalette(palette.colors)
    case "shift": return .shift(dx: Int(number("dx", 0)), dy: Int(number("dy", 0)))
    case "flip": return (operation["axis"] as? String) == "vertical" ? .flipVertically : .flipHorizontally
    case "outline":
      guard let outline = try color() else { throw MCPError("outline needs a colour.") }
      return .outline(outline)
    case "clear": return .clear
    default: throw MCPError("unknown op \(op).")
    }
  }
}
