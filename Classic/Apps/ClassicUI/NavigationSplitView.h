/*
 * NavigationSplitView.h - Desktop-style sidebar + content layout
 *
 * A SwiftUI NavigationSplitView-inspired container for Classic Mac OS.
 * State-driven: selection changes cause the detail view to update automatically.
 *
 * Example usage:
 *
 *   auto sidebar = MakeListView()
 *       ->setItems({"Item 1", "Item 2", "Item 3"})
 *       ->onSelection([&store](int idx, const std::string& item) {
 *           store.send(SelectItem{item});
 *       });
 *
 *   auto detail = MakeText("Select an item");
 *
 *   auto splitView = MakeNavigationSplitView(sidebar, detail, 150);
 */

#pragma once

#include "ClassicUI.h"

namespace ClassicUI {

// ============================================================================
// NavigationSplitView - Sidebar + Detail layout
// ============================================================================

class NavigationSplitView : public ContainerView {
public:
    // Create with sidebar width (default 200px)
    NavigationSplitView(float sidebarWidth = 200);

    // Set the sidebar content (typically a list)
    void setSidebar(ViewPtr sidebar);

    // Set the detail content (what shows when something is selected)
    void setDetail(ViewPtr detail);

    // Set placeholder when nothing is selected
    void setPlaceholder(ViewPtr placeholder);

    // Show detail or placeholder based on selection
    void showDetail(bool hasSelection);

    // Override draw to add visual divider
    void draw(const Rect& parentBounds) override;

    // Override click handling
    bool handleClick(Point localPt) override;

    // Get/set sidebar width
    float sidebarWidth() const { return mSidebarWidth; }

    // Divider configuration
    NavigationSplitView& dividerWidth(int width);
    int dividerWidth() const { return mDividerWidth; }

    // Get sidebar and detail for external access
    ViewPtr sidebar() const { return mSidebar; }
    ViewPtr detail() const { return mDetail; }

private:
    float mSidebarWidth;
    int mDividerWidth = 1;  // Default 1px divider
    ViewPtr mSidebar;
    ViewPtr mDetail;
    ViewPtr mPlaceholder;
    bool mShowingDetail = false;

    // Resize drag state
    bool mIsDraggingDivider = false;
    int mDragStartX = 0;
    float mDragStartWidth = 0;

    static constexpr int kDividerHitWidth = 6;  // Pixels on each side of divider for hit testing

    void updateLayout();
    bool isNearDivider(Point pt) const;
    bool sidebarIsResizable() const;
    void handleDividerDrag(Point pt);
};

// ============================================================================
// Factory functions
// ============================================================================

// Create a NavigationSplitView with sidebar and detail
inline ViewPtr MakeNavigationSplitView(
    ViewPtr sidebar,
    ViewPtr detail,
    float sidebarWidth = 200)
{
    auto view = std::make_shared<NavigationSplitView>(sidebarWidth);
    view->setSidebar(sidebar);
    view->setDetail(detail);
    return view;
}

// Create a NavigationSplitView with sidebar, detail, and placeholder
inline ViewPtr MakeNavigationSplitView(
    ViewPtr sidebar,
    ViewPtr detail,
    ViewPtr placeholder,
    float sidebarWidth = 200)
{
    auto view = std::make_shared<NavigationSplitView>(sidebarWidth);
    view->setSidebar(sidebar);
    view->setDetail(detail);
    view->setPlaceholder(placeholder);
    return view;
}

// ============================================================================
// DetailStack - For drilling down within the detail pane
// ============================================================================
// Shows the topmost view with back navigation when there are multiple views

class DetailStack : public ContainerView {
public:
    DetailStack();

    // Set the stack of views to display (shows the last one)
    // Each pair is (title, view) for breadcrumb display
    void setStack(std::vector<std::pair<std::string, ViewPtr>> views);

    // Set back button callback
    void setOnBack(std::function<void()> callback) { mOnBack = callback; }

    void draw(const Rect& parentBounds) override;
    bool handleClick(Point localPt) override;

private:
    std::vector<std::pair<std::string, ViewPtr>> mViewStack;
    std::function<void()> mOnBack;
    Rect mBackButtonRect;
};

// Factory function
inline std::shared_ptr<DetailStack> MakeDetailStack() {
    return std::make_shared<DetailStack>();
}

} // namespace ClassicUI
