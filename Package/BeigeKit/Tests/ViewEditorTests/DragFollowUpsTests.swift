import Testing

@testable import ViewEditor

/// What a connection drop does next (a menu, a rename) waits for the drag
/// to end: AppKit runs the drop inside the drag's own event loop, and a menu
/// or text field started there loses the keys that follow.
@MainActor @Suite struct DragFollowUpsTests {
  @Test func workDuringADragWaitsForItToEnd() {
    var followUps = DragFollowUps()
    var ran: [String] = []
    followUps.begin()
    #expect(followUps.add { ran.append("menu") } == nil)
    #expect(ran.isEmpty)
    for work in followUps.end() { work() }
    #expect(ran == ["menu"])
  }

  @Test func workWithNoDragRunsNow() {
    var followUps = DragFollowUps()
    var ran = false
    let now = followUps.add { ran = true }
    now?()
    #expect(ran)
  }

  @Test func endingTwiceRunsWorkOnce() {
    var followUps = DragFollowUps()
    var count = 0
    followUps.begin()
    _ = followUps.add { count += 1 }
    for work in followUps.end() { work() }
    for work in followUps.end() { work() }
    #expect(count == 1)
  }
}
