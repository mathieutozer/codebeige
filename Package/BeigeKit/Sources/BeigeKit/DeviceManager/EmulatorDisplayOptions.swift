import DesignSystem
import InspectorKit
import SwiftUI

/// The emulator inspector's CRT controls: the effect, its look and the tube curve. The looks
/// other than Standard, and the curve, are a thank-you for supporters.
struct EmulatorDisplayOptions: View {
  @AppStorage private var crtEnabled: Bool
  @AppStorage private var lookRaw: String
  @AppStorage private var curve: Bool
  @Environment(\.design) private var ds
  @Environment(\.openURL) private var openURL
  private let supporter: Supporter

  init(machineID: String, supporter: Supporter = .shared) {
    _crtEnabled = AppStorage(wrappedValue: false, EmulatorDisplayPreferences.crtKey(machineID: machineID))
    _lookRaw = AppStorage(wrappedValue: CRTLook.standard.rawValue, EmulatorDisplayPreferences.lookKey(machineID: machineID))
    _curve = AppStorage(wrappedValue: false, EmulatorDisplayPreferences.curveKey(machineID: machineID))
    self.supporter = supporter
  }

  private var locked: Bool { !supporter.unlocksExtras }
  private var shown: CRTSettings {
    .effective(enabled: crtEnabled, look: CRTLook(rawValue: lookRaw) ?? .standard, curve: curve, unlocked: !locked)
  }

  var body: some View {
    InspectorToggleRow("CRT display", isOn: $crtEnabled)
      .accessibilityIdentifier("emulator.crtDisplay")
      .help("Scanlines, soft phosphor glow, and gentle edge shading. Applies immediately in \(AppBrand.name).")
    if crtEnabled {
      VStack(alignment: .leading, spacing: 8) {
        HStack(spacing: 6) {
          Text("Look").font(ds.typography.caption).foregroundStyle(ds.colors.textSecondary)
          if locked { SupportersTag() }
        }
        HStack(spacing: 6) {
          ForEach(CRTLook.allCases) { look in
            CRTLookTile(look: look, isSelected: shown.look == look, isLocked: locked && look != .standard) {
              if locked && look != .standard { openURL(AppBrand.supportURL) } else { lookRaw = look.rawValue }
            }
          }
        }
      }
      InspectorToggleRow(
        "Tube curve",
        isOn: Binding(get: { shown.curve }, set: { on in if locked { openURL(AppBrand.supportURL) } else { curve = on } })
      )
      .accessibilityIdentifier("emulator.crtCurve")
      .help(locked ? "A thank-you for supporters" : "Bows the picture like the glass of an old tube.")
    }
    Text(
      !crtEnabled
        ? "Scanlines and phosphor glow. Applies immediately to the display in \(AppBrand.name)."
        : locked
          ? "Standard is everyone's. Green, amber, paper white and the tube curve are thank-yous for supporters."
          : "Applies straight away, to this emulator only."
    )
    .font(ds.typography.caption)
    .foregroundStyle(ds.colors.textSecondary)
    .fixedSize(horizontal: false, vertical: true)
    if crtEnabled && locked { SupportLink() }
  }
}

/// A look's little screen: three lines of glowing text on its tube.
struct CRTLookTile: View {
  let look: CRTLook
  let isSelected: Bool
  let isLocked: Bool
  let choose: () -> Void

  var body: some View {
    Button(action: choose) {
      VStack(spacing: 4) {
        VStack(alignment: .leading, spacing: 3) {
          ForEach([30.0, 22, 26], id: \.self) { width in
            RoundedRectangle(cornerRadius: 1).fill(color(look.phosphor ?? SIMD3(0.85, 0.85, 0.85))).frame(width: width, height: 3)
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 6)
        .frame(height: 38)
        .background(color(look.background), in: RoundedRectangle(cornerRadius: 6))
        .overlay(
          RoundedRectangle(cornerRadius: 6)
            .strokeBorder(isSelected ? Color.accentColor : Color.primary.opacity(0.15), lineWidth: isSelected ? 2 : 1)
        )
        .opacity(isLocked ? 0.6 : 1)
        Text(look.title)
          .font(.system(size: 10, weight: isSelected ? .semibold : .regular))
          .foregroundStyle(isSelected ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
          .lineLimit(1)
      }
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .help(isLocked ? "A thank-you for supporters" : look.title)
    .accessibilityAddTraits(isSelected ? .isSelected : [])
  }

  private func color(_ value: SIMD3<Float>) -> Color {
    Color(red: Double(value.x), green: Double(value.y), blue: Double(value.z))
  }
}
