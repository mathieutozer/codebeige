# Classic Mac Visual Resource Editor ("Code Beige")

## Context

Currently, Code Beige apps build all UI programmatically in C++ - every VStack, Button, Text etc. is compiled code. On the original Mac, tools like PowerPlant's Code Beige stored UI definitions as compact binary resources (WIND, DLOG/DITL, MENU, PPob) that the Toolbox interpreted at runtime - keeping app binaries small. This project creates a modern macOS editor that brings back that approach: design UI visually, save to a git-friendly document, compile to Rez resources that a runtime interpreter in Code Beige reads to build the view hierarchy.

## What We're Building

A SwiftUI macOS document-based app where you:
1. Visually lay out Classic Mac UI on a canvas (windows, buttons, text, stacks, lists, menus)
2. Components render with authentic Classic Mac appearance (Core Graphics drawing)
3. Insert components via Cmd+K omnibox (like Sketch)
4. Configure layout (Yoga flexbox) and properties in an inspector panel
5. Define data bindings (connecting views to TCA state) and action handlers
6. Build menus visually
7. Save as `.beige` JSON documents (git-friendly)
8. Compile documents to `.r` Rez files containing standard resources (MBAR, MENU, SIZE) + a custom `CUIv` resource type for the view hierarchy
9. Import existing `.r` files to round-trip

## Two Output Modes

The editor produces **two kinds of resources**:

1. **Standard Mac resources** (MBAR, MENU, DLOG, DITL, SIZE) - compiled directly to Rez, interpreted by the Mac Toolbox as always
2. **Custom `CUIv` resource** (ClassicUI Views) - a binary-encoded view hierarchy with Yoga layout properties, binding IDs, and action IDs. Code Beige reads this at runtime and instantiates the view tree. This is the equivalent of PowerPlant's `PPob` resource.

This means **no C++ view builder code is generated**. The view tree lives entirely in the resource fork, and Code Beige interprets it at runtime. App code only needs to implement the data binding adapter.

## Technology Stack

| Layer | Choice | Why |
|-------|--------|-----|
| App shell | SwiftUI (macOS) | Native document model, sidebar/inspector, toolbar |
| Canvas | Custom NSView + Core Graphics | Classic Mac UI is geometrically simple (1px borders, bevels, patterns) |
| Layout preview | Yoga (same source as 68k apps) | Exact match with runtime behavior |
| Document format | JSON with `.beige` extension | Git-diffable, schema-validatable, human-readable |
| Rez generation | Template-based string building | Rez syntax is simple; custom resource uses `$"hex"` data blocks |
| Runtime reader | New Code Beige module (`ResourceView`) | Reads `CUIv` resource, builds view tree at runtime |

## Document Format (JSON)

```json
{
  "version": 1,
  "appInfo": {
    "name": "Reminders",
    "creator": "RMND",
    "preferredMemory": 8388608,
    "minimumMemory": 4194304
  },
  "menus": [
    {
      "id": "fileMenu",
      "title": "File",
      "items": [
        { "title": "New Reminder", "shortcut": "N", "actionId": "newReminder" },
        { "type": "separator" },
        { "title": "Quit", "shortcut": "Q", "actionId": "quit" }
      ]
    }
  ],
  "views": [
    {
      "id": "contentView",
      "type": "VStack",
      "spacing": 8,
      "layout": { "flexGrow": 1 },
      "children": [
        { "type": "Text", "bindingId": "title", "modifiers": { "bold": true } },
        { "type": "Button", "title": "+", "actionId": "addItem" }
      ]
    }
  ],
  "bindings": [
    { "id": "title", "type": "text", "description": "Selected list title" }
  ],
  "actions": [
    { "id": "addItem", "description": "Add new item" }
  ]
}
```

## Custom Resource Format: CUIv

The `CUIv` (ClassicUI View) resource is a binary-encoded view tree, similar to PowerPlant's `PPob`. Each node is serialized as:

```
[2 bytes] view type tag (e.g., 0x0001=VStack, 0x0002=HStack, 0x0003=Text, ...)
[2 bytes] data length for this node
[N bytes] node-specific data (properties, layout, strings)
[2 bytes] child count
[...] child nodes (recursive)
```

String data (titles, binding IDs, action IDs) stored as pascal strings (length-prefixed). Yoga layout properties packed as fixed-point or integer values. This is compact - a typical app's entire view hierarchy fits in a few KB.

The Rez file represents this as a hex data block:

```c
data 'CUIv' (128, "ContentView") {
    $"0001 0008 0008 0001 0002 ..."  /* VStack, spacing=8, flexGrow=1, 2 children */
};
```

## Runtime Reader (Code Beige Addition)

A new module in `Apps/ClassicUI/` reads `CUIv` resources and builds the view tree:

