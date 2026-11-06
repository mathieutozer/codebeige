import AppKit
import Testing

@testable import BeigeKit

@MainActor
final class MenuTarget: NSObject {
  var performed = 0
  @objc func go(_ sender: Any?) { performed += 1 }
}

@MainActor
struct AppMenuTests {
  func menu(_ target: MenuTarget) -> NSMenu {
    let main = NSMenu()
    let app = NSMenuItem(title: "Code Beige", action: nil, keyEquivalent: "")
    app.submenu = NSMenu(title: "Code Beige")
    let item = NSMenuItem(title: "Enter Supporter Key…", action: #selector(MenuTarget.go(_:)), keyEquivalent: "")
    item.target = target
    app.submenu?.addItem(item)
    main.addItem(app)
    return main
  }

  @Test func performsTheItemWithThatTitle() {
    let target = MenuTarget()
    #expect(AppMenu.perform(title: "Enter Supporter Key…", in: menu(target)))
    #expect(target.performed == 1)
  }

  @Test func anItemThatIsntThereIsReported() {
    #expect(!AppMenu.perform(title: "Nope", in: menu(MenuTarget())))
    #expect(!AppMenu.perform(title: "Enter Supporter Key…", in: nil))
  }
}
