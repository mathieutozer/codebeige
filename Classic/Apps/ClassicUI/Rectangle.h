/*
 * Rectangle - Colored rectangle (for debugging/decoration)
 *
 * Draws a simple rectangle with optional fill pattern and stroke.
 */

#pragma once

#include "View.h"

#include <Quickdraw.h>

namespace ClassicUI {

class RectangleView : public View {
public:
    RectangleView();

    void draw(const Rect& parentBounds) override;

    RectangleView& fill(const Pattern& pattern);
    RectangleView& stroke();

    const char* viewTypeName() const override { return "Rectangle"; }

private:
    Pattern mFillPattern;
    bool mHasFill = false;
    bool mHasStroke = true;
};

// Factory function
inline std::shared_ptr<RectangleView> Rectangle() {
    return std::make_shared<RectangleView>();
}

} // namespace ClassicUI
