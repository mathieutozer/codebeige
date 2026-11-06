import AppKit
import Observation
import SwiftUI

/// The completion list shown under the cursor: a borderless child window, so
/// the text view keeps focus and handles the arrow keys.
@MainActor final class CompletionPopup {
  @Observable final class Model {
    var items: [GraphQLCompletionItem] = []
    var selection = 0
    var onPick: (GraphQLCompletionItem) -> Void = { _ in }
  }

  private let model = Model()
  private var panel: NSPanel?
  private weak var parent: NSWindow?

  var isVisible: Bool { panel?.isVisible == true }
  var selectedItem: GraphQLCompletionItem? {
    model.items.indices.contains(model.selection) ? model.items[model.selection] : nil
  }

  func show(
    items: [GraphQLCompletionItem], below rect: NSRect, parent: NSWindow?,
    onPick: @escaping (GraphQLCompletionItem) -> Void
  ) {
    let previous = selectedItem
    model.items = items
    model.selection = previous.flatMap { item in items.firstIndex { $0.id == item.id } } ?? 0
    model.onPick = onPick

    let panel = self.panel ?? makePanel()
    let rows = CGFloat(min(items.count, 8))
    let hasDocs = items.contains { $0.documentation?.isEmpty == false }
    let size = NSSize(width: 340, height: rows * CompletionList.rowHeight + 8 + (hasDocs ? 44 : 0))
    var origin = NSPoint(x: rect.minX - 22, y: rect.minY - size.height - 2)
    if let screen = parent?.screen ?? NSScreen.main, origin.y < screen.visibleFrame.minY {
      origin.y = rect.maxY + 2  // no room below: open above the line
    }
    panel.setFrame(NSRect(origin: origin, size: size), display: true)
    if let parent, self.parent !== parent {
      self.parent?.removeChildWindow(panel)
      parent.addChildWindow(panel, ordered: .above)
      self.parent = parent
    }
    panel.orderFront(nil)
  }

  func moveSelection(_ delta: Int) {
    guard !model.items.isEmpty else { return }
    model.selection = (model.selection + delta + model.items.count) % model.items.count
  }

  func close() {
    guard let panel else { return }
    parent?.removeChildWindow(panel)
    parent = nil
    panel.orderOut(nil)
  }

  private func makePanel() -> NSPanel {
    let panel = NSPanel(
      contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
    panel.isFloatingPanel = true
    panel.hidesOnDeactivate = true
    panel.backgroundColor = .clear
    panel.isOpaque = false
    panel.hasShadow = true
    panel.contentView = NSHostingView(rootView: CompletionList(model: model))
    self.panel = panel
    return panel
  }
}

struct CompletionList: View {
  static let rowHeight: CGFloat = 22
  let model: CompletionPopup.Model

  var body: some View {
    VStack(spacing: 0) {
      ScrollViewReader { proxy in
        ScrollView {
          LazyVStack(spacing: 0) {
            ForEach(Array(model.items.enumerated()), id: \.element.id) { index, item in
              row(item, selected: index == model.selection)
                .id(index)
                .contentShape(Rectangle())
                .onTapGesture { model.onPick(item) }
            }
          }
          .padding(4)
        }
        .onChange(of: model.selection) { _, selection in proxy.scrollTo(selection) }
      }
      if let documentation = selected?.documentation, !documentation.isEmpty {
        Divider()
        Text(documentation)
          .font(.system(size: 11))  // swiftlint:disable:this hardcoded_font
          .foregroundStyle(.secondary)
          .lineLimit(2)
          .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
          .padding(.horizontal, 10)
          .padding(.vertical, 6)
      }
    }
    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.separator))
  }

  private var selected: GraphQLCompletionItem? {
    model.items.indices.contains(model.selection) ? model.items[model.selection] : nil
  }

  private func row(_ item: GraphQLCompletionItem, selected: Bool) -> some View {
    HStack(spacing: 6) {
      Text(badge(item.kind))
        .font(.system(size: 9, weight: .bold, design: .monospaced))  // swiftlint:disable:this hardcoded_font
        .foregroundStyle(selected ? Color.white : color(item.kind))
        .frame(width: 14)
      Text(item.label)
        .font(.system(size: 12, design: .monospaced))  // swiftlint:disable:this hardcoded_font
        .foregroundStyle(selected ? Color.white : Color.primary)
        .lineLimit(1)
      Spacer(minLength: 8)
      if let detail = item.detail {
        Text(detail)
          .font(.system(size: 11, design: .monospaced))  // swiftlint:disable:this hardcoded_font
          .foregroundStyle(selected ? Color.white.opacity(0.85) : Color.accentColor)
          .lineLimit(1)
      }
    }
    .padding(.horizontal, 6)
    .frame(height: Self.rowHeight)
    .background(selected ? Color.accentColor : Color.clear, in: RoundedRectangle(cornerRadius: 4))
  }

  private func badge(_ kind: GraphQLCompletionItem.Kind) -> String {
    switch kind {
    case .field: "F"
    case .argument: "A"
    case .type: "T"
    case .fragment: "…"
    case .keyword: "K"
    case .variable: "$"
    case .enumValue: "E"
    case .directive: "@"
    }
  }

  private func color(_ kind: GraphQLCompletionItem.Kind) -> Color {
    switch kind {
    case .field: .blue
    case .argument: .secondary
    case .type: .pink
    case .fragment: .teal
    case .keyword: .pink
    case .variable: .orange
    case .enumValue: .purple
    case .directive: .purple
    }
  }
}
