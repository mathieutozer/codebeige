import BeigeModels
import DesignSystem
import InspectorKit
import SwiftUI

/// Yoga layout editor. Containers get child-arrangement controls (axis,
/// alignment grid, gap, padding) above the placement controls every view has
/// (size, align self, grow/shrink, margin, position).
///
/// Every field can be unset (—), meaning the Yoga default applies.
struct LayoutInspectorView: View {
  var layout: YogaLayout
  let isContainer: Bool
  /// What the renderer uses for gap when it's unset (the view's spacing).
  var inheritedGap: Int = 0
  let onChange: (YogaLayout) -> Void
  @Environment(\.design) var ds
  @State private var showsMinMax = false

  var body: some View {
    InspectorSection("Layout") {
      InspectorGroup {
        if isContainer {
          childrenControls
          Divider()
          paddingControls
          Divider()
          Text("Container size & placement")
            .font(ds.typography.headline)
            .foregroundStyle(ds.colors.textPrimary)
        }
        sizeControls
        Divider()
        inParentControls
        Divider()
        marginControls
        Divider()
        positionControls
      }
    }
  }

  private func update(_ change: (inout YogaLayout) -> Void) {
    var l = layout
    change(&l)
    onChange(l)
  }

  // MARK: - Children (containers)

  private enum Axis: Hashable {
    case column, row
  }

  private var axis: Axis {
    switch layout.flexDirection ?? .column {
    case .row, .rowReverse: .row
    case .column, .columnReverse: .column
    }
  }

  private var isReversed: Bool {
    layout.flexDirection == .columnReverse || layout.flexDirection == .rowReverse
  }

  private func setDirection(axis: Axis, reversed: Bool) {
    update {
      $0.flexDirection =
        switch (axis, reversed) {
        case (.column, false): .column
        case (.column, true): .columnReverse
        case (.row, false): .row
        case (.row, true): .rowReverse
        }
    }
  }

  @ViewBuilder
  private var childrenControls: some View {
    InspectorGroup {
      SubsectionHeader("CHILDREN")
      InspectorSegmentControl(
        selection: Binding(
          get: { axis },
          set: { setDirection(axis: $0, reversed: isReversed) }
        ),
        options: [Axis.column, .row]
      ) { option in
        Label(
          option == .column ? "Column" : "Row",
          systemImage: option == .column ? "arrow.down" : "arrow.right"
        )
        .font(.system(size: 11, weight: .medium))  // swiftlint:disable:this hardcoded_font
      }
      .frame(height: 24)

      InspectorToggleRow(
        "Reverse order",
        isOn: Binding(
          get: { isReversed },
          set: { setDirection(axis: axis, reversed: $0) }
        )
      )

      InspectorLabel("Alignment")

      InspectorRow {
        AlignmentGrid(
          justify: layout.justifyContent ?? .flexStart,
          align: layout.alignItems ?? .stretch,
          isRow: axis == .row,
          onSelect: { justify, align in
            update {
              $0.justifyContent = justify
              $0.alignItems = align
            }
          }
        )
        .frame(width: 102, height: 102)

        VStack(alignment: .leading, spacing: 4) {
          InspectorLabel(axis == .row ? "Along →" : "Along ↓")
          InspectorDropdown(
            selection: Binding(
              get: { (layout.justifyContent ?? .flexStart).title },
              set: { title in
                update { $0.justifyContent = YogaLayout.JustifyContent.allCases.first { $0.title == title } }
              }
            ),
            options: YogaLayout.JustifyContent.allCases.map(\.title)
          )
          InspectorLabel(axis == .row ? "Across ↕" : "Across ↔")
            .padding(.top, 4)
          InspectorDropdown(
            selection: Binding(
              get: { (layout.alignItems ?? .stretch).title },
              set: { title in
                update { $0.alignItems = YogaLayout.AlignItems.allCases.first { $0.title == title } }
              }
            ),
            options: YogaLayout.AlignItems.allCases.map(\.title)
          )
        }
      }

      InspectorRow {
        InspectorLabel("Gap")
        Spacer()
        DragStepperField(
          label: "",
          value: Binding(
            get: { layout.gap.map { Int($0) } ?? inheritedGap },
            set: { newValue in update { $0.gap = Float(newValue) } }
          ),
          range: 0...200,
          suffix: " pt"
        )
        .frame(width: 116)
      }
    }
  }

