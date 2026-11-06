/*
 * Rectangle - Implementation
 */

#include "Rectangle.h"

#include <Quickdraw.h>

namespace ClassicUI {

RectangleView::RectangleView()
    : mHasFill(false)
    , mHasStroke(true)
{
    // Default to auto-sizing
    YGNodeStyleSetFlexGrow(mYogaNode, 1.0f);
}

void RectangleView::draw(const Rect& parentBounds) {
    // Use pre-computed absolute frame from resolveFrames phase
    Rect bounds = absoluteFrame();

    if (mHasFill) {
        FillRect(&bounds, &mFillPattern);
    }

    if (mHasStroke) {
        FrameRect(&bounds);
    }

    clearNeedsRedraw();
}

RectangleView& RectangleView::fill(const Pattern& pattern) {
    mFillPattern = pattern;
    mHasFill = true;
    return *this;
}

RectangleView& RectangleView::stroke() {
    mHasStroke = true;
    return *this;
}

} // namespace ClassicUI
