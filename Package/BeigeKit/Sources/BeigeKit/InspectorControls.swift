import AppKit
import BeigeModels
import DesignSystem
import InspectorKit
import SwiftUI

// Code Beige-specific inspector rows, composed from InspectorKit primitives and tokens.

// MARK: - Rows

/// `Label ............ [Dropdown ⌄]`
struct InspectorPickerRow<Value: Hashable>: View {
  let label: String
  let selection: Value
  let options: [Value]
  let title: (Value) -> String
  var width: CGFloat = 116
  let onChange: (Value) -> Void

  init(
    _ label: String,
    selection: Value,
    options: [Value],
    title: @escaping (Value) -> String,
    width: CGFloat = 116,
    onChange: @escaping (Value) -> Void
  ) {
    self.label = label
    self.selection = selection
    self.options = options
    self.title = title
    self.width = width
    self.onChange = onChange
  }

  var body: some View {
    InspectorRow {
      InspectorLabel(label)
      Spacer(minLength: 0)
      InspectorDropdown(
        selection: Binding(
          get: { title(selection) },
          set: { newTitle in
            if let match = options.first(where: { title($0) == newTitle }) {
              onChange(match)
            }
          }
        ),
        options: options.map(title)
      )
      .frame(width: width)
    }
  }
}

/// `Label ............ (switch)`
struct InspectorToggleRow: View {
  let label: String
  @Binding var isOn: Bool

  init(_ label: String, isOn: Binding<Bool>) {
    self.label = label
    self._isOn = isOn
  }

  var body: some View {
    InspectorRow {
      InspectorLabel(label)
      Spacer()
      Toggle(label, isOn: $isOn)
        .labelsHidden()
        .toggleStyle(.switch)
        .controlSize(.mini)
    }
  }
}

/// `Label ............ [  12 ⌃⌄]` — a numeric field with stepper and optional suffix.
struct InspectorNumberRow: View {
  let label: String
  @Binding var value: Int
  let range: ClosedRange<Int>
  var suffix: String = ""

  var body: some View {
    InspectorRow {
      InspectorLabel(label)
      Spacer()
      DragStepperField(label: "", value: $value, range: range, suffix: suffix, showStepper: true)
        .frame(width: 76)
    }
  }
}

// MARK: - Layout Value Field

/// Pill field for a Yoga `LayoutValue?`: `[W      8 pt ⌄]`.
///
/// Empty means unset (the Yoga default, shown as —). Type `auto`, `50%` or a
/// number, drag the label to scrub, or pick the unit from the menu.
struct LayoutValueField: View {
  let label: String
  let value: YogaLayout.LayoutValue?
  let onChange: (YogaLayout.LayoutValue?) -> Void

  @Environment(\.design) var ds
  @State private var text = ""
  @State private var dragStart: Float?
  @FocusState private var focused: Bool

