/*
 * OutlineView.h - Hierarchical list view with disclosure triangles
 *
 * Inspired by SwiftUI's OutlineGroup and DisclosureGroup APIs.
 * Uses Yoga for layout.
 *
 * Components:
 *   - DisclosureGroup: Single expandable section with triangle
 *   - OutlineView: Full hierarchical list for recursive data
 *
 * Example usage:
 *
 *   // DisclosureGroup - simple expand/collapse
 *   auto group = MakeDisclosureGroup("Details", MakeVStack({
 *       MakeText("Line 1"),
 *       MakeText("Line 2")
 *   }));
 *
 *   // OutlineView - hierarchical data
 *   std::vector<OutlineItem> items = {
 *       {"film1", "A New Hope", nullptr},
 *       {"film2", "Empire Strikes Back", &characters}
 *   };
 *   auto outline = MakeOutlineView(items)
 *       ->onSelection([](const std::string& id) { ... });
 */

#pragma once

#include "View.h"
#include <functional>
#include <vector>
#include <string>
#include <memory>

namespace ClassicUI {

// ============================================================================
// DisclosureGroup - Single expandable section
// ============================================================================

class DisclosureGroupView : public ContainerView {
public:
    using ExpandCallback = std::function<void(bool expanded)>;

    DisclosureGroupView(const std::string& label, ViewPtr content, bool initiallyExpanded = false);
    ~DisclosureGroupView() override = default;

    // State
    bool isExpanded() const { return mExpanded; }
    void setExpanded(bool expanded);
    void toggle() { setExpanded(!mExpanded); }

    // Configuration
    DisclosureGroupView& onExpandChange(ExpandCallback callback);
    DisclosureGroupView& indentContent(bool indent);  // Indent content under triangle

    // View overrides
    void draw(const Rect& parentBounds) override;
    bool handleClick(Point localPt) override;

    const char* viewTypeName() const override { return "DisclosureGroup"; }

private:
    std::string mLabel;
    ViewPtr mContent;
    ViewPtr mLabelView;      // Text view for label
    bool mExpanded;
    bool mIndentContent = true;
    ExpandCallback mOnExpandChange;
    Rect mTriangleRect;      // Hit area for disclosure triangle

    void updateLayout();
    void drawDisclosureTriangle(int x, int y, bool expanded, bool highlighted);

    static constexpr int kTriangleSize = 12;
    static constexpr int kTrianglePadding = 4;
    static constexpr int kIndentWidth = 16;
};

// Factory
inline std::shared_ptr<DisclosureGroupView> DisclosureGroup(
    const std::string& label,
    ViewPtr content,
    bool initiallyExpanded = false)
{
    return std::make_shared<DisclosureGroupView>(label, content, initiallyExpanded);
}

// ============================================================================
// OutlineItem - Data structure for OutlineView
// ============================================================================

struct OutlineItem {
    std::string id;
    std::string label;
    std::vector<OutlineItem> children;  // Empty = leaf node

    OutlineItem() = default;
    OutlineItem(const std::string& id_, const std::string& label_)
        : id(id_), label(label_) {}
    OutlineItem(const std::string& id_, const std::string& label_,
                std::vector<OutlineItem> children_)
        : id(id_), label(label_), children(std::move(children_)) {}

    bool hasChildren() const { return !children.empty(); }
};

// ============================================================================
// OutlineView - Hierarchical list with disclosure triangles
// ============================================================================

class OutlineViewImpl : public ContainerView {
public:
    using SelectionCallback = std::function<void(const std::string& id)>;
    using ExpandToggleCallback = std::function<void(const std::string& id)>;

    OutlineViewImpl();
    ~OutlineViewImpl() override = default;

    // Set data
    void setItems(const std::vector<OutlineItem>& items);

    // Selection
    std::string selectedId() const { return mSelectedId; }
    void setSelectedId(const std::string& id);
    OutlineViewImpl& onSelection(SelectionCallback callback);

    // Expand/collapse
    void expandItem(const std::string& id);
    void collapseItem(const std::string& id);
    void expandAll();
    void collapseAll();
    bool isExpanded(const std::string& id) const;

    // External state management - set expanded IDs from external source (e.g. TCA store)
    void setExpandedIds(const std::vector<std::string>& ids);

    // Callback for when expand state is toggled (use this to sync with external state)
    OutlineViewImpl& onExpandToggle(ExpandToggleCallback callback);

    // Configuration
    OutlineViewImpl& rowHeight(int height);
    OutlineViewImpl& indentWidth(int width);
    OutlineViewImpl& showsSelection(bool show);
    OutlineViewImpl& font(short fontID, short size);

    // View overrides
    void draw(const Rect& parentBounds) override;
    bool handleClick(Point localPt) override;
    void setParentScrollOffset(int offset) override;
    void setShowsScrollbar(bool shows) override;
    int scrollableContentHeight() const override;
    const char* viewTypeName() const override { return "OutlineView"; }

private:
    // Internal representation of a visible row
    struct VisibleRow {
        std::string id;
        std::string label;
        int depth;
        bool hasChildren;
        bool isExpanded;
        const OutlineItem* item;  // Reference to original item
    };

    std::vector<OutlineItem> mItems;
    std::vector<VisibleRow> mVisibleRows;
    std::vector<std::string> mExpandedIds;
    std::string mSelectedId;
    SelectionCallback mOnSelection;
    ExpandToggleCallback mOnExpandToggle;

    int mRowHeight = 18;
    int mIndentWidth = 16;
    bool mShowsSelection = true;
    short mFontID = 0;       // systemFont
    short mFontSize = 12;
    int mScrollOffset = 0;
    int mPressedRowIndex = -1;
    bool mShowsScrollbar = true;

    static constexpr int kScrollbarWidth = 16;

    void rebuildVisibleRows();
    void addVisibleRows(const std::vector<OutlineItem>& items, int depth);
    void drawRow(const VisibleRow& row, const Rect& rowRect, bool selected, bool pressed);
    void drawDisclosureTriangle(int x, int y, bool expanded, bool highlighted);
    void drawScrollbar(const Rect& scrollRect, int contentHeight, int visibleHeight);
    bool handleScrollbarClick(Point localPt, const Rect& bounds);
    int rowIndexAtPoint(Point pt, const Rect& bounds) const;
    Rect triangleRectForRow(int rowIndex, const Rect& bounds) const;

    static constexpr int kTriangleSize = 12;
    static constexpr int kTrianglePadding = 2;
};

// Factory functions
inline std::shared_ptr<OutlineViewImpl> OutlineView() {
    return std::make_shared<OutlineViewImpl>();
}

inline std::shared_ptr<OutlineViewImpl> OutlineView(const std::vector<OutlineItem>& items) {
    auto view = std::make_shared<OutlineViewImpl>();
    view->setItems(items);
    return view;
}

} // namespace ClassicUI