  private var paddingControls: some View {
    InspectorGroup {
      SubsectionHeader("PADDING")
      LayoutEdgeFields(
        top: layout.paddingTop,
        bottom: layout.paddingBottom,
        left: layout.paddingLeft,
        right: layout.paddingRight
      ) { top, bottom, left, right in
        update {
          $0.paddingTop = top
          $0.paddingBottom = bottom
          $0.paddingLeft = left
          $0.paddingRight = right
        }
      }
    }
  }

  // MARK: - Placement (every view)

  private var sizeControls: some View {
    InspectorGroup {
      SubsectionHeader("SIZE")
      InspectorRow {
        LayoutValueField(label: "W", value: layout.width) { v in update { $0.width = v } }
        LayoutValueField(label: "H", value: layout.height) { v in update { $0.height = v } }
      }

      Button {
        withAnimation(.snappy(duration: 0.2)) { showsMinMax.toggle() }
      } label: {
        HStack(spacing: 6) {
          Image(systemName: "chevron.right")
            .font(.system(size: 8, weight: .semibold))  // swiftlint:disable:this hardcoded_font
            .rotationEffect(.degrees(showsMinMax ? 90 : 0))
          Text("Min / Max")
            .font(ds.typography.caption)
        }
        .foregroundStyle(ds.colors.textSecondary)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)

      if showsMinMax {
        InspectorRow {
          LayoutValueField(label: "Min W", value: layout.minWidth) { v in update { $0.minWidth = v } }
          LayoutValueField(label: "Min H", value: layout.minHeight) { v in update { $0.minHeight = v } }
        }
        InspectorRow {
          LayoutValueField(label: "Max W", value: layout.maxWidth) { v in update { $0.maxWidth = v } }
          LayoutValueField(label: "Max H", value: layout.maxHeight) { v in update { $0.maxHeight = v } }
        }
      }
    }
  }

  private var inParentControls: some View {
    InspectorGroup {
      SubsectionHeader("IN PARENT")
      InspectorPickerRow(
        "Align self",
        selection: layout.alignSelf ?? .auto,
        options: YogaLayout.AlignSelf.allCases,
        title: \.title,
        onChange: { value in update { $0.alignSelf = value == .auto ? nil : value } }
      )

      InspectorRow {
        DragStepperField(
          label: "Grow",
          value: Binding(
            get: { Int(layout.flexGrow ?? 0) },
            set: { newValue in update { $0.flexGrow = newValue == 0 ? nil : Float(newValue) } }
          ),
          range: 0...10
        )
        DragStepperField(
          label: "Shrink",
          value: Binding(
            get: { Int(layout.flexShrink ?? 0) },
            set: { newValue in update { $0.flexShrink = Float(newValue) } }
          ),
          range: 0...10
        )
      }
    }
  }

  private var marginControls: some View {
    InspectorGroup {
      SubsectionHeader("MARGIN")
      LayoutEdgeFields(
        top: layout.marginTop,
        bottom: layout.marginBottom,
        left: layout.marginLeft,
        right: layout.marginRight
      ) { top, bottom, left, right in
        update {
          $0.marginTop = top
          $0.marginBottom = bottom
          $0.marginLeft = left
          $0.marginRight = right
        }
      }
    }
  }

  @ViewBuilder
  private var positionControls: some View {
    InspectorPickerRow(
      "Position",
      selection: layout.positionType ?? .relative,
      options: YogaLayout.PositionType.allCases,
      title: { $0 == .absolute ? "Absolute" : "Relative" },
      onChange: { value in
        update {
          $0.positionType = value == .absolute ? .absolute : nil
          if value != .absolute {
            $0.positionTop = nil
            $0.positionBottom = nil
            $0.positionLeft = nil
            $0.positionRight = nil
          }
        }
      }
    )

    if layout.positionType == .absolute {
      InspectorGroup {
        SubsectionHeader("OFFSETS")
        LayoutEdgeFields(
          top: layout.positionTop,
          bottom: layout.positionBottom,
          left: layout.positionLeft,
          right: layout.positionRight
        ) { top, bottom, left, right in
          update {
            $0.positionTop = top
            $0.positionBottom = bottom
            $0.positionLeft = left
            $0.positionRight = right
          }
        }
      }
    }
  }
}

// MARK: - Alignment Grid

