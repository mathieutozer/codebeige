/*
 * SplitView.cpp - Implementation of resizable multi-pane split layout
 */

#include "SplitView.h"
#include <yoga/Yoga.h>
#include <Quickdraw.h>
#include <Events.h>

namespace ClassicUI {

// ============================================================================
// SplitView
// ============================================================================

SplitView::SplitView()
  : ContainerView({})
{
  YGNodeStyleSetFlexDirection(mYogaNode, YGFlexDirectionRow);
  YGNodeStyleSetFlexGrow(mYogaNode, 1);
  YGNodeStyleSetFlexShrink(mYogaNode, 1);
}

void SplitView::addPane(SplitPaneConfig config) {
  PaneInfo info;
  info.view = config.view;
  info.width = config.initialWidth;
  info.minWidth = config.minWidth;
  info.maxWidth = config.maxWidth;
  info.isFlexible = (config.initialWidth <= 0);

  if (info.view) {
    info.view->setParent(this);
    mChildren.push_back(info.view);
    YGNodeInsertChild(mYogaNode, info.view->yogaNode(),
                      YGNodeGetChildCount(mYogaNode));
  }

  mPanes.push_back(std::move(info));
  updatePaneLayout();
}

void SplitView::updatePaneLayout() {
  for (size_t i = 0; i < mPanes.size(); i++) {
    auto& pane = mPanes[i];
    if (!pane.view) continue;

    YGNodeRef node = pane.view->yogaNode();
    if (pane.isFlexible) {
      // Flexible pane: grows to fill remaining space
      YGNodeStyleSetWidthAuto(node);
      YGNodeStyleSetFlexGrow(node, 1);
      YGNodeStyleSetFlexShrink(node, 1);
    } else {
      // Fixed-width pane: uses specified width
      YGNodeStyleSetWidth(node, pane.width);
      YGNodeStyleSetFlexGrow(node, 0);
      YGNodeStyleSetFlexShrink(node, 0);
    }
  }
}

SplitView& SplitView::dividerWidth(int width) {
  mDividerWidth = width;
  return *this;
}

void SplitView::draw(const Rect& parentBounds) {
  Rect myFrame = frame();
  Rect bounds;
  bounds.left = parentBounds.left + myFrame.left;
  bounds.top = parentBounds.top + myFrame.top;
  bounds.right = parentBounds.left + myFrame.right;
  bounds.bottom = parentBounds.top + myFrame.bottom;
  setAbsoluteFrame(bounds);

  EraseRect(&bounds);

  // Draw children
  ContainerView::draw(parentBounds);

  // Draw dividers between adjacent panes
  if (mPanes.size() < 2) return;

  PenNormal();
  for (size_t i = 0; i < mPanes.size() - 1; i++) {
    float divX = dividerXPosition(static_cast<int>(i));
    int x = bounds.left + static_cast<int>(divX);

    if (mDividerWidth == 1) {
      MoveTo(x, bounds.top);
      LineTo(x, bounds.bottom);
    } else {
      Rect dividerRect;
      dividerRect.left = x;
      dividerRect.top = bounds.top;
      dividerRect.right = x + mDividerWidth;
      dividerRect.bottom = bounds.bottom;
      FillRect(&dividerRect, &qd.gray);
      FrameRect(&dividerRect);
    }
  }
}

bool SplitView::handleClick(Point localPt) {
  // Check if clicking on any divider
  int divIdx = dividerIndexAtPoint(localPt);
  if (divIdx >= 0) {
    handleDividerDrag(divIdx, localPt);
    return true;
  }

  return ContainerView::handleClick(localPt);
}

float SplitView::dividerXPosition(int dividerIndex) const {
  // The divider sits at the right edge of pane[dividerIndex].
  // Sum up widths of panes 0..dividerIndex using their Yoga-computed positions.
  if (dividerIndex < 0 || dividerIndex >= static_cast<int>(mPanes.size()) - 1) {
    return 0;
  }

  // Use the right edge of the pane to the left of this divider
  const auto& pane = mPanes[dividerIndex];
  if (pane.view) {
    Rect paneFrame = pane.view->frame();
    return static_cast<float>(paneFrame.right);
  }
  return 0;
}

int SplitView::dividerIndexAtPoint(Point pt) const {
  if (mPanes.size() < 2) return -1;

  Rect bounds = absoluteFrame();

  // Check each divider
  for (size_t i = 0; i < mPanes.size() - 1; i++) {
    float divX = dividerXPosition(static_cast<int>(i));
    int x = bounds.left + static_cast<int>(divX);

    if (pt.h >= (x - kDividerHitWidth) &&
        pt.h <= (x + kDividerHitWidth) &&
        pt.v >= bounds.top && pt.v <= bounds.bottom) {
      return static_cast<int>(i);
    }
  }

  return -1;
}

void SplitView::handleDividerDrag(int dividerIndex, Point startPt) {
  if (dividerIndex < 0 || dividerIndex >= static_cast<int>(mPanes.size()) - 1) {
    return;
  }

  auto& leftPane = mPanes[dividerIndex];
  auto& rightPane = mPanes[dividerIndex + 1];

  // Compute current actual widths from Yoga layout
  float leftWidth = 0;
  float rightWidth = 0;
  if (leftPane.view) {
    Rect f = leftPane.view->frame();
    leftWidth = static_cast<float>(f.right - f.left);
  }
  if (rightPane.view) {
    Rect f = rightPane.view->frame();
    rightWidth = static_cast<float>(f.right - f.left);
  }

  mDragDividerIndex = dividerIndex;
  mDragStartX = startPt.h;
  mDragStartLeftWidth = leftWidth;
  mDragStartRightWidth = rightWidth;

  Rect bounds = absoluteFrame();

  Point mousePt;
  while (StillDown()) {
    GetMouse(&mousePt);

    float delta = static_cast<float>(mousePt.h - mDragStartX);

    // Calculate new widths
    float newLeftWidth = mDragStartLeftWidth + delta;
    float newRightWidth = mDragStartRightWidth - delta;

    // Clamp to min/max for left pane
    if (newLeftWidth < leftPane.minWidth) {
      float adjust = leftPane.minWidth - newLeftWidth;
      newLeftWidth = leftPane.minWidth;
      newRightWidth -= adjust;
    }
    if (newLeftWidth > leftPane.maxWidth) {
      float adjust = newLeftWidth - leftPane.maxWidth;
      newLeftWidth = leftPane.maxWidth;
      newRightWidth += adjust;
    }

    // Clamp to min/max for right pane
    if (newRightWidth < rightPane.minWidth) {
      float adjust = rightPane.minWidth - newRightWidth;
      newRightWidth = rightPane.minWidth;
      newLeftWidth -= adjust;
    }
    if (newRightWidth > rightPane.maxWidth) {
      float adjust = newRightWidth - rightPane.maxWidth;
      newRightWidth = rightPane.maxWidth;
      newLeftWidth += adjust;
    }

    // Final sanity clamp
    if (newLeftWidth < leftPane.minWidth) newLeftWidth = leftPane.minWidth;
    if (newRightWidth < rightPane.minWidth) newRightWidth = rightPane.minWidth;

    // Check if anything changed
    bool changed = false;
    if (newLeftWidth != leftWidth || newRightWidth != rightWidth) {
      changed = true;
    }

    if (changed) {
      // Update pane widths
      leftPane.width = newLeftWidth;
      leftPane.isFlexible = false;
      rightPane.width = newRightWidth;
      rightPane.isFlexible = false;

      // Update Yoga nodes
      if (leftPane.view) {
        YGNodeStyleSetWidth(leftPane.view->yogaNode(), newLeftWidth);
        YGNodeStyleSetFlexGrow(leftPane.view->yogaNode(), 0);
        YGNodeStyleSetFlexShrink(leftPane.view->yogaNode(), 0);
      }
      if (rightPane.view) {
        YGNodeStyleSetWidth(rightPane.view->yogaNode(), newRightWidth);
        YGNodeStyleSetFlexGrow(rightPane.view->yogaNode(), 0);
        YGNodeStyleSetFlexShrink(rightPane.view->yogaNode(), 0);
      }

      // Recalculate layout
      YGNodeCalculateLayout(mYogaNode,
                            bounds.right - bounds.left,
                            bounds.bottom - bounds.top,
                            YGDirectionLTR);

      // Update current widths for next iteration
      leftWidth = newLeftWidth;
      rightWidth = newRightWidth;

      InvalRect(&bounds);
    }
  }

  mDragDividerIndex = -1;
}

} // namespace ClassicUI
