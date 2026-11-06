import SwiftUI

/// A host-side preference: it never changes the guest's resolution or prefs file.
enum EmulatorDisplayPreferences {
  static func crtKey(machineID: String) -> String {
    "CodeBeige.emulator.\(machineID).crtEnabled"
  }

  static func lookKey(machineID: String) -> String {
    "CodeBeige.emulator.\(machineID).crtLook"
  }

  static func curveKey(machineID: String) -> String {
    "CodeBeige.emulator.\(machineID).crtCurve"
  }
}

/// Apply only to the framebuffer image, before adding input views or host chrome.
/// Keeping the image geometry unchanged also keeps guest mouse coordinates exact.
struct CRTDisplayEffect: ViewModifier {
  let sourceSize: CGSize
  let settings: CRTSettings

  func body(content: Content) -> some View {
    if settings.enabled {
      reconstructed(content)
    } else {
      content
    }
  }

  private func reconstructed(_ content: Content) -> some View {
    // Keep the shader boundary in encoded RGB; the shader explicitly converts
    // each source sample to linear light before reconstructing the beam.
    content.drawingGroup(opaque: false, colorMode: .nonLinear).visualEffect { image, geometry in
      let pitch = CGSize(
        width: geometry.size.width / max(sourceSize.width, 1),
        height: geometry.size.height / max(sourceSize.height, 1)
      )
      let tint = settings.look.phosphor ?? SIMD3<Float>(1, 1, 1)
      let ground = settings.look.background
      let curve = settings.curve ? CRTCurve.strength : 0
      return image.layerEffect(
        ShaderLibrary.bundle(.module).beigeCRT(
          .float2(geometry.size), .float2(pitch),
          .float3(tint.x, tint.y, tint.z), .float3(ground.x, ground.y, ground.z),
          .float(settings.look.phosphor == nil ? 0 : 1), .float(Float(curve))
        ),
        // The curve reads up to a quarter of its strength across the screen further out.
        maxSampleOffset: CGSize(
          width: pitch.width * 3 + geometry.size.width * curve / 4,
          height: pitch.height * 3 + geometry.size.height * curve / 4)
      )
    }
  }
}
