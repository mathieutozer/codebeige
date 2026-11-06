# ClassicUI Framework

A declarative, SwiftUI-inspired UI framework for Classic Macintosh (68k).

## Vision

Build Classic Mac applications using modern declarative patterns:

```cpp
int main() {
    return App()
        .title("My App")
        .size(400, 300)
        .content([]() {
            return MakeVStack({
                MakeText("Hello, Classic Mac!"),
                MakeButton("Click Me", []() { /* action */ })
            });
        })
        .run();
}
```

## Core Principles

### 1. Declarative Over Imperative

Describe **what** you want, not **how** to build it. Views are composed like building blocks:

```cpp
// Good: Declarative composition
MakeVStack({
    MakeText("Title").bold(),
    MakeHStack({
        MakeButton("OK", onOK),
        MakeButton("Cancel", onCancel)
    })
})

// Avoid: Imperative construction
auto stack = new VStack();
auto title = new Text("Title");
title->setBold(true);
stack->addChild(title);
// ... etc
```

### 2. Single Source of Truth

UI is a function of state. When state changes, UI updates automatically:

```
State → View Tree → Screen
```

With TCA (The Composable Architecture):
- State lives in the Store
- Actions describe what happened
- Reducers produce new state
- Views reflect current state

### 3. Selective Updates

Only redraw what changed. Views track their dependencies and dirty state:

```cpp
view->setNeedsRedraw();   // Mark for redraw
view->setNeedsLayout();   // Mark for re-layout
```

### 4. Yoga-Powered Layout

Flexbox layout via Yoga. Views declare layout intent, Yoga calculates positions:

```cpp
MakeVStack(children, spacing)   // Column layout
MakeHStack(children, spacing)   // Row layout
MakeSpacer()                    // Flexible space
view->frame(100, 50)            // Fixed size
view->padding(8)                // Padding
```

## Architecture

### Rendering Phases

```
┌─────────────────────────────────────────────────────────┐
│  1. BUILD PHASE                                         │
│     Create view tree declaratively                      │
│     MakeVStack({ MakeText("Hello"), ... })              │
└─────────────────────────────────────────────────────────┘
                          ↓
┌─────────────────────────────────────────────────────────┐
│  2. LAYOUT PHASE                                        │
│     view->layout(width, height)                         │
│     Yoga calculates relative positions                  │
└─────────────────────────────────────────────────────────┘
                          ↓
┌─────────────────────────────────────────────────────────┐
│  3. RESOLVE PHASE                                       │
│     view->resolveFrames(origin)                         │
│     Convert Yoga positions to absolute screen coords    │
│     Store in absoluteFrame() for each view              │
└─────────────────────────────────────────────────────────┘
                          ↓
┌─────────────────────────────────────────────────────────┐
│  4. RENDER PHASE                                        │
│     view->draw(parentBounds)                            │
│     Draw using pre-computed absoluteFrame()             │
│     Only draw views marked needsRedraw()                │
└─────────────────────────────────────────────────────────┘
```

### View Identity

Views have structural identity based on type + position (like SwiftUI):

```cpp
view->viewId()        // "VStack:0", "Text:1", "OutlineView:0"
view->viewTypeName()  // "VStack", "Text", "OutlineView"
```

Identity is auto-generated. Only use explicit IDs for dynamic lists:

```cpp
// Static views: identity inferred from position
MakeVStack({
    MakeText("First"),   // identity: "Text:0"
    MakeText("Second")   // identity: "Text:1"
})

// Dynamic lists: explicit ID needed
for (auto& item : items) {
    auto view = MakeText(item.name);
    view->setViewId(item.id);  // Stable across rebuilds
}
```

### Dirty Tracking

Views track when they need redraw/relayout:

```cpp
// Mark view as needing redraw (also invalidates screen region)
view->setNeedsRedraw();

// Mark view as needing layout (propagates to ancestors)
view->setNeedsLayout();

// Check state
if (view->needsRedraw()) { /* ... */ }

// Clear after processing
view->clearNeedsRedraw();
```

### Selective Redraw with Yoga's Dirty Tracking

**Architecture Decision**: Use Yoga's built-in layout change detection (`hasNewLayout`) rather than custom dirty tracking wherever possible.

Yoga tracks which nodes have new layout results after `YGNodeCalculateLayout()`. This is the source of truth for detecting layout changes:

