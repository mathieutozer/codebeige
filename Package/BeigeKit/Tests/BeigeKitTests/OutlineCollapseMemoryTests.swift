import AppKit
import BeigeModels
import Foundation
import Testing

@testable import BeigeKit

/// The document outline remembers the folders collapsed in each document between openings.
@MainActor
struct OutlineCollapseMemoryTests {
  private let defaults: UserDefaults
  private let memory: OutlineCollapseMemory

  init() {
    let suite = "OutlineCollapseMemoryTests-\(UUID().uuidString)"
    defaults = UserDefaults(suiteName: suite)!
    defaults.removePersistentDomain(forName: suite)
    memory = OutlineCollapseMemory(defaults: defaults)
  }

  @Test func eachDocumentKeepsItsOwnCollapsedFolders() {
    memory.remember(["##menuBar", "window:main"], in: "/Projects/Chat/Chat.beige")
    #expect(memory.collapsed(in: "/Projects/Chat/Chat.beige") == ["##menuBar", "window:main"])
    #expect(memory.collapsed(in: "/Projects/Notes/Notes.beige") == nil)
  }

  @Test func aDocumentWithEverythingExpandedIsForgotten() {
    memory.remember(["##menuBar"], in: "/Projects/Chat/Chat.beige")
    memory.remember([], in: "/Projects/Chat/Chat.beige")
    #expect(memory.collapsed(in: "/Projects/Chat/Chat.beige") == nil)
  }

  @Test func onlyTheMostRecentDocumentsAreKept() {
    for index in 0...OutlineCollapseMemory.limit {
      memory.remember(["##icons"], in: "/Projects/\(index).beige")
    }
    #expect(memory.collapsed(in: "/Projects/0.beige") == nil)
    #expect(memory.collapsed(in: "/Projects/1.beige") == ["##icons"])
    #expect(memory.collapsed(in: "/Projects/\(OutlineCollapseMemory.limit).beige") == ["##icons"])
  }

  @Test func aFolderCollapsedInTheOutlineStaysCollapsedNextTime() throws {
    let menu = MenuDefinition(title: "File", items: [MenuItem(title: "Quit")])
    let document = "/Projects/Chat/Chat.beige"

    let first = sidebar(document: document, menus: [menu])
    let menuBar = try #require(first.coordinator.rootNodes.first { $0.item.id == "##menuBar" })
    #expect(first.outline.isItemExpanded(menuBar))
    first.outline.collapseItem(menuBar)

    let reopened = sidebar(document: document, menus: [menu])
    let again = try #require(reopened.coordinator.rootNodes.first { $0.item.id == "##menuBar" })
    #expect(!reopened.outline.isItemExpanded(again))
    #expect(reopened.coordinator.collapsedIds == ["##menuBar"])
  }

  @Test func aMenuCollapsedBeforeItsFolderIsRememberedToo() throws {
    let menu = MenuDefinition(title: "File", items: [MenuItem(title: "Quit")])
    let first = sidebar(document: "/Projects/Chat/Chat.beige", menus: [menu])
    let menuBar = try #require(first.coordinator.rootNodes.first { $0.item.id == "##menuBar" })
    first.outline.collapseItem(menuBar.children[0])
    first.outline.collapseItem(menuBar)
    #expect(memory.collapsed(in: "/Projects/Chat/Chat.beige") == ["##menuBar", "menu:\(menu.id)"])
  }

  @Test func savingANewDocumentKeepsWhatWasCollapsedBeforeIt() {
    let coordinator = OutlineCoordinator()
    coordinator.memory = memory
    coordinator.collapsedIds = ["##icons"]
    coordinator.open(document: "/Projects/Untitled.beige")
    #expect(coordinator.collapsedIds == ["##icons"])
    #expect(memory.collapsed(in: "/Projects/Untitled.beige") == ["##icons"])
  }

  /// A coordinator and outline as DocumentOutlineSidebar sets them up for a document that opens.
  private func sidebar(document: String, menus: [MenuDefinition]) -> (coordinator: OutlineCoordinator, outline: NSOutlineView) {
    let coordinator = OutlineCoordinator()
    coordinator.memory = memory
    let controller = OutlineViewController()
    controller.coordinator = coordinator
    _ = controller.view
    coordinator.open(document: document)
    let nodes = buildOutlineTree(from: [], menus: menus)
    coordinator.rootNodes = nodes
    controller.outlineView!.reloadData()
    coordinator.isUpdatingFromSwiftUI = true
    coordinator.expand(nodes)
    coordinator.isUpdatingFromSwiftUI = false
    return (coordinator, controller.outlineView!)
  }
}
