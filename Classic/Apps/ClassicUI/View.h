/*
 * View - Base class for all UI components
 *
 * Provides the foundation for the ClassicUI view hierarchy, including
 * layout via Yoga, hit testing, and control management.
 */

#pragma once

#include <Quickdraw.h>
#include <Windows.h>

#include <yoga/Yoga.h>

#include <cstring>
#include <functional>
#include <vector>
#include <string>
#include <memory>

namespace ClassicUI {

// Forward declarations
class View;
class ViewHost;

// Type aliases
using ViewPtr = std::shared_ptr<View>;
using ViewList = std::vector<ViewPtr>;
using ActionCallback = std::function<void()>;

// Current window management (for setNeedsRedraw to work correctly)
void setCurrentWindow(WindowPtr window);
WindowPtr getCurrentWindow();

// ============================================================================
// Resize Support - SwiftUI-style resizable edges
// ============================================================================

// Edge flags for resizable views
enum class ResizeEdge : unsigned char {
    None = 0,
    Leading = 1 << 0,
    Trailing = 1 << 1,
    Top = 1 << 2,
    Bottom = 1 << 3,
    Horizontal = Leading | Trailing,
    Vertical = Top | Bottom,
    All = Horizontal | Vertical
};

// Bitwise operators for ResizeEdge
inline ResizeEdge operator|(ResizeEdge a, ResizeEdge b) {
    return static_cast<ResizeEdge>(static_cast<unsigned char>(a) | static_cast<unsigned char>(b));
}
inline ResizeEdge operator&(ResizeEdge a, ResizeEdge b) {
    return static_cast<ResizeEdge>(static_cast<unsigned char>(a) & static_cast<unsigned char>(b));
}
inline bool hasEdge(ResizeEdge edges, ResizeEdge check) {
    return (static_cast<unsigned char>(edges) & static_cast<unsigned char>(check)) != 0;
}

// Configuration for resizable views
struct ResizeConfig {
    ResizeEdge edges = ResizeEdge::None;
    float minWidth = 50;
    float maxWidth = 10000;
    float minHeight = 50;
    float maxHeight = 10000;

    bool isResizable() const { return edges != ResizeEdge::None; }
    bool hasEdge(ResizeEdge edge) const { return ClassicUI::hasEdge(edges, edge); }
};

// ============================================================================
// View - Base class for all UI components
// ============================================================================

class View {
public:
    virtual ~View();

    // Yoga node for layout
    YGNodeRef yogaNode() const { return mYogaNode; }

    // ========================================================================
    // Layout and Drawing Phases
    // ========================================================================

    // Phase 1: Yoga calculates relative positions
    virtual void layout(float width, float height);

    // Phase 2: Convert Yoga positions to absolute screen coordinates
    // Called after layout(), walks tree to compute all absoluteFrame() values
    virtual void resolveFrames(Point origin);

    // Phase 3: Render using pre-computed absoluteFrame()
    // parentBounds is only used for clipping, not frame calculation
    virtual void draw(const Rect& parentBounds);

    // ========================================================================
    // Dirty Tracking (for selective redraw)
    // ========================================================================

    // Mark this view as needing redraw. Automatically invalidates the
    // view's screen region so QuickDraw will include it in the next
    // update event.
    void setNeedsRedraw();

    // Mark this view as needing layout recalculation
    void setNeedsLayout();

    // Check dirty state
    bool needsRedraw() const { return mNeedsRedraw; }
    bool needsLayout() const { return mNeedsLayout; }
    bool layoutChanged() const { return mLayoutChanged; }

    // Clear dirty flags (called after draw/layout)
    void clearNeedsRedraw() { mNeedsRedraw = false; }
    void clearNeedsLayout() { mNeedsLayout = false; }
    void clearLayoutChanged() { mLayoutChanged = false; }

    // Get previous frame (for erasing when layout changes)
    Rect previousFrame() const { return mPreviousFrame; }

    // ========================================================================
    // View Identity (for diffing across rebuilds)
    // ========================================================================

    // Structural identity: type + position in parent
    // Format: "TypeName:childIndex" or custom if set
    std::string viewId() const { return mViewId; }

    // Override structural identity (like SwiftUI's .id() modifier)
    // Only needed for dynamic lists where position isn't stable
    void setViewId(const std::string& id) { mViewId = id; mHasExplicitId = true; }
    bool hasExplicitId() const { return mHasExplicitId; }

    // ========================================================================
    // Event Handling
    // ========================================================================

    virtual bool handleClick(Point localPt);
    virtual void handleDrag(Point localPt);
    virtual void handleMouseUp(Point localPt);

    // ========================================================================
    // Control Management (for views that create Mac controls)
    // ========================================================================

    virtual void createControls(WindowPtr window, const Rect& bounds) {}
    virtual void destroyControls() {}
    virtual void updateControlBounds(const Rect& bounds) {}

    // ========================================================================
    // Scroll Support
    // ========================================================================

    // Called by parent ScrollView to set scroll offset
    virtual void setParentScrollOffset(int offset) {}
    // Tell the view to hide its own scrollbar (when wrapped in ScrollView)
    virtual void setShowsScrollbar(bool shows) {}
    // Return the natural content height for scrolling (default: use Yoga layout)
    virtual int scrollableContentHeight() const { return -1; }  // -1 means use Yoga

    // ========================================================================
    // Frame and Bounds
    // ========================================================================

    // Computed frame after layout (relative to parent)
    Rect frame() const;

    // Absolute frame (computed during resolveFrames phase)
    Rect absoluteFrame() const { return mAbsoluteFrame; }
    void setAbsoluteFrame(const Rect& r) { mAbsoluteFrame = r; }

