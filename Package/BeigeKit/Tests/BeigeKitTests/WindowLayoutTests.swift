import CoreGraphics
import Testing

@testable import BeigeKit

struct WindowLayoutTests {
  @Test func aWindowIsCenteredInTheScreensVisibleArea() {
    let frame = WindowLayout.centered(width: 1456, height: 900, in: CGRect(x: 0, y: 25, width: 1920, height: 1055))
    #expect(frame == CGRect(x: 232, y: 102, width: 1456, height: 900))
  }

  @Test func aWindowTooBigForTheScreenShrinksAndKeepsItsShape() {
    let frame = WindowLayout.centered(width: 1456, height: 900, in: CGRect(x: 0, y: 0, width: 1280, height: 800))
    #expect(frame == CGRect(x: 0, y: 4, width: 1280, height: 791))
  }

  @Test func theGoldenRatioGivesTheHeight() {
    #expect(WindowLayout.goldenHeight(forWidth: 1456) == 900)
  }
}
