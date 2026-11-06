/*
 * Checkbox - Custom-drawn GA checkbox implementation
 */

#include "Checkbox.h"
#include "GAColorRamp.h"
#include "GADrawUtils.h"

#include <Quickdraw.h>

namespace ClassicUI {

CheckboxView::CheckboxView(const std::string& label, bool initialValue, CheckboxCallback onChange)
    : mLabel(label)
    , mChecked(initialValue)
    , mOnChange(std::move(onChange))
{
    int width = label.length() * 7 + kBoxSize + kBoxTextGap;
    if (width < 60) width = 60;

    YGNodeStyleSetWidth(mYogaNode, width);
    YGNodeStyleSetHeight(mYogaNode, kCheckboxHeight);
}

void CheckboxView::draw(const Rect& parentBounds) {
    Rect bounds = absoluteFrame();

    PenNormal();

    if (layoutChanged()) {
        Rect prevFrame = previousFrame();
        if (prevFrame.right > prevFrame.left && prevFrame.bottom > prevFrame.top) {
            EraseRect(&prevFrame);
        }
        clearLayoutChanged();
    }
    EraseRect(&bounds);

    // Calculate box position (vertically centered in bounds)
    short boundsHeight = bounds.bottom - bounds.top;
    short boxTop = bounds.top + (boundsHeight - kBoxSize) / 2;
    short boxLeft = bounds.left;

    Rect boxRect;
    boxRect.left = boxLeft;
    boxRect.top = boxTop;
    boxRect.right = boxLeft + kBoxSize;
    boxRect.bottom = boxTop + kBoxSize;

    // Black outer border
    ForeColor(blackColor);
    FrameRect(&boxRect);

    // Gray2 face fill (1px inset from border)
    Rect faceRect = boxRect;
    InsetRect(&faceRect, 1, 1);
    GA::SetForeColor(GA::kGray2);
    PaintRect(&faceRect);

    // White light edges (top-left inside border)
    GA::SetForeColor(GA::kWhite);
    GA::TopLeftSide(faceRect, 0, 0, 1, 1);

    // Gray7 shadow edges (bottom-right inside border)
    GA::SetForeColor(GA::kGray7);
    GA::BottomRightSide(faceRect, 1, 1, 0, 0);

    // GA-style checkmark with gray drop shadows (inlined to avoid cross-segment calls)
    if (mChecked) {
        short l = boxRect.left;
        short t = boxRect.top;

        // Light shadow pixels (Gray5 = 43690)
        RGBColor gray5 = { 43690, 43690, 43690 };
        RGBForeColor(&gray5);
        MoveTo(l+3, t+7); LineTo(l+3, t+7);
        MoveTo(l+4, t+8); LineTo(l+4, t+8);

        // Dark shadow pixels (Gray8 = 30583)
        RGBColor gray8 = { 30583, 30583, 30583 };
        RGBForeColor(&gray8);
        MoveTo(l+4, t+9); LineTo(l+4, t+9);
        MoveTo(l+5, t+9); LineTo(l+5, t+9);
        MoveTo(l+6, t+8); LineTo(l+6, t+8);
        MoveTo(l+7, t+7); LineTo(l+7, t+7);
        MoveTo(l+8, t+6); LineTo(l+8, t+6);
        MoveTo(l+9, t+5); LineTo(l+9, t+5);
        MoveTo(l+10, t+4); LineTo(l+10, t+4);

        // Darker shadow pixels (Gray10 = 21845)
        RGBColor gray10 = { 21845, 21845, 21845 };
        RGBForeColor(&gray10);
        MoveTo(l+6, t+9); LineTo(l+6, t+9);
        MoveTo(l+7, t+8); LineTo(l+7, t+8);
        MoveTo(l+8, t+7); LineTo(l+8, t+7);
        MoveTo(l+9, t+6); LineTo(l+9, t+6);
        MoveTo(l+10, t+5); LineTo(l+10, t+5);
        MoveTo(l+11, t+4); LineTo(l+11, t+4);

        // Black checkmark strokes
        ForeColor(blackColor);
        PenSize(1, 1);
        // Left side of V (descending)
        MoveTo(l+3, t+5); LineTo(l+4, t+5);
        MoveTo(l+3, t+6); LineTo(l+4, t+6);
        MoveTo(l+4, t+7); LineTo(l+5, t+7);
        MoveTo(l+4, t+6); LineTo(l+5, t+6);
        // Bottom of V
        MoveTo(l+5, t+7); LineTo(l+6, t+7);
        MoveTo(l+5, t+8); LineTo(l+5, t+8);
        // Right side of V (ascending)
        MoveTo(l+6, t+6); LineTo(l+7, t+6);
        MoveTo(l+7, t+5); LineTo(l+8, t+5);
        MoveTo(l+8, t+4); LineTo(l+9, t+4);
        MoveTo(l+9, t+3); LineTo(l+10, t+3);
        MoveTo(l+10, t+2); LineTo(l+11, t+2);
        // Black pixel at bottom of V
        MoveTo(l+5, t+8); LineTo(l+5, t+8);
    }

    // Draw label text
    if (!mLabel.empty()) {
        ForeColor(blackColor);
        TextFont(0);
        TextSize(0);
        TextFace(0);

        short textX = boxRect.right + kBoxTextGap;
        short textY = boxTop + kBoxSize - 2;
        MoveTo(textX, textY);
        DrawText(mLabel.c_str(), 0, mLabel.length());
    }

    ForeColor(blackColor);
    clearNeedsRedraw();
}

bool CheckboxView::handleClick(Point localPt) {
    Rect bounds = absoluteFrame();
    if (!PtInRect(localPt, &bounds)) return false;

    mChecked = !mChecked;
    setNeedsRedraw();

    if (mOnChange) {
        mOnChange(mChecked);
    }
    return true;
}

void CheckboxView::setChecked(bool checked) {
    if (mChecked != checked) {
        mChecked = checked;
        setNeedsRedraw();
    }
}

} // namespace ClassicUI
