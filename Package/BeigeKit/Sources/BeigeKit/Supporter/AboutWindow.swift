import AppKit
import SwiftUI

/// Code Beige › About Code Beige: the icon in use, the version, and a supporter's badge (or a
/// quiet way to become one).
public struct AboutWindow: View {
  let supporter: Supporter
  @Environment(\.openURL) private var openURL

  public init(supporter: Supporter) { self.supporter = supporter }

  public var body: some View {
    VStack(spacing: 6) {
      Image(nsImage: NSApplication.shared.applicationIconImage)
        .resizable()
        .interpolation(.none)
        .frame(width: 128, height: 128)
        .accessibilityHidden(true)
      Text(AppBrand.name)
        .font(.system(size: 20, weight: .bold))
      Text(AboutInfo.version())
        .font(.system(size: 11))
        .foregroundStyle(.secondary)
        .textSelection(.enabled)
      Group {
        if let key = supporter.key {
          SupporterBadge(key: key)
        } else {
          SupportLink()
        }
      }
      .padding(.vertical, 8)
      Text("Design Classic Mac apps, then build and run them with a little help from your AI agent.")
        .font(.system(size: 11))
        .foregroundStyle(.secondary)
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
      HStack(spacing: 10) {
        Button("Acknowledgements") { openURL(AppBrand.acknowledgementsURL) }
          .buttonStyle(.link)
        Text("·").foregroundStyle(.tertiary)
        Text("© 2026 Tozer LLC").foregroundStyle(.tertiary)
      }
      .font(.system(size: 11))
      .padding(.top, 6)
    }
    .padding(.horizontal, 28)
    .padding(.top, 4)
    .padding(.bottom, 24)
    .frame(width: 300)
  }
}

#Preview("Not a supporter yet") {
  AboutWindow(supporter: Supporter(unlocksEverything: false))
}
