import AppKit
import BeigeModels

/// Renders a Classic Mac menu bar and dropdowns using Core Graphics
public class ClassicMenuBarView: NSView {
  public var menus: [MenuDefinition] = [] {
    didSet { needsDisplay = true }
  }

  /// Which menu title index is "open" (showing dropdown), nil if none
  public var openMenuIndex: Int? {
    didSet { needsDisplay = true }
  }

  // MARK: Editing

  /// Draws "+ Menu" / "+ Item" affordances and makes items clickable.
  public var isEditable = false {
    didSet { needsDisplay = true }
  }
  /// Item drawn with the editor's selection ring.
  public var selectedItemId: String? {
    didSet { needsDisplay = true }
  }
  /// When true the open menu's title is drawn with the selection ring too.
  public var isMenuTitleSelected = false {
    didSet { needsDisplay = true }
  }
  public var onSelectMenu: ((Int) -> Void)?
  public var onSelectItem: ((_ menuIndex: Int, _ itemId: String) -> Void)?
  public var onAddMenu: (() -> Void)?
  public var onAddItem: ((_ menuIndex: Int) -> Void)?

  private var titleRects: [NSRect] = []
  private var itemRects: [(id: String, rect: NSRect)] = []
  private var addMenuRect: NSRect?
  private var addItemRect: NSRect?
  private let editorAccent = NSColor.controlAccentColor

  // Classic Mac system colors
  private let menuBarGray = NSColor(white: 0.85, alpha: 1.0)
  private let menuWhite = NSColor.white
  private let menuBlack = NSColor.black
  private let disabledGray = NSColor(white: 0.5, alpha: 1.0)

  // Layout constants
  private let menuBarHeight: CGFloat = 20
  private let menuBarY: CGFloat = 10
  private let menuItemHeight: CGFloat = 18
  private let menuPadding: CGFloat = 16
  private let titlePadding: CGFloat = 12
  private let appleLogoWidth: CGFloat = 18

  private var menuFont: NSFont {
    ClassicFontProvider.systemFont(ofSize: 12)
  }

  private var menuFontAttributes: [NSAttributedString.Key: Any] {
    [.font: menuFont, .foregroundColor: menuBlack]
  }

  override public var isFlipped: Bool { true }

  override public func draw(_ dirtyRect: NSRect) {
    guard let context = NSGraphicsContext.current?.cgContext else { return }

    NSColor(white: 0.75, alpha: 1.0).setFill()
    NSBezierPath.fill(bounds)

    drawDesktopPattern(in: context)

    let barRect = NSRect(x: 0, y: menuBarY, width: bounds.width, height: menuBarHeight)
    drawMenuBar(barRect)

    titleRects = drawMenuTitles(in: barRect)
    itemRects = []
    addItemRect = nil
    addMenuRect = nil

    if isEditable {
      drawAddMenuChip(after: titleRects.last?.maxX ?? 8, in: barRect)
    }

    if let openIndex = openMenuIndex, openIndex < menus.count, openIndex < titleRects.count {
      if isEditable && isMenuTitleSelected {
        drawSelectionRing(titleRects[openIndex].insetBy(dx: 1, dy: 1))
      }
      drawMenuDropdown(for: menus[openIndex], below: titleRects[openIndex])
    }
  }

  private func drawSelectionRing(_ rect: NSRect) {
    editorAccent.withAlphaComponent(0.15).setFill()
    NSBezierPath.fill(rect)
    editorAccent.setStroke()
    let path = NSBezierPath(rect: rect.insetBy(dx: 1, dy: 1))
    path.lineWidth = 2
    path.stroke()
  }

  private func drawAccentPill(_ text: String, in rect: NSRect) {
    let path = NSBezierPath(roundedRect: rect, xRadius: 4, yRadius: 4)
    editorAccent.withAlphaComponent(0.08).setFill()
    path.fill()
    editorAccent.setStroke()
    path.lineWidth = 1
    path.stroke()
    let attrs: [NSAttributedString.Key: Any] = [
      .font: NSFont.systemFont(ofSize: 10, weight: .semibold),
      .foregroundColor: editorAccent,
    ]
    let str = NSAttributedString(string: text, attributes: attrs)
    let size = str.size()
    str.draw(at: NSPoint(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2))
  }

