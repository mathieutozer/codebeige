import DesignSystem
import SwiftUI

// The Settings window's building blocks: a scrolling form of titled sections whose rows carry a title and
// detail on the left and their controls on the right, System Settings style.

/// A pane's scrolling column of sections.
public struct SettingsForm<Content: View>: View {
  @Environment(\.design) private var ds
  private let content: Content

  public init(@ViewBuilder content: () -> Content) {
    self.content = content()
  }

  public var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: ds.spacing.xl) {
        content
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.horizontal, ds.spacing.xl)
      .padding(.top, ds.spacing.xs)
      .padding(.bottom, ds.spacing.xl)
    }
  }
}

/// A titled group of rows, with an optional accessory beside the title and a footnote below.
public struct SettingsSection<Content: View, Accessory: View>: View {
  @Environment(\.design) private var ds
  private let title: String?
  private let footnote: String?
  private let accessory: Accessory
  private let content: Content

  public init(
    _ title: String?, footnote: String? = nil, @ViewBuilder accessory: () -> Accessory,
    @ViewBuilder content: () -> Content
  ) {
    self.title = title
    self.footnote = footnote
    self.accessory = accessory()
    self.content = content()
  }

  public var body: some View {
    VStack(alignment: .leading, spacing: ds.spacing.xs) {
      if let title {
        HStack(spacing: ds.spacing.xs) {
          Text(title)
            .font(ds.typography.headline)
            .foregroundStyle(ds.colors.textPrimary)
            .accessibilityAddTraits(.isHeader)
          accessory
          Spacer(minLength: ds.spacing.sm)
        }
      }
      content
      if let footnote { SettingsFootnote(footnote) }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }
}

extension SettingsSection where Accessory == EmptyView {
  public init(_ title: String?, footnote: String? = nil, @ViewBuilder content: () -> Content) {
    self.init(title, footnote: footnote, accessory: { EmptyView() }, content: content)
  }
}

/// A section's small print.
public struct SettingsFootnote: View {
  @Environment(\.design) private var ds
  private let text: String

  public init(_ text: String) { self.text = text }

  public var body: some View {
    Text(text)
      .font(ds.typography.caption)
      .foregroundStyle(ds.colors.textTertiary)
      .lineSpacing(2)
      .fixedSize(horizontal: false, vertical: true)
      .frame(maxWidth: .infinity, alignment: .leading)
  }
}

/// A setting: its title and detail on the left, its controls on the right.
public struct SettingRow<Trailing: View>: View {
  @Environment(\.design) private var ds
  private let title: String
  private let detail: String?
  private let trailing: Trailing

  public init(_ title: String, detail: String? = nil, @ViewBuilder trailing: () -> Trailing) {
    self.title = title
    self.detail = detail
    self.trailing = trailing()
  }

  public var body: some View {
    HStack(spacing: ds.spacing.sm) {
      VStack(alignment: .leading, spacing: 1) {
        Text(title)
          .font(ds.typography.callout.weight(.medium))
          .foregroundStyle(ds.colors.textPrimary)
        if let detail {
          Text(detail)
            .font(ds.typography.caption)
            .foregroundStyle(ds.colors.textTertiary)
            .lineSpacing(1)
            .fixedSize(horizontal: false, vertical: true)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      HStack(spacing: ds.spacing.xs) {
        trailing
      }
    }
    .padding(.vertical, ds.spacing.xs + ds.spacing.xxs)
    .padding(.horizontal, ds.spacing.sm)
    .settingsRowBackground()
    .accessibilityElement(children: .contain)
  }
}

extension View {
  /// A row's translucent tint, lighter than an inspector field so its controls still read as
  /// controls, in light and dark.
  public func settingsRowBackground() -> some View {
    modifier(SettingsRowBackground())
  }
}

private struct SettingsRowBackground: ViewModifier {
  @Environment(\.design) private var ds

  func body(content: Content) -> some View {
    content.background(
      ds.colors.textPrimary.opacity(0.035),
      in: RoundedRectangle(cornerRadius: ds.radius.inspectorFieldCornerRadius))
  }
}
