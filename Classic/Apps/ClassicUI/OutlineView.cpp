/*
 * OutlineView.cpp - Implementation of hierarchical list views
 */

#include "OutlineView.h"
#include "DisclosureTriangle.h"
#include "Text.h"
#include <yoga/Yoga.h>
#include <Quickdraw.h>
#include "Logging.h"

namespace ClassicUI {

// ============================================================================
// DisclosureGroup Implementation
// ============================================================================

DisclosureGroupView::DisclosureGroupView(const std::string& label, ViewPtr content, bool initiallyExpanded)
    : ContainerView({})
    , mLabel(label)
    , mContent(content)
    , mExpanded(initiallyExpanded)
{
    YGNodeStyleSetFlexDirection(mYogaNode, YGFlexDirectionColumn);
    YGNodeStyleSetAlignItems(mYogaNode, YGAlignStretch);
    mLabelView = Text(label);
    updateLayout();
}

void DisclosureGroupView::setExpanded(bool expanded) {
    if (mExpanded != expanded) {
        mExpanded = expanded;
        updateLayout();
        if (mOnExpandChange) {
            mOnExpandChange(mExpanded);
        }
    }
}

DisclosureGroupView& DisclosureGroupView::onExpandChange(ExpandCallback callback) {
    mOnExpandChange = std::move(callback);
    return *this;
}

DisclosureGroupView& DisclosureGroupView::indentContent(bool indent) {
    mIndentContent = indent;
    updateLayout();
    return *this;
}

void DisclosureGroupView::updateLayout() {
    mChildren.clear();
    while (YGNodeGetChildCount(mYogaNode) > 0) {
        YGNodeRemoveChild(mYogaNode, YGNodeGetChild(mYogaNode, 0));
    }

    auto headerRow = HStack({mLabelView}, 0);
    YGNodeStyleSetPadding(headerRow->yogaNode(), YGEdgeLeft, kTriangleSize + kTrianglePadding * 2);
    YGNodeStyleSetHeight(headerRow->yogaNode(), 20);

    mChildren.push_back(headerRow);
    headerRow->setParent(this);
    YGNodeInsertChild(mYogaNode, headerRow->yogaNode(), 0);

    if (mExpanded && mContent) {
        if (mIndentContent) {
            YGNodeStyleSetPadding(mContent->yogaNode(), YGEdgeLeft, kIndentWidth);
        }
        mChildren.push_back(mContent);
        mContent->setParent(this);
        YGNodeInsertChild(mYogaNode, mContent->yogaNode(), 1);
    }
}

void DisclosureGroupView::draw(const Rect& parentBounds) {
    Rect bounds = absoluteFrame();
    int triangleX = bounds.left + kTrianglePadding;
    int triangleY = bounds.top + 4;

    mTriangleRect.left = triangleX;
    mTriangleRect.top = triangleY;
    mTriangleRect.right = triangleX + kTriangleSize;
    mTriangleRect.bottom = triangleY + kTriangleSize;

    drawDisclosureTriangle(triangleX, triangleY, mExpanded, false);
    ContainerView::draw(parentBounds);

    clearNeedsRedraw();
}

void DisclosureGroupView::drawDisclosureTriangle(int x, int y, bool expanded, bool highlighted) {
    TriangleState state;
    if (highlighted) {
        state = expanded ? kTriPressedDown : kTriPressedRight;
    } else {
        state = expanded ? kTriEnabledDown : kTriEnabledRight;
    }
    drawGADisclosureTriangle(x, y, state);
}

bool DisclosureGroupView::handleClick(Point localPt) {
    if (localPt.h >= mTriangleRect.left && localPt.h < mTriangleRect.right &&
        localPt.v >= mTriangleRect.top && localPt.v < mTriangleRect.bottom) {
        toggle();
        return true;
    }
    return ContainerView::handleClick(localPt);
}

// ============================================================================
// OutlineView Implementation
// ============================================================================

OutlineViewImpl::OutlineViewImpl()
    : ContainerView({})
{
    YGNodeStyleSetFlexDirection(mYogaNode, YGFlexDirectionColumn);
    YGNodeStyleSetFlexGrow(mYogaNode, 1);
}

void OutlineViewImpl::setItems(const std::vector<OutlineItem>& items) {
    mItems = items;
    rebuildVisibleRows();
}

void OutlineViewImpl::setSelectedId(const std::string& id) {
    if (mSelectedId != id) {
        mSelectedId = id;
    }
}

OutlineViewImpl& OutlineViewImpl::onSelection(SelectionCallback callback) {
    mOnSelection = std::move(callback);
    return *this;
}

OutlineViewImpl& OutlineViewImpl::onExpandToggle(ExpandToggleCallback callback) {
    mOnExpandToggle = std::move(callback);
    return *this;
}

void OutlineViewImpl::setExpandedIds(const std::vector<std::string>& ids) {
    LOG("OutlineViewImpl::setExpandedIds");
    char buf[64];
    sprintf(buf, "  count: %d", (int)ids.size());
    LOG(buf);
    mExpandedIds = ids;
    rebuildVisibleRows();
}

void OutlineViewImpl::expandItem(const std::string& id) {
    LOG("OutlineViewImpl::expandItem");
    for (const auto& eid : mExpandedIds) {
        if (eid == id) {
            LOG("  already expanded");
            return;
        }
    }
    LOG("  adding to expanded");
    mExpandedIds.push_back(id);
    rebuildVisibleRows();
    // Invalidate to trigger redraw
    Rect bounds = absoluteFrame();
    InvalRect(&bounds);
}

void OutlineViewImpl::collapseItem(const std::string& id) {
    for (auto it = mExpandedIds.begin(); it != mExpandedIds.end(); ++it) {
        if (*it == id) {
            mExpandedIds.erase(it);
            rebuildVisibleRows();
            // Invalidate to trigger redraw
            Rect bounds = absoluteFrame();
            InvalRect(&bounds);
            return;
        }
    }
}

void OutlineViewImpl::expandAll() {
}

void OutlineViewImpl::collapseAll() {
    mExpandedIds.clear();
    rebuildVisibleRows();
}

bool OutlineViewImpl::isExpanded(const std::string& id) const {
    for (const auto& eid : mExpandedIds) {
        if (eid == id) return true;
    }
    // Debug: log when we have expanded IDs but no match
    if (!mExpandedIds.empty() && !id.empty()) {
        char buf[80];
        sprintf(buf, "  isExpanded miss: id[0]='%c' len=%d, exp[0]='%c' len=%d",
                id[0], (int)id.length(),
                mExpandedIds[0][0], (int)mExpandedIds[0].length());
        LOG(buf);
    }
    return false;
}

OutlineViewImpl& OutlineViewImpl::rowHeight(int height) {
    mRowHeight = height;
    return *this;
}

OutlineViewImpl& OutlineViewImpl::indentWidth(int width) {
    mIndentWidth = width;
    return *this;
}

OutlineViewImpl& OutlineViewImpl::showsSelection(bool show) {
    mShowsSelection = show;
    return *this;
}

OutlineViewImpl& OutlineViewImpl::font(short fontID, short size) {
    mFontID = fontID;
    mFontSize = size;
    return *this;
}

void OutlineViewImpl::rebuildVisibleRows() {
    mVisibleRows.clear();
    addVisibleRows(mItems, 0);

    // Set Yoga height based on number of visible rows
    int totalHeight = static_cast<int>(mVisibleRows.size()) * mRowHeight;
    YGNodeStyleSetHeight(mYogaNode, totalHeight);
}

void OutlineViewImpl::addVisibleRows(const std::vector<OutlineItem>& items, int depth) {
    for (const auto& item : items) {
        VisibleRow row;
        row.id = item.id;
        row.label = item.label;
        row.depth = depth;
        row.hasChildren = item.hasChildren();
        row.isExpanded = isExpanded(item.id);
        row.item = &item;

        if (row.hasChildren) {
            char buf[64];
            sprintf(buf, "  row hasChildren expanded=%d", row.isExpanded ? 1 : 0);
            LOG(buf);
        }

        mVisibleRows.push_back(row);

        if (row.hasChildren && row.isExpanded) {
            LOG("  -> adding children");
            addVisibleRows(item.children, depth + 1);
        }
    }
}

void OutlineViewImpl::draw(const Rect& parentBounds) {
    // Use pre-computed absolute frame from resolveFrames()
    Rect bounds = absoluteFrame();

    EraseRect(&bounds);

    // Only draw border when managing our own scrollbar
    if (mShowsScrollbar) {
        PenNormal();
        FrameRect(&bounds);
    }

    // Calculate content height and check if scrollbar needed
    int contentHeight = static_cast<int>(mVisibleRows.size()) * mRowHeight;
    int visibleHeight = bounds.bottom - bounds.top - 2;
    bool needsScrollbar = mShowsScrollbar && (contentHeight > visibleHeight);

    Rect contentBounds = bounds;
    // Only inset for border when managing our own scrollbar
    if (mShowsScrollbar) {
        InsetRect(&contentBounds, 1, 1);
        // Reserve space for scrollbar
        if (needsScrollbar) {
            contentBounds.right -= kScrollbarWidth;
        }
    }

    // Clamp scroll offset (only when managing our own scrollbar)
    if (mShowsScrollbar) {
        int maxScroll = contentHeight - visibleHeight;
        if (maxScroll < 0) maxScroll = 0;
        if (mScrollOffset < 0) mScrollOffset = 0;
        if (mScrollOffset > maxScroll) mScrollOffset = maxScroll;
    }

    // Set up clipping for content area
    RgnHandle oldClip = NewRgn();
    GetClip(oldClip);
    RgnHandle contentClip = NewRgn();
    RectRgn(contentClip, &contentBounds);
    SetClip(contentClip);

    int y = contentBounds.top - mScrollOffset;
    for (size_t i = 0; i < mVisibleRows.size(); i++) {
        if (y + mRowHeight > contentBounds.top && y < contentBounds.bottom) {
            Rect rowRect = {
                static_cast<short>(y),
                contentBounds.left,
                static_cast<short>(y + mRowHeight),
                contentBounds.right
            };

            bool isSelected = (mVisibleRows[i].id == mSelectedId);
            bool isPressed = (static_cast<int>(i) == mPressedRowIndex);
            drawRow(mVisibleRows[i], rowRect, isSelected, isPressed);
        }
        y += mRowHeight;
    }

    // Restore clipping
    SetClip(oldClip);
    DisposeRgn(contentClip);
    DisposeRgn(oldClip);

    // Draw scrollbar if needed
    if (needsScrollbar) {
        Rect scrollRect = bounds;
        scrollRect.left = bounds.right - kScrollbarWidth - 1;
        InsetRect(&scrollRect, 1, 1);
        drawScrollbar(scrollRect, contentHeight, visibleHeight);
    }

    clearNeedsRedraw();
}

void OutlineViewImpl::drawRow(const VisibleRow& row, const Rect& rowRect, bool selected, bool pressed) {
    if (selected && mShowsSelection) {
        PaintRect(&rowRect);
    }

    int x = rowRect.left + kTrianglePadding + (row.depth * mIndentWidth);
    int y = rowRect.top;

    if (row.hasChildren) {
        int triangleY = y + (mRowHeight - kTriangleSize) / 2;
        drawDisclosureTriangle(x, triangleY, row.isExpanded, pressed);
    }

    x += kTriangleSize + kTrianglePadding;

    TextFont(mFontID);
    TextSize(mFontSize);
    TextFace(normal);

    if (selected && mShowsSelection) {
        ForeColor(whiteColor);
    }

    unsigned char pstr[256];
    int len = row.label.length();
    if (len > 255) len = 255;
    pstr[0] = len;
    for (int i = 0; i < len; i++) {
        pstr[i + 1] = row.label[i];
    }

    int textY = y + (mRowHeight + 10) / 2;
    MoveTo(x, textY);
    DrawString(pstr);

    if (selected && mShowsSelection) {
        ForeColor(blackColor);
    }
}

void OutlineViewImpl::drawDisclosureTriangle(int x, int y, bool expanded, bool highlighted) {
    TriangleState state;
    if (highlighted) {
        state = expanded ? kTriPressedDown : kTriPressedRight;
    } else {
        state = expanded ? kTriEnabledDown : kTriEnabledRight;
    }
    drawGADisclosureTriangle(x, y, state);
}

int OutlineViewImpl::rowIndexAtPoint(Point pt, const Rect& bounds) const {
    return -1;
}

bool OutlineViewImpl::handleScrollbarClick(Point localPt, const Rect& bounds) {
    Rect scrollRect = bounds;
    scrollRect.left = bounds.right - kScrollbarWidth - 1;
    InsetRect(&scrollRect, 1, 1);

    // Check if click is in scrollbar area
    if (localPt.h < scrollRect.left) {
        return false;
    }

    int contentHeight = static_cast<int>(mVisibleRows.size()) * mRowHeight;
    int visibleHeight = bounds.bottom - bounds.top - 2;
    int maxScroll = contentHeight - visibleHeight;
    if (maxScroll < 0) maxScroll = 0;

    // Up arrow
    Rect upArrow = scrollRect;
    upArrow.bottom = upArrow.top + kScrollbarWidth;
    if (PtInRect(localPt, &upArrow)) {
        mScrollOffset -= mRowHeight * 2;
        if (mScrollOffset < 0) mScrollOffset = 0;
        InvalRect(&bounds);
        return true;
    }

    // Down arrow
    Rect downArrow = scrollRect;
    downArrow.top = downArrow.bottom - kScrollbarWidth;
    if (PtInRect(localPt, &downArrow)) {
        mScrollOffset += mRowHeight * 2;
        if (mScrollOffset > maxScroll) mScrollOffset = maxScroll;
        InvalRect(&bounds);
        return true;
    }

    // Track area (page up/down)
    Rect track = scrollRect;
    track.top += kScrollbarWidth;
    track.bottom -= kScrollbarWidth;

    int trackHeight = track.bottom - track.top;
    int thumbHeight = (visibleHeight * trackHeight) / contentHeight;
    if (thumbHeight < 20) thumbHeight = 20;

    int thumbTop = track.top;
    if (maxScroll > 0) {
        thumbTop = track.top + (mScrollOffset * (trackHeight - thumbHeight)) / maxScroll;
    }

    if (localPt.v < thumbTop) {
        // Page up
        mScrollOffset -= visibleHeight - mRowHeight;
        if (mScrollOffset < 0) mScrollOffset = 0;
        InvalRect(&bounds);
        return true;
    } else if (localPt.v >= thumbTop + thumbHeight) {
        // Page down
        mScrollOffset += visibleHeight - mRowHeight;
        if (mScrollOffset > maxScroll) mScrollOffset = maxScroll;
        InvalRect(&bounds);
        return true;
    }

    // Thumb (for now just return true, no drag)
    return true;
}

void OutlineViewImpl::drawScrollbar(const Rect& scrollRect, int contentHeight, int visibleHeight) {
    // Draw scrollbar background
    Pattern ltGray;
    GetIndPattern(&ltGray, sysPatListID, 4);
    FillRect(&scrollRect, &ltGray);

    // Draw border
    PenNormal();
    FrameRect(&scrollRect);

    // Draw up arrow
    Rect upArrow = scrollRect;
    upArrow.bottom = upArrow.top + kScrollbarWidth;
    EraseRect(&upArrow);
    FrameRect(&upArrow);
    // Draw arrow triangle
    int midX = (upArrow.left + upArrow.right) / 2;
    int midY = (upArrow.top + upArrow.bottom) / 2;
    MoveTo(midX, midY - 3);
    LineTo(midX - 4, midY + 2);
    LineTo(midX + 4, midY + 2);
    LineTo(midX, midY - 3);

    // Draw down arrow
    Rect downArrow = scrollRect;
    downArrow.top = downArrow.bottom - kScrollbarWidth;
    EraseRect(&downArrow);
    FrameRect(&downArrow);
    // Draw arrow triangle
    midX = (downArrow.left + downArrow.right) / 2;
    midY = (downArrow.top + downArrow.bottom) / 2;
    MoveTo(midX, midY + 3);
    LineTo(midX - 4, midY - 2);
    LineTo(midX + 4, midY - 2);
    LineTo(midX, midY + 3);

    // Draw track
    Rect track = scrollRect;
    track.top += kScrollbarWidth;
    track.bottom -= kScrollbarWidth;
    EraseRect(&track);
    FrameRect(&track);

    // Calculate and draw thumb
    int trackHeight = track.bottom - track.top;
    int thumbHeight = (visibleHeight * trackHeight) / contentHeight;
    if (thumbHeight < 20) thumbHeight = 20;
    if (thumbHeight > trackHeight) thumbHeight = trackHeight;

    int maxScroll = contentHeight - visibleHeight;
    int thumbTop = track.top;
    if (maxScroll > 0) {
        thumbTop = track.top + (mScrollOffset * (trackHeight - thumbHeight)) / maxScroll;
    }

    Rect thumb = track;
    thumb.top = thumbTop;
    thumb.bottom = thumbTop + thumbHeight;
    EraseRect(&thumb);
    FrameRect(&thumb);

    // Draw thumb grip lines
    int gripY = (thumb.top + thumb.bottom) / 2;
    int gripX = (thumb.left + thumb.right) / 2;
    MoveTo(gripX - 3, gripY - 2);
    LineTo(gripX + 3, gripY - 2);
    MoveTo(gripX - 3, gripY);
    LineTo(gripX + 3, gripY);
    MoveTo(gripX - 3, gripY + 2);
    LineTo(gripX + 3, gripY + 2);
}

Rect OutlineViewImpl::triangleRectForRow(int rowIndex, const Rect& bounds) const {
    return {0, 0, 0, 0};
}

bool OutlineViewImpl::handleClick(Point localPt) {
    LOG("OutlineViewImpl::handleClick");
    Rect bounds = absoluteFrame();

    if (!PtInRect(localPt, &bounds)) {
        LOG("click outside bounds");
        return false;
    }

    // Check for scrollbar click first
    int contentHeight = static_cast<int>(mVisibleRows.size()) * mRowHeight;
    int visibleHeight = bounds.bottom - bounds.top - 2;
    bool needsScrollbar = mShowsScrollbar && (contentHeight > visibleHeight);

    if (needsScrollbar && handleScrollbarClick(localPt, bounds)) {
        return true;
    }

    // Convert to view-relative coordinates
    int relX = localPt.h - bounds.left - 1;
    int relY = localPt.v - bounds.top - 1 + mScrollOffset;

    int clickedRow = relY / mRowHeight;

    char buf[64];
    sprintf(buf, "  relX=%d relY=%d row=%d", relX, relY, clickedRow);
    LOG(buf);

    if (clickedRow < 0 || clickedRow >= static_cast<int>(mVisibleRows.size())) {
        LOG("invalid row");
        return false;
    }

    const VisibleRow& row = mVisibleRows[clickedRow];

    // Check if click is in triangle area (generous hit area)
    int triangleX = kTrianglePadding + (row.depth * mIndentWidth);
    int triangleEndX = triangleX + kTriangleSize + kTrianglePadding + 20;  // Extra wide hit area

    sprintf(buf, "  hasChildren=%d triangleEndX=%d", row.hasChildren ? 1 : 0, triangleEndX);
    LOG(buf);

    if (row.hasChildren && relX < triangleEndX) {
        LOG("triangle click - toggling expand");
        // Toggle expand/collapse locally for immediate feedback
        if (row.isExpanded) {
            collapseItem(row.id);
        } else {
            expandItem(row.id);
        }
        // Notify external state manager (e.g. TCA store)
        if (mOnExpandToggle) {
            mOnExpandToggle(row.id);
        }
        // Don't call onSelection - just return true
        return true;
    }

    LOG("selecting row");
    // Select the row
    mSelectedId = row.id;
    if (mOnSelection) {
        mOnSelection(row.id);
    }
    return true;
}

void OutlineViewImpl::setParentScrollOffset(int offset) {
    mScrollOffset = offset;
}

void OutlineViewImpl::setShowsScrollbar(bool shows) {
    mShowsScrollbar = shows;
}

int OutlineViewImpl::scrollableContentHeight() const {
    return static_cast<int>(mVisibleRows.size()) * mRowHeight;
}

} // namespace ClassicUI