/// 3×3 dot grid for picking justify (main axis) + align (cross axis).
/// The selected cell shows a blue dot; space-* or stretch/baseline values have
/// no cell, so nothing is highlighted and the dropdowns carry them.
struct AlignmentGrid: View {
  let justify: YogaLayout.JustifyContent
  let align: YogaLayout.AlignItems
  let isRow: Bool
  let onSelect: (YogaLayout.JustifyContent, YogaLayout.AlignItems) -> Void
  @Environment(\.design) var ds
  @State private var hovered: Int?

  private let mainValues: [YogaLayout.JustifyContent] = [.flexStart, .center, .flexEnd]
  private let crossValues: [YogaLayout.AlignItems] = [.flexStart, .center, .flexEnd]

  var body: some View {
    Grid(horizontalSpacing: 0, verticalSpacing: 0) {
      ForEach(0..<3, id: \.self) { row in
        GridRow {
          ForEach(0..<3, id: \.self) { col in
            cell(row: row, col: col)
          }
        }
      }
    }
    .padding(6)
    .background(
      RoundedRectangle(cornerRadius: ds.radius.inspectorModePickerCornerRadius)
        .fill(ds.colors.inspectorFieldBackground)
    )
  }

  private func cell(row: Int, col: Int) -> some View {
    // Column direction: rows walk the main axis. Row direction: columns do.
    let cellJustify = mainValues[isRow ? col : row]
    let cellAlign = crossValues[isRow ? row : col]
    let index = row * 3 + col
    let isSelected = justify == cellJustify && align == cellAlign

    return Button {
      onSelect(cellJustify, cellAlign)
    } label: {
      ZStack {
        if isSelected {
          Circle()
            .fill(ds.colors.accent)
            .frame(width: 9, height: 9)
        } else {
          Circle()
            .fill(hovered == index ? ds.colors.textSecondary : ds.colors.textTertiary)
            .frame(width: 3.5, height: 3.5)
        }
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .onHover { hovered = $0 ? index : (hovered == index ? nil : hovered) }
    .help("\(cellJustify.title), \(cellAlign.title)")
  }
}

// MARK: - Titles

extension YogaLayout.JustifyContent {
  var title: String {
    switch self {
    case .flexStart: "Start"
    case .center: "Center"
    case .flexEnd: "End"
    case .spaceBetween: "Space between"
    case .spaceAround: "Space around"
    case .spaceEvenly: "Space evenly"
    }
  }
}

extension YogaLayout.AlignItems {
  var title: String {
    switch self {
    case .flexStart: "Start"
    case .center: "Center"
    case .flexEnd: "End"
    case .stretch: "Stretch"
    case .baseline: "Baseline"
    }
  }
}

extension YogaLayout.AlignSelf {
  var title: String {
    switch self {
    case .auto: "Auto"
    case .flexStart: "Start"
    case .center: "Center"
    case .flexEnd: "End"
    case .stretch: "Stretch"
    case .baseline: "Baseline"
    }
  }
}

// MARK: - Previews

#Preview("Layout · Container") {
  @Previewable @State var layout = YogaLayout(
    flexDirection: .row,
    justifyContent: .spaceBetween,
    alignItems: .center,
    flexGrow: 1,
    width: .percent(100),
    paddingTop: .points(8),
    paddingBottom: .points(8),
    paddingLeft: .points(12),
    paddingRight: .points(12),
    gap: 6
  )
  LayoutInspectorView(layout: layout, isContainer: true, inheritedGap: 4) { layout = $0 }
    .inspectorPreview()
}

#Preview("Layout · Leaf") {
  @Previewable @State var layout = YogaLayout(
    alignSelf: .flexEnd,
    width: .points(80),
    height: .auto,
    marginTop: .points(4)
  )
  LayoutInspectorView(layout: layout, isContainer: false) { layout = $0 }
    .inspectorPreview()
}

#Preview("Layout · Absolute") {
  @Previewable @State var layout = YogaLayout(
    width: .points(32),
    height: .points(32),
    positionType: .absolute,
    positionTop: .points(10),
    positionRight: .points(10)
  )
  LayoutInspectorView(layout: layout, isContainer: false) { layout = $0 }
    .inspectorPreview()
}

#Preview("Layout · Defaults") {
  @Previewable @State var layout = YogaLayout()
  LayoutInspectorView(layout: layout, isContainer: true) { layout = $0 }
    .inspectorPreview()
}
