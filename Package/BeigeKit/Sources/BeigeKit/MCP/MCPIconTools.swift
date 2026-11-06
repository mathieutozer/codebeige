import BeigeModels
import ClassicIcons
import ComposableArchitecture
import Foundation
import IconCatalog

extension MCPServer {
  var iconTools: [MCPTool] {
    [
      MCPTool(
        name: "list_icons",
        description: "Lists the project's icons: name, resource ID, Finder file type, layers, and whether the 16×16 is drawn or made from the 32×32. Builds turn each into ICN#, icl4, icl8, ics#, ics4 and ics8; icons with a file type also go in the app's BNDL."
      ) { arguments in
        let store = try self.store(for: arguments)
        let icons = store.withState { Array($0.iconEditor.icons) }
        return .json(icons.map { icon in
          [
            "id": icon.id, "name": icon.name, "resourceID": icon.resourceID, "fileType": icon.fileType ?? NSNull(),
            "largeLayers": icon.large.layers.map(\.name), "smallLayers": icon.small?.layers.map(\.name) ?? NSNull(),
          ] as [String: Any]
        })
      },

      MCPTool(
        name: "add_icon",
        description: "Adds an icon drawn from a template, or a blank one, and shows it in the editor. Use file_type \"APPL\" for the app's own Finder icon (one per app), or a document type such as \"TEXT\" for documents the app creates.",
        properties: [
          "name": Schema.string("Icon name, e.g. \"App Icon\"."),
          "template": Schema.string("What to start from.", enum: IconTemplate.allCases.map(\.rawValue) + ["blank"]),
          "color": Schema.string("Optional base colour for folder, stationery, application and extension templates, as #RRGGBB."),
          "shading": Schema.string("Optional shading style.", enum: IconTemplate.Shading.allCases.map(\.rawValue)),
          "shadow": Schema.boolean("Optional; false drops the drop shadow."),
          "file_type": Schema.string("Optional 4-character Finder file type: APPL for the app icon, or a document type."),
          "resource_id": Schema.integer("Optional resource ID. Defaults to 128 for the first icon, then the next free ID."),
        ],
        required: ["name", "template"]
      ) { arguments in
        let store = try self.store(for: arguments)
        let name = try arguments.requireString("name")
        let templateName = try arguments.requireString("template")
        let icons = store.withState { Array($0.iconEditor.icons) }
        let resourceID = arguments.int("resource_id") ?? (icons.isEmpty ? 128 : icons.nextResourceID)
        if icons.contains(where: { $0.resourceID == resourceID }) { throw MCPError("Resource ID \(resourceID) is taken.") }
        let fileType = arguments.string("file_type")
        if let fileType, fileType.count != 4 { throw MCPError("file_type must be 4 characters.") }
        var options = IconTemplate.Options()
        if let hex = arguments.string("color") {
          guard let color = RGBColor(hex: hex) else { throw MCPError("color must look like #CCCCFF.") }
          options.color = color
        }
        if let shading = arguments.string("shading") {
          guard let value = IconTemplate.Shading(rawValue: shading) else { throw MCPError("Unknown shading \(shading).") }
          options.shading = value
        }
        if let shadow = arguments.bool("shadow") { options.shadow = shadow }
        let icon: IconDefinition
        if templateName == "blank" {
          icon = .blank(name: name, resourceID: resourceID, fileType: fileType)
        } else {
          guard let template = IconTemplate(rawValue: templateName) else { throw MCPError("Unknown template \(templateName).") }
          icon = .fromTemplate(template, options: options, name: name, resourceID: resourceID, fileType: fileType)
        }
        store.send(.selectionChanged(.icons))
        store.send(.iconEditor(.addIcon(icon)))
        try self.save(store)
        return .text("Added \(name) as icon \(resourceID).")
      },

      MCPTool(
        name: "import_icon_image",
        description: "Adds an image as a new top layer of an icon, scaled to fit and snapped to the Apple 8-bit colours. Transparent pixels stay clear. Draw at 32×32 (or 16×16 for the small icon) for crisp results.",
        properties: [
          "icon": Schema.string("The icon's name or ID."),
          "path": Schema.string("Path to a PNG or other image."),
          "size": Schema.string("Which icon to add it to.", enum: ["large", "small"]),
        ],
        required: ["icon", "path"]
      ) { arguments in
        let store = try self.store(for: arguments)
        let icon = try self.icon(named: try arguments.requireString("icon"), in: store)
        let path = (try arguments.requireString("path") as NSString).expandingTildeInPath
        guard let data = FileManager.default.contents(atPath: path), IconBitmap(imageData: data) != nil else {
          throw MCPError("Couldn't read an image at \(path).")
        }
        store.send(.selectionChanged(.icon(id: icon.id)))
        store.send(.iconEditor(.sizeSelected(arguments.string("size") == "small" ? .small : .large)))
        store.send(.iconEditor(.imageDropped(data)))
        try self.save(store)
        return .text("Added the image to \(icon.name) as a new layer.")
      },

      MCPTool(
        name: "icon_preview",
        description: "Renders an icon the way the Mac will draw it: icl8, icl4, ICN# and the mask at 32×32, then ics8, ics4 and ics# at 16×16, enlarged 4×."
      , properties: ["icon": Schema.string("The icon's name or ID.")], required: ["icon"]) { arguments in
        let store = try self.store(for: arguments)
        let icon = try self.icon(named: try arguments.requireString("icon"), in: store)
        let family = icon.family
        let tiles = [
          family.preview(of: .icl8), family.preview(of: .icl4), family.preview(of: .icnList), family.maskPreview(size: 32),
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
        // A light desktop grey behind, so clear pixels read as clear.
        for y in 0..<sheet.height {
          for x in 0..<sheet.width where !sheet[x, y].isOpaque { sheet[x, y] = IconPixel(RGBColor(0xDD, 0xDD, 0xE6)) }
        }
        guard let png = sheet.pngData() else { throw MCPError("Couldn't render the icon.") }
        return .image(png: png, caption: "\(icon.name): icl8, icl4, ICN#, mask, ics8, ics4, ics#")
      },

      MCPTool(
        name: "add_to_icon_library",
        description: "Extracts every icon, colour icon and cursor from classic files (MacBinary .bin, BinHex .hqx, AppleDouble, AppleSingle, .rsrc, or files with a resource fork) or folders of them, and adds each file to the user's icon library on this Mac. StuffIt archives and disk images aren't read yet.",
        properties: ["paths": Schema.array("Files or folders.", of: ["type": "string"])],
        required: ["paths"],
        projectScoped: false
      ) { arguments in
        let paths = (arguments.values["paths"] as? [String]) ?? []
        guard !paths.isEmpty else { throw MCPError("Give at least one path.") }
        let summary = try IconLibrary.add(paths.map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath) })
        var lines = ["Added \(summary.added) icons from \(summary.files.count) files: \(summary.files.joined(separator: ", "))."]
        if !summary.skipped.isEmpty { lines.append("Skipped: " + summary.skipped.joined(separator: "; ")) }
        return .text(lines.joined(separator: "\n"))
      },

      MCPTool(
        name: "icon_library",
        description: "Lists the icon library's sources with their icon counts, and its palettes. With make_palette_from, first makes a palette from every colour in that source's icons; the icon editor's Palette menu then offers it.",
        properties: [
          "make_palette_from": Schema.string("Optional source name to make a palette from."),
          "show": Schema.boolean("Optional; true opens the Icon Library window for the user."),
        ],
        projectScoped: false
      ) { arguments in
        if arguments.bool("show") == true {
          NotificationCenter.default.post(name: IconLibrary.showRequested, object: nil)
        }
        if let source = arguments.string("make_palette_from") {
          do { _ = try IconLibrary.makePalette(fromSource: source) } catch { throw MCPError("No source named \(source).") }
        }
        let contents = IconLibrary.contents()
        return .json([
          "sources": contents.sources.map { ["name": $0.name, "icons": $0.count] },
          "palettes": contents.palettes.map { ["name": $0.name, "colors": $0.colors.map(\.hex)] },
        ])
      },

      MCPTool(
        name: "delete_icon",
        description: "Removes an icon from the project.",
        properties: ["icon": Schema.string("The icon's name or ID.")],
        required: ["icon"]
      ) { arguments in
        let store = try self.store(for: arguments)
        let icon = try self.icon(named: try arguments.requireString("icon"), in: store)
        store.send(.iconEditor(.deleteIcon(icon.id)))
        try self.save(store)
        return .text("Deleted \(icon.name).")
      },
    ]
  }

  func icon(named nameOrID: String, in store: StoreOf<BeigeFeature>) throws -> IconDefinition {
    let icons = store.withState { Array($0.iconEditor.icons) }
    guard let icon = icons.first(where: { $0.id == nameOrID || $0.name == nameOrID }) else {
      throw MCPError("No icon named \(nameOrID). Icons: \(icons.map(\.name).joined(separator: ", ")).")
    }
    return icon
  }
}
