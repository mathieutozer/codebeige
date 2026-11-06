import DesignSystem
import SwiftUI

/// Settings › Supporter: the key (or how to get one), then the extras it unlocks.
public struct SupporterSettingsPane: View {
  let supporter: Supporter
  let icons: AppIconChoice
  @Environment(\.openWindow) private var openWindow
  @Environment(\.openURL) private var openURL

  public init(supporter: Supporter, icons: AppIconChoice = .shared) {
    self.supporter = supporter
    self.icons = icons
  }

  public var body: some View {
    SettingsForm {
      SettingsSection(nil) {
        if let key = supporter.key {
          SupporterStatusRow(key: key) { openWindow(id: "supporter-key") }
        } else {
          SettingRow("Become a supporter", detail: "Supporters keep \(AppBrand.name) going, and get a few fun extras.") {
            Button("Enter Key…") { openWindow(id: "supporter-key") }
            Button {
              openURL(AppBrand.supportURL)
            } label: {
              Label("Support…", systemImage: "heart")
            }
            .buttonStyle(.borderedProminent)
          }
        }
      }
      SettingsSection(
        "App Icon",
        footnote: icons.isLocked
          ? "The Diamond is everyone's. Supporters can pick any of the others."
          : "Shows in the Dock while \(AppBrand.name) is open.",
        accessory: { if icons.isLocked { SupportersTag() } }
      ) {
        HStack(spacing: 10) {
          ForEach(AppIcon.allCases) { icon in
            AppIconTile(icon: icon, isSelected: icons.effective == icon, extrasLocked: icons.isLocked) {
              if icons.tap(icon) == .support { openURL(AppBrand.supportURL) }
            }
          }
          MoreIconsTile()
        }
      }
      SettingsSection("Emulator Screens", accessory: { if icons.isLocked { SupportersTag() } }) {
        SettingRow(
          "CRT looks",
          detail: "Green and amber phosphor, paper white and a gentle tube curve. Choose one per emulator in its Display settings."
        ) {
          Button("Devices & Emulators…") { openWindow(id: "devices") }
        }
      }
    }
  }
}

/// One icon to choose, drawn pixel for pixel.
struct AppIconTile: View {
  let icon: AppIcon
  let isSelected: Bool
  /// Without a key: the Diamond is everyone's, the others are a thank-you for supporters.
  let extrasLocked: Bool
  let choose: () -> Void

  private var isLocked: Bool { extrasLocked && icon != .diamond }

  var body: some View {
    Button(action: choose) {
      VStack(spacing: 5) {
        Group {
          if let image = icon.image {
            Image(nsImage: image).resizable().interpolation(.none)
          } else {
            RoundedRectangle(cornerRadius: 8).fill(.quaternary)
          }
        }
        .frame(width: 80, height: 80)
        .opacity(isLocked ? 0.55 : 1)
        Text(icon.title)
          .font(.system(size: 12, weight: isSelected ? .semibold : .regular))
        Text(note)
          .font(.system(size: 10))
          .foregroundStyle(isSelected ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
      }
      .frame(maxWidth: .infinity)
      .padding(EdgeInsets(top: 10, leading: 6, bottom: 8, trailing: 6))
      .background(isSelected ? Color.accentColor.opacity(0.08) : Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 10))
      .overlay(
        RoundedRectangle(cornerRadius: 10)
          .strokeBorder(isSelected ? Color.accentColor : Color.primary.opacity(0.06), lineWidth: isSelected ? 2 : 1)
      )
      .contentShape(RoundedRectangle(cornerRadius: 10))
    }
    .buttonStyle(.plain)
    .help(isLocked ? "A thank-you for supporters" : "Use \(icon.title) in the Dock")
    .accessibilityAddTraits(isSelected ? .isSelected : [])
  }

  private var note: String {
    if isSelected { return extrasLocked ? "Default" : "In use" }
    return isLocked ? "Supporters" : " "
  }
}

/// A promise of more icons to come.
struct MoreIconsTile: View {
  var body: some View {
    VStack(spacing: 6) {
      Image(systemName: "sparkles").foregroundStyle(.tertiary)
      Text("More on the way").font(.system(size: 11)).foregroundStyle(.tertiary)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.primary.opacity(0.15)))
  }
}

/// A supporter's row: the badge's words, and the way to their key.
struct SupporterStatusRow: View {
  let key: SupporterKey
  let showKey: () -> Void

  var body: some View {
    HStack(spacing: 12) {
      Image(systemName: "heart.fill")
        .foregroundStyle(SupporterStyle.label)
      VStack(alignment: .leading, spacing: 2) {
        Text("SUPPORTER · \(key.name.uppercased())")
          .font(SupporterStyle.classic(size: 12))
          .tracking(1.2)
          .foregroundStyle(SupporterStyle.label)
          .lineLimit(1)
        Text("\(SupporterText.since(key)). Thank you!")
          .font(.system(size: 12))
          .foregroundStyle(SupporterStyle.name.opacity(0.85))
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      Button("Supporter Key…", action: showKey)
    }
    .padding(.vertical, 10)
    .padding(.horizontal, 14)
    .background(SupporterStyle.fill, in: RoundedRectangle(cornerRadius: 10))
    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(SupporterStyle.border))
  }
}

#Preview("No key") {
  SupporterSettingsPane(supporter: Supporter(unlocksEverything: false))
    .frame(width: 540, height: 400)
}

#Preview("Status row") {
  SupporterStatusRow(key: SupporterKey(token: "", name: "Tozer Test", issued: "2026-11-06", purchase: ""), showKey: {})
    .padding()
    .frame(width: 540)
}
