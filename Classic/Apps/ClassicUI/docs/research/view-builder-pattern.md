# View Builder Pattern Research

## Current Pattern

Demo views use `build*` prefix functions:

```cpp
ViewPtr buildButtonDemo(CatalogStore& store) { ... }
ViewPtr buildDividerDemo(CatalogStore& store) { ... }
```

## SwiftUI Comparison

SwiftUI uses types with a `body` property defined by the `View` protocol:

```swift
struct ButtonDemo: View {
    var body: some View {
        VStack {
            Text("Button Demo")
            Button("Click Me") { }
        }
    }
}
```

## Potential C++ Pattern

Use structs with a static `body()` method as a naming convention:

```cpp
struct ButtonDemo {
    static ViewPtr body(CatalogStore& store) {
        return VStack({
            Text("Button Demo"),
            Button("Click Me", [&store]() { store.send(PressButton{}); })
        });
    }
};

// Usage: ButtonDemo::body(store)
```

### Key Insight

Unlike SwiftUI where the protocol enforces the signature, in C++ this is just a **convention**. Each struct can have whatever `body()` signature makes sense:

```cpp
// Stateless - no params needed
struct DividerDemo {
    static ViewPtr body() { ... }
};

// Needs TCA store
struct ButtonDemo {
    static ViewPtr body(CatalogStore& store) { ... }
};

// Custom state management
struct CustomDemo {
    static ViewPtr body(MyAppState& state) { ... }
};
```

## TCA is Optional

ClassicUI works without TCA. State management options:

1. **Global variables** - Simple but messy (see ClassicUI/main.cpp)
2. **Pass state directly** - `body(MyState& state)`
3. **Closures capture by reference**
4. **Views own their state** - UIKit-style

## Potential Benefits of Struct Pattern

1. **Namespacing** - `ButtonDemo::body()` reads cleanly
2. **Metadata** - Could expose static members:
   ```cpp
   struct ButtonDemo {
       static constexpr const char* title = "Button";
       static constexpr const char* category = "Controls";
       static ViewPtr body(CatalogStore& store) { ... }
   };
   ```
3. **Multiple methods** - `body()`, `preview()`, `documentation()`
4. **Compile-time registration** - Auto-discover demos via templates
5. **Group related helpers** - Private functions live in the struct

## Decision

Keep current `build*` functions for now. The struct pattern is a convention we can adopt later if benefits justify the refactor (e.g., auto-generating catalog navigation from metadata).
