/*
 * NavigationSplitView.cpp - Implementation of sidebar + content layout
 */

#include "NavigationSplitView.h"
#include <yoga/Yoga.h>
#include <Quickdraw.h>
#include <Events.h>

namespace ClassicUI {

// ============================================================================
// NavigationSplitView
// ============================================================================

NavigationSplitView::NavigationSplitView(float sidebarWidth)
    : ContainerView({})
    , mSidebarWidth(sidebarWidth)
{
    // Configure as horizontal layout
    YGNodeStyleSetFlexDirection(mYogaNode, YGFlexDirectionRow);
    YGNodeStyleSetFlexGrow(mYogaNode, 1);
    YGNodeStyleSetFlexShrink(mYogaNode, 1);
}

void NavigationSplitView::setSidebar(ViewPtr sidebar) {
    // Remove old sidebar from children
    if (mSidebar) {
        auto it = std::find(mChildren.begin(), mChildren.end(), mSidebar);
        if (it != mChildren.end()) {
            YGNodeRemoveChild(mYogaNode, mSidebar->yogaNode());
            mChildren.erase(it);
        }
    }

    mSidebar = sidebar;
    if (mSidebar) {
        // Configure sidebar with fixed width - override any flex-grow from child view
        YGNodeStyleSetWidth(mSidebar->yogaNode(), mSidebarWidth);
        YGNodeStyleSetFlexGrow(mSidebar->yogaNode(), 0);   // Don't grow beyond fixed width
        YGNodeStyleSetFlexShrink(mSidebar->yogaNode(), 0); // Don't shrink

        // Insert at beginning
        mChildren.insert(mChildren.begin(), mSidebar);
        mSidebar->setParent(this);
        YGNodeInsertChild(mYogaNode, mSidebar->yogaNode(), 0);
    }
}

void NavigationSplitView::setDetail(ViewPtr detail) {
    // Remove old detail from children
    if (mDetail) {
        auto it = std::find(mChildren.begin(), mChildren.end(), mDetail);
        if (it != mChildren.end()) {
            YGNodeRemoveChild(mYogaNode, mDetail->yogaNode());
            mChildren.erase(it);
        }
    }

    mDetail = detail;
    updateLayout();
}

void NavigationSplitView::setPlaceholder(ViewPtr placeholder) {
    mPlaceholder = placeholder;
    if (mPlaceholder) {
        // Configure placeholder to fill remaining space
        YGNodeStyleSetFlexGrow(mPlaceholder->yogaNode(), 1);
    }
    if (!mShowingDetail) {
        updateLayout();
    }
}

void NavigationSplitView::showDetail(bool hasSelection) {
    if (mShowingDetail != hasSelection) {
        mShowingDetail = hasSelection;
        updateLayout();
    }
}

void NavigationSplitView::updateLayout() {
    // Determine which view to show in the detail area
    ViewPtr activeDetail = mShowingDetail ? mDetail : mPlaceholder;
    if (!activeDetail && mDetail) {
        activeDetail = mDetail;  // Fall back to detail if no placeholder
    }

    // Update children list to: [sidebar, activeDetail]
    mChildren.clear();
    if (mSidebar) {
        mChildren.push_back(mSidebar);
    }

    // Clear all yoga children and rebuild
    while (YGNodeGetChildCount(mYogaNode) > 0) {
        YGNodeRemoveChild(mYogaNode, YGNodeGetChild(mYogaNode, 0));
    }

    if (mSidebar) {
        YGNodeInsertChild(mYogaNode, mSidebar->yogaNode(), 0);
    }

    if (activeDetail) {
        // Configure detail to fill remaining space
        YGNodeStyleSetFlexGrow(activeDetail->yogaNode(), 1);
        YGNodeStyleSetFlexShrink(activeDetail->yogaNode(), 1);

        mChildren.push_back(activeDetail);
        activeDetail->setParent(this);
        YGNodeInsertChild(mYogaNode, activeDetail->yogaNode(),
                          mSidebar ? 1 : 0);
    }
}

NavigationSplitView& NavigationSplitView::dividerWidth(int width) {
    mDividerWidth = width;
    return *this;
}

void NavigationSplitView::draw(const Rect& parentBounds) {
    // Compute our bounds and erase first to prevent garbage
    Rect myFrame = frame();
    Rect bounds;
    bounds.left = parentBounds.left + myFrame.left;
    bounds.top = parentBounds.top + myFrame.top;
    bounds.right = parentBounds.left + myFrame.right;
    bounds.bottom = parentBounds.top + myFrame.bottom;
    setAbsoluteFrame(bounds);

    // Erase entire area to white first
    EraseRect(&bounds);

    // Draw children
    ContainerView::draw(parentBounds);

    // Draw vertical divider between sidebar and detail
    if (mSidebar && mChildren.size() > 1) {
        int dividerX = bounds.left + static_cast<int>(mSidebarWidth);

        PenNormal();
        if (mDividerWidth == 1) {
            // Simple 1px line
            MoveTo(dividerX, bounds.top);
            LineTo(dividerX, bounds.bottom);
        } else {
            // Thicker divider - draw filled rect
            Rect dividerRect;
            dividerRect.left = dividerX;
            dividerRect.top = bounds.top;
            dividerRect.right = dividerX + mDividerWidth;
            dividerRect.bottom = bounds.bottom;
            FillRect(&dividerRect, &qd.gray);
            FrameRect(&dividerRect);
        }
    }
}

bool NavigationSplitView::handleClick(Point localPt) {
    // Check if clicking on resizable divider
    if (sidebarIsResizable() && isNearDivider(localPt)) {
        // Start drag operation
        mIsDraggingDivider = true;
        mDragStartX = localPt.h;
        mDragStartWidth = mSidebarWidth;

        // Track the mouse until released
        handleDividerDrag(localPt);
        return true;
    }

    // Let children handle clicks
    return ContainerView::handleClick(localPt);
}

bool NavigationSplitView::sidebarIsResizable() const {
    if (!mSidebar) return false;
    // Check if sidebar has trailing edge resizable
    return mSidebar->resizeConfig().hasEdge(ResizeEdge::Trailing);
}

bool NavigationSplitView::isNearDivider(Point pt) const {
    if (!mSidebar) return false;

    Rect bounds = absoluteFrame();
    int dividerX = bounds.left + static_cast<int>(mSidebarWidth);

    // Check if point is within hit zone of divider
    return pt.h >= (dividerX - kDividerHitWidth) &&
           pt.h <= (dividerX + kDividerHitWidth) &&
           pt.v >= bounds.top && pt.v <= bounds.bottom;
}

void NavigationSplitView::handleDividerDrag(Point startPt) {
    if (!mSidebar) return;

    const ResizeConfig& config = mSidebar->resizeConfig();
    Rect bounds = absoluteFrame();

    Point mousePt;
    while (StillDown()) {
        GetMouse(&mousePt);

        // Calculate new width based on mouse position
        float newWidth = mDragStartWidth + (mousePt.h - mDragStartX);

        // Clamp to min/max
        if (newWidth < config.minWidth) newWidth = config.minWidth;
        if (newWidth > config.maxWidth) newWidth = config.maxWidth;

        // Also clamp to not exceed view bounds (leave at least 50px for detail)
        float maxAllowed = (bounds.right - bounds.left) - 50;
        if (newWidth > maxAllowed) newWidth = maxAllowed;

        // Update width if changed
        if (newWidth != mSidebarWidth) {
            mSidebarWidth = newWidth;

            // Update sidebar's yoga width
            YGNodeStyleSetWidth(mSidebar->yogaNode(), mSidebarWidth);

            // Recalculate layout
            YGNodeCalculateLayout(mYogaNode,
                                  bounds.right - bounds.left,
                                  bounds.bottom - bounds.top,
                                  YGDirectionLTR);

            // Invalidate to trigger redraw through normal event loop
            InvalRect(&bounds);
        }
    }

    mIsDraggingDivider = false;
}

// ============================================================================
// DetailStack
// ============================================================================

DetailStack::DetailStack()
    : ContainerView({})
{
    // Configure as vertical layout with back button at top
    YGNodeStyleSetFlexDirection(mYogaNode, YGFlexDirectionColumn);
    YGNodeStyleSetFlexGrow(mYogaNode, 1);
}

void DetailStack::setStack(std::vector<std::pair<std::string, ViewPtr>> views) {
    mViewStack = std::move(views);

    // Clear existing children
    mChildren.clear();
    while (YGNodeGetChildCount(mYogaNode) > 0) {
        YGNodeRemoveChild(mYogaNode, YGNodeGetChild(mYogaNode, 0));
    }

    // Show only the topmost view
    if (!mViewStack.empty()) {
        auto& topView = mViewStack.back().second;
        if (topView) {
            // Configure to fill space below back button
            YGNodeStyleSetFlexGrow(topView->yogaNode(), 1);

            mChildren.push_back(topView);
            topView->setParent(this);
            YGNodeInsertChild(mYogaNode, topView->yogaNode(), 0);
        }
    }
}

void DetailStack::draw(const Rect& parentBounds) {
    Rect contentBounds = parentBounds;

    // If we have a stack depth > 1, draw back button
    if (mViewStack.size() > 1) {
        // Reserve space for back button row (24px)
        const int backRowHeight = 24;
        Rect backRow = parentBounds;
        backRow.bottom = backRow.top + backRowHeight;
        contentBounds.top += backRowHeight;

        // Draw back button background
        PenNormal();
        ForeColor(whiteColor);
        PaintRect(&backRow);

        // Draw separator line
        ForeColor(blackColor);
        MoveTo(backRow.left, backRow.bottom);
        LineTo(backRow.right, backRow.bottom);

        // Draw back arrow and title
        std::string backText = "< ";
        if (mViewStack.size() > 1) {
            backText += mViewStack[mViewStack.size() - 2].first;
        }

        TextFont(systemFont);
        TextSize(12);

        // Proper C to Pascal string conversion
        unsigned char pstr[256];
        int len = backText.length();
        if (len > 255) len = 255;
        pstr[0] = len;
        for (int i = 0; i < len; i++) {
            pstr[i + 1] = backText[i];
        }
        MoveTo(backRow.left + 8, backRow.top + 16);
        DrawString(pstr);

        // Store back button rect for click handling
        mBackButtonRect = backRow;
    } else {
        mBackButtonRect = {0, 0, 0, 0};
    }

    // Draw current view
    ContainerView::draw(contentBounds);
}

bool DetailStack::handleClick(Point localPt) {
    // Check if click is in back button area
    if (mViewStack.size() > 1 &&
        localPt.v >= mBackButtonRect.top && localPt.v < mBackButtonRect.bottom &&
        localPt.h >= mBackButtonRect.left && localPt.h < mBackButtonRect.right) {

        if (mOnBack) {
            mOnBack();
        }
        return true;
    }

    // Otherwise, let children handle
    return ContainerView::handleClick(localPt);
}

} // namespace ClassicUI
