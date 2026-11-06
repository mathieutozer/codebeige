import CoreGraphics
import SwiftUI

/// The phosphor an emulator's CRT display glows with. Standard is the Mac's own neutral white
/// and everyone's; the others are a thank-you for supporters.
public enum CRTLook: String, CaseIterable, Identifiable, Sendable {
  case standard, green, amber, paperWhite

  public var id: String { rawValue }

  public var title: String {
    switch self {
    case .standard: "Standard"
    case .green: "Green"
    case .amber: "Amber"
    case .paperWhite: "Paper white"
    }
  }

  /// The colour lit phosphor glows (sRGB, 0…1); nil keeps the picture's own colours.
  public var phosphor: SIMD3<Float>? {
    switch self {
    case .standard: nil
    case .green: SIMD3(0.23, 1.0, 0.43)
    case .amber: SIMD3(1.0, 0.70, 0.12)
    case .paperWhite: SIMD3(0.93, 0.92, 0.87)
    }
  }

  /// The colour of the unlit tube.
  public var background: SIMD3<Float> {
    switch self {
    case .standard: SIMD3(0.09, 0.09, 0.09)
    case .green: SIMD3(0.03, 0.09, 0.04)
    case .amber: SIMD3(0.11, 0.06, 0.0)
    case .paperWhite: SIMD3(0.10, 0.10, 0.10)
    }
  }
}

/// How an emulator's screen is drawn: the CRT effect, its look and whether the tube curves.
public struct CRTSettings: Equatable, Sendable {
  public var enabled: Bool
  public var look: CRTLook
  public var curve: Bool

  public static let off = CRTSettings(enabled: false, look: .standard, curve: false)

  /// What's drawn: the chosen look and curve for a supporter, Standard and flat for everyone
  /// else (the choices stay stored for when a key is entered), and nothing with the CRT off.
  public static func effective(enabled: Bool, look: CRTLook, curve: Bool, unlocked: Bool) -> CRTSettings {
    guard enabled else { return .off }
    return unlocked
      ? CRTSettings(enabled: true, look: look, curve: curve)
      : CRTSettings(enabled: true, look: .standard, curve: false)
  }
}

/// The tube's gentle bulge. A point on the screen shows the picture from a little further out,
/// so the picture's edges bow and its corners fall off into black. The shader (CRT.metal) and
/// the mouse use this same mapping, so a click lands on the pixel drawn under the pointer.
public enum CRTCurve {
  public static let strength: CGFloat = 0.12

  /// The point of the picture shown at `point`, both normalized to 0…1 across the screen.
  public static func sourcePoint(_ point: CGPoint, strength: CGFloat = strength) -> CGPoint {
    guard strength != 0 else { return point }
    let cx = point.x - 0.5
    let cy = point.y - 0.5
    let f = 1 + strength * (cx * cx + cy * cy)
    return CGPoint(x: 0.5 + cx * f, y: 0.5 + cy * f)
  }
}