```cpp
// In resolveFrames() - detect Yoga's layout changes
bool hasNewLayout = YGNodeGetHasNewLayout(mYogaNode);
if (hasNewLayout) {
    mPreviousFrame = mAbsoluteFrame;  // Save old bounds for erasing
    mLayoutChanged = true;
    YGNodeSetHasNewLayout(mYogaNode, false);  // Clear Yoga's flag
}
```

**Redraw Strategy**:

1. **Full window erase** - Only when content structure changes (navigation, `setContent()`):
   ```cpp
   mNeedsFullRedraw = true;  // Set by setContent(), handleResize()
   ```

2. **Layout-triggered redraw** - When Yoga reports new layout, erase both old and new bounds:
   ```cpp
   if (layoutChanged()) {
       EraseRect(&previousFrame());  // Erase where we were
       EraseRect(&bounds);           // Erase where we are
       clearLayoutChanged();
   }
   ```

3. **Content-only redraw** - When content changes but layout doesn't (e.g., text update within fixed bounds):
   ```cpp
   EraseRect(&bounds);  // Just erase current bounds
   ```

**Key Principles**:

- **Views erase their own areas** - No global `EraseRect()` on every draw
- **Trust Yoga** - If `hasNewLayout` is false, the view didn't move/resize
- **Update Yoga to trigger redraw** - Changing Yoga properties (e.g., `YGNodeStyleSetWidth()`) marks the node dirty, which flows through to `hasNewLayout`
- **TextEdit is special** - `TEKey()` draws characters inline; don't call `setNeedsRedraw()` after keystrokes
- **Handle decorations manually** - Views with shadows/borders outside their layout bounds should inflate their erase rect in `draw()`

**Example - BoundText updating**:

```cpp
void BoundTextView::onStateChange(const std::string& newValue) {
    setTextContent(newValue);  // Updates Yoga width, marks node dirty
    setNeedsRedraw();          // Invalidates screen region
}

void TextView::setTextContent(const std::string& text) {
    mText = text;
    int newWidth = mText.length() * 7;
    YGNodeStyleSetWidth(mYogaNode, newWidth);  // Yoga now dirty
}
```

When `layoutContent()` runs, Yoga recalculates and sets `hasNewLayout`. The view's `draw()` sees `layoutChanged()` and erases both old and new bounds.

## View Hierarchy

```
View (base)
├── ContainerView
│   ├── VStack
│   ├── HStack
│   ├── ScrollView
│   ├── NavigationSplitView
│   └── OutlineView
├── Text
├── Button
├── Spacer
├── Divider
├── Rectangle
├── Picture
├── TextEditor
└── ListView
```

## Creating New Views

### Leaf View (no children)

```cpp
// Header
class MyView : public View {
public:
    MyView(/* params */);
    void draw(const Rect& parentBounds) override;
    const char* viewTypeName() const override { return "MyView"; }

private:
    // View state
};

// Implementation
void MyView::draw(const Rect& parentBounds) {
    Rect bounds = absoluteFrame();  // Use pre-computed frame

    // Draw using QuickDraw
    EraseRect(&bounds);
    // ... drawing code ...

    clearNeedsRedraw();
}
```

### Container View (has children)

```cpp
class MyContainer : public ContainerView {
public:
    MyContainer(ViewList children);

    // Override if you need custom frame resolution
    void resolveFrames(Point origin) override;

    // Override for custom drawing
    void draw(const Rect& parentBounds) override;

    const char* viewTypeName() const override { return "MyContainer"; }
};
```

### Key Implementation Notes

1. **Use `absoluteFrame()`** - Don't recompute frames in draw(), use the pre-computed value

2. **Call `clearNeedsRedraw()`** - After drawing, clear the dirty flag

3. **Implement `viewTypeName()`** - Return a unique string for identity

4. **Set Yoga properties in constructor** - Configure flex direction, alignment, etc.

5. **Handle clicks via `handleClick(Point)`** - Return true if handled

## Future: State Bindings

The infrastructure supports future binding system for automatic UI updates:

```cpp
// Planned API
auto label = MakeText("")
    .binding(&AppState::userName);  // View updates when userName changes

// Or selector-based
auto label = MakeText("")
    .selector([](const AppState& s) { return s.userName; });
```