    // ========================================================================
    // View Hierarchy
    // ========================================================================

    void setParent(View* parent) { mParent = parent; }
    View* parent() const { return mParent; }

    virtual const ViewList& children() const;
    virtual void addChild(ViewPtr child);

    // Child index in parent (for structural identity)
    int childIndex() const { return mChildIndex; }
    void setChildIndex(int index) { mChildIndex = index; }

    // ========================================================================
    // Modifiers
    // ========================================================================

    // Layout modifiers - these modify the view and return nullptr
    // Use the variable pattern: auto view = MakeText("Hi"); view->frame(100, 50);
    // These behave like SwiftUI's .frame() - they set fixed dimensions
    ViewPtr frame(float width, float height);
    ViewPtr width(float w);
    ViewPtr height(float h);
    ViewPtr padding(float all);
    ViewPtr padding(float vertical, float horizontal);
    ViewPtr flexGrow(float value);
    ViewPtr justifyContent(YGJustify justify);
    ViewPtr alignItems(YGAlign align);

    // Resize modifier - marks this view as resizable on specified edges
    ViewPtr resizable(ResizeEdge edges, float minSize = 50, float maxSize = 10000);
    ViewPtr resizable(ResizeEdge edges, float minWidth, float maxWidth, float minHeight, float maxHeight);

    // Resize configuration access
    const ResizeConfig& resizeConfig() const { return mResizeConfig; }
    bool isResizable() const { return mResizeConfig.isResizable(); }

    // Click handler - allows any view to respond to clicks
    View& onClick(ActionCallback callback) { mOnClick = std::move(callback); return *this; }

    // Background color (simple solid color for now)
    View& backgroundColor(unsigned long color) { mBackgroundColor = color; mHasBackground = true; return *this; }

    // ========================================================================
    // Resource Binding (for connecting resource-loaded views to TCA state)
    // ========================================================================

    const std::string& bindingId() const { return mBindingId; }
    const std::string& actionId() const { return mActionId; }
    void setBindingId(const std::string& id) { mBindingId = id; }
    void setActionId(const std::string& id) { mActionId = id; }

    // ========================================================================
    // Type Information (for structural identity)
    // ========================================================================

    // Returns the view's type name for identity purposes
    virtual const char* viewTypeName() const { return "View"; }

    // Generate structural identity from type + position
    // Called automatically when view is added to parent
    void updateStructuralIdentity();

protected:
    View();

    YGNodeRef mYogaNode;
    View* mParent = nullptr;
    Rect mAbsoluteFrame = {0, 0, 0, 0};
    Rect mPreviousFrame = {0, 0, 0, 0};  // For erasing when layout changes
    ResizeConfig mResizeConfig;

    // Dirty tracking
    bool mNeedsRedraw = true;   // Start dirty so initial draw happens
    bool mNeedsLayout = true;
    bool mLayoutChanged = false;  // Set by resolveFrames when Yoga reports new layout

    // Identity
    std::string mViewId;
    bool mHasExplicitId = false;
    int mChildIndex = 0;

    // Resource binding IDs
    std::string mBindingId;
    std::string mActionId;

    // Click handler
    ActionCallback mOnClick;

    // Background
    unsigned long mBackgroundColor = 0xFFFFFF;
    bool mHasBackground = false;

    // Empty children list for leaf views
    static ViewList sEmptyChildren;
};

// ============================================================================
// Container Views - VStackView, HStackView
// ============================================================================

class ContainerView : public View {
public:
    ContainerView(ViewList children);
    ~ContainerView() override;

    const ViewList& children() const override { return mChildren; }
    void addChild(ViewPtr child) override;

    void resolveFrames(Point origin) override;
    void draw(const Rect& parentBounds) override;
    bool handleClick(Point localPt) override;
    void handleDrag(Point localPt) override;
    void handleMouseUp(Point localPt) override;

    void createControls(WindowPtr window, const Rect& bounds) override;
    void destroyControls() override;
    void updateControlBounds(const Rect& bounds) override;

    const char* viewTypeName() const override { return "Container"; }

protected:
    ViewList mChildren;

    void setupChildYogaNodes();
    Rect childAbsoluteFrame(View* child, const Rect& myBounds);
};

class VStackView : public ContainerView {
public:
    VStackView(ViewList children, float spacing = 0);
    const char* viewTypeName() const override { return "VStack"; }
};

class HStackView : public ContainerView {
public:
    HStackView(ViewList children, float spacing = 0);
    const char* viewTypeName() const override { return "HStack"; }
};

// ============================================================================
// SpacerView - Flexible space
// ============================================================================

class SpacerView : public View {
public:
    SpacerView();
    void draw(const Rect& parentBounds) override;
    const char* viewTypeName() const override { return "Spacer"; }
};

// ============================================================================
// Factory Functions - SwiftUI-style API
// ============================================================================

inline ViewPtr VStack(ViewList children, float spacing = 0) {
    return std::make_shared<VStackView>(std::move(children), spacing);
}

inline ViewPtr HStack(ViewList children, float spacing = 0) {
    return std::make_shared<HStackView>(std::move(children), spacing);
}

inline ViewPtr Spacer() {
    return std::make_shared<SpacerView>();
}

inline ViewPtr FixedSpacer(float size) {
    auto spacer = std::make_shared<SpacerView>();
    spacer->frame(0, size);
    return spacer;
}

// ============================================================================
// RTTI-free downcast using viewTypeName()
// ============================================================================

template<typename T>
T* viewAs(View* v, const char* name) {
    return (v && std::strcmp(v->viewTypeName(), name) == 0)
        ? static_cast<T*>(v) : nullptr;
}

} // namespace ClassicUI
