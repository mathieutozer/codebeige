/*
 * ClassicUI - A SwiftUI-inspired declarative UI framework for Classic Mac OS
 *
 * This framework provides a declarative way to build user interfaces
 * on Classic Mac OS, using Yoga for flexbox layout and the Mac Toolbox
 * for native controls.
 *
 * Example usage:
 *
 *   auto content = VStack({
 *       Text("Hello, Classic Mac!"),
 *       HStack({
 *           Button("OK", []() { HandleOK(); }),
 *           Button("Cancel", []() { HandleCancel(); })
 *       })
 *   });
 *
 *   ClassicWindow window("My App", 400, 300, content);
 *   window.run();
 */

#pragma once

// Include all ClassicUI component headers
#include "RunLoop.h"
#include "View.h"
#include "Text.h"
#include "TextEditor.h"
#include "TextField.h"
#include "Button.h"
#include "Divider.h"
#include "Rectangle.h"
#include "Image.h"
#include "ListView.h"
#include "MenuBar.h"
#include "PopupMenu.h"
#include "ClassicWindow.h"
#include "ResourceView.h"
#include "IdentifiedArray.h"
#include "ArrayController.h"
#include "TreeController.h"

#include <functional>
#include <vector>
#include <string>
#include <memory>

namespace ClassicUI {

// Re-export common types for convenience
using ViewPtr = std::shared_ptr<View>;
using ViewList = std::vector<ViewPtr>;
using ActionCallback = std::function<void()>;

// ============================================================================
// ForEach - Create views from a collection (like SwiftUI's ForEach)
// ============================================================================
//
// ForEach generates a VStack of views from a collection, where each item
// in the collection produces a view via a content builder function.
//
// Usage:
//   // Simple - just provide items and a view builder
//   ForEach(documents, [](const Document& doc) {
//       return Text(doc.title);
//   });
//
//   // With ID extractor for Identifiable-like behavior
//   ForEach(documents,
//       [](const Document& doc) { return doc.id; },
//       [](const Document& doc) { return Text(doc.title); }
//   );
//
// The ForEach view is essentially a VStack that builds its children from
// the provided collection at construction time. For dynamic updates with
// TCA, use BoundForEach from BoundViews.h.

template<typename T>
class ForEachView : public VStackView {
public:
    using ContentBuilder = std::function<ViewPtr(const T&)>;

    ForEachView(const std::vector<T>& items, ContentBuilder builder, float spacing = 4)
        : VStackView({}, spacing)
    {
        for (const auto& item : items) {
            ViewPtr child = builder(item);
            if (child) {
                addChild(child);
            }
        }
    }
};

// ============================================================================
// Additional Factory Functions
// ============================================================================

// Padded VStack helper
inline ViewPtr PaddedVStack(ViewList children, float spacing, float padding) {
    auto vstack = std::make_shared<VStackView>(std::move(children), spacing);
    vstack->padding(padding);
    return vstack;
}

// ForEach builder - creates views from a collection
template<typename T, typename ContentBuilder>
inline ViewPtr ForEach(const std::vector<T>& items, ContentBuilder builder, float spacing = 4) {
    return std::make_shared<ForEachView<T>>(
        items,
        std::function<ViewPtr(const T&)>(std::move(builder)),
        spacing
    );
}

// ForEach builder with ID extractor (for future use with diffing)
template<typename T, typename IDExtractor, typename ContentBuilder>
inline ViewPtr ForEach(const std::vector<T>& items, IDExtractor idExtractor, ContentBuilder builder, float spacing = 4) {
    // For now, we ignore the ID extractor and just build the views
    // In the future, this could be used for efficient diffing/updates
    (void)idExtractor;
    return std::make_shared<ForEachView<T>>(
        items,
        std::function<ViewPtr(const T&)>(std::move(builder)),
        spacing
    );
}

} // namespace ClassicUI