  private func drawAddMenuChip(after x: CGFloat, in barRect: NSRect) {
    let rect = NSRect(x: x + 6, y: barRect.minY + 3, width: 54, height: barRect.height - 6)
    drawAccentPill("+ Menu", in: rect)
    addMenuRect = rect
  }

  private func drawDesktopPattern(in context: CGContext) {
    let patternSize: CGFloat = 2
    context.saveGState()
    NSColor(white: 0.65, alpha: 1.0).setFill()
    let startY = menuBarY + menuBarHeight
    var y = startY
    while y < bounds.height {
      var x: CGFloat = (Int(y - startY) % 4 == 0) ? 0 : patternSize
      while x < bounds.width {
        context.fill(CGRect(x: x, y: y, width: patternSize, height: patternSize))
        x += patternSize * 2
      }
      y += patternSize
    }
    context.restoreGState()
  }

  private func drawMenuBar(_ rect: NSRect) {
    menuWhite.setFill()
    NSBezierPath.fill(rect)
    menuBlack.setStroke()
    let bottomLine = NSBezierPath()
    bottomLine.move(to: NSPoint(x: rect.minX, y: rect.maxY))
    bottomLine.line(to: NSPoint(x: rect.maxX, y: rect.maxY))
    bottomLine.stroke()
  }

  private func drawMenuTitles(in barRect: NSRect) -> [NSRect] {
    var rects: [NSRect] = []
    var x: CGFloat = 8

    for (index, menu) in menus.enumerated() {
      let isOpen = openMenuIndex == index

      if menu.menuType == .apple {
        let titleRect = NSRect(
          x: x, y: barRect.minY, width: appleLogoWidth + titlePadding, height: menuBarHeight)
        if isOpen {
          menuBlack.setFill()
          NSBezierPath.fill(titleRect)
        }
        let appleStr = NSAttributedString(
          string: "\u{F8FF}",
          attributes: [
            .font: menuFont,
            .foregroundColor: isOpen ? menuWhite : menuBlack,
          ])
        let strSize = appleStr.size()
        appleStr.draw(at: NSPoint(x: x + 6, y: barRect.minY + (menuBarHeight - strSize.height) / 2))
        rects.append(titleRect)
        x = titleRect.maxX
      } else {
        let title = NSAttributedString(string: menu.title, attributes: menuFontAttributes)
        let titleSize = title.size()
        let titleRect = NSRect(
          x: x, y: barRect.minY, width: titleSize.width + titlePadding, height: menuBarHeight)
        if isOpen {
          menuBlack.setFill()
          NSBezierPath.fill(titleRect)
        }
        let attrs: [NSAttributedString.Key: Any] = [
          .font: menuFont,
          .foregroundColor: isOpen ? menuWhite : menuBlack,
        ]
        let drawStr = NSAttributedString(string: menu.title, attributes: attrs)
        let strSize = drawStr.size()
        drawStr.draw(
          at: NSPoint(
            x: x + titlePadding / 2, y: barRect.minY + (menuBarHeight - strSize.height) / 2))
        rects.append(titleRect)
        x = titleRect.maxX
      }
    }

    return rects
  }

