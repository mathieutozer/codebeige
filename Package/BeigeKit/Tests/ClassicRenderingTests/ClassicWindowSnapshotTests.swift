#if canImport(AppKit)

import AppKit
import SnapshotTesting
import XCTest

@testable import ClassicRendering
@testable import BeigeModels

@MainActor
final class ClassicWindowSnapshotTests: XCTestCase {

  // MARK: - Window Chrome

  func testEmptyWindow() {
    let image = ClassicWindowRenderer.renderWindow(
      title: "Untitled",
      views: [],
      windowSize: NSSize(width: 400, height: 300)
    )

    assertSnapshot(of: image, as: .image, named: "empty-window")
  }

  func testWindowWithLongTitle() {
    let image = ClassicWindowRenderer.renderWindow(
      title: "Macintosh HD",
      views: [],
      windowSize: NSSize(width: 500, height: 350)
    )

    assertSnapshot(of: image, as: .image, named: "macintosh-hd")
  }

  func testNarrowWindow() {
    let image = ClassicWindowRenderer.renderWindow(
      title: "Notes",
      views: [],
      windowSize: NSSize(width: 200, height: 150)
    )

    assertSnapshot(of: image, as: .image, named: "narrow-window")
  }

  func testWideWindow() {
    let image = ClassicWindowRenderer.renderWindow(
      title: "System Folder",
      views: [],
      windowSize: NSSize(width: 700, height: 200)
    )

    assertSnapshot(of: image, as: .image, named: "wide-window")
  }

  // MARK: - Title Bar Only

  func testTitleBarStandard() {
    let image = ClassicWindowRenderer.renderTitleBar(
      title: "Macintosh HD",
      width: 500
    )

    assertSnapshot(of: image, as: .image, named: "title-bar-standard")
  }

  func testTitleBarNarrow() {
    let image = ClassicWindowRenderer.renderTitleBar(
      title: "Test",
      width: 150
    )

    assertSnapshot(of: image, as: .image, named: "title-bar-narrow")
  }

  // MARK: - Desktop Pattern

  func testDesktopPattern() {
    let image = ClassicWindowRenderer.renderDesktopPattern(
      size: NSSize(width: 100, height: 100)
    )

    assertSnapshot(of: image, as: .image, named: "desktop-pattern")
  }

  // MARK: - Window with Content

  func testWindowWithButton() {
    let views = [
      ViewDefinition(
        id: "btn1",
        type: .button,
        name: "OK",
        properties: ViewProperties(title: "OK", isDefault: true)
      )
    ]

    let image = ClassicWindowRenderer.renderWindow(
      title: "Dialog",
      views: views,
      windowSize: NSSize(width: 300, height: 120)
    )

    assertSnapshot(of: image, as: .image, named: "window-with-button")
  }

  func testWindowWithMixedControls() {
    let views = [
      ViewDefinition(
        id: "v1",
        type: .vStack,
        name: "Root",
        children: [
          ViewDefinition(
            id: "t1",
            type: .text,
            name: "Settings",
            properties: ViewProperties(title: "Settings", bold: true)
          ),
          ViewDefinition(
            id: "cb1",
            type: .checkbox,
            name: "Enable Sound",
            properties: ViewProperties(title: "Enable Sound", isChecked: true)
          ),
          ViewDefinition(
            id: "cb2",
            type: .checkbox,
            name: "Show Warnings",
            properties: ViewProperties(title: "Show Warnings", isChecked: false)
          ),
          ViewDefinition(
            id: "sep1",
            type: .separator,
            name: "Separator"
          ),
          ViewDefinition(
            id: "h1",
            type: .hStack,
            name: "Buttons",
            children: [
              ViewDefinition(
                id: "btn-cancel",
                type: .button,
                name: "Cancel",
                properties: ViewProperties(title: "Cancel")
              ),
              ViewDefinition(
                id: "btn-ok",
                type: .button,
                name: "OK",
                properties: ViewProperties(title: "OK", isDefault: true)
              ),
            ]
          ),
        ]
      )
    ]

    let image = ClassicWindowRenderer.renderWindow(
      title: "Preferences",
      views: views,
      windowSize: NSSize(width: 300, height: 200)
    )

    assertSnapshot(of: image, as: .image, named: "window-with-controls")
  }

  // MARK: - Text Field

  func testTextFieldUnfocused() {
    let views = [
      ViewDefinition(
        id: "tf1",
        type: .textField,
        name: "Name",
        properties: ViewProperties(title: "Arnold!", placeholder: "Enter name")
      )
    ]

    let image = ClassicViewRenderer.render(views, size: NSSize(width: 120, height: 22))
    assertSnapshot(of: image, as: .image, named: "textfield-unfocused")
  }

