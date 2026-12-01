# BeigeKit

Visual resource editor framework for Classic Macintosh applications. Creates `.beige` JSON documents that compile to Rez (`.r`) files containing standard Mac resources (MBAR, MENU, SIZE) and a custom `CUIv` binary resource for view hierarchies. macOS only.

## Module Structure

```
Sources/
├── BeigeModels/     # Document model: AppInfo, MenuDefinition, BeigeProject
├── ClassicRendering/      # Core Graphics rendering of Classic Mac UI (NSView subclasses)
├── RezGeneration/         # Compiles document model to .r Rez source code
├── MenuEditor/            # TCA feature: menu bar editor with sidebar, item editor, preview
├── ClassicIcons/          # Icon bitmaps and layers, Apple's colour tables, icon resource encoding and
│                          # decoding, resource forks (MacBinary, AppleDouble, BinHex), templates
├── IconEditor/            # TCA feature: the pixel editor for the document's icons (port of IconForge)
├── IconCatalog/           # The icon library window: icons extracted from the user's classic files
└── BeigeKit/        # Root module: BeigeFeature reducer, document, main view
```

## Architecture

- **BeigeFeature** — Root TCA `@Reducer` composing `MenuEditorFeature` via `Scope`
- **BeigeDocument** — `ReferenceFileDocument` bridging TCA Store with SwiftUI document system
- **ClassicMenuBarView** — Custom `NSView` drawing authentic Classic Mac menu bar with Core Graphics

## Document Format

`.beige` files are JSON containing:
- `version` — Schema version
- `appInfo` — App name, creator code (4-char), preferred/minimum memory (for SIZE resource)
- `menus` — Array of menu definitions with items, shortcuts, separators, action IDs

## Rez Generation

`RezGenerator.generate(from:)` produces valid Rez source with:
- **SIZE** resource — Memory configuration with `canBackground`, `isHighLevelEventAware` flags
- **MBAR** resource — Menu bar listing all menu resource IDs (starting at 128)
- **MENU** resources — Individual menus with items, shortcuts, enable flags (`0x7FFFFFFF` convention)
- Apple menu (ID 128) gets special handling with `apple` menuType

## C++ Generation

When a document declares bindings or actions, Code Beige also writes C++ sources to `Generated/`:

- **`Wiring.cpp`** — view↔store wiring (`wireBindings`, `wireMenuBar`)
- **`<AppName>TCA.h`** — the TCA scaffold: schema only (state struct, action structs, action variant, `makeAppAction` overloads). Fully regenerated from the document on every change, so it holds nothing hand-written — no reducer, no TODOs

Which schema the wiring targets: if the C++ scan finds the schema in the app's own headers, `Wiring.cpp` is written against it and no scaffold is written (it would redefine the app's types). Otherwise the scaffold is the schema, and both files are written.

`Wiring.cpp` finds each connected view (one with an `actionId` or `bindingId`) by its **name** — the CUIv `viewId` — with `findByViewId`, so several views may send one action; connected views need names unique across the document (new and duplicated views get one; the issues list flags clashes). `findByActionId` / `findByBindingId` are still emitted for hand-written `main.cpp`. A text field's action fires on Return (`onSubmit`) and its binding's change action on every edit (`onChange`); a two-way checkbox or text editor skips its Sends, which its change action covers.

## Connections

Wiring is edited the way Interface Builder did it (design: `docs/superpowers/specs/2026-12-01-interface-builder-connections-design.md`):

- **Plugs** (`BeigeModels/Plugs.swift`) — what each view type can connect (Sends, Value, Edits send), the callback parameters, and which actions a plug can fill. The generator and the editor both read it: a connection the editor allows is one the generator wires.
- **Store** — an outline item (State, Actions, Built-in) for the app's schema. Editable when the document owns the schema (no schema in the app's headers); read-only, but still connectable, when C++ declares it (`schemaOwner`).
- **Connections** (`BeigeKit/Connections.swift`) — reads and writes the connections the document already stores (`actionId`, `bindingId`, `changeActionId`); `connect` refuses anything `compatibleTargets` doesn't list.
- **Connections inspector** (`ConnectionsInspector.swift`) — a control's plugs with circles; replaces the old Binding/Action pickers.
- **Noodles** — Control-drag or right-drag on the canvas, or drag a plug circle; `NoodleOverlay` draws the line, the outline accepts the drop on Store rows, and `connectionChoices` decides what a drop offers. The drop's menu (and any rename after it) waits for the drag to end (`NoodleOverlay.afterDrag`): AppKit delivers a drop inside the drag's own event loop, which also drains the main queue, so `DispatchQueue.main.async` from `acceptDrop` is not enough.

The **reducer is hand-written app code**, not generated: a `<AppName>Reducer.h` next to `main.cpp` (e.g. `Samples/Gallery/GalleryReducer.h`) holding the `REDUCE` block for the scaffold's actions. `main.cpp` includes both the scaffold and the reducer and creates the `TCA::Store` from it. Hand-written headers that declare no TCA schema (like a lone reducer) are ignored by the C++ source scan, which never syncs the document from an empty parse.

## Thread Safety

AppKit calls `snapshot(contentType:)` on a background thread, but TCA's `Store` requires main-actor isolation. The document uses:
- `OSAllocatedUnfairLock<BeigeProject>` for thread-safe snapshot storage
- `updateSnapshot()` called from main thread via SwiftUI `onChange`
- `makeStore(for:)` hops to main thread via `DispatchQueue.main.sync` when AppKit creates documents on background threads

## Key Patterns

- **Menu enable flags**: Start with `0x7FFFFFFF` (all enabled), clear bits for disabled items
- **Apple menu**: Always first, uses `apple` menuType, title renders as Apple logo in preview
- **Resource IDs**: Menus start at 128, incrementing by index

## Dependencies

- ComposableArchitecture, DesignSystem, Omnibox

## Phased Roadmap

1. ~~Menu editor + Rez generation~~ (done)
2. ~~Canvas + View editor + `CUIv` binary resource format~~ (done)
3. ~~Runtime reader on 68k side (`ClassicUI::LoadView()`)~~ (done)
4. ~~Data binding + action handlers~~ (done)
5. Dialog editor (DLOG/DITL)
6. Rez import (round-trip editing)

### Data binding follow-ups (phase 4 OUT items)

- Interactive macOS preview simulation (`ClassicRendering` executing behavior)
- Hot reload
- `Snd1`/`playSound` built-in (the SDK has no sound layer yet)
- Noodles from the menu bar editor's canvas (menu items connect through the Connections inspector)
- Generated wiring for list, outline and column-list Value plugs (shown as manual today)