  var body: some View {
    HStack(spacing: 4) {
      Text(label)
        .font(ds.typography.caption)
        .foregroundStyle(ds.colors.inspectorFieldLabel)
        .lineLimit(1)
        .fixedSize()
        .contentShape(Rectangle())
        .onHover { hovering in
          if hovering { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
        }
        .gesture(
          DragGesture(minimumDistance: 1)
            .onChanged { drag in
              let start = dragStart ?? numericValue
              dragStart = start
              let next = max(0, (start + Float(drag.translation.width / 2)).rounded())
              if case .percent = value { onChange(.percent(next)) } else { onChange(.points(next)) }
            }
            .onEnded { _ in dragStart = nil }
        )

      TextField("—", text: $text)
        .textFieldStyle(.plain)
        .multilineTextAlignment(.trailing)
        .font(ds.typography.caption.weight(.semibold))
        .foregroundStyle(ds.colors.textPrimary)
        .focused($focused)
        .onSubmit(commit)

      Menu {
        Button("Unset") { onChange(nil) }
        Button("Auto") { onChange(.auto) }
        Button("Points") { onChange(.points(numericValue)) }
        Button("Percent") { onChange(.percent(numericValue)) }
      } label: {
        Image(systemName: "chevron.down")
          .font(.system(size: 7, weight: .semibold))  // swiftlint:disable:this hardcoded_font
          .foregroundStyle(ds.colors.textTertiary)
          .frame(width: 10, height: 14)
          .contentShape(Rectangle())
      }
      .menuStyle(.button)
      .buttonStyle(.plain)
      .menuIndicator(.hidden)
      .fixedSize()
    }
    .frame(minHeight: ds.spacing.inspectorFieldContentMinHeight)
    .padding(.horizontal, ds.spacing.inspectorFieldHorizontalPadding)
    .padding(.vertical, ds.spacing.inspectorFieldVerticalPadding)
    .background(
      RoundedRectangle(cornerRadius: ds.radius.inspectorFieldCornerRadius)
        .fill(ds.colors.inspectorFieldBackground)
    )
    .overlay(
      RoundedRectangle(cornerRadius: ds.radius.inspectorFieldCornerRadius)
        .strokeBorder(focused ? ds.colors.accent : .clear, lineWidth: focused ? 1.5 : 0)
    )
    .onAppear { text = Self.format(value) }
    .onChange(of: value) { _, newValue in
      if !focused { text = Self.format(newValue) }
    }
    .onChange(of: focused) { _, isFocused in
      if !isFocused { commit() }
    }
  }

  private var numericValue: Float {
    switch value {
    case .points(let v), .percent(let v): v
    default: 0
    }
  }

  private func commit() {
    let parsed = Self.parse(text)
    if parsed != value { onChange(parsed) }
    text = Self.format(parsed)
  }

  static func format(_ value: YogaLayout.LayoutValue?) -> String {
    switch value {
    case .points(let v): "\(v.cleanString) pt"
    case .percent(let v): "\(v.cleanString)%"
    case .auto: "Auto"
    case nil: ""
    }
  }

  static func parse(_ text: String) -> YogaLayout.LayoutValue? {
    let trimmed = text.trimmingCharacters(in: .whitespaces).lowercased()
    if trimmed.isEmpty || trimmed == "—" { return nil }
    if trimmed == "auto" { return .auto }
    if trimmed.hasSuffix("%"), let v = Float(trimmed.dropLast().trimmingCharacters(in: .whitespaces)) {
      return .percent(v)
    }
    let number = trimmed.hasSuffix("pt") ? String(trimmed.dropLast(2)) : trimmed
    if let v = Float(number.trimmingCharacters(in: .whitespaces)) { return .points(v) }
    return nil
  }
}

/// Top / Bottom / Left / Right as a 2×2 grid of `LayoutValueField`s.
struct LayoutEdgeFields: View {
  let top: YogaLayout.LayoutValue?
  let bottom: YogaLayout.LayoutValue?
  let left: YogaLayout.LayoutValue?
  let right: YogaLayout.LayoutValue?
  let onChange:
    (YogaLayout.LayoutValue?, YogaLayout.LayoutValue?, YogaLayout.LayoutValue?, YogaLayout.LayoutValue?) ->
      Void

  var body: some View {
    InspectorGroup {
      InspectorRow {
        LayoutValueField(label: "Top", value: top) { onChange($0, bottom, left, right) }
        LayoutValueField(label: "Bottom", value: bottom) { onChange(top, $0, left, right) }
      }
      InspectorRow {
        LayoutValueField(label: "Left", value: left) { onChange(top, bottom, $0, right) }
        LayoutValueField(label: "Right", value: right) { onChange(top, bottom, left, $0) }
      }
    }
  }
}

extension Float {
  /// `8` rather than `8.0`, `1.5` stays `1.5`.
  var cleanString: String {
    rounded() == self ? String(Int(self)) : String(self)
  }
}

// MARK: - Previews

#Preview("Controls") {
  @Previewable @State var style = "Push Button"
  @Previewable @State var isOn = true
  @Previewable @State var count = 12
  @Previewable @State var layout = YogaLayout(width: .points(120), marginTop: .points(4), marginLeft: .percent(10))

  InspectorSection("Controls") {
    InspectorGroup {
      InspectorPickerRow(
        "Style", selection: style, options: ["Push Button", "Bevel", "Round"], title: { $0 }
      ) { style = $0 }
      InspectorToggleRow("Enabled", isOn: $isOn)
      InspectorNumberRow(label: "Font Size", value: $count, range: 1...128, suffix: " pt")
      LayoutValueField(label: "W", value: layout.width) { layout.width = $0 }
      LayoutEdgeFields(
        top: layout.marginTop, bottom: layout.marginBottom, left: layout.marginLeft, right: layout.marginRight
      ) { top, bottom, left, right in
        layout.marginTop = top
        layout.marginBottom = bottom
        layout.marginLeft = left
        layout.marginRight = right
      }
    }
  }
  .inspectorPreview(height: 320)
}

extension View {
  /// Sizes and pads the view like the inspector column it lives in.
  func inspectorPreview(width: CGFloat = 260, height: CGFloat = 720) -> some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 14) { self }
        .padding(.horizontal, 14)
        .padding(.top, 6)
        .padding(.bottom, 14)
    }
    .frame(width: width, height: height)
  }
}