```cpp
// New API in Code Beige
#include "ResourceView.h"

// Load view hierarchy from CUIv resource 128
auto contentView = ClassicUI::LoadView(128);

// Connect data bindings
contentView->setBindingProvider([&store](const char* bindingId) -> std::string {
    if (strcmp(bindingId, "title") == 0) return store.state().selectedTitle;
    return "";
});

// Connect action handlers
contentView->setActionHandler([&store](const char* actionId) {
    if (strcmp(actionId, "addItem") == 0) store.send(AddItem{});
});
```

This means a TCA app's `main.cpp` shrinks dramatically:

```cpp
int main() {
    return ClassicUI::TCAApp<AppState, AppAction>()
        .title("Reminders")
        .initialState(AppState{})
        .reducer(appReducer)
        .content([](auto& store) {
            auto view = ClassicUI::LoadView(128);  // entire UI from resource!
            view->connectStore(store);
            return view;
        })
        .menuBar(ClassicUI::LoadMenuBar())  // menus from MBAR/MENU resources
        .run();
}
```

## Data Binding Model

Inspired by PowerPlant's pane IDs and XIB outlets/actions, adapted for TCA:

- **At design time**: Views reference string binding IDs and action IDs
- **In the resource**: These are stored as pascal strings alongside each view node
- **At runtime**: App provides a binding provider (state -> value) and action handler (action ID -> store.send)
- **For collections (ForEach)**: The binding provider receives an item context so it can resolve `"reminderTitle"` for each item in the list

## Phased Implementation

### Phase 1: App Shell + Menu Editor + Rez Generation ✅
- SwiftUI document-based app with `.beige` JSON format
- Document model: menus array, appInfo (SIZE config)
- Menu editor UI: add/remove/reorder menus and items, titles, shortcuts, separators
- Classic Mac menu bar preview rendering (Core Graphics)
- Rez code generator for MBAR + MENU + SIZE
- Preview pane showing generated `.r` code
- Export `.r` file to disk

### Phase 2: Canvas + View Editor + CUIv Resource
- Custom NSView canvas for editing Code Beige view hierarchies
- Omnibox (Cmd+K) for inserting components (VStack, HStack, Text, Button, etc.)
- Classic Mac rendering of each component type
- Yoga layout engine integration for accurate preview
- Inspector panel with layout property editors
- View hierarchy outline sidebar
- `CUIv` binary resource format encoder
- Rez generation with hex data blocks for `CUIv`

### Phase 3: Runtime Reader (68k side)
- New `Apps/ClassicUI/ResourceView.h` module
- `CUIv` resource parser (binary -> view tree)
- Yoga layout property decoder
- Binding ID / Action ID attachment
- `LoadView(resID)` API
- `connectStore()` integration with TCA
- Test with a sample app: build UI in Code Beige, load from resource, verify in emulator

### Phase 4: Data Binding + Actions
- Binding ID / Action ID fields in inspector
- Bindings panel listing all bindings and actions with descriptions
- ForEach / collection binding support in both editor and runtime reader
- Binding provider and action handler protocols
- Reactive updates: when binding provider returns new value, view redraws

### Phase 5: Dialog Editor
- Canvas mode for absolute-positioned dialog items
- Drag-to-position with pixel coordinates
- Render Button, StaticText, EditText, CheckBox, RadioButton
- DLOG + DITL Rez generation
- Resize handles and alignment guides

### Phase 6: Rez Import
- Swift Rez parser (resource declaration subset)
- Import MBAR, MENU, DLOG, DITL, WIND, CNTL, SIZE
- Round-trip: import -> edit -> re-export

### Phase 7: Integration + Polish
- CMake integration (generated `.r` files as build inputs)
- Undo/redo for all operations
- Multiple simultaneous documents
- Starter templates for common app layouts

## Key Files (Classic Mac Codebase — dubai repo)

- `Apps/ClassicUI/View.h` - Base view class, all modifiers and layout properties the runtime reader must support
- `Apps/ClassicUI/BoundViews.h` - TCA binding system the runtime reader must integrate with
- `Apps/ClassicUI/ClassicApp.h` - TCAApp builder where `LoadView()` will plug in
- `Apps/Reminders/Reminders.r` - Representative Rez file showing target output format
- `Apps/Reminders/Views/DetailView.h` - Complex real-world view hierarchy the editor/runtime must reproduce
- `Apps/yoga/` - Yoga source to link into both editor and 68k apps
- `Retro68/Rez/RezParser.yy` - Rez grammar reference for import parser

## Verification

- **Menu editor**: Generate `.r` file, compile with Rez, load menus in BasiliskII via test harness, compare to editor preview
- **CUIv resource**: Generate `.r` with `CUIv` hex data, compile, load with `LoadView()`, screenshot in emulator, compare to editor canvas
- **Round-trip**: Export `.r` from editor, import back, verify document unchanged
- **Layout accuracy**: Same Yoga source in editor and 68k app ensures pixel-perfect match
- **Binary size**: Compare app size with `LoadView()` vs equivalent programmatic C++ to validate size savings