When state changes:
1. Framework detects which state paths changed
2. Finds views bound to those paths
3. Calls `setNeedsRedraw()` on affected views
4. QuickDraw redraws only invalid regions

## Integration with TCA

For stateful apps, use `TCAApp`:

```cpp
int main() {
    return TCAApp<AppState, AppAction>()
        .title("My App")
        .initialState(AppState{})
        .reducer(appReducer)
        .content([](auto& store) {
            return buildUI(store.state());
        })
        .onLaunch([](auto& store) {
            store.send(Initialize{});
        })
        .run();
}
```

## Wrapping Native Toolbox Components

**Important**: Always wrap native Mac Toolbox components rather than reimplementing them. This ensures:
- Native look and feel (no uncanny valley)
- Proper system integration (themes, accessibility)
- Correct behavior (keyboard navigation, focus)
- Less code to maintain

### Control Manager (Buttons, Scrollbars, Checkboxes)

The Control Manager handles standard UI controls. Wrap them using the control lifecycle methods:

```cpp
class MyControl : public View {
public:
    MyControl(/* params */);
    ~MyControl() override { destroyControls(); }

    // REQUIRED: These three methods manage the native control lifecycle
    void createControls(WindowPtr window, const Rect& bounds) override;
    void destroyControls() override;
    void updateControlBounds(const Rect& bounds) override;

    void draw(const Rect& parentBounds) override;
    bool handleClick(Point localPt) override;

private:
    ControlHandle mControl = nullptr;
    WindowPtr mWindow = nullptr;
};
```

#### createControls() - Create the native control

Called when the view hierarchy is attached to a window:

```cpp
void MyControl::createControls(WindowPtr window, const Rect& bounds) {
    if (mControl) destroyControls();  // Clean up any existing control

    mWindow = window;

    // Convert title to Pascal string
    Str255 pstr;
    size_t len = mTitle.length();
    if (len > 255) len = 255;
    pstr[0] = len;
    std::memcpy(&pstr[1], mTitle.c_str(), len);

    // Create the control
    // Control types (procID):
    //   0  = pushButProc (push button)
    //   1  = checkBoxProc (checkbox)
    //   2  = radioButProc (radio button)
    //   16 = scrollBarProc (scrollbar)
    mControl = NewControl(
        window,
        &bounds,        // Initial bounds
        pstr,           // Title (Pascal string)
        true,           // Visible
        0,              // Initial value
        0,              // Min value
        1,              // Max value
        0,              // procID (control type)
        0               // refCon (user data)
    );
}
```

#### destroyControls() - Clean up

Called when view is removed or window closes:

```cpp
void MyControl::destroyControls() {
    if (mControl) {
        DisposeControl(mControl);
        mControl = nullptr;
    }
    mWindow = nullptr;
}
```

#### updateControlBounds() - Sync position with Yoga layout

Called when layout changes to move/resize the native control:

```cpp
void MyControl::updateControlBounds(const Rect& bounds) {
    if (!mControl) return;

    // Move control if position changed
    MoveControl(mControl, bounds.left, bounds.top);

    // Resize control if size changed
    short newWidth = bounds.right - bounds.left;
    short newHeight = bounds.bottom - bounds.top;
    SizeControl(mControl, newWidth, newHeight);
}
```

#### draw() - Update position, let Control Manager draw

**Important**: Don't draw the control yourself! The Control Manager draws all controls automatically via `DrawControls()` in the window update handler.

```cpp
void MyControl::draw(const Rect& parentBounds) {
    // Use pre-computed absolute frame from resolveFrames phase
    Rect bounds = absoluteFrame();

    // Just update the native control's position to match layout
    if (mControl) {
        updateControlBounds(bounds);
    }

    // DON'T call Draw1Control() here - it causes flicker!
    // DrawControls() is called by ClassicWindow after draw phase.

    clearNeedsRedraw();
}
```

#### handleClick() - Use TrackControl for proper feedback

```cpp
bool MyControl::handleClick(Point localPt) {
    if (!mControl) return false;

    Rect bounds = absoluteFrame();
    if (!PtInRect(localPt, &bounds)) return false;

    // TrackControl handles visual feedback (button depression, etc.)
    short part = TrackControl(mControl, localPt, nullptr);

    if (part != 0) {
        // Control was activated - trigger action
        if (mAction) mAction();
        return true;
    }

    return true;  // Click was in our bounds, even if not activated
}
```

