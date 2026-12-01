# Interface Builder–style connections

Status: draft for review (2026-12-01)

## Intent

Wire a Classic app together by pointing at things, the way NeXT and early
Mac OS X Interface Builder did: Control-drag a "noodle" from a control to
what it should talk to, and see, make and break every connection in a
Connections inspector with plug circles. Today Code Beige can generate the
wiring (`Generated/Wiring.cpp`, `<App>TCA.h`), but the only way to declare
state and actions is to write C++ headers or hand-edit the `.beige` JSON,
and two-way bindings and the built-in actions (`quit`, `closeWindow`) have
no UI at all. The goal is that a new app's view-to-state wiring can be
done entirely in the editor, leaving only the reducer's behavior to write
by hand.

## What exists today (relevant facts)

- **Canvas** (`ViewEditor/ClassicCanvasView.swift`): one `NSView` that
  renders the Classic window and keeps every view's frame in
  `renderContext.viewFrames`; it already does click-to-select by
  hit-testing those frames.
- **Outline** (`BeigeKit/DocumentOutlineSidebar.swift`): an `NSOutlineView`
  (`DocumentNSOutlineView`) over `OutlineItem` cases (app, menus, API,
  windows, views, sources, icons). State and actions are **not** in it.
- **Inspector** (`BeigeKit/Inspectors.swift`): a view's "Binding" and
  "Action" pickers (`connections(onBindingChanged:onActionChanged:)`), a
  menu item's "Action" picker. They list only the document's `bindings`
  and `actions`.
- **Model**: `ViewDefinition.actionId` / `.bindingId` (one of each per
  view), `MenuItem.actionId`, `BeigeProject.actions: [ActionDefinition]`
  (id, cppTypeName, cppFields, reducerNamespace), `.bindings:
  [BindingDefinition]` (id, type, cppStateField, `changeActionId?`).
  `BuiltinAction` = `quit`, `closeWindow`.
- **Who owns the schema.** `cppSourceScanned` parses the app's `.h` files
  (outside `Generated/`). If it finds a schema, `syncActionsFromCpp` and
  `syncBindingsFromCpp` **replace** the document's actions and bindings
  with what C++ declares. If not, the document's own actions/bindings are
  the schema, and the TCA scaffold header is generated from them.
- **Wiring finds views by `actionId` / `bindingId`** (`findByActionId`),
  first match only, so two views can't send the same action (the lint
  warns about it). The CUIv resource also carries each view's `name` as
  `viewId` on the 68k side (`ResourceView.cpp` → `setViewId`), which the
  wiring doesn't use yet.

## Goals

1. **A Store object** in the document outline, the equivalent of IB's
   File's Owner. It expands to:
   - **State**: one row per state field (binding), showing type.
   - **Actions**: one row per action, showing its payload fields.
   - **Built-in**: `Quit`, `Close Window`. Always present, never editable.
2. **Declare from the Store.** When the document owns the schema, `+` /
   context menu on State or Actions adds a field or action (name, type, or
   payload fields), rename and delete included. The scaffold regenerates
   as today.
3. **Noodles on the canvas.** Control-drag from a view on the canvas
   draws a noodle that follows the mouse across the window; dropping it on
   a Store row (or on the Store itself, which pops up a HUD menu of
   compatible targets, as IB did) makes the connection. Only compatible
   targets highlight while dragging.
4. **Make an action from a drop.** In the HUD, "New Action…" creates an
   action whose payload is prefilled from the control's callback (date
   picker → `int year, month, day`; tab bar → `int index`,
   `std::string title`; text field → `std::string text`; button → none),
   then connects it.
