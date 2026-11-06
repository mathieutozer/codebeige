import CoreGraphics
import Foundation
import Testing

@testable import BeigeKit

struct CRTCurveTests {
  @Test func theCurveLeavesTheCentreAlone() {
    #expect(CRTCurve.sourcePoint(CGPoint(x: 0.5, y: 0.5)) == CGPoint(x: 0.5, y: 0.5))
  }

  @Test func theCornersFallOffTheTube() {
    // A tube bulges: a corner of the screen shows a point beyond the picture, so it's black.
    let corner = CRTCurve.sourcePoint(CGPoint(x: 0, y: 0))
    #expect(corner.x < 0 && corner.y < 0)
    let far = CRTCurve.sourcePoint(CGPoint(x: 1, y: 1))
    #expect(abs(far.x - (1 - corner.x)) < 1e-9 && abs(far.y - (1 - corner.y)) < 1e-9)
  }

  @Test func theCurveIsGentle() {
    // An edge's midpoint moves by under 4% of the screen.
    let edge = CRTCurve.sourcePoint(CGPoint(x: 1, y: 0.5))
    #expect(edge.x > 1 && edge.x < 1.04)
    #expect(edge.y == 0.5)
  }

  @Test func zeroStrengthIsIdentity() {
    let p = CGPoint(x: 0.13, y: 0.92)
    #expect(CRTCurve.sourcePoint(p, strength: 0) == p)
  }
}

struct CRTSettingsTests {
  @Test func aLockedMacGetsStandardAndNoCurve() {
    let settings = CRTSettings.effective(enabled: true, look: .amber, curve: true, unlocked: false)
    #expect(settings == CRTSettings(enabled: true, look: .standard, curve: false))
  }

  @Test func aSupporterGetsTheirLook() {
    let settings = CRTSettings.effective(enabled: true, look: .green, curve: true, unlocked: true)
    #expect(settings == CRTSettings(enabled: true, look: .green, curve: true))
  }

  @Test func withTheCRTOffNothingApplies() {
    #expect(CRTSettings.effective(enabled: false, look: .green, curve: true, unlocked: true).curve == false)
  }

  @Test func keysNameTheMachine() {
    #expect(EmulatorDisplayPreferences.lookKey(machineID: "m1") == "CodeBeige.emulator.m1.crtLook")
    #expect(EmulatorDisplayPreferences.curveKey(machineID: "m1") == "CodeBeige.emulator.m1.crtCurve")
  }

  @Test func duplicatingAnEmulatorKeepsItsLookAndCurve() {
    let defaults = UserDefaults(suiteName: "crt-copy-" + UUID().uuidString)!
    defaults.set(true, forKey: EmulatorDisplayPreferences.crtKey(machineID: "a"))
    defaults.set(CRTLook.amber.rawValue, forKey: EmulatorDisplayPreferences.lookKey(machineID: "a"))
    defaults.set(true, forKey: EmulatorDisplayPreferences.curveKey(machineID: "a"))
    MachineFactory.copyDisplaySettings(from: "a", to: "b", defaults: defaults)
    #expect(defaults.bool(forKey: EmulatorDisplayPreferences.crtKey(machineID: "b")))
    #expect(defaults.string(forKey: EmulatorDisplayPreferences.lookKey(machineID: "b")) == CRTLook.amber.rawValue)
    #expect(defaults.bool(forKey: EmulatorDisplayPreferences.curveKey(machineID: "b")))
  }

  @Test func looksHaveNames() {
    #expect(CRTLook.allCases.map(\.title) == ["Standard", "Green", "Amber", "Paper white"])
    #expect(CRTLook.standard.phosphor == nil)
    #expect(CRTLook.green.phosphor != nil)
  }
}
