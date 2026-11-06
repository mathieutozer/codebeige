/*
 * Divider - Implementation with GA appearance
 */

#include "Divider.h"
#include "GAColorRamp.h"
#include "GADrawUtils.h"

#include <Quickdraw.h>

namespace ClassicUI {

DividerView::DividerView(Orientation orient)
    : mOrientation(orient)
{
    if (orient == Orientation::Vertical) {
        // Vertical divider: 2px wide for GA bevel effect
        YGNodeStyleSetWidth(mYogaNode, 2);
    } else {
        // Horizontal divider: 2px tall for GA bevel effect
        YGNodeStyleSetHeight(mYogaNode, 2);
    }
}

void DividerView::draw(const Rect& parentBounds) {
    Rect bounds = absoluteFrame();

    PenNormal();
    if (mOrientation == Orientation::Vertical) {
        // GA vertical divider: dark line then light line
        GA::SetForeColor(GA::kGray10);
        MoveTo(bounds.left, bounds.top);
        LineTo(bounds.left, bounds.bottom - 1);
        GA::SetForeColor(GA::kWhite);
        MoveTo(bounds.left + 1, bounds.top);
        LineTo(bounds.left + 1, bounds.bottom - 1);
    } else {
        // GA horizontal divider: dark line then light line below
        GA::SetForeColor(GA::kGray10);
        MoveTo(bounds.left, bounds.top);
        LineTo(bounds.right - 1, bounds.top);
        GA::SetForeColor(GA::kWhite);
        MoveTo(bounds.left, bounds.top + 1);
        LineTo(bounds.right - 1, bounds.top + 1);
    }

    ForeColor(blackColor);
    clearNeedsRedraw();
}

} // namespace ClassicUI
