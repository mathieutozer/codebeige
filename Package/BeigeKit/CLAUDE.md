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