  func testTextFieldFocused() {
    let views = [
      ViewDefinition(
        id: "tf2",
        type: .textField,
        name: "Number",
        properties: ViewProperties(title: "1234", isFocused: true)
      )
    ]

    let image = ClassicViewRenderer.render(views, size: NSSize(width: 120, height: 22))
    assertSnapshot(of: image, as: .image, named: "textfield-focused")
  }

  func testTextFieldPlaceholder() {
    let views = [
      ViewDefinition(
        id: "tf3",
        type: .textField,
        name: "Search",
        properties: ViewProperties(placeholder: "Enter text...")
      )
    ]

    let image = ClassicViewRenderer.render(views, size: NSSize(width: 120, height: 22))
    assertSnapshot(of: image, as: .image, named: "textfield-placeholder")
  }

  func testTextFieldInWindow() {
    let views = [
      ViewDefinition(
        id: "v1",
        type: .vStack,
        name: "Root",
        children: [
          ViewDefinition(
            id: "lbl",
            type: .text,
            name: "Name:",
            properties: ViewProperties(title: "Name:")
          ),
          ViewDefinition(
            id: "tf-unfocused",
            type: .textField,
            name: "Name",
            properties: ViewProperties(title: "Arnold!", placeholder: "Enter name")
          ),
          ViewDefinition(
            id: "lbl2",
            type: .text,
            name: "Number:",
            properties: ViewProperties(title: "Number:")
          ),
          ViewDefinition(
            id: "tf-focused",
            type: .textField,
            name: "Number",
            properties: ViewProperties(title: "1234", isFocused: true)
          ),
        ]
      )
    ]

    let image = ClassicWindowRenderer.renderWindow(
      title: "Text Fields",
      views: views,
      windowSize: NSSize(width: 300, height: 140)
    )

    assertSnapshot(of: image, as: .image, named: "window-with-textfields")
  }

  // MARK: - Progress Bar

  func testDeterminateProgressBar() {
    let views = [
      ViewDefinition(
        id: "pb1",
        type: .progressBar,
        name: "Progress",
        properties: ViewProperties(progress: 0.5)
      )
    ]

    let image = ClassicViewRenderer.render(views, size: NSSize(width: 200, height: 14))
    assertSnapshot(of: image, as: .image, named: "progress-bar-determinate")
  }

  func testIndeterminateProgressBar() {
    let views = [
      ViewDefinition(
        id: "pb2",
        type: .progressBar,
        name: "Progress",
        properties: ViewProperties(isIndeterminate: true)
      )
    ]

    let image = ClassicViewRenderer.render(views, size: NSSize(width: 200, height: 14))
    assertSnapshot(of: image, as: .image, named: "progress-bar-indeterminate")
  }

  func testProgressBarInWindow() {
    let views = [
      ViewDefinition(
        id: "v1",
        type: .vStack,
        name: "Root",
        children: [
          ViewDefinition(
            id: "pb-det",
            type: .progressBar,
            name: "Determinate",
            properties: ViewProperties(progress: 0.7)
          ),
          ViewDefinition(
            id: "pb-indet",
            type: .progressBar,
            name: "Indeterminate",
            properties: ViewProperties(isIndeterminate: true)
          ),
        ]
      )
    ]

    let image = ClassicWindowRenderer.renderWindow(
      title: "Progress",
      views: views,
      windowSize: NSSize(width: 300, height: 100)
    )

    assertSnapshot(of: image, as: .image, named: "window-with-progress-bars")
  }

  // MARK: - Column List View

  func testColumnListViewCheckboxAndText() {
    let views = [
      ViewDefinition(
        id: "clv1",
        type: .columnListView,
        name: "Reminders",
        layout: YogaLayout(
          width: .points(340),
          height: .points(80)
        ),
        properties: ViewProperties(
          columns: [
            ColumnDefinition(
              id: "done", title: "", width: 24, alignment: 1,
              cellType: .checkbox
            ),
            ColumnDefinition(
              id: "title", title: "", width: 300, alignment: 0,
              cellType: .text, sampleText: "Buy milk"
            ),
          ]
        )
      )
    ]

    let image = ClassicViewRenderer.render(views, size: NSSize(width: 340, height: 80))
    assertSnapshot(of: image, as: .image, named: "column-list-checkbox-text")
  }

  func testColumnListViewWithHeaders() {
    let views = [
      ViewDefinition(
        id: "clv2",
        type: .columnListView,
        name: "Files",
        layout: YogaLayout(
          width: .points(400),
          height: .points(100)
        ),
        properties: ViewProperties(
          showsBorder: true,
          columns: [
            ColumnDefinition(
              id: "name", title: "Name", width: 200, alignment: 0,
              cellType: .text, sampleText: "Document.txt"
            ),
            ColumnDefinition(
              id: "size", title: "Size", width: 100, alignment: 2,
              cellType: .text, sampleText: "4 KB"
            ),
            ColumnDefinition(
              id: "kind", title: "Kind", width: 100, alignment: 0,
              cellType: .text, sampleText: "Text File"
            ),
          ],
          showsHeaders: true
        )
      )
    ]

    let image = ClassicViewRenderer.render(views, size: NSSize(width: 400, height: 100))
    assertSnapshot(of: image, as: .image, named: "column-list-headers")
  }

