import ClassicRendering
import SwiftUI

/// The supporter beige and the Chicago font, as in the Supporter designs in Code Beige.pen.
enum SupporterStyle {
  static let fill = Color(red: 0xF4 / 255, green: 0xEC / 255, blue: 0xD9 / 255)
  static let border = Color(red: 0xD8 / 255, green: 0xC8 / 255, blue: 0xA2 / 255)
  static let label = Color(red: 0x8A / 255, green: 0x6F / 255, blue: 0x3A / 255)
  static let name = Color(red: 0x3D / 255, green: 0x32 / 255, blue: 0x20 / 255)
  static let detail = Color(red: 0x7A / 255, green: 0x6A / 255, blue: 0x4A / 255)

  /// ChicagoFLF, the free recreation of the classic Mac system font the app already bundles.
  static func classic(size: CGFloat) -> Font {
    ClassicFontProvider.registerFonts()
    return .custom("ChicagoFLF", size: size)
  }
}

/// A supporter's badge: SUPPORTER, their name and since when.
public struct SupporterBadge: View {
  let key: SupporterKey

  public init(key: SupporterKey) { self.key = key }

  public var body: some View {
    VStack(spacing: 3) {
      HStack(spacing: 6) {
        Image(systemName: "heart.fill").font(.system(size: 10))
        Text("SUPPORTER").font(SupporterStyle.classic(size: 12)).tracking(1.5)
      }
      .foregroundStyle(SupporterStyle.label)
      Text(key.name)
        .font(.system(size: 15, weight: .semibold))
        .foregroundStyle(SupporterStyle.name)
        .lineLimit(1)
      Text(SupporterText.since(key))
        .font(.system(size: 11))
        .foregroundStyle(SupporterStyle.detail)
    }
    .frame(maxWidth: .infinity)
    .padding(.vertical, 12)
    .padding(.horizontal, 16)
    .background(SupporterStyle.fill, in: RoundedRectangle(cornerRadius: 10))
    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(SupporterStyle.border))
    .accessibilityElement(children: .combine)
  }
}

/// The small tag on an extra that's a thank-you for supporters.
public struct SupportersTag: View {
  public init() {}

  public var body: some View {
    Text("SUPPORTERS")
      .font(SupporterStyle.classic(size: 9))
      .tracking(0.8)
      .foregroundStyle(SupporterStyle.label)
      .padding(.horizontal, 5)
      .padding(.vertical, 1)
      .background(SupporterStyle.fill, in: RoundedRectangle(cornerRadius: 4))
      .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(SupporterStyle.border))
      .help("A thank-you for supporters")
  }
}

/// A quiet link to the support page.
public struct SupportLink: View {
  let title: String
  @Environment(\.openURL) private var openURL

  public init(_ title: String = "Support \(AppBrand.name)…") { self.title = title }

  public var body: some View {
    Button {
      openURL(AppBrand.supportURL)
    } label: {
      Label(title, systemImage: "heart")
    }
    .buttonStyle(.link)
  }
}

#Preview("Badge") {
  SupporterBadge(key: SupporterKey(token: "", name: "Tozer Test", issued: "2026-11-06", purchase: ""))
    .frame(width: 260)
    .padding()
}

#Preview("Tag and link") {
  VStack(spacing: 12) {
    SupportersTag()
    SupportLink()
  }
  .padding()
}