5. **Connections inspector.** A new inspector tab for the selected view or
   menu item listing its plugs:
   - **Sends** (the control's event → an action, or a built-in)
   - **Value** (the control's value ↔ a state field), for controls that
     carry one
   - **Edits send** (the binding's change action), for editable controls;
     this is what makes a binding two-way
   Each plug has a circle: filled when connected, with the target's name
   and an × to break it. Dragging from an empty circle draws the same
   noodle and connects on drop. Hovering a connection highlights both ends
   (view on canvas, row in outline).
6. **Referenced by.** Selecting a Store row shows, in the inspector, every
   view and menu item connected to it, each selectable.
7. **Many senders, one action.** Several controls (and menu items) may
   send the same action, as in IB. The wiring finds each connected view by
   its own name (`viewId`), not by its action id.
8. **Two-way in one gesture.** Connecting an editable control's Value to a
   state field when the document owns the schema offers "Two-way: also send
   `<Field>Changed`", creating that action (payload typed to the field) and
   setting `changeActionId`.

## Non-goals

- Generating or editing the reducer's behavior. It stays hand-written
  (`<App>Reducer.h`). The issues list already flags actions the reducer
  doesn't handle; that stays the bridge to the code.
- Editing a schema that C++ owns. When state and actions come from the
  app's headers, the Store shows them read-only, labelled with where they
  come from; connections can still be made and broken.
- Noodles in the menu bar editor's canvas. Menu items connect through the
  Connections inspector's plug circle (goal 5); a noodle from the menu
  preview is a later step.
- Outlets (a C++ pointer to a view). There's no such concept in the
  generated C++ today.
- Interactive preview of behavior (already listed as a follow-up).

## Anti-goals

- A connection made in the editor that silently does nothing at runtime.
  Every connection the UI allows must generate working wiring, or the
  target must not highlight.
- Losing connections. A C++ rescan must not erase `changeActionId` or
  disconnect views whose targets still exist.
- A second, divergent way to edit the same data: the existing Binding /
  Action pickers are replaced by the Connections inspector, not kept
  alongside it.

## Constraints

- Matches the existing stack: TCA reducers (`BeigeFeature`), AppKit for
  the canvas and outline, SwiftUI inspectors. macOS only.
- Generated C++ must keep compiling with the Classic SDK (Retro68, C++17);
  `findByViewId` must use the existing `View::viewId()`.
- Document format stays backward compatible: older `.beige` files open
  unchanged; new fields only appear when used.
- `syncBindingsFromCpp` must carry over each binding's `changeActionId`
  (matched by `cppStateField`) when it rebuilds bindings. Today it drops
  it: a latent bug in the two-way binding work.

## Approaches considered

1. **Store in the outline + canvas noodle only.** Closest to IB's feel,
   but connections can't be inspected or broken in one place, and menu
   items have no way in.
2. **Connections inspector only.** Simple, but the noodle never touches
   the canvas, which is the point.
3. **Both (chosen).** The Store gives declared state and actions a home
   and a drop target; the canvas noodle makes connecting direct; the
   inspector shows and breaks connections and covers menu items.
   Chosen by Mathieu.

## Decided

- Approach 3: Store object in the outline, canvas noodles, and a
  Connections inspector with plug circles. (Mathieu)
- The far end of a noodle is the Store (or a row inside it), as File's
  Owner was in IB. (Mathieu, by choosing approach 1 within 3)
- **A text field's Sends fires on Return, as in IB** (`TextFieldView::
  onSubmit`); its Edits send fires on every edit (`onChange`), so both
  plugs can be connected at once. A checkbox has only its click, and a text
  editor only its edits (the SDK has no submit event for it): once either
  one's Value is two-way, its Sends plug is disabled with a note that the
  edit action already carries that event. This
  changes the generated wiring for text-field actions from `onChange` to
  `onSubmit`; no sample uses it today. (Mathieu)

## Calls made by the designer (correct me)

- The Store's label is "Store" with the state type's name as subtitle
  (e.g. `GalleryState`), since TCA calls it that and the generated code
  does too.
- Noodle look: IB's blue line with a small circle at the source, drawn
  over everything in the document window during the drag.
- Built-ins show as a fixed group at the end of Actions, not as separate
  rows mixed in.
- Many-to-one wiring (goal 7) finds views by name, so **connected** views
  need names unique across the whole document (one `wireBindings` covers
  every window, so per-window uniqueness would let a same-named view in
  another window pick up the wrong connection). Today new views are all
  named after their type ("Button", "Button"), so:
  - adding, duplicating or pasting a view gives it a unique name
    ("Button 2"), across the document;
  - connecting a view whose name is shared renames it at that moment
    (undoable), so the connection is never ambiguous;
  - older documents open unchanged; a duplicate name among connected views
    is an error in the issues list with the views to rename, and
    unconnected duplicates stay legal. No CUIv format change: the wiring
    uses the existing `viewId`.
- Connecting a Value plug to a field of the wrong type isn't offered
  (no highlight), rather than allowed with a warning.
- List, outline and column-list Value plugs (array/tree controllers),
  which the generator wires only as a "wire this by hand in main.cpp"
  comment, stay connectable but are shown as **manual** in the
  Connections inspector (a distinct plug style and a note saying which
  function to call), so nothing is silently unwired and existing
  documents' connections stay visible and breakable. Generating real
  controller wiring is a later step.

## Left to the builder

- How the noodle crosses from the canvas to the outline (a transparent
  overlay window, an `NSDraggingSession` with a custom pasteboard type, or
  both) and how drop targets highlight.
- The HUD menu's exact look.
- The table mapping each view type to its plugs and their C++ callback
  signatures; extend `CppCodeGenerator.viewCallback(for:)` into a single
  source of truth both the UI and the generator use.
- Where `findByViewId` and the per-view wiring change live in
  `CppCodeGenerator`, and updating the generated samples.
- Tests: reducer tests for connect/disconnect/declare, generator tests
  for many-to-one wiring, a rescan test for `changeActionId` survival.
