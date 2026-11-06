/*
 * Button - GA-style push button implementation
 *
 * Custom drawing ported from PowerPlant's LGAPushButtonImp.
 * Uses FrameRoundRect/PaintRoundRect with GA color ramp bevels
 * for authentic Grayscale Appearance rendering.
 */

#include "Button.h"
#include "GAColorRamp.h"
#include "GADrawUtils.h"

#include <Quickdraw.h>

#include <cstring>

namespace ClassicUI {

ButtonView::ButtonView(const std::string& title, ActionCallback action)
    : mTitle(title)
    , mAction(std::move(action))
{
    // Set default button size based on title
    int width = title.length() * 8 + 24; // Padding for button chrome
    if (width < 60) width = 60; // Minimum button width

    YGNodeStyleSetWidth(mYogaNode, width);
    YGNodeStyleSetHeight(mYogaNode, kButtonHeight);
}

ButtonView::~ButtonView() {
}

void ButtonView::draw(const Rect& parentBounds) {
    Rect bounds = absoluteFrame();

    PenNormal();

    // Erase previous position if layout changed
    if (layoutChanged()) {
        Rect prevFrame = previousFrame();
        if (prevFrame.right > prevFrame.left && prevFrame.bottom > prevFrame.top) {
            EraseRect(&prevFrame);
        }
        clearLayoutChanged();
    }
    EraseRect(&bounds);

    // Draw default outline ring first (behind the button)
    if (mIsDefault) {
        drawDefaultOutline(bounds);
    }

    // Draw the button face
    if (mHilited) {
        drawButtonHilited(bounds);
    } else {
        drawButtonNormal(bounds);
    }

    // Draw the title centered on the button
    drawButtonTitle(bounds);

    ForeColor(blackColor);
    clearNeedsRedraw();
}

// ---------------------------------------------------------------------------
// drawButtonNormal - Normal state GA push button
//
// Ported from PowerPlant LGAPushButtonImp::DrawButtonNormalColor
// ---------------------------------------------------------------------------

void ButtonView::drawButtonNormal(const Rect& frame) {
    Rect localFrame = frame;

    // Default buttons draw inset from the outline ring
    if (mIsDefault) {
        InsetRect(&localFrame, 3, 3);
    }

    // Black rounded rect frame
    ForeColor(blackColor);
    FrameRoundRect(&localFrame, 8, 8);

    // Gray2 face fill (inset 1px from frame)
    GA::SetForeColor(GA::kGray2);
    InsetRect(&localFrame, 1, 1);
    PaintRoundRect(&localFrame, 4, 4);
    InsetRect(&localFrame, -1, -1);

    // Light edges (top-left bevel) - white
    GA::SetForeColor(GA::kWhite);
    GA::TopLeftSide(localFrame, 2, 2, 3, 3);

    // Light edge corner fixup - Gray2 at inner corner
    RGBColor gray2 = GA::GetColor(GA::kGray2);
    GA::PaintColorPixel(localFrame.left + 3, localFrame.top + 3, gray2);

    // Light edge corner fixups - Gray4
    RGBColor gray4 = GA::GetColor(GA::kGray4);
    GA::PaintColorPixel(localFrame.left + 1, localFrame.top + 2, gray4);
    GA::PaintColorPixel(localFrame.left + 2, localFrame.top + 1, gray4);
    GA::PaintColorPixel(localFrame.left + 1, localFrame.bottom - 3, gray4);
    GA::PaintColorPixel(localFrame.left + 2, localFrame.bottom - 2, gray4);
    GA::PaintColorPixel(localFrame.right - 3, localFrame.top + 1, gray4);
    GA::PaintColorPixel(localFrame.right - 2, localFrame.top + 2, gray4);

    // Shadow lines - Gray8 (bottom and right inner edges)
    GA::SetForeColor(GA::kGray8);
    MoveTo(localFrame.left + 3, localFrame.bottom - 2);
    LineTo(localFrame.right - 3, localFrame.bottom - 2);
    MoveTo(localFrame.right - 2, localFrame.bottom - 3);
    LineTo(localFrame.right - 2, localFrame.top + 3);

    // Shadow edges (bottom-right bevel) - Gray5
    GA::SetForeColor(GA::kGray5);
    GA::BottomRightSide(localFrame, 3, 3, 2, 2);

    // Shadow corner fixups
    RGBColor gray8 = GA::GetColor(GA::kGray8);
    GA::PaintColorPixel(localFrame.right - 3, localFrame.bottom - 3, gray8);

    RGBColor gray5 = GA::GetColor(GA::kGray5);
    GA::PaintColorPixel(localFrame.right - 4, localFrame.bottom - 4, gray5);
}

// ---------------------------------------------------------------------------
// drawButtonHilited - Pressed/hilited state GA push button
//
// Ported from PowerPlant LGAPushButtonImp::DrawButtonHilitedColor
// ---------------------------------------------------------------------------

void ButtonView::drawButtonHilited(const Rect& frame) {
    Rect localFrame = frame;

    // Default buttons draw inset from the outline ring
    if (mIsDefault) {
        InsetRect(&localFrame, 3, 3);
    }

    // Black rounded rect frame
    ForeColor(blackColor);
    FrameRoundRect(&localFrame, 8, 8);

    // Gray9 face fill (darker when pressed)
    GA::SetForeColor(GA::kGray9);
    InsetRect(&localFrame, 1, 1);
    PaintRoundRect(&localFrame, 4, 4);
    InsetRect(&localFrame, -1, -1);

    // Dark inner edges - Gray11 (reversed bevel when pressed)
    GA::SetForeColor(GA::kGray11);
    MoveTo(localFrame.left + 1, localFrame.bottom - 3);
    LineTo(localFrame.left + 1, localFrame.top + 2);
    MoveTo(localFrame.left + 2, localFrame.top + 1);
    LineTo(localFrame.right - 3, localFrame.top + 1);

    // Light edges - Gray10
    RGBColor gray10 = GA::GetColor(GA::kGray10);
    GA::SetForeColor(GA::kGray10);
    GA::TopLeftSide(localFrame, 2, 2, 3, 3);
    GA::PaintColorPixel(localFrame.left + 3, localFrame.top + 3, gray10);

    // Corner fixups
    RGBColor gray11 = GA::GetColor(GA::kGray11);
    GA::PaintColorPixel(localFrame.left + 2, localFrame.top + 2, gray11);

    RGBColor gray8 = GA::GetColor(GA::kGray8);
    GA::PaintColorPixel(localFrame.left + 2, localFrame.bottom - 2, gray8);
    GA::PaintColorPixel(localFrame.right - 2, localFrame.top + 2, gray8);

    // Shadow lines - Gray7
    GA::SetForeColor(GA::kGray7);
    MoveTo(localFrame.left + 3, localFrame.bottom - 2);
    LineTo(localFrame.right - 3, localFrame.bottom - 2);
    MoveTo(localFrame.right - 2, localFrame.bottom - 3);
    LineTo(localFrame.right - 2, localFrame.top + 3);

    // Shadow edges - Gray8
    GA::SetForeColor(GA::kGray8);
    GA::BottomRightSide(localFrame, 3, 3, 2, 2);

    // Shadow corner fixups
    RGBColor gray7 = GA::GetColor(GA::kGray7);
    GA::PaintColorPixel(localFrame.right - 3, localFrame.bottom - 3, gray7);
    GA::PaintColorPixel(localFrame.right - 4, localFrame.bottom - 4, gray8);
}

// ---------------------------------------------------------------------------
// drawDefaultOutline - Default button outline ring
//
// Ported from PowerPlant LGAPushButtonImp::DrawDefaultOutline
// Draws 3 concentric rounded rings with corner pixel fixups.
// ---------------------------------------------------------------------------

void ButtonView::drawDefaultOutline(const Rect& frame) {
    Rect localFrame = frame;

    // Outer black frame
    ForeColor(blackColor);
    FrameRoundRect(&localFrame, 16, 16);

    // Light ring - Gray2
    InsetRect(&localFrame, 1, 1);
    GA::SetForeColor(GA::kGray2);
    FrameRoundRect(&localFrame, 8, 8);

    // Dark ring - Gray5
    InsetRect(&localFrame, 1, 1);
    GA::SetForeColor(GA::kGray5);
    FrameRoundRect(&localFrame, 8, 8);

    // Restore frame for pixel fixups
    InsetRect(&localFrame, -2, -2);

    // Corner pixel fixups - TOP LEFT
    RGBColor gray2 = GA::GetColor(GA::kGray2);
    GA::PaintColorPixel(localFrame.left + 2, localFrame.top + 3, gray2);
    GA::PaintColorPixel(localFrame.left + 3, localFrame.top + 2, gray2);

    RGBColor gray8 = GA::GetColor(GA::kGray8);
    GA::PaintColorPixel(localFrame.left + 3, localFrame.top + 4, gray8);
    GA::PaintColorPixel(localFrame.left + 4, localFrame.top + 3, gray8);

    // Corner pixel fixups - TOP RIGHT
    RGBColor gray3 = GA::GetColor(GA::kGray3);
    GA::PaintColorPixel(localFrame.right - 4, localFrame.top + 1, gray3);

    RGBColor gray4 = GA::GetColor(GA::kGray4);
    GA::PaintColorPixel(localFrame.right - 3, localFrame.top + 2, gray4);

    RGBColor gray7 = GA::GetColor(GA::kGray7);
    GA::PaintColorPixel(localFrame.right - 2, localFrame.top + 3, gray7);

    RGBColor gray5 = GA::GetColor(GA::kGray5);
    GA::PaintColorPixel(localFrame.right - 4, localFrame.top + 2, gray5);
    GA::PaintColorPixel(localFrame.right - 3, localFrame.top + 3, gray5);
    GA::PaintColorPixel(localFrame.right - 5, localFrame.top + 3, gray8);
    GA::PaintColorPixel(localFrame.right - 4, localFrame.top + 4, gray8);

    // Corner pixel fixups - BOTTOM RIGHT
    GA::PaintColorPixel(localFrame.right - 3, localFrame.bottom - 3, gray8);
    GA::PaintColorPixel(localFrame.right - 5, localFrame.bottom - 4, gray8);
    GA::PaintColorPixel(localFrame.right - 4, localFrame.bottom - 5, gray8);
    GA::PaintColorPixel(localFrame.right - 4, localFrame.bottom - 3, gray7);
    GA::PaintColorPixel(localFrame.right - 3, localFrame.bottom - 4, gray7);

    // Corner pixel fixups - BOTTOM LEFT
    GA::PaintColorPixel(localFrame.left + 1, localFrame.bottom - 4, gray3);
    GA::PaintColorPixel(localFrame.left + 2, localFrame.bottom - 3, gray4);
    GA::PaintColorPixel(localFrame.left + 3, localFrame.bottom - 2, gray7);
    GA::PaintColorPixel(localFrame.left + 2, localFrame.bottom - 4, gray5);
    GA::PaintColorPixel(localFrame.left + 3, localFrame.bottom - 3, gray5);
    GA::PaintColorPixel(localFrame.left + 3, localFrame.bottom - 5, gray8);
    GA::PaintColorPixel(localFrame.left + 4, localFrame.bottom - 4, gray8);

    // Shadow lines along bottom and right edges
    GA::SetForeColor(GA::kGray8);
    MoveTo(localFrame.left + 4, localFrame.bottom - 2);
    LineTo(localFrame.right - 4, localFrame.bottom - 2);
    MoveTo(localFrame.right - 2, localFrame.bottom - 4);
    LineTo(localFrame.right - 2, localFrame.top + 4);
}

// ---------------------------------------------------------------------------
// drawButtonTitle - Draw centered title text
// ---------------------------------------------------------------------------

void ButtonView::drawButtonTitle(const Rect& frame) {
    if (mTitle.empty()) return;

    Rect textFrame = frame;
    if (mIsDefault) {
        InsetRect(&textFrame, 3, 3);
    }

    // Use system font
    TextFont(0);
    TextSize(0);

    // Hilited text is white, normal is black
    if (mHilited) {
        GA::SetForeColor(GA::kWhite);
    } else {
        ForeColor(blackColor);
    }
    TextFace(0);

    // Measure the title for centering
    short textWidth = TextWidth(mTitle.c_str(), 0, mTitle.length());

    FontInfo fi;
    GetFontInfo(&fi);
    short textHeight = fi.ascent + fi.descent;

    short frameWidth = textFrame.right - textFrame.left;
    short frameHeight = textFrame.bottom - textFrame.top;

    short textX = textFrame.left + (frameWidth - textWidth) / 2;
    short textY = textFrame.top + (frameHeight - textHeight) / 2 + fi.ascent;

    MoveTo(textX, textY);
    DrawText(mTitle.c_str(), 0, mTitle.length());
}

// ---------------------------------------------------------------------------
// handleClick - Manual click tracking with hilite feedback
//
// Follows the same pattern as Checkbox but with visual press feedback:
// tracks the mouse, drawing hilited/normal states as the mouse moves
// in and out of the button bounds.
// ---------------------------------------------------------------------------

bool ButtonView::handleClick(Point localPt) {
    Rect bounds = absoluteFrame();
    if (!PtInRect(localPt, &bounds)) return false;

    // Show pressed state
    mHilited = true;
    setNeedsRedraw();
    draw(bounds);

    // Track the mouse while button is held
    bool wasInside = true;
    while (StillDown()) {
        Point mousePt;
        GetMouse(&mousePt);

        bool isInside = PtInRect(mousePt, &bounds);
        if (isInside != wasInside) {
            mHilited = isInside;
            setNeedsRedraw();
            draw(bounds);
            wasInside = isInside;
        }
    }

    // Mouse was released - check if still inside
    Point mousePt;
    GetMouse(&mousePt);
    bool released = PtInRect(mousePt, &bounds);

    // Restore normal state
    mHilited = false;
    setNeedsRedraw();
    draw(bounds);

    // Fire action if released inside the button
    if (released && mAction) {
        mAction();
    }

    return true;
}

} // namespace ClassicUI