  private func drawMenuDropdown(for menu: MenuDefinition, below titleRect: NSRect) {
    guard !menu.items.isEmpty || isEditable else { return }
    let addRowHeight: CGFloat = isEditable ? 24 : 0

    var maxItemWidth: CGFloat = 120
    for item in menu.items where !item.isSeparator {
      let titleStr = NSAttributedString(string: item.title, attributes: menuFontAttributes)
      var itemWidth = titleStr.size().width + menuPadding * 2
      if let shortcut = item.shortcut, !shortcut.isEmpty {
        let shortcutStr = NSAttributedString(
          string: "\u{2318}\(shortcut)", attributes: menuFontAttributes)
        itemWidth += shortcutStr.size().width + 20
      }
      maxItemWidth = max(maxItemWidth, itemWidth)
    }

    let dropdownHeight = menu.items.reduce(CGFloat(0)) { height, item in
      height + (item.isSeparator ? 8 : menuItemHeight)
    }

    let dropdownRect = NSRect(
      x: titleRect.minX,
      y: titleRect.maxY + 1,
      width: maxItemWidth,
      height: dropdownHeight + addRowHeight + 2
    )

    // Shadow
    NSColor(white: 0, alpha: 0.3).setFill()
    NSBezierPath.fill(dropdownRect.offsetBy(dx: 2, dy: 2))
    // Background
    menuWhite.setFill()
    NSBezierPath.fill(dropdownRect)
    // Border
    menuBlack.setStroke()
    NSBezierPath.stroke(dropdownRect)

    var y = dropdownRect.minY + 1
    for item in menu.items {
      let rowHeight = item.isSeparator ? 8 : menuItemHeight
      let rowRect = NSRect(x: dropdownRect.minX + 1, y: y, width: dropdownRect.width - 2, height: rowHeight)
      itemRects.append((item.id, rowRect))
      if isEditable && item.id == selectedItemId {
        drawSelectionRing(rowRect)
      }
      if item.isSeparator {
        let sepY = y + 4
        let path = NSBezierPath()
        path.move(to: NSPoint(x: dropdownRect.minX + 1, y: sepY))
        path.line(to: NSPoint(x: dropdownRect.maxX - 1, y: sepY))
        disabledGray.setStroke()
        path.setLineDash([2, 2], count: 2, phase: 0)
        path.stroke()
        y += 8
      } else {
        let color = item.enabled ? menuBlack : disabledGray
        let attrs: [NSAttributedString.Key: Any] = [.font: menuFont, .foregroundColor: color]
        let titleStr = NSAttributedString(string: item.title, attributes: attrs)
        let titleSize = titleStr.size()
        let titleY = y + (menuItemHeight - titleSize.height) / 2
        titleStr.draw(at: NSPoint(x: dropdownRect.minX + menuPadding / 2, y: titleY))

        if let shortcut = item.shortcut, !shortcut.isEmpty {
          let shortcutStr = NSAttributedString(string: "\u{2318}\(shortcut)", attributes: attrs)
          let shortcutSize = shortcutStr.size()
          shortcutStr.draw(
            at: NSPoint(x: dropdownRect.maxX - shortcutSize.width - menuPadding / 2, y: titleY))
        }

        if item.hasCheckMark {
          let checkStr = NSAttributedString(string: "\u{2713}", attributes: attrs)
          checkStr.draw(at: NSPoint(x: dropdownRect.minX + 2, y: titleY))
        }

        y += menuItemHeight
      }
    }

    if isEditable {
      let rect = NSRect(x: dropdownRect.minX + 6, y: y + 3, width: dropdownRect.width - 12, height: addRowHeight - 6)
      drawAccentPill("+ Item", in: rect)
      addItemRect = rect
    }
  }

  // MARK: - Mouse Interaction

  override public func mouseDown(with event: NSEvent) {
    let location = convert(event.locationInWindow, from: nil)

    if isEditable {
      if let addMenuRect, addMenuRect.contains(location) {
        onAddMenu?()
        return
      }
      if let addItemRect, addItemRect.contains(location), let openMenuIndex {
        onAddItem?(openMenuIndex)
        return
      }
      if let openMenuIndex, let hit = itemRects.first(where: { $0.rect.contains(location) }) {
        onSelectItem?(openMenuIndex, hit.id)
        return
      }
      if let index = titleRects.firstIndex(where: { $0.contains(location) }) {
        openMenuIndex = index
        onSelectMenu?(index)
      }
      return
    }

    if let index = titleRects.firstIndex(where: { $0.contains(location) }) {
      openMenuIndex = (openMenuIndex == index) ? nil : index
      return
    }

    openMenuIndex = nil
  }
}