### TextEdit (Text Editing)

For editable text, wrap TextEdit (TE):

```cpp
class MyTextEditor : public View {
    TEHandle mTE = nullptr;
    WindowPtr mWindow = nullptr;

    void createControls(WindowPtr window, const Rect& bounds) override {
        mWindow = window;

        Rect textRect = bounds;
        InsetRect(&textRect, 4, 4);  // Padding

        mTE = TENew(&textRect, &textRect);

        // Configure TextEdit
        TEAutoView(true, mTE);  // Enable auto-scrolling
    }

    void destroyControls() override {
        if (mTE) {
            TEDispose(mTE);
            mTE = nullptr;
        }
    }

    void draw(const Rect& parentBounds) override {
        if (mTE) {
            TEUpdate(&(*mTE)->viewRect, mTE);
        }
    }

    bool handleClick(Point localPt) override {
        if (mTE) {
            TEClick(localPt, false, mTE);  // false = not shift-click
            return true;
        }
        return false;
    }
};
```

### List Manager (Lists)

For scrollable lists, wrap the List Manager:

```cpp
class MyListView : public View {
    ListHandle mList = nullptr;

    void createControls(WindowPtr window, const Rect& bounds) override {
        Rect dataBounds = {0, 0, itemCount, 1};  // rows x columns
        Point cellSize = {0, 18};  // width=0 means full width, height=18

        mList = LNew(
            &bounds,        // View rect
            &dataBounds,    // Data bounds (rows x cols)
            cellSize,       // Cell size
            0,              // procID (0 = text)
            window,
            true,           // Draw it
            false,          // No grow box
            false,          // No horizontal scroll
            true            // Vertical scroll
        );
    }

    bool handleClick(Point localPt) override {
        if (mList) {
            // LClick handles selection, scrolling, everything
            bool doubleClick = LClick(localPt, 0, mList);
            if (doubleClick && mOnDoubleClick) {
                mOnDoubleClick();
            }
            return true;
        }
        return false;
    }
};
```

### Common Toolbox Components to Wrap

| Component | Toolbox Manager | Key Functions |
|-----------|-----------------|---------------|
| Push Button | Control Manager | `NewControl`, `TrackControl`, `DisposeControl` |
| Checkbox | Control Manager | Same, with procID=1 |
| Radio Button | Control Manager | Same, with procID=2 |
| Scrollbar | Control Manager | Same, with procID=16 |
| Text Field | TextEdit | `TENew`, `TEDispose`, `TEClick`, `TEKey`, `TEUpdate` |
| List | List Manager | `LNew`, `LDispose`, `LClick`, `LUpdate` |
| Popup Menu | Menu Manager | `NewControl` with popupMenuProc |
| Dialogs | Dialog Manager | `GetNewDialog`, `ModalDialog` |

### Key Principles

1. **Let the Toolbox draw** - Don't reimplement drawing. Native controls know how to draw themselves correctly.

2. **Use TrackControl for clicks** - It handles mouse tracking, visual feedback, and returns which part was hit.

3. **Sync bounds in draw()** - Update the native control's position to match Yoga layout, but don't trigger redraws.

4. **Clean up in destructor** - Always call `destroyControls()` to avoid leaking handles.

5. **Handle special keys** - For TextEdit, forward key events via `TEKey()`. For controls, handle Enter/Space for activation.

6. **Respect the window** - Native controls belong to windows. Store the `WindowPtr` and use it for all Toolbox calls.

## QuickDraw Integration

ClassicUI works with QuickDraw's

- **Update regions**: `setNeedsRedraw()` calls `InvalRect()` to mark screen regions
- **Clipping**: Parent bounds passed to `draw()` can be used for clipping
- **Controls**: Views can create native Mac controls via `createControls()`

## File Structure

```
ClassicUI/
├── ClassicUI.h          # Main header, core views
├── ClassicUI.cpp        # Core implementation
├── ClassicApp.h         # App and TCAApp builders
├── ClassicApp.cpp       # App runner implementation
├── OutlineView.h/cpp    # Hierarchical list view
├── ScrollView.h/cpp     # Scrollable container
├── NavigationSplitView.h/cpp  # Split view navigation
└── CLASSICUI.md         # This document
```
