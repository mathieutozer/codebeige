import DesignSystem
import SwiftUI

/// Xcode-style path bar shown above every editor: `Window › Button`,
/// `Menu Bar › File › Quit`, `Untitled › main.cpp › main()`.
///
/// Segments with siblings pop up a menu to jump between them. The trailing
/// slot holds metadata (window size, resource IDs) or an issue stepper.
struct PathBar<Trailing: View>: View {
  struct Sibling: Identifiable {
    let id: String
    let title: String
    let action: () -> Void
  }

  enum Icon {
    /// SF Symbol drawn in the secondary colour.
    case symbol(String)
    /// Coloured rounded tile with a white symbol (file and app icons).
    case tile(Color, symbol: String)
  }

  struct Segment: Identifiable {
    let id: String
    let title: String
    let icon: Icon
    var siblings: [Sibling] = []
  }

  let segments: [Segment]
  let trailing: Trailing
  @Environment(\.design) var ds

  init(_ segments: [Segment], @ViewBuilder trailing: () -> Trailing) {
    self.segments = segments
    self.trailing = trailing()
  }

  var body: some View {
    HStack(spacing: 6) {
      ForEach(Array(segments.enumerated()), id: \.element.id) { index, segment in
        if index > 0 {
          Image(systemName: "chevron.forward")
            .font(.system(size: 9, weight: .semibold))  // swiftlint:disable:this hardcoded_font
            .foregroundStyle(ds.colors.textTertiary)
        }
        segmentView(segment)
      }
      Spacer(minLength: 8)
      trailing
        .font(.system(size: 11))  // swiftlint:disable:this hardcoded_font
        .foregroundStyle(ds.colors.textTertiary)
    }
    .padding(.horizontal, 16)
    .frame(height: 36)
    .background(ds.colors.background)
    .overlay(alignment: .bottom) { Divider() }
  }

  @ViewBuilder
  private func segmentView(_ segment: Segment) -> some View {
    let label = HStack(spacing: 6) {
      iconView(segment.icon)
      Text(segment.title)
        .font(.system(size: 12))  // swiftlint:disable:this hardcoded_font
        .foregroundStyle(ds.colors.textPrimary)
        .lineLimit(1)
    }
    .contentShape(Rectangle())

    if segment.siblings.count > 1 {
      Menu {
        ForEach(segment.siblings) { sibling in
          Button(sibling.title, action: sibling.action)
        }
      } label: {
        label
      }
      .menuStyle(.button)
      .buttonStyle(.plain)
      .menuIndicator(.hidden)
      .fixedSize()
    } else {
      label
    }
  }

  @ViewBuilder
  private func iconView(_ icon: Icon) -> some View {
    switch icon {
    case .symbol(let name):
      Image(systemName: name)
        .font(.system(size: 12))  // swiftlint:disable:this hardcoded_font
        .foregroundStyle(ds.colors.textSecondary)
        .frame(width: 15)
    case .tile(let color, let symbol):
      RoundedRectangle(cornerRadius: 4, style: .continuous)
        .fill(color)
        .frame(width: 15, height: 15)
        .overlay {
          Image(systemName: symbol)
            .font(.system(size: 8, weight: .bold))  // swiftlint:disable:this hardcoded_font
            .foregroundStyle(.white)
        }
    }
  }
}

extension PathBar where Trailing == EmptyView {
  init(_ segments: [Segment]) {
    self.init(segments) { EmptyView() }
  }
}