  func testColumnListViewSingleColumn() {
    let views = [
      ViewDefinition(
        id: "clv3",
        type: .columnListView,
        name: "Sidebar",
        layout: YogaLayout(
          width: .points(150),
          height: .points(80)
        ),
        properties: ViewProperties(
          columns: [
            ColumnDefinition(
              id: "name", title: "", width: 130, alignment: 0,
              cellType: .text, sampleText: "My List"
            )
          ]
        )
      )
    ]

    let image = ClassicViewRenderer.render(views, size: NSSize(width: 150, height: 80))
    assertSnapshot(of: image, as: .image, named: "column-list-single-column")
  }

  func testColumnListViewInWindow() {
    let views = [
      ViewDefinition(
        id: "clv4",
        type: .columnListView,
        name: "Reminders",
        layout: YogaLayout(flexGrow: 1),
        properties: ViewProperties(
          showsBorder: true,
          columns: [
            ColumnDefinition(
              id: "done", title: "", width: 24, alignment: 1,
              cellType: .checkbox
            ),
            ColumnDefinition(
              id: "title", title: "", width: 300, alignment: 0,
              cellType: .text, sampleText: "Buy milk"
            ),
          ]
        )
      )
    ]

    let image = ClassicWindowRenderer.renderWindow(
      title: "Reminders",
      views: views,
      windowSize: NSSize(width: 350, height: 120)
    )
    assertSnapshot(of: image, as: .image, named: "window-with-column-list")
  }

  func testColumnListViewEditableText() {
    let views = [
      ViewDefinition(
        id: "clv5",
        type: .columnListView,
        name: "Editable",
        layout: YogaLayout(
          width: .points(300),
          height: .points(80)
        ),
        properties: ViewProperties(
          columns: [
            ColumnDefinition(
              id: "title", title: "", width: 280, alignment: 0,
              cellType: .text, isEditable: true, sampleText: "Edit me"
            )
          ]
        )
      )
    ]

    let image = ClassicViewRenderer.render(views, size: NSSize(width: 300, height: 80))
    assertSnapshot(of: image, as: .image, named: "column-list-editable-text")
  }

  func testColumnListViewCustomPrototypeCell() {
    // Define a custom prototype view (HStack with checkbox + text)
    let protoView = ViewDefinition(
      id: "proto1",
      type: .hStack,
      name: "RowProto",
      layout: YogaLayout(flexDirection: .row, alignItems: .center, gap: 4),
      children: [
        ViewDefinition(
          id: "proto1-cb",
          type: .checkbox,
          name: "Done",
          layout: YogaLayout(width: .points(16), height: .points(16)),
          properties: ViewProperties(isChecked: true)
        ),
        ViewDefinition(
          id: "proto1-txt",
          type: .text,
          name: "Title",
          layout: YogaLayout(flexGrow: 1),
          properties: ViewProperties(title: "Buy milk")
        ),
      ]
    )

    // Define the ColumnListView referencing the prototype
    let listView = ViewDefinition(
      id: "clv-proto",
      type: .columnListView,
      name: "Reminders",
      layout: YogaLayout(
        width: .points(340),
        height: .points(80)
      ),
      properties: ViewProperties(
        columns: [
          ColumnDefinition(
            id: "row", title: "", width: 320, alignment: 0,
            cellType: .empty, prototypeViewId: "proto1"
          )
        ]
      )
    )

    // Render with both views as root views (prototype + column list)
    let context = RenderContext()
    context.rootViews = [protoView, listView]
    let image = ClassicViewRenderer.render(
      [listView], size: NSSize(width: 340, height: 80), context: context
    )
    assertSnapshot(of: image, as: .image, named: "column-list-custom-prototype")
  }

  // MARK: - Render to /tmp for visual inspection

  func testRenderToTmpForInspection() throws {
    let image = ClassicWindowRenderer.renderWindow(
      title: "Macintosh HD",
      views: [],
      windowSize: NSSize(width: 500, height: 350)
    )

    let data = try XCTUnwrap(image.tiffRepresentation)
    let bitmap = try XCTUnwrap(NSBitmapImageRep(data: data))
    let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
    try png.write(to: URL(fileURLWithPath: "/tmp/classic-window.png"))
  }

  func testRenderTitleBarToTmpForInspection() throws {
    let image = ClassicWindowRenderer.renderTitleBar(
      title: "Macintosh HD",
      width: 500
    )

    let data = try XCTUnwrap(image.tiffRepresentation)
    let bitmap = try XCTUnwrap(NSBitmapImageRep(data: data))
    let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
    try png.write(to: URL(fileURLWithPath: "/tmp/classic-titlebar.png"))
  }
}

#endif
