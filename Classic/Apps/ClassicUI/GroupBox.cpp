/*
 * GroupBox - Implementation
 *
 * GA appearance: Beveled border with title gap.
 * Dark edges (Gray7) on top-left, light edges (White) on bottom-right.
 * Title drawn over border gap with background erase.
 */

#include "GroupBox.h"
#include "GAColorRamp.h"
#include "GADrawUtils.h"

#include <Quickdraw.h>

namespace ClassicUI {

GroupBoxView::GroupBoxView(const std::string& title, ViewList children)
    : ContainerView(std::move(children))
    , mTitle(title)
{
  // Default padding to keep content away from border
  YGNodeStyleSetPadding(mYogaNode, YGEdgeAll, 10);
  // Extra padding at top for the title
  YGNodeStyleSetPadding(mYogaNode, YGEdgeTop, 18);
}

void GroupBoxView::draw(const Rect& parentBounds) {
  Rect bounds = absoluteFrame();

  PenNormal();

  // Title metrics: ~10px font height, border starts at midpoint
  short titleHeight = 10;
  short borderTop = bounds.top + titleHeight / 2;

  // Border rect (inset 3px on sides, starts at title midpoint)
  Rect borderRect;
  borderRect.left = bounds.left + 3;
  borderRect.top = borderTop;
  borderRect.right = bounds.right - 3;
  borderRect.bottom = bounds.bottom - 3;

  // Draw dark edges (Gray7) on top-left
  GA::SetForeColor(GA::kGray7);
  GA::TopLeftSide(borderRect, 0, 0, 0, 0);

  // Draw light edges (White) on bottom-right, offset by 1
  GA::SetForeColor(GA::kWhite);
  GA::BottomRightSide(borderRect, 0, 0, 0, 0);

  // Also draw complementary inner edges for full groove effect:
  // White on top-left (1px inside), Gray7 on bottom-right (1px inside)
  Rect innerRect = borderRect;
  InsetRect(&innerRect, 1, 1);
  GA::SetForeColor(GA::kWhite);
  GA::TopLeftSide(innerRect, 0, 0, 0, 0);
  GA::SetForeColor(GA::kGray7);
  GA::BottomRightSide(innerRect, 0, 0, 0, 0);

  // Draw title with background erase to clip through border
  if (!mTitle.empty()) {
    short textX = bounds.left + 10;
    short textWidth = mTitle.length() * 7;

    // Erase behind the title to clip the border lines
    Rect titleEraseRect;
    titleEraseRect.left = textX - 2;
    titleEraseRect.top = bounds.top;
    titleEraseRect.right = textX + textWidth + 2;
    titleEraseRect.bottom = bounds.top + titleHeight + 2;
    EraseRect(&titleEraseRect);

    // Draw title text
    ForeColor(blackColor);
    TextSize(0);  // System font
    MoveTo(textX, bounds.top + titleHeight);
    DrawText(mTitle.c_str(), 0, mTitle.length());
  }

  ForeColor(blackColor);

  // Draw children (iterate like ContainerView::draw does)
  for (auto& child : mChildren) {
    Rect childBounds = childAbsoluteFrame(child.get(), bounds);
    child->setAbsoluteFrame(childBounds);
    child->draw(bounds);
  }

  clearNeedsRedraw();
}

} // namespace ClassicUI
